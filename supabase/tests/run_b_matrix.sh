#!/usr/bin/env bash
set -euo pipefail

# Automated B-01..B-18 Ephemeral DB, Concurrency, Auth/PostgREST & Edge Function Test Runner.
# SAFETY: Strictly parses DATABASE_URL hostname (loopback only, rejects host/hostaddr/service
# query overrides and libpq PGHOST/PGHOSTADDR/PGSERVICE overrides) and runs red-proof DDL
# exclusively inside transactional BEGIN ... ROLLBACK sessions.
#
# Usage:
#   supabase/tests/run_b_matrix.sh [--bootstrap] [--red-proof] [--skip-http]
#
# Prerequisites (local or CI):
#   - Docker running + `supabase start` (or `--bootstrap` after `supabase start`)
#   - `psql`, `curl`, `jq`, `deno`, `supabase`, `python3`

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$REPO_ROOT"

# Prevent ambient libpq environment variables from overriding target host
unset PGHOST PGHOSTADDR PGSERVICE PGPASSFILE

BOOTSTRAP=0
RED_PROOF=0
SKIP_HTTP=0
EPHEMERAL_PROJECT_REF="${EPHEMERAL_PROJECT_REF:-ci-ephemeral-ref}"
TEMP_MIGRATION_FILE=""
CREATED_TEMP_MIGRATION=0
CREATED_MIGRATIONS_DIR=0
L1_FIXTURES_SEEDED=0
L1_U1="00000000-0000-4000-8000-a10000000001"
L1_U2="00000000-0000-4000-8000-a10000000002"
L1_U3="00000000-0000-4000-8000-a10000000003"
L1_U4="00000000-0000-4000-8000-a10000000004"
L1_U5="00000000-0000-4000-8000-a10000000005"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --bootstrap) BOOTSTRAP=1 ;;
    --red-proof) RED_PROOF=1 ;;
    --skip-http) SKIP_HTTP=1 ;;
    -h|--help)
      sed -n '3,16p' "$0"
      exit 0
      ;;
    *)
      echo "Unknown flag: $1" >&2
      exit 2
      ;;
  esac
  shift
done

cleanup() {
  if [[ "$L1_FIXTURES_SEEDED" -eq 1 && -n "${DATABASE_URL:-}" ]]; then
    psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -q <<SQL >/dev/null 2>&1 || true
      delete from auth.users where id in ('${L1_U1}', '${L1_U2}', '${L1_U3}', '${L1_U4}', '${L1_U5}');
SQL
    L1_FIXTURES_SEEDED=0
  fi
  if [[ "$CREATED_TEMP_MIGRATION" -eq 1 && -n "$TEMP_MIGRATION_FILE" && -f "$TEMP_MIGRATION_FILE" ]]; then
    rm -f "$TEMP_MIGRATION_FILE"
  fi
  if [[ "$CREATED_MIGRATIONS_DIR" -eq 1 && -d "$REPO_ROOT/supabase/migrations" ]]; then
    rmdir "$REPO_ROOT/supabase/migrations" 2>/dev/null || true
  fi
}
trap cleanup EXIT

fail() {
  echo "B-MATRIX FAIL: $*" >&2
  exit 1
}

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || fail "Required command not found: $1"
}

check_local_db_url() {
  require_cmd python3
  python3 - "$1" <<'PY' || fail "Refusing to run against non-local or unsafe DATABASE_URL (hard rule: never prod/remote)"
import sys
from urllib.parse import urlparse, parse_qs

url = sys.argv[1]
parsed = urlparse(url)
if parsed.scheme not in ("postgres", "postgresql"):
    sys.exit(1)

host = (parsed.hostname or "").lower()
if host not in ("127.0.0.1", "localhost", "::1"):
    sys.exit(1)

# Reject multi-host netlocs (e.g. localhost,prod.supabase.co)
netloc_no_auth = parsed.netloc.rsplit("@", 1)[-1]
if "," in netloc_no_auth:
    sys.exit(1)

# Reject libpq query parameters that can redirect the connection away from loopback
qs = {k.lower() for k in parse_qs(parsed.query, keep_blank_values=True).keys()}
forbidden_params = {"host", "hostaddr", "service", "passfile", "target_session_attrs"}
if qs & forbidden_params:
    sys.exit(1)
PY
}

