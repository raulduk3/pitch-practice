import SwiftUI

struct RootView: View {
    static let minimumSize = CGSize(width: 640, height: 560)

    /// Absent in the smoke test, which must touch no folder.
    let library: LibraryModel?
    @State private var practice: PracticeModel?
    @State private var takes: TakesModel?

    var body: some View {
        Group {
            if let practice {
                PracticeView(model: practice) { self.practice = nil }
            } else if let takes {
                TakesView(model: takes) { self.takes = nil }
            } else if let library {
                LibraryView(model: library, takes: { song in
                    takes = TakesModel(song: song, dependencies: .system(library: library.library, song: song))
                }) { song in
                    practice = PracticeModel(song: song, dependencies: .system(library: library.library))
                }
            } else {
                Color.clear
            }
        }
        .frame(minWidth: Self.minimumSize.width, minHeight: Self.minimumSize.height)
    }
}
