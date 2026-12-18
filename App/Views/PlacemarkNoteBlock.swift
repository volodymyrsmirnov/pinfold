import PinfoldCore
import SwiftUI

/// The "My Notes" block on the placemark page: shows the saved note (or an add button) and
/// presents `NoteEditorSheet`. Saving reloads the catalogue so cross-file search sees it.
struct PlacemarkNoteBlock: View {
    let placemark: KMLPlacemark
    let annotations: PlacemarkAnnotations
    let catalog: Catalog?

    @State private var editing = false
    @Environment(\.isEditingNote) private var isEditingNote

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("My Notes")
                .font(.subheadline.bold())
            if let note = annotations.note(for: placemark) {
                Text(note.text)
                    .font(.body)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if annotations.canEdit {
                Button(hasNote ? "Edit Note" : "Add Note", systemImage: "square.and.pencil") {
                    editing = true
                }
                .buttonStyle(.bordered)
            } else {
                Text("Notes can't be edited right now: this file is read-only or still syncing.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal)
        .onChange(of: editing) { isEditingNote.wrappedValue = editing }
        .sheet(isPresented: $editing) {
            NoteEditorSheet(
                title: "My Notes",
                initialText: annotations.note(for: placemark)?.text ?? "",
                onSave: save
            )
        }
    }

    private var hasNote: Bool {
        annotations.note(for: placemark) != nil
    }

    private func save(_ text: String) -> Bool {
        guard annotations.setNote(text, for: placemark) else { return false }
        if let catalog {
            Task { await catalog.reload() }
        }
        return true
    }
}
