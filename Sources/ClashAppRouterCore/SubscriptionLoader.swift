import Foundation

public struct SubscriptionProxyEntry: Identifiable, Hashable, Sendable {
    public var id: String { "\(subscriptionUID)::\(name)" }
    public let name: String
    public let type: String
    public let subscriptionUID: String
    public let subscriptionName: String
    public let rawYAMLBlock: String
    public let region: ProxyRegion
    public let isInfoNode: Bool

    public init(
        name: String,
        type: String,
        subscriptionUID: String,
        subscriptionName: String,
        rawYAMLBlock: String
    ) {
        self.name = name
        self.type = type
        self.subscriptionUID = subscriptionUID
        self.subscriptionName = subscriptionName
        self.rawYAMLBlock = rawYAMLBlock
        self.isInfoNode = ProxyNode.detectInfoNode(name: name)
        self.region = ProxyRegion.detect(name: name, isGroup: false, isSpecial: false)
    }
}

public struct ClashSubscription: Identifiable, Hashable, Sendable {
    public var id: String { uid }
    public let uid: String
    public let name: String
    public let file: String
    public let filePath: String
    public let type: String
    public let url: String?
    public let isActiveInClash: Bool
    public let uploadBytes: Int64
    public let downloadBytes: Int64
    public let totalBytes: Int64
    public let expireTimestamp: Int64
    public let nodes: [SubscriptionProxyEntry]

    public var usedBytes: Int64 {
        uploadBytes + downloadBytes
    }

    public var usageFraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1.0, max(0.0, Double(usedBytes) / Double(totalBytes)))
    }

    public var nonInfoNodeCount: Int {
        nodes.filter { !$0.isInfoNode }.count
    }

    public var formattedTrafficSummary: String? {
        guard totalBytes > 0 else { return nil }
        let fmt = ByteCountFormatter()
        fmt.countStyle = .binary
        fmt.allowedUnits = [.useGB, .useTB, .useMB]
        let used = fmt.string(fromByteCount: usedBytes)
        let total = fmt.string(fromByteCount: totalBytes)
        return "\(used) / \(total)"
    }
}

public enum SubscriptionLoader {
    public static func loadAllSubscriptions(for client: DetectedClashClient) -> [ClashSubscription] {
        switch client.kind {
        case .clashVergeRev:
            let subs = loadClashVergeSubscriptions(clashVergeDataDir: client.dataDir)
            if !subs.isEmpty { return subs }
        case .mihomoParty, .sparkle:
            let subs = loadMihomoPartySubscriptions(dataDir: client.dataDir)
            if !subs.isEmpty { return subs }
        default:
            break
        }

        // Generic YAML directory scanner (ClashX Meta / ClashX Pro / FlClash / Custom / fallback)
        let scanDir = client.profilesDir ?? client.dataDir
        return loadDirectorySubscriptions(directory: scanDir, activeConfigPath: client.activeConfigPath)
    }

    public static func loadAllSubscriptions(clashVergeDataDir: String) -> [ClashSubscription] {
        loadClashVergeSubscriptions(clashVergeDataDir: clashVergeDataDir)
    }

