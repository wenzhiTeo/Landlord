import AppKit
import PortScopeCore
import SwiftUI

struct MenuBarPopoverView: View {
    @ObservedObject var viewModel: PortScopeViewModel
    @Environment(\.colorScheme) private var systemColorScheme

    private var l10n: L10n { viewModel.l10n }

    private var theme: PortScopeTheme {
        let resolved: ColorScheme
        switch viewModel.theme {
        case .light: resolved = .light
        case .dark: resolved = .dark
        case .system: resolved = systemColorScheme
        }
        return PortScopeTheme(colorScheme: resolved)
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().background(theme.border)

            if viewModel.showingSettings {
                settingsPanel
            } else {
                tabBar
                Divider().background(theme.border)
                toolbar
                Divider().background(theme.border)
                if viewModel.selectedTab == .running {
                    serviceListContent
                } else {
                    SavedServicesView(viewModel: viewModel, theme: theme)
                }
            }

            Divider().background(theme.border)
            footerBar
        }
        .frame(width: 516, height: 560)
        .background(theme.pageBackground)
        .background(
            PopoverVisibilityObserver {
                viewModel.onMenuOpened()
            }
        )
        .preferredColorScheme(viewModel.preferredColorScheme)
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "server.rack")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(theme.accent)

            Text("PortScope")
                .font(.system(size: 13.5, weight: .bold))
                .foregroundColor(theme.primaryText)

            Text(verbatim: l10n.devCountBadge(viewModel.devServiceCount))
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(theme.accent)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(theme.accentSoft)
                .cornerRadius(10)

            if viewModel.isScanning {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.7)
            }

            Spacer()

            Button(action: {
                viewModel.language = (viewModel.language == .english) ? .chinese : .english
            }) {
                Text(viewModel.language == .english ? "EN" : "中")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(theme.secondaryText)
                    .frame(width: 28, height: 26)
                    .background(theme.cardBackground)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(theme.border, lineWidth: 1))
                    .cornerRadius(6)
            }
            .buttonStyle(.plain)
            .help(viewModel.language == .english ? "Switch to 中文" : "Switch to English")

            Button(action: { viewModel.refresh() }) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(theme.secondaryText)
                    .frame(width: 26, height: 26)
                    .background(theme.cardBackground)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(theme.border, lineWidth: 1))
                    .cornerRadius(6)
            }
            .buttonStyle(.plain)
            .keyboardShortcut("r", modifiers: .command)
            .disabled(viewModel.isScanning)
            .help(l10n.refreshTooltip)

            Button(action: { viewModel.showingSettings.toggle() }) {
                Image(systemName: viewModel.showingSettings ? "xmark" : "gearshape")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(viewModel.showingSettings ? theme.accent : theme.secondaryText)
                    .frame(width: 26, height: 26)
                    .background(viewModel.showingSettings ? theme.accentSoft : theme.cardBackground)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(theme.border, lineWidth: 1))
                    .cornerRadius(6)
            }
            .buttonStyle(.plain)
            .help(viewModel.showingSettings ? l10n.backToListTooltip : l10n.settingsTooltip)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(theme.cardBackground)
    }

    // MARK: - Running / Saved Tab Switcher

    private var tabBar: some View {
        HStack(spacing: 6) {
            tabPill(
                tab: .running,
                title: l10n.tabRunning,
                count: viewModel.devOnly ? viewModel.devServiceCount : viewModel.totalServiceCount,
                systemImage: "dot.radiowaves.left.and.right"
            )
            tabPill(
                tab: .saved,
                title: l10n.tabSaved,
                count: viewModel.savedServices.count,
                systemImage: "star.fill"
            )
            Spacer()
            if viewModel.selectedTab == .saved {
                Button(action: { viewModel.beginAddSavedService() }) {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 10.5, weight: .bold))
                        Text(l10n.addSavedServiceButton)
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(theme.accent)
                    .cornerRadius(6)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(theme.cardBackground.opacity(0.75))
    }

    private func tabPill(tab: PopoverTab, title: String, count: Int, systemImage: String) -> some View {
        let isSelected = viewModel.selectedTab == tab
        return Button(action: { viewModel.selectedTab = tab }) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: 10.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                Text(verbatim: "\(count)")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(isSelected ? theme.accent.opacity(0.18) : theme.elevatedBackground)
                    .cornerRadius(8)
            }
            .foregroundColor(isSelected ? theme.accent : theme.secondaryText)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(isSelected ? theme.accentSoft : Color.clear)
            .overlay(
                RoundedRectangle(cornerRadius: 7)
                    .stroke(isSelected ? theme.accent.opacity(0.35) : Color.clear, lineWidth: 1)
            )
            .cornerRadius(7)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Search & Filter Toolbar

    private var toolbar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5))
                    .foregroundColor(theme.mutedText)

                TextField(l10n.searchPlaceholder, text: $viewModel.searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundColor(theme.primaryText)

                if !viewModel.searchText.isEmpty {
                    Button(action: { viewModel.searchText = "" }) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11.5))
                            .foregroundColor(theme.mutedText)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(theme.cardBackground)
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(theme.border, lineWidth: 1))
            .cornerRadius(7)

            if viewModel.selectedTab == .running {
                Toggle(isOn: $viewModel.devOnly) {
                    Text(l10n.devOnlyToggle)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(theme.primaryText)
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .fixedSize()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(theme.pageBackground)
    }

    // MARK: - Running Service List

    private var serviceListContent: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                if let error = viewModel.lastError {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(theme.danger)
                        Text(error)
                            .font(.system(size: 11.5))
                            .foregroundColor(theme.danger)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(theme.dangerSoft)
                    .cornerRadius(8)
                }

                if viewModel.devOnly {
                    devOnlySection
                } else {
                    allServicesSections
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
    }

    @ViewBuilder
    private var devOnlySection: some View {
        let devServices = viewModel.filteredDevServices

        if devServices.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: viewModel.searchText.isEmpty ? "checkmark.circle" : "magnifyingglass")
                    .font(.system(size: 24))
                    .foregroundColor(theme.mutedText)
                Text(viewModel.searchText.isEmpty ? l10n.noDevServicesTitle : l10n.noSearchMatchInDev)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(theme.secondaryText)

                if viewModel.hiddenSearchMatchCount > 0 {
                    Button(l10n.hiddenMatchesPrompt(viewModel.hiddenSearchMatchCount)) {
                        viewModel.devOnly = false
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(theme.accent)
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 44)
        } else {
            ForEach(devServices) { service in
                makeRow(for: service)
            }
        }

        let hiddenTotal = viewModel.hiddenContainerCount + viewModel.hiddenSystemCount
        if hiddenTotal > 0 {
            HStack(spacing: 6) {
                Image(systemName: "eye.slash")
                    .font(.system(size: 10.5))
                    .foregroundColor(theme.mutedText)
                Text(l10n.hiddenSummary(containers: viewModel.hiddenContainerCount, system: viewModel.hiddenSystemCount))
                    .font(.system(size: 11))
                    .foregroundColor(theme.mutedText)
                Spacer()
                Button(l10n.showAllButton) {
                    viewModel.devOnly = false
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(theme.accent)
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(theme.elevatedBackground.opacity(0.75))
            .cornerRadius(7)
            .padding(.top, 4)
        }
    }

    @ViewBuilder
    private var allServicesSections: some View {
        let isSearching = !viewModel.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let devList = viewModel.filteredDevServices
        let containerList = viewModel.filteredContainerServices
        let systemList = viewModel.filteredSystemServices

        if devList.isEmpty && containerList.isEmpty && systemList.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 24))
                    .foregroundColor(theme.mutedText)
                Text(l10n.noSearchMatchAll)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(theme.secondaryText)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 44)
        } else {
            collapsibleGroup(
                title: ServiceCategory.devService.title(language: viewModel.language),
                count: devList.count,
                isExpanded: isSearching ? .constant(true) : $viewModel.isDevGroupExpanded,
                services: devList
            )

            if !containerList.isEmpty {
                collapsibleGroup(
                    title: ServiceCategory.container.title(language: viewModel.language),
                    count: containerList.count,
                    isExpanded: isSearching ? .constant(true) : $viewModel.isContainerGroupExpanded,
                    services: containerList
                )
            }

            if !systemList.isEmpty {
                collapsibleGroup(
                    title: ServiceCategory.systemAndApp.title(language: viewModel.language),
                    count: systemList.count,
                    isExpanded: isSearching ? .constant(true) : $viewModel.isSystemGroupExpanded,
                    services: systemList
                )
            }
        }
    }

    @ViewBuilder
    private func collapsibleGroup(
        title: String,
        count: Int,
        isExpanded: Binding<Bool>,
        services: [PortService]
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: { isExpanded.wrappedValue.toggle() }) {
                HStack(spacing: 6) {
                    Image(systemName: isExpanded.wrappedValue ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundColor(theme.mutedText)
                    Text(title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(theme.secondaryText)
                    Text(verbatim: "\(count)")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundColor(theme.mutedText)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(theme.elevatedBackground)
                        .cornerRadius(4)
                    Spacer()
                }
                .padding(.vertical, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded.wrappedValue {
                if services.isEmpty {
                    Text(l10n.noMatchesInGroup)
                        .font(.system(size: 11))
                        .foregroundColor(theme.mutedText)
                        .padding(.leading, 16)
                        .padding(.vertical, 4)
                } else {
                    ForEach(services) { service in
                        makeRow(for: service)
                    }
                }
            }
        }
        .padding(.bottom, 4)
    }

    private func makeRow(for service: PortService) -> some View {
        PortRowView(
            service: service,
            isExpanded: viewModel.expandedPIDs.contains(service.pid),
            isRestarting: viewModel.restartingPIDs.contains(service.pid),
            isSaved: viewModel.isServiceSaved(service),
            restartability: viewModel.restartability(for: service),
            stopPhase: viewModel.stopPhase(for: service.pid),
            theme: theme,
            l10n: l10n,
            onToggleExpand: { viewModel.toggleExpanded(pid: service.pid) },
            onOpenBrowser: { port in viewModel.openInBrowser(service, port: port) },
            onOpenFinder: { viewModel.openInFinder(cwd: service.cwd) },
            onOpenTerminal: { viewModel.openInTerminal(cwd: service.cwd) },
            onCopyCommand: { viewModel.copyCommand(service.command) },
            onCopyCWD: { viewModel.copyCWD(service.cwd) },
            onSaveService: { viewModel.saveRunningService(service) },
            onRestart: { viewModel.restartRunningService(service) },
            onStop: { viewModel.requestStop(service) },
            onPromptForceKill: { viewModel.promptForceKillConfirmation(service) },
            onConfirmForceKill: { viewModel.confirmForceKill(service) },
            onCancelForceKill: { viewModel.cancelForceKill(service) }
        )
    }

    // MARK: - Inline Settings Panel

    private var settingsPanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Language switcher (Default: English)
                VStack(alignment: .leading, spacing: 6) {
                    Text(l10n.languageTitle)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(theme.primaryText)

                    Picker("", selection: $viewModel.language) {
                        ForEach(AppLanguage.allCases) { option in
                            Text(option.displayName).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                // Terminal picker
                VStack(alignment: .leading, spacing: 6) {
                    Text(l10n.terminalTitle)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(theme.primaryText)
                    Text(l10n.terminalSubtitle)
                        .font(.system(size: 11))
                        .foregroundColor(theme.secondaryText)

                    VStack(spacing: 4) {
                        ForEach(TerminalApp.allCases) { app in
                            let installed = app.isInstalled()
                            Button(action: {
                                if installed {
                                    viewModel.terminalApp = app
                                }
                            }) {
                                HStack {
                                    Image(systemName: viewModel.terminalApp == app ? "checkmark.circle.fill" : "circle")
                                        .foregroundColor(viewModel.terminalApp == app ? theme.accent : theme.mutedText)
                                    Text(app.displayName)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundColor(installed ? theme.primaryText : theme.mutedText)
                                    Spacer()
                                    Text(installed ? l10n.installed : l10n.notInstalled)
                                        .font(.system(size: 10.5))
                                        .foregroundColor(installed ? theme.success : theme.mutedText)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(theme.cardBackground)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7)
                                        .stroke(viewModel.terminalApp == app ? theme.accent : theme.border, lineWidth: 1)
                                )
                                .cornerRadius(7)
                            }
                            .buttonStyle(.plain)
                            .disabled(!installed)
                        }
                    }
                }

                // Appearance picker
                VStack(alignment: .leading, spacing: 6) {
                    Text(l10n.themeTitle)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(theme.primaryText)

                    Picker("", selection: $viewModel.theme) {
                        ForEach(AppThemePreference.allCases) { option in
                            Text(option.displayName(language: viewModel.language)).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                // Compliance summary
                VStack(alignment: .leading, spacing: 5) {
                    Text(l10n.complianceTitle)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(theme.primaryText)

                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(l10n.complianceLines, id: \.self) { line in
                            complianceLine(line)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(theme.cardBackground)
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(theme.border, lineWidth: 1))
                    .cornerRadius(7)
                }
            }
            .padding(14)
        }
    }

    private func complianceLine(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "checkmark.shield.fill")
                .font(.system(size: 11))
                .foregroundColor(theme.success)
                .padding(.top, 1)
            Text(text)
                .font(.system(size: 11))
                .foregroundColor(theme.secondaryText)
        }
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack(spacing: 8) {
            if let toast = viewModel.toastMessage {
                Image(systemName: "info.circle.fill")
                    .font(.system(size: 11))
                    .foregroundColor(theme.accent)
                Text(verbatim: toast)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(theme.primaryText)
                    .lineLimit(1)
            } else if let snap = viewModel.snapshot {
                Text(verbatim: l10n.footerStats(total: snap.services.count, durationMs: snap.durationMs))
                    .font(.system(size: 10.5))
                    .foregroundColor(theme.mutedText)
            } else {
                Text(l10n.footerLocalOnly)
                    .font(.system(size: 10.5))
                    .foregroundColor(theme.mutedText)
            }

            Spacer()

            Button(l10n.quitButton) {
                NSApplication.shared.terminate(nil)
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundColor(theme.secondaryText)
            .buttonStyle(.plain)
            .keyboardShortcut("q", modifiers: .command)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(theme.cardBackground)
    }
}

/// Observes the MenuBarExtra popover's NSWindow becoming key so every menu open triggers one on-demand refresh.
private struct PopoverVisibilityObserver: NSViewRepresentable {
    let onOpen: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onOpen: onOpen)
    }

    func makeNSView(context: Context) -> ObserverNSView {
        let view = ObserverNSView()
        view.onAttachWindow = { window in
            context.coordinator.observe(window: window)
        }
        return view
    }

    func updateNSView(_ nsView: ObserverNSView, context: Context) {
        context.coordinator.onOpen = onOpen
    }

    final class ObserverNSView: NSView {
        var onAttachWindow: ((NSWindow?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onAttachWindow?(window)
        }
    }

    final class Coordinator {
        var onOpen: () -> Void
        private weak var observedWindow: NSWindow?
        private var observer: NSObjectProtocol?

        init(onOpen: @escaping () -> Void) {
            self.onOpen = onOpen
        }

        func observe(window: NSWindow?) {
            guard window !== observedWindow else { return }
            if let observer {
                NotificationCenter.default.removeObserver(observer)
                self.observer = nil
            }
            observedWindow = window
            guard let window else { return }

            onOpen()
            observer = NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                self?.onOpen()
            }
        }

        deinit {
            if let observer {
                NotificationCenter.default.removeObserver(observer)
            }
        }
    }
}
