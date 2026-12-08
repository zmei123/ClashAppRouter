import Foundation
import Testing
@testable import ClashAppRouterCore

@Suite("ClashAppRouterCore Tests")
struct ClashAppRouterCoreTests {
    @Test("URL path segment encoding produces pure ASCII and round-trips Chinese/emoji/symbols")
    func encodePathSegmentPureASCII() {
        let raw = "🇯🇵AWS日本01 | 电信/移动"
        let encoded = UnixSocketHTTPClient.encodePathSegment(raw)
        #expect(encoded.allSatisfy { $0.isASCII })
        #expect(!encoded.contains(" "))
        #expect(!encoded.contains("|"))
        #expect(!encoded.contains("/"))
        #expect(encoded.removingPercentEncoding == raw)
    }

    @Test("HTTP response parsing with Content-Length, truncation rejection, and 204 no-body")
    func parseHTTPResponseContentLengthAndNoBody() throws {
        let raw = Data("HTTP/1.1 200 OK\r\nContent-Length: 15\r\nContent-Type: application/json\r\n\r\n{\"ok\":true}extra".utf8)
        let parsed = try UnixSocketHTTPClient.parseHTTPResponse(raw)
        #expect(parsed.statusCode == 200)
        #expect(String(data: parsed.body, encoding: .utf8) == "{\"ok\":true}extr")

        let truncated = Data("HTTP/1.1 200 OK\r\nContent-Length: 50\r\n\r\nshort".utf8)
        #expect(throws: UnixSocketError.self) {
            _ = try UnixSocketHTTPClient.parseHTTPResponse(truncated)
        }

