import AudioToolbox
import CoreAudio
import Foundation
import Synchronization

enum VoiceError: LocalizedError {
    case microphone, input, conversion, audio(OSStatus)

    var errorDescription: String? {
        switch self {
        case .microphone: "请在系统设置中允许 Meridian 使用麦克风"
        case .input: "未收到麦克风声音，请检查输入设备"
        case .conversion: "无法转换麦克风音频，请切换输入设备后重试"
        case .audio(let code): "麦克风录音失败（\(code)），请检查输入设备"
        }
    }
}

// One producer owns writeIndex, one consumer owns readIndex. Publish samples only after the copy.
final class AudioCaptureRing {
    private let storage: UnsafeMutablePointer<Float>
    private let capacity: Int
    private let writeIndex = Atomic<Int>(0)
    private let readIndex = Atomic<Int>(0)

    init(capacity: Int = 8_000) {
        self.capacity = capacity
        storage = .allocate(capacity: capacity)
    }

    deinit { storage.deallocate() }

    func write(_ source: UnsafePointer<Float>, count: Int) -> Bool {
        let start = writeIndex.load(ordering: .relaxed)
        guard start - readIndex.load(ordering: .acquiring) + count <= capacity else { return false }
        let offset = start % capacity
        let first = min(capacity - offset, count)
        storage.advanced(by: offset).update(from: source, count: first)
        if count > first { storage.update(from: source.advanced(by: first), count: count - first) }
        writeIndex.store(start + count, ordering: .releasing)
        return true
    }

    func read(into target: UnsafeMutablePointer<Float>, limit: Int) -> Int {
        let start = readIndex.load(ordering: .relaxed)
        let count = min(limit, writeIndex.load(ordering: .acquiring) - start)
        guard count > 0 else { return 0 }
        let offset = start % capacity
        let first = min(capacity - offset, count)
        target.update(from: storage.advanced(by: offset), count: first)
        if count > first { target.advanced(by: first).update(from: storage, count: count - first) }
        readIndex.store(start + count, ordering: .releasing)
        return count
    }

    // On the resampling worker both ends belong to the same owner. Keep only the last 500 ms.
    func remember(_ samples: UnsafePointer<Float>, count: Int) {
        let kept = min(count, capacity)
        let start = writeIndex.load(ordering: .relaxed)
        readIndex.store(max(0, start + kept - capacity), ordering: .relaxed)
        _ = write(samples.advanced(by: count - kept), count: kept)
    }
}

private final class InputBuffer {
    let unit: AudioUnit
    let frames: Int
    let scratch: UnsafeMutablePointer<Float>
    let samples = AudioCaptureRing(capacity: 64_000)
    let failure = Atomic<OSStatus>(noErr)

    init(unit: AudioUnit, frames: Int) {
        self.unit = unit
        self.frames = frames
        scratch = .allocate(capacity: frames)
    }

    deinit { scratch.deallocate() }
}

private func renderInput(_ context: UnsafeMutableRawPointer, _ flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
                         _ time: UnsafePointer<AudioTimeStamp>, _ bus: UInt32, _ count: UInt32,
                         _ buffers: UnsafeMutablePointer<AudioBufferList>?) -> OSStatus {
    let input = Unmanaged<InputBuffer>.fromOpaque(context).takeUnretainedValue()
    var status = kAudioUnitErr_TooManyFramesToProcess
    if count <= input.frames {
        let buffer = AudioBuffer(mNumberChannels: 1, mDataByteSize: count * 4, mData: input.scratch)
        var list = AudioBufferList(mNumberBuffers: 1, mBuffers: buffer)
        status = AudioUnitRender(input.unit, flags, time, 1, count, &list)
        if status == noErr, !input.samples.write(input.scratch, count: Int(count)) {
            status = kAudioUnitErr_TooManyFramesToProcess
        }
    }
    if status != noErr { input.failure.store(status, ordering: .releasing) }
    return status
}

private func checkAudio(_ status: OSStatus) throws {
    if status != noErr { throw VoiceError.audio(status) }
}

// The recording actor owns the unit and keeps the callback's storage alive until IO stops.
final class AudioCapture {
    private let input: InputBuffer
    let rate: Double
    var samples: AudioCaptureRing { input.samples }

    init() throws {
        var description = AudioComponentDescription(componentType: kAudioUnitType_Output,
            componentSubType: kAudioUnitSubType_HALOutput, componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0, componentFlagsMask: 0)
        var instance: AudioUnit?
        guard let component = AudioComponentFindNext(nil, &description) else { throw VoiceError.input }
        try checkAudio(AudioComponentInstanceNew(component, &instance))
        guard let unit = instance else { throw VoiceError.input }

        func configure<T: BitwiseCopyable>(_ key: AudioUnitPropertyID, _ scope: AudioUnitScope,
                                          _ bus: UInt32, _ value: T) throws {
            var copy = value
            try checkAudio(AudioUnitSetProperty(unit, key, scope, bus, &copy, UInt32(MemoryLayout<T>.size)))
        }
        do {
            try configure(kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, UInt32(1))
            try configure(kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, UInt32(0))
            var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var device = AudioDeviceID(kAudioObjectUnknown)
            var size = UInt32(MemoryLayout<AudioDeviceID>.size)
            try checkAudio(AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
                                                       0, nil, &size, &device))
            guard device != kAudioObjectUnknown else { throw VoiceError.input }
            try configure(kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, device)

            var format = AudioStreamBasicDescription()
            size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
            try checkAudio(AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input,
                                                 1, &format, &size))
            guard format.mSampleRate > 0, format.mChannelsPerFrame > 0 else { throw VoiceError.input }
            rate = format.mSampleRate
            let mono = AudioStreamBasicDescription(mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
                mFormatFlags: kAudioFormatFlagsNativeFloatPacked, mBytesPerPacket: 4, mFramesPerPacket: 1,
                mBytesPerFrame: 4, mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0)
            try configure(kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, mono)
            if format.mChannelsPerFrame > 1 {
                try configure(kAudioOutputUnitProperty_ChannelMap, kAudioUnitScope_Output, 1, Int32(0))
            }
            var frames: UInt32 = 0
            size = UInt32(MemoryLayout<UInt32>.size)
            try checkAudio(AudioUnitGetProperty(unit, kAudioUnitProperty_MaximumFramesPerSlice,
                                                 kAudioUnitScope_Global, 0, &frames, &size))
            let prepared = InputBuffer(unit: unit, frames: Int(frames))
            let callback = AURenderCallbackStruct(inputProc: renderInput,
                inputProcRefCon: Unmanaged.passUnretained(prepared).toOpaque())
            try configure(kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0, callback)
            try checkAudio(AudioUnitInitialize(unit))
            try checkAudio(AudioOutputUnitStart(unit))
            input = prepared
        } catch {
            AudioComponentInstanceDispose(unit)
            throw error
        }
    }

    func check() throws { try checkAudio(input.failure.load(ordering: .acquiring)) }

    deinit {
        AudioOutputUnitStop(input.unit)
        AudioUnitUninitialize(input.unit)
        AudioComponentInstanceDispose(input.unit)
    }
}
