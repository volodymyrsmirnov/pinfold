import SwiftUI

// MARK: - ResourceCache environment key

/// Environment key for injecting a `ResourceCache` instance into the view hierarchy.
///
/// `ResourceCache` is not `@Observable` (it is a value-less, immutable service) so it
/// cannot use the `@Environment(Type.self)` form. Views access it via:
/// ```swift
/// @Environment(\.resourceCache) private var resourceCache
/// ```
private struct ResourceCacheKey: EnvironmentKey {
    static let defaultValue = ResourceCache()
}

extension EnvironmentValues {
    /// The shared `ResourceCache` for the current scene.
    var resourceCache: ResourceCache {
        get { self[ResourceCacheKey.self] }
        set { self[ResourceCacheKey.self] = newValue }
    }
}

extension View {
    /// Injects a `ResourceCache` into the environment.
    func resourceCache(_ cache: ResourceCache) -> some View {
        environment(\.resourceCache, cache)
    }
}

// MARK: - StorageLocations environment key

/// Environment key for the *active* `StorageLocations`. This is local Application Support
/// by default, but is swapped for the iCloud-container root at launch when iCloud sync is
/// enabled (see `RootView.configureStorage`). Views must resolve original-file and
/// resource paths through this — never `StorageLocations.applicationSupport` directly —
/// or they will look in the wrong root when sync is on and fail to find files.
private struct StorageLocationsKey: EnvironmentKey {
    static let defaultValue = StorageLocations.applicationSupport
}

extension EnvironmentValues {
    /// The active `StorageLocations` for the current scene.
    var storageLocations: StorageLocations {
        get { self[StorageLocationsKey.self] }
        set { self[StorageLocationsKey.self] = newValue }
    }
}

extension View {
    /// Injects the active `StorageLocations` into the environment.
    func storageLocations(_ storage: StorageLocations) -> some View {
        environment(\.storageLocations, storage)
    }
}

// MARK: - Row disclosure

extension EnvironmentValues {
    /// Whether catalogue rows show a trailing chevron because tapping one pushes a new screen.
    /// `RootView` sets it from the window's horizontal size class: compact (iPhone, narrow iPad
    /// windows) collapses the split view into one stack, so a row navigates and gets the
    /// chevron; regular (iPad, Mac) shows the file beside the list, so rows just highlight.
    @Entry var showsRowDisclosure = true
}

// MARK: - Show on Map

extension EnvironmentValues {
    /// Whether a place screen sits on top of the combined map it was opened from. Show on Map then
    /// goes back to that map, where the place is still selected, instead of pushing the file's.
    @Entry var isAboveMultiFileMap = false
    /// Where a place's note editor reports that it is open, for a presenter that must not close
    /// under it. Goes nowhere by default.
    @Entry var isEditingNote: Binding<Bool> = .constant(false)
}
