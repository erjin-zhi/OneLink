import AppKit
import ServiceManagement
import LinkCore

let app = NSApplication.shared
_ = app.setActivationPolicy(.accessory)
let args = Array(CommandLine.arguments.dropFirst())

if args.first == "--status" {
    let panels = Panel.current(), ids = panels.map(\.id)
    let layout = LinkLayout.read(localScreens: ids)
    if Bundle.main.bundleURL.pathExtension == "app" {
        switch LoginItem().status {
        case .enabled: print("Login item enabled")
        case .notRegistered, .notFound: print("Login item not registered")
        case .requiresApproval: print("Login item requires approval")
        default: print("Login item unavailable")
        }
    }
    print("Theme \(AppTheme.load().rawValue)")
    print("Menu icon \(UserDefaults.standard.object(forKey: "showMenuBarIcon") as? Bool ?? true)")
    print("Edge glow \(UserDefaults.standard.object(forKey: "showEdgeGlow") as? Bool ?? true)")
    print("Dwell \(DwellTime.load().milliseconds) ms")
    print("Local unlocked \(Panel.sessionAvailable), paused \(UserDefaults.standard.bool(forKey: "paused"))")
    for (index, panel) in panels.enumerated() {
        print("Screen \(index): \(panel.name), \(panel.frame), asleep \(CGDisplayIsAsleep(panel.display))")
    }
    for device in Store.neighbors {
        print("\(device.name) · \(device.manualEdge?.label ?? "自动")")
        for pos in device.positions(in: layout) {
            print("Screen \(ids.firstIndex(of: pos.screenID) ?? -1) · \(pos.edge.label) · \(pos.fraction)")
        }
    }
    exit(0)
}
if let id = Bundle.main.bundleIdentifier,
    NSRunningApplication.runningApplications(withBundleIdentifier: id)
        .contains(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }) {
    if !args.contains("--background") {
        DistributedNotificationCenter.default().postNotificationName(OneLink.revealNotification,
            object: nil, userInfo: nil, deliverImmediately: true)
    }
    exit(0)
}
MainActor.assumeIsolated {
    let controller = OneLink()
    app.delegate = controller
    withExtendedLifetime(controller) { app.run() }
}
