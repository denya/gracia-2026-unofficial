#!/bin/sh
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
bucket="denyamsk-public-bucket"
prefix="gracia2026/agenda"
payload="$root/GraciaMap/Resources/Agenda2026.json"
schema="$root/GraciaMap/Resources/AgendaSchema.json"
validator="$root/deployment/agenda/validate.py"
manifest="$root/deployment/agenda/manifest.json"
manifest_dir="$root/deployment/agenda/manifests"

validate_manifest() {
    jq -e '
        (keys | sort) == (["dataVersion", "minimumSupportedSchemaVersion", "payload", "payloadSchemaVersion", "publishedAt", "schemaVersion", "sha256", "size"] | sort)
        and .schemaVersion == 1
        and (.dataVersion | type == "number" and . > 0 and floor == .)
        and .payload == ("datasets/" + (.dataVersion | tostring) + ".json")
        and (.sha256 | test("^[0-9a-f]{64}$"))
        and (.size | type == "number" and . > 0 and . <= 8388608 and floor == .)
        and .payloadSchemaVersion == "1.0.0"
        and .minimumSupportedSchemaVersion == "1.0.0"
        and (.publishedAt | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$"))
    ' "$1" >/dev/null
}

validate_manifest "$manifest"
payload_path=$(jq -r '.payload' "$manifest")
expected_sha=$(jq -r '.sha256' "$manifest")
expected_size=$(jq -r '.size' "$manifest")
test "$(jq -r '.schemaVersion' "$payload")" = "$(jq -r '.payloadSchemaVersion' "$manifest")"
test "$(stat -f '%z' "$payload")" = "$expected_size"
test "$(shasum -a 256 "$payload" | awk '{print $1}')" = "$expected_sha"
uv run --with 'jsonschema[format]>=4.23,<5' python "$validator" "$payload" --schema "$schema"
wrangler --version | grep -E '^([Ww]rangler )?4\.' >/dev/null

if test "$#" -ge 1 && test "$1" = "--dry-run"; then
    dry_dir=$(mktemp -d)
    trap 'rm -rf "$dry_dir"' EXIT
    wrangler r2 object put "$bucket/$prefix/$payload_path" --file "$payload" --content-type application/json --cache-control "public, max-age=31536000, immutable, no-transform" --local --persist-to "$dry_dir"
    wrangler r2 object put "$bucket/$prefix/manifest.json" --file "$manifest" --content-type application/json --cache-control "public, max-age=0, must-revalidate, no-transform" --local --persist-to "$dry_dir"
    echo "Agenda R2 dry run passed for $bucket/$prefix."
    exit 0
fi

payload_probe=$(mktemp)
manifest_probe=$(mktemp)
header_probe=$(mktemp)
cleanup_files() {
    rm -f "$payload_probe" "$manifest_probe" "$header_probe"
}
trap cleanup_files EXIT

publish_manifest() {
    manifest_file=$1
    validate_manifest "$manifest_file"
    rollback_payload=$(jq -r '.payload' "$manifest_file")
    rollback_sha=$(jq -r '.sha256' "$manifest_file")
    rollback_size=$(jq -r '.size' "$manifest_file")
    curl --fail --silent --show-error --output "$manifest_probe" "https://data.denyamsk.ru/$prefix/$rollback_payload"
    test "$(stat -f '%z' "$manifest_probe")" = "$rollback_size"
    test "$(shasum -a 256 "$manifest_probe" | awk '{print $1}')" = "$rollback_sha"
    wrangler r2 object put "$bucket/$prefix/manifest.json" --file "$manifest_file" --content-type application/json --cache-control "public, max-age=0, must-revalidate, no-transform" --remote
}

resolve_rollback_manifest() {
    candidate=$1
    test -f "$candidate" && test ! -L "$candidate" || return 1
    resolved=$(realpath "$candidate")
    test "$(dirname "$resolved")" = "$manifest_dir" || return 1
    case "$(basename "$resolved")" in
        *.json) ;;
        *) return 1 ;;
    esac
    relative=$(printf '%s\n' "$resolved" | sed "s#^$root/##")
    test "$relative" != "$resolved" || return 1
    git -C "$root" ls-files --error-unmatch -- "$relative" >/dev/null 2>&1 || return 1
    printf '%s\n' "$resolved"
}

if test "$#" -eq 1 && test "$1" = "--self-test"; then
    resolve_rollback_manifest "$manifest_dir/1.json" >/dev/null
    test ! -e "$manifest_dir/.publisher-self-test.json"
    test ! -e "$manifest_dir/.publisher-self-test-link.json"
    trap 'rm -f "$manifest_dir/.publisher-self-test.json" "$manifest_dir/.publisher-self-test-link.json"' EXIT
    cp "$manifest" "$manifest_dir/.publisher-self-test.json"
    ln -s "$manifest_dir/1.json" "$manifest_dir/.publisher-self-test-link.json"
    ! resolve_rollback_manifest "$manifest_dir/.publisher-self-test.json" >/dev/null 2>&1
    ! resolve_rollback_manifest "$manifest_dir/.publisher-self-test-link.json" >/dev/null 2>&1
    ! resolve_rollback_manifest "$manifest_dir/../manifest.json" >/dev/null 2>&1
    echo "Agenda publisher rollback-path self-test passed."
    exit 0
fi

if test "$#" -ge 1 && test "$1" = "--rollback"; then
    test "$#" -eq 2 || { echo "Rollback requires one committed agenda manifest." >&2; exit 2; }
    rollback_manifest=$(resolve_rollback_manifest "$2") || {
        echo "Rollback manifest must be a tracked regular JSON file directly under deployment/agenda/manifests/." >&2
        exit 2
    }
    publish_manifest "$rollback_manifest"
    echo "Rolled back https://data.denyamsk.ru/$prefix/manifest.json using $rollback_manifest"
    exit 0
fi

test "$#" -eq 1 && test "$1" = "--publish" || {
    echo "Usage: $0 --dry-run | --publish | --rollback <committed-manifest.json> | --self-test" >&2
    exit 2
}

uv run --with 'jsonschema[format]>=4.23,<5' python "$validator" "$payload" --schema "$schema" --check-urls --liveness-report "$header_probe"

payload_url="https://data.denyamsk.ru/$prefix/$payload_path"
payload_status=$(curl --silent --show-error --output "$payload_probe" --write-out '%{http_code}' "$payload_url" || true)
case "$payload_status" in
    200)
        test "$(stat -f '%z' "$payload_probe")" = "$expected_size"
        test "$(shasum -a 256 "$payload_probe" | awk '{print $1}')" = "$expected_sha" || {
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

publish_manifest "$manifest"

curl --fail --silent --show-error --dump-header "$header_probe" --output "$manifest_probe" "https://data.denyamsk.ru/$prefix/manifest.json"
test "$(shasum -a 256 "$manifest_probe" | awk '{print $1}')" = "$(shasum -a 256 "$manifest" | awk '{print $1}')"
tr '[:upper:]' '[:lower:]' < "$header_probe" | grep -F 'content-type: application/json' >/dev/null
tr '[:upper:]' '[:lower:]' < "$header_probe" | grep -F 'cache-control: public, max-age=0, must-revalidate, no-transform' >/dev/null
echo "Published and verified https://data.denyamsk.ru/$prefix/manifest.json"
