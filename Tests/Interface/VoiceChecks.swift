import AVFoundation
import Foundation
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

extension InterfaceChecks {
    func testVoice() throws {
        let ring = AudioCaptureRing()
        let frames = (0..<9_600).map { Float($0) }
        var replay = [Float](repeating: 0, count: 8_000)
        try require(ring.write(frames, count: 6_000) && ring.read(into: &replay, limit: 1_600) == 1_600,
                    "Audio input lost samples")
        let wrapped = frames.withUnsafeBufferPointer {
            ring.write($0.baseAddress!.advanced(by: 6_000), count: 3_600)
        }
        try require(wrapped && ring.read(into: &replay, limit: 8_000) == 8_000 &&
                    replay.elementsEqual(frames.suffix(8_000)), "Ring reordered samples")

        let original = "好，請 幫 我 把 agy acp 的 state_5.sqlite 保 留 。"
        try require(TranscriptSanitizer.clean(original) == "好，请帮我把 agy acp 的 state_5.sqlite 保留。" &&
                    TranscriptSanitizer.clean("嗯。").isEmpty && TranscriptSanitizer.clean("谢谢观看！").isEmpty &&
                    TranscriptSanitizer.clean("对，先不发。") == "对，先不发。", "Offline speech cleanup")
        var meter = VoiceMeter()
        for _ in 0..<1_920 { meter.push(0.12) }
        try require(meter.heardSpeech && meter.level > 0.5, "Speech threshold or live energy")
        for _ in 0..<2_560 { meter.push(0) }
        try require(meter.quiet == 8 && meter.level < 0.1, "Tail silence detection")

        for rate in [16_000, 44_100, 48_000] {
            let sound = try recording(rate: rate, level: 0.15)
            guard let clip = try sound.draft() else { throw Problem("缺少原音。") }
            try require(clip.format == .m4a && clip.data[4..<8] == Data("ftyp".utf8) && clip.data.count < 9_000,
                        "AAC encoder unavailable at \(rate) Hz, received \(clip.format) / \(clip.data.count) bytes")
            try require(abs(clip.duration - 0.5) < 0.01, "Duration must be measured before AAC padding")
            try decode(clip)
        }
        let trimmed = try recording(rate: 16_000, level: 0.10, padding: 0.6).draft()
        guard let trimmed else { throw Problem("静音裁切误删了人声。") }
        try require(abs(trimmed.duration - 1.7) < 0.01 && abs(trimmed.trimmedStart - 0.44) < 0.02 &&
                    abs(trimmed.trimmedEnd - 0.44) < 0.02, "Incorrect trim or original duration")
        try decode(trimmed)
        let mixed = try recording(rate: 16_000, level: 0.10, padding: 0.6, softEdges: 0.5).draft()
        guard let mixed else { throw Problem("轻声录音丢失。") }
        try require(abs(mixed.trimmedStart - 0.44) < 0.02 && abs(mixed.trimmedEnd - 0.44) < 0.02 &&
                    abs(mixed.duration - 2.7) < 0.01, "正常音量前后的轻声内容被当成静音裁掉了")
        try decode(mixed)
        let long = try recording(rate: 16_000, level: 0.15, seconds: 4.2).draft()
        guard let long, long.format == .m4a else { throw Problem("未收到 4.2 秒 M4A。") }
        try require(abs(long.duration - 4.2) < 0.01 && long.data.count < 28_000, "Long audio payload regression")
        try decode(long)
        print("PASS M4A · 4.2s · \(long.data.count) bytes vs 134444 bytes PCM WAV")
        let wave = try VoiceEncoder.wave(bytes: 16_000) { try $0(Data(count: 16_000)) }
        try require(wave.prefix(4) == Data("RIFF".utf8) && wave.count == 16_044, "WAV fallback")
        try decode(VoiceAudio(data: wave, format: .wav, duration: 0.5))
        let quiet = try recording(rate: 16_000, level: 0.002).draft()
        try require(quiet?.format == .m4a && quiet?.trimmedStart == 0 && quiet?.trimmedEnd == 0,
                    "Quiet audio must go to both sessions untrimmed")
        let silent = try recording(rate: 48_000, level: 0).draft()
        try require(silent == nil, "Silence should not trigger a model request")
        print("PASS Voice · ring, 16/44.1/48 kHz, AAC-LC mono, duration, soft speech and silence trimming, offline text and WAV fallback")
    }

    private func decode(_ clip: VoiceAudio) throws {
        let file = try VoiceFile(clip.format)
        defer { file.remove() }
        try clip.data.write(to: file.url)
        let input = try AVAudioFile(forReading: file.url)
        let format = input.fileFormat
        try require(format.sampleRate == 16_000 && format.channelCount == 1, "Incorrect microphone format")
        if clip.format == .m4a {
            try require(format.streamDescription.pointee.mFormatID == kAudioFormatMPEG4AAC, "Not AAC-LC")
        }
        let buffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: AVAudioFrameCount((clip.duration + 1) * 16_000))!
        try input.read(into: buffer)
        let expected = clip.duration - clip.trimmedStart - clip.trimmedEnd
        try require(abs(Double(buffer.frameLength) / format.sampleRate - expected) < 0.08, "Encoded duration mismatch")
    }

    func recording(rate: Int, level: Double, padding: Double = 0, seconds: Double = 0.5,
                   softEdges: Double = 0) throws -> VoiceSamples {
        let count = Int(Double(rate) * seconds)
        let stream = AudioCaptureRing(capacity: max(64_000, count))
        let converter = try VoiceResampler(rate: Double(rate))
        let recording = VoiceSamples()
        let frequency = 2 * Double.pi * 440 / Double(rate)
        let silence = [Float](repeating: 0, count: Int(Double(rate) * padding))
        let soft = (0..<Int(Double(rate) * softEdges)).map { Float(0.002 * sin(Double($0) * frequency)) }
        let normal = (0..<count).map { Float(level * sin(Double($0) * frequency)) }
        let input = silence + soft + normal + soft + silence
        try require(stream.write(input, count: input.count), "Audio input overflow")
        try converter.drain(stream) { try recording.append($0) }
        return recording
    }
}
