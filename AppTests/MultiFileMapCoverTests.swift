import Observation
@testable import Pinfold
import SwiftUI
import Testing
import UIKit

/// When the combined map makes way for what arrives underneath it.
@MainActor @Suite(.serialized)
struct MultiFileMapCoverTests {
    @Observable
    final class Model {
        var map: MultiFileMapSelection? = MultiFileMapSelection(entries: [])
        var selection: UUID? = UUID()
        var externalOpens = 0
        var hasPendingDuplicate = false
        var isEditingNote = false
    }

    /// The modifier on an empty screen; the map itself isn't part of the decision.
    private struct Host: View {
        @Bindable var model: Model

        var body: some View {
            Color.clear.modifier(MultiFileMapCloser(
                map: $model.map, selection: model.selection, externalOpens: model.externalOpens,
                hasPendingDuplicate: model.hasPendingDuplicate, isEditingNote: model.isEditingNote
            ))
        }
    }

    /// Shows the host, applies `changes` one after another, and says whether the map is still open
    /// after each.
    private func staysOpen(after changes: ((Model) -> Void)...) async throws -> [Bool] {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let model = Model()
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: Host(model: model))
        window.isHidden = false
        defer { window.isHidden = true }
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        var results: [Bool] = []
        for change in changes {
            change(model)
            for _ in 0 ..< 20 where model.map != nil {
                try await Task.sleep(for: .milliseconds(50))
            }
            results.append(model.map != nil)
        }
        return results
    }

    @Test func staysOpenWhenNothingArrives() async throws {
        #expect(try await staysOpen(after: { _ in }) == [true])
    }

    /// A Spotlight tap on the file that is already selected beside the list changes no selection.
    @Test func closesWhenTheSelectedFileIsOpenedFromOutside() async throws {
        #expect(try await staysOpen(after: { $0.externalOpens += 1 }) == [false])
    }

    @Test func closesWhenAnotherFileIsSelected() async throws {
        #expect(try await staysOpen(after: { $0.selection = UUID() }) == [false])
    }

    @Test func closesForADuplicateQuestion() async throws {
        #expect(try await staysOpen(after: { $0.hasPendingDuplicate = true }) == [false])
    }

    /// Closing the map closes the note editor on top of it, and its unsaved text with it.
    @Test func waitsForAnOpenNoteBeforeADuplicateQuestion() async throws {
        let results = try await staysOpen(
            after: { $0.isEditingNote = true },
            { $0.hasPendingDuplicate = true },
            { $0.isEditingNote = false }
        )
        #expect(results == [true, true, false])
    }
}
