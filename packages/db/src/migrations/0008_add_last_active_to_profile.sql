ALTER TABLE "profile" ADD COLUMN IF NOT EXISTS "last_active_at" timestamp DEFAULT now() NOT NULL;--> statement-breakpoint
CREATE INDEX IF NOT EXISTS "profile_last_active_idx" ON "profile" USING btree ("last_active_at");
