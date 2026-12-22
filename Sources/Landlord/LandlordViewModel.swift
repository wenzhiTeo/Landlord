import Foundation
import LandlordCore
import SwiftUI

enum PopoverTab: String, CaseIterable, Identifiable {
    case running
    case saved

    var id: String { rawValue }
}

struct SavedServiceDraft: Identifiable, Equatable {
    let id: UUID? // nil when creating new, non-nil when editing existing
    var name: String
    var cwd: String
    var command: String
    var expectedPortText: String
    var environmentText: String

    init(
        id: UUID? = nil,
        name: String = "",
        cwd: String = "",
        command: String = "",
        expectedPortText: String = "",
        environmentText: String = ""
    ) {
        self.id = id
        self.name = name
        self.cwd = cwd
        self.command = command
        self.expectedPortText = expectedPortText
        self.environmentText = environmentText
    }

    init(editing service: SavedService) {
        self.id = service.id
        self.name = service.name
        self.cwd = service.cwd
        self.command = service.command
        self.expectedPortText = service.expectedPort.map(String.init) ?? ""
        self.environmentText = service.environmentText
    }
}

@MainActor
final class LandlordViewModel: ObservableObject {
    @Published private(set) var snapshot: ScanSnapshot?
    @Published private(set) var isScanning: Bool = false
    @Published var selectedTab: PopoverTab = .running
    @Published var searchText: String = ""

    @Published var devOnly: Bool {
        didSet { preferences.devOnly = devOnly }
    }
    @Published var terminalApp: TerminalApp {
        didSet { preferences.terminalApp = terminalApp }
    }
    @Published var theme: AppThemePreference {
        didSet { preferences.theme = theme }
    }
    @Published var language: AppLanguage {
        didSet { preferences.language = language }
    }

    @Published var expandedPIDs: Set<Int32> = []
    @Published var stopPhases: [Int32: StopPhase] = [:]
    @Published var restartingPIDs: Set<Int32> = []
    @Published var startingSavedIDs: Set<UUID> = []
    @Published var restartingSavedIDs: Set<UUID> = []

    @Published var savedServices: [SavedService] = [] {
        didSet { recomputeSavedMatches() }
    }
    @Published var editingDraft: SavedServiceDraft?
    @Published private(set) var recentOutputs: [String: LaunchOutputSnapshot] = [:]
    @Published var expandedOutputKeys: Set<String> = []

    @Published var isDevGroupExpanded: Bool = true
    @Published var isContainerGroupExpanded: Bool = true
    @Published var isSystemGroupExpanded: Bool = false
    @Published var showingSettings: Bool = false
    @Published private(set) var toastMessage: String?
    @Published private(set) var lastError: String?

    private let scanner: PortScanner
    private let terminator: ProcessTerminator
    private let restartResolver: RestartCommandResolver
    private let launcher: ServiceLauncher
    private let preferences: LandlordPreferences
    private let savedStore: SavedServiceStore

    private var timedOutPIDs: Set<Int32> = []
    private var refreshTask: Task<Void, Never>?
    /// Every scan gets a number when it starts; a result is applied only if no later-started scan was applied
    /// already, so a slow scan finishing late can never overwrite fresher data.
    private var scanGeneration: Int = 0
    private var appliedScanGeneration: Int = 0
    // Per-row results, computed once per scan / saved-list change instead of on every render.
    // Not @Published: they only change together with `snapshot` or `savedServices`, which already publish.
    /// PIDs of running services that some saved service matches, by the same rule the Saved tab uses.
    private var savedRunningPIDs: Set<Int32> = []
    private var runningMatchBySavedID: [UUID: PortService] = [:]
    private var conflictBySavedID: [UUID: PortService] = [:]
    private var restartabilityByPID: [Int32: Restartability] = [:]

    /// Launch output waiting to be published; flushed at most every `outputFlushInterval` so a chatty
    /// dev server doesn't re-render the popover on every pipe read.
    private var pendingOutputs: [String: LaunchOutputSnapshot] = [:]
    private var outputFlushTask: Task<Void, Never>?
    private static let outputFlushInterval: UInt64 = 150_000_000
    private var toastTask: Task<Void, Never>?
    private var lastOpenTriggerTime: Date = .distantPast

