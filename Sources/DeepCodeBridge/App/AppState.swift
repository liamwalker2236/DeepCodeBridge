import Foundation
import Observation

@MainActor
@Observable
public final class AppState {
    public let settings: AppSettings
    public let mcp: MCPStore
    public let mcpInspector = MCPInspector()
    public let engineWatcher = EngineWatcher()
    public let terminalLauncher = TerminalLauncher()
    public let gitCheckpoints = GitCheckpointStore()
    public let notifications = NotificationService.shared
    public let launchAtLogin = LaunchAtLoginController.shared

    public private(set) var credential: ResolvedCredential?
    public private(set) var credentialScan: CredentialScanReport
    public private(set) var isScanningCredentials = false
    public private(set) var manualKey: String
    public private(set) var hardware: HardwareIdentity
    public private(set) var proxyConfiguration: ProxyConfiguration?
    public private(set) var serverState: LocalServerState = .stopped
    public private(set) var traffic: [TrafficRecord] = []
    public private(set) var cliStatuses: [CLIStatus]
    public private(set) var isDetectingCLIs = false
    public private(set) var health: UpstreamHealth = .initial
    public private(set) var isCheckingHealth = false
    public private(set) var isBootstrapped = false

    public private(set) var activeInstallID: String?
    public private(set) var installLog = ""
    public private(set) var isInstalling = false
    public private(set) var lastInstallResult: ProcessResult?

    public private(set) var lastConfigChange: ConfigChange?
    public private(set) var verificationResults: [String: VerificationResult] = [:]
    public private(set) var verifyingIDs: Set<String> = []
    public private(set) var mcpSyncResults: [MCPClientSyncResult] = []
    public private(set) var isSyncingMCP = false

    public private(set) var engineStatuses: [String: EngineBridgeStatus] = [:]
    public private(set) var engineSetupIDs: Set<String> = []
    public private(set) var lastEngineLaunch: EngineLaunchResult?
    public private(set) var engineLaunchError: String?

    public var lastError: String?

    private var engineAutoAttempted: Set<String> = []
    private var engineAutoSetupArmed = false
    private var mcpSyncPending = false

    private var server: HTTPServer?
    private var router: ProxyRouter?
    private var settingsTask: Task<Void, Never>?
    private let detector = CLIDetector()

    public init(settings: AppSettings = AppSettings(), mcp: MCPStore = MCPStore()) {
        self.settings = settings
        self.mcp = mcp
        Self.normalizeModelSelections(in: settings)
        let loadedManualKey = CredentialStore.loadManualKey()
        let detectedHardware = HardwareIdentifier.identity(overrideRaw: settings.hardwareIdentifierOverride)
        let detectedCredential = CredentialStore.resolve(settings: settings, manualKey: loadedManualKey)
        self.manualKey = loadedManualKey
        self.hardware = detectedHardware
        self.cliStatuses = CLIToolCatalog.tools.map { CLIStatus(tool: $0) }
        self.credential = detectedCredential
        self.credentialScan = CredentialScanner.report(credential: detectedCredential, hardware: detectedHardware)
        self.proxyConfiguration = Self.makeConfiguration(
            settings: settings,
            credential: detectedCredential,
            hardware: detectedHardware
        )
        self.settings.onChange = { [weak self] in
            self?.settingsDidChange()
        }
        self.engineWatcher.onChange = { [weak self] sessions in
            self?.engineSessionsDidChange(sessions)
        }
    }

    public var engineSetupRunning: Bool { !engineSetupIDs.isEmpty }

    public var activeEngineStatuses: [EngineBridgeStatus] {
        engineStatuses.values.sorted {
            if $0.state.sortRank != $1.state.sortRank { return $0.state.sortRank < $1.state.sortRank }
            return $0.updatedAt > $1.updatedAt
        }
    }

    public var activeEngineStatus: EngineBridgeStatus? {
        activeEngineStatuses.first
    }

