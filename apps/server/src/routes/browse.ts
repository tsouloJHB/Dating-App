import { createAuth } from "@JustHookUps/auth";
import { Hono, type Context } from "hono";
import { z } from "zod";

import { createDb } from "@JustHookUps/db";
import { sql } from "drizzle-orm";

import { LIST_PAGE_SIZE } from "../constants";
import { buildPhotoPayload, getListThumbWidth } from "../lib/photo-payload";
import { resolveViewerPremium } from "../lib/subscription";

/**
 * S1b — Browse grid: tiled, lazily-paginated view of nearby profiles.
 *
 * Differs from /api/discover in two ways:
 *  - Does NOT exclude profiles the user already liked/passed (discover.ts
 *    does). This is a "browse everyone nearby" view, independent of swipe
 *    history.
 *  - Ordered by last_active_at desc (most recently active first). A brand
 *    new signup's last_active_at defaults to their profile row's creation
 *    time, so a just-joined user and a just-opened-the-app user compete on
 *    the same timeline -- whichever event is more recent wins, which is
 *    exactly "prioritize new and recently active accounts".
 */
export const browse = new Hono();

async function getSessionUserId(c: Context): Promise<string | null> {
	try {
		const session = await createAuth().api.getSession({ headers: c.req.raw.headers });
		const userId = session?.user?.id;
		return typeof userId === "string" && userId.length > 0 ? userId : null;
	} catch {
		return null;
	}
}

function normalizeGender(value: string) {
	const normalized = value.trim().toLowerCase();
	if (normalized === "man" || normalized === "male") return "male";
	if (normalized === "woman" || normalized === "female") return "female";
	return normalized;
}

function normalizePreference(value: string) {
	const normalized = value.trim().toLowerCase();
	if (normalized === "bisexual") return "bi";
	return normalized;
}

const browseRequestSchema = z.object({
	userId: z.string().optional(),
	cursor: z.string().optional(),
	limit: z.number().int().min(1).max(LIST_PAGE_SIZE).optional(),
	latitude: z.number().optional(),
	longitude: z.number().optional(),
	distanceKm: z.number().int().optional(),
	minAge: z.number().int().optional(),
	maxAge: z.number().int().optional(),
});

/** cursor = "<lastActiveAt ISO>_<userId>" -- row-value keyset, both columns DESC. */
function parseCursor(cursor: string | undefined): { lastActiveAt: string; id: string } | null {
	if (!cursor) return null;
	const idx = cursor.lastIndexOf("_");
	if (idx === -1) return null;
	const lastActiveAt = cursor.slice(0, idx);
	const id = cursor.slice(idx + 1);
	if (!lastActiveAt || !id) return null;
	return { lastActiveAt, id };
}

