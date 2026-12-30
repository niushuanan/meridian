import AudioToolbox
import Foundation
import WorkbenchCore

// Core Audio needs a seekable destination to finish the M4A packet table.
struct VoiceFile {
    static var temporary: URL {
        ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory
    }
    let directory: URL
    let url: URL

    init(_ format: VoiceAudio.Format) throws {
        directory = Self.temporary.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        url = directory.appending(path: format == .m4a ? "voice.m4a" : "voice.wav")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
    }

    func remove() { try? FileManager.default.removeItem(at: directory) }
}

enum VoiceEncoder {
    private static func checked(_ status: OSStatus) throws {
        if status != noErr { throw VoiceError.audio(status) }
    }

    static func m4a(duration: Double, read: (_ write: (Data) throws -> Void) throws -> Void) throws -> Data {
        let temporary = try VoiceFile(.m4a)
        defer { temporary.remove() }
        var format = AudioStreamBasicDescription()
        format.mSampleRate = 16_000
        format.mChannelsPerFrame = 1
        format.mFormatID = kAudioFormatMPEG4AAC
        format.mFormatFlags = UInt32(MPEG4ObjectID.AAC_LC.rawValue)
        var size = UInt32(MemoryLayout.size(ofValue: format))
        try checked(AudioFormatGetProperty(kAudioFormatProperty_FormatInfo, 0, nil, &size, &format))
        var output: ExtAudioFileRef?
        try checked(ExtAudioFileCreateWithURL(temporary.url as CFURL, kAudioFileM4AType, &format, nil,
                                               AudioFileFlags.eraseFile.rawValue, &output))
        guard let file = output else { throw VoiceError.conversion }
        defer { if output != nil { ExtAudioFileDispose(file) } }
        // An unbounded recording reserves 24 KB up front. The trimmed frame count is already known.
        var audioFile: AudioFileID?
        var pointerSize = UInt32(MemoryLayout.size(ofValue: audioFile))
        try checked(ExtAudioFileGetProperty(file, kExtAudioFileProperty_AudioFile, &pointerSize, &audioFile))
        guard let audioFile else { throw VoiceError.conversion }
        var seconds = duration
        try checked(AudioFileSetProperty(audioFile, kAudioFilePropertyReserveDuration,
                                         UInt32(MemoryLayout.size(ofValue: seconds)), &seconds))
        var client = AudioStreamBasicDescription(mSampleRate: 16_000, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, mBytesPerPacket: 2,
            mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
        try checked(ExtAudioFileSetProperty(file, kExtAudioFileProperty_ClientDataFormat, size, &client))
        var converter: AudioConverterRef?
        size = UInt32(MemoryLayout.size(ofValue: converter))
        try checked(ExtAudioFileGetProperty(file, kExtAudioFileProperty_AudioConverter, &size, &converter))
        guard let converter else { throw VoiceError.conversion }
        var bitrate: UInt32 = 32_000
        try checked(AudioConverterSetProperty(converter, kAudioConverterEncodeBitRate,
                                               UInt32(MemoryLayout.size(ofValue: bitrate)), &bitrate))
        // Notify ExtAudioFile after configuring its converter.
        var config: UnsafeRawPointer?
        try checked(ExtAudioFileSetProperty(file, kExtAudioFileProperty_ConverterConfig,
                                             UInt32(MemoryLayout.size(ofValue: config)), &config))
        try read { data in
            try data.withUnsafeBytes { bytes in
                let buffer = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(bytes.count),
                                         mData: UnsafeMutableRawPointer(mutating: bytes.baseAddress))
                var list = AudioBufferList(mNumberBuffers: 1, mBuffers: buffer)
                try checked(ExtAudioFileWrite(file, UInt32(bytes.count / 2), &list))
            }
        }
        output = nil
        try checked(ExtAudioFileDispose(file))
        return try Data(contentsOf: temporary.url)
    }

    static func wave(bytes: Int, read: (_ write: (Data) throws -> Void) throws -> Void) throws -> Data {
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
        try read { output.append($0) }
        return output
    }
}
