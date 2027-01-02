import SwiftUI
import Instrument
import WorkbenchCore

extension WorkMedia {
    var format: String { (path as NSString).pathExtension.uppercased() }
}

struct MediaTile: View {
    let file: WorkMedia
    let width, height: CGFloat
    var caption = false
    var selected = false
    var previewOnHover = false
    var borderless = false
    let open: () -> Void
    @Environment(Workspace.self) private var workspace
    @Environment(\.factoryAnimating) private var animating
    @State private var player = MediaPlayer()
    @State private var hovered = false

    private var moving: Bool { previewOnHover && hovered && animating && file.kind == .gif }

    var body: some View {
        let visible = workspace.delivery.visible
        Button(action: open) {
            VStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.inset)
                    .frame(width: width, height: height)
                    .overlay {
                        if let image = player.image {
                            Image(decorative: image, scale: 2).resizable().scaledToFit()
                        } else if player.failed {
                            Image(systemName: "photo.badge.exclamationmark").foregroundStyle(Theme.muted)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(alignment: .topLeading) {
                        Text(file.format).ui(height < 55 ? 8 : 9.5, .semibold, .white)
                            .padding(.horizontal, 4).padding(.vertical, 2)
                            .insetWell(radius: 4, color: Theme.ink.opacity(0.64)).padding(5)
                    }
                    .overlay {
                        if !borderless {
                            let edge = selected ? Theme.graphite : hovered ? Theme.muted : Theme.line
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(edge, lineWidth: Theme.pixel)
                        }
                    }
                    .opacity(borderless && hovered ? 0.88 : 1)
                if caption {
                    Text(file.caption).ui(11.5, selected ? .medium : .regular, selected ? Theme.ink : Theme.control)
                        .lineLimit(1).frame(width: width)
                }
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled().accessibilityLabel("查看" + file.caption).help(file.caption)
        .onHover { hovered = $0 }
        .onChange(of: visible ? moving : nil, initial: true) { _, mode in
            guard let active = mode else { player.clear(); return }
            player.load(file, pixels: Int(width * 2), animate: active, autoplay: active)
        }
        .onDisappear { player.clear() }
    }
}

struct MediaStrip: View {
    let state: DeliveryState
    let item: WorkItem
    var compact = false
    var borderless = false
    var body: some View {
        let count = compact ? 2 : 3
        let key = (compact ? "stage-media-" : "queue-media-") + item.id
        HStack(spacing: compact ? 6 : 8) {
            ForEach(item.media.indices.prefix(count), id: \.self) { index in
                let file = item.media[index]
                MediaTile(file: file, width: compact ? 73 : 98, height: compact ? 48 : 60, borderless: borderless) {
                    state.present(item, file: file)
                }.id(file.path).controlID(key + "-" + String(index))
            }
            if item.media.count > count {
                Button { state.present(item, file: item.media[count]) } label: {
                    Text("+\(item.media.count - count)").ui(12, .semibold, Theme.ink2)
                        .padding(.horizontal, 7).frame(height: 26).insetWell(radius: 7)
                }.buttonStyle(.plain).focusEffectDisabled().fixedSize().help("查看更多验收图")
            }
            Spacer(minLength: 0)
        }
    }
}

// The drawer and lightbox share the same filmstrip. Only the drawer animates on hover.
struct MediaGallery: View {
    let state: DeliveryState
    let item: WorkItem
    var preview: MediaPreview?
    var compact = false

    var body: some View {
        let drawer = preview == nil
        let width: CGFloat = drawer ? 103 : compact ? 104 : 124
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                LazyHStack(spacing: drawer ? 8 : 12) {
                    ForEach(item.media.indices, id: \.self) { index in
                        let file = item.media[index]
                        MediaTile(file: file, width: width, height: width * 0.59, caption: true,
                                  selected: preview?.index == index, previewOnHover: drawer) {
                            if let preview { preview.select(index) }
                            else { state.present(item, file: file) }
                        }
                        .id(index).controlID((drawer ? "gallery-" : "film-") + String(index))
                    }
                }
            }
            .frame(height: width * 0.59 + 24)
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: preview?.index, initial: true) { _, index in
                if let index { reader.scrollTo(index) }
            }
        }
    }
}
