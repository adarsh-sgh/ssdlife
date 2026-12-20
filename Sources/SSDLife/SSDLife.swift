import SwiftUI

@main
struct SSDLife: App {
    @NSApplicationDelegateAdaptor(AppModel.self) private var model

    init() {
        // Exercise the exact signed executable without starting a monitoring session.
        if CommandLine.arguments.contains("--check") {
            do {
                let sample = try Counters.read()
                print("Internal SSD writes: \(sample.bytes) bytes")
                print("Swap-outs: \(sample.swap.map(String.init) ?? "unavailable") pages")
                exit(sample.swap == nil ? 2 : 0)
            } catch {
                print(error.localizedDescription)
                exit(1)
            }
        }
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
