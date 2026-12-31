import SwiftUI

struct RootView: View {
    /// Absent in the smoke test, which must touch no folder.
    let library: LibraryModel?

    var body: some View {
        Group {
            if let library {
                LibraryView(model: library)
            } else {
                Color.clear
            }
        }
        .frame(minWidth: 640, minHeight: 400)
    }
}
