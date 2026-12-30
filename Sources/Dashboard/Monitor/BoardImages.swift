import SwiftUI
import Instrument

struct BoardThumbnail: View {
    let state: BoardState
    let file: WorkMedia
    let active: Bool
    let width: CGFloat
    @State private var player = MediaPlayer()
    @State private var inView = false

    var body: some View {
        let display = active && inView && state.visible
        Button { state.preview = file } label: {
            Theme.inset
                .frame(width: width, height: width * 0.63)
                .overlay {
                    if let image = player.image {
                        Image(decorative: image, scale: 2).resizable().interpolation(.high).scaledToFit()
                            .controlID("board-image")
                    } else {
                        Image(systemName: player.failed ? "photo.badge.exclamationmark" : "photo")
                            .ui(16, .regular, Theme.control)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right").ui(10, .medium)
                        .padding(5).insetWell(radius: 5, color: Theme.canvas.opacity(0.92)).padding(6)
                }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .hairline(radius: 8)
        }
        .buttonStyle(.plain).focusEffectDisabled()
        .help(player.failed ? "附图暂时无法打开" : file.caption)
        .accessibilityLabel("查看大图")
        .onScrollVisibilityChange(threshold: 0.01) { inView = $0 }
        .onChange(of: display ? file.path : nil, initial: true) { _, path in
            if path != nil { player.load(file, pixels: Int(width * 2), animate: false, autoplay: false) }
            else { player.clear() }
        }
        .onDisappear { player.clear() }
    }
}

struct BoardImageViewer: View {
    let state: BoardState
    let file: WorkMedia
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var player = MediaPlayer()

    var body: some View {
        GeometryReader { area in
            ZStack {
                Theme.ink.opacity(0.20).contentShape(Rectangle())
                    .onTapGesture { state.preview = nil }
                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        Text(file.caption).ui(13.5, .semibold).lineLimit(1)
                        Spacer()
                        ActionButton("收起大图", kind: .outline) { state.preview = nil }
                            .controlID("board-image-close")
                    }
                    .padding(.horizontal, 18).frame(height: 52).ruled()
                    Theme.inset.overlay {
                        if let image = player.image {
                            Image(decorative: image, scale: 2).resizable().interpolation(.high).scaledToFit()
                                .padding(12).controlID("board-image-full")
                        } else if player.failed {
                            Notice(title: "附图暂时无法打开", detail: "请检查原图是否还在归档目录中。")
                        }
                    }
                }
                .surfaceCard(radius: 14).padding(36)
            }
            .onChange(of: state.visible, initial: true) { _, visible in
                if visible {
                    player.load(file, pixels: Int(max(area.size.width, area.size.height) * 2),
                                animate: !reduced, autoplay: !reduced)
                } else { player.clear() }
            }
            .onChange(of: reduced) { if reduced { player.pause() } }
            .onDisappear { player.clear() }
        }
    }
}
