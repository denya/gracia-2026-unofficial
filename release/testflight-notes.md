# TestFlight - Build 4 What to Test

1. On **Map**, check labels, favorites, visited state, entrance arrows, search, location allowed/denied, and relaunch restoration.
2. On **Agenda**, compare List, Calendar, and Map. Open an event and check its source links and Verified/Provisional wording. Coverage is intentionally partial.
3. Try standard planner requests in Catalan, Spanish, and English. Results must remain grounded in visible catalogue items and update deterministically when the request changes.
4. Favorite a future event, open notification settings, and enable its local reminder. Permission should be requested only then. Turn the preference off and confirm the pending reminder is removed.
5. Enable the daily agenda preview, verify the shown dates, then test foreground, background, relaunch, and notification-tap routing. iOS Focus, Scheduled Summary, sound settings, and device state may delay or suppress an alert.
6. Open **Unofficial, privacy & terms** and verify the privacy, source, rights, GitHub, and OSM links.

Build 4 adds live static map/agenda updates, a partial sourced agenda, deterministic standard on-device planning, and optional local notifications. It remains independent and unofficial. It has no accounts, ads, tracking, location upload, in-app behavioral analytics, APNs, or background location. Static JSON uses Cloudflare R2; 31-day aggregate request/operation metrics are disclosed as Product Interaction, not linked, no tracking, for App Functionality only.
