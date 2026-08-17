# Claude Fable UI review

Model: `claude-fable-5`

## Proposal findings

- P0: screen-space MapReader labels froze during held map gestures.
- P0: a fixed 116-point safe-area footer left unused space with Labels off.
- P1: number badges could cover entrance arrows in the dense Progrés cluster.
- P1: visited markers needed opaque contrast and favorite + visited needed two simultaneous indicators.

The recommended minimal solution was native Map annotations, a compact non-layout footer overlay, entrance annotations after numbers for z-order, opaque visited styling, dual status badges, and matching legend colors.

## Final live-simulator judgment

Verdict: **PASS - recommend ship.** Remaining P0/P1 blockers: **none**.

Fable inspected the current source, the booted iPhone 17 Pro Max simulator, and `/tmp/gracia-mid-drag-final.png`, captured 1.5 seconds into a four-second gesture. It confirmed:

- Number badges stayed attached to their street polylines mid-drag.
- Labels-off collapsed to a compact 56-point overlay without resizing the map.
- Entrance arrows rendered above number badges.
- Favorite, visited, and combined states remained distinguishable.
- Legend colors matched map markers and state survived cold relaunch.
- Primary controls met 44-point targets after increasing legend chip padding from 7 to 8 points.

The final release review also inspected the four 1320 x 2868 App Store screenshots and a fresh live-simulator capture. It confirmed that the Progrés cluster is understandable through both nearby labels and grouped search results, the custom arrows use audited GPS bearings, the photo detail exposes its author, license, source, and resize disclosure, and the legal sheet clearly states privacy, non-affiliation, MIT, and OSM/ODbL terms.

Automated suite at final judgment: 2 passed, 0 failed. App Store screenshot validation: 4 ready, 0 errors, 0 warnings.
