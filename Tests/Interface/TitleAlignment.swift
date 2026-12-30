import AppKit
import SwiftUI
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

extension InterfaceChecks {
    func testTitleAlignment() async throws {
        let agents = Scenes.legacyConfig.agents
        let origins = agents.map { WorkSource($0.client, "window-1") } + [WorkSource(.codex, "window-2")]
        for count in 0...origins.count {
            let slot = NSHostingView(rootView: ClientLine(sources: Array(origins.prefix(count)), agents: agents, aligned: true))
            try require(slot.fittingSize == CGSize(width: 36, height: 20), "Emblem slot moved for \(count) sources")
        }
        try checkClientGrid(Array(origins.prefix(3)), side: 22, positions: [(0, 9), (25, 9), (50, 9)])
        try checkClientGrid(Array(origins.prefix(4)), side: 18, positions: [(16, 0), (38, 0), (16, 22), (38, 22)])

        // Use the same glyphs in every real row so the side bearings and ink are comparable.
        let sample = "定时任务与工作总结优化"
        let reference = NSHostingView(rootView: Text(sample).ui(13.5, .semibold)).fittingSize
        func task(_ state: WorkState, _ clients: [WorkClient]) throws -> [WorkEvent] {
            var update = WorkUpdate()
            update.id = "\(state.rawValue)-\(clients.count)"
            update.project = "Meridian"
            update.title = sample
            update.note = "整理好了，正在逐项核对。"
            var history = [WorkEvent]()
            for (index, client) in clients.enumerated() {
                update.client = client
                update.conversation = "window-\(index)"
                update.state = client == .codex ? state : .working
                var event = try update.event(after: history, at: Scenes.now.addingTimeInterval(Double(index - clients.count)), workflow: Scenes.legacyConfig.workflow)
                event.id = Int64(clients.count * 10 + index)
                history.append(event)
            }
            return history
        }

        let model = Scenes.make()
        model.navigate(.pipeline)
        let controller = DashboardWindow(model)
        let window = controller.window
        defer { window.close() }
        controller.show(activate: false)
        window.setContentSize(Capture.wide)
        Capture.isolatePointer(in: window)
        model.delivery.visible = false
        var glyphSize: CGSize?
        for (tab, state) in [(DeliveryTab.timeline, WorkState.working), (.timeline, .needsYou),
                             (.timeline, .done), (.history, .done), (.digest, .done)] {
            let key = tab == .timeline ? "queue" : tab == .history ? "history" : "digest"
            let rows = try [task(state, [.codex]), task(state, [.antigravity, .codex]), task(state, origins.map(\.client))]
            model.delivery.data = FactorySnapshot(rows)
            model.delivery.tab = tab
            try await Capture.settle(window)
            if tab == .timeline && state == .done { try await Capture.click(window, "today-fold") }
            // The queue animates inserted rows for 320 ms. The first 310 ms settle can still catch fading glyphs.
            if tab == .timeline { try await Capture.settle(window) }
            guard let view = window.contentView else { throw Problem("Missing pipeline window") }
            let image = try Capture.raster(view)
            var titles = [CGRect](), emblems = [CGRect]()
            for row in rows {
                let id = row[0].taskID
                guard let label = Capture.frame(window, "work-title-" + id),
                      let button = Capture.frame(window, key + "-" + id) else { throw Problem("Missing \(key)-\(id)") }
                try require(abs(label.minX - button.minX - 46) < 0.5 && abs(label.width - reference.width) <= 0.5 &&
                            abs(label.height - reference.height) <= 0.5, "\(id) title \(label), row \(button), 13.5pt \(reference)")
                let ink = try boundsOfInk(image, label)
                if let glyphSize {
                    try require(ink.size == glyphSize, "\(id) title ink changed from \(glyphSize) to \(ink.size)")
                }
                glyphSize = ink.size
                titles.append(ink)
                let slot = CGRect(x: button.minX, y: label.midY - 10, width: row.count == 1 ? 36 : 18, height: 20)
                emblems.append(try boundsOfInk(image, slot, logo: true))
            }
            try require(titles.allSatisfy { abs(titles[0].minX - $0.minX) / 2 < 0.5 }, "\(key) title origins \(titles)")
            try require(emblems[0].width >= emblems[1].width * 1.2 && emblems[0].height >= emblems[1].height * 1.2,
                        "\(key) single/paired Codex ink \(emblems)")
            print("PASS Titles 2× · \(key) \(state.rawValue) · x \(titles.map(\.minX)) · 13.5pt \(reference) · logos \(emblems.map(\.size)) px")
        }
    }

    // Compare full alpha masks. Gradient color rounding depends on the canvas origin.
    private func checkClientGrid(_ sources: [WorkSource], side: Int, positions: [(Int, Int)]) throws {
        func render(_ view: some View) throws -> CGImage {
            let renderer = ImageRenderer(content: view.environment(\.displayScale, 2))
            renderer.scale = 2
            guard let image = renderer.cgImage else { throw Problem("Missing emblem image") }
            return image
        }
        let slot = try render(ClientLine(sources: sources, agents: Scenes.legacyConfig.agents, aligned: true))
        try require(slot.width == 72 && slot.height == 40, "Incorrect client slot")
        var visible = 0
        for (source, position) in zip(sources, positions) {
            let rect = CGRect(x: position.0, y: position.1, width: side, height: side)
            guard let part = slot.cropping(to: rect) else { throw Problem("Missing \(source.client.name)") }
            let mark = ClientEmblem(agent: Scenes.legacyConfig.agents.identity(source.client), size: CGFloat(side) / 2)
            let single = try BrandChecks.pixels(render(mark)).map(\.a)
            let grouped = try BrandChecks.pixels(part).map(\.a)
            try require(single.contains { $0 > 0 } && grouped == single, "Obscured \(source.client.name) at \(rect)")
            visible += single.count { $0 > 0 }
        }
        let painted = try BrandChecks.pixels(slot).count { $0.a > 0 }
        try require(painted == visible, "Opaque backing behind client marks")
        print("PASS Emblems 2× · \(sources.count) complete \(side)px marks · transparent gaps · 36 × 20 pt")
    }

    // Scan the actual 2× bitmap, excluding the breathing background and the second brand.
    private func boundsOfInk(_ image: NSBitmapImageRep, _ rect: CGRect, logo: Bool = false) throws -> CGRect {
        var ink = CGRect.null
        var pixel = [Int](repeating: 0, count: image.samplesPerPixel)
        for y in Int(rect.minY * 2)..<Int(rect.maxY * 2) {
            for x in Int(rect.minX * 2)..<Int(rect.maxX * 2) {
                image.getPixel(&pixel, atX: x, y: y)
                if logo ? pixel[2] - pixel[0] > 45 : max(pixel[0], pixel[1], pixel[2]) < 142 {
                    ink = ink.union(CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
        }
        try require(!ink.isNull, "No \(logo ? "brand" : "title") pixels in \(rect)")
        return ink
    }
}
