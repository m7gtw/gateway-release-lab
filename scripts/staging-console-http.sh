#!/usr/bin/env bash
# Public lab rehearsal. Start the qualified Linux binary with only disposable fixture keys.
set -euo pipefail
umask 077
[[ "$EXPECTED_SOURCE" =~ ^[0-9a-f]{40}$ && "$EXPECTED_PR" =~ ^[1-9][0-9]*$ && "$EXPECTED_RUN" =~ ^[1-9][0-9]*$ && "$DATABASE_PORT" =~ ^[0-9]{1,5}$ ]]
binary="$RUNNER_TEMP/executable/linux-amd64/gateway"
test -f "$binary" && test ! -L "$binary"
chmod 0700 "$binary"
env -i PATH="$PATH" "$binary" version | jq -e --arg sha "$EXPECTED_SOURCE" '.product=="m7gtw" and .revision==$sha and .modified==false and .platform=="linux/amd64"'
work=$(mktemp -d "$RUNNER_TEMP/console-http.XXXXXXXX")
sed 's/^listen: ":8080"$/listen: "127.0.0.1:18080"/' deploy/offline/gateway.yaml > "$work/gateway.yaml"
grep -Fxq 'listen: "127.0.0.1:18080"' "$work/gateway.yaml"
env -i HOME="$work" PATH="$PATH" GATEWAY_CONFIG="$work/gateway.yaml" \
  GATEWAY_UI_ADMIN_SHA256="$(openssl rand -hex 32)" GATEWAY_CLIENT_KEY_SHA256="$(openssl rand -hex 32)" \
  GATEWAY_UI_SESSION_KEY="$(openssl rand -hex 32)" GATEWAY_PROVIDER_ENCRYPTION_KEY="$(openssl rand -hex 32)" \
  GATEWAY_OFFLINE_PROVIDER_KEY="$(openssl rand -hex 32)" GATEWAY_DATABASE_URL="postgres://gateway:disposable-fixture@127.0.0.1:$DATABASE_PORT/gateway?sslmode=disable" \
  "$binary" > "$work/gateway.log" 2>&1 &
pid=$!
trap 'kill "$pid" 2>/dev/null || true; wait "$pid" || true' EXIT
for ((n=0; n<45; n++)); do
  kill -0 "$pid"
  if curl -fsS --noproxy '*' --max-time 3 http://127.0.0.1:18080/health/ready --output /dev/null; then break; fi
  sleep 1
done
curl -fsS --noproxy '*' --max-time 4 http://127.0.0.1:18080/health/ready --output /dev/null
case "$SURFACE" in
  backend) route=/health/live ;;
  console) route=/ui ;;
  *) exit 2 ;;
esac
status=$(curl -sS --noproxy '*' --max-time 6 --output "$work/ui.html" --dump-header "$work/headers" --write-out '%{http_code}' "http://127.0.0.1:18080$route")
test "$status" = 200
if [[ $SURFACE == console ]]; then
  grep -Eiq '^content-type: *text/html' "$work/headers"
  grep -Eiq '^content-security-policy: .*script-src.*sha256-' "$work/headers"
  grep -Fq 'Dismiss explanation: ' "$work/ui.html"
else
  tr -d '\r' < "$work/headers" | grep -Eiq '^cache-control:[[:space:]]*no-store[[:space:]]*$'
fi
sum=$(sha256sum "$work/ui.html" | cut -d' ' -f1)
printf 'SURFACE_HTTP %s %s %s %s 200 %s\n' "$SURFACE" "$EXPECTED_SOURCE" "$EXPECTED_PR" "$EXPECTED_RUN" "$sum"
