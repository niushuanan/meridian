import AVFoundation
import Foundation
import WorkbenchCore

// AUHAL must run at the input device's sample rate. Conversion and allocation stay off its callback.
final class VoiceResampler {
    private let source: AVAudioPCMBuffer
    private let converter: AVAudioConverter
    private let capacity: AVAudioFrameCount
    let format: AVAudioFormat

    init(rate: Double) throws {
        guard let hardware = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let mono = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: hardware, frameCapacity: 4096),
              let conversion = AVAudioConverter(from: hardware, to: mono) else { throw VoiceError.conversion }
        format = mono
        source = buffer
        converter = conversion
        converter.primeMethod = .none
        capacity = AVAudioFrameCount(ceil(4096 * mono.sampleRate / rate)) + 64
    }

    func drain(_ ring: AudioCaptureRing, receive: (AVAudioPCMBuffer) throws -> Void) throws {
        while true {
            let count = ring.read(into: source.floatChannelData![0], limit: Int(source.frameCapacity))
            guard count > 0 else { return }
            source.frameLength = AVAudioFrameCount(count)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else {
                throw VoiceError.conversion
            }
            var supplied = false
            var issue: NSError?
            let status = converter.convert(to: buffer, error: &issue) { [source] _, status in
                guard !supplied else {
                    status.pointee = .noDataNow
                    return nil
                }
                supplied = true
                status.pointee = .haveData
                return source
            }
            if status == .error { throw issue ?? VoiceError.conversion }
            if buffer.frameLength > 0 { try receive(buffer) }
        }
    }
}

// Window boundaries follow samples, independent of the sound card's buffer size and display cadence.
struct VoiceMeter {
    private var squareSum: Float = 0
    private var window = 0
    private var voiced = 0
    private(set) var leading = 0
    private(set) var quiet = 0
    private(set) var frames = 0
    private(set) var level = 0.0

    mutating func push(_ sample: Float) {
        squareSum += sample * sample
        window += 1
        guard window == 320 else { return }
        let rms = Double(sqrt(squareSum / 320))
        if rms > 0.006 { voiced += 1 }
        // Only near-silence counts toward trimming. Soft words can be below the prewarm threshold.
        if rms < 0.001 {
            if leading == frames { leading += 1 }
            quiet += 1
        } else {
            quiet = 0
        }
        let peak = pow(min(1, max(0, rms - 0.004) * 8), 2.0 / 3)
        level += (peak - level) * (peak > level ? 0.8 : 0.28)
        frames += 1
        squareSum = 0
        window = 0
    }

    var heardSpeech: Bool { voiced >= 6 }
}

final class VoiceSamples {
    private var memory = Data()
    private var spill: FileHandle?
    private var bytes = 0
    private var hasSignal = false
    private(set) var meter = VoiceMeter()

    func append(_ buffer: AVAudioPCMBuffer) throws {
        let samples = buffer.floatChannelData![0]
        let count = Int(buffer.frameLength)
        var chunk = Data(count: count * 2)
        chunk.withUnsafeMutableBytes { raw in
            let pcm = raw.bindMemory(to: Int16.self)
            for i in 0..<count {
                let value = max(-1, min(1, samples[i]))
                meter.push(value)
                pcm[i] = Int16(value * 32767).littleEndian
                if !hasSignal && pcm[i] != 0 { hasSignal = true }
            }
        }
        bytes += chunk.count
        if bytes > 1_920_000, spill == nil {
            // Long dictation uses a private, immediately unlinked file. No recording survives the process.
            var pattern = VoiceFile.temporary.appending(path: "voice.XXXXXX").path.utf8CString
            let stream = try pattern.withUnsafeMutableBufferPointer { path in
                let descriptor = mkstemp(path.baseAddress!)
                guard descriptor >= 0 else { throw CocoaError(.fileWriteUnknown) }
                let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
                guard unlink(path.baseAddress!) == 0 else { throw CocoaError(.fileWriteNoPermission) }
                return handle
            }
            try stream.write(contentsOf: memory)
            memory = Data()
            spill = stream
        }
        if let spill {
            try spill.write(contentsOf: chunk)
        } else {
            memory.append(chunk)
        }
    }

    var duration: Double { Double(bytes) / 32_000 }

    func draft() throws -> VoiceAudio? {
        guard meter.frames > 0 else { throw VoiceError.input }
        guard hasSignal else { return nil }
        // Quiet speech still goes online. Only trim when a speech boundary is clear, keeping 160 ms on each side.
        let hasBoundary = meter.leading < meter.frames
        let start = hasBoundary && meter.leading > 15 ? (meter.leading - 8) * 640 : 0
        let end = hasBoundary && meter.quiet > 15 ? (meter.quiet - 8) * 640 : 0
        let length = bytes - start - end
        func read(_ write: (Data) throws -> Void) throws {
            if let spill {
                try spill.seek(toOffset: UInt64(start))
                var remaining = length
                while remaining > 0 {
                    guard let chunk = try spill.read(upToCount: min(64_000, remaining)), !chunk.isEmpty else {
                        throw VoiceError.input
                    }
                    try write(chunk)
                    remaining -= chunk.count
                }
            } else {
                try write(memory[start..<(bytes - end)])
            }
        }
        let data: Data, format: VoiceAudio.Format
        do {
            data = try VoiceEncoder.m4a(duration: Double(length) / 32_000, read: read)
            format = .m4a
        } catch {
            data = try VoiceEncoder.wave(bytes: length, read: read)
            format = .wav
        }
        return VoiceAudio(data: data, format: format, duration: duration,
                          trimmedStart: Double(start) / 32_000, trimmedEnd: Double(end) / 32_000)
    }
}