    /// Migration guard for settings written by earlier catalog versions. Unknown
    /// or renamed IDs are resolved through aliases and stored back canonically.
    private static func normalizeModelSelections(in settings: AppSettings) {
        if let canonical = ModelCatalog.model(withID: settings.globalOverrideModel) {
            if canonical.id != settings.globalOverrideModel {
                settings.globalOverrideModel = canonical.id
            }
        } else {
            settings.globalOverrideModel = ModelCatalog.defaultModel.id
        }
        var overrides: [String: String] = [:]
        for (source, value) in settings.cliOverrides {
            if let canonical = ModelCatalog.model(withID: value) {
                overrides[source] = canonical.id
            }
        }
        if overrides != settings.cliOverrides {
            settings.cliOverrides = overrides
        }
    }

    // MARK: - Lifecycle

    public func bootstrap() async {
        guard !isBootstrapped else { return }
        isBootstrapped = true
        refreshConfiguration()
        engineWatcher.start()
        await detectCLIs()
        if settings.autoStartServer {
            await startServer()
        }
        // Engine setup can be quick when a project is already configured. Arm
        // automatic launches only after the server and CLI probes are ready so
        // a new session cannot race the proxy startup.
        engineAutoSetupArmed = true
        scheduleEngineAutoSetups()
        await notifications.configure(enabled: settings.notificationsEnabled)
        launchAtLogin.synchronize(desired: settings.launchAtLogin)
        if settings.autoHealthChecks {
            await checkHealth()
        }
        if settings.autoSyncConfig {
            autoSyncConfiguredTools()
        }
    }

    public func shutdown() {
        settingsTask?.cancel()
        server?.stop()
        server = nil
        serverState = .stopped
        engineWatcher.stop()
        terminalLauncher.stopAll()
    }

    // MARK: - Configuration and credentials

    public var hasAPIKey: Bool {
        proxyConfiguration?.hasAPIKey ?? false
    }

    public var localBaseURL: String {
        proxyConfiguration?.localBaseURL ?? settings.localBaseURL
    }

    public var maskedAPIKey: String {
        credential?.maskedKey ?? "Not configured"
    }

    public var credentialSourceDescription: String {
        credential?.source.description ?? "No DeepAI Code session found"
    }

    public var machineFingerprint: String {
        hardware.fingerprint
    }

    public var serverStatusLabel: String {
        serverState.label
    }

    public func saveManualKey(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        manualKey = trimmed
        CredentialStore.saveManualKey(trimmed)
        if !trimmed.isEmpty {
            settings.useManualAPIKey = true
        }
        refreshConfiguration()
        applyConfigurationToRouter()
    }

    public func clearManualKey() {
        manualKey = ""
        CredentialStore.saveManualKey("")
        settings.useManualAPIKey = false
        refreshConfiguration()
        applyConfigurationToRouter()
    }

    /// Re-runs the zero-config desktop scan and refreshes onboarding, the proxy
    /// configuration, and the health badge without exposing any raw credential.
    public func rescanLocalMachine() async {
        guard !isScanningCredentials else { return }
        isScanningCredentials = true
        defer { isScanningCredentials = false }
        refreshConfiguration()
        applyConfigurationToRouter()
        lastError = nil
        await checkHealth()
    }

    public func redetectCredentials() {
        refreshConfiguration()
        applyConfigurationToRouter()
        lastError = nil
    }

    private func refreshConfiguration() {
        hardware = HardwareIdentifier.identity(overrideRaw: settings.hardwareIdentifierOverride)
        credential = CredentialStore.resolve(settings: settings, manualKey: manualKey)
        credentialScan = CredentialScanner.report(credential: credential, hardware: hardware)
        proxyConfiguration = Self.makeConfiguration(
            settings: settings,
            credential: credential,
            hardware: hardware
        )
    }

