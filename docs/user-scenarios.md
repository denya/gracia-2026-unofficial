# User scenarios and acceptance criteria

Target: iPhone Pro Max in portrait, tested in the iOS Simulator. The production dataset must contain real festival street geometry, an entrance coordinate/direction, theme, title, description, and available image credits/source links. Test automation may use a fixed local fixture with at least three streets across two themes.

## 1. First launch and current location

**Given** the app has never been opened and location permission is undecided  
**When** the user opens it and allows location while using the app  
**Then** the festival area loads without requiring an account, the map shows the decorated streets at their real coordinates, and the user's simulated position is visible.

Acceptance criteria:

- The map and street markers/segments render before or independently of the permission decision.
- The system location prompt is requested only in response to a clear user action or immediately before showing current location.
- With a simulated location inside Gracia, `Locate me` centers the map on the user without changing favorite, visited, search, or filter state.
- Loading, empty, and recoverable data-error states are visible and do not leave a blank screen.

## 2. Browse, zoom, and temporary state restoration

**Given** the map is open  
**When** the user pans and zooms, opens a street, backgrounds the app, and returns  
**Then** the same map center, zoom, selected street, search/filter, favorites, and visited styling remain.

Acceptance criteria:

- Native map gestures work without accidental street selection.
- Returning from the background does not reset or recenter the map.
- A normal view refresh/data reload preserves the same state where the platform permits it.

## 3. Street detail and entrance

**Given** decorated streets are visible  
**When** the user taps its 44-point entrance marker or a search result  
**Then** its detail opens with name, theme/group, description, available photo(s), and a clearly distinguished entrance on the map.

Acceptance criteria:

- The selected street is visually distinct from unselected streets.
- The entrance marker is placed at the dataset entrance coordinate and communicates direction when direction is supplied.
- Closing the detail returns to the unchanged map viewport.
- Missing optional photos or descriptions degrade gracefully; the street and entrance remain usable.

## 4. Search, theme filter, and grouping

**Given** streets span multiple themes  
**When** the user searches by street or theme text, or selects a theme filter  
**Then** matching streets remain visible and the result list groups them by theme.

Acceptance criteria:

- Search is case- and accent-insensitive and matches street name, theme, and description.
- Search text and theme filters combine with AND semantics and can be cleared in one action.
- The result count and no-results state are explicit.
- Selecting a result opens that street detail and moves the map only enough to reveal it.

## 5. Favorite a street

**Given** a street is visible in the map, results, or detail  
**When** the user toggles Favorite  
**Then** the change appears immediately in every representation of that street.

Acceptance criteria:

- Favorite styling remains distinguishable from selection and visited styling, including without relying on color alone.
- Toggling twice returns to the original state without duplicate records.
- Favorites persist after backgrounding and a cold relaunch.

## 6. Mark a street visited

**Given** a street is visible in the map, results, or detail  
**When** the user toggles Visited  
**Then** the street receives a consistent visited treatment while favorite status remains independent.

Acceptance criteria:

- A street may be both favorite and visited, and both states are perceivable.
- Toggling twice returns to the original state without duplicate records.
- Visited state persists after backgrounding and a cold relaunch.

## 7. Cold relaunch

**Given** the user has changed the viewport, opened a street, entered a search/filter, and marked streets favorite/visited  
**When** the app is terminated and launched again  
**Then** it restores the last useful map session without requiring network access to recover local state.

Acceptance criteria:

- Center, zoom, selected street/detail, search text, active theme filter, favorites, and visited streets are restored.
- If saved content no longer exists after a dataset update, invalid selections are discarded without blocking launch; remaining valid state is preserved.
- Restored coordinates and zoom are clamped to valid map values.

## 8. Location permission denied or unavailable

**Given** location permission is denied, restricted, or the simulated location is unavailable  
**When** the user opens the map or taps `Locate me`  
**Then** browsing, search, filtering, favorites, visited state, and street entrances continue to work.

Acceptance criteria:

- The app does not repeatedly trigger the system permission prompt.
- `Locate me` explains that location is unavailable and offers the platform-appropriate Settings path when permission is denied.
- No fabricated user position is shown; the map stays at the last viewport or festival overview.

## 9. Accessibility and mobile usability

**Given** VoiceOver, larger Dynamic Type, Increased Contrast, or Reduce Motion is enabled  
**When** the user completes scenarios 1, 3, 4, 5, and 6  
**Then** every task remains operable and its state is announced or otherwise perceivable.

Acceptance criteria:

- Interactive controls have meaningful labels, values, traits, and at least 44 x 44 pt hit targets.
- Favorite, visited, selected, entrance, and location states do not rely on color alone.
- Street results and detail content remain readable at the largest accessibility text size without clipped actions or forced horizontal scrolling.
- VoiceOver focus order follows the visible workflow; map annotations expose street name, theme, visited/favorite state, and entrance where applicable.
- Essential text uses adaptive high-contrast foregrounds; favorite, visited and entrance states always use shape or icon differences in addition to color.

## Simulator acceptance run

Use an iPhone Pro Max simulator in portrait and repeat the core flow with both light and dark appearance:

1. Reset app permissions/data; launch, allow location, and inject a Gracia coordinate.
2. Pan/zoom, open a street, verify its entrance, background/foreground, and compare the restored session.
3. Search by theme text, apply a theme filter, open a grouped result, and clear all filters.
4. Mark one street favorite, one visited, and one both; verify map, results, and detail styling.
5. Terminate/relaunch and verify viewport, open detail, filters, favorites, and visited state.
6. Deny location and repeat browse/search/state tasks; verify `Locate me` handling.
7. Repeat the core tasks with VoiceOver and the largest accessibility text size.

Release passes only when all acceptance criteria above pass with the production-shaped dataset and no crash, blank map, state loss, or blocking permission flow.
