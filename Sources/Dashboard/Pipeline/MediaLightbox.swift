import SwiftUI
import Instrument
import WorkbenchCore
import MenuPanel

struct MediaLightbox: View {
    let state: DeliveryState
    let preview: MediaPreview
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var item: WorkItem { preview.item }
    private var player: MediaPlayer { preview.player }

    var body: some View {
        GeometryReader { bounds in
            let compact = bounds.size.width < 1100
            let width = floor(bounds.size.width * (compact ? 0.94 : 0.8))
            let height = floor(bounds.size.height * (compact ? 0.91 : 0.84))
            ZStack {
                Rectangle().fill(.ultraThinMaterial).opacity(0.46).allowsHitTesting(false)
                Button { state.dismissPreview() } label: {
                    Theme.ink.opacity(0.20).contentShape(Rectangle())
                }.buttonStyle(.plain).focusEffectDisabled().accessibilityHidden(true)
                VStack(spacing: 0) {
                    header(compact)
                    VStack(alignment: .leading, spacing: compact ? 10 : 15) {
                        VStack(spacing: 0) {
                            canvas
                            if preview.current.kind == .gif, !player.failed {
                                Hairline()
                                PlaybackControls(player: player)
                            }
                        }.surfaceCard(radius: 12)
                        if item.media.count > 1 {
                            MediaGallery(state: state, item: item, preview: preview, compact: compact)
                        }
                    }.padding(.horizontal, 18).padding(.vertical, compact ? 10 : 16)
                    Hairline()
                    footer
                }
                .frame(width: width, height: height)
                .surfaceCard(radius: 16).contentShape(Rectangle())
                .controlID("media-lightbox")
                .onChange(of: preview.current.path, initial: true) { _, _ in load(width) }
                .onChange(of: state.windowVisible) { _, visible in
                    if visible { load(width, restoring: true) }
                }
            }
        }
        .overlay(alignment: .bottom) {
            if let feedback = state.launch {
                LaunchToast(feedback: feedback, actions: state.actions) {
                    if state.launch?.id == feedback.id { state.launch = nil }
                }.id(feedback.id).padding(.bottom, 24)
            }
        }
        .onChange(of: reduced) { _, active in
            if active { player.pause() }
        }
        .onDisappear { player.clear() }
    }

    private func load(_ width: CGFloat, restoring: Bool = false) {
        guard state.windowVisible else { return }
        player.load(preview.current, pixels: Int(width * 2), animate: true, autoplay: !restoring && !reduced,
                    at: restoring ? player.time : 0)
    }

    private func header(_ compact: Bool) -> some View {
        let stage = item.latest.stage
        let title = item.project + " · " + item.title
        return HStack(spacing: compact ? 8 : 12) {
            ClientLine(sources: item.sources, size: 18)
            Text(title).ui(14, .semibold).lineLimit(1).help(title)
            Text(stage == .other ? item.state.label : stage.number + " " + stage.label)
                .ui(11.5, .medium, item.state.ink).fixedSize().padding(.horizontal, 8).frame(height: 22)
                .insetWell(radius: 6, color: item.state.wash)
            Text(metadata).ui(12, .regular, Theme.muted).fixedSize()
            Spacer(minLength: 0)
            ActionButton("在访达显示", icon: "folder", kind: .outline) {
                state.actions.revealRepository(URL(fileURLWithPath: preview.current.path))
            }.disabled(player.failed)
            ActionButton("", icon: "xmark") { state.dismissPreview() }
                .controlLabel("关闭验收预览").controlID("close-media")
        }.padding(.horizontal, 18).frame(height: 48).ruled()
    }

    private var metadata: String {
        var text = "\(preview.current.format) \(preview.index + 1) / \(item.media.count)"
        if let info = player.info {
            text += " · \(info.width)×\(info.height)"
            if info.count > 1 { text += " · \(info.count) 帧" }
        }
        return text
    }