browse.post("/", async (c) => {
	const jsonBody = await c.req.json().catch(() => ({}));
	const parsed = browseRequestSchema.safeParse(jsonBody);

	if (!parsed.success) {
		return c.json(
			{ error: "Invalid browse request payload", details: parsed.error.flatten() },
			400,
		);
	}

	const { userId: clientUserId, cursor } = parsed.data;
	const limit = parsed.data.limit ?? LIST_PAGE_SIZE;

	const db = createDb();
	const workerOrigin = new URL(c.req.url).origin;
	const thumbW = getListThumbWidth(c);

	const sessionUserId = await getSessionUserId(c);
	const userId = sessionUserId ?? clientUserId;

	const viewerPremium = await resolveViewerPremium(db, userId);

	let userGender = "";
	let userPreference = "";
	let userCountry = "";
	let storedLat: number | null = null;
	let storedLng: number | null = null;
	let storedRadius = 50;
	if (userId) {
		const userProfile = await db.execute(sql`
			select gender, preference, country, location_lat, location_lng, discovery_radius
			from profile
			where user_id = ${userId}
			limit 1
		`);
		if (userProfile.rows.length > 0) {
			const row = userProfile.rows[0] as Record<string, unknown>;
			userGender = String(row.gender ?? "");
			userPreference = String(row.preference ?? "");
			userCountry = String(row.country ?? "");
			storedLat = row.location_lat != null ? Number(row.location_lat) : null;
			storedLng = row.location_lng != null ? Number(row.location_lng) : null;
			storedRadius = row.discovery_radius != null ? Number(row.discovery_radius) : 50;
		}
	}

	const actorLat = parsed.data.latitude ?? storedLat;
	const actorLng = parsed.data.longitude ?? storedLng;
	const radiusKm = parsed.data.distanceKm ?? storedRadius;

	let preferenceSql = sql``;
	if (userId && userGender && userPreference) {
		const normalizedGender = normalizeGender(userGender);
		const normalizedPreference = normalizePreference(userPreference);
		const isStraight = normalizedPreference === "straight";
		const isGay = ["gay", "lesbian"].includes(normalizedPreference);
		const isBi = normalizedPreference === "bi";

		if (isStraight) {
			const oppositeGender = normalizedGender === "male" ? "female" : "male";
			preferenceSql = sql`
				and lower(
					case
						when lower(p.gender) in ('man', 'male') then 'male'
						when lower(p.gender) in ('woman', 'female') then 'female'
						else lower(p.gender)
					end
				) = ${oppositeGender}
				and (
					lower(p.preference) = 'straight'
					or lower(p.preference) = 'bi'
					${
						normalizedGender === "male"
							? sql`or lower(p.preference) = 'lesbian'`
							: sql`or lower(p.preference) = 'gay'`
					}
				)
			`;
		} else if (isGay) {
			preferenceSql = sql`
				and lower(
					case
						when lower(p.gender) in ('man', 'male') then 'male'
						when lower(p.gender) in ('woman', 'female') then 'female'
						else lower(p.gender)
					end
				) = ${normalizedGender}
				and (
					lower(p.preference) = 'bi'
					or lower(p.preference) = ${normalizedPreference}
				)
			`;
		} else if (isBi) {
			preferenceSql = sql`
				and (
					(lower(p.gender) in ('man', 'male') and (lower(p.preference) = 'straight' or lower(p.preference) = 'bi' or lower(p.preference) = 'gay'))
					or (lower(p.gender) in ('woman', 'female') and (lower(p.preference) = 'straight' or lower(p.preference) = 'bi' or lower(p.preference) = 'lesbian'))
					or lower(p.preference) = 'bi'
				)
			`;
		}
	}

	const countrySql =
		userId && userCountry ? sql`and p.country = ${userCountry}` : sql``;

	const hasCoords = actorLat !== null && actorLng !== null;

	const distanceExpr = hasCoords
		? sql`
			(6371.0 * acos(LEAST(1.0,
				cos(radians(${actorLat})) * cos(radians(p.location_lat))
				* cos(radians(p.location_lng) - radians(${actorLng}))
				+ sin(radians(${actorLat})) * sin(radians(p.location_lat))
			)))
		`
		: sql`null::double precision`;

	const distanceFilterSql = hasCoords
		? sql`and (p.location_lat is null or p.location_lng is null or (6371.0 * acos(LEAST(1.0,
				cos(radians(${actorLat})) * cos(radians(p.location_lat))
				* cos(radians(p.location_lng) - radians(${actorLng}))
				+ sin(radians(${actorLat})) * sin(radians(p.location_lat))
			))) <= ${radiusKm})`
		: sql``;

	const parsedCursor = parseCursor(cursor);
	const cursorSql = parsedCursor
		? sql`and (p.last_active_at, u.id) < (${parsedCursor.lastActiveAt}::timestamp, ${parsedCursor.id})`
		: sql``;

	const rows = await db.execute(sql`
		select
			u.id,
			u.email,
			u.name,
			coalesce(p.gender, '') as gender,
			coalesce(p.preference, '') as "sexualOrientation",
			coalesce(p.location_lat, 0) as latitude,
			coalesce(p.location_lng, 0) as longitude,
			coalesce(p.country, '') as country,
			p.bio,
			case when p.tier = 'FREE' then false else true end as "isPremium",
			u.created_at as "createdAt",
			u.updated_at as "updatedAt",
			p.last_active_at as "lastActiveAt",
			${distanceExpr} as "distanceKm",
			coalesce(
				(
					select json_agg(m.url order by m.sort_order)
					from media m
					where m.user_id = u.id
				),
				'[]'::json
			) as "photoUrls"
		from "user" u
		inner join profile p on p.user_id = u.id
		where p.is_active = true
			${userId ? sql`and u.id <> ${userId}` : sql``}
			${preferenceSql}
			${countrySql}
			${distanceFilterSql}
			${cursorSql}
		order by p.last_active_at desc, u.id desc
		limit ${limit}
	`);

	const profiles = rows.rows.map((row) => {
		const { photoUrls, photoThumbUrls } = buildPhotoPayload(
			workerOrigin,
			(row as Record<string, unknown>).photoUrls,
			viewerPremium,
			thumbW,
		);

		return {
			id: String((row as Record<string, unknown>).id ?? ""),
			email: String((row as Record<string, unknown>).email ?? ""),
			name: String((row as Record<string, unknown>).name ?? ""),
			gender: String((row as Record<string, unknown>).gender ?? ""),
			sexualOrientation: String(
				(row as Record<string, unknown>).sexualOrientation ?? "",
			),
			age: 18,
			latitude: Number((row as Record<string, unknown>).latitude ?? 0),
			longitude: Number((row as Record<string, unknown>).longitude ?? 0),
			country: String((row as Record<string, unknown>).country ?? ""),
			distanceKm:
				(row as Record<string, unknown>).distanceKm != null
					? Math.round(Number((row as Record<string, unknown>).distanceKm) * 10) / 10
					: null,
			photoUrls,
			...(photoThumbUrls ? { photoThumbUrls } : {}),
			bio:
				(row as Record<string, unknown>).bio == null
					? null
					: String((row as Record<string, unknown>).bio),
			isPremium: Boolean((row as Record<string, unknown>).isPremium),
			createdAt: String((row as Record<string, unknown>).createdAt ?? ""),
			updatedAt: String((row as Record<string, unknown>).updatedAt ?? ""),
			lastActiveAt: String((row as Record<string, unknown>).lastActiveAt ?? ""),
		};
	});

	const last = rows.rows[rows.rows.length - 1] as Record<string, unknown> | undefined;
	const nextCursor =
		last != null
			? `${String(last.lastActiveAt)}_${String(last.id)}`
			: null;

	return c.json({
		profiles,
		nextCursor,
		limit,
	});
});
