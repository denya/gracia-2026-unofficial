#!/bin/sh
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
bucket="denyamsk-public-bucket"
prefix="gracia2026"
payload="$root/GraciaMap/Resources/FestivalData.json"
manifest="$root/deployment/manifest.json"
validate_manifest() {
    jq -e '.schemaVersion == 1
        and (.dataVersion | type == "number" and . > 0 and floor == .)
        and (.payload == ("datasets/" + (.dataVersion | tostring) + ".json"))
        and (.sha256 | test("^[0-9a-f]{64}$"))' "$1" >/dev/null
}

validate_manifest "$manifest"
manifest_schema=$(jq -r '.schemaVersion' "$manifest")
data_version=$(jq -r '.dataVersion' "$manifest")
payload_path=$(jq -r '.payload' "$manifest")
expected_sha=$(jq -r '.sha256' "$manifest")
test "$(jq -r '.schemaVersion' "$payload")" = "$manifest_schema"
test "$(jq -r '.dataVersion' "$payload")" = "$data_version"
actual_sha=$(shasum -a 256 "$payload" | awk '{print $1}')

test "$actual_sha" = "$expected_sha" || {
    echo "Payload digest changed; update deployment/manifest.json." >&2
    exit 1
}

if test "${1:-}" = "--dry-run"; then
    dry_dir=$(mktemp -d)
    trap 'rm -rf "$dry_dir"' EXIT
    wrangler r2 object put "$bucket/$prefix/$payload_path" --file "$payload" --content-type application/json --cache-control "public, max-age=31536000, immutable, no-transform" --local --persist-to "$dry_dir"
    wrangler r2 object put "$bucket/$prefix/manifest.json" --file "$manifest" --content-type application/json --cache-control "public, max-age=0, must-revalidate, no-transform" --local --persist-to "$dry_dir"
    echo "R2 dry run passed for $bucket/$prefix."
    exit 0
fi

payload_probe=""
manifest_probe=""
cleanup_files() {
    test -z "$payload_probe" || rm -f "$payload_probe"
    test -z "$manifest_probe" || rm -f "$manifest_probe"
}
trap cleanup_files EXIT

publish_manifest() {
    manifest_file=$1
    validate_manifest "$manifest_file"
    rollback_payload=$(jq -r '.payload' "$manifest_file")
    rollback_sha=$(jq -r '.sha256' "$manifest_file")
    manifest_probe=$(mktemp)
    curl --fail --silent --show-error --output "$manifest_probe" "https://data.denyamsk.ru/$prefix/$rollback_payload"
    test "$(shasum -a 256 "$manifest_probe" | awk '{print $1}')" = "$rollback_sha" || {
        echo "Manifest does not match the already-published immutable payload." >&2
        exit 1
    }
    wrangler r2 object put "$bucket/$prefix/manifest.json" --file "$manifest_file" --content-type application/json --cache-control "public, max-age=0, must-revalidate, no-transform" --remote
}

if test "${1:-}" = "--rollback"; then
    test -f "${2:-}" || { echo "Rollback requires a committed manifest file." >&2; exit 2; }
    publish_manifest "$2"
    echo "Rolled back https://data.denyamsk.ru/$prefix/manifest.json using $2"
    exit 0
fi

test "${1:-}" = "--publish" || {
    echo "Usage: $0 --dry-run | --publish | --rollback <committed-manifest.json>" >&2
    exit 2
}

payload_url="https://data.denyamsk.ru/$prefix/$payload_path"
payload_probe=$(mktemp)
payload_status=$(curl --silent --show-error --output "$payload_probe" --write-out '%{http_code}' "$payload_url" || true)
case "$payload_status" in
    200)
        remote_sha=$(shasum -a 256 "$payload_probe" | awk '{print $1}')
        test "$remote_sha" = "$expected_sha" || {
            echo "Refusing to overwrite immutable $payload_url." >&2
            exit 1
        }
        ;;
    404)
        wrangler r2 object put "$bucket/$prefix/$payload_path" --file "$payload" --content-type application/json --cache-control "public, max-age=31536000, immutable, no-transform" --remote
        ;;
    *)
        echo "Could not safely verify immutable $payload_url (HTTP $payload_status)." >&2
        exit 1
        ;;
esac

# Publish the mutable manifest last so clients can never observe a missing payload.
publish_manifest "$manifest"
echo "Published https://data.denyamsk.ru/$prefix/manifest.json"
