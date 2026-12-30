import Foundation

package struct VoiceAudio: Sendable {
    package enum Format: String, Sendable {
        case m4a = "audio/mp4", wav = "audio/wav"
    }
    package let data: Data
    package let format: Format
    package let duration: Double
    package let trimmedStart: Double
    package let trimmedEnd: Double

    package init(data: Data, format: Format, duration: Double, trimmedStart: Double = 0, trimmedEnd: Double = 0) {
        self.data = data
        self.format = format
        self.duration = duration
        self.trimmedStart = trimmedStart
        self.trimmedEnd = trimmedEnd
    }
}
