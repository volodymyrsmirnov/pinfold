import Foundation
import PinfoldCore

/// Loads the files picked for one combined map.
enum MultiFileMapLoader {
    /// Files read and parsed at the same time: enough to be quick, without holding many large
    /// originals in memory at once.
    static let maxConcurrentLoads = 3
    /// Up to this many unopened files are named in the notice; more are counted.
    private static let maxNamedFailures = 3

    struct LoadedFile {
        let entry: CatalogEntry
        let document: KMLDocument
        /// The file's places that have a coordinate.
        let placemarks: [KMLPlacemark]
    }

    struct Result {
        /// The files that opened, in the order asked for.
        var loaded: [LoadedFile] = []
        /// The files that didn't, in the order asked for.
        var failed: [CatalogEntry] = []

        var content: Content {
            if loaded.isEmpty {
                return .couldNotOpen
            }
            return loaded.allSatisfy(\.placemarks.isEmpty) ? .noPlaces : .map
        }
    }

    /// What there is to show for a result.
    enum Content {
        case map
        case noPlaces
        case couldNotOpen
    }

    /// Reads and parses `entries` (downloading iCloud placeholders first), a few at a time.
    /// One file's failure never affects the others.
    static func load(_ entries: [CatalogEntry], storage: StorageLocations) async -> Result {
        var files = [LoadedFile?](repeating: nil, count: entries.count)
        await withTaskGroup(of: (Int, LoadedFile?).self) { group in
            var waiting = entries.enumerated().makeIterator()
            func startNext() {
                guard let (index, entry) = waiting.next() else { return }
                group.addTask { await (index, loadFile(entry, storage: storage)) }
            }
            for _ in 0 ..< maxConcurrentLoads {
                startNext()
            }
            for await (index, file) in group {
                files[index] = file
                startNext()
            }
        }
        var result = Result()
        for (entry, file) in zip(entries, files) {
            if let file {
                result.loaded.append(file)
            } else {
                result.failed.append(entry)
            }
        }
        return result
    }

    private static func loadFile(_ entry: CatalogEntry, storage: StorageLocations) async -> LoadedFile? {
        guard let document = try? await loadDocumentOffMain(storage.originalFile(for: entry)) else { return nil }
        let placemarks = document.root.allPlacemarks.filter { $0.coordinate != nil }
        return LoadedFile(entry: entry, document: document, placemarks: placemarks)
    }

    /// Says which files aren't on the map, or `nil` when all of them opened.
    static func failureNotice(for failed: [CatalogEntry]) -> String? {
        guard !failed.isEmpty else { return nil }
        guard failed.count <= maxNamedFailures else {
            return String(localized: "Couldn't open \(failed.count) files.")
        }
        let names = failed.map { "\u{201C}\($0.displayName)\u{201D}" }.formatted(.list(type: .and))
        return String(localized: "Couldn't open \(names).")
    }
}
