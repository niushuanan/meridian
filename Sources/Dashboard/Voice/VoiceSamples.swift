import AVFoundation
import Foundation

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

struct VoiceDraft: Sendable {
    let text: String
    let wav: Data?
}

// Window boundaries follow samples, independent of the sound card's buffer size and display cadence.
struct VoiceMeter {
    private var squareSum: Float = 0
    private var window = 0
    private(set) var voiced = 0
    private(set) var quiet = 0
    private(set) var frames = 0
    private(set) var level = 0.0

    mutating func push(_ sample: Float) {
        squareSum += sample * sample
        window += 1
        guard window == 320 else { return }
        let rms = Double(sqrt(squareSum / 320))
        if rms > 0.006 {
            voiced += 1
            quiet = 0
        } else {
            quiet += 1
        }
        let peak = pow(min(1, max(0, rms - 0.004) * 8), 0.65)
        level += (peak - level) * (peak > level ? 0.8 : 0.28)
        frames += 1
        squareSum = 0
        window = 0
    }

    var heardSpeech: Bool { voiced >= 6 }
    var shortSilence: Bool { frames < 75 && !heardSpeech }
}

final class VoiceSamples {
    private var memory = Data()
    private var spill: FileHandle?
    private var bytes = 0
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
            }
        }
        bytes += chunk.count
        if bytes > 1_920_000, spill == nil {
            // Long dictation uses a private, immediately unlinked file. No recording survives the process.
            let temporary = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0) }
                ?? FileManager.default.temporaryDirectory
            var pattern = temporary.appending(path: "voice.XXXXXX").path.utf8CString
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

    func draft(_ transcript: VoiceTranscript) throws -> VoiceDraft? {
        guard meter.frames > 0 else { throw VoiceError.input }
        guard !meter.shortSilence, meter.voiced > 0 else { return nil }
        return VoiceDraft(text: transcript.text, wav: transcript.needsAudio ? try wave() : nil)
    }

    private func wave() throws -> Data {
        var output = Data(capacity: bytes + 44)
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { output.append(contentsOf: $0) }
        }
        output.append(contentsOf: "RIFF".utf8)
        append(UInt32(bytes + 36))
        output.append(contentsOf: "WAVEfmt ".utf8)
        append(UInt32(16))
        append(UInt16(1))
        append(UInt16(1))
        append(UInt32(16_000))
        append(UInt32(32_000))
        append(UInt16(2))
        append(UInt16(16))
        output.append(contentsOf: "data".utf8)
        append(UInt32(bytes))
        if let spill {
            try spill.seek(toOffset: 0)
            while let part = try spill.read(upToCount: 64_000), !part.isEmpty { output.append(part) }
        } else {
            output.append(memory)
        }
        return output
    }
}
