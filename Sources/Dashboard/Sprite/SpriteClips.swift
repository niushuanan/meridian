import Foundation

enum SpritePhase: Equatable {
    enum Slot { case route, prompt }

    case idle, waking, listening, thinking, bubblePop(Slot), readyToConfirm
    case dragHover, catchDrop, dispatching, dismissing
}

struct SpritePose {
    var x = 0.0, y = 0.0, turn = 0.0, scale = 1.0, squash = 0.0, ground = 0.0, alpha = 1.0
    var yaw = 12.0, pitch = 8.0, roll = -4.0
    var blink = 0.0, wink = 0.0, lift = 0.0, smile = 0.0, curious = 0.0, surprise = 0.0, drowsy = 0.0
    var focus = 0.0, unsure = 0.0
    var glow = 0.0, energy = 0.0

    func toward(_ next: Self, by weight: Double) -> Self {
        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * weight }
        return Self(
            x: mix(x, next.x), y: mix(y, next.y), turn: mix(turn, next.turn), scale: mix(scale, next.scale),
            squash: mix(squash, next.squash), ground: mix(ground, next.ground), alpha: mix(alpha, next.alpha),
            yaw: mix(yaw, next.yaw), pitch: mix(pitch, next.pitch), roll: mix(roll, next.roll),
            blink: mix(blink, next.blink), wink: mix(wink, next.wink), lift: mix(lift, next.lift),
            smile: mix(smile, next.smile), curious: mix(curious, next.curious),
            surprise: mix(surprise, next.surprise), drowsy: mix(drowsy, next.drowsy),
            focus: mix(focus, next.focus), unsure: mix(unsure, next.unsure),
            glow: mix(glow, next.glow), energy: mix(energy, next.energy))
    }

    mutating func nod(_ amount: Double) {
        pitch -= 8 * amount
        y += 0.046 * amount
        squash += 0.035 * amount
    }
}

enum SpriteClips {
    static func ease(_ t: Double, _ start: Double, _ end: Double) -> Double {
        let x = max(0, min(1, (t - start) / (end - start)))
        return x * x * x * (10 + x * (6 * x - 15))
    }

    static func pulse(_ t: Double, _ start: Double, _ peak: Double, _ release: Double, _ end: Double) -> Double {
        ease(t, start, peak) * (1 - ease(t, release, end))
    }

    static func blink(_ t: Double, _ start: Double, _ length: Double = 0.15) -> Double {
        pulse((t - start) / length, 0, 0.42, 0.49, 1)
    }

    static func wave(_ t: Double) -> Double { (1 - cos(2 * .pi * t)) / 2 }

    static func pose(_ phase: SpritePhase, at t: Double, level: Double = 0, floating: Bool = false) -> SpritePose {
        switch phase {
        case .idle:
            let p = t.truncatingRemainder(dividingBy: 7.6)
            let breath = 0.62 * wave(p / 3.8) + 0.38 * wave(3 * p / 7.6)
            let glance = wave(p / 7.6)
            return SpritePose(y: -0.05 * sin(2 * .pi * p / 3.8), turn: -3.2 * glance,
                              squash: -0.024 * breath - 0.018 * glance, ground: 1,
                              yaw: 12 - 32 * glance, pitch: 8, roll: -4 - 6 * glance,
                              blink: blink(p, 1.86) + blink(p, 5.93))
        case .waking:
            let listen = listening(max(0, t - 0.42), level)
            guard t < 0.42 else { return listen }
            let drop = ease(t, 0, 0.14), rebound = ease(t, 0.14, 0.235), settle = ease(t, 0.235, 0.32)
            var p = SpritePose()
            p.y = -0.58 + 0.64 * drop - 0.08 * rebound + 0.02 * settle
            p.scale = 0.42 + 0.72 * drop - 0.18 * rebound + 0.06 * settle
            p.squash = -0.13 + 0.24 * drop - 0.15 * rebound + 0.04 * settle
            p.turn = -8 + 12.5 * drop - 6 * rebound + 1.5 * settle
            p.alpha = ease(t, 0, 0.10)
            p.yaw = 0
            p.pitch = 4
            p.blink = 0.85 * blink(t, 0.20, 0.13)
            p.surprise = 0.18 * (1 - rebound)
            return p.toward(listen, by: ease(t, 0.28, 0.42))
        case .listening:
            return listening(t, level)
        case .thinking:
            return thinking(t)
        case .readyToConfirm:
            return ready(t, floating)
        case .bubblePop(let slot):
            return pop(t, slot, floating)
        case .dragHover:
            return SpritePose(scale: 1.078, squash: -0.032 + 0.009 * sin(6 * .pi * t), lift: 0.45, curious: 0.62)
        case .catchDrop:
            var p = ready(t, floating)
            let catchItem = pulse(t, 0, 0.12, 0.12, 0.32), bounce = pulse(t, 0.12, 0.32, 0.32, 0.52)
            p.y = 0.055 * catchItem - 0.085 * bounce
            p.squash += 0.135 * catchItem - 0.055 * bounce
            p.scale += -0.068 * catchItem + 0.022 * bounce
            p.ground *= 1 - catchItem - bounce
            p.smile += 0.35 * bounce
            p.glow = bounce
            p.pitch -= 13 * pulse(t, 0.19, 0.31, 0.40, 0.52)
            return p
        case .dispatching:
            return dispatch(t, floating)
        case .dismissing:
            let leave = ease(t, 0, 0.20)
            return SpritePose(y: -0.18 * leave, scale: 1 - 0.22 * leave, alpha: 1 - leave, drowsy: 0.40 * leave)
        }
    }

