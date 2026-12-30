import AppKit
import Instrument

extension ResidentApp {
    func installAppMenu() {
        let main = NSMenu()
        let menu = NSMenu(title: "Meridian")
        main.addItem(withTitle: "Meridian", action: nil, keyEquivalent: "").submenu = menu
        menu.addItem(withTitle: "关于 Meridian", action: #selector(showAbout), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "打开主窗口", action: #selector(openMain), keyEquivalent: "o").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出 Meridian", action: #selector(quit), keyEquivalent: "q").target = self
        NSApp.mainMenu = main
    }

    @objc func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [.applicationName: "Meridian"])
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.last, url.scheme == "meridian", let name = url.host,
              let message = Message.destination(url) else { return }
        if name == "accounts" { link.request(.check) }
        link.open(message)
    }

    @objc func openMain() {
        guard control == nil, !terminating else { return }
        menuWindow?.close()
        let page = Message.destination(WorkbenchConfig.current.home)?.page
        link.open(Message(.open, page, id: "home"))
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openMain()
        return true
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        // A focus handoff during close must never enqueue a replacement window.
        guard control == nil, menuWindow?.isVisible != true, link.running, !link.closing else { return }
        link.notify(Message(.open, id: "focus"))
    }

    @objc func quit() {
        // AppKit runs a nested event loop for terminateLater. Leave the pipe's main-queue
        // callback first so the child's exit notification and the timeout can both run.
        NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard link.running else { return .terminateNow }
        terminating = true
        link.close()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.finishTermination() }
        return .terminateLater
    }

    func openConversation(_ id: Int64, fallback: Message?) {
        menuWindow?.close()
        if control == nil && !sampled,
           let event = data.tasks.first(where: { $0.id == id }), event.client.profile?.adapter == .codex, event.client.profile?.enabled == true,
           let link = CodexLink(event.source.conversation) {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.open(link.url, configuration: config) { @Sendable _, _ in
                Task { @MainActor in
                    if let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.codex")
                        .first(where: { !$0.isTerminated }) {
                        if app.isHidden { app.unhide() }
                        app.activate(options: .activateAllWindows)
                    }
                }
            }
            return
        }
        if let fallback { link.open(fallback) }
    }

    func tickAutoQuota() {
        guard control == nil, !sampled, !terminating else { return }
        if quota.shouldRefresh(accounts: data.accounts, loaded: accountRead != .distantPast) {
            link.request(.refresh, page: .accounts, id: "auto")
        }
    }

    func finishTermination() {
        guard terminating else { return }
        terminating = false
        NSApp.reply(toApplicationShouldTerminate: true)
    }
}
