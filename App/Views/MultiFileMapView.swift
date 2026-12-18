import PinfoldCore
import SwiftUI

/// The files picked for one combined map; identifies one presentation of it.
struct MultiFileMapSelection: Identifiable {
    let id = UUID()
    let entries: [CatalogEntry]
}

/// Several files on one map, over the whole window, with a place's own screen pushed on top.
///
/// Nothing is saved: the files stay separate, favourites / Seen / notes go to each place's own
/// file, and no file's remembered map position is used or changed. The map shows the files as
/// they were when it opened.
struct MultiFileMapView: View {
    let entries: [CatalogEntry]
    let onClose: () -> Void

    @Environment(Catalog.self) private var catalog
    @Environment(\.resourceCache) private var resourceCache
    @Environment(\.storageLocations) private var storage

    /// `nil` until every file has been read, so the map is created once with all its places.
    @State private var result: MultiFileMapLoader.Result?
    /// The loaded files with the catalogue's shared annotation stores.
    @State private var files: [MapFile] = []
    @State private var path: [MapPlaceKey] = []

    var body: some View {
        NavigationStack(path: $path) {
            content
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done", action: onClose)
                    }
                }
                .navigationDestination(for: MapPlaceKey.self) { placeScreen(for: $0) }
        }
        .task { await load() }
        // The files moved to another storage root: take the catalogue's stores for the new one, so
        // favourites and notes keep writing where the sidecars now live.
        .onChange(of: catalog.storage.root) {
            files = files.map { mapFile(for: $0.entry, document: $0.document, placemarks: $0.placemarks) }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let result {
            let notice = MultiFileMapLoader.failureNotice(for: result.failed)
            switch result.content {
            case .map:
                PlacemarkMapView(
                    files: files, remembersCamera: false, showsFileName: true, notice: notice,
                    onOpenPlace: { path.append($0) }
                )
            case .noPlaces:
                ContentUnavailableView {
                    Label("No Places to Show", systemImage: "mappin.slash")
                } description: {
                    Text("The selected files have no places with a location.")
                    if let notice {
                        Text(notice)
                    }
                }
            case .couldNotOpen:
                ContentUnavailableView {
                    Label("Couldn't Open Files", systemImage: "exclamationmark.triangle")
                } description: {
                    if let notice {
                        Text(notice)
                    }
                }
            }
        } else {
            ProgressView("Loading\u{2026}")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func placeScreen(for key: MapPlaceKey) -> some View {
        let file = files.first { $0.folderName == key.folderName }
        if let file, let placemark = file.placemarks.first(where: { $0.stableKey == key.stableKey }) {
            PlacemarkDetailView(placemark: placemark, document: file.document, entry: file.entry)
                .environment(file.annotations)
                .environment(\.isAboveMultiFileMap, true)
        }
    }

    private func mapFile(for entry: CatalogEntry, document: KMLDocument, placemarks: [KMLPlacemark]) -> MapFile {
        MapFile(
            entry: entry, document: document, placemarks: placemarks, annotations: catalog.annotations(for: entry)
        )
    }

    private func load() async {
        guard result == nil else { return }
        let loaded = await MultiFileMapLoader.load(entries, storage: storage)
        if Task.isCancelled {
            return
        }
        files = loaded.loaded.map { mapFile(for: $0.entry, document: $0.document, placemarks: $0.placemarks) }
        result = loaded
        // As when a file is opened: images the person cleared come back.
        for file in files {
            resumeDeferredDownloads(resourceCache, in: storage.resourcesDirectory(for: file.entry))
        }
    }
}

/// Presents the combined map over the catalogue, together with the import alerts, which share the
/// screen with it.
struct MultiFileMapCover<MapContent: View>: ViewModifier {
    @Binding var map: MultiFileMapSelection?
    let selection: CatalogEntry.ID?
    let externalOpens: Int
    let importCoordinator: ImportCoordinator
    @ViewBuilder let mapContent: (MultiFileMapSelection) -> MapContent

    @State private var isEditingNote = false
    /// From the map appearing until it has gone completely, which is later than `map` being `nil`.
    @State private var isMapOnScreen = false

    func body(content: Content) -> some View {
        content
            // Asking for an alert under the map would fail, tear the map down and lose the alert.
            .modifier(ImportAlertsModifier(
                importCoordinator: importCoordinator, isCovered: map != nil || isMapOnScreen
            ))
            .fullScreenCover(item: $map, onDismiss: mapDidClose) { map in
                mapContent(map)
                    .environment(\.isEditingNote, $isEditingNote)
                    .onAppear { isMapOnScreen = true }
            }
            .modifier(MultiFileMapCloser(
                map: $map, selection: selection, externalOpens: externalOpens,
                hasPendingDuplicate: importCoordinator.pendingDuplicate != nil, isEditingNote: isEditingNote
            ))
    }

    private func mapDidClose() {
        isEditingNote = false
        isMapOnScreen = false
    }
}

/// Closes the combined map when something arrives that shows underneath it: a file or place opened
/// from outside (Spotlight, Shortcuts), or the question about a duplicate import.
struct MultiFileMapCloser: ViewModifier {
    @Binding var map: MultiFileMapSelection?
    let selection: CatalogEntry.ID?
    /// Counts opens from outside: opening the file that is already selected changes nothing else.
    let externalOpens: Int
    let hasPendingDuplicate: Bool
    /// A note is being written on top of the map; a duplicate's question waits for it, as closing
    /// the map would discard the text.
    let isEditingNote: Bool

    func body(content: Content) -> some View {
        content
            .onChange(of: selection) { map = nil }
            .onChange(of: externalOpens) { map = nil }
            .onChange(of: hasPendingDuplicate && !isEditingNote) { _, canAsk in
                if canAsk {
                    map = nil
                }
            }
    }
}
