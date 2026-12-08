import Foundation

public enum ConfigPatcherError: LocalizedError, Equatable {
    case missingSection(String)
    case invalidMatchValue(String)
    case unsupportedScriptSyntax(String)

    public var errorDescription: String? {
        switch self {
        case .missingSection(let name):
            return "Clash 配置文件中缺少顶层字段: \(name)"
        case .invalidMatchValue(let detail):
            return "规则匹配值无效: \(detail)"
        case .unsupportedScriptSyntax(let detail):
            return "当前 profiles/Script.js 使用了不支持的模块语法: \(detail)"
        }
    }
}

public enum ClashConfigPatcher {
    public static let proxiesBeginMarker = "# === CLASH_APP_ROUTER_PROXIES_BEGIN ==="
    public static let proxiesEndMarker = "# === CLASH_APP_ROUTER_PROXIES_END ==="
    public static let groupsBeginMarker = "# === CLASH_APP_ROUTER_GROUPS_BEGIN ==="
    public static let groupsEndMarker = "# === CLASH_APP_ROUTER_GROUPS_END ==="
    public static let rulesBeginMarker = "# === CLASH_APP_ROUTER_RULES_BEGIN ==="
    public static let rulesEndMarker = "# === CLASH_APP_ROUTER_RULES_END ==="

    public static let jsBeginMarker = "// === CLASH_APP_ROUTER_BEGIN ==="
    public static let jsEndMarker = "// === CLASH_APP_ROUTER_END ==="
    public static let jsOrigBeginMarker = "// === CLASH_APP_ROUTER_ORIG_BEGIN ==="
    public static let jsOrigEndMarker = "// === CLASH_APP_ROUTER_ORIG_END ==="

    public static let bypassRules: [String] = [
        "IP-CIDR,127.0.0.0/8,DIRECT,no-resolve",
        "IP-CIDR6,::1/128,DIRECT,no-resolve",
        "DOMAIN,localhost,DIRECT",
        "DOMAIN-SUFFIX,local,DIRECT",
        "IP-CIDR,10.0.0.0/8,DIRECT,no-resolve",
        "IP-CIDR,172.16.0.0/12,DIRECT,no-resolve",
        "IP-CIDR,192.168.0.0/16,DIRECT,no-resolve"
    ]

    public static func yamlQuote(_ value: String) -> String {
        var out = "\""
        out.reserveCapacity(value.count + 8)
        for scalar in value.unicodeScalars {
            switch scalar.value {
            case 0x5C: out += "\\\\"
            case 0x22: out += "\\\""
            case 0x0A: out += "\\n"
            case 0x0D: out += "\\r"
            case 0x09: out += "\\t"
            case 0x00: out += "\\0"
            case 0x01...0x08, 0x0B, 0x0C, 0x0E...0x1F, 0x7F:
                out += String(format: "\\x%02X", scalar.value)
            default:
                out.unicodeScalars.append(scalar)
            }
        }
        out += "\""
        return out
    }

    public static func regexEscape(_ value: String) -> String {
        let specials = Set(#"\.+*?^$()[]{}|"#)
        var out = ""
        out.reserveCapacity(value.count + 8)
        for ch in value {
            if specials.contains(ch) {
                out.append("\\")
            }
            out.append(ch)
        }
        return out
    }

    public static func validateRule(_ rule: AppRouteRule) throws {
        let trimmed = rule.matchValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw ConfigPatcherError.invalidMatchValue("应用「\(rule.displayName)」的匹配路径/进程名不能为空")
        }
        guard !trimmed.contains(","), !trimmed.contains("\n"), !trimmed.contains("\r") else {
            throw ConfigPatcherError.invalidMatchValue("应用「\(rule.displayName)」的路径或进程名包含逗号或换行符（Mihomo 规则语法不支持）: \(trimmed)")
        }
    }