if [[ -n "${DATABASE_URL:-}" ]]; then
  check_local_db_url "$DATABASE_URL"
fi

require_cmd psql
require_cmd deno

# Load connection details from local `supabase status` unless explicitly supplied
if [[ -z "${DATABASE_URL:-}" ]]; then
  require_cmd supabase
  STATUS_ENV="$(supabase status -o env 2>/dev/null || true)"
  [[ -n "$STATUS_ENV" ]] || fail "Local Supabase is not running. Run 'supabase start' first."
  eval "$(echo "$STATUS_ENV" | grep -E '^(API_URL|DB_URL|ANON_KEY|SERVICE_ROLE_KEY)=')"
  DATABASE_URL="${DB_URL:-}"
fi

[[ -n "${DATABASE_URL:-}" ]] || fail "DATABASE_URL could not be resolved"
check_local_db_url "$DATABASE_URL"

if [[ "$BOOTSTRAP" -eq 1 ]]; then
  require_cmd supabase
  echo "==> Bootstrapping ephemeral DB from docs/supabase_schema.sql (ref=${EPHEMERAL_PROJECT_REF})..."
  if [[ -d "$REPO_ROOT/supabase/migrations" ]]; then
    shopt -s nullglob
    existing_migrations=("$REPO_ROOT/supabase/migrations"/*.sql)
    shopt -u nullglob
    if [[ ${#existing_migrations[@]} -gt 0 ]]; then
      fail "supabase/migrations/ already contains SQL files; refusing to overwrite or mix with --bootstrap"
    fi
  else
    mkdir -p "$REPO_ROOT/supabase/migrations"
    CREATED_MIGRATIONS_DIR=1
  fi

  TEMP_MIGRATION_FILE="$REPO_ROOT/supabase/migrations/20260101000000_ci_ephemeral_$$.sql"
  [[ ! -e "$TEMP_MIGRATION_FILE" ]] || fail "Refusing to overwrite existing file: $TEMP_MIGRATION_FILE"
  sed "s/REPLACE_ME_PROJECT_REF/${EPHEMERAL_PROJECT_REF}/g" \
    "$REPO_ROOT/docs/supabase_schema.sql" > "$TEMP_MIGRATION_FILE"
  CREATED_TEMP_MIGRATION=1

  supabase db reset --no-seed

  rm -f "$TEMP_MIGRATION_FILE"
  CREATED_TEMP_MIGRATION=0
  if [[ "$CREATED_MIGRATIONS_DIR" -eq 1 ]]; then
    rmdir "$REPO_ROOT/supabase/migrations" 2>/dev/null || true
    CREATED_MIGRATIONS_DIR=0
  fi
fi

run_normal_sql_test() {
  local file="$1"
  local sentinel="$2"
  echo "  -> Running $file"
  local out
  if ! out="$(psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f "$file" 2>&1)"; then
    echo "$out" >&2
    fail "$file exited non-zero"
  fi
  if echo "$out" | grep -qE '(^|[^A-Za-z])FAIL([^A-Za-z]|$)'; then
    echo "$out" >&2
    fail "$file reported a FAIL message"
  fi
  if ! echo "$out" | grep -qF "$sentinel"; then
    echo "$out" >&2
    fail "$file did not emit expected PASS sentinel: $sentinel"
  fi
}

run_rollback_sentinel_sql_test() {
  local file="$1"
  local sentinel="$2"
  local rewrite_ref="${3:-0}"
  echo "  -> Running $file (rollback-sentinel mode)"
  local out
  if [[ "$rewrite_ref" -eq 1 ]]; then
    out="$(sed "s/pfyswwiwbzbzkiuignxw/${EPHEMERAL_PROJECT_REF}/g" "$file" | psql "$DATABASE_URL" 2>&1 || true)"
  else
    out="$(psql "$DATABASE_URL" -f "$file" 2>&1 || true)"
  fi
  if echo "$out" | grep -qE 'ERROR:.*FAIL|NOTICE:.*FAIL'; then
    echo "$out" >&2
    fail "$file reported a FAIL"
  fi
  if ! echo "$out" | grep -qF "$sentinel"; then
    echo "$out" >&2
    fail "$file did not emit expected PASS sentinel: $sentinel"
  fi
}

echo "==> Layer 1: SQL trigger guards, RLS, and B-01..B-18 negative suites..."
run_normal_sql_test "docs/ci/assert_trigger_guards.sql" "TASK 4b PASS"
run_normal_sql_test "supabase/tests/b_matrix_ci.sql" "B-MATRIX CI PASS"
run_rollback_sentinel_sql_test "supabase/tests/024_safechat_corpus_test.sql" "024 PASS (all writes rolled back)"

# Seed 5 temporary approved non-admin fixtures (1 mentor + 4 students) required by staging-style
# rollback-sentinel tests 026/028/034/035/037, then remove them cleanly before 038 (last-admin tests).
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -q <<SQL
  begin;
  delete from auth.users where id in ('${L1_U1}', '${L1_U2}', '${L1_U3}', '${L1_U4}', '${L1_U5}');
  insert into auth.users (id, aud, role, email, raw_user_meta_data, created_at, updated_at)
  values
    ('${L1_U1}', 'authenticated', 'authenticated', 'l1.mentor@example.test',   '{"full_name":"L1 Mentor"}'::jsonb,   now() - interval '5 minutes', now()),
    ('${L1_U2}', 'authenticated', 'authenticated', 'l1.student1@example.test', '{"full_name":"L1 Student1"}'::jsonb, now() - interval '4 minutes', now()),
    ('${L1_U3}', 'authenticated', 'authenticated', 'l1.student2@example.test', '{"full_name":"L1 Student2"}'::jsonb, now() - interval '3 minutes', now()),
    ('${L1_U4}', 'authenticated', 'authenticated', 'l1.student3@example.test', '{"full_name":"L1 Student3"}'::jsonb, now() - interval '2 minutes', now()),
    ('${L1_U5}', 'authenticated', 'authenticated', 'l1.student4@example.test', '{"full_name":"L1 Student4"}'::jsonb, now() - interval '1 minute',  now());
  select set_config('request.jwt.claims', '{"role":"service_role"}', true);
  update public.profiles
     set role = 'mentor', status = 'approved', edu_verified = true, edu_email = 'l1.mentor@tum.de', accept_async = true
   where id = '${L1_U1}';
  update public.profiles
     set role = 'student', status = 'approved'
   where id in ('${L1_U2}', '${L1_U3}', '${L1_U4}', '${L1_U5}');
  commit;
SQL
L1_FIXTURES_SEEDED=1

run_rollback_sentinel_sql_test "supabase/tests/026_revoke_direct_chat_insert_test.sql" "026 PASS (all writes rolled back)"
run_rollback_sentinel_sql_test "supabase/tests/028_revoke_direct_booking_insert_test.sql" "028 PASS (all writes rolled back)"
run_rollback_sentinel_sql_test "supabase/tests/029_storage_limits_delete_and_usage_test.sql" "029 PASS (all writes rolled back)" 1
run_normal_sql_test "supabase/tests/031_edu_otp_atomic_test.sql" "B-11 PASS: issue_edu_otp_code, sybil limit, uniqueness pre-check, attempt cap (<=5), and digest compare passed"
run_rollback_sentinel_sql_test "supabase/tests/034_mentor_verification_gate_test.sql" "B-16 PASS (all writes rolled back)" 1
run_rollback_sentinel_sql_test "supabase/tests/035_rejected_pending_rls_and_oracle_test.sql" "B-035 PASS (all writes rolled back)"
run_rollback_sentinel_sql_test "supabase/tests/036_restrict_avatars_select_policy_test.sql" "B-036 PASS (all writes rolled back)"
run_normal_sql_test "supabase/tests/037_mod_create_review_and_revoke_direct_insert_test.sql" "037 PASS (all writes rolled back)"

psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -q <<SQL
  delete from auth.users where id in ('${L1_U1}', '${L1_U2}', '${L1_U3}', '${L1_U4}', '${L1_U5}');
SQL
L1_FIXTURES_SEEDED=0

run_normal_sql_test "supabase/tests/038_account_deletion_test.sql" "PASS: All Migration 038"
run_normal_sql_test "supabase/tests/039_security_audit_hardening_test.sql" "B-039 PASS (all writes rolled back)"
run_normal_sql_test "supabase/tests/040_disable_video_and_concierge_tiers_test.sql" "B-040 PASS (all writes rolled back)"
run_normal_sql_test "supabase/tests/041_mentor_id_retention_purge_test.sql" "B-041 PASS (all writes rolled back)"

echo "==> Layer 2: Multi-connection concurrency tests (B-05 overlap & B-11 OTP race)..."
C_STU1="00000000-0000-4000-8000-c00000000001"
C_STU2="00000000-0000-4000-8000-c00000000002"
C_MEN1="00000000-0000-4000-8000-c00000000003"
C_OTP_EMAIL="b11.race@tum.de"
C_SLOT="2028-06-15T10:00:00Z"

cleanup_concurrency_fixtures() {
  psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -q <<SQL || true
    delete from public.bookings where mentor_id = '${C_MEN1}';
    delete from public.edu_otp_codes where user_id = '${C_STU1}';
    delete from auth.users where id in ('${C_STU1}', '${C_STU2}', '${C_MEN1}');
SQL
}

psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -q <<SQL
  begin;
  delete from public.bookings where mentor_id = '${C_MEN1}';
  delete from public.edu_otp_codes where user_id = '${C_STU1}';
  delete from auth.users where id in ('${C_STU1}', '${C_STU2}', '${C_MEN1}');
  insert into auth.users (id, aud, role, email, raw_user_meta_data, created_at, updated_at)
  values
    ('${C_STU1}', 'authenticated', 'authenticated', 'b5.stu1@example.test', '{"full_name":"Conc Stu1"}'::jsonb, now(), now()),
    ('${C_STU2}', 'authenticated', 'authenticated', 'b5.stu2@example.test', '{"full_name":"Conc Stu2"}'::jsonb, now(), now()),
    ('${C_MEN1}', 'authenticated', 'authenticated', 'b5.men1@example.test', '{"full_name":"Conc Men1"}'::jsonb, now(), now());
  select set_config('request.jwt.claims', '{"role":"service_role"}', true);
  update public.profiles set role = 'student', status = 'approved' where id in ('${C_STU1}', '${C_STU2}');
  update public.profiles set role = 'mentor', status = 'approved', edu_verified = true, edu_email = 'b5.men1@tum.de', accept_async = true where id = '${C_MEN1}';
  commit;
SQL

# B-05: 2 simultaneous booking attempts on the same mentor + slot
B05_TMP="$(mktemp -d)"
psql "$DATABASE_URL" -Atc "SELECT set_config('request.jwt.claims','{\"role\":\"service_role\"}',true); SELECT (public.mod_create_booking('${C_STU1}','${C_MEN1}','Async Q&A','${C_SLOT}','Slot','Race 1',0)).id;" >"$B05_TMP/r1.out" 2>"$B05_TMP/r1.err" &
PID1=$!
psql "$DATABASE_URL" -Atc "SELECT set_config('request.jwt.claims','{\"role\":\"service_role\"}',true); SELECT (public.mod_create_booking('${C_STU2}','${C_MEN1}','Async Q&A','${C_SLOT}','Slot','Race 2',0)).id;" >"$B05_TMP/r2.out" 2>"$B05_TMP/r2.err" &
PID2=$!
wait "$PID1" || true
wait "$PID2" || true
BOOKING_COUNT="$(psql "$DATABASE_URL" -Atc "SELECT count(*) FROM public.bookings WHERE mentor_id = '${C_MEN1}';")"
rm -rf "$B05_TMP"
if [[ "$BOOKING_COUNT" -ne 1 ]]; then
  cleanup_concurrency_fixtures
  fail "B-05 concurrency FAIL: expected exactly 1 booking, got ${BOOKING_COUNT}"
fi
echo "    B-05 concurrent double-book PASS (exactly 1 row committed)"

# B-11a: 10 parallel OTP sends -> exactly 1 active code
PIDS=()
for i in $(seq 1 10); do
  HASH="$(printf '%064x' "$i")"
  psql "$DATABASE_URL" -Atc "SELECT set_config('request.jwt.claims','{\"role\":\"service_role\"}',true); SELECT public.issue_edu_otp_code('${C_STU1}','${C_OTP_EMAIL}','${HASH}', now() + interval '10 minutes');" >/dev/null 2>&1 &
  PIDS+=($!)
done
for p in "${PIDS[@]}"; do wait "$p" || true; done
ACTIVE_CODES="$(psql "$DATABASE_URL" -Atc "SELECT count(*) FROM public.edu_otp_codes WHERE user_id = '${C_STU1}' AND edu_email = '${C_OTP_EMAIL}' AND consumed_at IS NULL;")"
if [[ "$ACTIVE_CODES" -ne 1 ]]; then
  cleanup_concurrency_fixtures
  fail "B-11 parallel send FAIL: expected 1 active code, got ${ACTIVE_CODES}"
fi

# B-11b: 25 parallel wrong OTP guesses -> attempts MUST stay <= 5 (exact 5)
PIDS=()
for i in $(seq 1 25); do
  psql "$DATABASE_URL" -Atc "SELECT set_config('request.jwt.claims','{\"role\":\"service_role\"}',true); SELECT public.consume_otp_attempt('${C_STU1}','${C_OTP_EMAIL}', repeat('f', 64));" >/dev/null 2>&1 &
  PIDS+=($!)
done
for p in "${PIDS[@]}"; do wait "$p" || true; done
MAX_ATTEMPTS="$(psql "$DATABASE_URL" -Atc "SELECT max(attempts) FROM public.edu_otp_codes WHERE user_id = '${C_STU1}' AND edu_email = '${C_OTP_EMAIL}';")"
cleanup_concurrency_fixtures
if [[ "$MAX_ATTEMPTS" -gt 5 || "$MAX_ATTEMPTS" -lt 1 ]]; then
  fail "B-11 parallel guess FAIL: expected attempts in 1..5, got ${MAX_ATTEMPTS}"
fi
echo "    B-11 concurrent OTP race PASS (active_codes=1, max_attempts=${MAX_ATTEMPTS} <= 5)"

if [[ "$SKIP_HTTP" -eq 0 && -n "${API_URL:-}" && -n "${ANON_KEY:-}" && -n "${SERVICE_ROLE_KEY:-}" ]]; then
  require_cmd curl
  require_cmd jq
  echo "==> Layer 3: Live GoTrue Auth & PostgREST API checks (B-12, B-13, B-14, B-15)..."

  # B-14a: Password policy checks proving length >= 8 AND lower_upper_letters_digits enforcement
  # (7-char mixed password would pass Supabase's old default 6; 10-char lowercase/uppercase-only
  # passwords prove character-class complexity is enforced.)
  for bad_case in "short7:Abcdef1" "nolower:ABCDEFGH12" "noupper:abcdefgh12" "nodigit:Abcdefghij"; do
    label="${bad_case%%:*}"
    pw="${bad_case#*:}"
    WEAK_CODE="$(curl -sS -o /dev/null -w '%{http_code}' -X POST "${API_URL}/auth/v1/signup" \
      -H "apikey: ${ANON_KEY}" -H "Content-Type: application/json" \
      -d "{\"email\":\"weak.${label}.b14@example.test\",\"password\":\"${pw}\"}")"
    [[ "$WEAK_CODE" == "422" || "$WEAK_CODE" == "400" ]] || fail "B-14a (${label}) FAIL: weak password signup returned HTTP ${WEAK_CODE}"
  done
  echo "    B-14a weak passwords (7-char, no-lower, no-upper, no-digit) rejected"

  # B-14b: Unknown email recover returns generic 200
  REC_CODE="$(curl -sS -o /dev/null -w '%{http_code}' -X POST "${API_URL}/auth/v1/recover" \
    -H "apikey: ${ANON_KEY}" -H "Content-Type: application/json" \
    -d '{"email":"unknown.b14@example.test"}')"
  [[ "$REC_CODE" == "200" ]] || fail "B-14b FAIL: unknown-email /recover returned HTTP ${REC_CODE}"
  echo "    B-14b unknown-email recovery generic (HTTP 200)"

  # B-13: Forged recovery token_hash fails verify with no session
  FORGED_RESP="$(curl -sS -w '\n%{http_code}' -X POST "${API_URL}/auth/v1/verify" \
    -H "apikey: ${ANON_KEY}" -H "Content-Type: application/json" \
    -d '{"type":"recovery","token_hash":"0000000000000000000000000000000000000000000000000000000000000000"}')"
  FORGED_CODE="$(echo "$FORGED_RESP" | tail -n1)"
  FORGED_BODY="$(echo "$FORGED_RESP" | sed '$d')"
  if [[ "$FORGED_CODE" == "200" ]] || echo "$FORGED_BODY" | jq -e '.access_token != null' >/dev/null 2>&1; then
    fail "B-13 FAIL: forged recovery token returned session (HTTP ${FORGED_CODE})"
  fi
  echo "    B-13 forged recovery verify rejected (HTTP ${FORGED_CODE})"

  # Create disposable confirmed student via Admin API for B-12 & B-15
  TEST_EMAIL="b12.b15.$(date +%s)@example.test"
  TEST_PASS="StrongPass2026!"
  CREATED_USER="$(curl -sS -X POST "${API_URL}/auth/v1/admin/users" \
    -H "apikey: ${SERVICE_ROLE_KEY}" \
    -H "Authorization: Bearer ${SERVICE_ROLE_KEY}" \
    -H "Content-Type: application/json" \
    -d "{\"email\":\"${TEST_EMAIL}\",\"password\":\"${TEST_PASS}\",\"email_confirm\":true}")"
  TEST_UID="$(echo "$CREATED_USER" | jq -r '.id // empty')"
  [[ -n "$TEST_UID" ]] || fail "Could not create temporary auth user for B-12/B-15: $CREATED_USER"

  cleanup_auth_user() {
    curl -sS -o /dev/null -X DELETE "${API_URL}/auth/v1/admin/users/${TEST_UID}" \
      -H "apikey: ${SERVICE_ROLE_KEY}" \
      -H "Authorization: Bearer ${SERVICE_ROLE_KEY}" || true
  }

  SIGNIN="$(curl -sS -X POST "${API_URL}/auth/v1/token?grant_type=password" \
    -H "apikey: ${ANON_KEY}" -H "Content-Type: application/json" \
    -d "{\"email\":\"${TEST_EMAIL}\",\"password\":\"${TEST_PASS}\"}")"
  ACCESS_TOKEN="$(echo "$SIGNIN" | jq -r '.access_token // empty')"
  REFRESH_TOKEN="$(echo "$SIGNIN" | jq -r '.refresh_token // empty')"
  if [[ -z "$ACCESS_TOKEN" || -z "$REFRESH_TOKEN" ]]; then
    cleanup_auth_user
    fail "Failed to sign in disposable student for B-12/B-15"
  fi

  # B-15: Non-admin JWT calling admin_list_profiles over PostgREST MUST fail (403/400/401)
  ADMIN_RPC_CODE="$(curl -sS -o /dev/null -w '%{http_code}' -X POST "${API_URL}/rest/v1/rpc/admin_list_profiles" \
    -H "apikey: ${ANON_KEY}" \
    -H "Authorization: Bearer ${ACCESS_TOKEN}" \
    -H "Content-Type: application/json" -d '{}')"
  if [[ "$ADMIN_RPC_CODE" == "200" ]]; then
    cleanup_auth_user
    fail "B-15 FAIL: student JWT succeeded on /rest/v1/rpc/admin_list_profiles (HTTP 200)"
  fi
  echo "    B-15 non-admin PostgREST admin RPC rejected (HTTP ${ADMIN_RPC_CODE})"

  # B-12: Global logout then replay captured refresh_token MUST fail
  LOGOUT_CODE="$(curl -sS -o /dev/null -w '%{http_code}' -X POST "${API_URL}/auth/v1/logout?scope=global" \
    -H "apikey: ${ANON_KEY}" \
    -H "Authorization: Bearer ${ACCESS_TOKEN}")"
  if [[ "$LOGOUT_CODE" != "204" && "$LOGOUT_CODE" != "200" ]]; then
    cleanup_auth_user
    fail "B-12 setup FAIL: logout returned HTTP ${LOGOUT_CODE}"
  fi

  REPLAY_RESP="$(curl -sS -w '\n%{http_code}' -X POST "${API_URL}/auth/v1/token?grant_type=refresh_token" \
    -H "apikey: ${ANON_KEY}" -H "Content-Type: application/json" \
    -d "{\"refresh_token\":\"${REFRESH_TOKEN}\"}")"
  REPLAY_CODE="$(echo "$REPLAY_RESP" | tail -n1)"
  REPLAY_BODY="$(echo "$REPLAY_RESP" | sed '$d')"
  cleanup_auth_user
  if [[ "$REPLAY_CODE" == "200" ]] || echo "$REPLAY_BODY" | jq -e '.access_token != null' >/dev/null 2>&1; then
    fail "B-12 FAIL: replayed refresh token after global logout returned HTTP ${REPLAY_CODE}"
  fi
  echo "    B-12 replayed refresh token rejected after global logout (HTTP ${REPLAY_CODE})"
else
  echo "==> Layer 3 skipped (--skip-http or API_URL/keys unset)"
fi

echo "==> Layer 4: Edge Function frozen lockfile typecheck & unit tests..."
deno check --config=supabase/functions/deno.json --frozen supabase/functions/*/*.ts
deno test --config=supabase/functions/deno.json --frozen --allow-env supabase/functions/

strip_top_tx() {
  # Portable across GNU sed (Linux CI) and BSD sed (macOS): removes only top-level
  # standalone `begin;` / `rollback;` lines so the script runs inside one outer transaction.
  sed -E '/^[[:space:]]*([bB][eE][gG][iI][nN]|[rR][oO][lL][lL][bB][aA][cC][kK])[[:space:]]*;[[:space:]]*$/d' "$1"
}

if [[ "$RED_PROOF" -eq 1 ]]; then
  # All red-proof checks execute inside a single uncommitted BEGIN ... ROLLBACK
  # PostgreSQL transaction so DDL is NEVER committed and automatically rolls back
  # even on SIGKILL, Ctrl-C, or connection loss.
  echo "==> Red-proof (1/3): transactional rogue permissive RLS policy on public.chat_threads..."
  set +e
  BROKEN_RLS_OUT="$({
    printf 'BEGIN;\n'
    printf 'CREATE POLICY "ci_red_proof_rogue_%s" ON public.chat_threads FOR INSERT TO authenticated WITH CHECK (true);\n' "$$"
    strip_top_tx "supabase/tests/b_matrix_ci.sql"
    printf '\nROLLBACK;\n'
  } | psql "$DATABASE_URL" -v ON_ERROR_STOP=1 2>&1)"
  BROKEN_RLS_RC=$?
  set -e

  if [[ "$BROKEN_RLS_RC" -eq 0 ]]; then
    echo "$BROKEN_RLS_OUT" >&2
    fail "RED-PROOF (1/3) FAIL: b_matrix_ci.sql passed even with a rogue permissive INSERT policy on chat_threads!"
  fi
  if ! echo "$BROKEN_RLS_OUT" | grep -qF "B-04 FAIL"; then
    echo "$BROKEN_RLS_OUT" >&2
    fail "RED-PROOF (1/3) FAIL: b_matrix_ci.sql exited non-zero but did not fail on expected B-04 FAIL!"
  fi
  echo "    RED-PROOF (1/3) PASS: b_matrix_ci.sql caught rogue chat_threads policy (B-04 FAIL, rc=${BROKEN_RLS_RC}); DDL rolled back."

  echo "==> Red-proof (2/3): transactional disable of trg_prevent_role_status_escalation against assert_trigger_guards.sql..."
  set +e
  BROKEN_TRG_OUT="$({
    printf 'BEGIN;\n'
    printf 'ALTER TABLE public.profiles DISABLE TRIGGER trg_prevent_role_status_escalation;\n'
    strip_top_tx "docs/ci/assert_trigger_guards.sql"
    printf '\nROLLBACK;\n'
  } | psql "$DATABASE_URL" -v ON_ERROR_STOP=1 2>&1)"
  BROKEN_TRG_RC=$?
  set -e

  if [[ "$BROKEN_TRG_RC" -eq 0 ]]; then
    echo "$BROKEN_TRG_OUT" >&2
    fail "RED-PROOF (2/3) FAIL: assert_trigger_guards.sql passed even with escalation trigger disabled!"
  fi
  if ! echo "$BROKEN_TRG_OUT" | grep -qE "ASSERT FAIL|B-01 FAIL"; then
    echo "$BROKEN_TRG_OUT" >&2
    fail "RED-PROOF (2/3) FAIL: assert_trigger_guards.sql exited non-zero but did not fail on expected trigger/B-01 assertion!"
  fi
  echo "    RED-PROOF (2/3) PASS: assert_trigger_guards.sql caught disabled trigger (rc=${BROKEN_TRG_RC}); DDL rolled back."

  echo "==> Red-proof (3/3): transactional disable of trg_prevent_role_status_escalation against b_matrix_ci.sql..."
  set +e
  BROKEN_B01_OUT="$({
    printf 'BEGIN;\n'
    printf 'ALTER TABLE public.profiles DISABLE TRIGGER trg_prevent_role_status_escalation;\n'
    strip_top_tx "supabase/tests/b_matrix_ci.sql"
    printf '\nROLLBACK;\n'
  } | psql "$DATABASE_URL" -v ON_ERROR_STOP=1 2>&1)"
  BROKEN_B01_RC=$?
  set -e

  if [[ "$BROKEN_B01_RC" -eq 0 ]] || ! echo "$BROKEN_B01_OUT" | grep -qF "B-01 FAIL"; then
    echo "$BROKEN_B01_OUT" >&2
    fail "RED-PROOF (3/3) FAIL: b_matrix_ci.sql did not fail on B-01 FAIL with escalation trigger disabled!"
  fi
  echo "    RED-PROOF (3/3) PASS: b_matrix_ci.sql caught disabled escalation trigger (B-01 FAIL, rc=${BROKEN_B01_RC}); DDL rolled back."
fi

echo "ALL B-MATRIX CHECKS PASSED"
