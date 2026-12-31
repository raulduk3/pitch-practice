import PitchCore
import SwiftUI

extension View {
    /// A drag to the right goes back in the song, and a drag to the left goes forward: the notes follow the pointer.
    func movesSongByDrag(_ model: PracticeModel) -> some View {
        modifier(NoteDisplayDrag(model: model))
    }
}

struct NoteDisplayDrag: ViewModifier {
    let model: PracticeModel
    @State private var width = 0.0
    /// The place at the start of the drag.
    @GestureState private var origin: Double?

    static func time(from origin: Double, translation: Double, width: Double) -> Double {
        let plot = max(width - NoteDisplayDrawing.labelWidth, 1)
        return origin - translation * NoteDisplayDrawing.rules.secondsVisible / plot
    }

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
            .gesture(
                DragGesture(minimumDistance: 3)
                    .updating($origin) { _, origin, _ in origin = origin ?? model.heardTime }
                    .onChanged { value in
                        guard let origin else { return }
                        model.drag(to: Self.time(from: origin, translation: value.translation.width, width: width))
                    }
                    .onEnded { _ in model.endDrag() }
            )
            // A gesture that the system cancels has no end.
            .onChange(of: origin == nil) { _, isOver in
                if isOver { model.endDrag() }
            }
    }
}
