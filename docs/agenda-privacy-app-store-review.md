# Agenda privacy and App Store review

Review date: 2026-08-18.

## Build 3 external baseline

Build 3 Release has `AGENDA_DESTINATION`, `AGENDA_REMOTE_UPDATES`, and `REMOTE_DATASET_UPDATES` disabled. It does not construct or parse the agenda store and does not request developer-hosted JSON. The existing App Privacy answer `Data Not Collected` remains accurate for that attached build.

## Build 4 local App Privacy declaration

The app has no accounts, ads, tracking, location upload, or in-app behavioral analytics. Optional map/agenda updates are static public JSON delivered through Cloudflare R2. Requests have no account or app-specific identifier, but Cloudflare and the hosting account expose aggregate R2 request/operation metrics retained for up to 31 days for app functionality and operations. Detailed HTTP, Logpush, and Log Explorer logging is not enabled.

Build 4 enables static map and agenda updates. Before upload, App Store Connect must disclose `Usage Data / Product Interaction`, `not linked to identity`, purpose `App Functionality`, and `no tracking`. Do not select `Analytics`: the aggregate metrics are not used to evaluate behavior. Do not declare `Coarse Location`: detailed server-side IP/path logging is not enabled.

Downloaded last-known-good map and agenda caches stay in app-local storage and are removed when the app is deleted. User location remains on-device.

## Content and rights

The agenda stores facts, names, project-written short summaries, source URLs, timestamps, hashes/ETags, and OSM-derived coordinates only. It does not redistribute the District PDF, source descriptions, social captions, artwork, logos, or remote images. Provisional events are never called verified. OSM attribution remains visible under ODbL 1.0.

Schema 1.0 intentionally rejects deletions because it has no safe tombstone representation. Publishers must use sourced cancellation/postponement status instead of deleting an event. The notifications stage must add an explicit reviewed tombstone/removal contract before scheduling ships.

## Planner and local-notification stage

Natural-language requests, deterministic interpretations, favorites, notification preferences, and schedules stay on device. The Foundation Models adapter is compile- and runtime-gated, sends no event catalog or request off device, and falls back to standard search. Local notifications use no APNs, server, account, notification service extension, background location, or background-refresh correctness claim.

The live payload and schema remain 1.0.0. An unshipped forward-only 1.1 client/schema fixture allows reviewed tombstones, but no 1.1 object or manifest is published by this stage. A pointer rollback cannot downgrade a device that already cached a higher data version; recovery requires a reviewed forward corrective version.

Notification calendar components always carry a Gregorian `Europe/Madrid` time zone. Daily summaries use 09:00, outside Madrid's repeated/nonexistent 02:00 DST hour; tests separately exercise explicit spring-gap and autumn-repeat components through `nextTriggerDate()`.

Build 4 Release enables `REMOTE_DATASET_UPDATES`, `AGENDA_DESTINATION`, `AGENDA_REMOTE_UPDATES`, `AGENDA_PLANNER`, and `AGENDA_NOTIFICATIONS` after local gates. `AGENDA_FOUNDATION_MODELS` remains absent unless an eligible physical device proves a usable, deterministic, non-fallback experience. Do not claim Data Not Collected for Build 4.
