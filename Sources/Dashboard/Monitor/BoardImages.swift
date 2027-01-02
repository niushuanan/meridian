import SwiftUI
import Instrument

struct BoardThumbnail: View {
    let state: BoardState
    let file: WorkMedia
    let active: Bool
    @State private var player = MediaPlayer()
    @State private var inView = false

    var body: some View {
        Button { state.preview = file } label: {
            Group {
                if !active {
                    Image(systemName: "photo").ui(16, .regular, Theme.muted)
                } else if let image = player.image {
                    Image(decorative: image, scale: 2).resizable().interpolation(.high).scaledToFit()
                        .controlID("board-image")
                } else {
                    Text(player.failed ? "附图暂时无法打开" : "读取附图…").ui(12, .regular, Theme.control)
                }
            }
            .frame(width: 152, height: 96)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled()
        .help(player.failed ? "请检查原图是否还在归档目录中" : file.caption)
        .accessibilityLabel("查看大图")
        .onScrollVisibilityChange(threshold: 0.01) { inView = $0 }
        .onChange(of: active && inView && state.visible ? file.path : nil, initial: true) { _, path in
            if path != nil { player.load(file, pixels: 304, animate: false, autoplay: false) }
            else { player.clear() }
        }
        .onDisappear { player.clear() }
    }
}

struct BoardImageViewer: View {
    let file: WorkMedia
    let visible: Bool
    var fullID = "board-image-full"
    var closeID = "board-image-close"
    var step: ((Int) -> Void)?
    let close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var player = MediaPlayer()

    var body: some View {
        GeometryReader { area in
            EvidenceViewer(caption: file.caption, closeID: closeID, step: step, close: close) {
                if let image = player.image {
                    Image(decorative: image, scale: 2).resizable().interpolation(.high).scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .controlID(fullID).padding(.horizontal, 66).padding(.vertical, 52)
                } else if player.failed {
                    Text("附图暂时无法打开，请检查归档目录中的原图。").ui(14, .medium, .white)
                }
            }
            .onChange(of: visible ? file.path : "", initial: true) { _, path in
                if !path.isEmpty {
                    player.load(file, pixels: max(960, Int(max(area.size.width, area.size.height) * 2)),
                                animate: !reduced, autoplay: !reduced)
                } else { player.clear() }
            }
            .onChange(of: reduced) { if reduced { player.pause() } }
            .onDisappear { player.clear() }
        }
    }
}

struct EvidenceViewer<Content: View>: View {
    let caption: String
    var closeID = "board-image-close"
    var step: ((Int) -> Void)?
    let close: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        ZStack {
            Color.black.opacity(0.72).contentShape(Rectangle())
                .onTapGesture { close() }
            content
        }
        .overlay {
            if let step {
                HStack {
                    Button { step(-1) } label: {
                        Image(systemName: "chevron.left").ui(15, .semibold, .white)
                            .frame(width: 36, height: 36).background(Color.black.opacity(0.4), in: Capsule())
                    }.buttonStyle(.plain).focusEffectDisabled().accessibilityLabel("上一张")
                    Spacer()
                    Button { step(1) } label: {
                        Image(systemName: "chevron.right").ui(15, .semibold, .white)
                            .frame(width: 36, height: 36).background(Color.black.opacity(0.4), in: Capsule())
                    }.buttonStyle(.plain).focusEffectDisabled().accessibilityLabel("下一张")
                }.padding(.horizontal, 16)
            }
        }
        .overlay(alignment: .topTrailing) {
            Button { close() } label: {
                Image(systemName: "xmark").ui(15, .medium, .white)
                    .frame(width: 34, height: 34).contentShape(Rectangle())
            }.buttonStyle(.plain).focusEffectDisabled().accessibilityLabel("关闭大图")
                .controlID(closeID).padding(14)
        }
        .overlay(alignment: .bottom) {
            if !caption.isEmpty {
                Text(caption).ui(12.5, .medium, .white).lineLimit(1)
                    .padding(.horizontal, 14).padding(.vertical, 6)
                    .background(Color.black.opacity(0.36), in: Capsule())
                    .padding(.horizontal, 48).padding(.bottom, 12).allowsHitTesting(false)
            }
        }
    }
}
