import Foundation
@testable import Pinfold
import Testing

/// Loading several files for one map: order is kept, and a file that can't be opened or has
/// nothing to plot never hides the others.
struct MultiFileMapLoaderTests {
    private let storage = StorageLocations(
        root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    )

    private static let place = "<Placemark><name>P</name><Point><coordinates>1,2,0</coordinates></Point></Placemark>"
    private static let placeless = "<Placemark><name>No location</name></Placemark>"

    private func entry(_ name: String) -> CatalogEntry {
        CatalogEntry(
            id: UUID(), displayName: name, sourceFilename: "\(name).kml", importDate: .now,
            pointCount: 1, contentSHA256: name, storageFolderName: name
        )
    }

    private func seed(_ name: String, body: String) throws -> CatalogEntry {
        let entry = entry(name)
        try write("<kml><Document><name>\(name)</name>\(body)</Document></kml>", for: entry)
        return entry
    }

    private func write(_ text: String, for entry: CatalogEntry) throws {
        try FileManager.default.createDirectory(at: storage.folder(for: entry), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: storage.originalFile(for: entry))
    }

    @Test func load_keepsOrderAndReportsDamagedFiles() async throws {
        let first = try seed("first", body: Self.place)
        let damaged = entry("damaged")
        try write("not a map file", for: damaged)
        let last = try seed("last", body: Self.place)

        let result = await MultiFileMapLoader.load([first, damaged, last], storage: storage)

        #expect(result.loaded.map(\.entry.displayName) == ["first", "last"])
        #expect(result.loaded.map(\.placemarks.count) == [1, 1])
        #expect(result.failed == [damaged])
        #expect(result.content == .map)
    }

    @Test func load_keepsAFileWithoutMappablePlaces() async throws {
        let empty = try seed("empty", body: Self.placeless)
        let full = try seed("full", body: Self.place + Self.placeless)

        let result = await MultiFileMapLoader.load([empty, full], storage: storage)

        #expect(result.loaded.map(\.placemarks.count) == [0, 1])
        #expect(result.failed.isEmpty)
        #expect(result.content == .map)
    }

    @Test func load_moreFilesThanTheLimit() async throws {
        let count = MultiFileMapLoader.maxConcurrentLoads * 3 + 1
        let entries = try (0 ..< count).map { try seed("file\($0)", body: Self.place) }

        let result = await MultiFileMapLoader.load(entries, storage: storage)

        #expect(result.loaded.map(\.entry.displayName) == entries.map(\.displayName))
    }

    @Test func content_saysWhyThereIsNoMap() async throws {
        let empty = try seed("empty", body: Self.placeless)
        let damaged = entry("damaged")
        try write("not a map file", for: damaged)

        #expect(await MultiFileMapLoader.load([empty, damaged], storage: storage).content == .noPlaces)
        #expect(await MultiFileMapLoader.load([damaged], storage: storage).content == .couldNotOpen)
    }

    @Test func failureNotice_namesAFewFilesAndCountsMany() {
        func notice(_ names: String...) -> String? {
            MultiFileMapLoader.failureNotice(for: names.map(entry))
        }
        #expect(notice() == nil)
        #expect(notice("Rome") == "Couldn't open \u{201C}Rome\u{201D}.")
        #expect(notice("Rome", "Paris") == "Couldn't open \u{201C}Rome\u{201D} and \u{201C}Paris\u{201D}.")
        #expect(notice("A", "B", "C", "D") == "Couldn't open 4 files.")
    }
}
