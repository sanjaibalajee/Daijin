#!/bin/bash
# TEST ONLY. Proves the row rules without Supabase or Docker.
#
# Starts a throwaway Postgres in a scratch folder, applies shim.sql, every
# migration in order, then runs ../*.sql, and applies seed.sql and the starter
# places (load_seed_places.sh) to a second database, where setup-check.sh is
# tried as well. The cluster is stopped and removed at the end.
#
#   bash backend/supabase/tests/local/run.sh
#
# DAIJIN_PG_DIR   scratch folder for the cluster (default: a new temp folder)
# DAIJIN_PG_PORT  spare port (default 54329)
# DAIJIN_PG_BIN   folder with postgres, initdb, pg_ctl and psql (default: looked
#                 for on PATH, then in /opt/homebrew/bin and the usual places)
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
port="${DAIJIN_PG_PORT:-54329}"
dir="${DAIJIN_PG_DIR:-$(mktemp -d "${TMPDIR:-/tmp}/daijin-pg.XXXXXX")}"
bin="${DAIJIN_PG_BIN:-}"
if [ -z "$bin" ]; then
  # The folder must hold the server too; libpq alone ships initdb without it.
  for candidate in "$(dirname "$(command -v postgres 2>/dev/null || echo /nowhere/postgres)")" \
    /opt/homebrew/bin /usr/local/bin /usr/lib/postgresql/*/bin; do
    if [ -x "$candidate/postgres" ] && [ -x "$candidate/initdb" ] && [ -x "$candidate/psql" ]; then
      bin="$candidate"
      break
    fi
  done
fi
if [ -z "$bin" ]; then
  echo "No Postgres server found. Set DAIJIN_PG_BIN to the folder with postgres, initdb, pg_ctl and psql." >&2
  exit 2
fi

data="$dir/data"
log="$dir/postgres.log"
mkdir -p "$dir"
rm -rf "$data"

stop() {
  "$bin/pg_ctl" -D "$data" -m immediate stop >/dev/null 2>&1 || true
  rm -rf "$data"
}
trap stop EXIT

"$bin/initdb" -D "$data" -U postgres -A trust -E UTF8 --no-sync >/dev/null
# Small on purpose: this runs next to Xcode on an 8 GB Mac.
"$bin/pg_ctl" -D "$data" -l "$log" -w start -o "\
  -p $port -c listen_addresses=127.0.0.1 -c unix_socket_directories='' \
  -c shared_buffers=16MB -c max_connections=8 -c fsync=off \
  -c autovacuum=off -c max_wal_senders=0 -c wal_level=minimal \
  -c max_worker_processes=2 -c max_parallel_workers=0" >/dev/null

# Loopback only, and only while this script runs. (A socket in the scratch
# folder would be simpler, but macOS caps socket paths at 104 characters.)
run() { "$bin/psql" -X -q -h 127.0.0.1 -p "$port" -U postgres -v ON_ERROR_STOP=1 "$@"; }

build() {
  local db="$1"
  run -d postgres -c "create database $db"
  run -d "$db" -f "$here/shim.sql"
  for migration in "$root"/migrations/*.sql; do
    echo "apply $(basename "$migration")"
    run -d "$db" -f "$migration" >/dev/null
  done
}

echo "== migrations on a clean database"
build daijin_test

echo "== seed.sql on a second database"
build daijin_seed >/dev/null
run -d daijin_seed -f "$root/seed.sql" >/dev/null
echo "seed.sql applied"

echo "== load_seed_places.sh, twice"
bash "$root/load_seed_places.sh" --print | run -d daijin_seed -A -t
bash "$root/load_seed_places.sh" --print | run -d daijin_seed -A -t
echo "starter places: $(run -d daijin_seed -A -t -c "select count(*) || ' in ' || count(distinct city) || ' cities' from public.places where provider = 'seed' and provider_place_id !~ '^demo-'")"

# The owner's own check, on a database that has the tables and the places but
# nothing of what only Supabase has.
echo "== setup-check.sh"
found="$(PATH="$bin:$PATH" SUPABASE_DB_URL="postgresql://postgres@127.0.0.1:$port/daijin_seed" bash "$root/setup-check.sh")" && {
  echo "ERROR: setup-check.sh found nothing missing"; exit 1; }
echo "$found"
for line in 'ok       the bucket moments is private' 'ok       row security is on' 'ok       [0-9]* starter places' \
  'MISSING  the job daijin-purge' 'MISSING  the Vault secret' 'MISSING  migrations'; do
  grep -q "^$line" <<<"$found" || { echo "ERROR: setup-check.sh doesn't say: $line"; exit 1; }
done
said="$(PATH="$bin:$PATH" SUPABASE_DB_URL="postgresql://postgres:made-up-password@127.0.0.1:1/x" bash "$root/setup-check.sh" 2>&1)" || true
if grep -q 'made-up-password' <<<"$said"; then echo "ERROR: setup-check.sh printed the password"; exit 1; fi

# Each file has a copy of the database to itself, so they run side by side.
failed=0
names=() jobs=()
for test in "$root"/tests/*.sql; do
  name="$(basename "$test" .sql)"
  run -d postgres -c "create database t_$name template daijin_test"
  run -d "t_$name" -A -t -f "$test" >"$dir/$name.out" 2>&1 &
  names+=("$name") jobs+=("$!")
done
for i in "${!names[@]}"; do
  name="${names[$i]}" out="$dir/${names[$i]}.out"
  echo "== $name.sql"
  if ! wait "${jobs[$i]}"; then cat "$out"; echo "ERROR: $name.sql stopped"; failed=1; continue; fi
  cat "$out"
  if grep -q '^not ok' "$out"; then failed=1; fi
  if ! grep -q '^1\.\.[0-9]' "$out"; then echo "ERROR: no plan line"; failed=1; fi
done

if [ "$failed" -ne 0 ]; then
  echo "RESULT: FAIL"
  exit 1
fi
echo "RESULT: PASS"
