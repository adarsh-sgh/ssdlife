import SwiftUI

@main
struct SSDLife: App {
    @NSApplicationDelegateAdaptor(AppModel.self) private var model

    init() {
        // CLI commands exit before any monitoring session starts.
        if let code = CLI.run(Array(CommandLine.arguments.dropFirst())) { exit(code) }
    }

    var body: some Scene {
        MenuBarExtra {
            Panel(model: model)
        } label: {
            Image(systemName: model.error == nil ? "internaldrive" : "exclamationmark.triangle")
                .accessibilityLabel("SSDLife")

        }
        .menuBarExtraStyle(.window)
    }
}
