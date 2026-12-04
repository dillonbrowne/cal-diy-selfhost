#!/usr/bin/env bash
# Smoke test for a freshly built image (README.md). The build workflow runs it INSIDE that image,
# with a throwaway Postgres beside it (.github/workflows/build.yml). It starts Cal.diy the way a
# deployment does (upstream's start.sh: migrations, app-store seed, `yarn start`) with Google-only
# login on, then checks what patches/ promise:
#   - the app serves (/api/version);
#   - Google is the only sign-in provider (/api/auth/providers);
#   - the login page has no password field;
#   - password setup and password reset are refused;
#   - the image runs as the unprivileged node user.
# Every value here is a throwaway: nothing is secret and nothing outlives the job.
set -euo pipefail

: "${DATABASE_HOST:?DATABASE_HOST (host:port) must be set}"
: "${DATABASE_URL:?DATABASE_URL must be set}"

base=http://localhost:3000
log=/tmp/cal-smoke.log

fail() {
  echo "SMOKE FAIL: $*" >&2
  echo "----- last 80 lines of the app log -----" >&2
  tail -n 80 "$log" >&2 || true
  exit 1
}

[ "$(id -u)" != 0 ] || fail "the image runs as root (patches/0002 sets USER node)"

export DATABASE_DIRECT_URL="$DATABASE_URL"
export NEXTAUTH_SECRET=smoke-test-nextauth-secret-not-real
export CALENDSO_ENCRYPTION_KEY=smoketestsmoketestsmoketestsmoke # 32 characters, as upstream requires
export NEXTAUTH_URL=https://cal.luxusco.com
export NEXT_PUBLIC_WEBAPP_URL=https://cal.luxusco.com # equal to the baked value: start.sh replaces nothing
export GOOGLE_LOGIN_ENABLED=true
export GOOGLE_API_CREDENTIALS='{"web":{"client_id":"smoke.apps.googleusercontent.com","client_secret":"smoke"}}'
export LUXUS_GOOGLE_ONLY_LOGIN=1
export CALCOM_TELEMETRY_DISABLED=1

cd /calcom
scripts/start.sh >"$log" 2>&1 &
app=$!

# First start runs every migration on an empty database: give it ten minutes.
for _ in $(seq 1 120); do
  kill -0 "$app" 2>/dev/null || fail "start.sh exited before the app came up"
  if curl -fsS -o /dev/null "$base/api/version"; then break; fi
  sleep 5
done
curl -fsS "$base/api/version" >/dev/null || fail "/api/version never answered 200"
echo "ok: the app serves ($(curl -fsS "$base/api/version"))"

providers=$(curl -fsS "$base/api/auth/providers") || fail "/api/auth/providers did not answer 200"
ids=$(printf '%s' "$providers" | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>console.log(Object.keys(JSON.parse(s)).sort().join(",")))')
[ "$ids" = "google" ] || fail "sign-in providers are [$ids], want [google]"
echo "ok: the only sign-in provider is google"

login=$(curl -fsS "$base/auth/login") || fail "/auth/login did not answer 200 (an empty database must not redirect to /auth/setup)"
printf '%s' "$login" | grep -q 'data-testid="google"' || fail "the login page has no Google button"
if printf '%s' "$login" | grep -q 'type="password"'; then fail "the login page still has a password field"; fi
echo "ok: the login page offers Google only"

code=$(curl -s -o /dev/null -w '%{http_code}' -X POST -H 'content-type: application/json' \
  -d '{"username":"x","full_name":"xxx","email_address":"x@example.com","password":"Xx1xxxxxxxxxxxxxxxxxx"}' \
  "$base/api/auth/setup")
[ "$code" = 403 ] || fail "POST /api/auth/setup answered $code, want 403"
code=$(curl -s -o /dev/null -w '%{http_code}' -X POST -H 'content-type: application/json' \
  -d '{"email":"x@example.com"}' "$base/api/auth/forgot-password")
[ "$code" = 403 ] || fail "POST /api/auth/forgot-password answered $code, want 403"
code=$(curl -s -o /dev/null -w '%{http_code}' -X POST -H 'content-type: application/json' \
  -d '{"email":"x@example.com","password":"Xx1xxxxxxxxxxxxxx","username":"x"}' "$base/api/auth/signup")
[ "$code" = 403 ] || fail "POST /api/auth/signup answered $code, want 403 (NEXT_PUBLIC_DISABLE_SIGNUP)"
echo "ok: password setup, password reset and sign-up are refused"

kill "$app" 2>/dev/null || true
echo "SMOKE PASS"
