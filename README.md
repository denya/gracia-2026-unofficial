# Gràcia 2026 agenda data snapshot

Isolated data-ingestion package. It does not edit the production Swift app, Cloudflare, App Store Connect, or the production repository.

## Result and boundary

- `agenda.2026.json` is the only canonical agenda payload.
- `source-ledger.csv` is the flattened source audit; field-level accepted, corroborating, conflicting, and rejected observations remain in each event's `claims` array.
- `coverage-report.md` gives counts and exact gaps.
- `day-of-review-queue.csv` is the completed 18 August source-review ledger: all 40 rows carry a checked timestamp, exact checked source IDs, result, evidence note, and next action.
- Coverage is deliberately `partial`: every explicitly timed District event-grain item was ingested, but the 23 street-commission timetables and the Fundació app runtime programme were not available as approved event-level sources. Operational service windows are separately excluded in the coverage report.

## Reproduce

The 52-page District PDF has a valid native text layer. Do not OCR it.

```sh
mkdir -p .cache
curl -L --fail --output .cache/district-programme-2026.pdf \
  'https://img.beteve.cat/wp-content/uploads/2026/08/Programa_de_la_Festa_Major_de_Gracia_2026-districte-2026-08-10.pdf'
python3 /Users/denya/code/relocation_agency-vibe-coding/ai-relocant-agent/scripts/doc_prep.py read \
  .cache/district-programme-2026.pdf --no-ocr --out .cache/district-programme-2026.txt
python3 build_agenda.py
uv run --with 'jsonschema[format]>=4.23,<5' python validate_agenda.py --self-test
uv run --with 'jsonschema[format]>=4.23,<5' python validate_agenda.py \
  --previous /path/to/previous/agenda.2026.json --check-urls
```

`build_agenda.py` verifies the PDF SHA-256 and required text locators before normalizing the reviewed factual observations. Output bytes are deterministic: UTF-8, LF, sorted keys, and stable source/event ordering.

## Binding source rules

Fields are resolved independently in this order:

1. Contemporaneous cancellation/reschedule from the controlling organizer, venue, or commission.
2. Contemporaneous organizer, venue, commission, Fundació, or District event page.
3. District PDF only for District/culture-popular/municipal programming.
4. Betevé or another named newsroom for corroboration/discovery.
5. Specialist listings and prior-chat work as leads.

Equal-rank conflicts preserve both claims and become `disputed`. Lower-ranked conflicts are retained as `rejected`; the CAT/District versus LOS40 Plaça del Folk times demonstrate this. A provisional record cannot support push or definitely-live language.

Specification reconciliation: `agenda.example.json` labels the District PDF `authorityRank: 2`, but the binding README precedence list places that PDF at rank 3 and the verified gate requires rank 1/2. This dataset follows the binding rules: the PDF is rank 3 and District-only events are provisional. The schema itself is copied without changes.

## Identity, revisions, freshness, and deletion safety

- The first accepted identity is `fmg26-YYYYMMDD-HHMM-venue-short-title`; after publication it is opaque and must not be regenerated.
- Title, time, venue, or status changes keep the ID and increment `revision`.
- A true replacement gets a new ID plus `supersedesEventId`; a reschedule keeps the original ID.
- The validator checks prior snapshots, blocks any silent deletion, blocks deletion over 10%, blocks moves over six hours or 500 m, and requires a revision increment for tracked changes.
- Festival-day grouping subtracts one day for civil times before 06:00. Soumeya at `2026-08-19T00:00:00+02:00` therefore belongs to festival day 18 while keeping the correct civil timestamp.
- Before live publication, work `day-of-review-queue.csv` against controlling sources and add a new claim; do not overwrite old evidence.

## 18 August day-of review

The pass at `2026-08-18T03:11:00+02:00` covered every one of the 40 festival-day rows:

- Six CAT Plaça del Sol events remain verified from the current organizer schedule.
- Biblioteca Virtual's event detail verifies `Narració per correspondència` at 11:30 and supplies its one-hour duration. Its venue page has a general indefinite-strike warning but no event cancellation, so the queue requires an immediate operational recheck before travel.
- The Sorollada organizer post confirms the 18 August edition and four performers, but not 21:00 or Plaça del Raspall. The exact slot remains specialist-listing-only and provisional.
- The other 32 rows remain provisional. The current Fundació calendar exposes no events for 18 August; relevant organizer pages exposed no current event-grain schedule or change notice. Absence is not cancellation evidence.

No searched current controlling source reported a cancellation or reschedule. This is not proof that every provisional event is live: provisional rows cannot drive a definitely-live label or push notification.

Schema 1.0.0 cannot represent a tombstone or structured exceptional-delta approval. This initial snapshot has no removals. Until a reviewed schema revision adds those fields, deletions and large moves fail closed rather than being silently encoded as cancellations.

Proposed, **not applied**, for a future schema 1.1.0:

- Add `lifecycle: active | tombstone`, `removedAt`, and `removalSourceIds` while retaining the last known schedule/venue so favorites can reconcile. Evidence: the binding protocol requires one-edition tombstones, but schema 1.0.0 has neither a tombstone status nor removal fields.
- Add `changeReview` with `reviewedAt`, `note`, and `sourceIds`. Evidence: the binding delta rule allows reviewed moves over six hours or 500 m, but schema 1.0.0 has no structured review marker.

## Coordinate provenance

Decorated spaces reuse the existing production-map `placeId` and pinned OSM-derived geometry. Most use the frozen `labelCoordinate`; the Capelleta de Sant Roc venue intentionally uses `Llibertat.path[0]`, the pinned Llibertat/Fraternitat intersection vertex, rather than the street-label coordinate. Other venues use direct OpenStreetMap element coordinates. Two route/street anchors that are only mapped in the District programme cite the official PDF map and are explicitly venue anchors, not surveyed geometry.

## Rights

Facts, short project-authored summaries, URLs, timestamps, hashes/ETags, and names only. No PDF redistribution, long descriptions, images, logos, captions, post artwork, or automated social scraping. OSM coordinates require OpenStreetMap contributor attribution under ODbL 1.0. Public social URLs require manual review without login bypass or prohibited collection.
