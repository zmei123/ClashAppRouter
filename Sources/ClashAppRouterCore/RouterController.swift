import AppKit
import Foundation
import UserNotifications

@MainActor
public final class RouterController: ObservableObject {
    @Published public var settings: AppSettings
    @Published public var rules: [AppRouteRule]
    @Published public var detectedClients: [DetectedClashClient] = []
    @Published public var activeClient: DetectedClashClient
    @Published public var proxies: [String: ProxyNode] = [:]
    @Published public var subscriptions: [ClashSubscription] = []
    @Published public var refreshingSubscriptionUIDs: Set<String> = []
    @Published public var connections: [MihomoConnection] = []
    @Published public var statusByRuleId: [String: RuleRuntimeStatus] = [:]

    @Published public var mihomoVersion: String = "-"
    @Published public var isMetaKernel: Bool = true
    @Published public var tunEnabled: Bool = false
    @Published public var findProcessMode: String = "-"
    @Published public var activeProfileName: String = "-"
    @Published public var isConnected: Bool = false
    @Published public var isApplying: Bool = false
    @Published public var isTestingDelays: Bool = false
    @Published public var testingNodeNames: Set<String> = []
    @Published public var lastError: String?
    @Published public var lastBannerMessage: String?

    public let store: ConfigStore
    private var client: MihomoClient
    private var monitorTimer: Timer?
    private var isMonitoringStarted: Bool = false
    private var pendingResync: Bool = false
    private var notifiedKillSwitchIDs: Set<String> = []

    public init(store: ConfigStore = ConfigStore()) {
        self.store = store
        let loaded = store.load()
        self.settings = loaded.settings
        self.rules = loaded.rules
        let scanned = ClashClientDetector.detectAll()
        self.detectedClients = scanned
        let resolved = ClashClientDetector.resolveActiveClient(settings: loaded.settings, detected: scanned)
        self.activeClient = resolved
        self.isMetaKernel = (resolved.kind != .clashXPro)
        self.client = MihomoClient(endpoint: resolved.endpoint)
        if let loadErr = store.lastLoadError {
            self.lastError = loadErr
        }
        requestNotificationPermissionIfBundle()
    }