    private static func makeConfiguration(
        settings: AppSettings,
        credential: ResolvedCredential?,
        hardware: HardwareIdentity
    ) -> ProxyConfiguration {
        ProxyConfiguration(
            port: max(1, min(65_535, settings.port)),
            upstreamBaseURL: settings.baseURL,
            apiKey: credential?.apiKey ?? "",
            machineID: hardware.fingerprint,
            machineSource: hardware.source,
            globalOverrideEnabled: settings.globalOverrideEnabled,
            globalOverrideModel: settings.globalOverrideModel,
            cliOverrides: settings.cliOverrides,
            injectReasoningHints: settings.injectReasoningHints,
            payloadBudgetBytes: settings.payloadBudgetBytes,
            maximumPayloadBytes: AppInfo.hardPayloadLimit,
            smartCompactionEnabled: settings.smartCompactionEnabled,
            smartCompactionThresholdBytes: settings.smartCompactionThresholdBytes,
            failoverEnabled: settings.failoverEnabled,
            failoverModels: ["deepseek/deepseek-v4.1-flash-1017", "zai/glm-5.3-flash", "openai/gpt-6-luna"],
            summaryModel: "zai/glm-5.3-flash",
            smartToolCatalog: settings.mcpSmartCatalog,
            toolTokenBudget: settings.mcpToolBudget,
            gitCheckpointsEnabled: settings.gitCheckpoints,
            checkpointProjectPath: settings.studioProjectPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? nil
                : (settings.studioProjectPath as NSString).expandingTildeInPath
        )
    }