    public static func loadClashVergeSubscriptions(clashVergeDataDir: String) -> [ClashSubscription] {
        let baseURL = URL(fileURLWithPath: clashVergeDataDir, isDirectory: true)
        let profilesYAMLURL = baseURL.appendingPathComponent("profiles.yaml")
        guard let yamlText = try? String(contentsOf: profilesYAMLURL, encoding: .utf8) else {
            return []
        }

        let parsed = parseProfilesRegistryYAML(yamlText, idKey: "uid")
        let profilesDir = baseURL.appendingPathComponent("profiles", isDirectory: true)

        return parsed.items.compactMap { item in
            guard item.type == "remote" || item.type == "local",
                  !item.file.isEmpty else { return nil }
            let fileURL = profilesDir.appendingPathComponent(item.file)
            let displayName = item.name.isEmpty ? item.uid : item.name
            let nodes = parseFileNodes(at: fileURL, subscriptionUID: item.uid, subscriptionName: displayName)
            return ClashSubscription(
                uid: item.uid,
                name: displayName,
                file: item.file,
                filePath: fileURL.path,
                type: item.type,
                url: item.url.isEmpty ? nil : item.url,
                isActiveInClash: item.uid == parsed.currentUID,
                uploadBytes: item.upload,
                downloadBytes: item.download,
                totalBytes: item.total,
                expireTimestamp: item.expire,
                nodes: nodes
            )
        }
        .sorted { lhs, rhs in
            if lhs.isActiveInClash != rhs.isActiveInClash { return lhs.isActiveInClash }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    public static func loadMihomoPartySubscriptions(dataDir: String) -> [ClashSubscription] {
        let baseURL = URL(fileURLWithPath: dataDir, isDirectory: true)
        let registryURL = baseURL.appendingPathComponent("profile.yaml")
        guard let yamlText = try? String(contentsOf: registryURL, encoding: .utf8) else {
            return []
        }

        let parsed = parseProfilesRegistryYAML(yamlText, idKey: "id")
        let profilesDir = baseURL.appendingPathComponent("profiles", isDirectory: true)

        return parsed.items.compactMap { item in
            guard !item.uid.isEmpty else { return nil }
            let fileName = item.file.isEmpty ? "\(item.uid).yaml" : item.file
            let fileURL = profilesDir.appendingPathComponent(fileName)
            guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
            let displayName = item.name.isEmpty ? item.uid : item.name
            let nodes = parseFileNodes(at: fileURL, subscriptionUID: item.uid, subscriptionName: displayName)
            return ClashSubscription(
                uid: item.uid,
                name: displayName,
                file: fileName,
                filePath: fileURL.path,
                type: item.type.isEmpty ? (item.url.isEmpty ? "local" : "remote") : item.type,
                url: item.url.isEmpty ? nil : item.url,
                isActiveInClash: item.uid == parsed.currentUID,
                uploadBytes: item.upload,
                downloadBytes: item.download,
                totalBytes: item.total,
                expireTimestamp: item.expire,
                nodes: nodes
            )
        }
        .sorted { lhs, rhs in
            if lhs.isActiveInClash != rhs.isActiveInClash { return lhs.isActiveInClash }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    public static func loadDirectorySubscriptions(directory: String, activeConfigPath: String) -> [ClashSubscription] {
        let fm = FileManager.default
        let dirURL = URL(fileURLWithPath: directory, isDirectory: true)
        var candidateURLs: [URL] = []
        var seenPaths: Set<String> = []

        if let items = try? fm.contentsOfDirectory(
            at: dirURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) {
            for url in items {
                let ext = url.pathExtension.lowercased()
                guard ext == "yaml" || ext == "yml" else { continue }
                let lowerName = url.lastPathComponent.lowercased()
                let ignored: Set<String> = [
                    "profiles.yaml", "profile.yaml", "verge.yaml", "dns_config.yaml",
                    "merge.yaml", "clash-verge-check.yaml", "mihomo.yaml"
                ]
                if ignored.contains(lowerName) { continue }
                let resolved = url.resolvingSymlinksInPath().path
                if !seenPaths.contains(resolved) {
                    seenPaths.insert(resolved)
                    candidateURLs.append(url)
                }
            }
        }

        // Always include activeConfigPath if it wasn't inside scan directory
        if fm.fileExists(atPath: activeConfigPath) {
            let activeURL = URL(fileURLWithPath: activeConfigPath)
            let resolved = activeURL.resolvingSymlinksInPath().path
            if !seenPaths.contains(resolved) {
                seenPaths.insert(resolved)
                candidateURLs.insert(activeURL, at: 0)
            }
        }

        let resolvedActive = URL(fileURLWithPath: activeConfigPath).resolvingSymlinksInPath().path
        var results: [ClashSubscription] = []
        for url in candidateURLs {
            let displayName = url.deletingPathExtension().lastPathComponent
            let uid = url.lastPathComponent
            let nodes = parseFileNodes(at: url, subscriptionUID: uid, subscriptionName: displayName)
            guard !nodes.isEmpty else { continue }
            let isActive = url.resolvingSymlinksInPath().path == resolvedActive
            results.append(
                ClashSubscription(
                    uid: uid,
                    name: displayName,
                    file: url.lastPathComponent,
                    filePath: url.path,
                    type: "local",
                    url: nil,
                    isActiveInClash: isActive,
                    uploadBytes: 0,
                    downloadBytes: 0,
                    totalBytes: 0,
                    expireTimestamp: 0,
                    nodes: nodes
                )
            )
        }

        return results.sorted { lhs, rhs in
            if lhs.isActiveInClash != rhs.isActiveInClash { return lhs.isActiveInClash }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    private static func parseFileNodes(
        at fileURL: URL,
        subscriptionUID: String,
        subscriptionName: String
    ) -> [SubscriptionProxyEntry] {
        guard let fileText = try? String(contentsOf: fileURL, encoding: .utf8) else {
            return []
        }
        return parseProxiesFromYAML(
            fileText,
            subscriptionUID: subscriptionUID,
            subscriptionName: subscriptionName
        )
    }

    struct RawProfileItem {
        var uid: String = ""
        var type: String = ""
        var name: String = ""
        var file: String = ""
        var url: String = ""
        var upload: Int64 = 0
        var download: Int64 = 0
        var total: Int64 = 0
        var expire: Int64 = 0
    }

    static func parseProfilesRegistryYAML(_ yaml: String, idKey: String) -> (currentUID: String?, items: [RawProfileItem]) {
        let lines = yaml.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var currentUID: String?
        var items: [RawProfileItem] = []
        var current: RawProfileItem?
        var inExtra = false
        var extraIndent = 0
        let idPrefix = "- \(idKey):"

        for line in lines {
            if !line.hasPrefix(" "), !line.hasPrefix("\t") {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("current:") {
                    currentUID = unquote(String(trimmed.dropFirst("current:".count)))
                    continue
                }
            }

            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }

            if trimmed.hasPrefix(idPrefix) {
                if let item = current { items.append(item) }
                var next = RawProfileItem()
                next.uid = unquote(String(trimmed.dropFirst(idPrefix.count)))
                current = next
                inExtra = false
                continue
            }

            guard var item = current else { continue }
            let indent = line.prefix(while: { $0 == " " }).count

            if inExtra && indent <= extraIndent {
                inExtra = false
            }

            if inExtra {
                if trimmed.hasPrefix("upload:") {
                    item.upload = Int64(unquote(String(trimmed.dropFirst("upload:".count)))) ?? 0
                } else if trimmed.hasPrefix("download:") {
                    item.download = Int64(unquote(String(trimmed.dropFirst("download:".count)))) ?? 0
                } else if trimmed.hasPrefix("total:") {
                    item.total = Int64(unquote(String(trimmed.dropFirst("total:".count)))) ?? 0
                } else if trimmed.hasPrefix("expire:") {
                    item.expire = Int64(unquote(String(trimmed.dropFirst("expire:".count)))) ?? 0
                }
            } else {
                if trimmed == "extra:" {
                    inExtra = true
                    extraIndent = indent
                } else if trimmed.hasPrefix("type:") {
                    item.type = unquote(String(trimmed.dropFirst("type:".count)))
                } else if trimmed.hasPrefix("name:") {
                    let val = unquote(String(trimmed.dropFirst("name:".count)))
                    item.name = (val == "null") ? "" : val
                } else if trimmed.hasPrefix("file:") {
                    item.file = unquote(String(trimmed.dropFirst("file:".count)))
                } else if trimmed.hasPrefix("url:") {
                    let val = unquote(String(trimmed.dropFirst("url:".count)))
                    item.url = (val == "null") ? "" : val
                }
            }
            current = item
        }
        if let item = current { items.append(item) }
        return (currentUID, items)
    }

    public static func parseProxiesFromYAML(
        _ yaml: String,
        subscriptionUID: String,
        subscriptionName: String
    ) -> [SubscriptionProxyEntry] {
        let lines = yaml.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        guard let proxiesStart = lines.firstIndex(where: { line in
            !line.hasPrefix(" ") && !line.hasPrefix("\t") &&
            line.trimmingCharacters(in: .whitespaces).hasPrefix("proxies") &&
            line.contains(":")
        }) else {
            return []
        }

        var entries: [SubscriptionProxyEntry] = []
        var idx = proxiesStart + 1

        while idx < lines.count {
            let line = lines[idx]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                idx += 1
                continue
            }
            if !line.hasPrefix(" ") && !line.hasPrefix("\t") && !trimmed.hasPrefix("-") {
                break
            }

            if trimmed.hasPrefix("- ") {
                let itemIndent = line.prefix(while: { $0 == " " }).count
                if trimmed.hasPrefix("- {") {
                    let normalized = String(trimmed)
                    if let name = extractFlowField("name", from: normalized) {
                        let type = extractFlowField("type", from: normalized) ?? "Proxy"
                        entries.append(
                            SubscriptionProxyEntry(
                                name: name,
                                type: type,
                                subscriptionUID: subscriptionUID,
                                subscriptionName: subscriptionName,
                                rawYAMLBlock: normalized
                            )
                        )
                    }
                    idx += 1
                } else {
                    var blockLines: [String] = [String(line.dropFirst(itemIndent))]
                    var j = idx + 1
                    while j < lines.count {
                        let subLine = lines[j]
                        let subTrim = subLine.trimmingCharacters(in: .whitespaces)
                        if subTrim.isEmpty || subTrim.hasPrefix("#") {
                            j += 1
                            continue
                        }
                        let subIndent = subLine.prefix(while: { $0 == " " }).count
                        if subIndent <= itemIndent {
                            break
                        }
                        blockLines.append(String(subLine.dropFirst(itemIndent)))
                        j += 1
                    }
                    let rawBlock = blockLines.joined(separator: "\n")
                    if let name = extractBlockField("name", from: blockLines) {
                        let type = extractBlockField("type", from: blockLines) ?? "Proxy"
                        entries.append(
                            SubscriptionProxyEntry(
                                name: name,
                                type: type,
                                subscriptionUID: subscriptionUID,
                                subscriptionName: subscriptionName,
                                rawYAMLBlock: rawBlock
                            )
                        )
                    }
                    idx = j
                }
            } else {
                idx += 1
            }
        }

        return entries
    }

    public static func refreshRemoteSubscription(
        _ subscription: ClashSubscription
    ) async throws -> Int {
        guard let urlStr = subscription.url, let url = URL(string: urlStr) else {
            throw NSError(
                domain: "ClashAppRouter",
                code: 101,
                userInfo: [NSLocalizedDescriptionKey: "订阅「\(subscription.name)」没有远程链接，无法在线刷新"]
            )
        }

        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        req.setValue("clash-verge/v2.2.0", forHTTPHeaderField: "User-Agent")
        req.setValue("*/*", forHTTPHeaderField: "Accept")

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw NSError(
                domain: "ClashAppRouter",
                code: 102,
                userInfo: [NSLocalizedDescriptionKey: "拉取订阅「\(subscription.name)」失败 (HTTP \(code))"]
            )
        }

        guard let text = String(data: data, encoding: .utf8),
              text.contains("proxies:") else {
            throw NSError(
                domain: "ClashAppRouter",
                code: 103,
                userInfo: [NSLocalizedDescriptionKey: "订阅返回内容不包含有效的 Clash proxies 配置，已取消覆盖"]
            )
        }

        let parsedNodes = parseProxiesFromYAML(
            text,
            subscriptionUID: subscription.uid,
            subscriptionName: subscription.name
        )
        guard !parsedNodes.isEmpty else {
            throw NSError(
                domain: "ClashAppRouter",
                code: 104,
                userInfo: [NSLocalizedDescriptionKey: "订阅中未解析到任何有效节点，已取消覆盖"]
            )
        }

        let fileURL = URL(fileURLWithPath: subscription.filePath)
        try text.write(to: fileURL, atomically: true, encoding: .utf8)
        return parsedNodes.count
    }

    private static func extractFlowField(_ key: String, from line: String) -> String? {
        let pattern = "(?:\\{|,)\\s*\(NSRegularExpression.escapedPattern(for: key))\\s*:\\s*('([^']*)'|\"([^\"]*)\"|([^,}]+))"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = line as NSString
        let range = NSRange(location: 0, length: ns.length)
        guard let match = regex.firstMatch(in: line, range: range) else { return nil }
        for group in [2, 3, 4] {
            let r = match.range(at: group)
            if r.location != NSNotFound {
                return ns.substring(with: r).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return nil
    }

    private static func extractBlockField(_ key: String, from lines: [String]) -> String? {
        for line in lines {
            var trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("- ") {
                trimmed = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            }
            if trimmed.hasPrefix("\(key):") {
                return unquote(String(trimmed.dropFirst(key.count + 1)))
            }
        }
        return nil
    }

    private static func unquote(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("\""), trimmed.hasSuffix("\""), trimmed.count >= 2 {
            return String(trimmed.dropFirst().dropLast())
        }
        if trimmed.hasPrefix("'"), trimmed.hasSuffix("'"), trimmed.count >= 2 {
            return String(trimmed.dropFirst().dropLast())
        }
        if let commentRange = trimmed.range(of: " #") {
            return String(trimmed[..<commentRange.lowerBound]).trimmingCharacters(in: .whitespaces)
        }
        return trimmed
    }
}
