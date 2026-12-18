import MapKit
@testable import Pinfold
import PinfoldCore
import SwiftUI
import Testing

/// The map with places from several files: a place's identity is its file plus its `stableKey`,
/// so the same place in two files stays two places.
@MainActor struct MultiFileMapTests {
    /// A place whose `stableKey` is `"id:<source>"` whichever file it is in.
    private func placemark(source: String, geometries: [KMLGeometry] = []) -> KMLPlacemark {
        KMLPlacemark(
            id: "p-\(source)", name: source, descriptionHTML: nil, styleUrl: "#s",
            coordinate: Coordinate(longitude: 1, latitude: 2), geometries: geometries,
            extendedData: [], photoLinks: [], sourceID: source
        )
    }

    private func file(_ folder: String, _ placemarks: [KMLPlacemark]) -> MapFile {
        let style = KMLStyle(id: "s", iconHref: "images/icon.png", iconColor: nil, iconScale: nil)
        return MapFile(
            entry: CatalogEntry(
                id: UUID(), displayName: folder, sourceFilename: "\(folder).kml", importDate: .now,
                pointCount: placemarks.count, contentSHA256: folder, storageFolderName: folder
            ),
            document: KMLDocument(
                name: folder, descriptionHTML: nil,
                root: KMLContainer(id: "r", name: nil, children: [], placemarks: placemarks),
                styles: ["s": style], styleMaps: [:]
            ),
            placemarks: placemarks,
            annotations: nil
        )
    }

    private func key(_ folder: String, _ source: String) -> MapPlaceKey {
        MapPlaceKey(folderName: folder, stableKey: "id:\(source)")
    }

    private func representable(_ files: [MapFile]) -> PlacemarkMapRepresentable {
        PlacemarkMapRepresentable(
            files: files, resourceCache: ResourceCache(downloader: { _ in Data() }, policy: { .never }),
            storage: StorageLocations(root: FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString, isDirectory: true)),
            showsUserLocation: false, clusterPins: false, favoriteKeys: [], visitedKeys: [],
            cameraFolderName: nil, selectedKey: .constant(nil)
        )
    }

    @Test func samePlaceInTwoFilesGetsTwoPins() {
        let shared = placemark(source: "x")
        let places = file("a", [shared]).places + file("b", [shared]).places

        let fresh = PlacemarkMapRepresentable.annotationDiff(currentKeys: [], desired: places)
        #expect(fresh.toAdd.map(\.key) == [key("a", "x"), key("b", "x")])

        let second = PlacemarkMapRepresentable.annotationDiff(currentKeys: [key("a", "x")], desired: places)
        #expect(second.toAdd.map(\.key) == [key("b", "x")])
        #expect(second.toRemove.isEmpty)
    }

    @Test func favoriteInOneFileRedecoratesOnlyThatPin() {
        let changed = PlacemarkMapRepresentable.decorationDiff(
            oldFavorites: [key("b", "x")], newFavorites: [key("a", "x"), key("b", "x")],
            oldVisited: [], newVisited: []
        )
        #expect(changed == [key("a", "x")])
    }

    /// Tapping a line must select it in its own file, so each overlay knows its owner.
    @Test func sameLineInTwoFilesKeepsItsOwner() {
        let line = placemark(source: "x", geometries: [
            .lineString([Coordinate(longitude: 1, latitude: 2), Coordinate(longitude: 3, latitude: 4)]),
        ])
        let files = [file("a", [line]), file("b", [line])]
        let overlays = representable(files).overlays(for: files.flatMap(\.places))

        #expect(overlays.map(\.placeKey) == [key("a", "x"), key("b", "x")])
        #expect(overlays.compactMap { ($0.overlay as? StyledPolyline)?.placeKey } == overlays.map(\.placeKey))
    }

    /// Both files name their icon "images/icon.png", but it is a different picture in each.
    @Test func coordinatorKeepsBothFilesPins() {
        let shared = placemark(source: "x")
        let files = [file("a", [shared]), file("b", [shared])]
        let coordinator = PlacemarkMapRepresentable.Coordinator(representable(files))
        let mapView = MKMapView()

        coordinator.addPinsInBatches(files.flatMap(\.places), to: mapView)

        #expect(Set(coordinator.annotationsByKey.keys) == [key("a", "x"), key("b", "x")])
        #expect(coordinator.pinImageCache.count == 2)
        #expect(mapView.annotations.count == 2)
    }

    /// The forced-clustering limit protects the map, so it counts every file's places together.
    @Test func forcedClusteringCountsAllFiles() {
        let half = PlacemarkMapRepresentable.forcedClusteringThreshold / 2 + 1
        let places = (0 ..< half).map { placemark(source: "\($0)") }
        #expect(!representable([file("a", places)]).effectiveClustering)
        #expect(representable([file("a", places), file("b", places)]).effectiveClustering)
    }

    @Test func combinedMapHasNoCameraKey() {
        let files = [file("a", []), file("b", [])]
        #expect(PlacemarkMapView(files: files, remembersCamera: false).cameraFolderName == nil)
        #expect(PlacemarkMapView(files: [files[0]]).cameraFolderName == "a")
    }
}
