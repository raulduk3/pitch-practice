import SwiftUI

struct RootView: View {
    /// Absent in the smoke test, which must touch no folder.
    let library: LibraryModel?
    @State private var practice: PracticeModel?

    var body: some View {
        Group {
            if let practice {
                PracticeView(model: practice) { self.practice = nil }
            } else if let library {
                LibraryView(model: library) { song in
                    practice = PracticeModel(song: song, dependencies: .system(library: library.library))
                }
            } else {
                Color.clear
            }
        }
        .frame(minWidth: 640, minHeight: 560)
    }
}
