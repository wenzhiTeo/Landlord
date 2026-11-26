import PortScopeCore
import SwiftUI

struct PortRowView: View {
    let service: PortService
    let isExpanded: Bool
    let isRestarting: Bool
    let isSaved: Bool
    let restartability: Restartability
    let stopPhase: StopPhase
    let theme: PortScopeTheme
    let l10n: L10n

    let onToggleExpand: () -> Void
    let onOpenBrowser: (Int?) -> Void
    let onOpenFinder: () -> Void
    let onOpenTerminal: () -> Void
    let onCopyCommand: () -> Void
    let onCopyCWD: () -> Void
    let onSaveService: () -> Void
    let onRestart: () -> Void
    let onStop: () -> Void
    let onPromptForceKill: () -> Void
    let onConfirmForceKill: () -> Void
    let onCancelForceKill: () -> Void

    @State private var isHovering: Bool = false

    private var cardBg: Color {
        stopPhase.isRedAlert ? theme.dangerSoft : theme.cardBackground
    }

    private var cardBorder: Color {
        if stopPhase.isRedAlert { return theme.dangerBorder }
        return isHovering ? theme.accent.opacity(0.45) : theme.border
    }

    private var isBusy: Bool {
        stopPhase.isBusy || isRestarting
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Primary compact single-line row
            HStack(alignment: .center, spacing: 8) {
                Button(action: onToggleExpand) {
                    HStack(alignment: .center, spacing: 8) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundColor(theme.mutedText)
                            .frame(width: 10)

                        // Crisp non-wrapping port pills (no locale comma separators!)
                        portBadges
                            .layoutPriority(2)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Text(verbatim: service.displayName)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundColor(stopPhase.isRedAlert ? theme.danger : theme.primaryText)
                                    .lineLimit(1)
                                    .truncationMode(.tail)

                                if service.isLANVisible {
                                    Text(l10n.lanBadge)
                                        .font(.system(size: 9.5, weight: .medium))
                                        .foregroundColor(theme.warning)
                                        .lineLimit(1)
                                        .fixedSize(horizontal: true, vertical: false)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1.5)
                                        .background(theme.warningSoft)
                                        .cornerRadius(4)
                                        .help(l10n.lanBadgeTooltip)
                                        .layoutPriority(1)
                                }
                            }

                            HStack(spacing: 5) {
                                Text(verbatim: service.processName)
                                    .font(.system(size: 11))
                                    .foregroundColor(theme.secondaryText)
                                    .lineLimit(1)
                                    .truncationMode(.tail)

                                Text("·")
                                    .font(.system(size: 11))
                                    .foregroundColor(theme.mutedText)

                                Text(verbatim: service.formattedUptime)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(theme.mutedText)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .layoutPriority(1)

                                if !service.canStop {
                                    Text(l10n.readOnlyTag)
                                        .font(.system(size: 10))
                                        .foregroundColor(theme.mutedText)
                                        .lineLimit(1)
                                        .fixedSize(horizontal: true, vertical: false)
                                }
                            }
                        }
                        .frame(minWidth: 60, alignment: .leading)

