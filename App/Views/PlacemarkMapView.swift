import PinfoldCore
import SwiftUI

// MARK: - PlacemarkMapView

/// Map screen for one file, or several at once. Plots each file's (already filtered) places,
/// shows the user's location when authorized, and presents a bottom preview card on selection
/// that opens `PlacemarkDetailView`.
///
/// Each file's places are pre-filtered by the caller to those with a coordinate (`KMLDetailView`
/// also honors any active search query).
struct PlacemarkMapView: View {
    let files: [MapFile]
    /// Optional `stableKey` of a placemark (in the first file) to open zoomed-to and selected
    /// (its preview card shown), instead of the default fit-all-pins. Set by "Show on Embedded Map" on the POI
    /// page; `nil` for the file's Map toolbar button (which fits all pins).
    var initialFocusKey: String?
    /// Frame the places instead of restoring the file's saved camera: set for "Show N Results
    /// on Map", whose matches may lie outside wherever the map was last left.
    var fitsPlacemarks = false
    /// Whether the map reopens where its file's map was last left. Off for several files, which
    /// neither use nor change any file's remembered position.
    var remembersCamera = true
    /// Names the place's file on the preview card, to tell several files apart.
    var showsFileName = false
    /// A message shown at the top of the map.
    var notice: String?
    /// Opens a place from its preview card; `nil` pushes it on the open file's stack.
    var onOpenPlace: ((MapPlaceKey) -> Void)?

    @Environment(\.resourceCache) private var resourceCache
    @Environment(\.storageLocations) private var storage
    @Environment(AppSettings.self) private var settings
    @Environment(NavigationRouter.self) private var router: NavigationRouter?

    @State private var selectedKey: MapPlaceKey?
    /// Whether the map is the top of its stack (see `PlacemarkDetailView.isOnScreen`).
    @State private var isOnScreen = false
    @State private var locationAuth = LocationAuthorization()
    @State private var network = NetworkStatus()

    /// The router that owns the detail column's path: the environment value when propagation
    /// delivers it, else the shared instance published to `AppDependencies` at bootstrap.
    /// This view is pushed (and pushes onward), the one hosting arrangement where the Mac
    /// "Designed for iPad" runtime has historically dropped stack-root environment values —
    /// a dropped router would silently dead-button the preview card's tap. Both refer to the
    /// same live instance.
    private var activeRouter: NavigationRouter? {
        router ?? AppDependencies.shared.router
    }

    /// The file whose remembered camera the map uses, if any.
    var cameraFolderName: String? {
        remembersCamera ? files.first?.folderName : nil
    }

    private var selected: (file: MapFile, placemark: KMLPlacemark)? {
        guard let selectedKey,
              let file = files.first(where: { $0.folderName == selectedKey.folderName }),
              let placemark = file.placemarks.first(where: { $0.stableKey == selectedKey.stableKey })
        else { return nil }
        return (file, placemark)
    }

    /// One of each file's key sets (favourites or Seen) as place keys.
    private func placeKeys(_ keys: KeyPath<PlacemarkAnnotations, Set<String>>) -> Set<MapPlaceKey> {
        Set(files.flatMap { file in
            (file.annotations?[keyPath: keys] ?? []).map {
                MapPlaceKey(folderName: file.folderName, stableKey: $0)
            }
        })
    }

    private var resourceRevisions: [String: Int] {
        Dictionary(files.map { file in
            (file.folderName, ResourceRevisions.shared.revision(for: storage.resourcesDirectory(for: file.entry)))
        }, uniquingKeysWith: { first, _ in first })
    }

    private func open(_ key: MapPlaceKey) {
        if let onOpenPlace {
            onOpenPlace(key)
        } else {
            activeRouter?.path.append(.placemark(stableKey: key.stableKey))
        }
    }

