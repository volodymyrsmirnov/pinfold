import MapKit
import PinfoldCore
import SwiftUI
import UIKit

// MARK: - PlacemarkMapRepresentable

/// Wraps `MKMapView` directly (SwiftUI's `Map` is more limited) to render many pins
/// with full control over annotation views.
///
/// - Builds one `PlacemarkAnnotation` per placemark (with its `PlacemarkPinImage`).
/// - Fits all pins on first layout; single pin → a fixed ~1 km span.
/// - Shows the user-location dot with heading when `showsUserLocation` is `true`.
/// - Clustering follows `clusterPins`: when on, nearby pins group into numbered
///   clusters (tapping a cluster zooms to its members); when off, every pin renders
///   individually even when overlapping.
/// - Plots one file or several; every place is keyed by its file and `stableKey`.
/// - Bridges selection to `selectedKey`: tapping a pin writes its place key; clearing
///   `selectedKey` deselects on the map. Keying by `stableKey` (not the parse-order
///   `placemark.id`) means selection survives the document being re-parsed while open.
struct PlacemarkMapRepresentable: UIViewRepresentable {
    let files: [MapFile]
    let resourceCache: ResourceCache
    let storage: StorageLocations
    let showsUserLocation: Bool
    let clusterPins: Bool
    let favoriteKeys: Set<MapPlaceKey>
    let visitedKeys: Set<MapPlaceKey>
    /// Each file's `ResourceRevisions` value, by folder name: when it moves, that file's pins
    /// still showing the fallback look up their style's icon again (it may have just been
    /// downloaded, e.g. after a clear).
    var resourceRevisions: [String: Int] = [:]
    /// The file whose remembered camera this map restores and saves; `nil` remembers nothing.
    let cameraFolderName: String?
    /// When non-nil and it matches a realized pin, the map opens zoomed to and with that
    /// pin selected (its preview card shown) instead of fitting all pins — the "Show on
    /// Embedded Map" deep link from the POI page. `nil` → fit all pins (the default).
    var initialFocusKey: MapPlaceKey?
    /// Fit the places on first layout even when this file has a remembered camera.
    var ignoresSavedCamera = false
    @Binding var selectedKey: MapPlaceKey?

    /// UserDefaults key for the persisted basemap style. The style control and its
    /// persistence are owned entirely by this representable / its coordinator.
    static let styleDefaultsKey = "embeddedMapStyle"

    /// Per-file remembered camera. Stateless wrapper over UserDefaults, so constructing it
    /// per representable value is free.
    let cameraStore = MapCameraStore()

    /// Above this many placemarks, clustering is forced on regardless of the user's
    /// `clusterPins` setting: MapKit collapses (drops frames, stops responding) when asked
    /// to lay out tens of thousands of individual, non-colliding annotation views, so an
    /// unclustered map at that scale is unusable. Clustering keeps the view count bounded.
    static let forcedClusteringThreshold = 2000

    /// The clustering actually applied: the user's `clusterPins` setting, OR forced on when
    /// the placemark count exceeds `forcedClusteringThreshold`. Single source of truth read
    /// by `makeUIView`, the `viewFor` delegate (live, via `parent`), and reconciliation adds.
    var effectiveClustering: Bool {
        clusterPins || files.reduce(0) { $0 + $1.placemarks.count } > Self.forcedClusteringThreshold
    }

    /// Every place to plot, file by file.
    var places: [MapPlace] {
        files.flatMap(\.places)
    }

    /// The overlays of `places`, each styled by its own file's document.
    func overlays(for places: [MapPlace]) -> [StyledOverlay] {
        let byFolder = Dictionary(grouping: places, by: \.folderName)
        return files.flatMap { file in
            OverlayBuilder.overlays(
                for: (byFolder[file.folderName] ?? []).map(\.placemark),
                document: file.document, folderName: file.folderName
            )
        }
    }

