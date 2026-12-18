import MapKit
import PinfoldCore
import UIKit

// MARK: - PlacemarkAnnotation

/// An `MKAnnotation` for a single KML point placemark, carrying its place's key
/// (for selection and favorite/visited lookup) and its pre-rendered pin image.
///
/// Identity is the file plus the `stableKey` — durable across re-parses — so selection
/// and decoration survive the document being re-parsed while a map is open. The
/// parse-order `placemark.id` is intentionally *not* stored.
final class PlacemarkAnnotation: NSObject, MKAnnotation {
    let key: MapPlaceKey
    let coordinate: CLLocationCoordinate2D
    let title: String?
    /// The un-decorated base image (loaded from disk or SF Symbol). Stored so
    /// `updateUIView` can re-composite favorite/visited badges cheaply without re-reading disk.
    /// Replaced (with `anchor`) when the style's icon finishes downloading after the pin was made.
    var baseImage: UIImage
    /// The currently decorated pin image. Updated in `updateUIView` when favorite/visited
    /// state changes; the `viewFor` delegate reads this to set `view.image`.
    var image: UIImage
    /// How this pin sits on its coordinate — constant per placemark (it follows the resolved
    /// style: tip-anchored teardrop fallback vs centre-anchored custom icon). `viewFor` and
    /// the re-decoration pass derive `centerOffset` from this and the current image height.
    var anchor: PinAnchor

    init(
        key: MapPlaceKey,
        coordinate: CLLocationCoordinate2D,
        title: String?,
        baseImage: UIImage,
        image: UIImage,
        anchor: PinAnchor
    ) {
        self.key = key
        self.coordinate = coordinate
        self.title = title
        self.baseImage = baseImage
        self.image = image
        self.anchor = anchor
    }
}

// MARK: - PinImageKey

/// Identifies a base pin image: two files can use one relative icon path (a KMZ's
/// "images/icon-1.png") for different pictures, so the file is part of it.
struct PinImageKey: Hashable {
    let folderName: String
    let style: PlacemarkPinImage.CacheKey
}

// MARK: - FittingMapView

/// `MKMapView` subclass that fires `onFirstLayout` exactly once, the first time it
/// receives a non-zero size. Fitting all pins here (rather than in
/// `updateUIView`'s render-timing-dependent path) guarantees the initial region is
/// computed against the real map bounds, so the map opens centered on the pins and
/// never "jumps" to a deferred fit on a later re-render.
final class FittingMapView: MKMapView {
    var onFirstLayout: (() -> Void)?
    private var didLayoutOnce = false

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !didLayoutOnce, bounds.width > 0, bounds.height > 0 else { return }
        didLayoutOnce = true
        onFirstLayout?()
    }
}

// MARK: - Native map controls

extension PlacemarkMapRepresentable {
    /// Configures the user-location layer. Tracking is deliberately NOT engaged here:
    /// follow mode starts only from the per-file remembered state (see `onFirstLayout`)
    /// or the user tapping the tracking button (see the `didChange` upgrade in the
    /// Coordinator). Revoking location authorization also disengages tracking.
    static func configureUserLocation(
        on mapView: MKMapView,
        showsUserLocation: Bool,
        animated: Bool
    ) {
        mapView.showsUserLocation = showsUserLocation
        if !showsUserLocation {
            mapView.setUserTrackingMode(.none, animated: animated)
        }
    }