    private func settingsDidChange() {
        settingsTask?.cancel()
        settingsTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, let self else { return }
            let previousPort = self.proxyConfiguration?.port
            self.refreshConfiguration()
            guard let configuration = self.proxyConfiguration else { return }
            if let router = self.router {
                await router.update(configuration: configuration)
            }
            await self.notifications.configure(enabled: self.settings.notificationsEnabled)
            self.launchAtLogin.synchronize(desired: self.settings.launchAtLogin)
            if case .running = self.serverState, previousPort != configuration.port {
                await self.restartServer()
            }
            if self.settings.autoSyncConfig {
                self.autoSyncConfiguredTools()
            }
            if self.settings.engineAutoSetup {
                self.scheduleEngineAutoSetups()
            }
        }
    }

    private func applyConfigurationToRouter() {
        guard let configuration = proxyConfiguration, let router else { return }
        Task {
            await router.update(configuration: configuration)
        }
    }

    // MARK: - Models

    public var selectedGlobalModel: DeepAIModel {
        ModelCatalog.model(withID: settings.globalOverrideModel) ?? ModelCatalog.defaultModel
    }

    public func effectiveModel(for source: CLISource) -> DeepAIModel {
        guard let configuration = proxyConfiguration else { return ModelCatalog.defaultModel }
        let route = ModelRouter.route(requestedModel: "", source: source, configuration: configuration)
        return route.resolution ?? ModelCatalog.defaultModel
    }

    public func setGlobalOverrideEnabled(_ enabled: Bool) {
        settings.globalOverrideEnabled = enabled
        settings.routingPreset = RoutingPreset.custom.rawValue
    }

    public func setGlobalModel(_ modelID: String, enabled: Bool? = nil) {
        settings.globalOverrideModel = modelID
        settings.routingPreset = RoutingPreset.custom.rawValue
        if let enabled {
            settings.globalOverrideEnabled = enabled
        }
    }

    public func switchGlobalModel(_ modelID: String) {
        settings.globalOverrideModel = modelID
        settings.globalOverrideEnabled = true
        settings.routingPreset = RoutingPreset.custom.rawValue
    }

    public func setOverride(_ modelID: String?, for source: CLISource) {
        settings.setOverride(modelID ?? "", for: source)
        settings.routingPreset = RoutingPreset.custom.rawValue
    }

    public func resetModelOverrides() {
        settings.resetOverrides()
        settings.routingPreset = RoutingPreset.custom.rawValue
    }

    public func applyRoutingPreset(_ preset: RoutingPreset) {
        settings.applyRoutingPreset(preset)
        lastError = nil
    }

    // MARK: - Proxy server

    public func startServer() async {
        if case .running = serverState { return }
        if case .starting = serverState { return }
        refreshConfiguration()
        guard let configuration = proxyConfiguration else {
            lastError = "The proxy configuration could not be built."
            return
        }
        if let router {
            await router.update(configuration: configuration)
        } else {
            let newRouter = ProxyRouter(configuration: configuration) { [weak self] event in
                Task { @MainActor [weak self] in
                    self?.receive(event)
                }
            }
            self.router = newRouter
        }
        guard let router else { return }

        if server == nil {
            server = HTTPServer(handler: { request in
                await router.handle(request)
            }, onStateChange: { [weak self] state in
                Task { @MainActor [weak self] in
                    self?.serverState = state
                    if case .failed(let message) = state {
                        self?.lastError = message
                    }
                }
            })
        }
        guard let server else { return }
        do {
            serverState = .starting
            let port = UInt16(clamping: configuration.port)
            try server.start(port: port)
            if case .failed(let message) = serverState {
                lastError = message
            }
        } catch {
            serverState = .failed(error.localizedDescription)
            lastError = error.localizedDescription
        }
    }

    public func stopServer() {
        server?.stop()
        serverState = .stopped
    }

    public func restartServer() async {
        server?.stop()
        serverState = .stopped
        try? await Task.sleep(for: .milliseconds(160))
        await startServer()
    }

    public var runningPort: UInt16? {
        if case .running(let port) = serverState { return port }
        return nil
    }

    private func receive(_ event: TrafficEvent) {
        switch event {
        case .started(let record):
            upsert(record)
        case .updated(let record):
            upsert(record)
        }
    }

    private func upsert(_ record: TrafficRecord) {
        let previous = traffic.first(where: { $0.id == record.id })
        if let index = traffic.firstIndex(where: { $0.id == record.id }) {
            traffic[index] = record
        } else {
            traffic.insert(record, at: 0)
        }
        if settings.notificationsEnabled,
           previous?.outcome == .inFlight,
           record.outcome != .inFlight,
           (record.latencyMilliseconds ?? 0) >= 4_000 || record.outcome == .upstreamError {
            Task { [weak self] in
                await self?.notifications.notifyTurnComplete(record)
            }
        }
        let limit = max(25, min(1_000, settings.retainTrafficCount))
        if traffic.count > limit {
            traffic.removeLast(traffic.count - limit)
        }
    }

    public func clearTraffic() {
        traffic.removeAll()
    }

    // MARK: - Health

    public func checkHealth() async {
        guard !isCheckingHealth else { return }
        refreshConfiguration()
        guard let configuration = proxyConfiguration else { return }
        guard configuration.hasAPIKey else {
            health = UpstreamHealth(
                state: .unauthorized,
                message: "No API key. Detect the DeepAI Code desktop session or paste a key in Settings → Credentials.",
                lastChecked: Date()
            )
            return
        }
        isCheckingHealth = true
        health.state = .checking
        health.message = "Contacting api.deepai.org…"
        let client = UpstreamClient(configuration: configuration)
        let result = await client.healthCheck()
        health = result
        isCheckingHealth = false
    }

    // MARK: - CLIs

    public func detectCLIs() async {
        guard !isDetectingCLIs else { return }
        isDetectingCLIs = true
        let statuses = await detector.detectAll()
        cliStatuses = statuses
        isDetectingCLIs = false
    }

    public func status(for tool: CLITool) -> CLIStatus {
        cliStatuses.first(where: { $0.tool.id == tool.id }) ?? CLIStatus(tool: tool)
    }

    public func install(tool: CLITool, update: Bool = false) {
        guard !isInstalling else {
            lastError = "Wait for the current install to finish."
            return
        }
        isInstalling = true
        activeInstallID = tool.id
        lastInstallResult = nil
        let command = update ? tool.updateCommand : tool.installCommand
        installLog = "$ \(command)\n\n"

        Task { [weak self] in
            guard let self else { return }
            let result = await CLIInstaller.install(tool: tool, update: update) { [weak self] chunk in
                Task { @MainActor [weak self] in
                    self?.appendInstallOutput(chunk)
                }
            }
            self.lastInstallResult = result
            self.isInstalling = false
            self.appendInstallOutput("\n" + result.summary + "\n")
            await self.detectCLIs()
            if result.succeeded, self.settings.autoSyncConfig {
                self.autoSyncConfiguredTools()
            }
            if !result.succeeded {
                self.lastError = result.summary
            }
        }
    }

    private func appendInstallOutput(_ text: String) {
        guard !text.isEmpty else { return }
        installLog += text
        if installLog.utf8.count > 220_000 {
            installLog = String(installLog.suffix(180_000))
        }
    }

    public func clearInstallLog() {
        installLog = ""
    }

    @discardableResult
    public func configure(tool: CLITool) -> ConfigChange? {
        guard let configuration = proxyConfiguration else {
            lastError = "The proxy configuration is not ready."
            return nil
        }
        let model = effectiveModel(for: tool.source)
        let input = ConfiguratorInput(
            baseURL: configuration.localBaseURL,
            selectedModel: model,
            codexWireAPI: settings.codexWireAPI
        )
        do {
            let change = try CLIConfigurator.configure(tool: tool, input: input)
            lastConfigChange = change
            updateConfigState(for: tool)
            return change
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    @discardableResult
    public func syncAllConfigs() -> [ConfigChange] {
        var changes: [ConfigChange] = []
        for tool in CLIToolCatalog.tools {
            if let change = configure(tool: tool) {
                changes.append(change)
            }
        }
        return changes
    }

    private func autoSyncConfiguredTools() {
        guard !isInstalling else { return }
        let configured = cliStatuses.filter { $0.configState == .configured }
        for status in configured {
            _ = configure(tool: status.tool)
        }
    }

    private func updateConfigState(for tool: CLITool) {
        let state = CLIConfigInspector.state(for: tool)
        if let index = cliStatuses.firstIndex(where: { $0.tool.id == tool.id }) {
            cliStatuses[index].configState = state
        }
    }

    public func verify(tool: CLITool) {
        guard let port = runningPort else {
            lastError = "Start the proxy before verifying a CLI connection."
            return
        }
        let model = effectiveModel(for: tool.source)
        let bridgeProtocol: BridgeProtocol
        switch tool.source {
        case .claudeCode:
            bridgeProtocol = .anthropic
        case .codex:
            bridgeProtocol = settings.codexWireAPI == "responses" ? .responses : .chat
        case .openCode, .aider, .generic:
            bridgeProtocol = .chat
        }
        verifyingIDs.insert(tool.id)
        verificationResults.removeValue(forKey: tool.id)

        Task { [weak self] in
            let result = await ConnectionVerifier(port: Int(port), model: model).verify(bridgeProtocol)
            guard let self else { return }
            self.verificationResults[tool.id] = result
            self.verifyingIDs.remove(tool.id)
            if !result.success {
                self.lastError = result.message
            }
        }
    }

    // MARK: - MCP

    public func setMCPEnabled(_ enabled: Bool, serverID: String) {
        mcp.setEnabled(enabled, serverID: serverID)
        Task { await self.syncMCP() }
    }

    public func toggleMCP(_ serverID: String) {
        mcp.toggle(serverID)
        Task { await self.syncMCP() }
    }

    public func saveMCPSecret(_ value: String, serverID: String, key: String) {
        mcp.setSecret(value, serverID: serverID, key: key)
    }

    @discardableResult
    public func addCustomMCP(
        name: String,
        command: String,
        argsText: String,
        environmentText: String,
        transport: MCPTransport,
        url: String
    ) -> Bool {
        do {
            _ = try mcp.addCustomServer(
                name: name,
                command: command,
                argsText: argsText,
                environmentText: environmentText,
                transport: transport,
                url: url
            )
            Task { await self.syncMCP() }
            return true
        } catch {
            mcp.recordError(error.localizedDescription)
            lastError = error.localizedDescription
            return false
        }
    }

    public func removeCustomMCP(id: String) {
        mcp.removeCustomServer(id: id)
        Task { await self.syncMCP() }
    }

    public func syncMCP() async {
        if isSyncingMCP {
            // A toggle may land while files are being written. Run one more pass
            // after the current write so the final config always reflects the
            // newest enabled set.
            mcpSyncPending = true
            return
        }
        isSyncingMCP = true
        defer { isSyncingMCP = false }
        repeat {
            mcpSyncPending = false
            do {
                let resolved = try mcp.resolvedServers()
                let managed = mcp.managedIDs
                let results = await Task.detached(priority: .userInitiated) {
                    MCPConfigWriter.write(servers: resolved, managedIDs: managed)
                }.value
                mcp.recordSync(results)
                mcpSyncResults = results
                if let failure = results.first(where: { !$0.success }) {
                    lastError = failure.message
                }
            } catch {
                mcp.recordError(error.localizedDescription)
                lastError = error.localizedDescription
                break
            }
        } while mcpSyncPending
    }

    /// Tests a catalog or discovered server by launching it, completing the MCP
    /// handshake, and reading the real tools/list response.
    public func verifyMCP(_ definition: MCPServerDefinition) async {
        let environment: [String: String]
        do {
            environment = try mcp.environment(for: definition)
        } catch {
            mcpInspector.record(MCPProbeResult(
                id: definition.id,
                error: error.localizedDescription,
                transport: definition.transport
            ))
            return
        }
        await mcpInspector.verify(definition: definition, environment: environment)
    }

    /// Installs a registry entry only after required credentials are supplied and
    /// a live tools/list dry run succeeds. Config files are written last.
    public func installRegistryServer(
        _ entry: MCPRegistryEntry,
        environment: [String: String]
    ) async -> String? {
        guard let definition = entry.definition else {
            return "This registry entry has no supported npm, PyPI, OCI, or remote transport."
        }
        for field in definition.envFields where field.required && (environment[field.key] ?? "").isEmpty {
            return "(field.label) is required before this server can be installed."
        }
        do {
            let probe = try await MCPDryRun.run(definition: definition, environment: environment)
            mcpInspector.record(probe)
            let installed = mcp.addDiscoveredServer(definition, environment: environment)
            await syncMCP()
            lastError = nil
            _ = installed
            return nil
        } catch {
            let failure = MCPProbeResult(
                id: definition.id,
                error: error.localizedDescription,
                transport: definition.transport
            )
            mcpInspector.record(failure)
            return error.localizedDescription
        }
    }

    // MARK: - Engine Auto-Bridge

    public func startEngineWatcherIfNeeded() {
        engineWatcher.start()
        if settings.engineAutoSetup {
            scheduleEngineAutoSetups()
        }
    }

    private func engineSessionsDidChange(_ sessions: [EngineSession]) {
        let active = Set(sessions.map(\.id))
        engineStatuses = engineStatuses.filter { active.contains($0.key) }
        for session in sessions {
            if var status = engineStatuses[session.id] {
                status.session = session
                status.updatedAt = Date()
                engineStatuses[session.id] = status
            } else {
                engineStatuses[session.id] = EngineBridgeStatus(session: session)
            }
        }
        if settings.engineAutoSetup {
            scheduleEngineAutoSetups()
        }
    }

    private func scheduleEngineAutoSetups() {
        guard settings.engineAutoSetup, engineAutoSetupArmed else { return }
        for session in engineWatcher.sessions where !engineAutoAttempted.contains(session.id) {
            engineAutoAttempted.insert(session.id)
            Task { [weak self] in
                await self?.performEngineSetup(session, autoLaunch: self?.settings.engineAutoLaunch ?? false)
            }
        }
    }

    /// Re-runs project detection and the idempotent setup flow. This is always
    /// available from the dashboard even after the one-time automatic pass.
    public func resyncEngine(_ session: EngineSession) {
        Task { [weak self] in
            await self?.performEngineSetup(session, autoLaunch: false)
        }
    }

    public func resyncAllEngines() {
        for session in engineWatcher.sessions {
            resyncEngine(session)
        }
    }

    public func removeEngineStatus(_ session: EngineSession) {
        engineStatuses.removeValue(forKey: session.id)
    }

    private func performEngineSetup(_ session: EngineSession, autoLaunch: Bool) async {
        guard !engineSetupIDs.contains(session.id) else { return }
        engineSetupIDs.insert(session.id)
        var status = engineStatuses[session.id] ?? EngineBridgeStatus(session: session)
        status.state = .configuring
        status.error = nil
        status.log = "Detected \(session.versionLabel) · \(session.projectPath)\n"
        engineStatuses[session.id] = status
        let options = EngineSetupOptions(
            useUnityOfficialCLI: settings.engineUnityOfficialCLI,
            installMissingEditorBridges: true
        )
        let result = await EngineMCPConfigurator.configure(
            session: session,
            options: options,
            onProgress: { [weak self] line in
                Task { @MainActor [weak self] in
                    guard let self, self.engineSetupIDs.contains(session.id) else { return }
                    self.appendEngineSetupLog(line, sessionID: session.id)
                }
            }
        )
        var finished = engineStatuses[session.id] ?? status
        finished.session = session
        finished.pluginReady = result.pluginReady
        finished.mcpConfigured = result.mcpConfigured
        finished.instructionPath = result.instructionPath
        finished.log = result.log
        finished.updatedAt = Date()
        finished.error = result.warnings.first
        if result.mcpConfigured && result.pluginReady {
            finished.state = .ready
        } else if result.mcpConfigured {
            finished.state = .detected
        } else {
            finished.state = .failed
        }
        engineStatuses[session.id] = finished
        engineSetupIDs.remove(session.id)
        if settings.notificationsEnabled, finished.state == .failed {
            Task { [weak self] in
                await self?.notifications.notifyEngineAttention(finished)
            }
        }
        if autoLaunch, settings.engineAutoLaunch {
            await launchEngineSession(session, automatic: true)
        }
    }

    private func appendEngineSetupLog(_ line: String, sessionID: String) {
        guard var status = engineStatuses[sessionID] else { return }
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        status.log += (status.log.isEmpty ? "" : "\n") + trimmed
        if status.log.utf8.count > 80_000 {
            status.log = "…\n" + String(status.log.suffix(60_000))
        }
        status.updatedAt = Date()
        engineStatuses[sessionID] = status
    }

    public func launchEngine(_ session: EngineSession) {
        Task { [weak self] in
            await self?.launchEngineSession(session, automatic: false)
        }
    }

    private func launchEngineSession(_ session: EngineSession, automatic: Bool) async {
        var runningPort = self.runningPort
        if runningPort == nil, automatic {
            for _ in 0..<25 {
                try? await Task.sleep(for: .milliseconds(200))
                if let port = self.runningPort {
                    runningPort = port
                    break
                }
            }
        }
        guard let port = runningPort else {
            if automatic { return }
            engineLaunchError = EngineError.proxyOffline.localizedDescription
            lastError = engineLaunchError
            return
        }
        let cli = EngineCLI.parse(settings.engineCLI)
        guard let tool = cli.tool, status(for: tool).installed else {
            if automatic {
                appendEngineSetupLog(
                    "\(cli.displayName) is not installed; auto-launch skipped.",
                    sessionID: session.id
                )
                return
            }
            engineLaunchError = "\(cli.displayName) is not installed. Install it from the CLIs tab first."
            lastError = engineLaunchError
            return
        }
        let terminal = EngineTerminal.parse(settings.engineTerminal)
        let request = EngineLaunchRequest(
            session: session,
            cli: cli,
            terminal: terminal,
            model: effectiveModel(for: cli.source).id,
            port: Int(port)
        )
        do {
            let result = try await terminalLauncher.launch(request)
            lastEngineLaunch = result
            engineLaunchError = nil
            if let warning = result.warning {
                appendEngineSetupLog(warning, sessionID: session.id)
            }
            if let index = engineStatuses[session.id] {
                var status = index
                status.log += "\nOpened \(result.terminal.displayName) with \(cli.displayName)."
                status.updatedAt = Date()
                engineStatuses[session.id] = status
            }
        } catch {
            engineLaunchError = error.localizedDescription
            lastError = error.localizedDescription
            if var status = engineStatuses[session.id] {
                status.error = error.localizedDescription
                status.log += "\nLaunch failed: \(error.localizedDescription)"
                status.updatedAt = Date()
                engineStatuses[session.id] = status
            }
        }
    }

    public func engineCLIInstalled(_ cli: EngineCLI) -> Bool {
        guard let tool = cli.tool else { return false }
        return status(for: tool).installed
    }

    public func engineTerminalInstalled(_ terminal: EngineTerminal) -> Bool {
        terminal.isInstalled
    }
}