    private var canvas: some View {
        let animated = preview.current.kind == .gif
        return Color(nsColor: NSColor(rgb: 0xF7F8FA))
            .overlay {
                if player.failed {
                    Notice(title: "这张验收图暂时打不开", detail: "文件可能已移走或损坏，请检查归档目录。")
                } else if let image = player.image {
                    Image(decorative: image, scale: 2).resizable().interpolation(.high).scaledToFit()
                        .padding(12)
                }
            }
            .overlay(alignment: .topLeading) {
                let label = animated ? String(format: "GIF · %.1f×", player.rate) : preview.current.format
                Text(label).ui(11.5, .medium, Theme.control).padding(.horizontal, 9).frame(height: 22)
                    .insetWell(radius: 11, color: Theme.canvas.opacity(0.92))
                    .hairline(radius: 11).padding(10)
            }
            .contentShape(Rectangle()).onTapGesture { player.toggle() }.controlID("media-canvas")
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Text(preview.current.caption).ui(12.5, .regular, Theme.control).lineLimit(1)
                .help(preview.current.caption).frame(maxWidth: .infinity, alignment: .leading)
            ConversationButtons(state: state, sources: item.sources, key: "media")
            if state.canFinish(item) {
                Button { state.requestFinish(item) } label: {
                    Text("✓ 验收通过并收工").ui(12.5, .semibold, Theme.done)
                        .padding(.horizontal, 13).frame(height: 32)
                        .insetWell(radius: 7, color: WorkState.done.wash)
                        .hairline(radius: 7, color: Theme.done.opacity(0.27))
                }.buttonStyle(.plain).focusEffectDisabled().controlID("media-finish")
            }
        }.padding(.horizontal, 18).frame(height: 56)
    }
}

private struct PlaybackControls: View {
    let player: MediaPlayer
    private let rates = [0.5, 1.0, 2.0]
    @State private var resume = false

    private func clock(_ seconds: Double) -> String {
        let n = Int(seconds)
        return String(format: "%02d:%02d", n / 60, n % 60)
    }

    var body: some View {
        let info = player.info
        let duration = info?.duration ?? 0
        HStack(spacing: 12) {
            ActionButton("", icon: player.playing ? "pause.fill" : "play.fill") { player.toggle() }
                .controlID("media-play").controlLabel(player.playing ? "暂停" : "播放").help("空格键播放或暂停")
            scrubber(duration)
            Text(clock(player.time) + " / " + clock(duration + 0.0001)).ui(12, .regular, Theme.control)
            Hairline(axis: .vertical).frame(height: 18)
            InsetSeg(items: ["0.5×", "1×", "2×"], selected: Binding(
                get: { rates.firstIndex(of: player.rate) ?? 1 },
                set: { player.speed(rates[$0]) }
            ), compact: true, itemWidth: 42)
            Hairline(axis: .vertical).frame(height: 18)
            HStack(spacing: 3) {
                ActionButton("", icon: "chevron.left") { player.step(-1) }
                    .controlID("media-back").controlLabel("上一帧")
                Text("\(player.index + 1)/\(info?.count ?? 0)").ui(11, .regular, Theme.muted)
                    .frame(minWidth: 42)
                ActionButton("", icon: "chevron.right") { player.step(1) }
                    .controlID("media-next").controlLabel("下一帧")
            }
        }.padding(.horizontal, 12).frame(height: 43).disabled((info?.count ?? 0) < 2)
    }

    private func scrubber(_ duration: Double) -> some View {
        GeometryReader { bounds in
            let width = bounds.size.width
            let x = duration > 0 ? width * player.time / duration : 0
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.line).frame(height: 4)
                Capsule().fill(Theme.graphite).frame(width: x, height: 4)
                Capsule().fill(Theme.graphite).frame(width: 5, height: 15).offset(x: x - 2.5)
            }
            .frame(height: 26).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { offset in
                    if player.playing { resume = true }
                    player.seek(duration * offset.location.x / width)
                }
                .onEnded { _ in
                    if resume { player.toggle() }
                    resume = false
                })
        }
        .frame(height: 26).controlID("scrub-media")
        .accessibilityLabel("播放进度").accessibilityValue(clock(player.time))
        .accessibilityAdjustableAction { player.step($0 == .increment ? 1 : -1) }
    }
}
