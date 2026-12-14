#!/usr/bin/env bash
# Restore drill: prove that one database backup restores, table by table (INF-D-030).
# Owner-run on the VPS: sudo bash scripts/restore-drill.sh --help
set -Eeuo pipefail

ALLOWED_APPS=(finguard vestalign veritier)
PG_NETWORK=finguard-db-net
VOLATILE_RE='^wolverine'
MODE=''
DB=''
OUT=''
ARTIFACT=''
RECEIPT=''
DROP_ON_MATCH=false
PG=''
TARGET=''
CREATED=false
TMP=''

usage() {
  cat <<'EOF'
Usage:
  restore-drill.sh receipt --db <app> --out <file> [options]
  restore-drill.sh verify  --db <app> --artifact <path.sql.gz> --receipt <file> [--drop-on-match] [options]
  restore-drill.sh --help

Proves that a backup of <app> restores with the same tables and row counts as the live database.
Run it on the VPS as root (sudo bash scripts/restore-drill.sh ...). Every SQL runs as the role postgres
inside the platform postgres container over its local socket; no password is used.

Modes:
  receipt   Reads the LIVE database <app> (read only, one REPEATABLE READ snapshot) and writes a receipt:
            UTC timestamp, server version, extensions (name|version) and one line per base table in every
            non-system schema, schema.table|<exact count(*)>, sorted. Tables in schemas matching the volatile
            regex go to a separate [volatile] section.
  verify    Restores the artifact into the scratch database <app>_verify and compares it with the receipt.
            Guards (checked before anything is created): <app> in the allow-list, the receipt is for <app>,
            <app>_verify does not exist, the artifact is non-empty and passes gzip -t.
            Restore: gzip -dc | pg_restore -U postgres -d <app>_verify --no-owner --no-acl --exit-on-error
            --single-transaction. Compares [extensions] and [tables]; prints [volatile] side by side as
            information only. Never connects to <app> itself.
            Prints RESULT: MATCH (<n> tables, <total rows> rows, restore <s> s) or RESULT: MISMATCH (<n> differences).
            On MATCH with --drop-on-match, drops <app>_verify. On MISMATCH or any error, keeps <app>_verify for
            diagnosis and exits 1.

Options:
  --db <app>                     finguard, vestalign or veritier.
  --out <file>                   receipt: where to write the receipt.
  --artifact <path.sql.gz>       verify: the backup object (gzip of pg_dump -Fc).
  --receipt <file>               verify: the receipt taken from the live database before the backup.
  --drop-on-match                verify: drop <app>_verify when the result is MATCH.
  --volatile-schema-regex <re>   Schemas whose tables are information only. Default: ^wolverine
  --pg-network <name>            Network that selects the platform postgres container. Default: finguard-db-net
  -h, --help                     Show this help.

Container selection: running containers with label com.docker.compose.service=postgres on --pg-network, minus
any whose name contains "dokploy". Exactly one must match, otherwise the script exits 1.

Output holds table names and counts only, never row data. Exit code: 0 on MATCH (verify) or success (receipt),
1 otherwise.
EOF
}

die() {
  echo "ERROR: $*" >&2
  exit 1
}

on_err() {
  # Inside $(...) the parent reports the failure; print once.
  [[ $BASH_SUBSHELL -eq 0 ]] || exit 1
  if $CREATED; then
    echo "ERROR: failed at line $1; kept ${TARGET} for diagnosis." >&2
  else
    echo "ERROR: failed at line $1." >&2
  fi
  exit 1
}
trap 'on_err $LINENO' ERR
trap '[[ -z $TMP ]] || rm -f "$TMP"' EXIT

parse_args() {
  [[ $# -gt 0 ]] || { usage; exit 1; }
  case $1 in
    -h | --help) usage; exit 0 ;;
    receipt | verify) MODE=$1; shift ;;
    *) die "unknown mode '$1' (see --help)" ;;
  esac
  while [[ $# -gt 0 ]]; do
    case $1 in
      --db) DB=${2:-}; shift 2 ;;
      --out) OUT=${2:-}; shift 2 ;;
      --artifact) ARTIFACT=${2:-}; shift 2 ;;
      --receipt) RECEIPT=${2:-}; shift 2 ;;
      --drop-on-match) DROP_ON_MATCH=true; shift ;;
      --volatile-schema-regex) VOLATILE_RE=${2:-}; shift 2 ;;
      --pg-network) PG_NETWORK=${2:-}; shift 2 ;;
      -h | --help) usage; exit 0 ;;
      *) die "unknown option '$1' (see --help)" ;;
    esac
  done
  local app ok=false
  for app in "${ALLOWED_APPS[@]}"; do [[ $DB == "$app" ]] && ok=true; done
  $ok || die "--db must be one of: ${ALLOWED_APPS[*]} (got '${DB}')"
  [[ -n $VOLATILE_RE ]] || die "--volatile-schema-regex must not be empty"
  [[ -n $PG_NETWORK ]] || die "--pg-network must not be empty"
  if [[ $MODE == receipt ]]; then
    [[ -n $OUT ]] || die "receipt needs --out <file>"
  else
    [[ -n $ARTIFACT && -n $RECEIPT ]] || die "verify needs --artifact <path.sql.gz> and --receipt <file>"
  fi
}

find_pg() {
  local rows count
  rows=$(docker ps --filter label=com.docker.compose.service=postgres --filter "network=${PG_NETWORK}" \
    --format '{{.ID}} {{.Names}}' | grep -iv dokploy || true)
  count=$(printf '%s' "$rows" | grep -c . || true)
  [[ $count -eq 1 ]] || die "expected exactly one postgres container on ${PG_NETWORK}, found ${count}: ${rows//$'\n'/, }"
  PG=${rows%% *}
}

