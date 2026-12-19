import SwiftUI
import Darwin
import MagpieMobile

@main
struct MagpieApp: App {
    init() {
        let fm = FileManager.default
        let base = (try? fm.url(for: .applicationSupportDirectory,
                                in: .userDomainMask,
                                appropriateFor: nil,
                                create: true)) ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        let root = base.appendingPathComponent("Magpie", isDirectory: true)
        let cache = root.appendingPathComponent("cache", isDirectory: true)
        let state = root.appendingPathComponent("state", isDirectory: true)

        do {
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            try fm.createDirectory(at: cache, withIntermediateDirectories: true)
            try fm.createDirectory(at: state, withIntermediateDirectories: true)

            // Set these before the first Go call: Go package initialization
            // caches Magpie's paths before BridgeCall(configureStorage, ...) runs.
            setenv("HOME", root.path, 1)
            setenv("XDG_CONFIG_HOME", root.path, 1)
            setenv("XDG_CACHE_HOME", cache.path, 1)
            setenv("XDG_STATE_HOME", state.path, 1)

            var bridgeError: NSError?
            _ = BridgeCall("configureStorage", root.path, &bridgeError)
            if let bridgeError {
                NSLog("Magpie storage setup failed: %@", bridgeError.localizedDescription)
            }
        } catch {
            NSLog("Magpie storage directory creation failed: %@", error.localizedDescription)
        }
    }

    var body: some Scene {
        WindowGroup { ContentView() }
    }
}
