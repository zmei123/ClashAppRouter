import Foundation

public enum AppMatchMode: String, Codable, CaseIterable, Sendable {
    case appBundle
    case exactBinary
    case processName

    public var displayTitle: String {
        switch self {
        case .appBundle:
            return "应用目录 (.app 全进程)"
        case .exactBinary:
            return "精确可执行文件路径"
        case .processName:
            return "进程名称 (CLI / 服务)"
        }
    }
}

public enum ClashClientKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto
    case clashVergeRev
    case mihomoParty
    case sparkle
    case clashXMeta
    case clashXPro
    case flClash
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto: return "自动识别 (推荐)"
        case .clashVergeRev: return "Clash Verge Rev"
        case .mihomoParty: return "Mihomo Party"
        case .sparkle: return "Sparkle"
        case .clashXMeta: return "ClashX Meta"
        case .clashXPro: return "ClashX Pro / ClashX"
        case .flClash: return "FlClash"
        case .custom: return "自定义 Clash / Mihomo 内核"
        }
    }
}

public enum CustomEndpointMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case unixSocket
    case http

    public var id: String { rawValue }
    public var displayTitle: String {
        switch self {
        case .unixSocket: return "Unix Socket"
        case .http: return "HTTP Controller (端口 + Secret)"
        }
    }
}

public enum MihomoEndpoint: Codable, Equatable, Hashable, Sendable {
    case unixSocket(path: String)
    case http(baseURL: String, secret: String?)

    public var displayDescription: String {
        switch self {
        case .unixSocket(let path):
            return "unix://\(path)"
        case .http(let baseURL, let secret):
            let authTag = (secret?.isEmpty == false) ? " (已配置 Secret)" : ""
            return "\(baseURL)\(authTag)"
        }
    }
}

public struct DetectedClashClient: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { "\(kind.rawValue)::\(dataDir)" }
    public let kind: ClashClientKind
    public let displayName: String
    public let dataDir: String
    public let activeConfigPath: String
    public let scriptJSPath: String?
    public let profilesDir: String?
    public let profilesRegistryPath: String?
    public let endpoint: MihomoEndpoint
    public let isRunning: Bool
    public let configExists: Bool

    public init(
        kind: ClashClientKind,
        displayName: String,
        dataDir: String,
        activeConfigPath: String,
        scriptJSPath: String?,
        profilesDir: String?,
        profilesRegistryPath: String?,
        endpoint: MihomoEndpoint,
        isRunning: Bool,
        configExists: Bool
    ) {
        self.kind = kind
        self.displayName = displayName
        self.dataDir = dataDir
        self.activeConfigPath = activeConfigPath
        self.scriptJSPath = scriptJSPath
        self.profilesDir = profilesDir
        self.profilesRegistryPath = profilesRegistryPath
        self.endpoint = endpoint
        self.isRunning = isRunning
        self.configExists = configExists
    }
}

public struct MihomoVersionInfo: Equatable, Sendable {
    public let version: String
    public let isMeta: Bool

    public init(version: String, isMeta: Bool) {
        self.version = version
        self.isMeta = isMeta
    }
}

