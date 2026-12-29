import AppKit

let application = NSApplication.shared
application.setActivationPolicy(.accessory)
application.appearance = NSAppearance(named: .aqua)
let delegate = DashboardApp()
application.delegate = delegate
application.run()