    public static func buildRuleExpression(
        for rule: AppRouteRule,
        supportsProcessPathRegex: Bool = true
    ) throws -> String {
        try validateRule(rule)
        let normalized = AppRouteRule.normalizedMatchValue(rule.matchValue, mode: rule.matchMode)
        switch rule.matchMode {
        case .appBundle:
            if !supportsProcessPathRegex {
                let execName = resolveExecutableName(forAppBundlePath: normalized)
                return "PROCESS-NAME,\(execName),\(rule.groupName)"
            }
            let base = normalized.hasSuffix("/") ? String(normalized.dropLast()) : normalized
            let pattern = "^\(regexEscape(base))/.*"
            return "PROCESS-PATH-REGEX,\(pattern),\(rule.groupName)"
        case .exactBinary:
            if !supportsProcessPathRegex {
                let procName = URL(fileURLWithPath: normalized).lastPathComponent
                return "PROCESS-NAME,\(procName),\(rule.groupName)"
            }
            let pattern = "^\(regexEscape(normalized))$"
            return "PROCESS-PATH-REGEX,\(pattern),\(rule.groupName)"
        case .processName:
            return "PROCESS-NAME,\(normalized),\(rule.groupName)"
        }
    }

    public static func resolveExecutableName(forAppBundlePath appPath: String) -> String {
        let appURL = URL(fileURLWithPath: appPath)
        let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
        if let data = try? Data(contentsOf: plistURL),
           let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
           let exec = plist["CFBundleExecutable"] as? String,
           !exec.isEmpty, !exec.contains(",") {
            return exec
        }
        return appURL.deletingPathExtension().lastPathComponent
    }

    public static func buildGroupProxies(
        for rule: AppRouteRule,
        availableProxies: Set<String>,
        selectableCandidates: [String]
    ) -> (selected: String, orderedList: [String], isKillSwitched: Bool) {
        let cleanCandidates = selectableCandidates.filter { !$0.hasPrefix("AppRouter::") }
        let isSpecial = rule.targetProxy == "DIRECT" || rule.targetProxy == "REJECT"
        let isAvailable = isSpecial || availableProxies.contains(rule.targetProxy)

        let effectiveTarget: String
        let killSwitched: Bool
        if isAvailable {
            effectiveTarget = rule.targetProxy
            killSwitched = false
        } else if rule.killSwitchOnMissing {
            effectiveTarget = "REJECT"
            killSwitched = true
        } else {
            effectiveTarget = "DIRECT"
            killSwitched = false
        }

        var seen = Set<String>()
        var list: [String] = []
        func appendUnique(_ item: String) {
            if !item.isEmpty && !seen.contains(item) {
                seen.insert(item)
                list.append(item)
            }
        }

        appendUnique(effectiveTarget)
        for candidate in cleanCandidates {
            appendUnique(candidate)
        }
        appendUnique("DIRECT")
        appendUnique("REJECT")

        return (effectiveTarget, list, killSwitched)
    }

    public static func stripClashVergeYAML(_ content: String) -> String {
        let normalized = content.replacingOccurrences(of: "\r\n", with: "\n")
        var lines = normalized.components(separatedBy: "\n")
        lines = removeBlock(lines: lines, begin: proxiesBeginMarker, end: proxiesEndMarker)
        lines = removeBlock(lines: lines, begin: groupsBeginMarker, end: groupsEndMarker)
        lines = removeBlock(lines: lines, begin: rulesBeginMarker, end: rulesEndMarker)
        lines = stripUnmarkedAppRouterEntries(lines: lines)
        return lines.joined(separator: "\n")
    }

