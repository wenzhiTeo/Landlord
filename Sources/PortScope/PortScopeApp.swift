import AppKit
import PortScopeCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Ensure menu-bar-only behavior (no Dock icon) even when launched via `swift run` or Xcode directly.
        NSApplication.shared.setActivationPolicy(.accessory)
    }
}

@main
struct PortScopeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var viewModel = PortScopeViewModel()

    var body: some Scene {
        MenuBarExtra {
            MenuBarPopoverView(viewModel: viewModel)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "server.rack")
                Text(verbatim: "\(viewModel.devServiceCount)")
                    .monospacedDigit()
            }
            .accessibilityLabel(viewModel.l10n.menuBarAccessibility(devCount: viewModel.devServiceCount))
        }
        .menuBarExtraStyle(.window)
    }
}
