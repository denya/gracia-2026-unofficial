# Next-stage release plan

The App Store-ready map remains the stable baseline while new capabilities mature on isolated branches. A feature does not enter `main` because it exists; it enters only after every gate below has evidence.

## Shared gate order

1. Source-backed specification and testable user scenarios.
2. Claude Fable proposal at real device dimensions.
3. Minimal native implementation behind an independently removable feature flag.
4. Unit and integration checks, then simulator E2E on iPhone 17 Pro Max and the smallest supported iPhone.
5. Chaos checks for network, malformed data, clock/timezone, lifecycle, persistence, and permission failures relevant to the feature.
6. Final live-simulator Fable judgment with no unresolved P0/P1 issue.
7. Privacy, content-rights, accessibility, and App Store metadata review.
8. Coordinator review, clean integration, full regression suite, TestFlight build, and staged rollout.

## Stage 1: versioned datasets

- Keep bundled data as the synchronous launch source.
- Check one small mutable manifest without blocking the map.
- Download only immutable versioned payloads.
- Validate schema, version, digest, and catalog invariants before atomic last-known-good replacement.
- Preserve camera, selection, filters, labels, favorites, and visits.
- Show bundled/current data versions, manual update control, repository link, and copyright in the existing information sheet.
- Verify Cloudflare headers, cache revalidation, propagation, failure behavior, and rollback from the public endpoint.

## Stage 2: agenda core

- Reconcile official and venue/street sources into a canonical, provenance-preserving event dataset.
- Ship one adaptive native agenda with day, text, a small orthogonal filter set, favorites, nearby results, and list/map context.
- Distinguish passed, current, upcoming, changed, and cancelled events.
- Restore the exact browsing context across backgrounding and cold relaunch.
- Preserve direct source links and never copy unlicensed long-form text or imagery.

## Stage 3: planner and notifications

- The deterministic structured planner is the complete fallback and source of truth.
- Foundation Models may translate natural language only into constrained filters and validated event IDs; unsupported devices remain fully functional.
- Notifications are local, opt-in, idempotently rescheduled, bounded, and removable: favorite reminders 30 minutes before and an optional 09:00 daily summary.
- No accounts, analytics, cloud inference, remote push, or background location.

## Stage 4: Apple Watch companion

- Specification and real-size prototypes precede any Xcode target.
- V1 is a glanceable closest/favorite destination, honest bearing-and-distance guidance, and compact upcoming agenda.
- It bundles a last-known-good subset and accepts validated opportunistic phone updates without blocking launch.
- It does not claim turn-by-turn routing, continuous background tracking, or guaranteed background refresh.

## Release control

- Build 3 remains the first-release baseline while Apple reviews external TestFlight access.
- New work cannot replace the attached App Store build until its flag, data migration, device matrix, rights, privacy, and rollback evidence all pass.
- Public App Store submission is a separate confirmed action after a final strict validation and signed-in privacy-state check.

