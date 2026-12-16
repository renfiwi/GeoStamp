#!/bin/sh
# A fresh project and volume keep the developer's walks out of this check.
set -eu
cd "$(dirname "$0")/.."
project="geostemp_check_$(uuidgen | tr '[:upper:]' '[:lower:]')"
export GEOSTEMP_BIND_ADDRESS=127.0.0.1 GEOSTEMP_PORT="${GEOSTEMP_TEST_PORT:-18072}"
compose() { docker compose -p "$project" "$@"; }
compose config --quiet
docker info >/dev/null
trap 'compose down -v' EXIT
compose up --build -d --wait
compose exec -T api python -m pytest -q
walk="http://127.0.0.1:$GEOSTEMP_PORT/walks/ce79d2f3-bbe7-48cf-8bc7-5e562afadda2"
upload() {
    code=$(curl -sS -o /dev/null -w '%{http_code}' -X PUT -H 'Content-Type: application/json' \
        --data-binary @fixtures/walk_with_gap.json "$walk")
    [ "$code" = "$1" ] || { echo "PUT $code (expected $1)" >&2; exit 1; }
}
upload 201
first=$(curl -fsS "$walk/route")
printf '%s' "$first" | python3 -c '
import json, sys
route = json.load(sys.stdin)
with open("fixtures/stage1/route.geojson") as f:
    reference = json.load(f)
assert route["walk_id"] == reference["walk_id"]
assert [f["geometry"] for f in route["features"]] == [f["geometry"] for f in reference["features"]]
assert [gap["duration_s"] for gap in route["gaps"]] == [290]
assert route["summary"]["observed_duration_s"] == 20
'
compose stop api db
compose up -d --wait
[ "$(curl -fsS "$walk/route")" = "$first" ]
upload 200
[ "$(curl -fsS "$walk/route")" = "$first" ]
[ "$(compose exec -T db psql -U geostemp -d geostemp -Atc 'select count(*) from walks')" = 1 ]
echo 'OK: 201 -> restart -> 200, one walk, two lines, 290 s gap'