public struct AppRouteRule: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var displayName: String
    public var bundleIdentifier: String?
    public var matchMode: AppMatchMode
    public var matchValue: String
    public var targetProxy: String
    public var isEnabled: Bool
    public var killSwitchOnMissing: Bool

    public init(
        id: String = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12).lowercased(),
        displayName: String,
        bundleIdentifier: String? = nil,
        matchMode: AppMatchMode,
        matchValue: String,
        targetProxy: String,
        isEnabled: Bool = true,
        killSwitchOnMissing: Bool = true
    ) {
        self.id = Self.sanitizeID(id)
        self.displayName = displayName
        self.bundleIdentifier = bundleIdentifier
        self.matchMode = matchMode
        self.matchValue = matchValue
        self.targetProxy = targetProxy
        self.isEnabled = isEnabled
        self.killSwitchOnMissing = killSwitchOnMissing
    }

    public var groupName: String {
        "AppRouter::\(id)"
    }

    public static func sanitizeID(_ raw: String) -> String {
        let filtered = raw.lowercased().map { ch -> Character in
            if (ch >= "a" && ch <= "z") || (ch >= "0" && ch <= "9") || ch == "-" || ch == "_" {
                return ch
            }
            return "_"
        }
        let result = String(filtered).trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        if result.isEmpty {
            return String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12)).lowercased()
        }
        return result
    }

    public static func makeID(from displayName: String) -> String {
        let ascii = displayName.lowercased().map { ch -> Character in
            if (ch >= "a" && ch <= "z") || (ch >= "0" && ch <= "9") {
                return ch
            }
            return "-"
        }
        let collapsed = String(ascii)
            .split(separator: "-")
            .filter { !$0.isEmpty }
            .joined(separator: "-")
        let suffix = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(6)).lowercased()
        if collapsed.isEmpty {
            return "app-\(suffix)"
        }
        return "\(String(collapsed.prefix(20)))-\(suffix)"
    }

    public static func normalizedMatchValue(_ raw: String, mode: AppMatchMode) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard mode != .processName, !trimmed.isEmpty else { return trimmed }
        var path = trimmed
        if path.count > 1 && path.hasSuffix("/") {
            path = String(path.dropLast())
        }
        if FileManager.default.fileExists(atPath: path) {
            return URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        }
        return path
    }

    public func matches(process: String, processPath: String) -> Bool {
        let trimmedValue = Self.normalizedMatchValue(matchValue, mode: matchMode)
        guard !trimmedValue.isEmpty else { return false }
        let resolvedProcPath: String
        if !processPath.isEmpty && FileManager.default.fileExists(atPath: processPath) {
            resolvedProcPath = URL(fileURLWithPath: processPath).resolvingSymlinksInPath().path
        } else {
            resolvedProcPath = processPath
        }
        switch matchMode {
        case .appBundle:
            let normalized = trimmedValue.hasSuffix("/") ? trimmedValue : "\(trimmedValue)/"
            return processPath.hasPrefix(normalized)
                || processPath == trimmedValue
                || resolvedProcPath.hasPrefix(normalized)
                || resolvedProcPath == trimmedValue
        case .exactBinary:
            return processPath == trimmedValue || resolvedProcPath == trimmedValue
        case .processName:
            let target = trimmedValue.lowercased()
            if process.lowercased() == target {
                return true
            }
            if !processPath.isEmpty {
                return URL(fileURLWithPath: processPath).lastPathComponent.lowercased() == target
            }
            return false
        }
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var clientKind: ClashClientKind
    public var clashVergeDataDir: String
    public var mihomoSocketPath: String
    public var customEndpointMode: CustomEndpointMode
    public var customHTTPBaseURL: String
    public var customSecret: String
    public var customActiveConfigPath: String
    public var customProfilesDir: String
    public var customScriptJSPath: String
    public var defaultKillSwitchOnMissing: Bool
    public var closeOldConnectionsOnSwitch: Bool
    public var bypassLocalAndLAN: Bool

    public init(
        clientKind: ClashClientKind = .auto,
        clashVergeDataDir: String = AppSettings.defaultClashVergeDataDir,
        mihomoSocketPath: String = "/tmp/verge/verge-mihomo.sock",
        customEndpointMode: CustomEndpointMode = .http,
        customHTTPBaseURL: String = "http://127.0.0.1:9090",
        customSecret: String = "",
        customActiveConfigPath: String = "",
        customProfilesDir: String = "",
        customScriptJSPath: String = "",
        defaultKillSwitchOnMissing: Bool = true,
        closeOldConnectionsOnSwitch: Bool = true,
        bypassLocalAndLAN: Bool = true
    ) {
        self.clientKind = clientKind
        self.clashVergeDataDir = clashVergeDataDir
        self.mihomoSocketPath = mihomoSocketPath
        self.customEndpointMode = customEndpointMode
        self.customHTTPBaseURL = customHTTPBaseURL
        self.customSecret = customSecret
        self.customActiveConfigPath = customActiveConfigPath
        self.customProfilesDir = customProfilesDir
        self.customScriptJSPath = customScriptJSPath
        self.defaultKillSwitchOnMissing = defaultKillSwitchOnMissing
        self.closeOldConnectionsOnSwitch = closeOldConnectionsOnSwitch
        self.bypassLocalAndLAN = bypassLocalAndLAN
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.clientKind = try c.decodeIfPresent(ClashClientKind.self, forKey: .clientKind) ?? .auto
        self.clashVergeDataDir = try c.decodeIfPresent(String.self, forKey: .clashVergeDataDir) ?? Self.defaultClashVergeDataDir
        self.mihomoSocketPath = try c.decodeIfPresent(String.self, forKey: .mihomoSocketPath) ?? "/tmp/verge/verge-mihomo.sock"
        self.customEndpointMode = try c.decodeIfPresent(CustomEndpointMode.self, forKey: .customEndpointMode) ?? .http
        self.customHTTPBaseURL = try c.decodeIfPresent(String.self, forKey: .customHTTPBaseURL) ?? "http://127.0.0.1:9090"
        self.customSecret = try c.decodeIfPresent(String.self, forKey: .customSecret) ?? ""
        self.customActiveConfigPath = try c.decodeIfPresent(String.self, forKey: .customActiveConfigPath) ?? ""
        self.customProfilesDir = try c.decodeIfPresent(String.self, forKey: .customProfilesDir) ?? ""
        self.customScriptJSPath = try c.decodeIfPresent(String.self, forKey: .customScriptJSPath) ?? ""
        self.defaultKillSwitchOnMissing = try c.decodeIfPresent(Bool.self, forKey: .defaultKillSwitchOnMissing) ?? true
        self.closeOldConnectionsOnSwitch = try c.decodeIfPresent(Bool.self, forKey: .closeOldConnectionsOnSwitch) ?? true
        self.bypassLocalAndLAN = try c.decodeIfPresent(Bool.self, forKey: .bypassLocalAndLAN) ?? true
    }

    public static var defaultClashVergeDataDir: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return "\(home)/Library/Application Support/io.github.clash-verge-rev.clash-verge-rev"
    }
}