    init(
        scanner: PortScanner = PortScanner(),
        terminator: ProcessTerminator = ProcessTerminator(),
        restartResolver: RestartCommandResolver = RestartCommandResolver(),
        launcher: ServiceLauncher = ServiceLauncher(),
        preferences: LandlordPreferences = LandlordPreferences(),
        savedStore: SavedServiceStore = SavedServiceStore()
    ) {
        self.scanner = scanner
        self.terminator = terminator
        self.restartResolver = restartResolver
        self.launcher = launcher
        self.preferences = preferences
        self.savedStore = savedStore

        self.devOnly = preferences.devOnly
        self.terminalApp = preferences.terminalApp
        self.theme = preferences.theme
        self.language = preferences.language
        self.savedServices = savedStore.loadAll()

        // Single initial scan on launch; zero background polling timer.
        refresh()
    }

    var l10n: L10n { L10n(lang: language) }

    var preferredColorScheme: ColorScheme? {
        switch theme {
        case .light: return .light
        case .dark: return .dark
        case .system: return nil
        }
    }

    var devServiceCount: Int {
        snapshot?.devServiceCount ?? 0
    }

    var totalServiceCount: Int {
        snapshot?.services.count ?? 0
    }

    var hiddenContainerCount: Int {
        snapshot?.containerServices.count ?? 0
    }

    var hiddenSystemCount: Int {
        snapshot?.systemAndAppServices.count ?? 0
    }

    var filteredDevServices: [PortService] {
        (snapshot?.devServices ?? []).filter { $0.matches(query: searchText) }
    }

    var filteredContainerServices: [PortService] {
        (snapshot?.containerServices ?? []).filter { $0.matches(query: searchText) }
    }

    var filteredSystemServices: [PortService] {
        (snapshot?.systemAndAppServices ?? []).filter { $0.matches(query: searchText) }
    }

    var filteredSavedServices: [SavedService] {
        savedServices.filter { $0.matches(query: searchText) }
    }