    static let clusteringIdentifier = "kml.placemark"
    static let placemarkReuseID = "placemark"
    static let edgePadding = UIEdgeInsets(top: 80, left: 60, bottom: 140, right: 60)
    static let selectedScale: CGFloat = 1.5

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> MKMapView {
        let mapView = FittingMapView()
        mapView.delegate = context.coordinator
        Self.configureUserLocation(on: mapView, showsUserLocation: showsUserLocation, animated: false)
        let initialStyle = EmbeddedMapStyle(
            rawValue: UserDefaults.standard.string(forKey: Self.styleDefaultsKey) ?? ""
        ) ?? .standard
        mapView.preferredConfiguration = initialStyle.configuration
        context.coordinator.mapView = mapView
        context.coordinator.currentStyle = initialStyle
        context.coordinator.lastShowsUserLocation = showsUserLocation

        // Single creation path (shared with updateUIView's reconciliation): build one
        // annotation per pin-bearing placemark and register it in the coordinator's index.
        // `shouldShowPin` suppresses pins for pure line/polygon placemarks (the overlay is
        // their representation); track and point placemarks keep their pin.
        context.coordinator.addPinsInBatches(places.filter { Self.shouldShowPin($0.placemark) }, to: mapView)
        context.coordinator.lastPlacemarkKeys = context.coordinator.realizedPinKeys
        context.coordinator.lastDesiredKeys = Set(places.map(\.key))
        context.coordinator.lastFavoriteKeys = favoriteKeys
        context.coordinator.lastVisitedKeys = visitedKeys

        // Build + add geometry overlays (lines/polygons/tracks) and register them in the
        // sibling `overlaysByKey` index, keyed (like annotations) by place.
        let overlays = overlays(for: places)
        for styled in overlays {
            mapView.addOverlay(styled.overlay)
            context.coordinator.overlaysByKey[styled.placeKey, default: []].append(styled)
        }

        let coordinates = Self.fitCoordinates(for: places.map(\.placemark))
        let focusKey = initialFocusKey
        let savedCamera = ignoresSavedCamera ? nil : cameraFolderName.flatMap(cameraStore.camera(forFolderName:))
        let userLocationVisible = showsUserLocation
        mapView.onFirstLayout = { [weak mapView, weak coordinator = context.coordinator] in
            guard let mapView, let coordinator else { return }
            coordinator.suppressCameraSave = true
            // Initial-focus deep link ("Show on Embedded Map"): if the carried key resolves
            // to a realized pin, zoom to it and select it (surfacing its preview card).
            // Otherwise a remembered per-file state wins over the fit-all default.
            if let focusKey, let annotation = coordinator.realizedPin(forKey: focusKey, on: mapView) {
                Self.focus(on: annotation, in: mapView)
            } else if let savedCamera {
                if savedCamera.isTracking, userLocationVisible {
                    // The user left this file's map following them — resume following
                    // (plain follow where heading hardware is absent, e.g. the Mac
                    // runtime). MapKit recenters once a fix arrives; no programmatic
                    // framing needed. `suppressCameraSave` stays armed, deliberately
                    // dropping the first tracking-recenter settle's save — the store
                    // already holds this exact state.
                    mapView.setUserTrackingMode(
                        CLLocationManager.headingAvailable() ? .followWithHeading : .follow,
                        animated: false
                    )
                } else {
                    Self.apply(savedCamera, to: mapView)
                }
            } else {
                Self.fit(coordinates: coordinates, overlays: overlays, in: mapView, animated: false)
            }
            coordinator.didInitialFrame = true
        }

        context.coordinator.lastResourceRevisions = resourceRevisions
        addControls(to: mapView, coordinator: context.coordinator)
        context.coordinator.installOverlayTapRecognizer(on: mapView)
        return mapView
    }

