# Multi-File Map and Rename Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Show several ticked files on one map, and let people rename a file.

**Architecture:** The existing `MKMapView` wrapper takes a list of `MapFile`s instead of one document, and keys every pin, line and selection by `MapPlaceKey` (file folder + `stableKey`). A `MultiFileMapView` in a `fullScreenCover` loads the ticked files and shows them on that map. Rename is a `Catalog` mutation of `displayName`, offered through the shared `FileActions`.

**Tech Stack:** Swift 6, SwiftUI, MapKit, Swift Testing, XcodeGen.

**Spec:** `docs/superpowers/specs/2026-12-18-multi-file-map-and-rename-design.md`

## Global Constraints

- iOS 26 minimum. No new dependencies. `PinfoldCore` is not changed.
- Title Case for titles, labels, buttons and menu items; sentence case for messages. "place", never "placemark", in the UI. Failures read "Couldn't …".
- An item's actions are built once and reused (`FileActions`); order is Share, screen-only items, item actions, Archive last. Rename is also in the swipe (added after the first build).
- `Task.detached` closures live in nonisolated free functions. View `body`s stay small.
- SwiftLint stays at 0 errors. Run `xcodegen generate` after adding files and commit `project.pbxproj` with them.
- Tests use temporary `StorageLocations`; suites sharing a `Catalog` are `@Suite(.serialized)`.

## Review Focus

- A file is renamed while its online refresh is in flight: the new name survives (Task 1).
- The name is only spaces or has spaces around it: blank is refused, the rest is trimmed (Task 1).
- Two files hold the same place, as a pin or as a line: both are drawn, and selecting or favoriting one leaves the other alone (Task 2).
- One ticked file is damaged, or has no mappable places: the others still show (Task 3).
- A Spotlight tap, or a shared duplicate, arrives while the combined map is open: the map closes so the result can be seen (Task 4).

---

### Task 1: Rename a file

**Files:**
- Modify: `App/Services/Catalog.swift`, `App/Model/WindowCommands.swift`, `App/Model/AppCommands.swift`, `App/Views/FileActions.swift`, `App/Views/HomeView.swift`, `App/Views/HomeView+Sections.swift`, `App/Views/HomeView+Toolbar.swift`, `App/Views/KMLDetailView.swift`, `App/Views/KMLDetailView+Toolbar.swift`, `App/Views/KMLDetailView+Loading.swift`
- Create: `App/Views/RenameFileAlert.swift`
- Test: `AppTests/CatalogRenameTests.swift`, `AppTests/WindowCommandsTests.swift`

**Interfaces:**
- Produces: `Catalog.rename(_ entry: CatalogEntry, to newName: String) async -> Bool` (`@discardableResult`; `true` when the name is saved or already the same); `Catalog.normalizedName(_ raw: String) -> String?` (static, nonisolated; trimmed, `nil` when blank); `FileActionHandlers.rename: () -> Void`; `WindowCommands.rename: ((CatalogEntry) -> Void)?`, `canRename: Bool`, `renameSelected()`; `View.renameFileAlert(target: Binding<CatalogEntry?>, rename: @escaping (CatalogEntry, String) -> Void)`.

- [ ] **Step 1: Write the failing tests** in `CatalogRenameTests` (serialized, main actor), seeding entries through `ImportService.prepare`/`commit`:
  - `rename_changesOnlyTheDisplayName`: rename to `"  Trip 2026 "`; the reloaded entry's `displayName == "Trip 2026"`; `sourceFilename`, `contentSHA256`, `id` and the original's bytes are unchanged; favorites written beforehand are kept.
  - `rename_refusesABlankName`: `"  \n "` returns `false`, name unchanged, `actionError == nil`.
  - `rename_refusesAReadOnlyEntry`: with a damaged `metadata.json`, returns `false`, `actionError != nil`, sidecar bytes unchanged.
  - `rename_survivesARefreshStartedBefore`: rename, then `SubscriptionContentWriter.apply` with the entry captured before the rename; the reloaded `displayName` is the new one.
  - In `WindowCommandsTests`: `renameActsOnTheEditableSelection` (`canRename` true and the closure gets the selected entry), and `canRename == false` for no selection and for `.unreadable`.