    /// Adds the native control column (basemap-style menu + user-tracking button) to the
    /// map. Kept here, separate from the representable's data-reconciliation core, so each
    /// file stays focused.
    func addControls(to mapView: MKMapView, coordinator: Coordinator) {
        let tracking = MKUserTrackingButton(mapView: mapView)
        tracking.translatesAutoresizingMaskIntoConstraints = false
        let trackingContainer = Self.glassContainer()
        trackingContainer.contentView.addSubview(tracking)
        NSLayoutConstraint.activate([
            tracking.centerXAnchor.constraint(equalTo: trackingContainer.contentView.centerXAnchor),
            tracking.centerYAnchor.constraint(equalTo: trackingContainer.contentView.centerYAnchor),
            trackingContainer.widthAnchor.constraint(equalToConstant: 44),
            trackingContainer.heightAnchor.constraint(equalToConstant: 44),
        ])

        // Basemap-style button: a menu of Map / Satellite / Hybrid, placed at the top of
        // the control column.
        let styleButton = UIButton(configuration: .plain())
        styleButton.translatesAutoresizingMaskIntoConstraints = false
        styleButton.setImage(
            UIImage(systemName: "map", withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)),
            for: .normal
        )
        styleButton.showsMenuAsPrimaryAction = true
        coordinator.styleButton = styleButton
        styleButton.menu = coordinator.makeStyleMenu()
        let styleContainer = Self.glassContainer()
        styleContainer.contentView.addSubview(styleButton)
        NSLayoutConstraint.activate([
            styleButton.centerXAnchor.constraint(equalTo: styleContainer.contentView.centerXAnchor),
            styleButton.centerYAnchor.constraint(equalTo: styleContainer.contentView.centerYAnchor),
            styleContainer.widthAnchor.constraint(equalToConstant: 44),
            styleContainer.heightAnchor.constraint(equalToConstant: 44),
        ])

        // Fit-all-pins button: restores the default framing (and, by design, overwrites
        // the remembered per-file camera with it — see Coordinator.fitAllPins).
        let fitButton = UIButton(configuration: .plain())
        fitButton.translatesAutoresizingMaskIntoConstraints = false
        fitButton.setImage(
            UIImage(systemName: "arrow.down.backward.and.arrow.up.forward",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)),
            for: .normal
        )
        fitButton.accessibilityLabel = String(
            localized: "Fit All Pins",
            comment: "Accessibility label for the map button that zooms to show every pin."
        )
        fitButton.addAction(UIAction { [weak coordinator] _ in
            coordinator?.fitAllPins()
        }, for: .primaryActionTriggered)
        let fitContainer = Self.glassContainer()
        fitContainer.contentView.addSubview(fitButton)
        NSLayoutConstraint.activate([
            fitButton.centerXAnchor.constraint(equalTo: fitContainer.contentView.centerXAnchor),
            fitButton.centerYAnchor.constraint(equalTo: fitContainer.contentView.centerYAnchor),
            fitContainer.widthAnchor.constraint(equalToConstant: 44),
            fitContainer.heightAnchor.constraint(equalToConstant: 44),
        ])

        let stack = UIStackView(arrangedSubviews: [styleContainer, fitContainer, trackingContainer])
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        mapView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.trailingAnchor.constraint(equalTo: mapView.safeAreaLayoutGuide.trailingAnchor, constant: -12),
            stack.bottomAnchor.constraint(equalTo: mapView.safeAreaLayoutGuide.bottomAnchor, constant: -100),
        ])
    }

    static func glassContainer() -> UIVisualEffectView {
        let view = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterial))
        view.layer.cornerRadius = 12
        view.layer.cornerCurve = .continuous
        view.clipsToBounds = true
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }
}

// MARK: - Reconciliation diffs & pin rule

