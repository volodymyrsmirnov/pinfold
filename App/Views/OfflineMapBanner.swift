import SwiftUI

/// A small notice shown over the map while offline: tiles may be missing, pins and routes
/// still work.
struct OfflineMapBanner: View {
    var body: some View {
        MapBanner(
            text: String(
                localized: "Offline: map tiles may not load without a connection. Pins and routes still work."
            ),
            systemImage: "wifi.slash"
        )
    }
}

/// A problem with what the map shows, e.g. a file that couldn't be opened.
struct MapNoticeBanner: View {
    let text: String

    var body: some View {
        MapBanner(text: text, systemImage: "exclamationmark.triangle")
    }
}

/// The look shared by the notices floating over a map.
private struct MapBanner: View {
    let text: String
    let systemImage: String

    var body: some View {
        Label {
            Text(text)
                .font(.footnote)
        } icon: {
            Image(systemName: systemImage)
        }
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal)
        .accessibilityElement(children: .combine)
    }
}
