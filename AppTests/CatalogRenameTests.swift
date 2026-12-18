import Foundation
@testable import Pinfold
import Testing

/// `Catalog.rename`: only the name shown in the app changes; the original file, its filename and
/// everything the person made stay as they are.
@Suite(.serialized) @MainActor struct CatalogRenameTests {
    private struct Environment {
        let catalog: Catalog
        let storage: StorageLocations
        let cache: ResourceCache
        let entry: CatalogEntry
    }

    private func kml(_ place: String) -> Data {
        Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <kml xmlns="http://www.opengis.net/kml/2.2"><Document><name>Feed</name>
        <Placemark><name>\(place)</name><Point><coordinates>1,2,0</coordinates></Point></Placemark>
        </Document></kml>
        """.utf8)
    }

    private func makeEnvironment() async throws -> Environment {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let storage = StorageLocations(root: base.appendingPathComponent("synced", isDirectory: true),
                                       cacheRoot: base.appendingPathComponent("cache", isDirectory: true))
        let cache = ResourceCache(downloader: { _ in Data() }, policy: { .never })
        let catalog = Catalog(storage: storage, cache: cache)
        let prepared = try ImportService.prepare(data: kml("Old"), sourceFilename: "feed.kml")
        try ImportService.commit(prepared, storage: storage, cache: cache)
        await catalog.reload()
        return try Environment(catalog: catalog, storage: storage, cache: cache, entry: #require(catalog.entries.first))
    }

    @Test func rename_changesOnlyTheDisplayName() async throws {
        let env = try await makeEnvironment()
        try env.storage.updateExistingMetadata(forFolderNamed: env.entry.storageFolderName) {
            $0.favoriteKeys = ["key"]
        }

        #expect(await env.catalog.rename(env.entry, to: "  Trip 2026 "))

        let renamed = try #require(env.catalog.entries.first)
        #expect(renamed.displayName == "Trip 2026")
        #expect(renamed.id == env.entry.id)
        #expect(renamed.sourceFilename == "feed.kml")
        #expect(renamed.contentSHA256 == env.entry.contentSHA256)
        #expect(try Data(contentsOf: env.storage.originalFile(for: renamed)) == kml("Old"))
        let sidecar = try #require(try env.storage.readMetadata(forFolderNamed: renamed.storageFolderName))
        #expect(sidecar.favoriteKeys == ["key"])
    }

    @Test func rename_refusesABlankName() async throws {
        let env = try await makeEnvironment()

        #expect(await env.catalog.rename(env.entry, to: "  \n ") == false)

        #expect(env.catalog.entries.first?.displayName == "Feed")
        #expect(env.catalog.actionError == nil)
    }

    @Test func rename_refusesAReadOnlyEntry() async throws {
        let env = try await makeEnvironment()
        let sidecar = env.storage.metadataFile(for: env.entry)
        let damaged = Data("not json".utf8)
        try damaged.write(to: sidecar)
        await env.catalog.reload()
        let entry = try #require(env.catalog.entries.first)
        #expect(entry.isReadOnly)

        #expect(await env.catalog.rename(entry, to: "New") == false)

        #expect(env.catalog.actionError != nil)
        #expect(try Data(contentsOf: sidecar) == damaged)
    }

    /// A refresh works from the entry it started with; the name given meanwhile must survive it.
    @Test func rename_survivesARefreshStartedBefore() async throws {
        let env = try await makeEnvironment()
        #expect(await env.catalog.rename(env.entry, to: "My Feed"))

        let new = try ImportService.prepare(data: kml("New"), sourceFilename: "feed.kml")
        _ = try await SubscriptionContentWriter.apply(new, to: env.entry, storage: env.storage, cache: env.cache)
        await env.catalog.reload()

        #expect(env.catalog.entries.first?.displayName == "My Feed")
        #expect(env.catalog.entries.first?.contentSHA256 == new.contentSHA256)
    }
}