public struct RouterStoreData: Codable, Equatable, Sendable {
    public var version: Int
    public var settings: AppSettings
    public var rules: [AppRouteRule]

    public init(
        version: Int = 1,
        settings: AppSettings = AppSettings(),
        rules: [AppRouteRule] = []
    ) {
        self.version = version
        self.settings = settings
        self.rules = rules
    }
}

public enum ProxyRegion: String, CaseIterable, Identifiable, Sendable {
    case all = "全部"
    case us = "🇺🇸 美国"
    case jp = "🇯🇵 日本"
    case sg = "🇸🇬 新加坡"
    case hk = "🇭🇰 香港"
    case tw = "🇹🇼 台湾"
    case uk = "🇬🇧 英国"
    case kr = "🇰🇷 韩国"
    case de = "🇩🇪 德国"
    case ca = "🇨🇦 加拿大"
    case fr = "🇫🇷 法国"
    case au = "🇦🇺 澳大利亚"
    case other = "🌐 其他"
    case groups = "📦 策略组"
    case special = "⚙️ 特殊"

    public var id: String { rawValue }

    public static func detect(name: String, isGroup: Bool, isSpecial: Bool) -> ProxyRegion {
        if isSpecial { return .special }
        if isGroup { return .groups }
        let lower = name.lowercased()
        if name.contains("🇺🇸") || name.contains("美国") || lower.contains("united states") || lower.contains("usa") || lower.range(of: #"\bus\b"#, options: .regularExpression) != nil || lower.contains("san jose") || lower.contains("los angeles") || lower.contains("seattle") || lower.contains("silicon") || lower.contains("new york") {
            return .us
        }
        if name.contains("🇯🇵") || name.contains("日本") || lower.contains("japan") || lower.contains("tokyo") || lower.contains("osaka") || lower.range(of: #"\bjp\b"#, options: .regularExpression) != nil {
            return .jp
        }
        if name.contains("🇸🇬") || name.contains("新加坡") || name.contains("狮城") || lower.contains("singapore") || lower.range(of: #"\bsg\b"#, options: .regularExpression) != nil {
            return .sg
        }
        if name.contains("🇭🇰") || name.contains("香港") || lower.contains("hong kong") || lower.contains("hongkong") || lower.range(of: #"\bhk\b"#, options: .regularExpression) != nil {
            return .hk
        }
        if name.contains("🇹🇼") || name.contains("台湾") || name.contains("台灣") || lower.contains("taiwan") || lower.contains("taipei") || lower.range(of: #"\btw\b"#, options: .regularExpression) != nil {
            return .tw
        }
        if name.contains("🇬🇧") || name.contains("英国") || lower.contains("united kingdom") || lower.contains("london") || lower.range(of: #"\buk\b"#, options: .regularExpression) != nil {
            return .uk
        }
        if name.contains("🇰🇷") || name.contains("韩国") || lower.contains("korea") || lower.contains("seoul") || lower.range(of: #"\bkr\b"#, options: .regularExpression) != nil {
            return .kr
        }
        if name.contains("🇩🇪") || name.contains("德国") || lower.contains("germany") || lower.contains("frankfurt") || lower.range(of: #"\bde\b"#, options: .regularExpression) != nil {
            return .de
        }
        if name.contains("🇨🇦") || name.contains("加拿大") || lower.contains("canada") || lower.contains("toronto") || lower.contains("vancouver") || lower.range(of: #"\bca\b"#, options: .regularExpression) != nil {
            return .ca
        }
        if name.contains("🇫🇷") || name.contains("法国") || lower.contains("france") || lower.contains("paris") || lower.range(of: #"\bfr\b"#, options: .regularExpression) != nil {
            return .fr
        }
        if name.contains("🇦🇺") || name.contains("澳大利亚") || name.contains("澳洲") || lower.contains("australia") || lower.contains("sydney") || lower.range(of: #"\bau\b"#, options: .regularExpression) != nil {
            return .au
        }
        return .other
    }
}

