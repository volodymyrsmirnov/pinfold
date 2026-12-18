import SwiftUI

/// The "Rename File" alert: a field holding the current name, Cancel and Save. Each screen that
/// offers Rename owns one target; the row menus, the "⋯" menu and the menu bar only set it.
private struct RenameFileAlert: ViewModifier {
    @Binding var target: CatalogEntry?
    let rename: (CatalogEntry, String) -> Void

    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .onChange(of: target?.id) {
                if let target {
                    name = target.displayName
                }
            }
            .alert(
                "Rename File",
                isPresented: Binding(get: { target != nil }, set: {
                    if !$0 {
                        target = nil
                    }
                }),
                presenting: target
            ) { entry in
                TextField("Name", text: $name)
                Button("Cancel", role: .cancel) {}
                Button("Save") { rename(entry, name) }
                    .disabled(Catalog.normalizedName(name) == nil)
            }
    }
}

extension View {
    /// Asks for a new name for `target` and hands it to `rename`.
    func renameFileAlert(
        target: Binding<CatalogEntry?>, rename: @escaping (CatalogEntry, String) -> Void
    ) -> some View {
        modifier(RenameFileAlert(target: target, rename: rename))
    }
}
