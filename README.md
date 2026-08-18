# Gràcia 2026: Unofficial Map

An independent, open-source iPhone map for the 23 decorated spaces at Festa Major de Gràcia 2026.

This project is unofficial and is not affiliated with the Fundació Festa Major de Gràcia, betevé, Barcelona City Council, or Apple.

## What works

- Real MapKit street geometry and optional current location
- Entrance arrows and decorated extents derived from the linked 2026 map
- Persistent numbered labels with a current-viewport name/theme legend
- Search by street, theme, shared group, or independent summary
- Favorites, visited streets, and complete map-state restoration
- Dynamic Type, increased contrast, light/dark mode, and VoiceOver labels
- No accounts, ads, tracking, location upload, in-app behavioral analytics, background location, or background transfer
- Optional feature-gated static JSON updates use Cloudflare R2; the current Release keeps those flags disabled
- Optional versioned public dataset checks in Debug; Release remains bundled-only behind `REMOTE_DATASET_UPDATES`

The app bundles factual festival data, independent short summaries, and nine documentary photos by KRLS under CC BY 4.0 with per-photo source and license links. It does not redistribute betevé/Fundació photos, the official PDF, or copied long-form descriptions.

## Build

Open `GraciaMap.xcodeproj` in Xcode 26 or newer and run the `GraciaMap` scheme. Simulator builds require no signing setup. For a physical device, select your Apple development team and use a bundle identifier you control.

The checked-in Xcode project has no runtime dependencies. XcodeGen is needed only after editing `project.yml`:

```sh
xcodegen generate
xcodebuild -project GraciaMap.xcodeproj -scheme GraciaMap -destination 'platform=iOS Simulator,name=iPhone 17 Pro Max' test
```

Acceptance scenarios live in `docs/user-scenarios.md`.

Remote dataset protocol, cache behavior, publication, and rollback are documented in `docs/versioned-remote-dataset.md`, `docs/versioned-remote-dataset-architecture.md`, and `deployment/README.md`.

## Privacy, terms, and sources

- [Privacy and short terms](PRIVACY_AND_TERMS.md)
- [Sources and attribution](ATTRIBUTIONS.md)
- Code license: [MIT](LICENSE)

The MIT license covers this project's source code. Third-party names, marks, map data, and linked materials remain their owners' property.