psql_db() {
  local db=$1
  shift
  docker exec -i "$PG" psql -X -At -q -v ON_ERROR_STOP=1 -U postgres -d "$db" "$@"
}

# Writes a receipt of database $1 to file $2 from one REPEATABLE READ snapshot.
build_receipt() {
  local db=$1 out=$2
  {
    echo "database: ${db}"
    echo "taken_utc: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    psql_db "$db" -v volatile="$VOLATILE_RE" <<'SQL'
BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY;
SELECT 'server_version: ' || current_setting('server_version');
SELECT '[extensions]';
SELECT extname || '|' || extversion FROM pg_extension ORDER BY extname COLLATE "C";
WITH t AS (
  SELECT n.nspname ~ :'volatile' AS volatile,
         format('%I.%I', n.nspname, c.relname) || '|' ||
         (xpath('/row/c/text()',
                query_to_xml(format('SELECT count(*) AS c FROM %I.%I', n.nspname, c.relname), false, true, '')))[1]::text AS line
  FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE c.relkind = 'r'
    AND n.nspname NOT IN ('pg_catalog', 'information_schema')
    AND n.nspname !~ '^pg_(toast|temp)'
)
SELECT x FROM (
  SELECT 0 AS s, '[tables]' AS x
  UNION ALL SELECT 1, line FROM t WHERE NOT volatile
  UNION ALL SELECT 2, '[volatile]'
  UNION ALL SELECT 3, line FROM t WHERE volatile
) u
ORDER BY s, x COLLATE "C";
COMMIT;
SQL
  } >"$out"
}

# Prints the key|value lines of section $1 in receipt $2.
section() {
  awk -v want="[$1]" '/^\[/ { on = ($0 == want); next } on' "$2"
}

# Joins section $1 of receipts $2 (live) and $3 (restored) by key; mode "diff" prints only differing keys.
compare() {
  awk -F'|' -v mode="$4" '
    FILENAME == ARGV[1] { live[$1] = $2; keys[$1]; next }
    { rest[$1] = $2; keys[$1] }
    END {
      for (k in keys) {
        l = (k in live) ? live[k] : "-"
        r = (k in rest) ? rest[k] : "-"
        if (mode == "all" || l != r) printf "  %s  live=%s  restored=%s\n", k, l, r
      }
    }' <(section "$1" "$2") <(section "$1" "$3") | LC_ALL=C sort
}

db_exists() {
  [[ $(psql_db postgres -v t="$1" <<<"SELECT count(*) FROM pg_database WHERE datname = :'t';") != 0 ]]
}

do_receipt() {
  # Written next to --out and renamed, so a failed run leaves no partial receipt.
  build_receipt "$DB" "${OUT}.partial"
  mv -f "${OUT}.partial" "$OUT"
  echo "Receipt for ${DB} written to ${OUT}: $(section tables "$OUT" | wc -l) tables, $(section volatile "$OUT" | wc -l) volatile."
}

do_verify() {
  TARGET="${DB}_verify"
  [[ -f $RECEIPT ]] || die "receipt not found: ${RECEIPT}"
  [[ $(head -n 1 "$RECEIPT") == "database: ${DB}" ]] || die "receipt ${RECEIPT} is not a receipt of ${DB}"
  [[ -s $ARTIFACT ]] || die "artifact missing or empty: ${ARTIFACT}"
  gzip -t "$ARTIFACT" 2>/dev/null || die "artifact fails gzip -t: ${ARTIFACT}"
  ! db_exists "$TARGET" || die "${TARGET} already exists: inspect it, drop it by hand, then retry"

  psql_db postgres -v t="$TARGET" <<<'CREATE DATABASE :"t" OWNER postgres;'
  CREATED=true
  echo "Created ${TARGET}; restoring $(basename "$ARTIFACT") ..."
  local start=$SECONDS
  # shortcut: hides CONTEXT/DETAIL lines (they can quote row data); the error line itself is kept.
  gzip -dc "$ARTIFACT" | docker exec -i "$PG" pg_restore -U postgres -d "$TARGET" \
    --no-owner --no-acl --exit-on-error --single-transaction 2> >(grep -Ev '^(CONTEXT|DETAIL|LINE [0-9]+):' >&2)
  local seconds=$((SECONDS - start))

  TMP=$(mktemp)
  build_receipt "$TARGET" "$TMP"
  local diffs n
  diffs=$( { compare extensions "$RECEIPT" "$TMP" diff; compare tables "$RECEIPT" "$TMP" diff; } )
  n=$(printf '%s' "$diffs" | grep -c . || true)

  echo "Live receipt: $(sed -n 2p "$RECEIPT")"
  echo "Volatile (information only):"
  compare volatile "$RECEIPT" "$TMP" all
  if [[ $n -eq 0 ]]; then
    local tables rows
    tables=$(section tables "$TMP" | wc -l)
    rows=$(section tables "$TMP" | awk -F'|' '{ s += $2 } END { print s + 0 }')
    echo "RESULT: MATCH (${tables} tables, ${rows} rows, restore ${seconds} s)"
    if $DROP_ON_MATCH; then
      psql_db postgres -v t="$TARGET" <<<'DROP DATABASE :"t";'
      echo "Dropped ${TARGET}."
    else
      echo "Kept ${TARGET} (no --drop-on-match)."
    fi
  else
    echo "Differences (extensions and tables):"
    echo "$diffs"
    echo "RESULT: MISMATCH (${n} differences)"
    echo "Kept ${TARGET} for diagnosis."
    exit 1
  fi
}

parse_args "$@"
find_pg
if [[ $MODE == receipt ]]; then do_receipt; else do_verify; fi