    func updateUIView(_ mapView: MKMapView, context: Context) {
        // Standard idiom: refresh the coordinator's parent so delegate callbacks
        // (viewFor's clusterPins, didSelect/didDeselect's selection binding) read the
        // live struct rather than the makeCoordinator-time snapshot.
        let coordinator = context.coordinator
        coordinator.parent = self

        if coordinator.lastShowsUserLocation != showsUserLocation {
            Self.configureUserLocation(on: mapView, showsUserLocation: showsUserLocation, animated: true)
            coordinator.lastShowsUserLocation = showsUserLocation
        }

        // Reconcile placemark set: add new pins, drop removed ones. Only recompute when the
        // desired key-set actually changed (selection/favorite toggles re-enter updateUIView
        // too) — and re-fit only when the set changed, never on a bare re-render.
        // Reconcile by the full placemark key-set (not just pin-bearing placemarks): an
        // overlay-only placemark has no annotation but still owns overlays, so the diff must
        // see it. Pin suppression is then applied per-placemark when realizing annotations.
        // Guard on the FULL desired key-set (`lastDesiredKeys`), not `lastPlacemarkKeys`:
        // the latter only holds *pin-bearing* keys, so an overlay-only placemark would make
        // `desiredKeys != lastPlacemarkKeys` perpetually true and re-reconcile/re-fit on
        // every bare re-render (e.g. a selection toggle). `lastPlacemarkKeys` /
        // `overlaysByKey.keys` remain the realized-content sets the two diffs reconcile from.
        let places = places
        let desiredKeys = Set(places.map(\.key))
        if desiredKeys != coordinator.lastDesiredKeys {
            let diff = Self.annotationDiff(
                currentKeys: coordinator.lastPlacemarkKeys, desired: places
            )
            for key in diff.toRemove {
                coordinator.removePins(forKey: key, from: mapView)
            }
            coordinator.addPinsInBatches(diff.toAdd.filter { Self.shouldShowPin($0.placemark) }, to: mapView)
            coordinator.lastPlacemarkKeys = coordinator.realizedPinKeys

            // Mirror the diff onto overlays. Overlays are rebuilt from the desired set and
            // reconciled by the same identity, so a multi-geometry placemark's
            // overlays are added/removed together.
            let overlayDiff = Self.overlayDiff(
                currentKeys: Set(coordinator.overlaysByKey.keys), desired: places
            )
            for key in overlayDiff.toRemove {
                if let styledList = coordinator.overlaysByKey.removeValue(forKey: key) {
                    mapView.removeOverlays(styledList.map(\.overlay))
                }
            }
            let addedOverlays = overlays(for: overlayDiff.toAdd)
            for styled in addedOverlays {
                mapView.addOverlay(styled.overlay)
                coordinator.overlaysByKey[styled.placeKey, default: []].append(styled)
            }
            coordinator.lastDesiredKeys = desiredKeys

            // Re-fit to the new pin + overlay set (mirrors the first-layout fit). It is
            // programmatic: its settle callback must not overwrite the remembered camera.
            coordinator.suppressCameraSave = true
            let allOverlays = coordinator.overlaysByKey.values.flatMap(\.self)
            Self.fit(
                coordinates: Self.fitCoordinates(for: places.map(\.placemark)),
                overlays: allOverlays, in: mapView, animated: true
            )
        }

        // Reconcile SwiftUI -> map selection: if SwiftUI cleared it, deselect on the map
        // (which reverts the highlight via didDeselect).
        if selectedKey == nil {
            for annotation in mapView.selectedAnnotations where annotation is PlacemarkAnnotation {
                mapView.deselectAnnotation(annotation, animated: true)
            }
        }

        // Re-decorate pins only when the sets actually changed — selection flips
        // selectedKey and triggers updateUIView too, so without this guard every tap
        // would re-composite UIGraphicsImageRenderer images for all N annotations.
        // Walk the coordinator's own index (not mapView.annotations) so we touch exactly
        // the placemark pins. `view(for:)` is nil for offscreen annotations — annotation.image
        // still lands, so viewFor(_:) picks up the correct image on next reuse.
        coordinator.applyOverlayHighlight(forKey: selectedKey)
        let changedKeys = Self.decorationDiff(
            oldFavorites: coordinator.lastFavoriteKeys, newFavorites: favoriteKeys,
            oldVisited: coordinator.lastVisitedKeys, newVisited: visitedKeys
        )
        coordinator.lastFavoriteKeys = favoriteKeys
        coordinator.lastVisitedKeys = visitedKeys
        for key in changedKeys {
            for annotation in coordinator.pins(forKey: key) {
                redecorate(annotation, on: mapView, coordinator: coordinator)
            }
        }

        if resourceRevisions != coordinator.lastResourceRevisions {
            let previous = coordinator.lastResourceRevisions
            coordinator.lastResourceRevisions = resourceRevisions
            for file in files where previous[file.folderName] != resourceRevisions[file.folderName] {
                refreshPinIcons(of: file, on: mapView, coordinator: coordinator)
            }
        }
    }

    /// Re-resolves the icons of `file`'s pins still showing the fallback teardrop, after its
    /// cached resources changed: a style whose icon has since been downloaded gets it. Resolved
    /// icons are kept (a clear while the map is open leaves them until it is reopened), so this
    /// is one cache lookup per fallback style plus a walk of the realized pins.
    private func refreshPinIcons(of file: MapFile, on mapView: MKMapView, coordinator: Coordinator) {
        let fallbackKeys = coordinator.pinImageCache
            .filter { $0.key.folderName == file.folderName && $0.value.anchor == .bottomTip }.map(\.key)
        guard !fallbackKeys.isEmpty else { return }
        for key in fallbackKeys {
            coordinator.pinImageCache[key] = nil
        }
        for place in file.places {
            let pins = coordinator.pins(forKey: place.key)
            guard let first = pins.first, first.anchor == .bottomTip else { continue }
            let base = baseImage(for: place.placemark, in: file, coordinator: coordinator)
            guard base.anchor == .center else { continue }
            for annotation in pins {
                annotation.baseImage = base.image
                annotation.anchor = base.anchor
                redecorate(annotation, on: mapView, coordinator: coordinator)
                swapToIconPinView(annotation, on: mapView)
            }
        }
    }

