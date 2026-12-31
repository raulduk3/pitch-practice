import PitchCore
import SwiftUI

/// The full song with its phrases, the marked section and the current place. A click or a drag moves in the song.
struct SongBar: View {
    let model: PracticeModel
    @State private var width = 0.0
    @GestureState private var isDragging = false

    static let height = 28.0
    /// The song time of one step of the accessibility element.
    static let stepSeconds = 5.0

    var body: some View {
        SongBarCanvas(content: SongBarContent(
            duration: model.duration,
            phrases: model.phrases,
            marks: model.sectionLoop.marks,
            place: model.dragTime ?? model.songTime
        ))
        .frame(height: Self.height)
        .contentShape(Rectangle())
        .onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($isDragging) { _, isDragging, _ in isDragging = true }
                .onChanged { value in
                    model.drag(to: SongBarGeometry(width: width, duration: model.duration).time(x: value.location.x))
                }
                .onEnded { _ in model.endDrag() }
        )
        // A gesture that the system cancels has no end.
        .onChange(of: isDragging) { _, isDragging in
            if !isDragging { model.endDrag() }
        }
        .help("Click or drag to go to a place in the song. The left and right arrow keys go to the previous and the next phrase.")
        .accessibilityElement()
        .accessibilityLabel("Place in the song")
        .accessibilityValue(Self.spoken(model.dragTime ?? model.songTime, of: model.duration))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: model.move(to: model.heardTime + Self.stepSeconds)
            case .decrement: model.move(to: model.heardTime - Self.stepSeconds)
            @unknown default: break
            }
        }
    }

    static func spoken(_ time: Double, of duration: Double) -> String {
        "\(PracticeText.time(time)) of \(PracticeText.time(duration))"
    }
}

struct SongBarContent {
    var duration: Double
    var phrases: [Phrase] = []
    var marks = SectionMarks()
    /// The song time of the current place.
    var place = 0.0
}

struct SongBarGeometry {
    /// The mark of the place is wider than its line, so the song starts and ends inside the bar.
    static let inset = 6.0

    var width: Double
    var duration: Double

    private var length: Double { max(width - 2 * Self.inset, 1) }

    func x(time: Double) -> Double {
        guard duration > 0 else { return Self.inset }
        return Self.inset + min(max(time / duration, 0), 1) * length
    }

    func time(x: Double) -> Double {
        min(max((x - Self.inset) / length, 0), 1) * duration
    }

    /// One mark for each phrase. In a long song a stop is narrower than one point, so each mark ends one point before the next one.
    func marks(of phrases: [Phrase]) -> [ClosedRange<Double>] {
        phrases.indices.map { index in
            let start = x(time: phrases[index].start)
            var end = x(time: phrases[index].end)
            if index + 1 < phrases.count { end = min(end, x(time: phrases[index + 1].start) - 1) }
            return start...max(end, start + 1)
        }
    }
}

struct SongBarCanvas: View {
    let content: SongBarContent
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Canvas { context, size in
            draw(in: context, size: size, palette: NoteDisplayPalette(colorScheme))
        }
    }

    private func draw(in context: GraphicsContext, size: CGSize, palette: NoteDisplayPalette) {
        let geometry = SongBarGeometry(width: size.width, duration: content.duration)
        let track = CGRect(x: 0, y: 6, width: size.width, height: size.height - 12)
        let shape = Path(roundedRect: track, cornerRadius: 4)
        context.fill(shape, with: .color(palette.sharpRow))
        context.stroke(shape, with: .color(palette.octaveLine), lineWidth: 1)

        if let start = content.marks.start, let end = content.marks.end, end > start {
            let (left, right) = (geometry.x(time: start), geometry.x(time: end))
            let band = CGRect(x: left, y: track.minY, width: right - left, height: track.height)
            context.fill(Path(band), with: .color(palette.text.opacity(content.marks.isRepeating ? 0.3 : 0.15)))
        }
        var phrases = Path()
        for mark in geometry.marks(of: content.phrases) {
            phrases.addRect(CGRect(x: mark.lowerBound, y: track.midY - 4, width: mark.upperBound - mark.lowerBound, height: 8))
        }
        context.fill(phrases, with: .color(palette.bar))
        for time in [content.marks.start, content.marks.end].compactMap({ $0 }) {
            let line = CGRect(x: geometry.x(time: time) - 0.75, y: track.minY, width: 1.5, height: track.height)
            context.fill(Path(line), with: .color(palette.text))
        }

        let x = geometry.x(time: content.place)
        context.fill(Path(CGRect(x: x - 2.5, y: 0, width: 5, height: size.height)), with: .color(palette.background))
        context.fill(Path(CGRect(x: x - 1, y: 0, width: 2, height: size.height)), with: .color(palette.text))
        var cap = Path()
        cap.move(to: CGPoint(x: x - 6, y: 0))
        cap.addLine(to: CGPoint(x: x + 6, y: 0))
        cap.addLine(to: CGPoint(x: x, y: 8))
        cap.closeSubpath()
        context.fill(cap, with: .color(palette.text))
    }
}
