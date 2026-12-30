import SwiftUI

// Mount with the selected ID only. The board keeps the loader, never the report text.
struct BoardDossierDrawer: View {
    struct Dossier: Sendable {
        let swarm, codex, attachments: AttributedString
        let redactedLog: String

        init(swarm: String, codex: String, attachments: String, redactedLog: String = "") throws {
            let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
            self.swarm = try AttributedString(markdown: swarm, options: options)
            self.codex = try AttributedString(markdown: codex, options: options)
            self.attachments = try AttributedString(markdown: attachments, options: options)
            self.redactedLog = redactedLog
        }
    }

    let id: String
    var subtitle = ""
    let load: @Sendable (String) async throws -> Dossier
    let dismiss: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                Text("深研报告").ui(14, .semibold).fixedSize()
                if !subtitle.isEmpty {
                    Text(subtitle).ui(11.5, .medium, Theme.ink2).lineLimit(1)
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(Theme.pill, in: Capsule())
                }
                Spacer(minLength: 2)
                ActionButton("收起", action: dismiss)
                    .controlLabel("收起深研报告").controlID("board-dossier-close")
            }
            .padding(.horizontal, 18).frame(height: Theme.headerHeight)
            .background { WindowHandle() }.ruled()
            BoardDossierContent(id: id, load: load)
                .id(id).transition(.identity).animation(nil, value: id)
        }
        .frame(width: Theme.inspectorWidth)
        .frame(maxHeight: .infinity)
        .background(Theme.canvas)
        .background(alignment: .leading) { Hairline(axis: .vertical, color: Theme.line).offset(x: -Theme.pixel) }
        .controlID("board-dossier-drawer")
        .transition(reduced ? .identity : .move(edge: .trailing))
    }
}

private struct BoardDossierContent: View {
    typealias Dossier = BoardDossierDrawer.Dossier
    let id: String
    let load: @Sendable (String) async throws -> Dossier
    @State private var dossier: Dossier?
    @State private var failure: String?
    @State private var expanded = false
    @State private var retry = 0

    var body: some View {
        Group {
            if let dossier {
                report(dossier)
            } else if let failure {
                VStack(spacing: 12) {
                    Text("深研报告未能打开").ui(14, .medium)
                    Text(failure).ui(12.5, .regular, Theme.control).multilineTextAlignment(.center)
                    ActionButton("重试", kind: .outline) { retry += 1 }.controlID("board-dossier-retry")
                }.padding(20)
            } else {
                Notice(title: "正在读取深研报告…")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: retry) { await read() }
        .onDisappear { dossier = nil }
    }

    private func report(_ data: Dossier) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    section("Swarm 实态核实", data.swarm, "swarm")
                    Hairline()
                    section("Codex 源码溯源", data.codex, "codex")
                    Hairline()
                    section("派发附带清单", data.attachments, "attachments")
                    if !data.redactedLog.isEmpty {
                        Hairline()
                        VStack(alignment: .leading, spacing: 0) {
                            FoldHeader(title: "脱敏原日志", expanded: expanded, fullWidth: true) {
                                expanded.toggle()
                            }
                            .controlID("board-dossier-toggle-log").id("log")
                            SectionFold(expanded: expanded) {
                                Text(verbatim: data.redactedLog)
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(Theme.ink2).textSelection(.enabled).lineSpacing(3)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .padding(.bottom, 10).controlID("board-dossier-log")
                            }
                        }
                        .padding(.horizontal, 11).insetWell(radius: 8)
                    }
                }
                .padding(20).frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: expanded) { if expanded { reader.scrollTo("log", anchor: .top) } }
        }
    }

    private func section(_ title: String, _ text: AttributedString, _ key: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).ui(13.5, .semibold)
            Text(text).ui(13, .regular, Theme.ink2).lineSpacing(5)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .controlID("board-dossier-" + key)
    }

    private func read() async {
        failure = nil
        do {
            let result = try await load(id)
            if !Task.isCancelled { dossier = result }
        } catch {
            if !Task.isCancelled { failure = error.localizedDescription }
        }
    }
}
