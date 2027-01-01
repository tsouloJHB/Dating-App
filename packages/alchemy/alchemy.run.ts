    // 1. THIS MUST GO FIRST BEFORE ALL IMPORTS
    process.env.ALCHEMY_CI_STATE_STORE_CHECK = "false";

    import alchemy from "alchemy";
    import { Worker, R2Bucket } from "alchemy/cloudflare"; 
    import { config } from "dotenv";
    import path from "node:path";

    // Fallback environment overrides
    config({ path: path.resolve(process.cwd(), ".env") });
    config({ path: path.resolve(process.cwd(), "../../.env") });
    config({ path: path.resolve(process.cwd(), "../../apps/server/.env") });

    console.log("--- Available Environment Keys ---");
    console.log(Object.keys(process.env).filter(key => !key.startsWith("npm_")));
    console.log("----------------------------------");

    function requireEnv(name: string): string {
        const value = process.env[name] || process.env[`PLATFORM_${name}`] || process.env[`WORKER_${name}`];
        if (!value) {
            throw new Error(`Missing mandatory deployment environment variable: ${name}`);
        }
        return value;
    }

    // The worker the Flutter production build calls (see ApiConstants._productionBaseUrl).
    // Keep the name and URL together: Better Auth rejects requests when they do not match.
    const WORKER_NAME = "justhookups-server-dev";
    const WORKER_URL = `https://${WORKER_NAME}.thabangsoulo.workers.dev`;

    // Lowercase the application token here to guarantee valid lowercase resource naming cascades
    const app = await alchemy("justhookups");

    // Register the existing R2 bucket by exact name and adopt it instead of creating a new one.
    const mediaBucket = await R2Bucket("media-bucket", {
        name: "dating-site-assets",
        adopt: true,
    });
        
    export const server = await Worker("server", {
        cwd: "../../apps/server",
        entrypoint: "src/index.ts",
        name: WORKER_NAME,
        url: true,
        adopt: true,
        compatibility: "node",
        env: {
            DATABASE_URL: requireEnv("DATABASE_URL"),
            CORS_ORIGIN: requireEnv("CORS_ORIGIN"),
            BETTER_AUTH_SECRET: requireEnv("BETTER_AUTH_SECRET"),
            BETTER_AUTH_URL: WORKER_URL,
            
            // Optional by default: when unset, Google social auth is disabled.
            GOOGLE_CLIENT_ID: process.env.GOOGLE_CLIENT_ID ?? "",
            GOOGLE_CLIENT_SECRET: process.env.GOOGLE_CLIENT_SECRET ?? "",
            MEDIA_LIST_THUMB_WIDTH: process.env.MEDIA_LIST_THUMB_WIDTH ?? "180",
            GOOGLE_PLAY_SERVICE_ACCOUNT_JSON: process.env.GOOGLE_PLAY_SERVICE_ACCOUNT_JSON ?? "",
            GOOGLE_PLAY_PACKAGE_NAME: process.env.GOOGLE_PLAY_PACKAGE_NAME ?? "com.neonebula.Justhookups",
            GOOGLE_PLAY_WEBHOOK_SECRET: process.env.GOOGLE_PLAY_WEBHOOK_SECRET ?? "",

            // Push notifications (Firebase Cloud Messaging, HTTP v1 API).
            // FIREBASE_SERVICE_ACCOUNT_JSON: contents of a Firebase service-account
            // key JSON file (Firebase Console -> Project Settings -> Service
            // Accounts -> Generate new private key) for project
            // "justhookups-458d7" (the same Firebase project already wired up
            // for Google Sign-In / google-services.json). When unset, push
            // sending silently no-ops rather than erroring.
            FIREBASE_PROJECT_ID: process.env.FIREBASE_PROJECT_ID ?? "justhookups-458d7",
            FIREBASE_SERVICE_ACCOUNT_JSON: process.env.FIREBASE_SERVICE_ACCOUNT_JSON ?? "",
        },
        bindings: {
            MEDIA_BUCKET: mediaBucket,
        },
        dev: {
            port: 3000,
        },
    });

    console.log(`Server -> ${server.url}`);

    await app.finalize();