- [ ] **Step 2:** Run `scripts/test.sh -only-testing:PinfoldTests/CatalogRenameTests -only-testing:PinfoldTests/WindowCommandsTests`. Expected: build fails, `rename` is not a member.
- [ ] **Step 3: Implement `Catalog.rename`** through the private `updateSidecar`, then re-index the renamed entry in Spotlight and `reload()`, as `restore` does. Add the `WindowCommands` members.
- [ ] **Step 4: Add the UI.** `FileActions` gets a section with `Label("Rename", systemImage: "pencil")`, after the screen actions and before the online-list section, disabled when `entry.isReadOnly`. The File Actions menu gets `Rename…` in a section of its own, first. The alert is titled "Rename File", its field is filled with the current name, and its buttons are Cancel and Save, with Save disabled while `normalizedName` is `nil`. Home and the file screen each own one alert target; the file screen clears its target in `onDisappear`. The File Description sheet's title becomes `liveEntry.displayName`.
- [ ] **Step 5:** Run the Step 2 command. Expected: TEST SUCCEEDED.
- [ ] **Step 6: Commit** `feat: rename files`.

### Task 2: The map takes several files

**Files:**
- Create: `App/Model/MapFile.swift`
- Modify: `App/Views/PlacemarkMapRepresentable.swift`, `App/Views/PlacemarkMapSupport.swift`, `App/Views/PlacemarkMapCoordinator.swift` and its `+Pins`, `+PinViews`, `+Overlays` extensions, `App/Support/OverlayBuilder.swift`, `App/Support/OverlayHitTester.swift`, `App/Views/PlacemarkMapView.swift`, `App/Views/KMLDetailView+Destinations.swift`
- Test: `AppTests/MultiFileMapTests.swift`, `AppTests/AnnotationDiffTests.swift`

**Interfaces:**
- Produces:
  - `struct MapPlaceKey: Hashable, Sendable { let folderName: String; let stableKey: String }`
  - `struct MapPlace { let folderName: String; let placemark: KMLPlacemark; var key: MapPlaceKey }`
  - `struct MapFile { let entry: CatalogEntry; let document: KMLDocument; let placemarks: [KMLPlacemark]; let annotations: PlacemarkAnnotations? }` with `var places: [MapPlace]`
  - `PlacemarkMapView(files: [MapFile], initialFocusKey: String? = nil, fitsPlacemarks: Bool = false, remembersCamera: Bool = true, showsFileName: Bool = false, notice: String? = nil, onOpenPlace: ((MapPlaceKey) -> Void)? = nil)`
  - `annotationDiff`, `overlayDiff`, `decorationDiff`, `PendingPins` work on `MapPlace` / `MapPlaceKey`; `OverlayHitTester.Candidate` and `hit` are generic over a `Hashable` key; `OverlayBuilder.overlays(for:document:folderName:)` stamps `folderName` on each overlay.

- [ ] **Step 1: Write the failing tests.** Adapt `AnnotationDiffTests` to `MapPlace` in one folder, keeping every assertion. Add in `MultiFileMapTests`:
  - `samePlaceInTwoFilesGetsTwoPins`: `annotationDiff` with the same placemark in folders `a` and `b` adds both; with `a` already on the map, adds only `b`'s.
  - `favoriteInOneFileRedecoratesOnlyThatPin`: `decorationDiff` yields only `a`'s key.
  - `sameLineInTwoFilesKeepsItsOwner`: overlays built for `a` and `b` carry their own `folderName`.
  - `coordinatorKeepsBothFilesPins` (main actor): a coordinator given two files sharing a `stableKey` and a style href registers two entries in `annotationsByKey` and two in `pinImageCache`.
  - `combinedMapHasNoCameraKey`: the representable's `cameraFolderName` is `nil` with `remembersCamera: false` and the entry's folder for one file.
- [ ] **Step 2:** Run `scripts/test.sh -only-testing:PinfoldTests/MultiFileMapTests -only-testing:PinfoldTests/AnnotationDiffTests`. Expected: build fails, `MapPlace` not found.
- [ ] **Step 3: Implement.** Build overlays per file with that file's document. Key `pinImageCache` by folder + `PlacemarkPinImage.CacheKey`. Track `ResourceRevisions` per folder and refresh fallback icons only for folders that moved. Skip both camera saves when `cameraFolderName` is `nil`. `forcedClusteringThreshold` counts all places. The card shows `entry.displayName` under the place name when `showsFileName`. `notice` shows under the offline banner. Without `onOpenPlace`, opening a card pushes `.placemark(stableKey:)` as today.
- [ ] **Step 4:** Run the whole suite with `scripts/test.sh`. Expected: TEST SUCCEEDED.
- [ ] **Step 5: Commit** `refactor: the map can show places from several files`.