    var body: some View {
        // Only the map ignores the safe area (so it fills behind the translucent nav
        // bar); the preview card stays a normal ZStack child and remains above the
        // home indicator.
        ZStack(alignment: .bottom) {
            PlacemarkMapRepresentable(
                files: files,
                resourceCache: resourceCache,
                storage: storage,
                showsUserLocation: locationAuth.isAuthorized,
                clusterPins: settings.clusterMapPins,
                favoriteKeys: placeKeys(\.favoriteKeys),
                visitedKeys: placeKeys(\.visitedKeys),
                resourceRevisions: resourceRevisions,
                cameraFolderName: cameraFolderName,
                initialFocusKey: initialFocusKey.flatMap { key in
                    files.first.map { MapPlaceKey(folderName: $0.folderName, stableKey: key) }
                },
                ignoresSavedCamera: fitsPlacemarks,
                selectedKey: $selectedKey
            )
            .ignoresSafeArea()

            if let (file, placemark) = selected {
                PlacemarkPreviewCard(placemark: placemark, file: file, showsFileName: showsFileName) {
                    open(MapPlaceKey(folderName: file.folderName, stableKey: placemark.stableKey))
                }
                // The place's own long-press menu, as on its row (tapping opens the place).
                .contextMenu {
                    PlacemarkActions(place: PlaceRef(placemark), annotations: file.annotations)
                }
                .padding()
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .overlay(alignment: .top) {
            VStack(spacing: 8) {
                if !network.isOnline {
                    OfflineMapBanner()
                        .transition(.opacity)
                }
                if let notice {
                    MapNoticeBanner(text: notice)
                }
            }
            .padding(.top, 8)
        }
        // The place selected on the map gets the place menu-bar commands, as its card gets the
        // place's long-press menu (Open in Maps and Show on Map belong to the place screen).
        .focusedSceneValue(
            \.placeCommands,
            isOnScreen ? selected.map { file, placemark in
                PlaceCommands(place: PlaceRef(placemark), annotations: file.annotations)
            } : nil
        )
        .onAppear { isOnScreen = true }
        .onDisappear { isOnScreen = false }
        .animation(.snappy, value: selectedKey)
        .animation(.default, value: network.isOnline)
        // Let the map show through the navigation bar; the glass back button floats over
        // it. No title — a label with no scrim would be unreadable over varied map tiles
        // (matches Apple Maps' full-screen presentation).
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .task {
            locationAuth.request()
        }
    }
}

// MARK: - PlacemarkPreviewCard

/// A compact tappable card shown over the map for the selected placemark. Reuses
/// `StyleIcon` and the photo-thumbnail pattern from `PlacemarkRow`. Tapping it invokes
/// `onOpen` (which pushes the detail screen).
private struct PlacemarkPreviewCard: View {
    let placemark: KMLPlacemark
    let file: MapFile
    let showsFileName: Bool
    let onOpen: () -> Void

    @Environment(\.resourceCache) private var resourceCache
    @Environment(\.storageLocations) private var storage

    private var annotations: PlacemarkAnnotations? {
        file.annotations
    }

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 12) {
                StyleIcon(placemark: placemark, document: file.document, entry: file.entry, size: 40)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        if annotations?.isFavorite(placemark) == true {
                            Image(systemName: "star.fill")
                                .font(.footnote)
                                .foregroundStyle(.yellow)
                        }
                        Text(placemark.name ?? "Untitled")
                            .font(.headline)
                            .strikethrough(annotations?.isVisited(placemark) == true)
                            .foregroundStyle(annotations?.isVisited(placemark) == true ? .secondary : .primary)
                            .lineLimit(1)
                    }
                    // "Name, Favorite, Seen", as the place's rows and screen read it.
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(
                        annotations?.accessibilityDescription(for: placemark) ?? (placemark.name ?? "Untitled")
                    )
                    if showsFileName {
                        Text(file.entry.displayName)
                            .font(.footnote)
                            .lineLimit(1)
                    }
                    if let html = placemark.descriptionHTML, !html.isEmpty {
                        let preview = AttributedHTML.plainText(html)
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        if !preview.isEmpty {
                            Text(preview)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }

                Spacer(minLength: 0)

                thumbnail
                Image(systemName: "chevron.right")
                    .font(.footnote.bold())
                    .foregroundStyle(.secondary)
            }
            .padding(12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .shadow(radius: 8, y: 4)
    }

    @ViewBuilder
    private var thumbnail: some View {
        if let firstLink = placemark.photoLinks.first {
            let resourcesDir = storage.resourcesDirectory(for: file.entry)
            let status = resourceCache.observedImageStatus(forHref: firstLink, in: resourcesDir)
            if case let .cached(localURL) = status {
                AsyncImage(url: localURL) { phase in
                    if case let .success(image) = phase {
                        image
                            .resizable()
                            .scaledToFill()
                            .frame(width: 44, height: 44)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
                .frame(width: 44, height: 44)
            } else if status == .loading {
                RemoteImagePlaceholder(status: status, size: 44, cornerRadius: 8, symbolSize: 16)
            }
        }
    }
}
