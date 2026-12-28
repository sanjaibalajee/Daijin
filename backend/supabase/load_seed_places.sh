#!/bin/bash
# Loads the starter places the app ships into the database, as the owner.
#
# Phones can point at a starter place by its id but can never make or rename
# one (migration part 7), so the catalogue has to be here before the first
# visit is shared, and again whenever a places file changes.
#
# From the folder backend/, like everything in README.md:
#
#   SUPABASE_DB_URL='postgresql://postgres.<ref>:...' bash supabase/load_seed_places.sh
#   bash supabase/load_seed_places.sh --print | psql "$SUPABASE_DB_URL"
#
# The connection string is the one of the Session pooler (Dashboard > Connect), as
# the direct one needs IPv6. It signs in as the database owner. Keep it out of the repository and out of any
# log. Each file is sent whole to public.load_seed_places(), which only the
# owner and the service role may call. Running it twice changes nothing.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
places="${DAIJIN_PLACES_DIR:-$here/../../Daijin/Resources/Places}"

statements() {
  local file found=0
  for file in "$places"/places-*.json; do
    [ -f "$file" ] || continue
    found=1
    # A dollar-quoted string: the file goes in untouched, whatever it holds.
    if grep -q 'daijin_places_file' "$file"; then
      echo "$(basename "$file") holds the quoting tag; not loading it." >&2
      exit 2
    fi
    printf '%s\n' "select 'loaded ' || public.load_seed_places(\$daijin_places_file\$"
    cat "$file"
    printf '%s\n' "\$daijin_places_file\$::jsonb) || ' from $(basename "$file")';"
  done
  if [ "$found" -eq 0 ]; then
    echo "No places-*.json in $places" >&2
    exit 2
  fi
}

if [ "${1:-}" = "--print" ]; then
  statements
  exit 0
fi

if [ -z "${SUPABASE_DB_URL:-}" ]; then
  echo "Set SUPABASE_DB_URL to the project's direct connection string, or use --print." >&2
  exit 2
fi
statements | psql -X -q -A -t -v ON_ERROR_STOP=1 "$SUPABASE_DB_URL"
