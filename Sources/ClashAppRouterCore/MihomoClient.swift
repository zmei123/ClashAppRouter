import Foundation

public final class MihomoClient: @unchecked Sendable {
    public let endpoint: MihomoEndpoint
    private let unixClient: UnixSocketHTTPClient?

    public convenience init(socketPath: String = "/tmp/verge/verge-mihomo.sock") {
        self.init(endpoint: .unixSocket(path: socketPath))
    }

    public init(endpoint: MihomoEndpoint) {
        self.endpoint = endpoint
        switch endpoint {
        case .unixSocket(let path):
            self.unixClient = UnixSocketHTTPClient(socketPath: path)
        case .http:
            self.unixClient = nil
        }
    }

    private func sendRequest(
        method: String,
        path: String,
        queryItems: [URLQueryItem] = [],
        body: Data? = nil,
        timeoutSeconds: TimeInterval = 8.0
    ) async throws -> HTTPResponseData {
        switch endpoint {
        case .unixSocket:
            guard let unixClient else {
                throw UnixSocketError.invalidResponse("Unix Socket 客户端未初始化")
            }
            return try await unixClient.request(
                method: method,
                path: path,
                queryItems: queryItems,
                body: body,
                timeoutSeconds: timeoutSeconds
            )

        case .http(let baseURL, let secret):
            let target = UnixSocketHTTPClient.buildRequestTarget(path: path, queryItems: queryItems)
            let normalizedBase = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
            guard let url = URL(string: "\(normalizedBase)\(target)") else {
                throw UnixSocketError.invalidResponse("无效的 Controller URL: \(normalizedBase)\(target)")
            }
            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeoutSeconds)
            req.httpMethod = method
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            if let secret, !secret.isEmpty {
                req.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
            }
            if let body {
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.httpBody = body
            }

            let (data, response) = try await URLSession.shared.data(for: req)
            guard let httpResp = response as? HTTPURLResponse else {
                throw UnixSocketError.invalidResponse("非 HTTP 响应")
            }
            var headers: [String: String] = [:]
            for (k, v) in httpResp.allHeaderFields {
                headers[String(describing: k).lowercased()] = String(describing: v)
            }
            let finalBody = (httpResp.statusCode == 204 || httpResp.statusCode == 304) ? Data() : data
            return HTTPResponseData(statusCode: httpResp.statusCode, headers: headers, body: finalBody)
        }
    }

    public func getVersionInfo() async throws -> MihomoVersionInfo {
        let resp = try await sendRequest(method: "GET", path: "/version")
        try ensureSuccess(resp)
        let json = try parseJSONObject(resp.body)
        let version = json["version"] as? String ?? "unknown"
        let isMeta = (json["meta"] as? Bool) ?? version.lowercased().contains("meta")
        return MihomoVersionInfo(version: version, isMeta: isMeta)
    }

    public func getVersion() async throws -> String {
        try await getVersionInfo().version
    }

    public func getConfigs() async throws -> MihomoConfigSummary {
        let resp = try await sendRequest(method: "GET", path: "/configs")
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
        let resp = try await sendRequest(method: "GET", path: "/proxies", timeoutSeconds: 10)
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
        let resp = try await sendRequest(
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
        let resp = try await sendRequest(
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
        let resp = try await sendRequest(method: "GET", path: "/connections", timeoutSeconds: 6)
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
        let resp = try await sendRequest(method: "DELETE", path: "/connections/\(encodedID)", timeoutSeconds: 5)
        try ensureSuccess(resp)
    }

    public func reloadConfig(path: String) async throws {
        let payload = try JSONSerialization.data(withJSONObject: ["path": path])
        let resp = try await sendRequest(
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
