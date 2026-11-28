#!/usr/bin/env sh
# Out-of-process zero-Chromium MoBrowse E2E runner for examples/arvo-ai-starter.
set -eu

APP_DIR="$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd)"
MO_BIN="${MO:-mo}"
MOBROWSE_BIN="${MOBROWSE:-mobrowse}"

if ! command -v "$MO_BIN" >/dev/null 2>&1; then
  printf 'mobrowse-e2e.sh: missing `mo` binary (set MO=/path/to/mo or add mo to PATH)\n' >&2
  exit 1
fi
if ! command -v "$MOBROWSE_BIN" >/dev/null 2>&1; then
  printf 'mobrowse-e2e.sh: missing `mobrowse` binary (set MOBROWSE=/path/to/mobrowse or add mobrowse to PATH)\n' >&2
  exit 1
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/arvo-ai-starter-e2e.XXXXXX")"
SRV_PID=""
cleanup() {
  if [ -n "$SRV_PID" ]; then
    kill "$SRV_PID" 2>/dev/null || true
    wait "$SRV_PID" 2>/dev/null || true
  fi
  rm -rf "$WORK"
}
trap cleanup EXIT HUP INT TERM

mkdir -p "$WORK/data"
if [ -d "$APP_DIR/public" ]; then
  cp -R "$APP_DIR/public" "$WORK/data/public"
fi

(
  export STRIPE_WEBHOOK_SECRET="whsec_starter_secret"
  export OPENAI_API_KEY="sk-starter-test"
  exec "$MO_BIN" serve "$APP_DIR/main.mo" --port 0 --bind 127.0.0.1 --data "$WORK/data" --ready-file "$WORK/ready.json"
) >"$WORK/server.log" 2>&1 &
SRV_PID=$!

i=0
while [ "$i" -lt 100 ] && [ ! -s "$WORK/ready.json" ]; do
  if ! kill -0 "$SRV_PID" 2>/dev/null; then
    cat "$WORK/server.log" >&2 || true
    printf 'mobrowse-e2e.sh: mo serve exited before writing ready.json\n' >&2
    exit 1
  fi
  sleep 0.1 2>/dev/null || sleep 1
  i=$((i + 1))
done

if [ ! -s "$WORK/ready.json" ]; then
  cat "$WORK/server.log" >&2 || true
  printf 'mobrowse-e2e.sh: timed out waiting for ready.json\n' >&2
  exit 1
fi

URL="$(tr ',{' '\n' < "$WORK/ready.json" | sed -n 's/.*"url"[[:space:]]*:[[:space:]]*"//p' | sed 's/".*//' | head -n 1)"
if [ -z "$URL" ]; then
  cat "$WORK/ready.json" >&2 || true
  printf 'mobrowse-e2e.sh: could not parse url from ready.json\n' >&2
  exit 1
fi

curl -fsS "${URL}/" >/dev/null
curl -fsS "${URL}/pricing" >/dev/null
curl -fsS "${URL}/sitemap.xml" >/dev/null
curl -fsS "${URL}/robots.txt" >/dev/null
curl -fsS "${URL}/metrics" >/dev/null
curl -fsS "${URL}/metrics/otlp" >/dev/null

"$MOBROWSE_BIN" --allow-hosts 127.0.0.1 fetch "${URL}/"
"$MOBROWSE_BIN" --allow-hosts 127.0.0.1 snapshot "${URL}/"
"$MOBROWSE_BIN" --allow-hosts 127.0.0.1 layout "${URL}/"
(cd "$WORK" && "$MOBROWSE_BIN" --allow-hosts 127.0.0.1 screenshot "${URL}/" shot.png)

MAGIC="$(od -An -tx1 -N4 "$WORK/shot.png" | tr -d ' \n')"
if [ "$MAGIC" != "89504e47" ]; then
  printf 'mobrowse-e2e.sh: expected PNG magic 89504e47, got %s\n' "$MAGIC" >&2
  exit 1
fi

printf 'MoBrowse live E2E passed (%s).\n' "${URL}/"
