# Versioned remote dataset verification

Date: 2026-08-18
Feature worktree base: `843e43d76e6f8f0c7fbac1acb93c74a3cfeea7f2`

## Automated tests

- iPhone 17 Pro Max Debug unit/chaos: 9 passed, 0 failed before integration review.
- Dedicated iPhone 17 Pro Max Debug UI/E2E: 1 passed, 0 failed.
- Dedicated iPhone 17e Debug full run: 9 unit/chaos + 1 UI/E2E passed, 0 failed.
- Coordinator integration review: 12 unit/chaos + 1 UI/E2E passed, 0 failed on the exclusive iPhone 17e; Release simulator build succeeded.
- UI/E2E covers map state, background/foreground, cold relaunch, manual checking, displayed versions/provenance, GitHub, copyright, and the existing photo/legal flow.
- Chaos coverage includes offline, timeout, truncated and partial JSON, corrupt cache, downgrade, unknown schema, unsafe URLs, out-of-Gràcia geometry, entrance-count drift, exact bundled media/source-reference binding, declared and streamed oversized bodies, concurrent checks, cancel-immediate-restart, repeated foreground checks, `304` with and without ETag, `404`, `500`, mid-download failure, and cancellation after atomic write before in-memory promotion.

The coordinator review also made the observable store SwiftUI-owned, removed cache-directory setup from disabled builds, disclosed the public endpoint in-app, and made publication paths/version/digest derive from the validated manifest.

The initially shared iPhone 17e result was discarded because another task launched `org.gracia2026.agenda.prototype` on the same simulator during the labels tap. The strict unchanged assertion passed on a newly created exclusive iPhone 17e, followed by a clean full-suite pass.

## Feature flag

- Debug build setting: `DEBUG REMOTE_DATASET_UPDATES`.
- Release has no `REMOTE_DATASET_UPDATES` condition.
- Release build succeeded, contained none of the update UI strings/identifiers, launched from a clean install, and rendered the unchanged map UI.

## Live R2 endpoint

- Account: `fc0ce72ebb5bf5118d409ee8a54a03b2`
- Bucket: `denyamsk-public-bucket` (WEUR)
- Custom domain: `data.denyamsk.ru` (active; `r2.dev` disabled)
- Manifest: <https://data.denyamsk.ru/gracia2026/manifest.json>
- Payload: <https://data.denyamsk.ru/gracia2026/datasets/1.json>

Live payload SHA-256: `89f5695a36bd943d3614cd164ebc07c34b38941299c67cf42d96c9dab7725d98`
Live manifest SHA-256: `7f367c79361e8d840825fb9c2ee2a574e5babe61e85f0766cd018b6341346085`

Verified responses:

- manifest: HTTP `200`, `application/json`, `public, max-age=0, must-revalidate, no-transform`, ETag, `CF-Cache-Status: DYNAMIC`;
- payload: HTTP `200`, `application/json`, `public, max-age=31536000, immutable, no-transform`, ETag, `CF-Cache-Status: DYNAMIC`;
- manifest with matching `If-None-Match`: HTTP `304`.

JSON is intentionally not forced into Cloudflare edge cache; the custom-domain object headers provide correct client semantics without a Worker or Cache Rule.

## Publication and rollback

`./deployment/publish-r2.sh --dry-run` passed against Wrangler's local R2 before any remote mutation. Remote publication uploaded the immutable payload first and mutable manifest last.

Propagation/rollback was verified without a fake dataset or extra final resource:

1. The same valid manifest was compact-formatted, producing SHA-256 `3a35e62b6d0e018e5517c1761b1309f61d4bb47906364d5326d71c0d91ba92b8`.
2. The changed bytes propagated through the custom domain with a changed ETag.
3. `./deployment/publish-r2.sh --rollback deployment/manifests/1.json` verified the referenced immutable payload before writing.
4. The live manifest returned to exact committed SHA-256 `7f367c79361e8d840825fb9c2ee2a574e5babe61e85f0766cd018b6341346085` with the original ETag and cache headers.

## Visual review

- [iPhone 17 Pro Max live versions/status](update-screenshots/iphone-17-pro-max-versions.png)
- [iPhone 17 Pro Max live footer/GitHub](update-screenshots/iphone-17-pro-max-footer.png)
- [iPhone 17e recoverable error layout](update-screenshots/iphone-17e-versions.png)
- [iPhone 17e footer/GitHub layout](update-screenshots/iphone-17e-footer.png)

Fable (`claude-fable-5`) gave a final **PASS** with no P0/P1 blockers after reviewing the implementation and all four live simulator captures.

## Checkout isolation

All implementation, XcodeGen, build, test, and deployment artifacts were produced from `/Users/denya/code/.worktrees/gracia-versioned-dataset`. The saved main checkout was never regenerated or edited by this thread. A final read-only audit observed that another concurrent task had advanced that checkout to `719484389d5d530ea346d7cf79b71dd2cfdf77c5` and left its project file modified; those external changes were preserved untouched.
