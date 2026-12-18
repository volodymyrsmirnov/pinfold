import MapKit
import PinfoldCore

/// Places whose pins are waiting to be added to the map in batches (D6). A plain value
/// type so the queue behaviour is unit-testable without a map.
struct PendingPins {
    /// Pins added per run-loop turn.
    static let batchSize = 500

    private var queue: [MapPlace] = []

    var isEmpty: Bool {
        queue.isEmpty
    }

    var keys: Set<MapPlaceKey> {
        Set(queue.map(\.key))
    }

    mutating func append(_ places: [MapPlace]) {
        queue.append(contentsOf: places)
    }

    mutating func remove(key: MapPlaceKey) {
        queue.removeAll { $0.key == key }
    }

    /// Removes and returns the next batch (up to `batchSize`).
    mutating func takeBatch() -> [MapPlace] {
        let batch = Array(queue.prefix(Self.batchSize))
        queue.removeFirst(batch.count)
        return batch
    }

    /// Removes and returns the pending place with `key`, if queued.
    mutating func take(key: MapPlaceKey) -> MapPlace? {
        guard let index = queue.firstIndex(where: { $0.key == key }) else { return nil }
        return queue.remove(at: index)
    }
}

extension PlacemarkMapRepresentable.Coordinator {
    /// Every placemark pin on the map: the primary pins plus the extra MultiGeometry points.
    var allPinAnnotations: [PlacemarkAnnotation] {
        Array(annotationsByKey.values) + extraAnnotationsByKey.values.flatMap(\.self)
    }

    /// The realized pins (primary + extras) of one placemark.
    func pins(forKey key: MapPlaceKey) -> [PlacemarkAnnotation] {
        (annotationsByKey[key].map { [$0] } ?? []) + (extraAnnotationsByKey[key] ?? [])
    }

    /// Keys with a pin on the map or queued to get one. The reconciliation baseline, so a
    /// placemark still waiting for its batch is never queued twice.
    var realizedPinKeys: Set<MapPlaceKey> {
        Set(annotationsByKey.keys).union(pendingPins.keys)
    }

    /// Realizes a placemark's pin group (primary + extras) and registers it. The sole
    /// creation path for placemark annotations — see the registry invariant on
    /// `annotationsByKey`.
    func addPins(for place: MapPlace, to mapView: MKMapView) {
        guard let pins = parent.makeAnnotations(for: place, coordinator: self) else { return }
        mapView.addAnnotation(pins.primary)
        annotationsByKey[place.key] = pins.primary
        if !pins.extras.isEmpty {
            mapView.addAnnotations(pins.extras)
            extraAnnotationsByKey[place.key] = pins.extras
        }
    }

    /// Adds `places`' pins: the first batch now, the rest in batches of
    /// `PendingPins.batchSize` on later run-loop turns so a 50k-point file never blocks
    /// the main thread for one long pass.
    func addPinsInBatches(_ places: [MapPlace], to mapView: MKMapView) {
        pendingPins.append(places)
        drainBatch(on: mapView)
    }

    /// Adds the next batch, then schedules the following one.
    private func drainBatch(on mapView: MKMapView) {
        for place in pendingPins.takeBatch() {
            addPins(for: place, to: mapView)
        }
        guard !pendingPins.isEmpty, !isDrainingPins else { return }
        isDrainingPins = true
        DispatchQueue.main.async { [weak self, weak mapView] in
            guard let self else { return }
            isDrainingPins = false
            guard let mapView else { return }
            drainBatch(on: mapView)
        }
    }

    /// Realizes `key`'s pin right now if it is still queued (used so a focus deep link
    /// finds its pin on first layout), and returns the realized primary pin.
    func realizedPin(forKey key: MapPlaceKey, on mapView: MKMapView) -> PlacemarkAnnotation? {
        if let place = pendingPins.take(key: key) {
            addPins(for: place, to: mapView)
        }
        return annotationsByKey[key]
    }

    /// Removes a placemark's whole pin group (primary + extras) and unregisters it,
    /// dropping it from the pending queue too.
    func removePins(forKey key: MapPlaceKey, from mapView: MKMapView) {
        pendingPins.remove(key: key)
        if let annotation = annotationsByKey.removeValue(forKey: key) {
            mapView.removeAnnotation(annotation)
        }
        if let extras = extraAnnotationsByKey.removeValue(forKey: key) {
            mapView.removeAnnotations(extras)
        }
    }
}