    var hiddenSearchMatchCount: Int {
        guard devOnly, !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return 0
        }
        return filteredContainerServices.count + filteredSystemServices.count
    }

    // MARK: - Refresh Lifecycle

    func onMenuOpened() {
        let now = Date()
        guard now.timeIntervalSince(lastOpenTriggerTime) > 0.3 else { return }
        lastOpenTriggerTime = now
        refresh()
    }

    /// User-visible refresh (spinner + error banner). Coalesced: a tap while one is in flight is ignored.
    func refresh() {
        guard refreshTask == nil else { return }
        isScanning = true
        lastError = nil

        refreshTask = Task {
            defer {
                self.refreshTask = nil
                self.isScanning = false
            }
            _ = await self.scanOnceNow(reportsErrors: true)
        }
    }

    /// The single scan path used by refresh and by post-launch polling. Returns this scan's own result
    /// (callers match against it) even when a newer scan's result is the one shown.
    private func scanOnceNow(reportsErrors: Bool = false) async -> ScanSnapshot? {
        scanGeneration += 1
        let generation = scanGeneration
        let scanner = self.scanner
        do {
            let result = try await Task.detached(priority: .userInitiated) {
                try await scanner.scan()
            }.value
            if generation > appliedScanGeneration {
                appliedScanGeneration = generation
                snapshot = result
                lastError = nil
                reconcileTransientState(with: result)
            }
            return result
        } catch {
            if reportsErrors, generation > appliedScanGeneration {
                lastError = message(for: error)
            }
            return nil
        }
    }

    // MARK: - Running Service Inspection & Actions

    func toggleExpanded(pid: Int32) {
        if expandedPIDs.contains(pid) {
            expandedPIDs.remove(pid)
        } else {
            expandedPIDs.insert(pid)
        }
    }

    func stopPhase(for pid: Int32) -> StopPhase {
        stopPhases[pid] ?? .idle
    }

    func restartability(for service: PortService) -> Restartability {
        restartabilityByPID[service.pid] ?? restartResolver.resolve(for: service)
    }

    /// `true` when the Saved tab shows some saved service as running on this very process.
    func isServiceSaved(_ service: PortService) -> Bool {
        savedRunningPIDs.contains(service.pid)
    }

    private func recomputeSavedMatches() {
        let services = snapshot?.services ?? []
        var matches: [UUID: PortService] = [:]
        var conflicts: [UUID: PortService] = [:]
        for saved in savedServices {
            let status = saved.runningStatus(in: services)
            matches[saved.id] = status.match
            conflicts[saved.id] = status.conflict
        }
        runningMatchBySavedID = matches
        conflictBySavedID = conflicts
        savedRunningPIDs = Set(matches.values.map(\.pid))
    }

    func runningMatch(for saved: SavedService) -> PortService? {
        runningMatchBySavedID[saved.id]
    }

    func portConflict(for saved: SavedService) -> PortService? {
        conflictBySavedID[saved.id]
    }

    func openInBrowser(_ service: PortService, port: Int? = nil) {
        let targetPort = port ?? service.primaryPort
        if !WorkspaceActions.openInBrowser(port: targetPort) {
            showToast(l10n.toastCannotOpenBrowser(port: targetPort))
        }
    }

    func openInBrowser(port: Int) {
        if !WorkspaceActions.openInBrowser(port: port) {
            showToast(l10n.toastCannotOpenBrowser(port: port))
        }
    }

    func openInFinder(cwd: String?) {
        guard let cwd, !cwd.isEmpty else {
            showToast(l10n.toastNoCwd)
            return
        }
        if !WorkspaceActions.openInFinder(cwd: cwd) {
            showToast(l10n.toastDirNotFound(cwd))
        }
    }

    func openInTerminal(cwd: String?) {
        guard let cwd, !cwd.isEmpty else {
            showToast(l10n.toastNoCwd)
            return
        }
        let lang = self.language
        WorkspaceActions.openInTerminal(cwd: cwd, preferred: terminalApp) { [weak self] result in
            if case .failure(let err) = result {
                self?.showToast(err.localizedMessage(language: lang))
            }
        }
    }

    func copyCommand(_ command: String) {
        WorkspaceActions.copyToClipboard(command)
        showToast(l10n.toastCopiedCommand)
    }

    func copyCWD(_ cwd: String?) {
        guard let cwd, !cwd.isEmpty else { return }
        WorkspaceActions.copyToClipboard(cwd)
        showToast(l10n.toastCopiedCwd)
    }

    // MARK: - Stop & Force Kill

    func requestStop(_ service: PortService) {
        guard service.canStop else {
            showToast(service.cannotStopReason(language: language) ?? l10n.stopTooltip)
            return
        }
        guard !stopPhase(for: service.pid).isBusy, !restartingPIDs.contains(service.pid) else { return }

        stopPhases[service.pid] = .stopping

        Task {
            let outcome = await self.terminate { await $0.stopGracefully(service: service) }

            switch outcome {
            case .stopped:
                self.stopPhases.removeValue(forKey: service.pid)
                self.timedOutPIDs.remove(service.pid)
                self.showToast(self.l10n.toastStopped(port: service.primaryPort, name: service.displayName))
                self.refresh()
            case .alreadyStopped:
                self.stopPhases.removeValue(forKey: service.pid)
                self.timedOutPIDs.remove(service.pid)
                self.showToast(self.l10n.toastPortReleased(port: service.primaryPort))
                self.refresh()
            case .timedOutStillListening:
                self.timedOutPIDs.insert(service.pid)
                self.stopPhases[service.pid] = .timedOutAwaitingForceKill
                self.showToast(self.l10n.toastTimedOut(pid: service.pid))
            case .pidReusedOrChanged:
                self.stopPhases.removeValue(forKey: service.pid)
                self.showToast(self.l10n.toastPidChanged(pid: service.pid))
                self.refresh()
            case .refusedNotOwned, .failed:
                let reason = outcome.reason(language: self.language) ?? ""
                self.stopPhases[service.pid] = .failed(reason)
                self.showToast(reason)
            }
        }
    }

    func promptForceKillConfirmation(_ service: PortService) {
        guard service.canStop else {
            showToast(service.cannotStopReason(language: language) ?? l10n.forceKillButton)
            return
        }
        stopPhases[service.pid] = .confirmingForceKill
    }

    func cancelForceKill(_ service: PortService) {
        if timedOutPIDs.contains(service.pid) {
            stopPhases[service.pid] = .timedOutAwaitingForceKill
        } else {
            stopPhases.removeValue(forKey: service.pid)
        }
    }

    func confirmForceKill(_ service: PortService) {
        guard service.canStop else {
            showToast(service.cannotStopReason(language: language) ?? l10n.forceKillButton)
            return
        }
        stopPhases[service.pid] = .forceKilling

        Task {
            let outcome = await self.terminate { await $0.forceKill(service: service) }

            switch outcome {
            case .stopped, .alreadyStopped:
                self.stopPhases.removeValue(forKey: service.pid)
                self.timedOutPIDs.remove(service.pid)
                self.showToast(self.l10n.toastForceKilled(port: service.primaryPort, pid: service.pid))
                self.refresh()
            case .pidReusedOrChanged:
                self.stopPhases.removeValue(forKey: service.pid)
                self.showToast(self.l10n.toastPidChanged(pid: service.pid))
                self.refresh()
            case .refusedNotOwned, .failed:
                let reason = outcome.reason(language: self.language) ?? ""
                self.stopPhases[service.pid] = .failed(reason)
                self.showToast(reason)
            case .timedOutStillListening:
                self.stopPhases[service.pid] = .failed(self.l10n.toastStillAlive)
                self.showToast(self.l10n.toastStillAlive)
            }
        }
    }

    // MARK: - One-Click Restart (Running Service)

    func restartRunningService(_ service: PortService) {
        guard !restartingPIDs.contains(service.pid), !stopPhase(for: service.pid).isBusy else { return }

        let resolved = restartResolver.resolve(for: service)
        guard case .restartable(let command, let cwd, _) = resolved else {
            showToast(resolved.reason(language: language) ?? "Cannot restart")
            return
        }
        // Capture argv / env / parent CWD now, while the original processes still exist.
        let plan = restartResolver.launchPlan(for: service)
            ?? RestartLaunchPlan(command: command, cwd: cwd, environment: nil)

        restartingPIDs.insert(service.pid)
        let expectedPort = service.primaryPort
        let displayName = service.displayName
        // The relaunched listener should come back on the same port, inside the same CWD tree.
        let bootTarget = SavedService(
            name: displayName,
            cwd: cwd,
            command: command,
            expectedPort: expectedPort > 0 ? expectedPort : nil
        )

        Task {
            defer { self.restartingPIDs.remove(service.pid) }
            await self.stopAndRelaunch(
                stopping: service,
                displayName: displayName,
                command: plan.command,
                cwd: plan.cwd,
                baseEnvironment: plan.environment,
                env: [:],
                outputKey: "restart:\(cwd):\(expectedPort)",
                bootTarget: bootTarget,
                successToast: self.l10n.toastRestarted(displayName)
            )
        }
    }

    // MARK: - Saved Services CRUD & Launch

    func saveRunningService(_ service: PortService) {
        if isServiceSaved(service) {
            showToast(l10n.toastAlreadySaved(service.displayName))
            return
        }
        let draft = restartResolver.makeSavedServiceDraft(from: service)
        savedServices.insert(draft, at: 0)
        savedStore.saveAll(savedServices)
        showToast(l10n.toastSavedService(draft.name))
    }

    func beginAddSavedService() {
        editingDraft = SavedServiceDraft()
        selectedTab = .saved
        showingSettings = false
    }

    func beginEditSavedService(_ service: SavedService) {
        editingDraft = SavedServiceDraft(editing: service)
    }

    func cancelEditingSavedService() {
        editingDraft = nil
    }

    func browseCWDForDraft() {
        guard var draft = editingDraft else { return }
        if let chosen = WorkspaceActions.chooseDirectory(initialPath: draft.cwd) {
            draft.cwd = chosen
            if draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                draft.name = URL(fileURLWithPath: chosen).lastPathComponent
            }
            editingDraft = draft
        }
    }

    func commitEditingSavedService() {
        guard let draft = editingDraft else { return }
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cwd = draft.cwd.trimmingCharacters(in: .whitespacesAndNewlines)
        let command = draft.command.trimmingCharacters(in: .whitespacesAndNewlines)
        let portText = draft.expectedPortText.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !name.isEmpty, !cwd.isEmpty, !command.isEmpty else {
            showToast(l10n.toastInvalidForm)
            return
        }

        var expectedPort: Int? = nil
        if !portText.isEmpty {
            guard let parsed = Int(portText), (1...65535).contains(parsed) else {
                showToast(l10n.toastInvalidPort)
                return
            }
            expectedPort = parsed
        }

        if let existingID = draft.id,
           let idx = savedServices.firstIndex(where: { $0.id == existingID }) {
            var updated = savedServices[idx]
            updated.name = name
            updated.cwd = cwd
            updated.command = command
            updated.expectedPort = expectedPort
            updated.environmentText = draft.environmentText
            savedServices[idx] = updated
        } else {
            let newItem = SavedService(
                name: name,
                cwd: cwd,
                command: command,
                expectedPort: expectedPort,
                environmentText: draft.environmentText
            )
            savedServices.insert(newItem, at: 0)
        }

        savedStore.saveAll(savedServices)
        editingDraft = nil
        showToast(l10n.toastSavedService(name))
    }

    /// Reordering a filtered list is ambiguous, so it is only offered while the whole list is shown.
    var canReorderSavedServices: Bool {
        savedServices.count > 1 && filteredSavedServices.count == savedServices.count
    }

    func moveSavedService(id: UUID, toOffset offset: Int) {
        guard canReorderSavedServices,
              let reordered = savedServices.moving(id: id, toOffset: offset) else { return }
        savedServices = reordered
        savedStore.saveAll(savedServices)
    }

    func deleteSavedService(_ service: SavedService) {
        savedServices.removeAll { $0.id == service.id }
        savedStore.saveAll(savedServices)
        let key = service.id.uuidString
        recentOutputs.removeValue(forKey: key)
        pendingOutputs.removeValue(forKey: key)
        expandedOutputKeys.remove(key)
        launcher.clearOutput(forKey: key)
    }

    func startSavedService(_ saved: SavedService) {
        guard !startingSavedIDs.contains(saved.id), !restartingSavedIDs.contains(saved.id) else { return }

        startingSavedIDs.insert(saved.id)
        Task {
            defer { self.startingSavedIDs.remove(saved.id) }
            await self.stopAndRelaunch(
                stopping: nil,
                displayName: saved.name,
                command: saved.command,
                cwd: saved.cwd,
                env: saved.parsedEnvironment(),
                outputKey: saved.id.uuidString,
                bootTarget: saved,
                successToast: self.l10n.toastStarted(saved.name)
            )
        }
    }

    func restartSavedService(_ saved: SavedService) {
        guard !startingSavedIDs.contains(saved.id), !restartingSavedIDs.contains(saved.id) else { return }

        restartingSavedIDs.insert(saved.id)
        let running = runningMatch(for: saved)
        var bootTarget = saved
        if bootTarget.expectedPort == nil, let port = running?.primaryPort, port > 0 {
            bootTarget.expectedPort = port
        }

        Task {
            defer { self.restartingSavedIDs.remove(saved.id) }
            await self.stopAndRelaunch(
                stopping: running,
                displayName: saved.name,
                command: saved.command,
                cwd: saved.cwd,
                env: saved.parsedEnvironment(),
                outputKey: saved.id.uuidString,
                bootTarget: bootTarget,
                successToast: self.l10n.toastRestarted(saved.name)
            )
        }
    }

    func toggleOutput(forKey key: String) {
        if expandedOutputKeys.contains(key) {
            expandedOutputKeys.remove(key)
        } else {
            expandedOutputKeys.insert(key)
        }
    }

    // MARK: - Launch Tracking Helpers

    /// Runs a terminator operation off the main actor.
    private func terminate(
        _ operation: @escaping @Sendable (ProcessTerminator) async -> TerminationOutcome
    ) async -> TerminationOutcome {
        let terminator = self.terminator
        return await Task.detached(priority: .userInitiated) { await operation(terminator) }.value
    }

    /// Gracefully stops `service` ahead of a relaunch. Returns `false`, after telling the user why,
    /// when the relaunch must not go ahead.
    private func stopBeforeRelaunch(_ service: PortService, displayName: String) async -> Bool {
        let outcome = await terminate { await $0.stopGracefully(service: service) }
        switch outcome {
        case .stopped, .alreadyStopped:
            return true
        case .timedOutStillListening:
            timedOutPIDs.insert(service.pid)
            stopPhases[service.pid] = .timedOutAwaitingForceKill
            showToast(l10n.toastRestartStopTimedOut(displayName))
        case .pidReusedOrChanged:
            showToast(l10n.toastPidChanged(pid: service.pid))
            refresh()
        case .refusedNotOwned, .failed:
            showToast(outcome.reason(language: language) ?? "")
        }
        return false
    }

    /// Stops `running` (when given), launches `command`, then waits for `bootTarget` to start listening.
    private func stopAndRelaunch(
        stopping running: PortService?,
        displayName: String,
        command: String,
        cwd: String,
        baseEnvironment: [String: String]? = nil,
        env: [String: String],
        outputKey: String,
        bootTarget: SavedService,
        successToast: String
    ) async {
        // Before stopping anything: without folder access the relaunch could not succeed
        do {
            try await ServiceLauncher.requestFolderAccess(cwd: cwd)
        } catch {
            showToast(l10n.toastStartFailed(displayName, detail: message(for: error)))
            return
        }

        if let running {
            guard await stopBeforeRelaunch(running, displayName: displayName) else { return }
            // Brief pause to let kernel clear TIME_WAIT / socket bind before relaunch
            try? await Task.sleep(nanoseconds: 150_000_000)
        }

        do {
            try launchTracked(
                command: command,
                cwd: cwd,
                baseEnvironment: baseEnvironment,
                env: env,
                outputKey: outputKey
            )
        } catch {
            showToast(l10n.toastStartFailed(displayName, detail: message(for: error)))
            refresh()
            return
        }

        await waitForServiceBoot(
            target: bootTarget,
            outputKey: outputKey,
            displayName: displayName,
            successToast: successToast
        )
    }

    @discardableResult
    private func launchTracked(
        command: String,
        cwd: String,
        baseEnvironment: [String: String]? = nil,
        env: [String: String],
        outputKey: String
    ) throws -> LaunchedServiceHandle {
        try launcher.launch(
            command: command,
            cwd: cwd,
            baseEnvironment: baseEnvironment,
            environmentOverrides: env,
            outputKey: outputKey
        ) { [weak self] output in
            Task { @MainActor in
                self?.enqueueOutput(output, forKey: outputKey)
            }
        }
    }

    private func enqueueOutput(_ output: LaunchOutputSnapshot, forKey key: String) {
        // Main-actor hops from the reader thread aren't strictly ordered: never let an older chunk
        // replace a newer snapshot (e.g. the final one carrying the exit code).
        let latest = pendingOutputs[key] ?? recentOutputs[key]
        if let latest, latest.updatedAt > output.updatedAt { return }
        pendingOutputs[key] = output

        if output.exitCode != nil {
            flushOutputs() // exit status is read by boot polling: publish it right away
            return
        }
        guard outputFlushTask == nil else { return }
        outputFlushTask = Task {
            try? await Task.sleep(nanoseconds: Self.outputFlushInterval)
            guard !Task.isCancelled else { return }
            self.flushOutputs()
        }
    }

    private func flushOutputs() {
        outputFlushTask?.cancel()
        outputFlushTask = nil
        guard !pendingOutputs.isEmpty else { return }
        recentOutputs.merge(pendingOutputs) { _, new in new } // one mutation, one publish
        pendingOutputs.removeAll()
    }

    /// Polls until `target` shows up as running (same rules the Saved tab uses: expected port inside its CWD tree,
    /// or CWD + command), the launched shell exits non-zero, or ~5.6s pass without a listener.
    private func waitForServiceBoot(
        target: SavedService,
        outputKey: String,
        displayName: String,
        successToast: String
    ) async {
        // Poll up to ~5.6 seconds (14 * 400ms) for port binding or early non-zero crash
        for _ in 0..<14 {
            try? await Task.sleep(nanoseconds: 400_000_000)

            if let output = recentOutputs[outputKey], let code = output.exitCode, code != 0 {
                expandedOutputKeys.insert(outputKey)
                let lastLine = output.lines.last(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) ?? "exit code \(code)"
                showToast(l10n.toastStartFailed(displayName, detail: lastLine))
                _ = await scanOnceNow()
                return
            }

            if let snap = await scanOnceNow(), target.matchingRunningService(in: snap.services) != nil {
                showToast(successToast)
                return
            }
        }

        // Still running (or exited 0) but nothing of ours is listening yet: say so instead of claiming success.
        _ = await scanOnceNow()
        expandedOutputKeys.insert(outputKey)
        showToast(l10n.toastLaunchedNotListening(displayName, port: target.expectedPort))
    }

    // MARK: - Toast & State Cleanup

    /// Error text in the UI language for Landlord's own errors; the system's description otherwise.
    private func message(for error: Error) -> String {
        switch error {
        case let error as SystemCommandError: return error.localizedMessage(language: language)
        case let error as ServiceLaunchError: return error.localizedMessage(language: language)
        default: return error.localizedDescription
        }
    }

    func showToast(_ message: String) {
        toastMessage = message
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            self.toastMessage = nil
        }
    }

    private func reconcileTransientState(with snapshot: ScanSnapshot) {
        recomputeSavedMatches()
        var restartability: [Int32: Restartability] = [:]
        for service in snapshot.services {
            restartability[service.pid] = restartResolver.resolve(for: service)
        }
        restartabilityByPID = restartability
        let activePIDs = Set(snapshot.services.map(\.pid))
        expandedPIDs = expandedPIDs.intersection(activePIDs)
        timedOutPIDs = timedOutPIDs.intersection(activePIDs)
        for pid in stopPhases.keys where !activePIDs.contains(pid) {
            stopPhases.removeValue(forKey: pid)
        }
    }
}