        let noContent = Data("HTTP/1.1 204 No Content\r\n\r\nignored".utf8)
        let parsed204 = try UnixSocketHTTPClient.parseHTTPResponse(noContent)
        #expect(parsed204.statusCode == 204)
        #expect(parsed204.body.isEmpty)
    }

    @Test("HTTP chunked decoding succeeds on valid stream and rejects incomplete stream")
    func parseHTTPResponseChunked() throws {
        let rawStr = "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n7;ext=1\r\n world!\r\n0\r\n\r\n"
        let parsed = try UnixSocketHTTPClient.parseHTTPResponse(Data(rawStr.utf8))
        #expect(parsed.statusCode == 200)
        #expect(String(data: parsed.body, encoding: .utf8) == "hello world!")

        let missingTerminator = Data("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n".utf8)
        #expect(throws: UnixSocketError.self) {
            _ = try UnixSocketHTTPClient.parseHTTPResponse(missingTerminator)
        }
    }

    @Test("Rule expression generation and comma rejection")
    func ruleExpressionGenerationAndValidation() throws {
        let appRule = AppRouteRule(
            id: "claude-1",
            displayName: "Claude",
            matchMode: .appBundle,
            matchValue: "/Applications/Claude.app",
            targetProxy: "🇺🇸 美国节点"
        )
        #expect(
            try ClashConfigPatcher.buildRuleExpression(for: appRule) ==
            #"PROCESS-PATH-REGEX,^/Applications/Claude\.app/.*,AppRouter::claude-1"#
        )

        let cliRule = AppRouteRule(
            id: "codex-1",
            displayName: "Codex",
            matchMode: .processName,
            matchValue: "codex",
            targetProxy: "🇯🇵 日本节点"
        )
        #expect(
            try ClashConfigPatcher.buildRuleExpression(for: cliRule) ==
            "PROCESS-NAME,codex,AppRouter::codex-1"
        )

        let commaRule = AppRouteRule(
            id: "bad-1",
            displayName: "Bad",
            matchMode: .appBundle,
            matchValue: "/Applications/Foo,Bar.app",
            targetProxy: "DIRECT"
        )
        #expect(throws: ConfigPatcherError.self) {
            _ = try ClashConfigPatcher.buildRuleExpression(for: commaRule)
        }
    }

    @Test("YAML escaping control chars, top-level key spacing, Kill Switch, and lossless restore")
    func yamlPatchIdempotencyKillSwitchAndRestore() throws {
        #expect(ClashConfigPatcher.yamlQuote("A\tB\"C\\D") == #"\"A\tB\"C\\D\""#.replacingOccurrences(of: #"\"A"#, with: "\"A").replacingOccurrences(of: #"D\""#, with: "D\""))
        #expect(ClashConfigPatcher.yamlQuote("node\t01") == "\"node\\t01\"")

        let sampleYAML = """
        mode: rule
        proxies:
        - name: 🇺🇸US-01
          type: vless
        proxy-groups :
        - name: 🚀节点选择
          type: select
          proxies:
          - 🇺🇸US-01
        rules:
        - DOMAIN-SUFFIX,local,DIRECT
        - MATCH,🚀节点选择
        """

        let rules = [
            AppRouteRule(
                id: "claude-a1",
                displayName: "Claude",
                matchMode: .appBundle,
                matchValue: "/Applications/Claude.app",
                targetProxy: "🇺🇸US-01",
                isEnabled: true,
                killSwitchOnMissing: true
            ),
            AppRouteRule(
                id: "cursor-b2",
                displayName: "Cursor",
                matchMode: .appBundle,
                matchValue: "/Applications/Cursor.app",
                targetProxy: "🇯🇵MissingNode",
                isEnabled: true,
                killSwitchOnMissing: true
            )
        ]

        let patched1 = try ClashConfigPatcher.patchClashVergeYAML(
            original: sampleYAML,
            rules: rules,
            availableProxies: ["🇺🇸US-01", "🚀节点选择"],
            selectableCandidates: ["🚀节点选择", "🇺🇸US-01"],
            bypassLocalAndLAN: true
        )

        #expect(patched1.contains(ClashConfigPatcher.groupsBeginMarker))
        #expect(patched1.contains(ClashConfigPatcher.rulesBeginMarker))
        #expect(patched1.contains(#"- name: "AppRouter::claude-a1""#))
        #expect(patched1.contains(#"- "PROCESS-PATH-REGEX,^/Applications/Claude\\.app/.*,AppRouter::claude-a1""#))
        #expect(patched1.contains(#"- "IP-CIDR,127.0.0.0/8,DIRECT,no-resolve""#))

        let cursorResolved = ClashConfigPatcher.buildGroupProxies(
            for: rules[1],
            availableProxies: ["🇺🇸US-01", "🚀节点选择"],
            selectableCandidates: ["🚀节点选择", "🇺🇸US-01"]
        )
        #expect(cursorResolved.isKillSwitched)
        #expect(cursorResolved.selected == "REJECT")
        #expect(cursorResolved.orderedList.first == "REJECT")

        let patched2 = try ClashConfigPatcher.patchClashVergeYAML(
            original: patched1,
            rules: rules,
            availableProxies: ["🇺🇸US-01", "🚀节点选择"],
            selectableCandidates: ["🚀节点选择", "🇺🇸US-01"],
            bypassLocalAndLAN: true
        )
        #expect(patched1 == patched2)

        let restored = ClashConfigPatcher.stripClashVergeYAML(patched2)
        #expect(restored == sampleYAML)
    }

    @Test("Script.js patch, ES module rejection, lossless restore, and Node.js VM execution")
    func scriptJSPatchAndLosslessRestoreAndNodeExecution() throws {
        let esmScript = "export default function main(config) { return config; }\n"
        #expect(throws: ConfigPatcherError.self) {
            _ = try ClashConfigPatcher.patchScriptJS(
                original: esmScript,
                rules: [
                    AppRouteRule(id: "a1", displayName: "A", matchMode: .processName, matchValue: "a", targetProxy: "DIRECT")
                ],
                bypassLocalAndLAN: true
            )
        }

        let originalScript = """
        // User custom comment
        function main(config, profileName) {
          config.__userTouched = profileName;
          return config;
        }
        """

        let rules = [
            AppRouteRule(
                id: "claude-1",
                displayName: "Claude",
                matchMode: .appBundle,
                matchValue: "/Applications/Claude.app",
                targetProxy: "🇺🇸US-01",
                isEnabled: true,
                killSwitchOnMissing: true
            ),
            AppRouteRule(
                id: "dead-2",
                displayName: "DeadApp",
                matchMode: .processName,
                matchValue: "deadcli",
                targetProxy: "🇯🇵GoneNode",
                isEnabled: true,
                killSwitchOnMissing: true
            )
        ]

        let patched = try ClashConfigPatcher.patchScriptJS(
            original: originalScript,
            rules: rules,
            bypassLocalAndLAN: true
        )

        let restored = ClashConfigPatcher.stripScriptJS(patched)
        #expect(restored == originalScript)

        let repatched = try ClashConfigPatcher.patchScriptJS(
            original: patched,
            rules: rules,
            bypassLocalAndLAN: true
        )
        #expect(patched == repatched)

        let envNode = Process()
        envNode.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        envNode.arguments = ["which", "node"]
        let whichPipe = Pipe()
        envNode.standardOutput = whichPipe
        try? envNode.run()
        envNode.waitUntilExit()
        let nodePath = String(data: whichPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !nodePath.isEmpty && FileManager.default.isExecutableFile(atPath: nodePath) {
            let tempJS = FileManager.default.temporaryDirectory.appendingPathComponent("test-clash-script-\(UUID().uuidString).js")
            defer { try? FileManager.default.removeItem(at: tempJS) }
            try patched.write(to: tempJS, atomically: true, encoding: .utf8)

            let runner = """
            const fs = require('fs');
            const vm = require('vm');
            const code = fs.readFileSync(\(ClashConfigPatcher.yamlQuote(tempJS.path)), 'utf8');
            const ctx = {};
            vm.createContext(ctx);
            vm.runInContext(code, ctx);
            const out = ctx.main({
              proxies: [{ name: '🇺🇸US-01' }],
              'proxy-groups': [{ name: '🚀Select', type: 'select', proxies: ['🇺🇸US-01'] }],
              rules: ['MATCH,🚀Select']
            }, 'TestProfile');
            console.log(JSON.stringify(out));
            """

            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: nodePath)
            proc.arguments = ["-e", runner]
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = pipe
            try proc.run()
            proc.waitUntilExit()

            let outData = pipe.fileHandleForReading.readDataToEndOfFile()
            #expect(proc.terminationStatus == 0)

            let obj = try #require(JSONSerialization.jsonObject(with: outData) as? [String: Any])
            #expect(obj["__userTouched"] as? String == "TestProfile")
            let groups = try #require(obj["proxy-groups"] as? [[String: Any]])
            let claudeGroup = try #require(groups.first { ($0["name"] as? String) == "AppRouter::claude-1" })
            #expect((claudeGroup["proxies"] as? [String])?.first == "🇺🇸US-01")

            let deadGroup = try #require(groups.first { ($0["name"] as? String) == "AppRouter::dead-2" })
            #expect((deadGroup["proxies"] as? [String])?.first == "REJECT")

            let outRules = try #require(obj["rules"] as? [String])
            #expect(outRules.first == "IP-CIDR,127.0.0.0/8,DIRECT,no-resolve")
            #expect(outRules.contains(#"PROCESS-PATH-REGEX,^/Applications/Claude\.app/.*,AppRouter::claude-1"#))
            #expect(outRules.contains("PROCESS-NAME,deadcli,AppRouter::dead-2"))
            #expect(outRules.last == "MATCH,🚀Select")
        }
    }

    @Test("Active profile name parser ignores nested keys and inline comments")
    func activeProfileNameParser() {
        let yaml = """
        nested:
          current: WRONG
        current: profileB # active
        items:
        - uid: profileA
          name: AirportA
        - uid: profileB
          name: "AirportB" # comment
        """
        #expect(ClashConfigPatcher.activeProfileName(fromProfilesYAML: yaml) == "AirportB")
    }

    @Test("ConfigStore backs up corrupt rules.json and scopes backups by directory")
    func configStoreCorruptRecoveryAndScopedBackups() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("clash-store-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = ConfigStore(baseDirectory: tmpDir)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        try "{corrupt json".write(to: store.storeFileURL, atomically: true, encoding: .utf8)

        let loaded = store.load()
        #expect(loaded.rules.isEmpty)
        #expect(store.lastLoadError != nil)
        let backupFiles = try FileManager.default.contentsOfDirectory(atPath: store.backupsDirectory.path)
        #expect(backupFiles.contains { $0.hasPrefix("rules.json.corrupt-") })

        // Scoped backups across two different Clash Verge data dirs
        let dirA = tmpDir.appendingPathComponent("vergeA", isDirectory: true)
        let dirB = tmpDir.appendingPathComponent("vergeB", isDirectory: true)
        try FileManager.default.createDirectory(at: dirA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dirB, withIntermediateDirectories: true)
        let fileA = dirA.appendingPathComponent("Script.js")
        let fileB = dirB.appendingPathComponent("Script.js")
        try "A".write(to: fileA, atomically: true, encoding: .utf8)
        try "B".write(to: fileB, atomically: true, encoding: .utf8)

        try store.ensureInitialBackup(sourceURL: fileA, backupName: "Script.js.orig")
        try store.ensureInitialBackup(sourceURL: fileB, backupName: "Script.js.orig")
        let subDirs = try FileManager.default.contentsOfDirectory(atPath: store.backupsDirectory.path)
            .filter { !$0.hasPrefix("rules.json.corrupt-") }
        #expect(subDirs.count == 2)
    }

    @Test("Region detection covers CA, FR, AU and standard regions")
    func regionDetection() {
        #expect(ProxyRegion.detect(name: "🇨🇦 多伦多 01", isGroup: false, isSpecial: false) == .ca)
        #expect(ProxyRegion.detect(name: "France Paris 02", isGroup: false, isSpecial: false) == .fr)
        #expect(ProxyRegion.detect(name: "🇦🇺 Sydney 01", isGroup: false, isSpecial: false) == .au)
        #expect(ProxyRegion.detect(name: "🇯🇵AWS日本01", isGroup: false, isSpecial: false) == .jp)
    }

    @Test("External controller & secret YAML parsing across all Clash address formats")
    func externalControllerParsing() {
        let yaml1 = """
        external-controller: :9090 # default
        secret: "my-secret-123"
        """
        let c1 = ClashClientDetector.parseExternalController(fromYAML: yaml1)
        #expect(c1.baseURL == "http://127.0.0.1:9090")
        #expect(c1.secret == "my-secret-123")

        let yaml2 = """
        external-controller: '0.0.0.0:9097'
        secret: ''
        """
        let c2 = ClashClientDetector.parseExternalController(fromYAML: yaml2)
        #expect(c2.baseURL == "http://127.0.0.1:9097")
        #expect(c2.secret == nil)

        #expect(ClashClientDetector.normalizeControllerAddress("[::]:9091") == "http://127.0.0.1:9091")
        #expect(ClashClientDetector.normalizeControllerAddress("http://127.0.0.1:9090/") == "http://127.0.0.1:9090")
    }

    @Test("Multi-client detection and subscription loading for Mihomo Party, ClashX Meta, and FlClash")
    func multiClientMockDetectionAndSubscriptions() throws {
        let tmpHome = FileManager.default.temporaryDirectory.appendingPathComponent("mock-home-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpHome) }
        let fm = FileManager.default

        // 1. Mock Mihomo Party
        let partyDir = tmpHome.appendingPathComponent("Library/Application Support/mihomo-party", isDirectory: true)
        try fm.createDirectory(at: partyDir.appendingPathComponent("work"), withIntermediateDirectories: true)
        try fm.createDirectory(at: partyDir.appendingPathComponent("profiles"), withIntermediateDirectories: true)
        try "external-controller: 127.0.0.1:9091\nsecret: party-sec\nproxies:\n- { name: '🇺🇸PartyUS', type: ss }\nproxy-groups:\n- name: Proxy\n  type: select\n  proxies:\n  - 🇺🇸PartyUS\nrules:\n- MATCH,Proxy\n"
            .write(to: partyDir.appendingPathComponent("work/config.yaml"), atomically: true, encoding: .utf8)
        try "current: sub1\nitems:\n  - id: sub1\n    name: PartyAirport\n    type: remote\n    extra:\n      upload: 100\n      download: 200\n      total: 1000\n    file: sub1.yaml\n    url: https://example.com/sub\n"
            .write(to: partyDir.appendingPathComponent("profile.yaml"), atomically: true, encoding: .utf8)
        try "proxies:\n  - { name: '🇺🇸PartyUS', type: ss, server: 1.1.1.1, port: 443 }\n"
            .write(to: partyDir.appendingPathComponent("profiles/sub1.yaml"), atomically: true, encoding: .utf8)

        // 2. Mock ClashX Meta
        let metaSupport = tmpHome.appendingPathComponent("Library/Application Support/com.metacubex.ClashX.meta", isDirectory: true)
        let dotClash = tmpHome.appendingPathComponent(".config/clash", isDirectory: true)
        try fm.createDirectory(at: metaSupport, withIntermediateDirectories: true)
        try fm.createDirectory(at: dotClash, withIntermediateDirectories: true)
        try "external-controller: 127.0.0.1:9092\nproxies:\n- { name: '🇯🇵MetaJP', type: vless, server: 2.2.2.2, port: 443 }\n"
            .write(to: dotClash.appendingPathComponent("airport_a.yaml"), atomically: true, encoding: .utf8)
        try "proxies:\n- { name: '🇸🇬MetaSG', type: vless, server: 3.3.3.3, port: 443 }\n"
            .write(to: dotClash.appendingPathComponent("airport_b.yaml"), atomically: true, encoding: .utf8)

        // 3. Mock FlClash
        let flDir = tmpHome.appendingPathComponent("Library/Application Support/com.follow.clash", isDirectory: true)
        try fm.createDirectory(at: flDir.appendingPathComponent("profiles"), withIntermediateDirectories: true)
        try "external-controller: 127.0.0.1:9093\nproxies:\n- { name: '🇬🇧FlUK', type: trojan, server: 4.4.4.4, port: 443 }\n"
            .write(to: flDir.appendingPathComponent("config.yaml"), atomically: true, encoding: .utf8)

        let detected = ClashClientDetector.detectAll(
            homeDirectory: tmpHome.path,
            runningBundleIDs: ["com.mihomo-party.app"]
        )

        let party = try #require(detected.first { $0.kind == .mihomoParty })
        #expect(party.isRunning)
        #expect(party.endpoint == .http(baseURL: "http://127.0.0.1:9091", secret: "party-sec"))
        let partySubs = SubscriptionLoader.loadAllSubscriptions(for: party)
        #expect(partySubs.count == 1)
        #expect(partySubs.first?.name == "PartyAirport")
        #expect(partySubs.first?.nodes.first?.name == "🇺🇸PartyUS")

        let meta = try #require(detected.first { $0.kind == .clashXMeta })
        let metaSubs = SubscriptionLoader.loadAllSubscriptions(for: meta)
        #expect(metaSubs.count == 2)

        let fl = try #require(detected.first { $0.kind == .flClash })
        #expect(fl.endpoint == .http(baseURL: "http://127.0.0.1:9093", secret: nil))
        let flSubs = SubscriptionLoader.loadAllSubscriptions(for: fl)
        #expect(flSubs.first?.nodes.first?.name == "🇬🇧FlUK")
    }

    @Test("Legacy non-Meta kernel falls back from PROCESS-PATH-REGEX to PROCESS-NAME")
    func legacyKernelRuleFallback() throws {
        let appRule = AppRouteRule(
            id: "claude-leg",
            displayName: "Claude",
            matchMode: .appBundle,
            matchValue: "/Applications/Claude.app",
            targetProxy: "🇺🇸US-01"
        )
        let metaExpr = try ClashConfigPatcher.buildRuleExpression(for: appRule, supportsProcessPathRegex: true)
        let legacyExpr = try ClashConfigPatcher.buildRuleExpression(for: appRule, supportsProcessPathRegex: false)
        #expect(metaExpr.hasPrefix("PROCESS-PATH-REGEX,"))
        #expect(legacyExpr == "PROCESS-NAME,Claude,AppRouter::claude-leg")
    }

    @Test("Backward-compatible decoding of v0.2.0 rules.json without new client settings fields")
    func backwardCompatibleStoreDecoding() throws {
        let oldJSON = """
        {
          "version": 1,
          "settings": {
            "clashVergeDataDir": "/tmp/verge",
            "mihomoSocketPath": "/tmp/verge.sock",
            "defaultKillSwitchOnMissing": true,
            "closeOldConnectionsOnSwitch": true,
            "bypassLocalAndLAN": true
          },
          "rules": []
        }
        """
        let decoded = try JSONDecoder().decode(RouterStoreData.self, from: Data(oldJSON.utf8))
        #expect(decoded.settings.clientKind == .auto)
        #expect(decoded.settings.clashVergeDataDir == "/tmp/verge")
        #expect(decoded.settings.customHTTPBaseURL == "http://127.0.0.1:9090")
    }

    @Test("Multi-subscription loader reads local subscriptions and patcher strips legacy proxy markers cleanly")
    func multiSubscriptionLoaderAndLegacyProxyStrip() throws {
        let realDir = AppSettings.defaultClashVergeDataDir
        let subs = SubscriptionLoader.loadAllSubscriptions(clashVergeDataDir: realDir)
        if !subs.isEmpty {
            #expect(subs.contains { $0.isActiveInClash })
            let totalNodes = subs.reduce(0) { $0 + $1.nodes.count }
            #expect(totalNodes > 10)
        }

        let legacyYAML = """
        mode: rule
        proxies:
        # === CLASH_APP_ROUTER_PROXIES_BEGIN ===
        - { name: 'LegacyExt-01', type: ss, server: 1.2.3.4, port: 443, cipher: aes-256-gcm, password: secret }
        # === CLASH_APP_ROUTER_PROXIES_END ===
        - name: ActiveNode
          type: vless
        proxy-groups:
        - name: Select
          type: select
          proxies:
          - ActiveNode
        rules:
        - MATCH,Select
        """

        let expectedClean = """
        mode: rule
        proxies:
        - name: ActiveNode
          type: vless
        proxy-groups:
        - name: Select
          type: select
          proxies:
          - ActiveNode
        rules:
        - MATCH,Select
        """

        let patched = try ClashConfigPatcher.patchClashVergeYAML(
            original: legacyYAML,
            rules: [
                AppRouteRule(
                    id: "claude-act",
                    displayName: "Claude",
                    matchMode: .appBundle,
                    matchValue: "/Applications/Claude.app",
                    targetProxy: "ActiveNode"
                )
            ],
            availableProxies: ["ActiveNode", "Select"],
            selectableCandidates: ["Select", "ActiveNode"],
            bypassLocalAndLAN: true
        )

        #expect(!patched.contains("LegacyExt-01"))
        #expect(ClashConfigPatcher.stripClashVergeYAML(patched) == expectedClean)
    }

    @Test("Patcher strips unmarked AppRouter groups and rules serialized by Clash Verge Script.js without duplicates")
    func stripsUnmarkedReserializedAppRouterEntries() throws {
        // Simulates clash-verge.yaml after Clash Verge Rev executed Script.js and stripped all YAML comments
        let reserializedYAML = """
        mode: rule
        proxies:
        - name: 🇯🇵JP-01
          type: vless
        - name: 🇸🇬SG-01
          type: vless
        proxy-groups:
        - name: AppRouter::antigravity-4f8126
          type: select
          proxies:
          - 🇯🇵JP-01
          - DIRECT
          - REJECT
        - name: 🚀节点选择
          type: select
          proxies:
          - 🇯🇵JP-01
          - 🇸🇬SG-01
        rules:
        - PROCESS-PATH-REGEX,^/Applications/Antigravity\\.app/.*,AppRouter::antigravity-4f8126
        - DOMAIN-SUFFIX,local,DIRECT
        - MATCH,🚀节点选择
        """

        let patched = try ClashConfigPatcher.patchClashVergeYAML(
            original: reserializedYAML,
            rules: [
                AppRouteRule(
                    id: "antigravity-4f8126",
                    displayName: "Antigravity",
                    matchMode: .appBundle,
                    matchValue: "/Applications/Antigravity.app",
                    targetProxy: "🇯🇵JP-01"
                ),
                AppRouteRule(
                    id: "chatgpt-9a1b2c",
                    displayName: "ChatGPT",
                    matchMode: .appBundle,
                    matchValue: "/Applications/ChatGPT.app",
                    targetProxy: "🇸🇬SG-01"
                )
            ],
            availableProxies: ["🇯🇵JP-01", "🇸🇬SG-01", "🚀节点选择"],
            selectableCandidates: ["🚀节点选择", "🇯🇵JP-01", "🇸🇬SG-01"],
            bypassLocalAndLAN: true
        )

        // Must have exactly ONE AppRouter::antigravity-4f8126 group and ONE rule (no duplicate!)
        let groupOccurrences = patched.components(separatedBy: "AppRouter::antigravity-4f8126").count - 1
        #expect(groupOccurrences == 2) // 1 in proxy-groups + 1 in rules
        #expect(patched.contains("AppRouter::chatgpt-9a1b2c"))
        #expect(patched.contains("- name: 🚀节点选择"))
        #expect(!patched.contains("- name: AppRouter::antigravity-4f8126\n  type: select\n  proxies:\n  - 🇯🇵JP-01\n  - DIRECT\n  - REJECT\n- name: 🚀节点选择"))
    }

    @Test("Live read-only Mihomo socket check and real clash-verge.yaml copy patch")
    func liveReadOnlyMihomoSocketAndRealConfigPatchCopy() async throws {
        let socketPath = "/tmp/verge/verge-mihomo.sock"
        guard FileManager.default.fileExists(atPath: socketPath) else {
            return
        }

        let client = MihomoClient(socketPath: socketPath)
        let version = try await client.getVersion()
        #expect(!version.isEmpty)

        let cfg = try await client.getConfigs()
        #expect(cfg.tunEnabled)

        let proxies = try await client.getProxies()
        #expect(proxies.count > 10)

        _ = try await client.getConnections()

        let realYAMLPath = AppSettings.defaultClashVergeDataDir + "/clash-verge.yaml"
        if FileManager.default.fileExists(atPath: realYAMLPath) {
            let originalYAML = try String(contentsOfFile: realYAMLPath, encoding: .utf8)
            let available = Set(proxies.keys.filter { !$0.hasPrefix("AppRouter::") })
            let sampleNode = proxies.values.first { !$0.isGroup && !$0.isSpecial && !$0.isInfoNode }?.name ?? "DIRECT"
            let patched = try ClashConfigPatcher.patchClashVergeYAML(
                original: originalYAML,
                rules: [
                    AppRouteRule(
                        id: "test-claude",
                        displayName: "Claude",
                        matchMode: .appBundle,
                        matchValue: "/Applications/Claude.app",
                        targetProxy: sampleNode
                    )
                ],
                availableProxies: available,
                selectableCandidates: [sampleNode],
                bypassLocalAndLAN: true
            )
            #expect(ClashConfigPatcher.stripClashVergeYAML(patched) == ClashConfigPatcher.stripClashVergeYAML(originalYAML))

            let tempYAML = FileManager.default.temporaryDirectory.appendingPathComponent("real-patch-test-\(UUID().uuidString).yaml")
            defer { try? FileManager.default.removeItem(at: tempYAML) }
            try patched.write(to: tempYAML, atomically: true, encoding: .utf8)

            let py = Process()
            py.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            py.arguments = ["python3", "-c", "import importlib.util, sys; spec=importlib.util.find_spec('yaml'); sys.exit(0) if not spec else __import__('yaml').safe_load(open(sys.argv[1]))", tempYAML.path]
            try py.run()
            py.waitUntilExit()
            #expect(py.terminationStatus == 0)
        }
    }
}
