import Foundation

/// Exact response of three cascaded one-pole filters to a constant input between frames.
struct SpriteEnvelope {
    private var first = 0.0, second = 0.0
    private(set) var level = 0.0
    var slope: Double { 11 * (second - level) }

    mutating func advance(rms: Double, dt: Double) {
        let input = pow(min(1, max(0, (rms - 0.03) / 0.72)), 0.72)
        let step = 11 * dt, decay = exp(-step)
        let a = first - input, b = second - input
        first = input + a * decay
        second = input + (b + a * step) * decay
        level = input + (level - input + b * step + a * step * step / 2) * decay
    }
}

private struct SpriteSpring {
    var value = 0.0, velocity = 0.0

    mutating func advance(to target: Double, dt: Double) {
        let damping = 20 * 0.56, frequency = sqrt(400 - damping * damping)
        let offset = value - target, decay = exp(-damping * dt)
        let c = cos(frequency * dt), s = sin(frequency * dt) / frequency
        value = target + decay * (offset * c + (velocity + damping * offset) * s)
        velocity = decay * (velocity * c - (damping * velocity + 400 * offset) * s)
    }
}

@MainActor final class SpriteMotion {
    private var phase: SpritePhase?
    private var blending = false
    private var entered = 0.0, lastTime = 0.0
    private var origin = SpritePose(), last = SpritePose()
    private var envelope = SpriteEnvelope()
    private var hover = SpriteSpring(), press = SpriteSpring()
    private var gazeX = 0.0, gazeY = 0.0, leanX = 0.0, leanY = 0.0
    private var hovered = false, greeting = -10.0, emphasis = -10.0
    private var previousResult: (slot: SpritePhase.Slot, time: Double)?
    private var feedback: (at: Double, wink: Bool)?
    private var candidate: Int?
    private var previousGesture = 0, nextGesture = 0.0, gestureStart = -10.0

    static func frozen(_ input: SpriteView, at time: Double?) -> SpritePose {
        let t = time ?? (input.phase == .waking ? 0.42 : 0)
        var p = SpriteClips.pose(input.phase, at: t, level: time == nil ? 0 : input.rms, floating: input.floating)
        if let row = input.candidate {
            p.yaw = 24
            p.pitch = 15 - Double(row) * 7.5
        }
        return placed(p, floating: input.floating)
    }

    // The page moves the whole stage horizontally. Only the HUD needs entrance and bounce offsets.
    private static func placed(_ pose: SpritePose, floating: Bool) -> SpritePose {
        guard !floating else { return pose }
        var anchored = pose
        anchored.scale = 1
        anchored.y = 0
        return anchored
    }

    private func enter(_ newPhase: SpritePhase, at now: Double) {
        blending = phase != nil
        entered = now
        origin = last
        phase = newPhase
        if newPhase == .idle {
            hover = SpriteSpring()
            press = SpriteSpring()
            hovered = false
            nextGesture = now + Double.random(in: 7.5...12.5)
            gestureStart = -10
        }
        if newPhase == .idle || newPhase == .thinking {
            previousResult = nil
            feedback = nil
        } else if case .bubblePop(let slot) = newPhase {
            if let prior = previousResult, slot != prior.slot {
                feedback = (now, now - prior.time < 0.45)
            }
            previousResult = (slot, now)
        }
    }

