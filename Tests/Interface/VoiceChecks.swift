import Foundation
@testable import Dashboard
@testable import Instrument

extension InterfaceChecks {
    func testVoice() throws {
        let ring = AudioCaptureRing()
        let frames = (0..<9_600).map { Float($0) }
        frames.withUnsafeBufferPointer {
            ring.remember($0.baseAddress!, count: 6_000)
            ring.remember($0.baseAddress!.advanced(by: 6_000), count: 3_600)
        }
        var replay = [Float](repeating: 0, count: 8_000)
        try require(ring.read(into: &replay, limit: 8_000) == 8_000 &&
                    replay.elementsEqual(frames.suffix(8_000)), "Pre-roll reordered or lost samples")

        var transcript = VoiceTranscript()
        let original = "好，請 幫 我 把 agy acp 的 state_5.sqlite 保 留 。"
        try require(transcript.accept(original, confidence: 0.8, final: false) &&
                    transcript.text == "好，请帮我把 agy acp 的 state_5.sqlite 保留。",
                    "Simplified Chinese, English or identifier boundaries")
        try require(!transcript.accept("", confidence: 0, final: false) &&
                    !transcript.accept("好", confidence: 0, final: false) &&
                    transcript.text.hasSuffix("保留。"), "A transient partial erased the draft")
        try require(TranscriptSanitizer.clean("启动 agy acp ， 等 待 。") == "启动 agy acp，等待。" &&
                    TranscriptSanitizer.clean("嗯。").isEmpty &&
                    TranscriptSanitizer.clean("谢谢观看！").isEmpty &&
                    TranscriptSanitizer.clean("对，先不发。") == "对，先不发。", "Speech filler filter")
        let correction = "是十四，不，十六。保留上面，下面不要。"
        transcript.accept(correction, confidence: 0.85, final: true)
        try require(transcript.text == correction && !transcript.needsAudio,
                    "An intentional contrast or correction was dropped")

        var meter = VoiceMeter()
        for _ in 0..<1_919 { meter.push(0.12) }
        try require(meter.shortSilence && meter.voiced == 5, "Speech window must cover 20 ms")
        meter.push(0.12)
        try require(meter.heardSpeech && meter.level > 0.5, "Speech threshold or live energy")
        for _ in 0..<2_560 { meter.push(0) }
        try require(meter.quiet == 8 && meter.level < 0.1, "Tail silence detection")

        for rate in [16_000, 44_100, 48_000] {
            let sound = try recording(rate: rate, level: 0.15)
            let textOnly = try sound.draft(transcript)
            try require(textOnly?.text == correction && textOnly?.wav == nil, "High confidence sent audio")
            var unsure = VoiceTranscript()
            unsure.accept("需要核对", confidence: 0.4, final: true)
            guard let wave = try sound.draft(unsure)?.wav else { throw Problem("Low confidence lost audio") }
            func read(_ index: Int) -> Int {
                Int(wave.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: index, as: UInt32.self) })
            }
            try require(wave.prefix(4) == Data("RIFF".utf8) && wave[8..<16] == Data("WAVEfmt ".utf8) &&
                        read(4) == wave.count - 8 && read(24) == 16_000 && read(28) == 32_000 &&
                        read(40) == wave.count - 44 && abs(read(40) - 16_000) < 300,
                        "16 kHz mono WAV failed at \(rate) Hz")
        }
        let silent = try recording(rate: 48_000, level: 0).draft(VoiceTranscript())
        try require(silent == nil, "Silence should not trigger a model request")
        print("PASS Voice · pre-roll, level, silence, sample rates, speech cleanup and WAV fallback")
    }

    private func recording(rate: Int, level: Double) throws -> VoiceSamples {
        let stream = AudioCaptureRing(capacity: 64_000)
        let converter = try VoiceResampler(rate: Double(rate))
        let recording = VoiceSamples()
        let frequency = 2 * Double.pi * 440 / Double(rate)
        let input = (0..<(rate / 2)).map { Float(level * sin(Double($0) * frequency)) }
        try require(stream.write(input, count: input.count), "Audio input overflow")
        try converter.drain(stream) { try recording.append($0) }
        return recording
    }
}
