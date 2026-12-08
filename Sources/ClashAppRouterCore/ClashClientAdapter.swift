import AppKit
import Foundation

public enum ClashClientDetector {
    public struct ControllerConfig: Equatable, Sendable {
        public let baseURL: String?
        public let secret: String?
    }

    public static func detectAll(
        homeDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path,
        runningBundleIDs: Set<String>? = nil
    ) -> [DetectedClashClient] {
        let fm = FileManager.default
        let running = runningBundleIDs ?? Set(
            NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier?.lowercased() }
        )

        var detected: [DetectedClashClient] = []

        // 1. Clash Verge Rev
        let vergeDir = "\(homeDirectory)/Library/Application Support/io.github.clash-verge-rev.clash-verge-rev"
        let vergeConfig = "\(vergeDir)/clash-verge.yaml"
        let vergeSock = "/tmp/verge/verge-mihomo.sock"
        if fm.fileExists(atPath: vergeDir) || fm.fileExists(atPath: vergeSock) {
            let endpoint = resolveEndpoint(
                preferredSockets: [vergeSock],
                configYAMLPaths: [vergeConfig, "\(vergeDir)/config.yaml"],
                defaultHTTP: "http://127.0.0.1:9097"
            )
            let isRun = fm.fileExists(atPath: vergeSock)
                || running.contains("io.github.clash-verge-rev.clash-verge-rev")
            detected.append(
                DetectedClashClient(
                    kind: .clashVergeRev,
                    displayName: "Clash Verge Rev",
                    dataDir: vergeDir,
                    activeConfigPath: vergeConfig,
                    scriptJSPath: "\(vergeDir)/profiles/Script.js",
                    profilesDir: "\(vergeDir)/profiles",
                    profilesRegistryPath: "\(vergeDir)/profiles.yaml",
                    endpoint: endpoint,
                    isRunning: isRun,
                    configExists: fm.fileExists(atPath: vergeConfig)
                )
            )
        }

        // 2. Mihomo Party
        let partyDir = "\(homeDirectory)/Library/Application Support/mihomo-party"
        let partyConfig = "\(partyDir)/work/config.yaml"
        let partySocks = ["/tmp/mihomo-party.sock", "\(partyDir)/mihomo-party.sock"]
        if fm.fileExists(atPath: partyDir) || partySocks.contains(where: { fm.fileExists(atPath: $0) }) {
            let endpoint = resolveEndpoint(
                preferredSockets: partySocks,
                configYAMLPaths: [partyConfig, "\(partyDir)/mihomo.yaml"],
                defaultHTTP: "http://127.0.0.1:9090"
            )
            let isRun = partySocks.contains(where: { fm.fileExists(atPath: $0) })
                || running.contains { $0.contains("mihomo-party") || $0.contains("mihomoparty") }
            detected.append(
                DetectedClashClient(
                    kind: .mihomoParty,
                    displayName: "Mihomo Party",
                    dataDir: partyDir,
                    activeConfigPath: partyConfig,
                    scriptJSPath: nil,
                    profilesDir: "\(partyDir)/profiles",
                    profilesRegistryPath: "\(partyDir)/profile.yaml",
                    endpoint: endpoint,
                    isRunning: isRun,
                    configExists: fm.fileExists(atPath: partyConfig)
                )
            )
        }

        // 3. Sparkle (Mihomo Party successor)
        let sparkleDir = "\(homeDirectory)/Library/Application Support/sparkle"
        let sparkleConfig = "\(sparkleDir)/work/config.yaml"
        let sparkleSocks = ["/tmp/sparkle.sock", "\(sparkleDir)/sparkle.sock"]
        if fm.fileExists(atPath: sparkleDir) || sparkleSocks.contains(where: { fm.fileExists(atPath: $0) }) {
            let endpoint = resolveEndpoint(
                preferredSockets: sparkleSocks,
                configYAMLPaths: [sparkleConfig, "\(sparkleDir)/mihomo.yaml"],
                defaultHTTP: "http://127.0.0.1:9090"
            )
            let isRun = sparkleSocks.contains(where: { fm.fileExists(atPath: $0) })
                || running.contains { $0.contains("sparkle") }
            detected.append(
                DetectedClashClient(
                    kind: .sparkle,
                    displayName: "Sparkle",
                    dataDir: sparkleDir,
                    activeConfigPath: sparkleConfig,
                    scriptJSPath: nil,
                    profilesDir: "\(sparkleDir)/profiles",
                    profilesRegistryPath: "\(sparkleDir)/profile.yaml",
                    endpoint: endpoint,
                    isRunning: isRun,
                    configExists: fm.fileExists(atPath: sparkleConfig)
                )
            )
        }

