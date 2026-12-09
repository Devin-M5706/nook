import AppKit

MainActor.assumeIsolated {
    // `Nook --snapshot <dir>`: render every island mode to PNG with sample data and exit.
    let args = CommandLine.arguments
    if let i = args.firstIndex(of: "--snapshot") {
        guard i + 1 < args.count else {
            FileHandle.standardError.write("usage: Nook --snapshot <dir>\n".data(using: .utf8)!)
            exit(2)
        }
        _ = NSApplication.shared
        SnapshotRenderer.run(outputDir: URL(fileURLWithPath: args[i + 1], isDirectory: true))
        exit(0)
    }

    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    // A staging build made with NOOK_STAGING_DOCK=1 shows in the Dock, so UI-testing tools
    // that only list regular apps can drive it. Every other build is menu-bar only.
    let dock = Bundle.main.object(forInfoDictionaryKey: "NookStagingDockIcon") as? Bool == true
    app.setActivationPolicy(dock ? .regular : .accessory)
    app.run()
}
