#!/usr/bin/env bash
# Only ever create and tear down a fresh isolated project.
set -euo pipefail
umask 077
work=$(mktemp -d)
project=pf-$(openssl rand -hex 8)
POSTGRES_PASSWORD=$(openssl rand -hex 24)
export POSTGRES_PASSWORD
export POSTGRES_DB=pixelforge POSTGRES_USER=pixelforge
export AZURE_CONNECTION_STRING='' REPLICATE_API_TOKEN='' DISCORD_WEBHOOK_URL=''
export CLOUDFLARE_TURNSTILE_SECRET_KEY='' VITE_TURNSTILE_SITE_KEY=''
export PIXELFORGE_FRONTEND_PORT=127.0.0.1:18080
export ASSET_REVISION="${GITHUB_SHA:-}"
dc() { docker compose --env-file /dev/null -f compose.yaml -p "$project" "$@"; }
db() { dc exec -T db "$@"; }
snapshot() {
  db psql -XAt -v ON_ERROR_STOP=1 -U pixelforge -d "$1" \
    -c 'SELECT * FROM ip_usage_hourly ORDER BY ip_address,bucket_start'
}
cleanup() {
  dc ps -a
  dc down -v --timeout 20
  rm -rf "$work"
}
trap cleanup EXIT
dc up -d --build --wait --wait-timeout 150
curl -fsS --max-time 8 http://127.0.0.1:18080/api/ | jq -e '.status=="online"'
dc exec -T backend python - write "$project:upscale" < scripts/operations/usage.py
snapshot pixelforge > "$work/before"
test -s "$work/before"
old=$(dc ps -q db)
volume() { docker inspect -f '{{range .Mounts}}{{.Name}}{{end}}' "$1"; }
store=$(volume "$old")
dc up -d --no-deps --force-recreate --wait --wait-timeout 90 db
new=$(dc ps -q db)
echo "db $old -> $new volume $store"
[[ "$old" != "$new" && -n "$store" && "$store" == "$(volume "$new")" ]]
dc up -d --wait --wait-timeout 120
dc exec -T backend python - read "$project:upscale" < scripts/operations/usage.py
snapshot pixelforge > "$work/after"
diff -u "$work/before" "$work/after"
db pg_dump -Fc -U pixelforge pixelforge > "$work/backup"
db createdb -U pixelforge recovery
db pg_restore --exit-on-error --single-transaction -U pixelforge -d recovery < "$work/backup"
snapshot recovery > "$work/restored"
diff -u "$work/before" "$work/restored"
echo "Restored matching usage rows: $(wc -l < "$work/restored")"
curl -fsS --max-time 8 http://127.0.0.1:18080/api/usage | jq -e 'has("uses_remaining")'
if [[ -n "${GITHUB_SHA:-}" ]]; then
  docker tag "$(dc images -q frontend)" "$FRONTEND"
  docker tag "$(dc images -q backend)" "$BACKEND"
fi
