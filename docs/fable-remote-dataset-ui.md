# Fable remote dataset UI gate

Model: `claude-fable-5`
Stage: pre-implementation
Live reference: settled iPhone 17 Pro Max simulator capture, `/tmp/gracia-versioned-baseline-ready.png`

## Proposal

Keep the map screen pixel-identical. Put the complete feature in one new **Data updates** section in the existing `LegalNotice` `List`, immediately before **Open source**:

1. `LabeledContent("Bundled version", value: ...)` with identifier `dataUpdates.bundledVersion`.
2. `LabeledContent("Current version", value: "… · Bundled/Downloaded")` with identifier `dataUpdates.currentVersion`.
3. One native status row with identifier `dataUpdates.status`:
   - progress indicator plus `Checking…`;
   - `Up to date`;
   - `Update available — installing…`; or
   - `Couldn't check for updates. Your map is unchanged.`
4. A plain List-row `Button("Check for Updates")` with identifier `dataUpdates.check`, disabled while checking.
5. Footer: `Updates are checked only while the app is open. © 2026 Denis Moskalets` with identifier `dataUpdates.footer`.

Keep the existing GitHub link visually unchanged and add identifier `legal.github`. Announce status transitions to VoiceOver. Use only standard scrolling List layout and native row sizing, with no fixed heights or Dynamic Type cap.

## Explicit exclusions

No map badge/banner, launch spinner, alert/toast, last-checked timestamp, extra screen or tab, pull-to-refresh, percentage progress, cancel button, or schema/digest detail.

## Judgment

Fable judged the proposal against the live Pro Max UI, the smallest supported iPhone, Dynamic Type, VoiceOver, nonblocking launch, manual checking, version/provenance display, GitHub, copyright, and the prior map-first review.

**VERDICT: PASS**

The disabled feature build must remain visually identical to the baseline. The enabled UI must use the existing sheet and leave all map chrome and restoration behavior unchanged.

## Final live-simulator judgment

Fable reviewed the implemented source and four retained XCTest screenshots from dedicated iPhone 17 Pro Max and iPhone 17e simulators. It found no P0/P1 blockers and confirmed:

- exact placement and native controls from the proposal;
- no new map chrome or launch blocking;
- clean compact-device wrapping;
- Dynamic Type-compatible rows and VoiceOver announcements;
- visible bundled/current version provenance, manual check, GitHub, and `© 2026 Denis Moskalets`; and
- a clear recoverable endpoint-error state before deployment.

**FINAL VERDICT: PASS**
