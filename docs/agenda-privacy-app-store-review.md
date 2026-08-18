# Agenda privacy and App Store review

Review date: 2026-08-18.

## Current Release baseline

Build 3 Release has `AGENDA_DESTINATION`, `AGENDA_REMOTE_UPDATES`, and `REMOTE_DATASET_UPDATES` disabled. It does not construct or parse the agenda store and does not request developer-hosted JSON. The existing App Privacy answer `Data Not Collected` remains accurate for that attached build.

## Later remote-enabled build

The app has no accounts, ads, tracking, location upload, or in-app behavioral analytics. Optional map/agenda updates are static public JSON delivered through Cloudflare R2. Requests have no account or app-specific identifier, but Cloudflare and the hosting account expose aggregate R2 request/operation metrics retained for up to 31 days for app functionality and operations. Detailed HTTP, Logpush, and Log Explorer logging is not enabled.

Before uploading a remote-enabled build, update App Store Connect to disclose `Product Interaction`, `not linked to identity`, purpose `App Functionality`, and `no tracking`. Add `Analytics` purpose only if aggregate metrics are actually used to evaluate behavior. Do not declare `Coarse Location` unless detailed server-side IP/path logging is enabled.

Downloaded last-known-good map and agenda caches stay in app-local storage and are removed when the app is deleted. User location remains on-device.

## Content and rights

The agenda stores facts, names, project-written short summaries, source URLs, timestamps, hashes/ETags, and OSM-derived coordinates only. It does not redistribute the District PDF, source descriptions, social captions, artwork, logos, or remote images. Provisional events are never called verified. OSM attribution remains visible under ODbL 1.0.

Schema 1.0 intentionally rejects deletions because it has no safe tombstone representation. Publishers must use sourced cancellation/postponement status instead of deleting an event. The notifications stage must add an explicit reviewed tombstone/removal contract before scheduling ships.