    func frame(_ input: SpriteView, at now: Double) -> SpritePose {
        if phase != input.phase { enter(input.phase, at: now) }
        let dt = min(0.2, max(0, now - lastTime)), time = now - entered
        lastTime = now
        envelope.advance(rms: input.rms, dt: dt)
        var p = SpriteClips.pose(input.phase, at: time, level: envelope.level, floating: input.floating)
        switch input.phase {
        case .idle:
            idle(&p, input, now, dt)
        case .waking, .listening:
            if envelope.level > 0.48, envelope.slope > 2.2, now - emphasis > 1.1 { emphasis = now }
            p.nod(0.38 * SpriteClips.pulse(now - emphasis, 0, 0.13, 0.14, 0.36))
        case .readyToConfirm, .bubblePop, .catchDrop:
            if let feedback {
                let t = now - feedback.at
                if feedback.wink { p.wink = SpriteClips.blink(t, 0.08, 0.31) }
                else { p.y -= 0.096 * SpriteClips.pulse(t, 0.06, 0.24, 0.26, 0.52) }
            }
            if input.candidate != candidate {
                if candidate != nil { emphasis = now }
                candidate = input.candidate
            }
            p.nod(0.35 * SpriteClips.pulse(now - emphasis, 0, 0.09, 0.1, 0.26))
        default: break
        }
        track(&p, input, dt)
        let duration: Double = switch input.phase {
        case .dispatching, .dismissing: 0.075
        case .bubblePop, .catchDrop: 0.11
        default: 0.20
        }
        if blending, time < duration { p = origin.toward(p, by: SpriteClips.ease(time, 0, duration)) }
        last = Self.placed(p, floating: input.floating)
        return last
    }

    private func idle(_ p: inout SpritePose, _ input: SpriteView, _ now: Double, _ dt: Double) {
        hover.advance(to: input.hovered ? 1 : 0, dt: dt)
        press.advance(to: input.pressed ? 1 : 0, dt: dt)
        if input.hovered, !hovered, now - greeting > 2.6 { greeting = now }
        hovered = input.hovered
        p.scale += 0.062 * hover.value - 0.127 * press.value
        p.squash += 0.085 * press.value
        p.smile = 0.42 * hover.value
        p.glow = 0.72 * hover.value
        p.turn -= 5.5 * SpriteClips.pulse(now - greeting, 0, 0.20, 0.26, 0.62)
        if !hovered && now >= nextGesture {
            nextGesture = now + Double.random(in: 7.5...12.5)
            gestureStart = now
            previousGesture = (previousGesture + Int.random(in: 1...4)) % 5
        }
        let t = now - gestureStart
        guard t < 0.76 else { return }
        let weight = 0.72 * SpriteClips.pulse(t, 0, 0.29, 0.40, 0.76)
        switch previousGesture {
        case 0: p.turn += 11 * weight
        case 1: p.yaw -= 34 * weight; p.pitch += 10 * weight
        case 2: p.blink = 0; p.wink = SpriteClips.blink(t, 0.14, 0.33)
        case 3: p.y -= 0.13 * weight; p.ground -= weight
        default: p.squash -= 0.058 * weight
        }
    }

    private func track(_ p: inout SpritePose, _ input: SpriteView, _ dt: Double) {
        var yaw = p.yaw, pitch = p.pitch, x = 0.0, y = 0.0
        let dragging = input.phase == .dragHover
        if dragging || input.phase == .idle, let point = input.pointer {
            let scale = dragging ? input.size * 0.55 : 220
            x = tanh(Double(point.x / scale))
            y = tanh(Double(point.y / scale))
            yaw = (dragging ? 28 : 21) * x
            pitch = (dragging ? -20 : -15) * y
        } else if let row = input.candidate {
            yaw = 24
            pitch = 15 - Double(row) * 7.5
        } else if input.editing && (input.phase == .readyToConfirm || lastTime - entered > 0.62) {
            yaw = 18
            pitch = -11
        }
        let weight = 1 - exp(-(input.candidate == nil ? 11 : 19) * dt)
        gazeX += (yaw - p.yaw - gazeX) * weight
        gazeY += (pitch - p.pitch - gazeY) * weight
        leanX += (x - leanX) * weight
        leanY += (y - leanY) * weight
        p.yaw += gazeX
        p.pitch += gazeY
        p.x += leanX * (dragging ? 0.052 : 0.021)
        p.y += leanY * (dragging ? 0.032 : 0.016)
        p.turn += leanX * (dragging ? 6.6 : 4.5)
    }
}