    private static func listening(_ t: Double, _ v: Double) -> SpritePose {
        let p = t.truncatingRemainder(dividingBy: 4.8)
        let breath = wave(p / 2.4)
        let blink = (blink(p, 1.94, 0.145) + blink(p, 4.18, 0.135)) * max(0, 1 - v * 1.4)
        return SpritePose(x: 0.042 + 0.036 * v, y: -0.022 * v, turn: 4.6 + 3.8 * v,
                          scale: 1.045 + 0.052 * v, squash: 0.034 * v - 0.015 * breath,
                          yaw: 8.5 + 5 * v, pitch: 1.5 + 2.2 * breath, roll: -1.8,
                          blink: blink, lift: 0.36 + 0.42 * v, energy: v)
    }

    private static func thinking(_ t: Double) -> SpritePose {
        let cycle = t.truncatingRemainder(dividingBy: 4.2), p = cycle / 4.2
        let side = pulse(p, 0.16, 0.34, 0.60, 0.80) + 0.11 * sin(2 * .pi * t / 6.795)
        let scan = pulse(p, 0.12, 0.28, 0.56, 0.72), float = wave(2 * p + 0.08)
        let jump = (t - 2.4).truncatingRemainder(dividingBy: 3.2)
        let hop = pulse(jump, 0, 0.19, 0.21, 0.48)
        var eyes = blink(cycle, 1.08) + blink(cycle, 2.86, 0.14)
        if Int(t / 4.2) % 3 == 2 { eyes += blink(cycle, 3.04, 0.14) }
        return SpritePose(x: -0.055 + 0.115 * side, y: -0.062 * float - 0.11 * hop,
                          turn: -11.5 + 24 * side, squash: -0.026 * float - 0.025 * hop,
                          yaw: -19 + 43 * scan, pitch: 20 + 4 * float - 18 * pulse(p, 0.44, 0.52, 0.62, 0.70),
                          roll: -3.5 + 7 * scan, blink: eyes, curious: 0.34)
    }

    private static func ready(_ t: Double, _ floating: Bool) -> SpritePose {
        SpritePose(x: 0.03, turn: 3.2, scale: 1.028, squash: -0.018 * wave(t / 3.8), ground: 1,
                   yaw: floating ? 15 : 0, pitch: floating ? 4 : -9,
                   blink: blink(t.truncatingRemainder(dividingBy: 5.1), 3.7), lift: 0.18, smile: 0.30)
    }

    private static func pop(_ t: Double, _ slot: SpritePhase.Slot, _ floating: Bool) -> SpritePose {
        var p = ready(t, floating)
        let route = slot == .route
        let glance = pulse(t, 0, 0.12, 0.32, 0.48), follow = pulse(t, 0.32, 0.48, 0.48, 0.62)
        let nod = pulse(t, 0.08, 0.19, 0.21, 0.36)
        p.yaw += ((route ? 25 : 23) - p.yaw) * glance + (18 - p.yaw) * follow
        p.pitch += ((route ? 15 : -12) - p.pitch) * glance + ((route ? -8 : 10) - p.pitch) * follow
        p.roll += ((route ? -4 : 3.5) - p.roll) * glance
        p.x += (route ? 0.045 : 0.035) * nod
        p.y -= 0.025 * nod
        p.turn += (route ? 5.3 : 2.8) * nod
        p.squash += 0.06 * nod - 0.025 * pulse(t, 0.21, 0.36, 0.36, 0.52)
        p.smile += 0.16 * nod
        p.glow = pulse(t, 0.05, 0.12, 0.13, 0.44)
        p.nod((route ? 0.35 : 0.65) * nod)
        return p
    }

    private static func dispatch(_ t: Double, _ floating: Bool) -> SpritePose {
        let crouch = pulse(t, 0, 0.09, 0.09, 0.26)
        if floating {
            let jump = ease(t, 0.09, 0.26), leave = ease(t, 0.26, 0.44)
            return SpritePose(x: 0.24 * jump + 0.72 * leave, y: 0.05 * crouch - 0.25 * jump - 0.09 * leave,
                              turn: -6.5 * crouch + 13.5 * jump, scale: 1 - 0.5 * leave,
                              squash: 0.13 * crouch - 0.095 * jump + 0.245 * leave,
                              ground: 1 - jump, alpha: 1 - leave, yaw: 22, pitch: 16, smile: 0.85)
        }
        let hop = pulse(t, 0.08, 0.21, 0.23, 0.46)
        let look = pulse(t, 0, 0.13, 0.38, 0.68)
        var p = SpritePose(x: -0.12 * hop, y: 0.05 * crouch - 0.18 * hop, turn: -11 * hop,
                           squash: 0.13 * crouch - 0.08 * hop, yaw: 12 - 38 * look, pitch: 8 - 12 * look,
                           smile: 0.75 * look, glow: hop)
        p.nod(0.4 * pulse(t, 0.36, 0.465, 0.465, 0.63))
        return p
    }
}
