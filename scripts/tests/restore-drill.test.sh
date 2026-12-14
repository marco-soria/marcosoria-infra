#!/usr/bin/env bash
# Fixture test of scripts/restore-drill.sh (INF-D-031). Needs Docker; no secrets.
# Run from anywhere: bash scripts/tests/restore-drill.test.sh
set -Eeuo pipefail

# Same image as platform/postgres/docker-compose.yml.
IMAGE='pgvector/pgvector:pg18-trixie@sha256:63e9cea029fb69c2afb405eadc3e39e40d0619028d7745d203c04fd3352d3f2d'
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
SCRIPT="$ROOT/scripts/restore-drill.sh"
ID="infra-test-restore-drill-$$-${RANDOM}"
NET="${ID}-net"
PGC="${ID}-pg"
WORK=$(mktemp -d)
PASSED=0
FAILED=0

cleanup() {
  docker rm -f -v "$PGC" >/dev/null 2>&1 || true
  docker network rm "$NET" >/dev/null 2>&1 || true
  rm -rf "$WORK"
}
trap cleanup EXIT

sql() { docker exec -i "$PGC" psql -X -At -q -v ON_ERROR_STOP=1 -U postgres -d "$1"; }
dump() { docker exec "$PGC" pg_dump -Fc -U postgres -d finguard | gzip >"$1"; }
verify_exists() { [[ $(sql postgres <<<"SELECT count(*) FROM pg_database WHERE datname = 'finguard_verify';") == 1 ]]; }
drop_verify() { sql postgres <<<'DROP DATABASE IF EXISTS finguard_verify;'; }

# Runs the script with the test network; sets OUTPUT and CODE.
drill() {
  set +e
  OUTPUT=$(bash "$SCRIPT" "$@" --pg-network "$NET" 2>&1)
  CODE=$?
  set -e
}

check() {
  local name=$1 want_code=$2 want_line=$3 want_verify=$4 ok=true has=false
  [[ $CODE -eq $want_code ]] || ok=false
  grep -qF -- "$want_line" <<<"$OUTPUT" || ok=false
  verify_exists && has=true
  [[ $has == "$want_verify" ]] || ok=false
  if $ok; then
    PASSED=$((PASSED + 1))
    echo "PASS  ${name}"
  else
    FAILED=$((FAILED + 1))
    echo "FAIL  ${name} (exit ${CODE}, want ${want_code}; want '${want_line}'; finguard_verify exists: ${has}, want ${want_verify})"
    printf '      | %s\n' "${OUTPUT//$'\n'/$'\n'      | }"
  fi
}

echo "Starting ${PGC} on ${NET} ..."
docker network create "$NET" >/dev/null
docker run -d --name "$PGC" --network "$NET" \
  --label com.docker.compose.service=postgres --label com.docker.compose.project=infra-test-restore-drill \
  -e POSTGRES_HOST_AUTH_METHOD=trust "$IMAGE" >/dev/null
# The init server listens on the socket only; TCP readiness means the final server is up.
for _ in $(seq 1 60); do
  docker exec "$PGC" pg_isready -q -h 127.0.0.1 -U postgres && break
  sleep 1
done
docker exec "$PGC" pg_isready -q -h 127.0.0.1 -U postgres

sql postgres <<<'CREATE DATABASE finguard;'
sql finguard <<'SQL'
CREATE EXTENSION vector;
CREATE SCHEMA billing;
CREATE SCHEMA wolverine_q;
CREATE TABLE public.users (id int PRIMARY KEY, name text);
INSERT INTO public.users SELECT g, 'user ' || g FROM generate_series(1, 25) g;
CREATE TABLE public.empty_table (id int);
CREATE TABLE billing.invoices (id int PRIMARY KEY, embedding vector(3));
INSERT INTO billing.invoices SELECT g, ARRAY[g, g, g]::vector FROM generate_series(1, 10) g;
CREATE TABLE wolverine_q.incoming (id int);
INSERT INTO wolverine_q.incoming SELECT generate_series(1, 3);
SQL

# 1. receipt + verify -> MATCH and dropped.
drill receipt --db finguard --out "$WORK/r1.txt"
dump "$WORK/a1.sql.gz"
drill verify --db finguard --artifact "$WORK/a1.sql.gz" --receipt "$WORK/r1.txt" --drop-on-match
check "receipt + verify: MATCH and dropped" 0 "RESULT: MATCH (3 tables, 35 rows, restore" false
if ! { grep -q '^billing.invoices|10$' "$WORK/r1.txt" && grep -q '^vector|' "$WORK/r1.txt" &&
  grep -qx '\[volatile\]' "$WORK/r1.txt" && grep -q '^wolverine_q.incoming|3$' "$WORK/r1.txt"; }; then
  FAILED=$((FAILED + 1))
  echo "FAIL  receipt format"
  cat "$WORK/r1.txt"
fi

# 2. one row changes after the receipt -> MISMATCH and kept.
drill receipt --db finguard --out "$WORK/r2.txt"
sql finguard <<<'DELETE FROM public.users WHERE id = 25;'
dump "$WORK/a2.sql.gz"
drill verify --db finguard --artifact "$WORK/a2.sql.gz" --receipt "$WORK/r2.txt" --drop-on-match
check "row changed after receipt: MISMATCH and kept" 1 "RESULT: MISMATCH (1 differences)" true
grep -qF 'public.users  live=25  restored=24' <<<"$OUTPUT" || { FAILED=$((FAILED + 1)); echo "FAIL  mismatch detail"; }

# 3. existing finguard_verify -> refused (and left as it was).
drill receipt --db finguard --out "$WORK/r3.txt"
drill verify --db finguard --artifact "$WORK/a2.sql.gz" --receipt "$WORK/r3.txt" --drop-on-match
check "existing finguard_verify: refused" 1 "finguard_verify already exists" true
drop_verify

# 4. bad gzip -> refused, nothing created.
printf 'not a gzip file\n' >"$WORK/bad.sql.gz"
drill verify --db finguard --artifact "$WORK/bad.sql.gz" --receipt "$WORK/r3.txt"
check "bad gzip: refused" 1 "fails gzip -t" false

# 5. app not in the allow-list -> refused.
drill verify --db postgres --artifact "$WORK/a2.sql.gz" --receipt "$WORK/r3.txt"
check "app not in allow-list: refused" 1 "--db must be one of" false

# 6. only a volatile table changes -> MATCH, shown as information.
drill receipt --db finguard --out "$WORK/r6.txt"
sql finguard <<<'INSERT INTO wolverine_q.incoming VALUES (4);'
dump "$WORK/a6.sql.gz"
drill verify --db finguard --artifact "$WORK/a6.sql.gz" --receipt "$WORK/r6.txt" --drop-on-match
check "volatile change only: MATCH" 0 "RESULT: MATCH (3 tables, 34 rows, restore" false
grep -qF 'wolverine_q.incoming  live=3  restored=4' <<<"$OUTPUT" || { FAILED=$((FAILED + 1)); echo "FAIL  volatile detail"; }

# The live database is untouched by every verify.
[[ $(sql finguard <<<'SELECT count(*) FROM public.users;') == 24 ]] || { FAILED=$((FAILED + 1)); echo "FAIL  live database changed"; }

echo "Passed: ${PASSED}, failed: ${FAILED}"
[[ $FAILED -eq 0 ]]
