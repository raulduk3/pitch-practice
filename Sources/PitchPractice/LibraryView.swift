import AppKit
import PitchAudio
import PitchCore
import SwiftUI

struct LibraryView: View {
    let model: LibraryModel
    var takes: (Song) -> Void = { _ in }
    var practice: (Song) -> Void = { _ in }

    var body: some View {
        VStack(spacing: 0) {
            if let error = model.folderError {
                ContentUnavailableView("The library is not available", systemImage: "exclamationmark.triangle", description: Text(error))
            } else if model.songs.isEmpty {
                ContentUnavailableView(
                    "No songs",
                    systemImage: "music.note",
                    description: Text("Put an audio file into the folder Inbox. The program prepares the song for practice.")
                )
            } else {
                List(model.songs) { song in
                    SongRow(song: song, progress: model.separationProgress[song.id], library: model, takes: { takes(song) }) { practice(song) }
                }
            }
            if !model.intakeFailures.isEmpty {
                Divider()
                IntakeFailureList(model: model)
            }
            Divider()
            LibraryFooter(model: model)
        }
        .task(id: model.songs) {
            model.reload()
            await model.keys.load(songs: model.songs)
        }
    }
}

private struct SongRow: View {
    let song: Song
    let progress: Double?
    let library: LibraryModel
    let takes: () -> Void
    let practice: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title)
                    .lineLimit(1)
                if case .failed(let reason) = song.state {
                    Text(reason)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                KeySuggestionLine(song: song, library: library)
            }
            Spacer()
            if song.state == .separating {
                ProgressView(value: progress ?? 0)
                    .frame(width: 120)
            }
            Text(SongText.state(song.state, progress: progress))
                .foregroundStyle(.secondary)
                .frame(width: 150, alignment: .trailing)
            Text(SongText.duration(song.duration))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 50, alignment: .trailing)
            Button("Takes", action: takes)
                .disabled(song.state != .ready)
            Button("Practice", action: practice)
                .disabled(song.state != .ready)
        }
        .padding(.vertical, 2)
    }
}

private struct IntakeFailureList: View {
    let model: LibraryModel

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(model.intakeFailures, id: \.file) { failure in
                    Text(SongText.intakeFailure(failure))
                        .font(.callout)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            Button("Try Again") { model.tryAgain() }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

private struct LibraryFooter: View {
    let model: LibraryModel

    var body: some View {
        HStack(spacing: 12) {
            if let text = SongText.model(model.modelState) {
                if case .downloading(let fraction) = model.modelState {
                    ProgressView(value: fraction)
                        .frame(width: 120)
                }
                Text(text)
                    .font(.callout)
                    .foregroundStyle(model.modelState.isFailure ? .red : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if model.modelState.isFailure {
                    Button("Try Again") { model.tryAgain() }
                }
            }
            Spacer()
            RangeFooterItem(advice: model.keys)
            Button("Show Inbox") {
                NSWorkspace.shared.open(model.library.inbox)
            }
            .disabled(model.folderError != nil)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

private extension ModelState {
    var isFailure: Bool {
        if case .failed = self { return true }
        return false
    }
}

enum SongText {
    static func duration(_ seconds: Double) -> String {
        guard seconds > 0 else { return "" }
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    static func state(_ state: SongState, progress: Double?) -> String {
        switch state {
        case .imported: "Waiting"
        case .separating: "Separating \(Int(((progress ?? 0) * 100).rounded())) %"
        case .analyzing: "Finding the notes"
        case .ready: "Ready"
        case .failed: "Failed"
        }
    }

    static func intakeFailure(_ failure: IntakeFailure) -> String {
        "The file \(failure.file) did not go into the library: \(failure.reason)"
    }

    static func model(_ state: ModelState) -> String? {
        switch state {
        case .idle, .ready: nil
        case .downloading(let fraction):
            "Downloading the separation model (287 MB, one time): \(Int((fraction * 100).rounded())) %"
        case .preparing: "Preparing the separation model"
        case .failed(let reason): reason
        }
    }
}