        // 4. ClashX Meta
        let clashXMetaSupport = "\(homeDirectory)/Library/Application Support/com.metacubex.ClashX.meta"
        let dotConfigClash = "\(homeDirectory)/.config/clash"
        let hasClashXMetaApp = fm.fileExists(atPath: "/Applications/ClashX Meta.app")
            || fm.fileExists(atPath: clashXMetaSupport)
            || running.contains("com.metacubex.clashx.meta")
        if hasClashXMetaApp {
            let configDir = fm.fileExists(atPath: dotConfigClash) ? dotConfigClash : clashXMetaSupport
            let activeCfg = findBestClashXConfig(in: configDir, bundleID: "com.metacubex.ClashX.meta")
            let endpoint = resolveEndpoint(
                preferredSockets: [],
                configYAMLPaths: [activeCfg, "\(configDir)/config.yaml"],
                defaultHTTP: "http://127.0.0.1:9090"
            )
            detected.append(
                DetectedClashClient(
                    kind: .clashXMeta,
                    displayName: "ClashX Meta",
                    dataDir: configDir,
                    activeConfigPath: activeCfg,
                    scriptJSPath: nil,
                    profilesDir: configDir,
                    profilesRegistryPath: nil,
                    endpoint: endpoint,
                    isRunning: running.contains("com.metacubex.clashx.meta"),
                    configExists: fm.fileExists(atPath: activeCfg)
                )
            )
        }

        // 5. ClashX Pro / ClashX
        let clashXProSupport = "\(homeDirectory)/Library/Application Support/com.west2online.ClashXPro"
        let hasClashXPro = fm.fileExists(atPath: "/Applications/ClashX Pro.app")
            || fm.fileExists(atPath: "/Applications/ClashX.app")
            || fm.fileExists(atPath: clashXProSupport)
            || running.contains("com.west2online.clashxpro")
            || running.contains("com.west2online.clashx")
        if hasClashXPro {
            let configDir = fm.fileExists(atPath: dotConfigClash) ? dotConfigClash : clashXProSupport
            let activeCfg = findBestClashXConfig(in: configDir, bundleID: "com.west2online.ClashXPro")
            let endpoint = resolveEndpoint(
                preferredSockets: [],
                configYAMLPaths: [activeCfg, "\(configDir)/config.yaml"],
                defaultHTTP: "http://127.0.0.1:9090"
            )
            detected.append(
                DetectedClashClient(
                    kind: .clashXPro,
                    displayName: "ClashX Pro / ClashX",
                    dataDir: configDir,
                    activeConfigPath: activeCfg,
                    scriptJSPath: nil,
                    profilesDir: configDir,
                    profilesRegistryPath: nil,
                    endpoint: endpoint,
                    isRunning: running.contains("com.west2online.clashxpro") || running.contains("com.west2online.clashx"),
                    configExists: fm.fileExists(atPath: activeCfg)
                )
            )
        }

        // 6. FlClash
        let flClashCandidates = [
            "\(homeDirectory)/Library/Application Support/com.follow.clash",
            "\(homeDirectory)/Library/Containers/com.follow.clash/Data/Library/Application Support/com.follow.clash"
        ]
        if let flDir = flClashCandidates.first(where: { fm.fileExists(atPath: $0) })
            ?? (fm.fileExists(atPath: "/Applications/FlClash.app") ? flClashCandidates[0] : nil) {
            let activeCfg = firstExistingPath([
                "\(flDir)/config.yaml",
                "\(flDir)/clash.yaml",
                "\(flDir)/profiles/config.yaml"
            ]) ?? "\(flDir)/config.yaml"
            let endpoint = resolveEndpoint(
                preferredSockets: ["/tmp/FlClashSocket", "/tmp/flclash.sock"],
                configYAMLPaths: [activeCfg],
                defaultHTTP: "http://127.0.0.1:9090"
            )
            detected.append(
                DetectedClashClient(
                    kind: .flClash,
                    displayName: "FlClash",
                    dataDir: flDir,
                    activeConfigPath: activeCfg,
                    scriptJSPath: nil,
                    profilesDir: "\(flDir)/profiles",
                    profilesRegistryPath: nil,
                    endpoint: endpoint,
                    isRunning: running.contains("com.follow.clash"),
                    configExists: fm.fileExists(atPath: activeCfg)
                )
            )
        }

