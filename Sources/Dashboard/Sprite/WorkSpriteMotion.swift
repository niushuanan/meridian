import Foundation
import Instrument

// Bloub 3.0 motion curves, in body radii and degrees. See Bloub-LICENSE.txt.
extension SpriteClips {
    static func workPose(_ state: WorkState, at time: Double, nod: Double? = nil) -> SpritePose {
        switch state {
        case .working:
            let t = time.truncatingRemainder(dividingBy: 3.2), p = t / 3.2
            let first = 0.54 * ease(p, 0.085, 0.165) + 0.46 * ease(p, 0.241, 0.321) - ease(p, 0.376, 0.444)
            let second = 0.63 * ease(p, 0.524, 0.594) + 0.29 * ease(p, 0.684, 0.747) - 0.92 * ease(p, 0.809, 0.886)
            let drop = pulse(p, 0.38, 0.457, 0.783, 0.864)
            let scan = pulse(p, 0.109, 0.35, 0.36, 0.526) + pulse(p, 0.53, 0.756, 0.8, 0.967)
            return SpritePose(x: -0.032 + 0.075 * scan, y: 0.011 * drop, turn: -1.8 + 3.9 * scan,
                              squash: 0.047 + 0.022 * drop, ground: 1,
                              yaw: (-18 + 36 * (first + second)) * 0.96, pitch: -5 - (8 + 8 * drop) * 0.96, roll: 0,
                              blink: blink(t, 2.96, 0.145), focus: 1)
        case .needsYou:
            return peek(time.truncatingRemainder(dividingBy: 3.9))
        case .blocked:
            let p = min(1, time.truncatingRemainder(dividingBy: 3.2) / 0.96)
            let head = shake(p), gaze = shake(p + 0.023 * sin(.pi * p))
            let hold = pulse(p, 0, 0.14, 0.77, 1)
            return SpritePose(x: 0.082 * head, turn: 5.25 * head, squash: 0.024 * hold, ground: 1,
                              yaw: -5 * (1 - 0.72 * hold) + 19 * gaze, pitch: -3 * hold, roll: 3, unsure: 1)
        case .paused:
            let p = time.truncatingRemainder(dividingBy: 4.4) / 4.4
            let breath = ease(p, 0, 0.415) - ease(p, 0.415, 1)
            return SpritePose(x: -0.044, turn: -9.5 + 1.4 * sin(2 * .pi * p),
                              squash: 0.142 - 0.059 * breath, ground: 1,
                              yaw: -4, pitch: -13 + 1.5 * breath, roll: 1, drowsy: 1)
        case .done:
            return smilingNod(nod ?? 0)
        }
    }

    private static func peek(_ t: Double) -> SpritePose {
        let p = t / 1.46
        let hide = pulse(p, 0, 0.19, 0.25, 0.6), emerge = pulse(p, 0.235, 0.501, 0.659, 0.98)
        let spin = pulse(p, 0.303, 0.551, 0.697, 1), gaze = pulse(p, 0.169, 0.335, 0.692, 0.916)
        var pose = SpritePose(x: -0.065 * hide + 0.179 * emerge, y: 0.112 * hide - 0.053 * emerge,
                              turn: -3 * hide + 9.4 * spin, scale: 1 - 0.05 * hide, squash: 0.102 * hide - 0.019 * emerge,
                              ground: 0.49, yaw: 25 * gaze, pitch: -12 + 28 * gaze, roll: -3 * gaze,
                              blink: pulse(p, 0.044, 0.154, 0.2, 0.297), wink: pulse(p, 0.061, 0.171, 0.34, 0.477),
                              lift: 0.5, curious: 0.75)
        if t > 1.46 { hop(&pose, (t - 1.46) / 0.86) }
        return pose
    }

    private static func hop(_ pose: inout SpritePose, _ p: Double) {
        let flight = min(1, max(0, (p - 0.232) / 0.468))
        let edge = min(flight, 1 - flight)
        let phase = edge < 0.08 ? edge * edge * (2 - edge / 0.08) / 0.08 : edge
        let height = 4 * phase * (1 - phase)
        let coil = pulse(p, 0, 0.141, 0.146, 0.305), push = pulse(p, 0.158, 0.322, 0.322, 0.452)
        let land = pulse(p, 0.626, 0.769, 0.769, 0.903), rebound = pulse(p, 0.811, 0.909, 0.909, 1)
        pose.x = 0.041 * height
        pose.y = -0.218 * height
        pose.turn = -1.6 * coil + 4.8 * height - 1.9 * land
        pose.squash = 0.119 * coil - 0.039 * push - 0.034 * pulse(p, 0.514, 0.621, 0.63, 0.767)
            + 0.101 * land - 0.019 * rebound
        pose.pitch += 9 * pulse(p, 0.05, 0.25, 0.355, 0.716) - 3.5 * land
        pose.ground = 1 - height
    }

    private static func shake(_ p: Double) -> Double {
        pulse(p, 0, 0.154, 0.154, 0.3) - 0.87 * pulse(p, 0.195, 0.37, 0.37, 0.508)
            + 0.51 * pulse(p, 0.366, 0.553, 0.553, 0.715) - 0.26 * pulse(p, 0.563, 0.748, 0.748, 0.95)
    }

    static func smilingNod(_ t: Double) -> SpritePose {
        let p = t / 0.62
        let dip = pulse(p, 0.083, 0.351, 0.412, 0.79), gaze = pulse(p, 0.016, 0.32, 0.37, 0.74)
        let anticipation = pulse(p, 0, 0.105, 0.105, 0.21), settle = pulse(p, 0.611, 0.786, 0.786, 1)
        return SpritePose(turn: 2.1 * pulse(p, 0.06, 0.32, 0.50, 0.91),
                          squash: 0.114 * dip - 0.013 * anticipation - 0.019 * settle, ground: 1,
                          yaw: 0, pitch: 3 + 4 * anticipation - 22 * gaze + 3 * settle, roll: 0, smile: 1)
    }
}
