import PinfoldCore

/// Identifies a place on a map that may show several files. A `stableKey` is only unique within
/// its file, so the file's folder is part of the identity.
struct MapPlaceKey: Hashable {
    let folderName: String
    let stableKey: String
}

/// A placemark together with the file it belongs to.
struct MapPlace {
    let folderName: String
    let placemark: KMLPlacemark

    var key: MapPlaceKey {
        MapPlaceKey(folderName: folderName, stableKey: placemark.stableKey)
    }
}

/// One file shown on a map: its document (for styles), the places to plot, and its favourites
/// and Seen marks.
struct MapFile {
    let entry: CatalogEntry
    let document: KMLDocument
    /// The places to plot, already filtered by the caller to those with a coordinate.
    let placemarks: [KMLPlacemark]
    let annotations: PlacemarkAnnotations?

    var folderName: String {
        entry.storageFolderName
    }

    var places: [MapPlace] {
        placemarks.map { MapPlace(folderName: folderName, placemark: $0) }
    }
}
