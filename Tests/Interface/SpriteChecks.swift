import AppKit
import SwiftUI
@testable import Dashboard
@testable import Instrument

@MainActor func checkSprite() throws {
    let contour = CloudGeometry.contour.points
    let profile = CloudGeometry.profile
    try require(contour.count == 193 && contour.first == contour.last && CloudGeometry.vertices.count == 768,
                "Cloud must retain all 64 closed cubic segments")
    try require(profile.count == 512 && abs(profile[334].outer - 1.014280) < 0.00001 &&
                profile.allSatisfy { $0.inset > 0 && $0.inset < $0.outer },
                "Ceramic highlight or eye clearance moved off the cloud")

    let icon = ImageRenderer(content: SidebarSpriteIcon(selected: true, visible: false))
    icon.scale = 2
    guard let image = icon.cgImage, image.width == 32, image.height == 32 else { throw Problem("Invalid sidebar icon size") }
    let pixels = try BrandChecks.pixels(image)
    for x in [14, 21] {
        let eye = (12...19).map { pixels[$0 * image.width + x] }
        try require(eye.count { $0.a > 245 && min($0.r, $0.g, $0.b) > 235 } >= 4, "Missing resting eye")
    }

    let phases: [SpritePhase] = [.idle, .waking, .listening, .thinking, .bubblePop(.route), .bubblePop(.prompt),
                                 .readyToConfirm, .dragHover, .catchDrop, .dispatching, .dismissing]
    for phase in phases {
        let p = SpriteClips.pose(phase, at: 0.18, level: 0.85, floating: true)
        let matrix = CloudGeometry.placement(p)
        try require(abs(matrix.a * matrix.d - matrix.b * matrix.c - p.scale * p.scale) < 1e-6,
                    "Body deformation changed the area in \(phase)")
        for size in [16.0, 56, 240] {
            let eyes = SpriteFace.eyes(p, size: size)
            for eye in [eyes.left, eyes.right] {
                var margin = Double.infinity
                eye.sample(4) { margin = min(margin, CloudGeometry.eyeLimit($0) - hypot($0.x, $0.y)) }
                try require(eye.points.count == 25 && margin >= -1e-6, "Eye escaped the face in \(phase)")
            }
        }
    }

    try require(AgentPageView.heroSize == 240, "Commander must stay at 240pt")
    let motion = SpriteMotion()
    var page = SpriteView(size: 240, pressed: true)
    for (index, phase) in phases.dropLast().enumerated() {
        page.phase = phase
        let frame = motion.frame(page, at: Double(index))
        let still = SpriteMotion.frozen(page, at: 0.1)
        try require(frame.scale == 1 && frame.y == 0 && still.scale == 1 && still.y == 0,
                    "Page sprite changed size or baseline")
    }
    let waking = SpriteClips.pose(.waking, at: 0)
    let ready = SpriteClips.pose(.readyToConfirm, at: 0)
    try require(waking.alpha == 1 && waking.y == 0 && ready.yaw == 15 && ready.pitch == 4 &&
                SpriteClips.pose(.waking, at: 0, floating: true).alpha == 0, "Page and desktop entrance mixed")
    let upper = SpriteClips.pose(.bubblePop(.route), at: 0.14)
    let lower = SpriteClips.pose(.bubblePop(.prompt), at: 0.14)
    try require(upper.pitch > 0 && lower.pitch < 0, "First result must attract the gaze immediately")
    let hero = SpriteClips.pose(.dispatching, at: 0.44)
    let hud = SpriteClips.pose(.dispatching, at: 0.44, floating: true)
    try require(hero.yaw > 0 && hero.alpha == 1 && hud.alpha == 1 && hud.smile == 1 && hero.smile == 1,
                "Both original sprites must smile and remain visible")

    var envelope = SpriteEnvelope(), twice = SpriteEnvelope()
    envelope.advance(rms: 0.02, dt: 0.5)
    try require(envelope.level == 0, "Ambient noise moved the sprite")
    for _ in 0..<12 { envelope.advance(rms: 0.80, dt: 1.0 / 60) }
    for _ in 0..<24 { twice.advance(rms: 0.80, dt: 1.0 / 120) }
    try require(envelope.level > 0 && abs(envelope.level - twice.level) < 1e-6,
                "Audio response changed with display refresh rate")
    let live = SpriteMotion()
    var input = SpriteView(size: 56, phase: .readyToConfirm, floating: true, candidate: 0)
    let top = live.frame(input, at: 1)
    input.candidate = 2
    let bottom = live.frame(input, at: 1.5)
    try require(top.pitch > bottom.pitch + 10, "The sprite did not follow the candidate row")
    input.candidate = nil
    input.phase = .dispatching
    _ = live.frame(input, at: 2)
    let launch = live.frame(input, at: 2.20), exit = live.frame(input, at: 2.28)
    try require(launch.x == 0 && launch.squash > 0.08 && exit.alpha == 1 && exit.smile == 1,
                "The HUD sprite left the ground instead of nodding")
    let launchFrame = CloneMotion(seconds: 0, rise: 230, floating: true)
    let run = CloneMotion(seconds: 0.35, rise: 230, floating: true)
    let end = CloneMotion(seconds: CloneMotion.duration, rise: 230, floating: true)
    try require(launchFrame.scale == 1 && run.opacity == 1 && run.point.y < -100 && end.point.y == -230 &&
                abs(end.scale - 0.16) < 0.001 && end.opacity == 0, "Runway perspective or fade changed")
    let step = CloneMotion(seconds: 1 / 8.5, rise: 230, floating: false)
    try require(launchFrame.stride > 0.9 && step.stride < -0.9, "Feet must alternate every step")
    print("PASS Sprite · 64 cubics, 512 radii, projected eyes, independent feedback and audio envelope")
}
