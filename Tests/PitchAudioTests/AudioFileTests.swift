import AVFoundation
import Foundation
import Testing
import PitchCore
@testable import PitchAudio

@Test func wavFileKeepsBothChannels() throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let audio = StereoAudio(left: tone(440, seconds: 0.5), right: tone(220, seconds: 0.5, amplitude: 0.25))
    let url = folder.appendingPathComponent("clip.wav")
    try WAVWriter.write(audio, to: url)

    let decoded = try AudioDecoder.decode(url)
    #expect(decoded.frameCount == 22_050)
    #expect(zip(decoded.left, audio.left).allSatisfy { abs($0 - $1) < 1.0 / 16_384 })
    #expect(zip(decoded.right, audio.right).allSatisfy { abs($0 - $1) < 1.0 / 16_384 })
    #expect(try AudioDecoder.duration(of: url) == 0.5)
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["clip.wav"])
}

@Test func monoFileAt48000HzBecomesStereoAt44100HzAtTheSameTime() throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 72_000))
    buffer.frameLength = 72_000
    let samples = try #require(buffer.floatChannelData?[0])
    for frame in 0..<72_000 {
        samples[frame] = frame < 24_000 ? 0 : Float(0.5 * sin(2 * Double.pi * 440 * Double(frame - 24_000) / 48_000))
    }
    let url = folder.appendingPathComponent("mono.wav")
    let file = try AVAudioFile(forWriting: url, settings: format.settings)
    try file.write(from: buffer)
    file.close()

    let decoded = try AudioDecoder.decode(url)
    #expect(decoded.frameCount == 66_150)
    #expect(decoded.left == decoded.right)
    let onset = try #require(decoded.left.firstIndex { abs($0) > 0.05 })
    #expect(abs(onset - 22_050) < 44)
    let tail = Array(decoded.left[(66_150 - 8820)...])
    #expect(YIN().frames(in: tail).allSatisfy { $0.isVoiced && abs(Cents.between($0.hz, and: 440)) < 1 })
}

@Test func fileWithNoAudioGivesAClearError() throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("text.mp3")
    try Data("not audio".utf8).write(to: url)
    #expect(throws: AudioFileError.unreadable) { try AudioDecoder.decode(url) }
    #expect(AudioFileError.unreadable.localizedDescription == "The file is not an audio file that this Mac can read.")
}

@Test func digestIsTheSHA256OfTheContent() throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let first = folder.appendingPathComponent("a.bin")
    let second = folder.appendingPathComponent("b.bin")
    try Data("abc".utf8).write(to: first)
    try Data("abc".utf8).write(to: second)
    #expect(try FileDigest.sha256(of: first) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    #expect(try FileDigest.songID(of: first) == "ba7816bf8f01cfea414140de5dae2223")
    #expect(try FileDigest.songID(of: second) == FileDigest.songID(of: first))
}

@Test func overlappedSegmentsGiveTheInputBack() throws {
    let count = 3300
    let mix = StereoAudio(
        left: (0..<count).map { Float(0.3 * sin(Double($0) * 0.05) + 0.1) },
        right: (0..<count).map { Float(0.2 * cos(Double($0) * 0.031)) }
    )
    var inputs: [[Float]] = []
    var progress: [Double] = []
    let stems = try SegmentedSeparation.run(mix, segment: 1000, stride: 750, progress: { progress.append($0) }) { input in
        inputs.append(input)
        return input + [Float](repeating: 0, count: 2000)
    }

    #expect(inputs.count == 5)
    #expect(inputs[4][300..<1000].allSatisfy { $0 == 0 })
    #expect(progress.last == 1)
    #expect(zip(stems.vocals.left, mix.left).allSatisfy { abs($0 - $1) < 1e-5 })
    #expect(zip(stems.vocals.right, mix.right).allSatisfy { abs($0 - $1) < 1e-5 })

    let mean = zip(mix.left, mix.right).reduce(0) { $0 + ($1.0 + $1.1) / 2 } / Float(count)
    #expect(stems.accompaniment.left.allSatisfy { abs($0 - mean) < 1e-5 })
}

@Test func songAudioIsTheTwoSavedTracks() throws {
    let root = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let library = Library(root: root)
    // The folder has no original file, so the load does not read it.
    let song = Song(id: "a", title: "Scale", duration: 1, state: .ready, originalFile: "original.wav")
    try FileManager.default.createDirectory(at: library.folder(of: song.id), withIntermediateDirectories: true)
    let vocals = tone(440, seconds: 1)
    let accompaniment = tone(196, seconds: 0.5)
    try WAVWriter.write(stereo(vocals), to: library.vocals(of: song.id))
    try WAVWriter.write(stereo(accompaniment), to: library.accompaniment(of: song.id))

    let audio = try SongAudio.load(song, from: library)
    #expect(audio.duration == 1)
    #expect(zip(audio.vocals.left, vocals).allSatisfy { abs($0 - $1) < 1e-4 })
    #expect(audio.accompaniment.frameCount == 44_100)
    #expect(zip(audio.accompaniment.left, accompaniment).allSatisfy { abs($0 - $1) < 1e-4 })
}
