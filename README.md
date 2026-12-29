<div align="center">

<img src=".github/assets/banner.svg" alt="Photrail — Your travel history, automatically." width="100%" />

<br />

**Your travel history, automatically.**

Photrail turns your photo library into a beautiful travel map. It reads the GPS metadata already embedded in your photos — no manual tagging, no accounts, no cloud.

![Platform](https://img.shields.io/badge/platform-iOS%2018%2B-0b0e1f?style=flat-square&logo=apple)
![Swift](https://img.shields.io/badge/Swift-SwiftUI-4f45e6?style=flat-square&logo=swift&logoColor=white)
![Privacy](https://img.shields.io/badge/privacy-100%25%20on--device-8c4dd9?style=flat-square)
![License](https://img.shields.io/badge/license-GPLv3-a3a6ff?style=flat-square)
[![Website](https://img.shields.io/badge/website-photrail.berendvandenbussche.be-38216b?style=flat-square)](https://photrail.berendvandenbussche.be)

</div>

---

> **Contributing?** This README is written for you. Start with [Quick start](#quick-start) to get it running, then [How it works](#how-it-works) and [Architecture](#architecture) for the mental model. [Conventions](#contributing) covers the house rules (pure engines, localize everything, versioning). Issues and PRs welcome.

## Contents

- [Quick start](#quick-start)
- [How it works](#how-it-works) — scanning pipeline · trip detection · datasets
- [Project structure](#project-structure)
- [Architecture](#architecture) — principles · key decisions
- [Testing](#testing)
- [Localization](#localization)
- [Privacy](#privacy)
- [Contributing](#contributing) — conventions · versioning
- [What it does](#what-it-does) — feature reference
- [License](#license)

## Quick start

**Requirements:** iOS 18+, Xcode 16+.

1. Clone the repo and open `Photrail.xcodeproj`.
2. Select your team in **Signing & Capabilities** and run the **`Photrail`** scheme on a **physical device** — the photo library and geocoding are unreliable in the Simulator.
3. The geographic datasets are committed and bundle automatically — no setup needed.

Optional capabilities (the app runs fine without either):

- **Widgets** — the app and the `PhotrailWidgets` target both need the **App Group** `group.com.berend.photrail`. The shared stats snapshot is published there after each scan. Run the `Photrail` scheme, not `PhotrailWidgets` (running the widget scheme directly needs an `_XCWidgetKind` env var).
- **Trip Insights (Apple Health)** — the app target needs the **HealthKit** capability. The entitlement is already in `Photrail/Photrail.entitlements`; confirm it shows in Signing & Capabilities and let automatic signing regenerate the profile. It's opt-in at runtime.
- **Compare links** — **Associated Domains** (`applinks:photrail.berendvandenbussche.be`) opens `/compare` links in the app; the website serves the matching `apple-app-site-association`. Without it, test with `xcrun simctl openurl booted "<compare link>"`.
- **Game Center** — the **Game Center** capability, plus the achievements and leaderboards (`photrail.achievement.*`, `photrail.leaderboard.*`) in App Store Connect. Opt-in at runtime.
- **In-app purchase** — `Photrail.storekit` is a local StoreKit configuration for the Lifetime unlock; select it in the scheme to test purchases in the Simulator.

<details>
<summary>Testing background execution</summary>

With the Xcode debugger paused after launch:

```
e -l objc -- (void)[[BGTaskScheduler sharedScheduler] _simulateLaunchForTaskWithIdentifier:@"com.berend.photrail.scan"]
```
</details>

## How it works

Photrail is a pipeline: **photos → GPS → offline geocoding → stats/trips/personality → UI**. Everything runs on-device — nothing touches the network, not even city names.

### Scanning pipeline

```
App launch
    └── Permission granted → show dashboard (stats from the store if available)
            └── Enumerate library if changed → insert new photo rows (GPS + altitude)
                    └── (Boundary dataset version changed? → silently re-resolve all countries)
                    └── Resolve countries OFFLINE for new photos        → core features appear
                            └── fires "new country" notifications, publishes widgets
                    └── Resolve cities OFFLINE (bundled cities1000)      → city lists fill in
                            │  nearest-city lookup, no network, no rate limit
                            └── each result persisted row-by-row → fully resumable
            └── Personality profile recomputed off-main and cached (home photos excluded;
                    Health signals folded in per trip when Trip Insights is enabled)

Trip Insights (opt-in, lazy — computed when a trip is opened, never during the scan)
    └── Enable from a trip / the Me tab → read-only Health permission sheet
            └── Query the trip's date window (heart rate, flights, energy, steps, workouts)
                    └── TravelInsightsEngine assembles the result (pure)
                            └── cached in TripInsightsStore, keyed by trip id + photo signature
```

Every result is persisted to a local SwiftData store as it completes, so closing or killing the app never loses progress. A two-pass design (countries first, then cities) means the core features appear in seconds and city names enrich right after — both passes are fully offline, so even very large libraries resolve quickly.

### Trip detection

`TripDetector` groups photos, in time order, into trips — a continuous journey away from home that can **span several countries**. A trip ends when:

- **You're back in your home country** — any photo in `homeCountryCode` ends the trip (also a photo within `homeRadiusKm` of your set home coordinate). A journey is time spent *abroad*.
- **The next photo is unlikely to belong to the same journey** — scored by a **same-trip probability** rather than a flat time cutoff. It weighs the distance between the two places, whether they share a continent, the size of the time gap, and whether *home sits between them* (a natural round trip). A short hop stays in one trip even across a border; a quick flight back through home splits into two.

Two inputs are cleaned out **before** grouping so they can't corrupt a trip:

- **GPS spikes** — a photo thousands of km from *both* neighbours while those neighbours are close together (a screenshot, a saved/received image, or a location that defaulted to home) is dropped.
- **Airport transit** — a photo taken at a major international hub (`AirportCatalog`) is treated as a layover, so a stopover country never joins the trip (no "Germany + Brazil" for a Brazil holiday).

Both are excluded from *trip grouping* only; the photos still count toward overall country/city stats.

### Bundled datasets

Committed under `Photrail/` and bundled automatically:

| File | Source | License | Purpose |
|---|---|---|---|
| `countries.geojson` | `ne_10m_admin_0_countries` | Natural Earth (public domain) | coordinate → country |
| `coastline.geojson` | `ne_50m_coastline` | Natural Earth (public domain) | distance to nearest coast (Coastal personality) |
| `places.geojson` | `ne_10m_populated_places_simple` | Natural Earth (public domain) | distance to nearest city (Urban vs. Nature) |
| `cities1000.tsv` | GeoNames `cities1000` | CC BY 4.0 | coordinate → nearest city name (offline city resolution) |
| `regions.tsv` | `ne_10m_admin_1_states_provinces` | Natural Earth (public domain) | visited areas on the map and % of a country explored |
| `regionnames.tsv` | same file | Natural Earth (public domain) | what those regions are called, in English and Dutch |

`cities1000.tsv` is every place with a population of ≥1,000 (~170k rows), trimmed to `name · lat · lon · countryCode · population`. GeoNames is **CC BY 4.0**, so it requires attribution — credited in the Me tab.

`regions.tsv` and `regionnames.tsv` are made by `Tools/build_regions.py` from the Natural Earth GeoJSON (needs only Python, takes about two minutes). The first holds each country's own regions; regions above 12,000 km² are cut into areas around their largest towns, and the tiny municipalities of a few countries (UK, Slovenia…) are joined. The two files share their region numbers, so always replace both. Nothing per photo is stored from them, so changing them needs no `DATASET_VERSION` bump.

Keep the GeoJSON versions lightly simplified (≥30%) — over-simplifying borders misplaces towns near boundaries. When swapping any **other** geo dataset, bump the single **`DATASET_VERSION` in `Config/Version.xcconfig`** — existing installs re-resolve both countries and cities on the next scan. (Scoring-only changes still use the personality signature.)

## Project structure

Clean MVVM with Swift Concurrency throughout. Persistence is SwiftData (SQLite); services are actors; scoring engines are pure and unit-tested.

```
Photrail/
├── App/
│   ├── RootView.swift                  State machine: onboarding → tabs
│   └── MainTabView.swift               Tab bar: Today · Map · Places · Me
├── Models/
│   ├── GeoPhoto.swift                  Lightweight Sendable photo DTO
│   ├── StoredPhoto.swift               SwiftData @Model — one SQLite row per photo
│   ├── CountryStat.swift               Aggregated country stats (+ trip count, coordinate)
│   ├── CountryStory.swift              A country page's content: regions, places, trips, cover photo
│   ├── TripStory.swift                 A trip page's content: photos per place or per day
│   ├── ContinentStory.swift            A continent page's content: map, countries, famous places
│   ├── WonderStory.swift               A wonder page's content: visits and photo spots
│   ├── ContinentStat.swift             Continent enum + per-continent aggregation
│   ├── Wonder.swift                    Wonder/landmark + per-site match radius & category
│   ├── Trip.swift                      A journey away from home (multi-country; primary +
│   │                                   countries, stops, route distance, altitude, wonders)
│   ├── ManualCountry.swift             A hand-added, photo-less country (keeps stats accurate)
│   ├── Memory.swift                    An "On This Day" memory (past-year photos for today)
│   ├── TravelStats.swift               Full stats snapshot + widget snapshot + mocks
│   ├── TripInsights.swift              Per-trip HealthKit insights result (cached, Codable)
│   └── HealthMetrics.swift             Insight sub-types (excitement, milestone, food, workout, persona)
├── Services/
│   ├── PhotoScanService.swift          Extracts GPS metadata from PHAsset library
│   ├── OfflineCountryGeocoder.swift    On-device coordinate → country (bundled GeoJSON)
│   ├── OfflineCoastline.swift          On-device distance to nearest coast (bundled GeoJSON)
│   ├── OfflineRegions.swift            On-device regions per country (bundled regions.tsv + names)
│   ├── VisitedRegionBuilder.swift      Visited places → filled regions + share of a country
│   ├── OfflinePlaces.swift             On-device distance to nearest city (bundled GeoJSON)
│   ├── OfflineCityGeocoder.swift       On-device coordinate → nearest city name (bundled cities1000.tsv)
│   ├── LocalSearchCompleter.swift      Apple Maps city autocomplete for setting home
│   ├── PhotoCurator.swift              Vision aesthetics + scene classification → best shots
│   ├── PhotoStore.swift                @ModelActor — serialized SwiftData access
│   ├── ContinentMapper.swift           ISO country code → continent
│   ├── WonderCatalog.swift             Static catalog of wonders & landmarks
│   ├── WonderDetector.swift            Location-based wonder matching (image-recog ready)
│   ├── TripDetector.swift              Groups photos into multi-country journeys (home-country
│   │                                   boundary + same-trip probability; spike/airport filtering)
│   ├── AirportCatalog.swift            Major international hubs → layover-transit exclusion
│   ├── CountryCatalog.swift            All countries (name + flag) for manual entry
│   ├── StatisticsEngine.swift          Pure [GeoPhoto] → TravelStats transformation
│   ├── MemoriesEngine.swift            Pure [GeoPhoto] → "On This Day" memories
│   ├── LocalizedCounts.swift           Plural-aware localized count phrases (days/trips/…)
│   ├── TripCalendar.swift              Pure [Trip] → per-day flags for a month
│   ├── TripCoverStore.swift            Caches each trip's curated hero photo
│   ├── PlannedTripCoverStore.swift     Pictures users add to planned trips (copies, one file per plan)
│   ├── NotificationService.swift       Local "new country" notifications
│   ├── BackgroundTaskService.swift     BGProcessingTask scheduling and execution
│   ├── TravelPersonality/              Pure scoring engine (category → score → profile;
│   │                                   optional Health direction folded in per trip)
│   ├── HealthKit/                      Opt-in Insights: HealthKitService (actor, only file
│   │                                   importing HealthKit), TravelInsightsEngine (pure),
│   │                                   TripInsightsStore (cache), PhotoAuthorship (capture guard)
│   ├── Recap/                          Year recap model and season, travel title + travel score
│   ├── Sharing/                        Share cards (templates, recap, collage, trip, calendar), renderer,
│   │                                   presenter; Video/ renders trip and year films to .mp4
│   ├── Store/                          StoreKit Lifetime unlock + the one free trip film
│   ├── Compare/                        Compare-with-a-friend link (countries in the #fragment) + QR code
│   └── GameCenterService.swift         Opt-in achievements + leaderboards (GameKit)
├── ViewModels/
│   └── AppViewModel.swift              @Observable root state + scan pipeline
├── Localizable.xcstrings               String Catalog (English + Dutch)
├── Views/
│   ├── Onboarding/                     Onboarding + permission denied screen
│   ├── Dashboard/                      Today feed: mini-map peek, On This Day, recap entry,
│   │                                   stat strip, highlights, recent trips
│   ├── Map/                            Map tab: full-screen world map (pin → country)
│   ├── Places/                         Places tab: segmented catalog (Countries/Trips/
│   │                                   Continents/Wonders) + manual country picker + activity
│   ├── CountryDetail/                  Mini map + collapsible trips/cities + lazy photo grid
│   │                                   + full-screen zoomable photo viewer
│   ├── TripDetail/                     Hero cover + trip map + photos per place or day + wonders
│   │                                   + photos + share-card preview
│   ├── Insights/                       Trip Insights section, workout-chapter sheet, opt-in prompt
│   ├── Calendar/                       Travel calendar: month grid of trip-day flags + share
│   ├── ContinentDetail/                Cover + map of visited countries + photos per country (or famous places to see)
│   ├── Wonders/                        A wonder's page: photos per visit + map of where they were taken
│   ├── Recap/                          Year in Travel, played like a story (tap / hold) + film finale
│   ├── Planner/                        Planned trips: countries, dates, flights, plan page
│   ├── Achievements/                   Achievement grid, unlock toast, shareable achievement video
│   ├── Compare/                        QR share sheet + friend comparison
│   ├── Store/                          Lifetime paywall
│   ├── WhatsNew/                       Reusable one-time "What's new" sheet (WhatsNew.current)
│   ├── Profile/                        Me tab: avatar, personality, home, reindex, recaps, toggles
│   └── ShareCard/                      Share composer (templates + backgrounds)
├── Components/                         StatCard, SectionHeader, PhotoThumbnail, ScanBanner,
│                                       LogoView (brand mark), MiniMapDots, JourneyMapView,
│                                       TripMapView (pins + route line), LocationMiniMap,
│                                       FlowLayout, CardStyle (shared card modifier), FlagCluster,
│                                       DetailHeader, PhotoGridSection, TappablePhotoThumbnail
└── Shared/
    └── WidgetSharedStats.swift         App Group snapshot (member of app + widget targets)

PhotrailWidgets/                        Widget extension (Travel Stats, World Wonders, Trip Countdown)
                                        + its own Localizable.xcstrings (separate target)

Config/
├── Info.plist                         App Info.plist (usage strings, etc.)
└── Version.xcconfig                   Single source of truth for app + widget versions
```

## Architecture

Guiding principles, and why they hold:

- **Pure scoring engines.** Personality, travel score, title, and insights are plain value-in/value-out types with no SwiftUI or framework dependencies — deterministic and unit-testable.
- **Actors for I/O.** Every service that touches the photo library, SwiftData, or HealthKit is an `actor`, so large libraries process off the main thread without data races.
- **SwiftData as a rebuildable cache.** Per-photo row upserts mean geocoding is written incrementally and survives an abrupt exit; on a migration failure the store is wiped and recreated, never crashing.
- **Fully on-device.** No geocoding step touches the network — countries and cities both resolve from bundled datasets.

### Key decisions

| Decision | Reason |
|---|---|
| Fully offline geocoding (country / coastline / places GeoJSON + cities1000 nearest-city + point-in-polygon / nearest-point) | Instant, private, no rate limit, no third-party TOS, no network at all — countries *and* city names resolve on-device |
| Multi-country trips scored by same-trip probability (distance, continent, gap, home-between) | Models real journeys — a Euro-trip is one trip across countries; two separate holidays days apart don't merge just because they fall within a week |
| GPS-spike + airport-transit filtering before grouping | A stray home-GPS photo or a layover can't split a trip or inject a transit country; excluded from grouping only, still counted in overall stats |
| Home country (not just a 50 km radius) ends a trip | A journey is time abroad; passing back through your own country — any city — correctly closes the trip |
| Two-pass scan (countries → cities, both offline) | Core features complete in seconds; city names enrich right after, with no network wait |
| SwiftData (`@Model` + `@ModelActor`) | Per-photo row upserts — geocoding is written incrementally and survives an abrupt exit |
| `actor` for all services | Prevents data races when processing large libraries off the main thread |
| Archived `PHPhotoLibrary` change token | Reliably skips re-enumerating an unchanged library on launch |
| Cities resolved offline from bundled `cities1000` (nearest-city over a 1° grid index) | Replaces the old rate-limited `CLGeocoder` pass — the bottleneck on large libraries; now instant and network-free |
| Home set via Apple Maps search (`MKLocalSearchCompleter`) → stored coordinate | Any city, not just those found in photos; a precise origin for the furthest-trip and home-exclusion logic |
| `BGProcessingTask` (not `BGAppRefreshTask`) | Enumerating and geocoding a large library can run for minutes; refresh tasks cap at ~30s |
| Single `DATASET_VERSION` flag (Version.xcconfig) for all geo datasets | Bumping one number re-resolves countries and cities together; the personality signature covers scoring-only changes |
| Pure scoring engines (personality, score, title, insights) | Decoupled from SwiftUI, deterministic, unit-tested |
| HealthKit isolated behind one `actor`; `TravelInsightsEngine` stays pure | Only `HealthKitService` imports HealthKit; the engine takes raw sample arrays, so all insight logic is unit-testable without entitlements or a device |
| Per-trip insights cached (`TripInsightsStore`, keyed by trip id + photo signature) | HealthKit queries are slow; compute once and reuse — the Insights UI and the personality tilt share the same cache |
| Photo authorship by capture heuristics, not device identity | EXIF device model can't tell your iPhone from a friend's and is meaningless after an upgrade/transfer; ruling out screenshots/shared/messaging files keeps biometrics off photos you didn't take |
| Health folds into personality as a per-trip *direction*, scaled to photo evidence | Lets climbs/steps/workouts shift a trip's flavour without overwhelming the photos; gated on the Insights opt-in and degrades to photo-only |
| EXIF altitude captured at scan | Drives the Mountain personality and the recap's highest-peak slide, no dataset needed |
| Vision best-shots (aesthetics + classification) | On-device curation of the recap's photo collage; matched to personality, time-spaced, skips people/pets/screenshots |
| High-res image requests (network allowed) | Optimized-Storage libraries fetch full-res originals from iCloud instead of blurry local thumbnails |
| Self-healing ModelContainer | The store is a rebuildable cache; on a migration failure it's wiped and recreated, never crashing |

## Testing

`⌘U` runs the unit tests. Because the scoring engines are pure, most logic is testable with no device or entitlements:

- **Trip detection** (`PhotrailTests/TripDetectorTests.swift`): same-trip probability, home-country boundary, GPS-spike rejection, airport-layover exclusion, border-town hops, and fast-trip-through-home splits.
- **Travel personality** (`PhotrailTests/TravelPersonalityEngineTests.swift`): classification, home-radius exclusion, percentage normalization, confidence scaling.
- **Trip Insights** (`PhotrailTests/TravelInsightsEngineTests.swift`): elevation-milestone selection, food-equivalent math, persona thresholds, heart-rate-to-photo matching, workout grouping, the photo-authorship filename heuristic, and the Health→personality direction vectors.
- **Planned trips, sharing & compare** (`PlannedTripTests`, `DestinationRankerTests`, `FreeFilmAllowanceTests`, `CompareLinkTests`): plan dates and trip matching, destination suggestions, the free-film rule, and strict parsing of compare links.

> Trip Insights' on-device UI can't be exercised in unit tests — it needs the HealthKit capability and a device (or a simulator seeded with Health data). The pure engine is fully covered.

## Localization

Photrail ships in **English** and **Dutch (Flemish)** via **String Catalogs** (`.xcstrings`). The app and widget each have their own catalog (separate targets). iOS picks the language from the device; users can override per-app in **Settings → Photrail → Language**.

Conventions:

- SwiftUI `Text("literal")` / `.navigationTitle("…")` localize automatically. Strings passed through reusable components use `LocalizedStringKey`; strings built in code use `String(localized:)`.
- **Counts** go through `LocalizedCounts` (`L.days`, `L.trips`, …) for grammatically correct plurals.
- **Country names and dates** come from the system (`Locale` / `DateFormatter`). **City names** are data (from the bundled `cities1000` dataset) and stay as-is.
- **Shareable cards stay English by design** (international audience): each card forces `\.environment(\.locale, "en_US")` and uses the English-only helpers (`Trip.englishDisplayName`, `TravelCategory.englishTitle`, `Trip.englishDateRange`, `TravelTitle` / `TravelScore.tier`).

**Adding a language:** add it under **Project → Info → Localizations**, then fill the new column in each `Localizable.xcstrings`. Untranslated keys fall back to English.

## Privacy

- No backend, no accounts, no analytics.
- **Country, city, continent, coastline, city-remoteness, wonder, trip, "On This Day" and personality detection all run 100% on-device** using bundled datasets — no network, no third party.
- **Nothing is geocoded online.** City names now come from the bundled GeoNames `cities1000` dataset, so no coordinates ever leave the device. (Setting your home uses Apple Maps search — a coordinate lookup you initiate, not photo data.)
- **Apple Health** (Trip Insights) is **opt-in and read-only**, queried entirely on-device; nothing is written back and no health data leaves the phone. Revocable in the Health app / Settings.
- Image data is only loaded when displaying thumbnails; all travel data lives in a local SwiftData database. Photo library access is **read-only** and revocable anytime.
- **Compare links** carry your country list in the URL **fragment** (after `#`), which browsers never send to a server — the website only shows a download page. Nothing is uploaded; you choose who gets the link.
- **Game Center** is **opt-in** (off by default). When on, your achievements, your number of countries, cities and kilometres, and your highest point go to Apple's Game Center so friends can compare. Turning it off stops reporting.
- Ships an Apple **privacy manifest** (`PrivacyInfo.xcprivacy`, app + widget): no tracking, no data collected, `UserDefaults` declared with reason `CA92.1`. App Store label: **Data Not Collected**.

## Contributing

Issues and pull requests are welcome. A few house rules that keep the codebase consistent:

- **Keep scoring logic in pure engines.** New analysis (a stat, a personality signal, an insight) should be a pure function/type in `Services/…`, with a unit test — not logic baked into a view or a service that does I/O.
- **Isolate side effects in actors.** Anything touching Photos, SwiftData, HealthKit, or the network belongs in an `actor` service.
- **Localize new user-facing strings** (English + Dutch) in the right catalog. Remember shareable cards stay English.
- **Add tests** for engine changes — `TripDetectorTests`, `TravelPersonalityEngineTests`, `TravelInsightsEngineTests` are the patterns to follow.
- **Run on a device.** Photos + geocoding don't work well in the Simulator.
- **Extending the airport list:** add hub coordinates to `AirportCatalog.hubs` — it only needs the international connecting hubs where layovers happen, not every airstrip.
- **When scoring/data logic changes,** bump the relevant version flag (`DATASET_VERSION` in `Config/Version.xcconfig` for any geo dataset, or the personality signature for scoring) so existing installs recompute.

### Versioning

App and widget versions come from a single file — **`Config/Version.xcconfig`**:

```
MARKETING_VERSION = 2.1.0
CURRENT_PROJECT_VERSION = 5

DATASET_VERSION = 3
```

Both targets inherit `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` (no per-target overrides), so the app and its extension can never drift and Apple's "extension version must match the app" check always passes. **Bump those two lines to cut a release.** `DATASET_VERSION` is separate: bump it whenever a bundled geo dataset (`countries.geojson`, `cities1000.tsv`, …) changes, to force a one-time re-resolution of every photo's country and city on the next scan (surfaced to Swift via the `DatasetVersion` Info.plist key).

## What it does

<details>
<summary><strong>Feature reference</strong> (click to expand)</summary>

**Map & stats**
- **World map** — a pin for every country visited.
- **Travel statistics** — countries, cities, % of the world covered, most-photographed country.
- **Continents overview** — inhabited continents visited, each with a map of the countries you saw and a photo row per country; unvisited ones show famous places to see (Antarctica is a bonus).
- **Most visited countries** — ranked by distinct trips.
- **Furthest from home** — set your home by searching Apple Maps for any city; see which trip took you furthest.
- **Monthly activity timeline** — bar chart of photo activity over time.

**Trips**
- **Trips** — continuous journeys away from home that can span countries (see [Trip detection](#trip-detection)). A country's "trip count" is how many trips included it.
- **Custom trip names** — rename any trip; the name replaces the country list everywhere and can be reset.
- **Trip detail** — Vision-curated hero cover, your note, a MapKit route with a numbered pin per place and how you travelled, a photo row per place (per day when the trip stayed around one place or is still going, see `TripStoryBuilder`), wonders seen, Health insights, and a live share-card preview.
- **Flight hints** — a past trip without flights suggests how you probably flew when you were photographed at an airport, e.g. "BRU → FRA → LIM?" ("?" = inferred). Add, edit or dismiss; never saved on its own, and no hint without such a photo. When you add flights yourself, "Suggested route" in the add menu offers the best guess anyway. Your home airports are learned from photos at airports near home and the flights you entered, so a Brussels flyer isn't sent to the nearest airport (`HomeAirports`, `FlightReconstructor`).
- **Manual countries** — deleted a trip's photos? Add a country by hand so the map/stats stay accurate (no photo-based cards).

**Planning**
- **Planned trips** — plan a trip across one or more countries, with dates and optional flights. Drives a countdown on Today, reminders, the calendar, and labels the trip while you're on it; afterwards its name and flights carry over to the photo trip. The cover is a photo from an earlier trip to one of its countries, or a picture you add yourself.
- **Country info** — the ⓘ next to each country of a planned trip opens a page with plug types and voltage (with whether your plugs from home fit), main languages, currency, time difference with home, driving side and calling code. Offline, from a 5 KB bundled table (`countryinfo.tsv`); currency and names come from iOS.
- **Trip Countdown widget** — home and lock screen.

**Discovery**
- **On This Day** — resurfaces photos from today's date in past years, away from home.
- **Travel Calendar** — a month grid with a flag on every trip day; share a month as a card.
- **World Wonders & Landmarks** — detects by location which of the New 7 Wonders and other landmarks you've photographed; progress card, and a page per wonder with every visit and a map of where you took the photos.
- **Full-screen photo viewer** — pinch / double-tap zoom.

**Personality & Health**
- **Travel Personality** — an on-device profile (Urban / Coastal / Mountain / Nature / Culture / Transit / Adventure) with a dominant type; home photos excluded. When Trip Insights is on, each trip's Health signals gently tilt its flavour.
- **Trip Insights (Apple Health)** — optional, opt-in, on-device. Per trip: **Excitement Meter** (heart rate → per-photo vibe badge), **Vertical Exploration** (flights climbed → landmark milestones), **Travel Fuel** (active energy → local food equivalents), **Workout Chapters** (`HKWorkout` overlapping the trip → sub-album with route + stats), **Travel Persona** (steps/pace vs. photo volume → an archetype). Read-only; degrades gracefully.
- **Photo authorship guard** — the Excitement Meter only badges photos you likely took yourself (rules out screenshots, shared/synced, messaging files) — no fragile device-identity checks.

**Recap & sharing**
- **Year in Travel recap** — out from December 15 through January 15, announced by one notification (past years stay in the Me tab). A Wrapped-style story you tap through like Instagram stories (tap right/left, hold to pause, auto-advance): distance, most-photographed country, route map, first-visited countries, personality, wonders, biggest trip, highest peak, Vision best shots. Every slide is shareable; the finale plays the year's **film** and shows a **Travel Score** tier.
- **Trip films** — any trip becomes a short vertical video (maps, photos, stats) for Instagram, TikTok or WhatsApp, rendered on-device. The first film is free; unlimited with Lifetime.
- **Daily postcard** — on a travel day with photos, one evening notification turns the day into a story-size postcard (a wonder you saw that day first, then the best photos, stamp, postmark, route map). Only scheduled once Photrail has seen photos from that day (on app open or a background refresh), so a day without photos never gets one. Opt-out in the Me tab.
- **Compare with a friend** — a QR code / link with your countries; a friend opens it and sees where you've both been. No backend.
- **Achievements & Game Center** — secret milestones with an unlock toast and a shareable video; optionally synced to Game Center achievements and leaderboards (countries, cities, kilometres, highest point — plane photos above 7,000 m are ignored). Your rank among Game Center friends shows on the Dashboard and in a Friends screen with each leaderboard.
- **Vision-curated best shots** — on-device aesthetics + scene classification pick the year's most beautiful photos, matched to personality and time-spaced.
- **Premium share system** — card templates (Personality, Summary, Wonders, Trip) + recap cards, map/transparent/photo backgrounds, 1080×1920 with branding.

**Platform**
- **Me tab** — emoji avatar, lifetime snapshot, compare with a friend, personality, home location, Trip Insights / notifications / Game Center toggles, reindex, Travel Calendar, Recaps archive.
- **New-country notifications** — a "Welcome to …" notification when a photo taken *today* is your first ever in a country (works in the background).
- **Home-screen widgets** — travel-stats, world-wonders and trip-countdown widgets (small / medium / lock-screen).
- **Photrail Lifetime** — a one-time in-app purchase unlocks the premium features (personality, insights, calendar, unlimited films, map layers). No subscription.
- **What's new** — a one-time sheet per announcement, reused for each release (`WhatsNew.current`).
- **Localization** — fully localized (English + Dutch).
- **Durable, resumable processing** — every result persisted as it completes; closing the app never loses progress.

</details>

## License

GNU General Public License v3.0 — see [LICENSE](LICENSE).

---

<div align="center">

<img src=".github/assets/logo.svg" alt="Photrail" width="52" />

**Photrail** — Your travel history, automatically.

[photrail.berendvandenbussche.be](https://photrail.berendvandenbussche.be)

</div>
