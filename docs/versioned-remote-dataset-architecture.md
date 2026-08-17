# Versioned remote dataset architecture

## Decision

Use the existing public R2 bucket and custom domain directly:

- Cloudflare account: `fc0ce72ebb5bf5118d409ee8a54a03b2`
- bucket: `denyamsk-public-bucket` (WEUR)
- active custom domain: `data.denyamsk.ru`
- production manifest: `https://data.denyamsk.ru/gracia2026/manifest.json`
- immutable payloads: `https://data.denyamsk.ru/gracia2026/datasets/<dataVersion>.json`

The authenticated Wrangler profile can read this account and bucket. The bucket's `r2.dev` URL is disabled. Reuse these resources; create no Worker, database, bucket, or domain.

## Why direct R2 is enough

Cloudflare documents that production R2 delivery should use a custom domain and that Wrangler object uploads accept `Content-Type` and `Cache-Control` metadata. Cloudflare also documents that origin cache control distinguishes revalidated mutable content from immutable content.

Publish with:

- manifest: `Content-Type: application/json`, `Cache-Control: public, max-age=0, must-revalidate, no-transform`
- payload: `Content-Type: application/json`, `Cache-Control: public, max-age=31536000, immutable, no-transform`

The custom domain makes those headers public. JSON is not edge-cache-eligible by default without a Cache Rule, so `CF-Cache-Status` may be `DYNAMIC`; that does not weaken client correctness. The manifest must revalidate and each versioned payload never changes. Adding a Worker solely to force edge caching would add code and a deployment surface without improving this 41 KB, low-frequency update path.

Official Cloudflare sources:

- [R2 public buckets and custom domains](https://developers.cloudflare.com/r2/buckets/public-buckets/)
- [R2 object uploads and HTTP metadata](https://developers.cloudflare.com/r2/objects/upload-objects/)
- [Wrangler R2 object commands](https://developers.cloudflare.com/workers/wrangler/commands/r2/)
- [Origin Cache-Control behavior](https://developers.cloudflare.com/cache/concepts/cache-control/)
- [R2 and Cloudflare Cache](https://developers.cloudflare.com/cache/interaction-cloudflare-products/r2/)

## iOS lifecycle

Load and validate bundled/last-known-good files synchronously because they are local and small. Render that catalog immediately. Start a regular foreground `URLSession` data task from SwiftUI lifecycle work; do not await it before creating the map.

Use an ephemeral session, explicit request/resource timeouts, and `reloadIgnoringLocalCacheData` for the small manifest so every check reaches the custom domain. After a valid `200`, keep its ETag in memory and send `If-None-Match` on later checks; accept `304` only for that path. Cold launches intentionally have no stored ETag and receive the full manifest. An immutable payload is fetched only when the manifest version is newer.

Observe `scenePhase` and request a coalesced check when the app becomes active, throttled to one automatic attempt per eight hours. A manual check bypasses the throttle. Do not declare background modes or create a background session. Apple documents data tasks as short interactive requests, background sessions as the mechanism for transfers while suspended/not running, and that an app entering background may terminate soon. Atomic local persistence makes suspension or termination before commit harmless; a later foreground can retry.

Official Apple sources:

- [URLSession](https://developer.apple.com/documentation/foundation/urlsession)
- [URLSessionConfiguration](https://developer.apple.com/documentation/foundation/urlsessionconfiguration)
- [Downloading files in the background](https://developer.apple.com/documentation/foundation/downloading-files-in-the-background)
- [URL request cache policy](https://developer.apple.com/documentation/foundation/urlsessionconfiguration/requestcachepolicy)
- [ScenePhase](https://developer.apple.com/documentation/swiftui/scenephase)

## Atomic adoption

1. Decode and validate the manifest.
2. Ignore equal or lower versions.
3. Fetch the exact versioned payload path.
4. Verify SHA-256, schema/version agreement, decoding, unique IDs/numbers, place integrity, and photo references.
5. Write the complete bytes with Foundation's atomic write option.
6. Only then replace the in-memory catalog and reconcile existing session IDs.

Any error leaves the previous in-memory and persisted last-known-good catalog untouched.

## Feature flag

`REMOTE_DATASET_UPDATES` is defined only for the Debug app configuration in `project.yml`. Release compiles out the update section and `DatasetStore.featureEnabled` is false, so it loads no cache and starts no network task. Enabling Release is a separate rollout change, not part of this branch.