        return detected.sorted { lhs, rhs in
            if lhs.isRunning != rhs.isRunning { return lhs.isRunning }
            if lhs.configExists != rhs.configExists { return lhs.configExists }
            return lhs.displayName < rhs.displayName
        }
    }

    public static func resolveActiveClient(
        settings: AppSettings,
        detected: [DetectedClashClient]? = nil
    ) -> DetectedClashClient {
        let allDetected = detected ?? detectAll()

        switch settings.clientKind {
        case .auto:
            if let best = allDetected.first(where: { $0.isRunning && $0.configExists })
                ?? allDetected.first(where: { $0.isRunning })
                ?? allDetected.first(where: { $0.configExists })
                ?? allDetected.first {
                return best
            }
            return defaultClashVergeClient(settings: settings)

        case .custom:
            let endpoint: MihomoEndpoint
            switch settings.customEndpointMode {
            case .unixSocket:
                endpoint = .unixSocket(path: settings.mihomoSocketPath)
            case .http:
                let url = normalizeControllerAddress(settings.customHTTPBaseURL) ?? "http://127.0.0.1:9090"
                let sec = settings.customSecret.trimmingCharacters(in: .whitespacesAndNewlines)
                endpoint = .http(baseURL: url, secret: sec.isEmpty ? nil : sec)
            }
            let cfgPath = settings.customActiveConfigPath.trimmingCharacters(in: .whitespacesAndNewlines)
            let dataDir = cfgPath.isEmpty
                ? settings.clashVergeDataDir
                : URL(fileURLWithPath: cfgPath).deletingLastPathComponent().path
            let profDir = settings.customProfilesDir.trimmingCharacters(in: .whitespacesAndNewlines)
            let scriptPath = settings.customScriptJSPath.trimmingCharacters(in: .whitespacesAndNewlines)
            return DetectedClashClient(
                kind: .custom,
                displayName: "自定义内核",
                dataDir: dataDir,
                activeConfigPath: cfgPath.isEmpty ? "\(dataDir)/config.yaml" : cfgPath,
                scriptJSPath: scriptPath.isEmpty ? nil : scriptPath,
                profilesDir: profDir.isEmpty ? dataDir : profDir,
                profilesRegistryPath: nil,
                endpoint: endpoint,
                isRunning: true,
                configExists: FileManager.default.fileExists(atPath: cfgPath)
            )

        default:
            if let matched = allDetected.first(where: { $0.kind == settings.clientKind }) {
                return matched
            }
            return defaultClashVergeClient(settings: settings)
        }
    }

    public static func parseExternalController(fromYAML yaml: String) -> ControllerConfig {
        let lines = yaml.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var rawController: String?
        var rawSecret: String?

        for line in lines {
            guard !line.hasPrefix(" "), !line.hasPrefix("\t") else { continue }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("external-controller:") {
                rawController = parseScalar(String(trimmed.dropFirst("external-controller:".count)))
            } else if trimmed.hasPrefix("secret:") {
                rawSecret = parseScalar(String(trimmed.dropFirst("secret:".count)))
            }
        }

        let normalizedURL = rawController.flatMap { normalizeControllerAddress($0) }
        let normalizedSecret = (rawSecret?.isEmpty == false && rawSecret != "null") ? rawSecret : nil
        return ControllerConfig(baseURL: normalizedURL, secret: normalizedSecret)
    }

    public static func normalizeControllerAddress(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "null" else { return nil }
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
            return trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
        }
        if trimmed.hasPrefix(":") {
            return "http://127.0.0.1\(trimmed)"
        }
        if trimmed.hasPrefix("0.0.0.0:") {
            return "http://127.0.0.1:\(trimmed.dropFirst("0.0.0.0:".count))"
        }
        if trimmed.hasPrefix("[::]:") {
            return "http://127.0.0.1:\(trimmed.dropFirst("[::]:".count))"
        }
        return "http://\(trimmed)"
    }

    private static func resolveEndpoint(
        preferredSockets: [String],
        configYAMLPaths: [String],
        defaultHTTP: String
    ) -> MihomoEndpoint {
        let fm = FileManager.default
        for sock in preferredSockets where fm.fileExists(atPath: sock) {
            return .unixSocket(path: sock)
        }
        for path in configYAMLPaths {
            if let text = try? String(contentsOfFile: path, encoding: .utf8) {
                let parsed = parseExternalController(fromYAML: text)
                if let url = parsed.baseURL {
                    return .http(baseURL: url, secret: parsed.secret)
                }
            }
        }
        if let firstSock = preferredSockets.first {
            return .unixSocket(path: firstSock)
        }
        return .http(baseURL: defaultHTTP, secret: nil)
    }

    private static func findBestClashXConfig(in dir: String, bundleID: String) -> String {
        let fm = FileManager.default
        // Check macOS UserDefaults for ClashX's selected config name if present
        if let defaults = UserDefaults(suiteName: bundleID),
           let selectedName = defaults.string(forKey: "selectConfigName"),
           !selectedName.isEmpty {
            let candidates = [
                "\(dir)/\(selectedName).yaml",
                "\(dir)/\(selectedName).yml",
                "\(dir)/\(selectedName)"
            ]
            if let hit = firstExistingPath(candidates) {
                return hit
            }
        }

        if let defaultHit = firstExistingPath(["\(dir)/config.yaml", "\(dir)/config.yml"]),
           let text = try? String(contentsOfFile: defaultHit, encoding: .utf8),
           text.contains("proxies:") {
            return defaultHit
        }

        if let items = try? fm.contentsOfDirectory(atPath: dir) {
            let yamls = items
                .filter { $0.hasSuffix(".yaml") || $0.hasSuffix(".yml") }
                .filter { !["Country.mmdb", "cache.db"].contains($0) }
                .map { "\(dir)/\($0)" }
            // Prefer most recently modified YAML containing `proxies:`
            let sorted = yamls.sorted { a, b in
                let da = (try? fm.attributesOfItem(atPath: a)[.modificationDate] as? Date) ?? .distantPast
                let db = (try? fm.attributesOfItem(atPath: b)[.modificationDate] as? Date) ?? .distantPast
                return da > db
            }
            for path in sorted {
                if let text = try? String(contentsOfFile: path, encoding: .utf8),
                   text.contains("proxies:") {
                    return path
                }
            }
            if let first = sorted.first {
                return first
            }
        }
        return "\(dir)/config.yaml"
    }

    private static func firstExistingPath(_ paths: [String]) -> String? {
        paths.first { FileManager.default.fileExists(atPath: $0) }
    }

    private static func defaultClashVergeClient(settings: AppSettings) -> DetectedClashClient {
        let dir = settings.clashVergeDataDir
        let cfg = "\(dir)/clash-verge.yaml"
        return DetectedClashClient(
            kind: .clashVergeRev,
            displayName: "Clash Verge Rev",
            dataDir: dir,
            activeConfigPath: cfg,
            scriptJSPath: "\(dir)/profiles/Script.js",
            profilesDir: "\(dir)/profiles",
            profilesRegistryPath: "\(dir)/profiles.yaml",
            endpoint: .unixSocket(path: settings.mihomoSocketPath),
            isRunning: FileManager.default.fileExists(atPath: settings.mihomoSocketPath),
            configExists: FileManager.default.fileExists(atPath: cfg)
        )
    }

    private static func parseScalar(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("\"") {
            if let end = trimmed.dropFirst().firstIndex(of: "\"") {
                return String(trimmed[trimmed.index(after: trimmed.startIndex)..<end])
            }
        } else if trimmed.hasPrefix("'") {
            if let end = trimmed.dropFirst().firstIndex(of: "'") {
                return String(trimmed[trimmed.index(after: trimmed.startIndex)..<end])
            }
        }
        if let commentRange = trimmed.range(of: " #") {
            return String(trimmed[..<commentRange.lowerBound]).trimmingCharacters(in: .whitespaces)
        }
        return trimmed
    }
}
