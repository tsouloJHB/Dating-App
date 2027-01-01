/**
 * Firebase Cloud Messaging (HTTP v1 API) — sends push notifications for new
 * messages, matches, and likes.
 *
 * Mirrors lib/google-play-verify.ts's approach: runs inside a Cloudflare
 * Worker, so it signs the Google service-account JWT with the Web Crypto API
 * (crypto.subtle) and uses bare `fetch` -- no Node-specific libraries.
 */

import { sql } from "drizzle-orm";
import type { Context } from "hono";

import type { createDb } from "@JustHookUps/db";

type Db = ReturnType<typeof createDb>;

const FCM_SCOPE = "https://www.googleapis.com/auth/firebase.messaging";

interface ServiceAccountJson {
	client_email: string;
	private_key: string;
}

// ---------------------------------------------------------------------------
// JWT helpers (base64url, PEM decode, RS256 sign) — same approach as
// google-play-verify.ts.
// ---------------------------------------------------------------------------

function base64urlEncodeBuffer(buf: ArrayBuffer): string {
	const bytes = new Uint8Array(buf);
	let binary = "";
	for (const b of bytes) binary += String.fromCharCode(b);
	return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=/g, "");
}

function base64urlEncodeString(str: string): string {
	return btoa(unescape(encodeURIComponent(str)))
		.replace(/\+/g, "-")
		.replace(/\//g, "_")
		.replace(/=/g, "");
}

function pemToArrayBuffer(pem: string): ArrayBuffer {
	const b64 = pem
		.replace(/-----BEGIN PRIVATE KEY-----/, "")
		.replace(/-----END PRIVATE KEY-----/, "")
		.replace(/\s+/g, "");
	const binary = atob(b64);
	const buf = new Uint8Array(binary.length);
	for (let i = 0; i < binary.length; i++) buf[i] = binary.charCodeAt(i);
	return buf.buffer;
}

async function signedJwt(serviceAccount: ServiceAccountJson): Promise<string> {
	const now = Math.floor(Date.now() / 1000);
	const header = base64urlEncodeString(JSON.stringify({ alg: "RS256", typ: "JWT" }));
	const payload = base64urlEncodeString(
		JSON.stringify({
			iss: serviceAccount.client_email,
			scope: FCM_SCOPE,
			aud: "https://oauth2.googleapis.com/token",
			iat: now,
			exp: now + 3600,
		}),
	);

	const signingInput = `${header}.${payload}`;
	const keyData = pemToArrayBuffer(serviceAccount.private_key);
	const cryptoKey = await crypto.subtle.importKey(
		"pkcs8",
		keyData,
		{ name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
		false,
		["sign"],
	);
	const sig = await crypto.subtle.sign(
		"RSASSA-PKCS1-v1_5",
		cryptoKey,
		new TextEncoder().encode(signingInput),
	);
	return `${signingInput}.${base64urlEncodeBuffer(sig)}`;
}

// Cached across invocations within the same Worker isolate -- avoids
// re-signing a JWT and round-tripping to Google on every single push.
let cachedAccessToken: { token: string; expiresAt: number } | null = null;

async function getFcmAccessToken(serviceAccountJsonStr: string): Promise<string> {
	if (cachedAccessToken && cachedAccessToken.expiresAt > Date.now() + 30_000) {
		return cachedAccessToken.token;
	}

	const serviceAccount = JSON.parse(serviceAccountJsonStr) as ServiceAccountJson;
	const jwt = await signedJwt(serviceAccount);

	const res = await fetch("https://oauth2.googleapis.com/token", {
		method: "POST",
		headers: { "Content-Type": "application/x-www-form-urlencoded" },
		body: new URLSearchParams({
			grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
			assertion: jwt,
		}),
	});
	if (!res.ok) {
		const text = await res.text();
		throw new Error(`FCM token exchange failed (${res.status}): ${text}`);
	}
	const json = (await res.json()) as { access_token: string; expires_in: number };
	cachedAccessToken = {
		token: json.access_token,
		expiresAt: Date.now() + json.expires_in * 1000,
	};
	return cachedAccessToken.token;
}

// ---------------------------------------------------------------------------
// Public API
// ---------------------------------------------------------------------------

export interface PushNotificationInput {
	title: string;
	body: string;
	/** String-keyed payload the client can use for tap-routing later (e.g. `{ type: "message" }`). */
	data?: Record<string, string>;
}

type PushEnv = {
	FIREBASE_SERVICE_ACCOUNT_JSON?: string;
	FIREBASE_PROJECT_ID?: string;
};

/**
 * Sends a push to every device the given user has registered.
 *
 * Never throws -- a push failure must never break the request that
 * triggered it (a new message, like, or match still has to succeed even if
 * notifying about it fails). Silently no-ops if FCM isn't configured yet.
 */
export async function sendPushToUser(
	db: Db,
	env: PushEnv,
	userId: string,
	notification: PushNotificationInput,
): Promise<void> {
	try {
		const serviceAccountJson = env.FIREBASE_SERVICE_ACCOUNT_JSON;
		const projectId = env.FIREBASE_PROJECT_ID;
		if (!serviceAccountJson || !projectId) {
			return;
		}

		const tokensResult = await db.execute(
			sql`select id, token from push_tokens where user_id = ${userId}`,
		);
		const tokenRows = tokensResult.rows as Array<{ id: string; token: string }>;
		if (tokenRows.length === 0) return;

		const accessToken = await getFcmAccessToken(serviceAccountJson);
		const staleTokenIds: string[] = [];

		await Promise.all(
			tokenRows.map(async (row) => {
				const res = await fetch(
					`https://fcm.googleapis.com/v1/projects/${encodeURIComponent(projectId)}/messages:send`,
					{
						method: "POST",
						headers: {
							Authorization: `Bearer ${accessToken}`,
							"Content-Type": "application/json",
						},
						body: JSON.stringify({
							message: {
								token: row.token,
								notification: {
									title: notification.title,
									body: notification.body,
								},
								data: notification.data ?? {},
								android: { priority: "high" },
							},
						}),
					},
				);

				if (!res.ok) {
					const text = await res.text();
					// UNREGISTERED means the token is dead (app uninstalled,
					// reinstalled, token rotated) -- stop sending to it.
					if (res.status === 404 || text.includes("UNREGISTERED")) {
						staleTokenIds.push(row.id);
					} else {
						console.error("FCM send failed", { status: res.status, text });
					}
				}
			}),
		);

		for (const id of staleTokenIds) {
			await db.execute(sql`delete from push_tokens where id = ${id}`);
		}
	} catch (error) {
		console.error("sendPushToUser failed", error);
	}
}

/**
 * Fire-and-forget wrapper for route handlers: schedules the push via
 * `executionCtx.waitUntil` so the Worker can keep it running after the
 * response is sent, instead of making the caller (a message send, a like)
 * wait on an external FCM round trip.
 */
export function firePushToUser(
	c: Context,
	db: Db,
	userId: string,
	notification: PushNotificationInput,
): void {
	const promise = sendPushToUser(db, c.env as Record<string, string>, userId, notification);
	try {
		c.executionCtx.waitUntil(promise);
	} catch {
		// executionCtx unavailable in this context (e.g. tests) -- the
		// promise still runs, it's just not guaranteed to finish before the
		// isolate is torn down. sendPushToUser itself never throws.
	}
}