    /// A pin whose style just gained its icon is still showing in a teardrop
    /// `MKAnnotationView`; re-add it so `viewFor` builds an `IconPinAnnotationView`, keeping
    /// it selected if it was. Offscreen pins need nothing: `viewFor` runs when they appear.
    private func swapToIconPinView(_ annotation: PlacemarkAnnotation, on mapView: MKMapView) {
        guard let view = mapView.view(for: annotation), !(view is IconPinAnnotationView) else { return }
        let wasSelected = mapView.selectedAnnotations.contains { $0 === annotation }
        mapView.removeAnnotation(annotation)
        mapView.addAnnotation(annotation)
        if wasSelected {
            mapView.selectAnnotation(annotation, animated: false)
        }
    }

    /// Re-decorates one pin from the decoration cache. The fresh image and its
    /// `centerOffset` move together: a tip-anchored pin's height changes when its favorite
    /// badge is added/removed, so the offset is re-derived to keep the tip on the
    /// coordinate. Offscreen views are nil here; `viewFor` recomputes both from the
    /// (now-fresh) `annotation.image` on reuse.
    private func redecorate(_ annotation: PlacemarkAnnotation, on mapView: MKMapView, coordinator: Coordinator) {
        let fresh = coordinator.decorationCache.image(
            for: annotation.baseImage,
            isFavorite: favoriteKeys.contains(annotation.key),
            isVisited: visitedKeys.contains(annotation.key),
            anchor: annotation.anchor
        )
        annotation.image = fresh
        if let iconPin = mapView.view(for: annotation) as? IconPinAnnotationView {
            coordinator.configureIconPin(iconPin, for: annotation)
        } else if let view = mapView.view(for: annotation) {
            view.image = fresh
            view.centerOffset = annotation.anchor.centerOffset(forImageOfHeight: fresh.size.height)
        }
    }

    // MARK: - Annotation reconciliation

    //
    // The pure diff/pin-rule helpers (`annotationDiff`, `overlayDiff`, `shouldShowPin`) live
    // in `PlacemarkMapSupport.swift` as a `nonisolated` extension on this type.

    /// The base pin image for `placemark` of `file`, resolved once per file and style.
    private func baseImage(
        for placemark: KMLPlacemark, in file: MapFile, coordinator: Coordinator
    ) -> (image: UIImage, anchor: PinAnchor) {
        let key = PinImageKey(
            folderName: file.folderName,
            style: PlacemarkPinImage.cacheKey(for: placemark, document: file.document)
        )
        if let cached = coordinator.pinImageCache[key] {
            return cached
        }
        let base = PlacemarkPinImage.image(
            for: placemark, document: file.document, entry: file.entry,
            resourceCache: resourceCache, storage: storage
        )
        coordinator.pinImageCache[key] = base
        return base
    }

    /// Builds the `PlacemarkAnnotation` for `place`'s representative point, plus one per
    /// extra MultiGeometry point (all sharing the place's key). Returns `nil`
    /// if the placemark has no coordinate. Single creation path shared by `makeUIView` and
    /// `updateUIView`'s reconciliation. The base image is resolved through
    /// `coordinator.pinImageCache`, keyed by style identity, so the disk I/O + scaling
    /// happens once per distinct style (O(styles)), not per placemark; decoration stays
    /// per-annotation.
    func makeAnnotations(
        for place: MapPlace, coordinator: Coordinator
    ) -> (primary: PlacemarkAnnotation, extras: [PlacemarkAnnotation])? {
        let placemark = place.placemark
        guard let coordinate = placemark.coordinate,
              let file = files.first(where: { $0.folderName == place.folderName })
        else { return nil }
        let base = baseImage(for: placemark, in: file, coordinator: coordinator)
        let image = coordinator.decorationCache.image(
            for: base.image,
            isFavorite: favoriteKeys.contains(place.key),
            isVisited: visitedKeys.contains(place.key),
            anchor: base.anchor
        )
        func annotation(at coordinate: Coordinate) -> PlacemarkAnnotation {
            PlacemarkAnnotation(
                key: place.key,
                coordinate: CLLocationCoordinate2D(
                    latitude: coordinate.latitude, longitude: coordinate.longitude
                ),
                title: placemark.name,
                baseImage: base.image,
                image: image,
                anchor: base.anchor
            )
        }
        return (annotation(at: coordinate), Self.extraPoints(of: placemark).map(annotation(at:)))
    }
}
