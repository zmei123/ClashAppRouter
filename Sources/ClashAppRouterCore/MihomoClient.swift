import Foundation

public final class MihomoClient: @unchecked Sendable {
    public let httpClient: UnixSocketHTTPClient

    public init(socketPath: String = "/tmp/verge/verge-mihomo.sock") {
        self.httpClient = UnixSocketHTTPClient(socketPath: socketPath)
    }

    public func getVersion() async throws -> String {
        let resp = try await httpClient.request(method: "GET", path: "/version")
        try ensureSuccess(resp)
        let json = try parseJSONObject(resp.body)
        return json["version"] as? String ?? "unknown"
    }

    public func getConfigs() async throws -> MihomoConfigSummary {
        let resp = try await httpClient.request(method: "GET", path: "/configs")
        try ensureSuccess(resp)
        let json = try parseJSONObject(resp.body)
        let tun = json["tun"] as? [String: Any]
        return MihomoConfigSummary(
            mode: json["mode"] as? String ?? "unknown",
            findProcessMode: json["find-process-mode"] as? String ?? "off",
            tunEnabled: tun?["enable"] as? Bool ?? false,
            tunDevice: tun?["device"] as? String,
            mixedPort: json["mixed-port"] as? Int
        )
    }

    public func getProxies() async throws -> [String: ProxyNode] {
        let resp = try await httpClient.request(method: "GET", path: "/proxies", timeoutSeconds: 10)
        try ensureSuccess(resp)
        let json = try parseJSONObject(resp.body)
        guard let proxiesMap = json["proxies"] as? [String: Any] else {
            return [:]
        }

        var result: [String: ProxyNode] = [:]
        for (name, rawValue) in proxiesMap {
            guard let dict = rawValue as? [String: Any] else { continue }
            let type = dict["type"] as? String ?? "Unknown"
            let now = dict["now"] as? String
            let all = dict["all"] as? [String] ?? []
            var latestDelay: Int?
            if let history = dict["history"] as? [[String: Any]], let last = history.last {
                if let delay = last["delay"] as? Int, delay > 0 {
                    latestDelay = delay
                }
            }
            result[name] = ProxyNode(
                name: name,
                type: type,
                now: now,
                all: all,
                delayMs: latestDelay
            )
        }
        return result
    }

    public func selectProxy(group: String, proxy: String) async throws {
        let encodedGroup = UnixSocketHTTPClient.encodePathSegment(group)
        let payload = try JSONSerialization.data(withJSONObject: ["name": proxy])
        let resp = try await httpClient.request(
            method: "PUT",
            path: "/proxies/\(encodedGroup)",
            body: payload,
            timeoutSeconds: 6
        )
        try ensureSuccess(resp)
    }

    public func testDelay(
        proxy: String,
        testURL: String = "https://www.gstatic.com/generate_204",
        timeoutMs: Int = 4000
    ) async throws -> Int {
        let encodedProxy = UnixSocketHTTPClient.encodePathSegment(proxy)
        let query = [
            URLQueryItem(name: "timeout", value: String(timeoutMs)),
            URLQueryItem(name: "url", value: testURL)
        ]
        let resp = try await httpClient.request(
            method: "GET",
            path: "/proxies/\(encodedProxy)/delay",
            queryItems: query,
            timeoutSeconds: TimeInterval(timeoutMs) / 1000.0 + 3.0
        )
        try ensureSuccess(resp)
        let json = try parseJSONObject(resp.body)
        guard let delay = json["delay"] as? Int else {
            throw UnixSocketError.invalidResponse("测速响应缺少 delay 字段")
        }
        return delay
    }

    public func getConnections() async throws -> [MihomoConnection] {
        let resp = try await httpClient.request(method: "GET", path: "/connections", timeoutSeconds: 6)
        try ensureSuccess(resp)
        let json = try parseJSONObject(resp.body)
        guard let list = json["connections"] as? [[String: Any]] else {
            return []
        }

        return list.compactMap { item in
            guard let id = item["id"] as? String else { return nil }
            let meta = item["metadata"] as? [String: Any] ?? [:]
            return MihomoConnection(
                id: id,
                rule: item["rule"] as? String ?? "",
                rulePayload: item["rulePayload"] as? String ?? "",
                chains: item["chains"] as? [String] ?? [],
                process: meta["process"] as? String ?? "",
                processPath: meta["processPath"] as? String ?? "",
                host: meta["host"] as? String ?? "",
                destinationIP: meta["destinationIP"] as? String ?? "",
                destinationPort: meta["destinationPort"] as? String ?? "",
                network: meta["network"] as? String ?? "",
                upload: (item["upload"] as? NSNumber)?.int64Value ?? 0,
                download: (item["download"] as? NSNumber)?.int64Value ?? 0
            )
        }
    }

    public func closeConnection(id: String) async throws {
        let encodedID = UnixSocketHTTPClient.encodePathSegment(id)
        let resp = try await httpClient.request(method: "DELETE", path: "/connections/\(encodedID)", timeoutSeconds: 5)
        try ensureSuccess(resp)
    }

    public func reloadConfig(path: String) async throws {
        let payload = try JSONSerialization.data(withJSONObject: ["path": path])
        let resp = try await httpClient.request(
            method: "PUT",
            path: "/configs",
            queryItems: [URLQueryItem(name: "force", value: "true")],
            body: payload,
            timeoutSeconds: 15
        )
        try ensureSuccess(resp)
    }

    @discardableResult
    public func closeConnectionsMatching(rule: AppRouteRule) async throws -> Int {
        let connections = try await getConnections()
        let matching = connections.filter { conn in
            rule.matches(process: conn.process, processPath: conn.processPath)
        }
        var closed = 0
        for conn in matching {
            do {
                try await closeConnection(id: conn.id)
                closed += 1
            } catch {
                // Skip connections already closed between fetch and delete
            }
        }
        return closed
    }

    private func ensureSuccess(_ resp: HTTPResponseData) throws {
        guard (200...299).contains(resp.statusCode) else {
            let bodyText = String(data: resp.body, encoding: .utf8) ?? ""
            throw UnixSocketError.httpError(resp.statusCode, bodyText)
        }
    }

    private func parseJSONObject(_ data: Data) throws -> [String: Any] {
        let obj = try JSONSerialization.jsonObject(with: data)
        guard let dict = obj as? [String: Any] else {
            throw UnixSocketError.invalidResponse("JSON 根节点不是对象")
        }
        return dict
    }
}