extension PlacemarkMapRepresentable {
    /// Pure diff between the annotations currently on the map (`currentKeys`) and
    /// the `desired` places. Returns the places to add and the
    /// keys to remove.
    ///
    /// Keyed by file and `stableKey` (durable across re-parses), matching how favorites/visited
    /// and selection identify places. If two desired places share a key,
    /// **last wins** deterministically (the later element in `desired` is the one kept),
    /// so exactly one annotation exists per key. The sibling `overlayDiff` (for line/polygon/
    /// track geometry) follows the same shape and identity rules.
    nonisolated static func annotationDiff(
        currentKeys: Set<MapPlaceKey>,
        desired: [MapPlace]
    ) -> (toAdd: [MapPlace], toRemove: Set<MapPlaceKey>) {
        // Last-wins dedup: build an ordered, deduplicated list of keys.
        var byKey: [MapPlaceKey: MapPlace] = [:]
        var order: [MapPlaceKey] = []
        for place in desired {
            let key = place.key
            if byKey[key] == nil {
                order.append(key)
            }
            byKey[key] = place
        }
        let desiredKeys = Set(order)
        let toAdd = order.compactMap { currentKeys.contains($0) ? nil : byKey[$0] }
        let toRemove = currentKeys.subtracting(desiredKeys)
        return (toAdd, toRemove)
    }

    /// Pure diff between the place keys that currently own overlays
    /// (`currentKeys`) and the `desired` places, restricted to those that carry
    /// geometry (an empty-geometry placemark owns no overlays, so it never appears in
    /// either side). Shares `annotationDiff`'s last-wins dedup and identity-by-key
    /// rules: a multi-geometry placemark contributes one key, so its overlays are
    /// added/removed as a group.
    nonisolated static func overlayDiff(
        currentKeys: Set<MapPlaceKey>,
        desired: [MapPlace]
    ) -> (toAdd: [MapPlace], toRemove: Set<MapPlaceKey>) {
        let withGeometry = desired.filter { !$0.placemark.geometries.isEmpty }
        return annotationDiff(currentKeys: currentKeys, desired: withGeometry)
    }

    /// Whether a placemark is realized as a pin on the map.
    ///
    /// Pin-suppression rule: a placemark whose representation is *entirely* an overlay —
    /// it has captured geometry, no explicit `<Point>` (`hasPoint == false`), and none of
    /// its geometries is a track — gets **no pin**; the line/polygon overlay stands in for
    /// it. Everything else keeps its representative-point pin:
    /// - explicit point placemarks (`hasPoint == true`),
    /// - placemarks with no geometry at all,
    /// - **track** placemarks (a track's pin marks its start so the route is still findable
    ///   and selectable from the list, alongside its polyline).
    nonisolated static func shouldShowPin(_ placemark: KMLPlacemark) -> Bool {
        guard !placemark.geometries.isEmpty, !placemark.hasPoint else { return true }
        let isPureLineOrPolygon = placemark.geometries.allSatisfy { geometry in
            switch geometry {
            case .track, .point: false
            default: true
            }
        }
        return !isPureLineOrPolygon
    }

    /// The extra `<Point>`s of a MultiGeometry placemark (everything after the
    /// representative point, which is the placemark's own `coordinate`). Each becomes an
    /// additional pin sharing the place's key.
    nonisolated static func extraPoints(of placemark: KMLPlacemark) -> [Coordinate] {
        placemark.geometries.compactMap { geometry in
            if case let .point(coordinate) = geometry {
                coordinate
            } else {
                nil
            }
        }
    }

    /// Every coordinate the fit-to-content framing must include: each placemark's
    /// representative point plus its extra MultiGeometry points.
    nonisolated static func fitCoordinates(for placemarks: [KMLPlacemark]) -> [Coordinate] {
        placemarks.flatMap { placemark in
            (placemark.coordinate.map { [$0] } ?? []) + extraPoints(of: placemark)
        }
    }

    /// The place keys whose pin decoration must be recomputed: the symmetric difference
    /// of the favourite sets plus that of the visited sets. Everything else keeps its image.
    nonisolated static func decorationDiff(
        oldFavorites: Set<MapPlaceKey>, newFavorites: Set<MapPlaceKey>,
        oldVisited: Set<MapPlaceKey>, newVisited: Set<MapPlaceKey>
    ) -> Set<MapPlaceKey> {
        oldFavorites.symmetricDifference(newFavorites)
            .union(oldVisited.symmetricDifference(newVisited))
    }
}