                        Spacer(minLength: 4)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                actionButtons
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            // Inline secondary confirmation bar for SIGKILL
            if stopPhase == .confirmingForceKill {
                Divider().background(theme.dangerBorder)
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                        .foregroundColor(theme.danger)
                    Text(verbatim: l10n.confirmForceKillPrompt(pid: service.pid))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(theme.danger)
                        .lineLimit(1)
                    Spacer()
                    Button(l10n.cancel) {
                        onCancelForceKill()
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(theme.secondaryText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(theme.cardBackground)
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(theme.border, lineWidth: 1))
                    .cornerRadius(5)
                    .buttonStyle(.plain)

                    Button(l10n.confirmKill) {
                        onConfirmForceKill()
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(theme.danger)
                    .cornerRadius(5)
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
            }

            // Expanded detail drawer
            if isExpanded {
                Divider().background(theme.border)
                detailDrawer
            }
        }
        .background(cardBg)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(cardBorder, lineWidth: 1)
        )
        .cornerRadius(8)
        .onHover { hovering in
            isHovering = hovering
        }
    }

    /// Clean, single-line port pills:
    /// - 1 port: `:3000`
    /// - 2 ports (e.g. Vite + HMR): `:5173` `:24678`
    /// - 3+ ports (e.g. Docker 5 ports): `:8080` `+4` (hover shows all ports; expand lists each clickable port)
    @ViewBuilder
    private var portBadges: some View {
        let count = service.endpoints.count
        let displayed: [ListeningEndpoint] = count == 2 ? service.endpoints : Array(service.endpoints.prefix(1))
        let overflowCount = max(0, count - displayed.count)

        HStack(spacing: 4) {
            ForEach(displayed) { endpoint in
                Text(verbatim: ":\(endpoint.port)")
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(stopPhase.isRedAlert ? theme.danger : theme.accent)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(stopPhase.isRedAlert ? theme.dangerSoft : theme.accentSoft)
                    .cornerRadius(5)
            }
            if overflowCount > 0 {
                Text(verbatim: "+\(overflowCount)")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(theme.secondaryText)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 3)
                    .background(theme.elevatedBackground)
                    .cornerRadius(5)
                    .help(l10n.allPortsTooltip(service.ports))
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder
    private var actionButtons: some View {
        HStack(spacing: 2) {
            IconActionButton(
                systemName: "safari",
                helpText: l10n.openBrowserTooltip(port: service.primaryPort),
                theme: theme,
                action: { onOpenBrowser(nil) }
            )

            IconActionButton(
                systemName: "folder",
                helpText: service.cwd != nil ? l10n.openFinderTooltip : l10n.noCwdTooltip,
                isDisabled: service.cwd == nil,
                theme: theme,
                action: onOpenFinder
            )

            IconActionButton(
                systemName: "terminal",
                helpText: service.cwd != nil ? l10n.openTerminalTooltip : l10n.noCwdTooltip,
                isDisabled: service.cwd == nil,
                theme: theme,
                action: onOpenTerminal
            )

            IconActionButton(
                systemName: "doc.on.doc",
                helpText: l10n.copyCommandTooltip,
                theme: theme,
                action: onCopyCommand
            )

            // Save & Restart buttons for developer services
            if service.category == .devService {
                IconActionButton(
                    systemName: isSaved ? "star.fill" : "star",
                    helpText: isSaved ? l10n.savedServiceTooltip : l10n.saveServiceTooltip,
                    tint: isSaved ? theme.warning : nil,
                    theme: theme,
                    action: onSaveService
                )

                if isRestarting {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.7)
                        .frame(width: 22, height: 22)
                } else {
                    IconActionButton(
                        systemName: "arrow.triangle.2.circlepath",
                        helpText: restartability.command.map { l10n.restartTooltip(command: $0) }
                            ?? (restartability.reason(language: l10n.lang) ?? ""),
                        isDisabled: !restartability.isRestartable || isBusy,
                        tint: restartability.isRestartable ? theme.accent : theme.mutedText,
                        theme: theme,
                        action: onRestart
                    )
                }
            }

            // Stop / Force Kill control
            if stopPhase == .stopping || stopPhase == .forceKilling {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.7)
                    .frame(width: 22, height: 22)
            } else if stopPhase == .timedOutAwaitingForceKill || stopPhase == .confirmingForceKill {
                Button(action: onPromptForceKill) {
                    Text(l10n.forceKillButton)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(theme.danger)
                        .cornerRadius(5)
                }
                .buttonStyle(.plain)
                .help(l10n.forceKillTooltip)
            } else {
                IconActionButton(
                    systemName: "stop.circle",
                    helpText: service.canStop ? l10n.stopTooltip : (service.cannotStopReason(language: l10n.lang) ?? ""),
                    isDisabled: !service.canStop || isBusy,
                    tint: service.canStop ? theme.danger : theme.mutedText,
                    theme: theme,
                    action: onStop
                )
            }
        }
    }

    @ViewBuilder
    private var detailDrawer: some View {
        VStack(alignment: .leading, spacing: 8) {
            detailBlock(title: l10n.fullCommandTitle, copyAction: onCopyCommand) {
                Text(verbatim: service.command)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(theme.primaryText)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(7)
                    .background(theme.elevatedBackground)
                    .cornerRadius(6)
            }

            if let parentCommand = service.parentCommand {
                detailBlock(title: l10n.parentCommandTitle(ppid: service.ppid), copyAction: nil) {
                    Text(verbatim: parentCommand)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundColor(theme.secondaryText)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(6)
                        .background(theme.elevatedBackground)
                        .cornerRadius(6)
                }
            }

            if case .restartable(let restartCmd, _, .parentSupervisor) = restartability,
               restartCmd != service.command {
                detailBlock(title: l10n.restartCommandPreview, copyAction: nil) {
                    Text(verbatim: restartCmd)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundColor(theme.accent)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            detailBlock(
                title: l10n.cwdTitle,
                copyAction: service.cwd != nil ? onCopyCWD : nil
            ) {
                if let cwd = service.cwd {
                    Text(verbatim: cwd)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(theme.primaryText)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(l10n.cwdUnavailable)
                        .font(.system(size: 11))
                        .foregroundColor(theme.mutedText)
                }
            }

            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(l10n.processIdentityTitle)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(theme.mutedText)
                    Text(verbatim: "PID \(service.pid) · PGID \(service.pgid)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(theme.secondaryText)
                        .textSelection(.enabled)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(l10n.listenAddressesTitle)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(theme.mutedText)
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(service.endpoints) { endpoint in
                            HStack(spacing: 6) {
                                Button(action: { onOpenBrowser(endpoint.port) }) {
                                    Text(verbatim: endpoint.displayAddress)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundColor(theme.accent)
                                }
                                .buttonStyle(.plain)
                                .help(l10n.openBrowserTooltip(port: endpoint.port))

                                if endpoint.isLANVisible {
                                    Text("LAN")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundColor(theme.warning)
                                        .padding(.horizontal, 4)
                                        .padding(.vertical, 1)
                                        .background(theme.warningSoft)
                                        .cornerRadius(3)
                                }
                            }
                        }
                    }
                }
                Spacer()
            }

            HStack(spacing: 10) {
                if let reason = service.cannotStopReason(language: l10n.lang) {
                    Label(reason, systemImage: "lock.fill")
                        .font(.system(size: 10.5))
                        .foregroundColor(theme.mutedText)
                } else if case .failed(let message) = stopPhase {
                    Label(message, systemImage: "exclamationmark.circle.fill")
                        .font(.system(size: 10.5))
                        .foregroundColor(theme.danger)
                }
                Spacer()
                if service.canStop && !isBusy && stopPhase != .confirmingForceKill {
                    Button(action: onPromptForceKill) {
                        Label(l10n.forceKillDetailLabel, systemImage: "bolt.fill")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(theme.danger)
                    }
                    .buttonStyle(.plain)
                    .help(l10n.forceKillTooltip)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(theme.cardBackground.opacity(0.6))
    }

    @ViewBuilder
    private func detailBlock<Content: View>(
        title: String,
        copyAction: (() -> Void)?,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(verbatim: title)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(theme.mutedText)
                Spacer()
                if let copyAction {
                    Button(action: copyAction) {
                        Label(l10n.copyButton, systemImage: "doc.on.doc")
                            .font(.system(size: 10))
                            .foregroundColor(theme.accent)
                    }
                    .buttonStyle(.plain)
                }
            }
            content()
        }
    }
}

struct IconActionButton: View {
    let systemName: String
    let helpText: String
    var isDisabled: Bool = false
    var tint: Color? = nil
    let theme: PortScopeTheme
    let action: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(
                    isDisabled
                        ? theme.mutedText.opacity(0.42)
                        : (tint ?? (isHovered ? theme.accent : theme.secondaryText))
                )
                .frame(width: 22, height: 22)
                .background(
                    isHovered && !isDisabled
                        ? theme.elevatedBackground
                        : Color.clear
                )
                .cornerRadius(5)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .help(helpText)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}
