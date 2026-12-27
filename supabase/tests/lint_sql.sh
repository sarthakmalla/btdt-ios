#!/usr/bin/env bash
set -euo pipefail

# Deterministic SQL & Supabase config static linter for CI and local pre-flight.
# Enforces unique strictly ascending forward migrations (014 retired), config validity,
# and guards against known Supabase security anti-patterns.

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$REPO_ROOT"

fail() {
  echo "SQL-LINT FAIL: $*" >&2
  exit 1
}

echo "==> 1. Checking forward migration numbering in docs/migrations/..."
prev_num=0
shopt -s nullglob
migration_files=(docs/migrations/[0-9][0-9][0-9]_*.sql)
shopt -u nullglob
[[ ${#migration_files[@]} -gt 0 ]] || fail "No forward migrations found in docs/migrations/"

for f in "${migration_files[@]}"; do
  base="$(basename "$f")"
  num_str="${base%%_*}"
  num=$((10#$num_str))
  if [[ "$num" -eq 14 ]]; then
    fail "Retired migration number 014 must never be reused: $f"
  fi
  if [[ "$num" -le "$prev_num" ]]; then
    fail "Migration numbers are not strictly ascending/unique at $f (prev=$prev_num, cur=$num)"
  fi
  prev_num="$num"

  # Never allow unguarded DROP SCHEMA or TRUNCATE in forward migrations
  if grep -Eiq '^\s*(drop\s+schema|truncate\s+table)\b' "$f"; then
    fail "Destructive statement (DROP SCHEMA / TRUNCATE TABLE) found in forward migration $f"
  fi
done
echo "    OK (${#migration_files[@]} migrations, highest=$(printf '%03d' "$prev_num"), 014 retired)"

echo "==> 2. Checking docs/supabase_schema.sql for secret leaks & deprecated policy traps..."
# Never commit a real JWT (eyJ...) in SQL files
if grep -rnE 'eyJhbGciOi[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}' docs/supabase_schema.sql docs/migrations/ docs/ci/ supabase/tests/; then
  fail "Hardcoded JWT detected in SQL files"
fi

# Verify REPLACE_ME_PROJECT_REF placeholder is intact in canonical schema (no hardcoded prod ref)
if ! grep -q 'REPLACE_ME_PROJECT_REF' docs/supabase_schema.sql; then
  fail "docs/supabase_schema.sql missing REPLACE_ME_PROJECT_REF placeholder"
fi

# Verify docs/supabase_schema.sql does not use deprecated auth.role() = 'authenticated' in RLS policies
if grep -Ein "auth\.role\(\)\s*=\s*'authenticated'" docs/supabase_schema.sql; then
  fail "Deprecated auth.role() = 'authenticated' found in docs/supabase_schema.sql"
fi

echo "==> 3. Checking Supabase config & Edge Function pinning..."
if command -v supabase >/dev/null 2>&1; then
  supabase config validate >/dev/null
  echo "    OK (supabase config validate passed)"
else
  echo "    WARN: supabase CLI not installed; skipping supabase config validate"
fi

# Ensure no unpinned npm:@supabase/supabase-js@2 remains in Edge Functions
if grep -rnE 'npm:@supabase/supabase-js@2["'\'']' supabase/functions/; then
  fail "Unpinned npm:@supabase/supabase-js@2 import found in supabase/functions/"
fi

# Ensure supabase/functions/deno.lock exists and is non-empty
[[ -s supabase/functions/deno.lock ]] || fail "supabase/functions/deno.lock is missing or empty"

# Ensure verify_jwt is explicitly true for OTP functions and false for recovery OTP functions
python3 - <<'PY'
import json, re, sys

with open("supabase/config.jsonc", "r", encoding="utf-8") as fh:
    raw = fh.read()

# Strip // comments outside strings and trailing commas for strict JSON parsing
lines = []
for line in raw.splitlines():
    stripped = re.sub(r'(^|[^:])//.*$', r'\1', line)
    lines.append(stripped)
cleaned = "\n".join(lines)
cleaned = re.sub(r',(\s*[}\]])', r'\1', cleaned)
cfg = json.loads(cleaned)

funcs = cfg.get("functions", {})
expected = {
    "send-edu-otp": True,
    "verify-edu-otp": True,
    "send-recovery-otp": False,
    "verify-recovery-otp": False,
    "send-chat-message": True,
    "create-booking": True,
    "create-review": True,
    "delete-account": True,
    "purge-mentor-ids": False,
}
for name, want in expected.items():
    got = funcs.get(name, {}).get("verify_jwt")
    if got is not want:
        sys.exit(f"SQL-LINT FAIL: supabase/config.jsonc functions.{name}.verify_jwt={got!r}, expected {want!r}")
    imap = funcs.get(name, {}).get("import_map")
    if imap != "./functions/deno.json":
        sys.exit(f"SQL-LINT FAIL: supabase/config.jsonc functions.{name}.import_map={imap!r}, expected './functions/deno.json'")

if cfg.get("db", {}).get("seed", {}).get("enabled") is not False:
    sys.exit("SQL-LINT FAIL: supabase/config.jsonc db.seed.enabled must be false")

print("    OK (all 9 Edge Functions verify_jwt & import_map verified)")
PY

echo "==> 4. Checking supabase/tests/*.sql for swallowed FAIL sentinels..."
python3 - <<'PY'
import glob, re, sys

for path in sorted(glob.glob("supabase/tests/*.sql")):
    with open(path, "r", encoding="utf-8") as fh:
        sql = fh.read()
    # Find any inner `begin ... exception when others|raise_exception|sqlstate 'P0001'` block
    # whose try body raises a P0001 FAIL sentinel that the handler would swallow.
    for m in re.finditer(r"(?is)\bbegin\b(.*?)\bexception\s+when\s+(?:others|raise_exception|sqlstate\s+'P0001')\b", sql):
        inner = re.split(r'(?i)\bbegin\b', m.group(1))[-1]
        if re.search(r"raise\s+exception\s+'[^']*FAIL", inner, re.IGNORECASE):
            sys.exit(
                f"SQL-LINT FAIL: {path} raises a FAIL sentinel inside a try block before EXCEPTION:\n"
                f"{inner.strip()[:200]}"
            )

print("    OK (no FAIL sentinels inside exception-catching blocks across supabase/tests/*.sql)")
PY

echo "SQL-LINT PASS"
