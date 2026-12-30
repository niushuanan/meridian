import SwiftUI
import QuartzCore

struct SpriteView: View {
    let size: CGFloat
    var phase: SpritePhase = .idle
    var floating = false
    var rms = 0.0
    var pointer: CGPoint?
    var hovered = false
    var pressed = false
    var candidate: Int?
    var editing = false
    var visible = true
    var poster: Double?

    var body: some View {
        let stage = size * SpriteRenderer.extent / SpriteRenderer.bodyWidth
        SpriteSurface(input: self)
            .frame(width: stage, height: stage)
            .frame(width: size, height: size)
            .contentShape(Rectangle())
            .accessibilityHidden(true)
    }
}

private struct SpriteSurface: View {
    let input: SpriteView
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var motion = SpriteMotion()

    var body: some View {
        if input.visible, input.poster == nil, !reduced, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let resting = input.phase == .dispatching || (input.phase == .idle && !input.hovered && input.pointer == nil)
            TimelineView(.animation(minimumInterval: resting ? 1.0 / 30 : nil)) { _ in
                let now = CACurrentMediaTime()
                SpriteDrawing(size: input.size, pose: motion.frame(input, at: now), time: now)
            }
        } else {
            SpriteDrawing(size: input.size, pose: SpriteMotion.frozen(input, at: input.poster), time: input.poster ?? 0)
        }
    }
}

struct SidebarSpriteIcon: View {
    let selected: Bool
    var hovered = false
    var visible = true
    var poster: Double?
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var blink = 0.0
    @State private var tilted = false
    @State private var moving = false

    @ViewBuilder private var icon: some View {
        if blink == 0 {
            selected || hovered ? SpriteRenderer.restIcon : SpriteRenderer.mutedIcon
        } else {
            SpriteDrawing(size: 16, pose: SpritePose(blink: blink), time: 0)
                .saturation(selected || hovered ? 1 : 0.88)
        }
    }

    @ViewBuilder private func surface(animate: Bool) -> some View {
        if animate && (hovered || moving) {
            icon.rotationEffect(.degrees(tilted ? -6 : 0)).scaleEffect(tilted ? 1.07 : 1)
                .onChange(of: hovered, initial: true) {
                    moving = true
                    withAnimation(.spring(duration: 0.38, bounce: 0.22), completionCriteria: .removed) {
                        tilted = hovered
                    } completion: {
                        if !hovered && !tilted { moving = false }
                    }
                }
        } else { icon }
    }

    var body: some View {
        let animate = visible && poster == nil && !reduced && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        surface(animate: animate)
            .frame(width: 16, height: 16)
            .accessibilityHidden(true)
            .task(id: animate) {
                guard animate else { return }
                defer { blink = 0; tilted = false; moving = false }
                do {
                    while !Task.isCancelled {
                        try await Task.sleep(for: .milliseconds(Int.random(in: 5500...8800)))
                        for frame in 1...6 {
                            blink = SpriteClips.blink(Double(frame), 0, 6)
                            try await Task.sleep(for: .milliseconds(30))
                        }
                    }
                } catch { return }
            }
    }
}

struct SpriteDrawing: View {
    let size: CGFloat
    let pose: SpritePose
    let time: Double

    var body: some View {
        Canvas { context, bounds in
            SpriteRenderer.draw(&context, in: CGRect(origin: .zero, size: bounds), size: size, pose: pose, time: time)
        }
    }
}
