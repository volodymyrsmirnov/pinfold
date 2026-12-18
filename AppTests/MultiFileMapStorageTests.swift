import Foundation
import MapKit
@testable import Pinfold
import SwiftUI
import Testing
import UIKit

/// The real combined map on screen: what is marked on it is saved to the place's own file, also
/// after the files moved to another storage root (iCloud sync became available) meanwhile.
@MainActor @Suite(.serialized)
struct MultiFileMapStorageTests {
    /// The same place in both files, so only the file tells them apart.
    private static func kml(_ name: String) -> Data {
        Data("""
        <kml><Document><name>\(name)</name>
        <Placemark><name>P</name><Point><coordinates>1,2,0</coordinates></Point></Placemark>
        </Document></kml>
        """.utf8)
    }

    /// Follows the catalogue's storage, as the app's root view does.
    private struct Host: View {
        let catalog: Catalog

        var body: some View {
            MultiFileMapView(entries: catalog.active) {}
                .environment(catalog)
                .environment(AppSettings())
                .environment(\.storageLocations, catalog.storage)
        }
    }

    private func storage() -> StorageLocations {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        return StorageLocations(
            root: base.appendingPathComponent("synced", isDirectory: true),
            cacheRoot: base.appendingPathComponent("cache", isDirectory: true)
        )
    }

    private func mapView(in view: UIView) -> MKMapView? {
        (view as? MKMapView) ?? view.subviews.lazy.compactMap { mapView(in: $0) }.first
    }

    /// The files as the map on screen currently has them.
    private func files(in window: UIWindow) -> [MapFile] {
        (mapView(in: window)?.delegate as? PlacemarkMapRepresentable.Coordinator)?.parent.files ?? []
    }

    private func wait(until condition: () -> Bool) async throws {
        for _ in 0 ..< 100 where !condition() {
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    private func favorites(_ entry: CatalogEntry, in storage: StorageLocations) throws -> Set<String> {
        try #require(try storage.readMetadata(forFolderNamed: entry.storageFolderName)).favoriteKeys
    }

    @Test func favoritesGoToThePlacesOwnFileAlsoAfterTheStorageMoved() async throws {
        let old = storage(), new = storage()
        let cache = ResourceCache(downloader: { _ in Data() }, policy: { .never })
        for name in ["A", "B"] {
            let prepared = try ImportService.prepare(data: Self.kml(name), sourceFilename: "\(name).kml")
            try ImportService.commit(prepared, storage: old, cache: cache)
        }
        let catalog = Catalog(storage: old, cache: cache)
        await catalog.reload()
        let first = try #require(catalog.active.first { $0.displayName == "A" })
        let second = try #require(catalog.active.first { $0.displayName == "B" })

        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: Host(catalog: catalog))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        func toggleFavorite(in entry: CatalogEntry) throws {
            let file = try #require(files(in: window).first { $0.folderName == entry.storageFolderName })
            try #require(file.annotations).toggleFavorite(#require(file.placemarks.first))
        }

        try await wait { files(in: window).count == 2 }
        try toggleFavorite(in: first)
        #expect(try favorites(first, in: old).count == 1)
        #expect(try favorites(second, in: old).isEmpty)

        let before = files(in: window).compactMap(\.annotations)
        try FileManager.default.createDirectory(
            at: new.root.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try FileManager.default.moveItem(at: old.root, to: new.root)
        await catalog.setStorage(new)
        try await wait { !files(in: window).compactMap(\.annotations).contains { store in before.contains { $0 === store } } }

        try toggleFavorite(in: second)
        #expect(try favorites(first, in: new).count == 1)
        #expect(try favorites(second, in: new).count == 1)
    }
}
