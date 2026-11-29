import LandlordCore
import SwiftUI

struct SavedServicesView: View {
    @ObservedObject var viewModel: LandlordViewModel
    let theme: LandlordTheme

    private var l10n: L10n { viewModel.l10n }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if viewModel.editingDraft != nil {
                    editorCard
                }

                let list = viewModel.filteredSavedServices
                if list.isEmpty && viewModel.editingDraft == nil {
                    emptyState
                } else {
                    ForEach(list) { saved in
                        SavedServiceRowCard(
                            saved: saved,
                            running: viewModel.runningMatch(for: saved),
                            conflict: viewModel.portConflict(for: saved),
                            isStarting: viewModel.startingSavedIDs.contains(saved.id),
                            isRestarting: viewModel.restartingSavedIDs.contains(saved.id),
                            output: viewModel.recentOutputs[saved.id.uuidString],
                            isOutputExpanded: viewModel.expandedOutputKeys.contains(saved.id.uuidString),
                            theme: theme,
                            l10n: l10n,
                            onStart: { viewModel.startSavedService(saved) },
                            onRestart: { viewModel.restartSavedService(saved) },
                            onStop: {
                                if let running = viewModel.runningMatch(for: saved) {
                                    viewModel.requestStop(running)
                                }
                            },
                            onOpenBrowser: { port in viewModel.openInBrowser(port: port) },
                            onOpenFinder: { viewModel.openInFinder(cwd: saved.cwd) },
                            onOpenTerminal: { viewModel.openInTerminal(cwd: saved.cwd) },
                            onEdit: { viewModel.beginEditSavedService(saved) },
                            onDelete: { viewModel.deleteSavedService(saved) },
                            onToggleOutput: { viewModel.toggleOutput(forKey: saved.id.uuidString) }
                        )
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "star.square.on.square")
                .font(.system(size: 26))
                .foregroundColor(theme.mutedText)
            Text(l10n.savedEmptyTitle)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(theme.primaryText)
            Text(l10n.savedEmptySubtitle)
                .font(.system(size: 11.5))
                .foregroundColor(theme.secondaryText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)

            Button(action: { viewModel.beginAddSavedService() }) {
                Label(l10n.addSavedServiceButton, systemImage: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(theme.accent)
                    .cornerRadius(7)
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
    }

    @ViewBuilder
    private var editorCard: some View {
        let isEditing = viewModel.editingDraft?.id != nil
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(isEditing ? l10n.formTitleEdit : l10n.formTitleAdd)
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundColor(theme.primaryText)
                Spacer()
                Button(action: { viewModel.cancelEditingSavedService() }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(theme.mutedText)
                }
                .buttonStyle(.plain)
            }

            formField(title: l10n.fieldName) {
                TextField(l10n.fieldNamePlaceholder, text: binding(\.name))
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundColor(theme.primaryText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(theme.elevatedBackground)
                    .cornerRadius(6)
            }

            formField(title: l10n.fieldCwd) {
                HStack(spacing: 6) {
                    TextField(l10n.fieldCwdPlaceholder, text: binding(\.cwd))
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundColor(theme.primaryText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(theme.elevatedBackground)
                        .cornerRadius(6)

                    Button(l10n.browseButton) {
                        viewModel.browseCWDForDraft()
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(theme.accent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(theme.accentSoft)
                    .cornerRadius(6)
                    .buttonStyle(.plain)
                }
            }

            formField(title: l10n.fieldCommand) {
                TextField(l10n.fieldCommandPlaceholder, text: binding(\.command))
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundColor(theme.primaryText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(theme.elevatedBackground)
                    .cornerRadius(6)
            }

            HStack(spacing: 10) {
                formField(title: l10n.fieldPort) {
                    TextField(l10n.fieldPortPlaceholder, text: binding(\.expectedPortText))
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundColor(theme.primaryText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(theme.elevatedBackground)
                        .cornerRadius(6)
                }
                .frame(width: 170)

                Spacer()
            }

            formField(title: l10n.fieldEnv) {
                TextEditor(text: binding(\.environmentText))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(theme.primaryText)
                    .scrollContentBackground(.hidden)
                    .frame(height: 48)
                    .padding(5)
                    .background(theme.elevatedBackground)
                    .cornerRadius(6)
            }

            HStack(spacing: 8) {
                Spacer()
                Button(l10n.cancel) {
                    viewModel.cancelEditingSavedService()
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(theme.secondaryText)
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(theme.elevatedBackground)
                .cornerRadius(6)
                .buttonStyle(.plain)

                Button(l10n.saveButton) {
                    viewModel.commitEditingSavedService()
                }
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 13)
                .padding(.vertical, 5)
                .background(theme.accent)
                .cornerRadius(6)
                .buttonStyle(.plain)
            }
        }
        .padding(11)
        .background(theme.cardBackground)
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(theme.accent.opacity(0.45), lineWidth: 1))
        .cornerRadius(9)
    }

    private func formField<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundColor(theme.secondaryText)
            content()
        }
    }

    private func binding(_ keyPath: WritableKeyPath<SavedServiceDraft, String>) -> Binding<String> {
        Binding(
            get: { viewModel.editingDraft?[keyPath: keyPath] ?? "" },
            set: { newValue in
                viewModel.editingDraft?[keyPath: keyPath] = newValue
            }
        )
    }
}

private struct SavedServiceRowCard: View {
    let saved: SavedService
    let running: PortService?
    let conflict: PortService?
    let isStarting: Bool
    let isRestarting: Bool
    let output: LaunchOutputSnapshot?
    let isOutputExpanded: Bool
    let theme: LandlordTheme
    let l10n: L10n

    let onStart: () -> Void
    let onRestart: () -> Void
    let onStop: () -> Void
    let onOpenBrowser: (Int) -> Void
    let onOpenFinder: () -> Void
    let onOpenTerminal: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void
    let onToggleOutput: () -> Void

    private var isRunning: Bool { running != nil }
    private var isBusy: Bool { isStarting || isRestarting }
    /// Expected port is held by an unrelated process while this service itself is not running.
    private var blockingConflict: PortService? { isRunning ? nil : conflict }
    private var statusColor: Color {
        if isRunning { return theme.success }
        if isBusy { return theme.accent }
        if blockingConflict != nil { return theme.warning }
        return theme.mutedText
    }
    private var statusBackground: Color {
        if isRunning { return theme.success.opacity(0.12) }
        if blockingConflict != nil, !isBusy { return theme.warningSoft }
        return theme.elevatedBackground
    }
    private var hasNonZeroExit: Bool {
        if let code = output?.exitCode, code != 0 { return true }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                // Status dot
                Circle()
                    .fill(isRunning ? theme.success : (hasNonZeroExit ? theme.danger : theme.mutedText.opacity(0.5)))
                    .frame(width: 7, height: 7)

                // Port pill (running live port or muted expected port)
                if let livePort = running?.primaryPort {
                    Text(verbatim: ":\(livePort)")
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(theme.accent)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(theme.accentSoft)
                        .cornerRadius(5)
                } else if let expected = saved.expectedPort {
                    Text(verbatim: ":\(expected)")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundColor(theme.mutedText)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(theme.elevatedBackground)
                        .cornerRadius(5)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(verbatim: saved.name)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(theme.primaryText)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        Text(statusLabel)
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundColor(statusColor)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(statusBackground)
                            .cornerRadius(4)
                    }

                    Text(verbatim: saved.command)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundColor(theme.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .frame(minWidth: 80, alignment: .leading)

                Spacer(minLength: 4)

                // Action controls
                HStack(spacing: 3) {
                    if isBusy {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.75)
                            .frame(width: 24, height: 24)
                    } else if let live = running {
                        IconActionButton(
                            systemName: "safari",
                            helpText: l10n.openBrowserTooltip(port: live.primaryPort),
                            theme: theme,
                            action: { onOpenBrowser(live.primaryPort) }
                        )
                        IconActionButton(
                            systemName: "arrow.triangle.2.circlepath",
                            helpText: l10n.restartButton,
                            tint: theme.accent,
                            theme: theme,
                            action: onRestart
                        )
                        IconActionButton(
                            systemName: "stop.circle",
                            helpText: l10n.stopTooltip,
                            tint: theme.danger,
                            theme: theme,
                            action: onStop
                        )
                    } else {
                        Button(action: onStart) {
                            HStack(spacing: 4) {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 9.5))
                                Text(l10n.startButton)
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            .foregroundColor(.white)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(theme.accent)
                            .cornerRadius(6)
                        }
                        .buttonStyle(.plain)
                    }

                    IconActionButton(
                        systemName: "folder",
                        helpText: l10n.openFinderTooltip,
                        theme: theme,
                        action: onOpenFinder
                    )
                    IconActionButton(
                        systemName: "terminal",
                        helpText: l10n.openTerminalTooltip,
                        theme: theme,
                        action: onOpenTerminal
                    )
                    IconActionButton(
                        systemName: "pencil",
                        helpText: l10n.editButton,
                        theme: theme,
                        action: onEdit
                    )
                    IconActionButton(
                        systemName: "trash",
                        helpText: l10n.deleteButton,
                        tint: theme.mutedText,
                        theme: theme,
                        action: onDelete
                    )
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            // Expected port held by an unrelated process: show who, never offer Stop/Restart on it
            if let blocker = blockingConflict, let port = saved.expectedPort {
                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9.5))
                    Text(verbatim: l10n.portHeldByOther(port: port, name: blocker.displayName, pid: blocker.pid))
                        .font(.system(size: 10.5, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .foregroundColor(theme.warning)
                .padding(.horizontal, 10)
                .padding(.bottom, 5)
            }

            // Secondary path strip + optional in-memory output toggle
            HStack(spacing: 6) {
                Image(systemName: "folder")
                    .font(.system(size: 9.5))
                    .foregroundColor(theme.mutedText)
                Text(verbatim: saved.cwd)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(theme.mutedText)
                    .lineLimit(1)
                    .truncationMode(.head)

                Spacer()

                if let output, (!output.lines.isEmpty || output.exitCode != nil) {
                    Button(action: onToggleOutput) {
                        HStack(spacing: 3) {
                            Image(systemName: hasNonZeroExit ? "exclamationmark.triangle.fill" : "terminal")
                                .font(.system(size: 9.5))
                            Text(isOutputExpanded ? l10n.hideOutputButton : l10n.viewOutputButton)
                                .font(.system(size: 10, weight: .medium))
                        }
                        .foregroundColor(hasNonZeroExit ? theme.danger : theme.accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(hasNonZeroExit ? theme.dangerSoft : theme.accentSoft)
                        .cornerRadius(4)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 7)

            // Expandable in-memory output drawer (zero disk log files)
            if isOutputExpanded, let output {
                Divider().background(theme.border)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(l10n.lastOutputTitle)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(theme.mutedText)
                        Spacer()
                        if let code = output.exitCode {
                            Text(verbatim: "exit \(code)")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundColor(code == 0 ? theme.mutedText : theme.danger)
                        }
                    }

                    ScrollView {
                        Text(verbatim: output.text.isEmpty ? "(no output)" : output.text)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundColor(theme.primaryText)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 110)
                    .padding(7)
                    .background(theme.elevatedBackground)
                    .cornerRadius(6)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
        }
        .background(theme.cardBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(hasNonZeroExit && !isRunning ? theme.dangerBorder : theme.border, lineWidth: 1)
        )
        .cornerRadius(8)
    }

    private var statusLabel: String {
        if isRestarting { return l10n.statusRestarting }
        if isStarting { return l10n.statusStarting }
        if isRunning { return l10n.statusRunning }
        return blockingConflict != nil ? l10n.statusPortInUse : l10n.statusStopped
    }
}