### Task 3: Load several files

**Files:**
- Create: `App/Services/MultiFileMapLoader.swift`
- Test: `AppTests/MultiFileMapLoaderTests.swift`

**Interfaces:**
- Consumes: `loadDocumentOffMain(_:)`.
- Produces: `MultiFileMapLoader.load(_ entries: [CatalogEntry], storage: StorageLocations) async -> Result`, where `Result` has `loaded: [(entry: CatalogEntry, document: KMLDocument, placemarks: [KMLPlacemark])]` (in the given order, placemarks with a coordinate only) and `failed: [CatalogEntry]` (in order); `MultiFileMapLoader.failureNotice(for failed: [CatalogEntry]) -> String?`.

- [ ] **Step 1: Write the failing tests:**
  - `load_keepsOrderAndReportsDamagedFiles`: files good, damaged, good give two loaded in order and the damaged one in `failed`.
  - `load_keepsAFileWithoutMappablePlaces`: it is in `loaded` with empty `placemarks`, and the other file keeps its places.
  - `load_moreFilesThanTheLimit`: 10 files all load, in order.
  - `failureNotice`: none gives `nil`; one gives `Couldn't open “Rome”.`; two give `Couldn't open “Rome” and “Paris”.` (English list format); four give `Couldn't open 4 files.`
- [ ] **Step 2:** Run `scripts/test.sh -only-testing:PinfoldTests/MultiFileMapLoaderTests`. Expected: build fails.
- [ ] **Step 3: Implement** with a task group holding at most 3 parses at a time. Up to 3 names are listed in the notice; more give the count.
- [ ] **Step 4:** Run the Step 2 command. Expected: TEST SUCCEEDED.
- [ ] **Step 5: Commit** `feat: load several files for one map`.

### Task 4: Show on Map in Select mode

**Files:**
- Create: `App/Views/MultiFileMapView.swift`
- Modify: `App/Views/HomeView.swift`, `App/Views/HomeView+Select.swift`, `App/Views/PlacemarkDetailView.swift`, `App/Support/EnvironmentKeys.swift`, `CLAUDE.md`
- Test: `AppTests/MultiFileMapTests.swift`

**Interfaces:**
- Consumes: `MapFile`, `MapPlaceKey`, `PlacemarkMapView`, `MultiFileMapLoader`, `resumeDeferredDownloads(_:in:)`.
- Produces: `MultiFileMapView(entries: [CatalogEntry], onClose: () -> Void)`; `MultiFileMapSelection: Identifiable { let id: UUID; let entries: [CatalogEntry] }`; environment value `showPlaceOnMap: (() -> Void)?`.

- [ ] **Step 1: Write the failing test** `MultiFileMapContent.state(loaded:failed:)`: no loaded files gives `.couldNotOpen`; loaded files without places give `.noPlaces`; otherwise `.map`.
- [ ] **Step 2:** Run `scripts/test.sh -only-testing:PinfoldTests/MultiFileMapTests`. Expected: build fails.
- [ ] **Step 3: Implement the screen.** Its own `NavigationStack(path: [MapPlaceKey])`, a Done button, a spinner until `load` returns, then the map (`remembersCamera: false`, `showsFileName: true`). Opening a card pushes `PlacemarkDetailView` with that file's annotations. `PlacemarkDetailView`'s two "Show on Map" actions call `showPlaceOnMap` when it is set, which pops back to the map, where the place is still selected. Empty states: "Couldn't Open Files", and "No Places to Show" with "The selected files have no places with a location."
- [ ] **Step 4: Add the button.** In the Files segment's select bar, "Show on Map" leads, disabled while nothing is ticked. Present the cover from `HomeView`. Close it when `selection` or `pendingPlacemarkKey` changes, or when the import queue stalls on a duplicate.
- [ ] **Step 5:** Run `scripts/test.sh`, `cd PinfoldCore && swift test`, and `swiftlint lint`. Expected: all pass, 0 lint errors.
- [ ] **Step 6: Check in the simulator** on iPhone and iPad: Rename from the row, the "⋯" menu and the menu bar; three files on one map; favorite from the card; open a place and come back; Done keeps the ticks; a damaged file's notice; a Spotlight or `pinfold://` arrival; the single-file map still remembers its position.
- [ ] **Step 7:** Record both features in `CLAUDE.md` (UI action consistency, architecture). **Commit** `feat: show several files on one map`.
