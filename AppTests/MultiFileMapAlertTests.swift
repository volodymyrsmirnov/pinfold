import Observation
@testable import Pinfold
import SwiftUI
import Testing
import UIKit

/// The combined map and the import alerts share one screen: the real cover and alert, with a
/// stand-in for the map and its note editor.
@MainActor @Suite(.serialized)
struct MultiFileMapAlertTests {
    @MainActor @Observable
    final class Model {
        var map: MultiFileMapSelection?
        var isEditingNote = false
        let coordinator = ImportCoordinator()
    }

    private struct FakeMap: View {
        @Bindable var model: Model
        @Environment(\.isEditingNote) private var reportsEditing

        var body: some View {
            NavigationStack { Color.blue }
                .onChange(of: model.isEditingNote) { reportsEditing.wrappedValue = model.isEditingNote }
                .sheet(isPresented: $model.isEditingNote) { Text("Note") }
        }
    }

    private struct Host: View {
        @Bindable var model: Model

        var body: some View {
            Color.clear.modifier(MultiFileMapCover(
                map: $model.map, selection: nil, externalOpens: 0, importCoordinator: model.coordinator
            ) { _ in FakeMap(model: model) })
        }
    }

    private let model = Model()

    /// Shows the host and runs `body` with its root view controller.
    private func withHost(_ body: (UIViewController) async throws -> Void) async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let storage = StorageLocations(
            root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        )
        let root = UIHostingController(rootView: Host(model: model).environment(Catalog(storage: storage)))
        let window = UIWindow(windowScene: scene)
        window.rootViewController = root
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await body(root)
    }

    /// The screens presented on top of `root`, bottom first: "screen" or "alert".
    private func presented(on root: UIViewController) -> [String] {
        var names: [String] = []
        var current = root.presentedViewController
        while let controller = current, !controller.isBeingDismissed {
            names.append(controller is UIAlertController ? "alert" : "screen")
            current = controller.presentedViewController
        }
        return names
    }

    /// Waits until `expected` is presented, and returns what is.
    private func settled(_ expected: [String], on root: UIViewController) async throws -> [String] {
        for _ in 0 ..< 60 where presented(on: root) != expected {
            try await Task.sleep(for: .milliseconds(50))
        }
        return presented(on: root)
    }

    private func shareADuplicate() throws {
        let data = Data("<kml><Document><name>A</name></Document></kml>".utf8)
        let result = try ImportService.prepare(data: data, sourceFilename: "A.kml")
        model.coordinator.pendingDuplicate = ImportCoordinator.DuplicateAlert(
            kind: .trashed, result: result,
            existingEntry: CatalogEntry(
                id: UUID(), displayName: "A", sourceFilename: "A.kml", importDate: .now,
                pointCount: 0, contentSHA256: "a", storageFolderName: "a"
            ),
            context: ImportCoordinator.ItemContext(
                filename: "A.kml", interactive: false, ownedURL: nil, pathKey: nil
            )
        )
    }

    @Test func aDuplicateClosesTheMapAndAsks() async throws {
        try await withHost { root in
            model.map = MultiFileMapSelection(entries: [])
            #expect(try await settled(["screen"], on: root) == ["screen"])
            try shareADuplicate()
            #expect(try await settled(["alert"], on: root) == ["alert"])
            #expect(model.map == nil)
        }
    }

    @Test func aDuplicateWaitsForTheNoteThenAsks() async throws {
        try await withHost { root in
            model.map = MultiFileMapSelection(entries: [])
            #expect(try await settled(["screen"], on: root) == ["screen"])
            model.isEditingNote = true
            #expect(try await settled(["screen", "screen"], on: root) == ["screen", "screen"])

            try shareADuplicate()
            // Nothing should happen, so there is nothing to wait for but time.
            try await Task.sleep(for: .seconds(1))
            #expect(presented(on: root) == ["screen", "screen"])
            #expect(model.coordinator.pendingDuplicate != nil)

            model.isEditingNote = false
            #expect(try await settled(["alert"], on: root) == ["alert"])
            #expect(model.map == nil)
        }
    }
}