public struct ProxyNode: Identifiable, Hashable, Sendable {
    public var id: String { name }
    public let name: String
    public let type: String
    public let now: String?
    public let all: [String]
    public let isGroup: Bool
    public let isSpecial: Bool
    public let isInfoNode: Bool
    public let region: ProxyRegion
    public var delayMs: Int?
    public var subscriptionName: String?
    public var isFromExternalSubscription: Bool

    public init(
        name: String,
        type: String,
        now: String? = nil,
        all: [String] = [],
        delayMs: Int? = nil,
        subscriptionName: String? = nil,
        isFromExternalSubscription: Bool = false
    ) {
        self.name = name
        self.type = type
        self.now = now
        self.all = all
        self.delayMs = delayMs
        self.subscriptionName = subscriptionName
        self.isFromExternalSubscription = isFromExternalSubscription

        let groupTypes: Set<String> = ["Selector", "URLTest", "Fallback", "LoadBalance", "Relay"]
        let specialTypes: Set<String> = ["Direct", "Reject", "RejectDrop", "Pass", "Compatible"]
        let isSpecial = specialTypes.contains(type) || name == "DIRECT" || name == "REJECT" || name == "REJECT-DROP"
        let isGroup = groupTypes.contains(type)
        self.isSpecial = isSpecial
        self.isGroup = isGroup
        self.isInfoNode = Self.detectInfoNode(name: name)
        self.region = ProxyRegion.detect(name: name, isGroup: isGroup, isSpecial: isSpecial)
    }

    public static func detectInfoNode(name: String) -> Bool {
        let keywords = ["剩余流量", "套餐到期", "过期时间", "官网", "网址", "重置", "距离下次", "流量", "到期"]
        return keywords.contains { name.contains($0) }
    }
}

public struct MihomoConfigSummary: Equatable, Sendable {
    public let mode: String
    public let findProcessMode: String
    public let tunEnabled: Bool
    public let tunDevice: String?
    public let mixedPort: Int?

    public init(
        mode: String,
        findProcessMode: String,
        tunEnabled: Bool,
        tunDevice: String?,
        mixedPort: Int?
    ) {
        self.mode = mode
        self.findProcessMode = findProcessMode
        self.tunEnabled = tunEnabled
        self.tunDevice = tunDevice
        self.mixedPort = mixedPort
    }
}

public struct MihomoConnection: Identifiable, Equatable, Sendable {
    public let id: String
    public let rule: String
    public let rulePayload: String
    public let chains: [String]
    public let process: String
    public let processPath: String
    public let host: String
    public let destinationIP: String
    public let destinationPort: String
    public let network: String
    public let upload: Int64
    public let download: Int64

    public init(
        id: String,
        rule: String,
        rulePayload: String,
        chains: [String],
        process: String,
        processPath: String,
        host: String,
        destinationIP: String,
        destinationPort: String,
        network: String,
        upload: Int64,
        download: Int64
    ) {
        self.id = id
        self.rule = rule
        self.rulePayload = rulePayload
        self.chains = chains
        self.process = process
        self.processPath = processPath
        self.host = host
        self.destinationIP = destinationIP
        self.destinationPort = destinationPort
        self.network = network
        self.upload = upload
        self.download = download
    }

    public var displayDestination: String {
        let target = host.isEmpty ? destinationIP : host
        if destinationPort.isEmpty { return target }
        return "\(target):\(destinationPort)"
    }

    public var effectiveProxyChain: String {
        chains.isEmpty ? "DIRECT" : chains.reversed().joined(separator: " → ")
    }
}

public enum RuleRuntimeStatus: Equatable, Sendable {
    case active(currentProxy: String)
    case killSwitched(missingProxy: String)
    case disabled
    case notSynced

    public var isKillSwitched: Bool {
        if case .killSwitched = self { return true }
        return false
    }
}

public struct DiscoveredApp: Identifiable, Hashable, Sendable {
    public var id: String { path }
    public let name: String
    public let path: String
    public let bundleIdentifier: String?
    public let matchMode: AppMatchMode
    public let sourceDescription: String

    public init(
        name: String,
        path: String,
        bundleIdentifier: String?,
        matchMode: AppMatchMode,
        sourceDescription: String
    ) {
        self.name = name
        self.path = path
        self.bundleIdentifier = bundleIdentifier
        self.matchMode = matchMode
        self.sourceDescription = sourceDescription
    }
}
