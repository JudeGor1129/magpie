import SwiftUI
import Darwin
import MagpieMobile

@main
struct MagpieApp: App {
    init() {
        let fm = FileManager.default
        let root = (try? fm.url(for: .applicationSupportDirectory,
                                in: .userDomainMask,
                                appropriateFor: nil,
                                create: true))?.appendingPathComponent("Magpie", isDirectory: true)
        if let root {
            try? fm.createDirectory(at: root, withIntermediateDirectories: true)
            setenv("HOME", root.path, 1)
            setenv("XDG_CONFIG_HOME", root.appendingPathComponent(".config").path, 1)
            setenv("XDG_CACHE_HOME", root.appendingPathComponent(".cache").path, 1)
            setenv("XDG_STATE_HOME", root.appendingPathComponent(".local/state").path, 1)
        }
    }

    var body: some Scene {
        WindowGroup { ContentView() }
    }
}
