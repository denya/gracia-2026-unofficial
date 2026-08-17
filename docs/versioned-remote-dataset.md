# Versioned remote dataset specification

## Goal

Keep the map usable immediately from its bundled canonical dataset while optionally adopting a newer, fully validated dataset from a public endpoint. Updates must never block launch, replace good data with partial data, add a database, or disturb map/session restoration.

The feature is behind the `REMOTE_DATASET_UPDATES` compilation condition. It is enabled only in Debug for this branch; Release stays bundled-only and pixel/behavior identical until rollout is explicitly approved.

## User experience

The existing information sheet gains a compact **Data updates** section. It displays:

- bundled data version;
- current data version and whether it is bundled or downloaded;
- update state (`Checking`, `Up to date`, `Update available`, or a short recoverable error);
- a native **Check for Updates** button;
- the existing GitHub repository link; and
- `© 2026 Denis Moskalets`.

Automatic checks run at most once every eight hours while the app is active, without covering or delaying the map. The manual button bypasses that throttle. A valid newer payload is applied atomically and the map keeps its camera, filters, favorites, visited streets, and any still-valid selected street. The UI never promises background downloading.

## Delivery protocol

- The app bundles canonical JSON with an integer `schemaVersion` and monotonically increasing integer `dataVersion`.
- One small mutable `manifest.json` names exactly one immutable payload path and its SHA-256 digest.
- Payload paths include their version and never change after publication.
- Only schema version `1` is accepted. Unknown/newer schemas are ignored without deleting the last-known-good file.
- A payload is accepted only when the HTTP response succeeds, the digest matches, JSON decoding succeeds, all catalog invariants pass, and its version exactly matches the manifest.
- A downloaded catalog is persisted with atomic file replacement as last-known-good. A corrupt cached file is removed from consideration, not used, and does not prevent bundled fallback.
- Downgrades and unchanged versions do not download or replace data.
- Concurrent automatic/manual checks coalesce into one request chain.
- A successful manifest response keeps its ETag in memory. Later checks in the same process send `If-None-Match`; a `304` is accepted only on that conditional path. Cold launches intentionally fetch a full manifest response.

## Testable user scenarios

1. **Bundled fallback and nonblocking cold launch**
   Given no downloaded file, or networking is offline/slow, when the app cold-launches, then the bundled map renders immediately with its bundled version while any enabled check runs independently.

2. **Update available**
   Given a manifest with a supported higher data version and matching immutable payload, when checking completes, then the payload becomes current atomically, the displayed current version changes, and valid map/session state remains.

3. **Malformed, partial, or newer-schema data**
   Given truncated JSON, missing required fields, invalid place integrity, a digest mismatch, a manifest/payload version mismatch, or an unknown schema, when checked, then the candidate is rejected and the bundled or last-known-good catalog remains current.

4. **Offline and timeout**
   Given no connection or a request timeout, when an automatic or manual check runs, then the map remains usable, last-known-good stays current, and the information sheet reports a recoverable failure.

5. **Unchanged version and HTTP 304**
   Given the manifest resolves to the current version, or conditional validation returns `304`, when checked, then no payload is fetched or rewritten and the UI reports `Up to date`.

6. **Rollback to last-known-good**
   Given a valid downloaded catalog and then any invalid, missing (`404`), or server-error (`500`) candidate, when checked or cold-relaunched, then the valid downloaded catalog remains current. Removing that cached catalog explicitly falls back to bundled data.

7. **Foreground, background, and repeated foregrounding**
   Given the map is open, when it backgrounds and foregrounds repeatedly, then map restoration is unchanged, no foreground event blocks UI, and overlapping checks are coalesced. A cancelled or suspended check may retry on the next foreground.

8. **Mid-download termination and cold relaunch**
   Given the app terminates after a payload starts but before atomic persistence completes, when cold-relaunched, then no partial candidate is visible and the previous last-known-good or bundled catalog loads.

9. **Manual Check for Updates**
   Given the information sheet is open, when the user taps **Check for Updates**, then exactly one check starts, progress is announced accessibly, repeated taps do not create concurrent fetches, and the final current/bundled versions and result are visible.

10. **Corrupt cached file**
    Given the persisted last-known-good file is corrupted, when the app launches, then validation rejects it, bundled data renders, and a later valid update can replace the bad cache.

11. **Map compatibility after content change**
    Given an update removes a previously selected or favorited place, when it is applied, then invalid selection is cleared and existing reconciliation preserves all still-valid favorites, visits, filters, labels, and camera state.

12. **HTTP and concurrency chaos**
    Deterministic tests cover `304`, `404`, `500`, timeout, offline, truncated JSON, corrupt cache, downgrade, unknown schema, concurrent checks, repeated foreground calls, and simulated termination before persistence. None may expose partial data or replace last-known-good.

## Non-goals

- No database, account, push notification, background transfer session, sync engine, third-party dependency, or silent content authoring.
- No remote images in this release; existing bundled licensed photos remain bundled and validated by filename.
- No App Store/TestFlight build or main-branch merge in this implementation thread.