    /// Removes any unmarked `AppRouter::` proxy-groups and rules that Clash Verge Rev
    /// may have serialized from `Script.js` (YAML serialization strips comment markers).
    private static func stripUnmarkedAppRouterEntries(lines: [String]) -> [String] {
        var result: [String] = []
        var section: String? = nil
        var skippingGroupIndent: Int? = nil

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let isTopLevel = !line.hasPrefix(" ") && !line.hasPrefix("\t") && !trimmed.isEmpty && !trimmed.hasPrefix("#") && !trimmed.hasPrefix("-")

            if isTopLevel {
                skippingGroupIndent = nil
                if trimmed.hasPrefix("proxy-groups") && trimmed.contains(":") {
                    section = "proxy-groups"
                } else if trimmed.hasPrefix("rules") && trimmed.contains(":") {
                    section = "rules"
                } else {
                    section = nil
                }
                result.append(line)
                continue
            }

            if let skipIndent = skippingGroupIndent {
                if trimmed.isEmpty || trimmed.hasPrefix("#") {
                    continue
                }
                let indent = line.prefix(while: { $0 == " " }).count
                if indent > skipIndent || (indent == skipIndent && !trimmed.hasPrefix("- ")) {
                    continue
                }
                skippingGroupIndent = nil
            }

            if section == "proxy-groups" && trimmed.hasPrefix("- name:") {
                let rawName = String(trimmed.dropFirst("- name:".count))
                let parsedName = parseYAMLScalar(rawName)
                if parsedName.hasPrefix("AppRouter::") {
                    skippingGroupIndent = line.prefix(while: { $0 == " " }).count
                    continue
                }
            }

            if section == "rules" && trimmed.hasPrefix("- ") {
                let rawRule = String(trimmed.dropFirst(2))
                let parsedRule = parseYAMLScalar(rawRule)
                if parsedRule.contains(",AppRouter::") {
                    continue
                }
            }

            result.append(line)
        }
        return result
    }

    public static func patchClashVergeYAML(
        original: String,
        rules: [AppRouteRule],
        availableProxies: Set<String>,
        selectableCandidates: [String],
        bypassLocalAndLAN: Bool,
        externalProxyBlocks: [String: String] = [:],
        supportsProcessPathRegex: Bool = true
    ) throws -> String {
        let stripped = stripClashVergeYAML(original)
        let enabledRules = rules.filter(\.isEnabled)
        if enabledRules.isEmpty {
            return stripped
        }

        for rule in enabledRules {
            try validateRule(rule)
        }

        var lines = stripped.components(separatedBy: "\n")

        // Collect any cross-subscription proxies required by enabled rules that aren't already in active YAML
        let existingYAMLProxyNames = Set(
            SubscriptionLoader.parseProxiesFromYAML(stripped, subscriptionUID: "_active", subscriptionName: "_active").map(\.name)
        )
        var injectedProxyNames: Set<String> = []
        var proxyLines: [String] = []
        for rule in enabledRules {
            let target = rule.targetProxy
            if target != "DIRECT" && target != "REJECT"
                && !availableProxies.contains(target)
                && !existingYAMLProxyNames.contains(target)
                && !injectedProxyNames.contains(target) {
                if let rawBlock = externalProxyBlocks[target] {
                    injectedProxyNames.insert(target)
                    proxyLines.append(contentsOf: rawBlock.components(separatedBy: "\n"))
                }
            }
        }

        let effectiveAvailable = availableProxies.union(injectedProxyNames)
        let effectiveCandidates = selectableCandidates + Array(injectedProxyNames).sorted()

        var groupLines: [String] = [groupsBeginMarker]
        for rule in enabledRules {
            let resolved = buildGroupProxies(
                for: rule,
                availableProxies: effectiveAvailable,
                selectableCandidates: effectiveCandidates
            )
            groupLines.append("- name: \(yamlQuote(rule.groupName))")
            groupLines.append("  type: select")
            groupLines.append("  proxies:")
            for item in resolved.orderedList {
                groupLines.append("  - \(yamlQuote(item))")
            }
        }
        groupLines.append(groupsEndMarker)

        var ruleLines: [String] = [rulesBeginMarker]
        if bypassLocalAndLAN {
            for guardRule in bypassRules {
                ruleLines.append("- \(yamlQuote(guardRule))")
            }
        }
        for rule in enabledRules {
            let expr = try buildRuleExpression(for: rule, supportsProcessPathRegex: supportsProcessPathRegex)
            ruleLines.append("- \(yamlQuote(expr))")
        }
        ruleLines.append(rulesEndMarker)

        if !proxyLines.isEmpty {
            let wrappedProxies = [proxiesBeginMarker] + proxyLines + [proxiesEndMarker]
            lines = try insertAfterTopLevelKey(lines: lines, key: "proxies", block: wrappedProxies)
        }
        lines = try insertAfterTopLevelKey(lines: lines, key: "proxy-groups", block: groupLines)
        lines = try insertAfterTopLevelKey(lines: lines, key: "rules", block: ruleLines)

        return lines.joined(separator: "\n")
    }

    public static func stripScriptJS(_ content: String) -> String {
        let normalized = content.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        if let outerStart = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == jsBeginMarker }),
           let outerEnd = lines.lastIndex(where: { $0.trimmingCharacters(in: .whitespaces) == jsEndMarker }),
           outerStart < outerEnd {
            let innerSlice = lines[outerStart...outerEnd]
            if let origStart = innerSlice.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == jsOrigBeginMarker }),
               let origEnd = innerSlice.lastIndex(where: { $0.trimmingCharacters(in: .whitespaces) == jsOrigEndMarker }),
               origStart < origEnd {
                return Array(lines[(origStart + 1)..<origEnd]).joined(separator: "\n")
            }
        }

        let cleaned = removeBlock(lines: lines, begin: jsBeginMarker, end: jsEndMarker)
        return cleaned.joined(separator: "\n")
    }

    public static func patchScriptJS(
        original: String,
        rules: [AppRouteRule],
        bypassLocalAndLAN: Bool,
        supportsProcessPathRegex: Bool = true
    ) throws -> String {
        let cleanOriginal = stripScriptJS(original)
        let enabledRules = rules.filter(\.isEnabled)
        if enabledRules.isEmpty {
            return cleanOriginal
        }

        if cleanOriginal.range(of: #"(?m)^\s*(export\s+default|export\s+(function|const|let|var)|import\s+)"#, options: .regularExpression) != nil {
            throw ConfigPatcherError.unsupportedScriptSyntax("检测到 ES Module (import/export) 语法，无法安全包装进全局脚本")
        }

        struct JSRulePayload: Codable {
            let id: String
            let groupName: String
            let targetProxy: String
            let killSwitchOnMissing: Bool
            let ruleExpr: String
        }

        let payloadItems = try enabledRules.map { rule in
            JSRulePayload(
                id: rule.id,
                groupName: rule.groupName,
                targetProxy: rule.targetProxy,
                killSwitchOnMissing: rule.killSwitchOnMissing,
                ruleExpr: try buildRuleExpression(for: rule, supportsProcessPathRegex: supportsProcessPathRegex)
            )
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let rulesJSON = (try? String(data: encoder.encode(payloadItems), encoding: .utf8)) ?? "[]"
        let bypassJSON = (try? String(data: encoder.encode(bypassLocalAndLAN ? bypassRules : []), encoding: .utf8)) ?? "[]"

        return """
        \(jsBeginMarker)
        // Managed by ClashAppRouter. Do not edit manually.
        const __clashAppRouterOrigMain = (function () {
        \(jsOrigBeginMarker)
        \(cleanOriginal)
        \(jsOrigEndMarker)
          return typeof main === "function" ? main : function (c) { return c; };
        })();

        function __clashAppRouterApply(config) {
          if (!config || typeof config !== "object") return config;
          const appRules = \(rulesJSON);
          const bypassRules = \(bypassJSON);
          if (!appRules.length) return config;

          const existingProxies = Array.isArray(config.proxies) ? config.proxies.map(p => p && p.name).filter(Boolean) : [];
          const rawGroups = Array.isArray(config["proxy-groups"]) ? config["proxy-groups"] : [];
          const cleanedGroups = rawGroups.filter(g => !(g && typeof g.name === "string" && g.name.startsWith("AppRouter::")));
          const existingGroupNames = cleanedGroups.map(g => g && g.name).filter(Boolean);

          const available = new Set(["DIRECT", "REJECT", ...existingProxies, ...existingGroupNames]);
          const candidates = [...existingGroupNames, ...existingProxies];

          const generatedGroups = appRules.map(rule => {
            const targetAvailable = available.has(rule.targetProxy);
            const firstChoice = targetAvailable ? rule.targetProxy : (rule.killSwitchOnMissing ? "REJECT" : "DIRECT");
            const ordered = [];
            const seen = new Set();
            const pushUnique = (name) => {
              if (name && !seen.has(name)) {
                seen.add(name);
                ordered.push(name);
              }
            };
            pushUnique(firstChoice);
            for (const c of candidates) {
              if (!c.startsWith("AppRouter::")) pushUnique(c);
            }
            pushUnique("DIRECT");
            pushUnique("REJECT");
            return {
              name: rule.groupName,
              type: "select",
              proxies: ordered
            };
          });

          config["proxy-groups"] = [...generatedGroups, ...cleanedGroups];

          const existingRules = (Array.isArray(config.rules) ? config.rules : [])
            .filter(r => !(typeof r === "string" && r.includes(",AppRouter::")));
          const existingRuleSet = new Set(existingRules.slice(0, 30));
          const dedupedBypass = bypassRules.filter(b => !existingRuleSet.has(b));
          const injectedRules = [...dedupedBypass, ...appRules.map(r => r.ruleExpr)];
          config.rules = [...injectedRules, ...existingRules];
          return config;
        }

        function main(config, profileName) {
          const base = __clashAppRouterOrigMain(config, profileName);
          return __clashAppRouterApply(base || config);
        }
        \(jsEndMarker)
        """
    }

    public static func activeProfileName(fromProfilesYAML yaml: String) -> String? {
        let lines = yaml.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var currentUID: String?

        // Only match top-level `current:` (column 0, no leading indentation)
        for line in lines {
            guard !line.hasPrefix(" "), !line.hasPrefix("\t") else { continue }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("current:") {
                let raw = String(trimmed.dropFirst("current:".count))
                let parsed = parseYAMLScalar(raw)
                if !parsed.isEmpty && parsed != "null" {
                    currentUID = parsed
                    break
                }
            }
        }
        guard let currentUID else { return nil }

        var matchedItem = false
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("- uid:") {
                let uid = parseYAMLScalar(String(trimmed.dropFirst("- uid:".count)))
                matchedItem = (uid == currentUID)
            } else if matchedItem && trimmed.hasPrefix("name:") {
                let rawName = parseYAMLScalar(String(trimmed.dropFirst("name:".count)))
                if !rawName.isEmpty && rawName != "null" {
                    return rawName
                }
                return currentUID
            }
        }
        return currentUID
    }

    private static func parseYAMLScalar(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("\"") {
            if let endQuote = trimmed.dropFirst().firstIndex(of: "\"") {
                return String(trimmed[trimmed.index(after: trimmed.startIndex)..<endQuote])
            }
        } else if trimmed.hasPrefix("'") {
            if let endQuote = trimmed.dropFirst().firstIndex(of: "'") {
                return String(trimmed[trimmed.index(after: trimmed.startIndex)..<endQuote])
            }
        }
        // Strip inline YAML comment outside quotes
        if let commentRange = trimmed.range(of: " #") {
            return String(trimmed[..<commentRange.lowerBound]).trimmingCharacters(in: .whitespaces)
        }
        return trimmed
    }

    private static func removeBlock(lines: [String], begin: String, end: String) -> [String] {
        var result: [String] = []
        var skipping = false
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == begin {
                skipping = true
                continue
            }
            if skipping {
                if trimmed == end {
                    skipping = false
                }
                continue
            }
            result.append(line)
        }
        return result
    }

    private static func insertAfterTopLevelKey(lines: [String], key: String, block: [String]) throws -> [String] {
        var output = lines
        let keyRegex = try NSRegularExpression(pattern: "^\(NSRegularExpression.escapedPattern(for: key))\\s*:(.*)$")
        for idx in output.indices {
            let line = output[idx]
            guard !line.hasPrefix(" "), !line.hasPrefix("\t") else { continue }
            let nsLine = line as NSString
            let range = NSRange(location: 0, length: nsLine.length)
            if let match = keyRegex.firstMatch(in: line, range: range) {
                let remainder = nsLine.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces)
                if remainder == "[]" || remainder == "null" {
                    output[idx] = "\(key):"
                }
                output.insert(contentsOf: block, at: idx + 1)
                return output
            }
        }
        throw ConfigPatcherError.missingSection(key)
    }
}
