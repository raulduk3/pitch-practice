import AVFoundation

public enum SineBuffer {
    public static func make(hz: Double, duration: Double, sampleRate: Double = 44_100) -> AVAudioPCMBuffer? {
        let frames = AVAudioFrameCount((duration * sampleRate).rounded())
        guard
            let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
            let samples = buffer.floatChannelData?[0]
        else { return nil }
        buffer.frameLength = frames
        for frame in 0..<Int(frames) {
            samples[frame] = Float(sin(2 * Double.pi * hz * Double(frame) / sampleRate))
        }
        return buffer
    }
}
