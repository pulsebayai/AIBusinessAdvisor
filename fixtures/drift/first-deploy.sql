-- Synthetic (01b A9 R2): shape of `supabase db diff` (CLI 3.7.0) on a dev project with none of the
-- 01a schemas: migrations shadow -> target, so every object in the files appears as a DROP.
-- Object names are this repo's own 01a migration objects; no data, no hosted identifiers.
SET check_function_bodies = false;

DROP POLICY "business_select_member" ON "app"."business";

ALTER TABLE "app"."membership" DROP CONSTRAINT "membership_business_id_fkey";

ALTER TABLE "app"."membership" DROP CONSTRAINT "membership_user_id_fkey";

DROP FUNCTION IF EXISTS "app"."is_member"("p_business_id" uuid, "p_roles" "app"."member_role"[]);

DROP FUNCTION IF EXISTS "app"."set_updated_at"();

DROP FUNCTION IF EXISTS "metrics"."today_header"("p_business_id" uuid);

DROP TABLE "app"."membership";

DROP TABLE "app"."business";

DROP TYPE "app"."member_role";

DROP TYPE "app"."business_type";

DROP TYPE "app"."sector";

DROP SCHEMA "app";

DROP SCHEMA "metrics";

DROP SCHEMA "cdm";

DROP SCHEMA "src_tally";
