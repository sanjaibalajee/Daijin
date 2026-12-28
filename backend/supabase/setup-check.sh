#!/bin/bash
# Says what of the owner's checklist (README.md) is still missing on the server,
# as far as the database can tell. Reads only, changes nothing, prints no secret.
#
#   SUPABASE_DB_URL='postgresql://postgres.<ref>:...' bash supabase/setup-check.sh
#
# (from backend/, as every command in README.md). The connection string is the
# one of the Session pooler, as for load_seed_places.sh. Ends with 1 when something is
# missing and 2 when it couldn't look.
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
places="${DAIJIN_PLACES_DIR:-$here/../../Daijin/Resources/Places}"

if [ -z "${SUPABASE_DB_URL:-}" ]; then
  echo "Set SUPABASE_DB_URL to the project's connection string (Connect > Session pooler)." >&2
  exit 2
fi
command -v psql >/dev/null || { echo "psql is not installed (brew install libpq, and put its bin folder on PATH)." >&2; exit 2; }

# psql's own complaints can repeat the connection string, password and all, so
# they are never shown.
ask() { PGCONNECT_TIMEOUT=15 psql -X -q -A -t -v ON_ERROR_STOP=1 "$SUPABASE_DB_URL" -c "$1" 2>/dev/null; }

if [ "$(ask 'select 1')" != 1 ]; then
  echo "The database doesn't answer. Check SUPABASE_DB_URL and that the project isn't paused. The direct string needs IPv6: take the one of the Session pooler." >&2
  exit 2
fi

missing=0
ok() { echo "ok       $1"; }
miss() { echo "MISSING  $1"; missing=$((missing + 1)); }
# is "<a question that answers t>" "<what is there>" "<what to do otherwise>"
is() { if [ "$(ask "$1")" = t ]; then ok "$2"; else miss "$3"; fi; }
there() { [ "$(ask "select to_regclass('$1') is not null")" = t ]; }

# "<name of the job>" "<step>"
job() {
  local name="$1" step="$2" state=""
  if there cron.job; then
    state="$(ask "select case when not active then 'is switched off' when command like '%<ref>%' then 'still says <ref>' else 'on' end from cron.job where jobname = '$name'")"
  fi
  case "$state" in
  on) ok "the job $name is scheduled" ;;
  "") miss "the job $name (step $step)" ;;
  *) miss "the job $name $state (step $step)" ;;
  esac
}

echo "== For a first test"

is "select exists (select 1 from pg_extension e join pg_namespace n on n.oid = e.extnamespace where e.extname = 'postgis' and n.nspname = 'extensions')" \
  "PostGIS is in the schema extensions" "PostGIS in the schema extensions (step 5)"

applied=""
if there supabase_migrations.schema_migrations; then
  applied="$(ask "select version from supabase_migrations.schema_migrations")"
fi
left=""
for file in "$here"/migrations/*.sql; do
  version="$(basename "$file" | cut -d_ -f1)"
  printf '%s\n' "$applied" | grep -qx "$version" || left="$left $(basename "$file" .sql)"
done
if [ -z "$left" ]; then ok "every migration is applied"; else miss "migrations (step 6):$left"; fi

is "select count(*) = 0 and to_regclass('public.visits') is not null from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname in ('public', 'private') and c.relkind = 'r' and not c.relrowsecurity" \
  "row security is on for every table" "row security on every table (step 6)"

if there storage.buckets; then
  is "select exists (select 1 from storage.buckets where id = 'moments' and not public and file_size_limit = 1048576 and allowed_mime_types = array['image/jpeg'])" \
    "the bucket moments is private, 1 MB, JPEG" "a private bucket moments, 1 MB, image/jpeg only (step 6)"
else
  miss "a private bucket moments, 1 MB, image/jpeg only (step 6)"
fi

wanted="$(cat "$places"/places-*.json 2>/dev/null | grep -o '"id"' | wc -l | tr -d ' ')"
loaded=0
if there public.places; then
  loaded="$(ask "select count(*) from public.places where provider = 'seed' and provider_place_id !~ '^demo-'")"
fi
if [ "$wanted" -gt 0 ] && [ "${loaded:-0}" -ge "$wanted" ]; then
  ok "$loaded starter places are loaded"
else
  miss "starter places: ${loaded:-0} of $wanted (step 7)"
fi

is "select exists (select 1 from pg_extension where extname = 'pg_cron')" "pg_cron is on" "the extension pg_cron (step 8)"
is "select exists (select 1 from pg_extension where extname = 'pg_net')" "pg_net is on" "the extension pg_net (step 8)"
if there vault.secrets; then
  # Only its name. What it holds isn't read.
  is "select exists (select 1 from vault.secrets where name = 'daijin_secret_key')" \
    "Vault has daijin_secret_key" "the Vault secret daijin_secret_key (step 8)"
else
  miss "the Vault secret daijin_secret_key (step 8)"
fi
job daijin-push 13

echo
echo "== Before anybody you don't know joins"

job daijin-purge 11
job daijin-sweep 11
job daijin-reports 12
if there cron.job_run_details; then
  failed="$(ask "select string_agg(j.jobname, ' ') from cron.job j join lateral (select d.status from cron.job_run_details d where d.jobid = j.jobid order by d.start_time desc limit 1) l on true where j.jobname like 'daijin-%' and l.status = 'failed'")"
  [ -z "$failed" ] || miss "a last run that worked, of: $failed (select * from cron.job_run_details order by start_time desc limit 20)"
fi
if there net._http_response; then
  refused="$(ask "select count(*) from net._http_response where status_code >= 400 or status_code is null")"
  [ "${refused:-0}" = 0 ] || miss "good answers from the functions: $refused calls failed in the last hours (select status_code, content from net._http_response order by created desc limit 20)"
fi

is "select exists (select 1 from pg_trigger t join pg_proc p on p.oid = t.tgfoid join pg_namespace n on n.oid = p.pronamespace where t.tgrelid = to_regclass('public.reports') and not t.tgisinternal and n.nspname = 'supabase_functions')" \
  "a webhook watches the table reports" "the webhook on the table reports (step 12)"

cat <<'TEXT'

== What the database can't tell. Look yourself
- Functions are deployed, and their secrets are set (steps 9 and 10):  supabase functions list; supabase secrets list
- Sign-in: Apple is on and lets in users without an email; email and anonymous sign-ins are off (step 3)
- An asymmetric signing key is in use (step 4)
- Data API: only the schema public is exposed (step 14)
TEXT

echo
if [ "$missing" -eq 0 ]; then
  echo "Nothing is missing that the database can tell."
else
  echo "$missing missing."
  exit 1
fi