    public var selectableProxies: [ProxyNode] {
        var merged: [String: ProxyNode] = [:]
        let activeSubName = subscriptions.first(where: \.isActiveInClash)?.name ?? activeProfileName

        for node in proxies.values {
            guard !node.name.hasPrefix("AppRouter::") && node.name != "GLOBAL" && node.name != "COMPATIBLE" && node.name != "PASS" else { continue }
            var enriched = node
            if !node.isGroup && !node.isSpecial {
                enriched.subscriptionName = subscriptionNameForProxy(node.name) ?? activeSubName
                enriched.isFromExternalSubscription = (enriched.subscriptionName != activeSubName)
            }
            merged[node.name] = enriched
        }

        for sub in subscriptions {
            for entry in sub.nodes {
                if merged[entry.name] == nil {
                    merged[entry.name] = ProxyNode(
                        name: entry.name,
                        type: entry.type,
                        now: nil,
                        all: [],
                        delayMs: nil,
                        subscriptionName: sub.name,
                        isFromExternalSubscription: !sub.isActiveInClash
                    )
                }
            }
        }

        return merged.values.sorted { lhs, rhs in
            if lhs.isSpecial != rhs.isSpecial { return !lhs.isSpecial }
            if lhs.isGroup != rhs.isGroup { return lhs.isGroup }
            if lhs.isFromExternalSubscription != rhs.isFromExternalSubscription { return !lhs.isFromExternalSubscription }
            if lhs.isInfoNode != rhs.isInfoNode { return !lhs.isInfoNode }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    public var selectableCandidateNames: [String] {
        proxies.values
            .filter { !$0.name.hasPrefix("AppRouter::") && !$0.isSpecial && $0.name != "GLOBAL" && $0.name != "COMPATIBLE" && $0.name != "PASS" }
            .sorted { lhs, rhs in
                if lhs.isGroup != rhs.isGroup { return lhs.isGroup }
                if lhs.isInfoNode != rhs.isInfoNode { return !lhs.isInfoNode }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
            .map(\.name)
    }

    public func subscriptionNameForProxy(_ proxyName: String) -> String? {
        for sub in subscriptions {
            if sub.nodes.contains(where: { $0.name == proxyName }) {
                return sub.name
            }
        }
        return nil
    }

    public var externalProxyBlocksByName: [String: String] {
        var map: [String: String] = [:]
        for sub in subscriptions where !sub.isActiveInClash {
            for entry in sub.nodes where map[entry.name] == nil {
                map[entry.name] = entry.rawYAMLBlock
            }
        }
        return map
    }

    public var killSwitchedRules: [AppRouteRule] {
        rules.filter { statusByRuleId[$0.id]?.isKillSwitched == true }
    }

    public func existingRule(matchingMode mode: AppMatchMode, value: String) -> AppRouteRule? {
        let normalized = AppRouteRule.normalizedMatchValue(value, mode: mode).lowercased()
        return rules.first {
            $0.matchMode == mode && AppRouteRule.normalizedMatchValue($0.matchValue, mode: $0.matchMode).lowercased() == normalized
        }
    }

    public func rescanClients() async {
        let scanned = ClashClientDetector.detectAll()
        detectedClients = scanned
        let resolved = ClashClientDetector.resolveActiveClient(settings: settings, detected: scanned)
        activeClient = resolved
        isMetaKernel = (resolved.kind != .clashXPro)
        client = MihomoClient(endpoint: resolved.endpoint)
        refreshSubscriptionsFromDisk()
        await pollLiveState()
    }

    public func switchClientKind(_ kind: ClashClientKind) async {
        var updated = settings
        updated.clientKind = kind
        await updateSettings(updated, triggerSync: false)
        await rescanClients()
        lastBannerMessage = "已切换适配目标：\(activeClient.displayName) (\(activeClient.endpoint.displayDescription))"
    }

    public func refreshSubscriptionsFromDisk() {
        subscriptions = SubscriptionLoader.loadAllSubscriptions(for: activeClient)
        if let active = subscriptions.first(where: \.isActiveInClash) {
            activeProfileName = active.name
        } else if let registryPath = activeClient.profilesRegistryPath,
                  let text = try? String(contentsOfFile: registryPath, encoding: .utf8),
                  let name = ClashConfigPatcher.activeProfileName(fromProfilesYAML: text) {
            activeProfileName = name
        } else {
            activeProfileName = URL(fileURLWithPath: activeClient.activeConfigPath)
                .deletingPathExtension()
                .lastPathComponent
        }
    }

    public func refreshRemoteSubscription(_ subscription: ClashSubscription) async {
        guard !refreshingSubscriptionUIDs.contains(subscription.uid) else { return }
        refreshingSubscriptionUIDs.insert(subscription.uid)
        defer { refreshingSubscriptionUIDs.remove(subscription.uid) }

        do {
            let count = try await SubscriptionLoader.refreshRemoteSubscription(subscription)
            refreshSubscriptionsFromDisk()
            if !rules.filter(\.isEnabled).isEmpty {
                await persistAndSyncAllRules()
            } else {
                await pollLiveState()
            }
            lastBannerMessage = "已刷新订阅「\(subscription.name)」（共 \(count) 个节点）"
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func refreshActiveSubscription() async {
        if let active = subscriptions.first(where: \.isActiveInClash), active.url != nil {
            await refreshRemoteSubscription(active)
        } else {
            await refreshAll()
            lastBannerMessage = "已重新读取本地 Clash 订阅与节点"
        }
    }

    public func startMonitoring() {
        guard !isMonitoringStarted else { return }
        isMonitoringStarted = true
        Task {
            await refreshAll()
        }
        monitorTimer?.invalidate()
        monitorTimer = Timer.scheduledTimer(withTimeInterval: 12.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.pollLiveState()
            }
        }
    }

    public func stopMonitoring() {
        monitorTimer?.invalidate()
        monitorTimer = nil
        isMonitoringStarted = false
    }

    public func refreshAll() async {
        await rescanClients()
    }

    public func pollLiveState() async {
        guard !isApplying else { return }
        do {
            async let verInfo = client.getVersionInfo()
            async let cfg = client.getConfigs()
            async let prox = client.getProxies()
            async let conns = client.getConnections()

            let (v, c, p, cx) = try await (verInfo, cfg, prox, conns)
            guard !isApplying else { return }
            mihomoVersion = v.version
            isMetaKernel = v.isMeta
            tunEnabled = c.tunEnabled
            findProcessMode = c.findProcessMode
            proxies = p
            connections = cx
            isConnected = true
            if lastError?.hasPrefix("未找到 Mihomo") == true || lastError?.hasPrefix("无法连接到") == true {
                lastError = nil
            }

            await evaluateStatusesAndEnforceKillSwitch()
        } catch {
            isConnected = false
            lastError = error.localizedDescription
        }
    }

    public func addOrReplaceRule(_ rule: AppRouteRule) async {
        do {
            try ClashConfigPatcher.validateRule(rule)
        } catch {
            lastError = error.localizedDescription
            return
        }

        var normalizedRule = rule
        normalizedRule.matchValue = AppRouteRule.normalizedMatchValue(rule.matchValue, mode: rule.matchMode)

        if let existingIdx = rules.firstIndex(where: {
            $0.matchMode == normalizedRule.matchMode &&
            AppRouteRule.normalizedMatchValue($0.matchValue, mode: $0.matchMode).lowercased() == normalizedRule.matchValue.lowercased()
        }) {
            let existingID = rules[existingIdx].id
            normalizedRule.id = existingID
            rules[existingIdx] = normalizedRule
            notifiedKillSwitchIDs.remove(existingID)
        } else {
            rules.append(normalizedRule)
            notifiedKillSwitchIDs.remove(normalizedRule.id)
        }
        await persistAndSyncAllRules()
    }

    public func addRule(_ rule: AppRouteRule) async {
        await addOrReplaceRule(rule)
    }

    public func removeRule(id: String) async {
        rules.removeAll { $0.id == id }
        statusByRuleId.removeValue(forKey: id)
        notifiedKillSwitchIDs.remove(id)
        await persistAndSyncAllRules()
    }

    public func toggleRule(id: String, enabled: Bool) async {
        guard let idx = rules.firstIndex(where: { $0.id == id }) else { return }
        rules[idx].isEnabled = enabled
        let capturedRule = rules[idx]
        notifiedKillSwitchIDs.remove(id)
        await persistAndSyncAllRules()
        if !enabled && settings.closeOldConnectionsOnSwitch {
            _ = try? await client.closeConnectionsMatching(rule: capturedRule)
        }
    }

    public func updateRuleKillSwitch(id: String, enabled: Bool) async {
        guard let idx = rules.firstIndex(where: { $0.id == id }) else { return }
        rules[idx].killSwitchOnMissing = enabled
        notifiedKillSwitchIDs.remove(id)
        await persistAndSyncAllRules()
    }

    public func updateRuleProxy(id: String, newProxy: String) async {
        guard let idx = rules.firstIndex(where: { $0.id == id }) else { return }
        rules[idx].targetProxy = newProxy
        notifiedKillSwitchIDs.remove(id)
        let rule = rules[idx]

        do {
            try saveStoreOrThrow()
        } catch {
            lastError = "保存规则失败: \(error.localizedDescription)"
            return
        }

        if !isApplying,
           rule.isEnabled,
           let group = proxies[rule.groupName],
           group.all.contains(newProxy) {
            isApplying = true
            defer { isApplying = false }
            do {
                try await client.selectProxy(group: rule.groupName, proxy: newProxy)
                try patchScriptFileOnlyIfSupported()
                try patchActiveYAMLOnDiskOnly()
                if settings.closeOldConnectionsOnSwitch {
                    let closed = try await client.closeConnectionsMatching(rule: rule)
                    lastBannerMessage = "已将 \(rule.displayName) 切换至 \(newProxy)" + (closed > 0 ? "（已断开 \(closed) 个旧连接）" : "")
                } else {
                    lastBannerMessage = "已将 \(rule.displayName) 切换至 \(newProxy)"
                }
                lastError = nil
            } catch {
                lastError = "快速切换失败，尝试完整同步: \(error.localizedDescription)"
                isApplying = false
                await persistAndSyncAllRules()
                return
            }
            isApplying = false
            await pollLiveState()
            return
        }

        await persistAndSyncAllRules()
    }

    public func updateSettings(_ newSettings: AppSettings, triggerSync: Bool = true) async {
        let clientChanged = newSettings.clientKind != settings.clientKind
            || newSettings.customEndpointMode != settings.customEndpointMode
            || newSettings.customHTTPBaseURL != settings.customHTTPBaseURL
            || newSettings.customSecret != settings.customSecret
            || newSettings.customActiveConfigPath != settings.customActiveConfigPath
            || newSettings.customProfilesDir != settings.customProfilesDir
            || newSettings.customScriptJSPath != settings.customScriptJSPath
            || newSettings.clashVergeDataDir != settings.clashVergeDataDir
            || newSettings.mihomoSocketPath != settings.mihomoSocketPath
        let needsSync = newSettings.bypassLocalAndLAN != settings.bypassLocalAndLAN || clientChanged

        let previous = settings
        settings = newSettings
        do {
            try saveStoreOrThrow()
        } catch {
            settings = previous
            lastError = "保存设置失败: \(error.localizedDescription)"
            return
        }

        if clientChanged {
            let resolved = ClashClientDetector.resolveActiveClient(settings: settings, detected: detectedClients)
            activeClient = resolved
            isMetaKernel = (resolved.kind != .clashXPro)
            client = MihomoClient(endpoint: resolved.endpoint)
            refreshSubscriptionsFromDisk()
        }

        if triggerSync && needsSync {
            await persistAndSyncAllRules()
        }
    }

    public func persistAndSyncAllRules() async {
        if isApplying {
            pendingResync = true
            return
        }
        isApplying = true

        defer {
            isApplying = false
            if pendingResync {
                pendingResync = false
                Task { @MainActor in
                    await self.persistAndSyncAllRules()
                }
            }
        }

        do {
            try saveStoreOrThrow()
        } catch {
            lastError = "保存本地规则失败: \(error.localizedDescription)"
            return
        }

        let activeYAMLURL = URL(fileURLWithPath: activeClient.activeConfigPath)
        let scriptJSURL = activeClient.scriptJSPath.map { URL(fileURLWithPath: $0) }

        let hadScriptFile = scriptJSURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        let originalScript = (hadScriptFile && scriptJSURL != nil) ? (try? String(contentsOf: scriptJSURL!, encoding: .utf8)) : nil
        let originalYAML = try? String(contentsOf: activeYAMLURL, encoding: .utf8)

        do {
            if let liveVer = try? await client.getVersionInfo() {
                mihomoVersion = liveVer.version
                isMetaKernel = liveVer.isMeta
            }
            try store.ensureInitialBackup(sourceURL: activeYAMLURL, backupName: "\(activeYAMLURL.lastPathComponent).orig")
            if let scriptJSURL {
                try store.ensureInitialBackup(sourceURL: scriptJSURL, backupName: "Script.js.orig")
            }

            guard let originalYAML else {
                throw NSError(domain: "ClashAppRouter", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法读取配置文件 \(activeYAMLURL.path)"])
            }

            var patchedJS: String?
            if scriptJSURL != nil {
                let scriptBase = originalScript ?? "// Define main function (script entry)\n\nfunction main(config, profileName) {\n  return config;\n}\n"
                patchedJS = try ClashConfigPatcher.patchScriptJS(
                    original: scriptBase,
                    rules: rules,
                    bypassLocalAndLAN: settings.bypassLocalAndLAN,
                    supportsProcessPathRegex: isMetaKernel
                )
            }

            let available = Set(proxies.keys.filter { !$0.hasPrefix("AppRouter::") })
            let patchedYAML = try ClashConfigPatcher.patchClashVergeYAML(
                original: originalYAML,
                rules: rules,
                availableProxies: available,
                selectableCandidates: selectableCandidateNames,
                bypassLocalAndLAN: settings.bypassLocalAndLAN,
                externalProxyBlocks: externalProxyBlocksByName,
                supportsProcessPathRegex: isMetaKernel
            )

            if let scriptJSURL, let patchedJS {
                try patchedJS.write(to: scriptJSURL, atomically: true, encoding: .utf8)
            }

            do {
                try patchedYAML.write(to: activeYAMLURL, atomically: true, encoding: .utf8)
                try await client.reloadConfig(path: activeYAMLURL.path)
            } catch {
                var rollbackErrors: [String] = []
                do {
                    try originalYAML.write(to: activeYAMLURL, atomically: true, encoding: .utf8)
                } catch let rbErr {
                    rollbackErrors.append("YAML 回滚失败: \(rbErr.localizedDescription)")
                }
                if let scriptJSURL {
                    if let originalScript {
                        do {
                            try originalScript.write(to: scriptJSURL, atomically: true, encoding: .utf8)
                        } catch let rbErr {
                            rollbackErrors.append("Script.js 回滚失败: \(rbErr.localizedDescription)")
                        }
                    } else if !hadScriptFile {
                        try? FileManager.default.removeItem(at: scriptJSURL)
                    }
                }
                if rollbackErrors.isEmpty {
                    throw error
                } else {
                    throw NSError(
                        domain: "ClashAppRouter",
                        code: 2,
                        userInfo: [NSLocalizedDescriptionKey: "\(error.localizedDescription)（\(rollbackErrors.joined(separator: "; "))）"]
                    )
                }
            }

            let freshProxies = try await client.getProxies()
            proxies = freshProxies
            let freshAvailable = Set(freshProxies.keys.filter { !$0.hasPrefix("AppRouter::") })

            var selectionErrors: [String] = []
            for rule in rules where rule.isEnabled {
                let resolved = ClashConfigPatcher.buildGroupProxies(
                    for: rule,
                    availableProxies: freshAvailable,
                    selectableCandidates: selectableCandidateNames
                )
                do {
                    try await client.selectProxy(group: rule.groupName, proxy: resolved.selected)
                } catch {
                    selectionErrors.append("\(rule.displayName): \(error.localizedDescription)")
                }
                if settings.closeOldConnectionsOnSwitch {
                    _ = try? await client.closeConnectionsMatching(rule: rule)
                }
            }

            isApplying = false
            await pollLiveState()
            if selectionErrors.isEmpty {
                lastBannerMessage = "规则已同步到 \(activeClient.displayName)"
                lastError = nil
            } else {
                lastError = "规则已重载，但部分策略组切换失败: \(selectionErrors.joined(separator: "; "))"
            }
        } catch {
            lastError = "同步配置失败: \(error.localizedDescription)"
        }
    }

    public func restoreOriginalClashConfig() async {
        guard !isApplying else { return }
        isApplying = true
        defer { isApplying = false }

        let activeYAMLURL = URL(fileURLWithPath: activeClient.activeConfigPath)
        let scriptJSURL = activeClient.scriptJSPath.map { URL(fileURLWithPath: $0) }

        do {
            if let scriptJSURL, FileManager.default.fileExists(atPath: scriptJSURL.path) {
                let currentJS = try String(contentsOf: scriptJSURL, encoding: .utf8)
                let cleanJS = ClashConfigPatcher.stripScriptJS(currentJS)
                try cleanJS.write(to: scriptJSURL, atomically: true, encoding: .utf8)
            }

            if FileManager.default.fileExists(atPath: activeYAMLURL.path) {
                let currentYAML = try String(contentsOf: activeYAMLURL, encoding: .utf8)
                let cleanYAML = ClashConfigPatcher.stripClashVergeYAML(currentYAML)
                try cleanYAML.write(to: activeYAMLURL, atomically: true, encoding: .utf8)
                try await client.reloadConfig(path: activeYAMLURL.path)
            }

            for idx in rules.indices {
                rules[idx].isEnabled = false
            }
            try saveStoreOrThrow()
            isApplying = false
            await pollLiveState()
            lastBannerMessage = "已还原 \(activeClient.displayName) 原始配置（应用规则已暂停）"
            lastError = nil
        } catch {
            lastError = "还原配置失败: \(error.localizedDescription)"
        }
    }

    public func closeConnectionsForRule(id: String) async {
        guard let rule = rules.first(where: { $0.id == id }) else { return }
        do {
            let count = try await client.closeConnectionsMatching(rule: rule)
            lastBannerMessage = "已断开 \(rule.displayName) 的 \(count) 个连接"
            await pollLiveState()
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func closeConnection(id: String) async {
        do {
            try await client.closeConnection(id: id)
            await pollLiveState()
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func testDelay(for proxyName: String) async {
        guard !isTestingDelays, !testingNodeNames.contains(proxyName) else { return }
        testingNodeNames.insert(proxyName)
        defer { testingNodeNames.remove(proxyName) }

        do {
            let delay = try await client.testDelay(proxy: proxyName)
            if var node = proxies[proxyName] {
                node.delayMs = delay
                proxies[proxyName] = node
            }
        } catch {
            if var node = proxies[proxyName] {
                node.delayMs = -1
                proxies[proxyName] = node
            }
        }
    }

    public func testAllLeafNodeDelays() async {
        guard !isTestingDelays else { return }
        isTestingDelays = true
        defer {
            isTestingDelays = false
            testingNodeNames.removeAll()
        }

        let targets = selectableProxies
            .filter { !$0.isGroup && !$0.isSpecial && !$0.isInfoNode && !$0.isFromExternalSubscription }
            .map(\.name)

        await withTaskGroup(of: (String, Int?).self) { group in
            var iterator = targets.makeIterator()
            let maxConcurrent = 6
            for _ in 0..<maxConcurrent {
                if let next = iterator.next() {
                    testingNodeNames.insert(next)
                    group.addTask { [client] in
                        let ms = try? await client.testDelay(proxy: next, timeoutMs: 3500)
                        return (next, ms)
                    }
                }
            }
            for await (name, ms) in group {
                testingNodeNames.remove(name)
                if var node = proxies[name] {
                    node.delayMs = ms ?? -1
                    proxies[name] = node
                }
                if let next = iterator.next() {
                    testingNodeNames.insert(next)
                    group.addTask { [client] in
                        let ms = try? await client.testDelay(proxy: next, timeoutMs: 3500)
                        return (next, ms)
                    }
                }
            }
        }
    }

    public func activeConnectionCount(for rule: AppRouteRule) -> Int {
        connections.filter { rule.matches(process: $0.process, processPath: $0.processPath) }.count
    }

    private func evaluateStatusesAndEnforceKillSwitch() async {
        let available = Set(proxies.keys.filter { !$0.hasPrefix("AppRouter::") })
        var nextStatus: [String: RuleRuntimeStatus] = [:]

        for rule in rules {
            guard rule.isEnabled else {
                nextStatus[rule.id] = .disabled
                continue
            }
            guard let group = proxies[rule.groupName] else {
                nextStatus[rule.id] = .notSynced
                continue
            }

            let targetExists = rule.targetProxy == "DIRECT"
                || rule.targetProxy == "REJECT"
                || available.contains(rule.targetProxy)

            if !targetExists && rule.killSwitchOnMissing {
                nextStatus[rule.id] = .killSwitched(missingProxy: rule.targetProxy)
                if group.now != "REJECT" {
                    do {
                        try await client.selectProxy(group: rule.groupName, proxy: "REJECT")
                        _ = try? await client.closeConnectionsMatching(rule: rule)
                    } catch {
                        lastError = "断网保护强制切换 REJECT 失败 (\(rule.displayName)): \(error.localizedDescription)"
                    }
                }
                if !notifiedKillSwitchIDs.contains(rule.id) {
                    notifiedKillSwitchIDs.insert(rule.id)
                    sendKillSwitchNotification(rule: rule)
                }
            } else {
                notifiedKillSwitchIDs.remove(rule.id)
                nextStatus[rule.id] = .active(currentProxy: group.now ?? rule.targetProxy)
            }
        }

        statusByRuleId = nextStatus
    }

    private func saveStoreOrThrow() throws {
        let data = RouterStoreData(version: 1, settings: settings, rules: rules)
        try store.save(data)
    }

    private func patchScriptFileOnlyIfSupported() throws {
        guard let scriptPath = activeClient.scriptJSPath else { return }
        let scriptJSURL = URL(fileURLWithPath: scriptPath)
        let originalJS: String
        if FileManager.default.fileExists(atPath: scriptJSURL.path) {
            originalJS = try String(contentsOf: scriptJSURL, encoding: .utf8)
        } else {
            originalJS = "// Define main function (script entry)\n\nfunction main(config, profileName) {\n  return config;\n}\n"
        }
        let patchedJS = try ClashConfigPatcher.patchScriptJS(
            original: originalJS,
            rules: rules,
            bypassLocalAndLAN: settings.bypassLocalAndLAN,
            supportsProcessPathRegex: isMetaKernel
        )
        try patchedJS.write(to: scriptJSURL, atomically: true, encoding: .utf8)
    }

    private func patchActiveYAMLOnDiskOnly() throws {
        let activeYAMLURL = URL(fileURLWithPath: activeClient.activeConfigPath)
        let originalYAML = try String(contentsOf: activeYAMLURL, encoding: .utf8)
        let available = Set(proxies.keys.filter { !$0.hasPrefix("AppRouter::") })
        let patchedYAML = try ClashConfigPatcher.patchClashVergeYAML(
            original: originalYAML,
            rules: rules,
            availableProxies: available,
            selectableCandidates: selectableCandidateNames,
            bypassLocalAndLAN: settings.bypassLocalAndLAN,
            externalProxyBlocks: externalProxyBlocksByName,
            supportsProcessPathRegex: isMetaKernel
        )
        try patchedYAML.write(to: activeYAMLURL, atomically: true, encoding: .utf8)
    }

    private func requestNotificationPermissionIfBundle() {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func sendKillSwitchNotification(rule: AppRouteRule) {
        lastBannerMessage = "⚠️ 断网保护已触发：\(rule.displayName) 绑定的节点「\(rule.targetProxy)」已失效，已切为 REJECT"
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        let content = UNMutableNotificationContent()
        content.title = "断网保护已触发：\(rule.displayName)"
        content.body = "原绑定节点「\(rule.targetProxy)」在订阅更新后已消失，已自动阻断联网以防串 IP，请重新选择节点。"
        content.sound = .default
        let request = UNNotificationRequest(identifier: "killswitch-\(rule.id)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { [weak self] error in
            if let error {
                Task { @MainActor [weak self] in
                    self?.lastBannerMessage = "⚠️ 断网保护已触发：\(rule.displayName)（系统通知投递失败: \(error.localizedDescription)）"
                }
            }
        }
    }
}
