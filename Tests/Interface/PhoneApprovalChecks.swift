import AppKit
import WebKit
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

extension InterfaceChecks {
    func testPhoneApproval(_ work: URL) async throws {
        let profile = work.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: profile) }
        _ = try AgentFixture.install(at: profile)
        let tool = profile.appending(path: ".local/bin/tailscale")
        let stub = #"""
        #!/bin/sh
        [ "$*" = 'status --json' ] || exit 1
        echo '{"BackendState":"Running","Self":{"DNSName":"meridian.example.ts.net."}}'
        """#
        try stub.write(to: tool, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tool.path)
        let model = Workspace(profile: profile, root: profile, actions: Scenes.inertConversations)
        let server = model.phone, center = model.approvals
        server.port = UInt16(ProcessInfo.processInfo.environment["MERIDIAN_TEST_PORT"]!)!
        model.config.save { $0 = Scenes.legacyConfig }
        for title in ["切换交付看板与任务详情", "优化应用广场卡片"] {
            var task = WorkUpdate()
            task.project = "Meridian"
            task.title = title
            task.client = .codex
            try center.ledger!.append(task)
        }
        await model.delivery.reload().value
        try require(model.delivery.activeCount == 2, "两端没有读到同一份任务")
        let controller = DashboardWindow(model)
        let window = showIdleWindow(controller)
        let root = window.contentView!.superview!
        defer { server.stop(); window.close() }
        model.navigate(.pipeline)
        model.delivery.tab = .timeline
        try await waitForControl(window, "approval-phone")
        try await Capture.click(window, "approval-phone")
        try require(!server.enabled, "打开手机面板不应开启监听")
        try Capture.save(root, work, "wave3-phone-off")
        try await Capture.click(window, "phone-enable")
        try await waitForControl(window, "phone-renew") { !server.network.isEmpty || !server.issue.isEmpty }
        try require(server.network.contains("meridian.example.ts.net"), "未读到隔离的网络状态 · " + server.issue)
        try await Capture.settle(window)
        try Capture.save(root, work, "wave3-phone-on")

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let page = WKWebView(frame: .init(x: 0, y: 0, width: 390, height: 844), configuration: config)
        page.customUserAgent = "Mozilla/5.0 (iPhone)"
        defer { page.stopLoading() }
        page.load(URLRequest(url: URL(string: "http://127.0.0.1:\(server.port)/")!))
        func wait(_ condition: String) async throws {
            let until = ContinuousClock.now + .seconds(8)
            while try await page.evaluateJavaScript(condition) as? Bool != true {
                try require(ContinuousClock.now < until, "手机页面状态未就绪 · " + condition)
                try await Task.sleep(for: .milliseconds(40))
            }
        }
        func save(_ name: String) async throws {
            try await Task.sleep(for: .milliseconds(150))
            try await wait("document.documentElement.scrollWidth<=390")
            let shot = WKSnapshotConfiguration()
            shot.snapshotWidth = NSNumber(value: 780 / (NSScreen.main?.backingScaleFactor ?? 1))
            let image = try await page.takeSnapshot(configuration: shot)
            let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
            try CaptureWriter.enqueue(rep, url: work.appending(path: name + ".png"), name: name, width: 780, height: 1688)
        }
        try await wait("document.querySelector('form')?.hidden===false")
        try await save("wave3-mobile-pair")
        _ = try await page.evaluateJavaScript("document.querySelector('input').value='\(server.code)';document.querySelector('form').requestSubmit()")
        try await wait("document.body.innerText.includes('请在 Mac 上允许该设备')")
        try await waitForControl(window, "phone-allow")
        try await Capture.settle(window)
        try Capture.save(root, work, "wave3-phone-confirm")
        try await save("wave3-mobile-wait")
        try await Capture.click(window, "phone-allow")
        let device = server.devices[0]
        try require(device.allowed, "未接受设备")
        try Capture.save(root, work, "wave3-phone-paired")
        try await wait("document.body.innerText.includes('切换交付看板')")
        let client = center.client!
        let session = try await client.open()
        let run = Task { try await center.prompt(session.id, "连续审批", source: "Antigravity", access: .confirm) { _ in } }
        try await wait("document.querySelectorAll('article').length===2 && document.body.innerText.includes('U+200B 隐藏字符')")
        try await wait("document.body.innerText.includes('--force-with-lease --delete')")
        try await save("wave3-mobile-approvals")
        _ = try await page.evaluateJavaScript("document.querySelector('summary').click()")
        try await save("wave3-mobile-full")
        _ = try await page.evaluateJavaScript("document.querySelector('article button').click()")
        try await wait("document.querySelector('article button')?.disabled===true")
        try await waitForControl(window, "phone-enable") { center.items[0].status == .sending }
        try Data().write(to: client.workspace.appending(path: "continue"))
        try await wait("document.querySelectorAll('article').length===1 && document.querySelector('output').textContent.startsWith('已批准')")
        _ = try await page.evaluateJavaScript("document.querySelector('article button:last-child').click()")
        try await wait("document.querySelectorAll('article').length===0 && document.querySelector('output').textContent.startsWith('已拒绝')")
        try await run.value
        try require(center.items.map(\.status) == [.approved, .rejected], "手机裁决未回到同一中心")
        try await save("wave3-mobile-receipt")
        try await Capture.click(window, "phone-revoke-" + device.id)
        try await wait("document.body.innerText.includes('连接已撤销')")
        try await Capture.click(window, "phone-enable")
        try require(!server.enabled && server.devices.isEmpty, "关闭没有断开手机")
        await client.shutdown()
        print("PASS Mobile · 2× WebKit loopback HTML, Mac controls, paired phone approval, rejection and revoke")
    }
}
