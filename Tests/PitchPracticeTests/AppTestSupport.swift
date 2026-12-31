import AppKit
import AVFoundation
import Foundation
import SwiftUI
import Testing
import PitchAudio
import PitchCore
@testable import PitchPractice

/// A microphone that gives the pieces which a test sends. It opens no device.
final class SentMicrophone: MicrophoneSource, @unchecked Sendable {
    let latency = 0.0
    private var handler: (@Sendable (MicrophoneBuffer) -> Void)?

    func attach(to engine: AVAudioEngine) -> AVAudioNode {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
        let node = AVAudioSourceNode(format: format) { isSilence, _, _, _ in
            isSilence.pointee = true
            return noErr
        }
        engine.attach(node)
        return node
    }

    func startCapture(_ handler: @escaping @Sendable (MicrophoneBuffer) -> Void) {
        self.handler = handler
    }

    func stopCapture() {
        handler = nil
    }

    func send(_ buffer: MicrophoneBuffer) {
        handler?(buffer)
    }
}

func sine(_ hz: Double, seconds: Double, sampleRate: Double, amplitude: Double = 0.5) -> [Float] {
    (0..<Int(seconds * sampleRate)).map { Float(amplitude * sin(2 * Double.pi * hz * Double($0) / sampleRate)) }
}

/// A song of one tone of 220 Hz, which is one note.
func toneMaterial(seconds: Double = 2) -> PracticeMaterial {
    let voice = sine(220, seconds: seconds, sampleRate: 44_100)
    let audio = StereoAudio(left: voice, right: voice)
    return PracticeMaterial(
        audio: SongAudio(original: audio, accompaniment: audio),
        analysis: LeadNotes.analysis(of: voice, sampleRate: 44_100)
    )
}

/// Renders blocks of 0.1 s and gives the microphone a tone for each block, as a device does. `from` is the number of the first block.
@MainActor
func sing(_ engine: PracticeEngine, microphone: SentMicrophone, hz: Double, blocks: Range<Int>) throws {
    for block in blocks {
        _ = try engine.render(frameCount: 4410)
        let samples = (0..<4800).map { Float(0.5 * sin(2 * Double.pi * hz * Double(block * 4800 + $0) / 48_000)) }
        microphone.send(MicrophoneBuffer(samples: samples, sampleRate: 48_000, time: Double(block) / 10))
    }
}

/// An image of a view from fixed data, with no window. With `PITCH_DISPLAY_IMAGE_DIR`, the image also goes into that folder.
@MainActor
func image(of view: some View, width: CGFloat, height: CGFloat? = nil, scheme: ColorScheme, name: String) throws -> NSBitmapImageRep {
    let framed = view
        .frame(width: width, height: height)
        .background(scheme == .dark ? Color(red: 0.11, green: 0.12, blue: 0.13) : Color.white)
        .environment(\.colorScheme, scheme)
    let renderer = ImageRenderer(content: framed)
    renderer.scale = 2
    let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
    if let folder = ProcessInfo.processInfo.environment["PITCH_DISPLAY_IMAGE_DIR"] {
        let url = URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(scheme == .dark ? "dark" : "light").png")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: url)
    }
    return bitmap
}

/// An image of a view that holds controls of the system, which `ImageRenderer` does not draw.
/// The view is in a hosting view that is in no window, so nothing shows on the screen.
@MainActor
func controlImage(of view: some View, width: CGFloat, height: CGFloat, scheme: ColorScheme, name: String) throws -> NSBitmapImageRep {
    let host = NSHostingView(rootView: view
        .frame(width: width, height: height)
        .background(scheme == .dark ? Color(red: 0.12, green: 0.12, blue: 0.13) : Color(red: 0.93, green: 0.93, blue: 0.93))
        .environment(\.colorScheme, scheme))
    host.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
    host.frame = CGRect(x: 0, y: 0, width: width, height: height)
    host.layoutSubtreeIfNeeded()
    let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: bitmap)
    if let folder = ProcessInfo.processInfo.environment["PITCH_DISPLAY_IMAGE_DIR"] {
        let url = URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(scheme == .dark ? "dark" : "light").png")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: url)
    }
    return bitmap
}

func pixel(_ bitmap: NSBitmapImageRep, x: Double, y: Double) -> [Int] {
    let color = bitmap.colorAt(x: Int(x * 2), y: Int(y * 2))?.usingColorSpace(.sRGB)
    return [color?.redComponent, color?.greenComponent, color?.blueComponent].map { Int((($0 ?? 0) * 255).rounded()) }
}
