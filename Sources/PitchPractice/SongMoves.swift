import PitchCore

/// The moves in the song. They work before the start, while the song plays, in a pause and after the stop.
extension PracticeModel {
    func goToPreviousPhrase() {
        move(to: Phrase.stepBack(from: heardTime, in: phrases))
    }

    func goToNextPhrase() {
        guard let start = Phrase.stepForward(from: heardTime, in: phrases) else { return }
        move(to: start)
    }

    func togglePlayback() async {
        switch state {
        case .idle, .finished: await start()
        case .playing: pause()
        case .paused: resume()
        }
    }

    func perform(_ key: PlaybackKey) {
        switch key {
        case .playPause: Task { await togglePlayback() }
        case .previousPhrase: goToPreviousPhrase()
        case .nextPhrase: goToNextPhrase()
        }
    }
}
