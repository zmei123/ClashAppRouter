import Darwin
import Foundation

public enum UnixSocketError: LocalizedError, Equatable {
    case socketNotFound(String)
    case pathTooLong(String)
    case socketCreationFailed(Int32)
    case connectionFailed(String, Int32)
    case writeFailed(Int32)
    case readFailed(Int32)
    case timeout
    case invalidResponse(String)
    case httpError(Int, String)

    public var errorDescription: String? {
        switch self {
        case .socketNotFound(let path):
            return "未找到 Mihomo 控制接口: \(path)"
        case .pathTooLong(let path):
            return "Socket 路径过长: \(path)"
        case .socketCreationFailed(let code):
            return "创建 Socket 失败 (errno \(code))"
        case .connectionFailed(let path, let code):
            return "无法连接到 \(path) (errno \(code)): \(String(cString: strerror(code)))"
        case .writeFailed(let code):
            return "写入 Socket 失败 (errno \(code))"
        case .readFailed(let code):
            return "读取 Socket 失败 (errno \(code))"
        case .timeout:
            return "请求 Mihomo API 超时"
        case .invalidResponse(let detail):
            return "Mihomo 响应格式无效: \(detail)"
        case .httpError(let status, let body):
            return "Mihomo 返回错误 (\(status)): \(body)"
        }
    }
}

public struct HTTPResponseData: Equatable, Sendable {
    public let statusCode: Int
    public let headers: [String: String]
    public let body: Data
}

public final class UnixSocketHTTPClient: @unchecked Sendable {
    public let socketPath: String

    private static let asciiUnreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    public init(socketPath: String) {
        self.socketPath = socketPath
    }

    public func request(
        method: String,
        path: String,
        queryItems: [URLQueryItem] = [],
        body: Data? = nil,
        timeoutSeconds: TimeInterval = 8.0
    ) async throws -> HTTPResponseData {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let response = try self.performSynchronousRequest(
                        method: method,
                        path: path,
                        queryItems: queryItems,
                        body: body,
                        timeoutSeconds: timeoutSeconds
                    )
                    continuation.resume(returning: response)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    public static func encodePathSegment(_ segment: String) -> String {
        segment.addingPercentEncoding(withAllowedCharacters: asciiUnreserved) ?? segment
    }

    public static func buildRequestTarget(path: String, queryItems: [URLQueryItem]) -> String {
        guard !queryItems.isEmpty else { return path }
        var components = URLComponents()
        components.queryItems = queryItems
        if let query = components.percentEncodedQuery, !query.isEmpty {
            return "\(path)?\(query)"
        }
        return path
    }

    public func performSynchronousRequest(
        method: String,
        path: String,
        queryItems: [URLQueryItem] = [],
        body: Data? = nil,
        timeoutSeconds: TimeInterval = 8.0
    ) throws -> HTTPResponseData {
        guard FileManager.default.fileExists(atPath: socketPath) else {
            throw UnixSocketError.socketNotFound(socketPath)
        }

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw UnixSocketError.socketCreationFailed(errno)
        }
        defer { Darwin.close(fd) }

        // Prevent SIGPIPE from terminating the app if Mihomo closes the socket mid-write
        var noSigPipe: Int32 = 1
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketPath.utf8CString)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard pathBytes.count <= maxLen else {
            throw UnixSocketError.pathTooLong(socketPath)
        }
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: maxLen) { dest in
                pathBytes.withUnsafeBufferPointer { src in
                    dest.initialize(from: src.baseAddress!, count: src.count)
                }
            }
        }

        let connectResult = withUnsafePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connectResult == 0 else {
            throw UnixSocketError.connectionFailed(socketPath, errno)
        }

        let target = Self.buildRequestTarget(path: path, queryItems: queryItems)
        var headerLines = [
            "\(method) \(target) HTTP/1.1",
            "Host: localhost",
            "Accept: application/json",
            "Connection: close"
        ]
        if let body {
            headerLines.append("Content-Type: application/json")
            headerLines.append("Content-Length: \(body.count)")
        }
        var rawRequest = Data((headerLines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        if let body {
            rawRequest.append(body)
        }

        try writeAll(fd: fd, data: rawRequest, timeoutSeconds: timeoutSeconds)
        let rawResponse = try readAll(fd: fd, timeoutSeconds: timeoutSeconds)
        return try Self.parseHTTPResponse(rawResponse)
    }

    private func writeAll(fd: Int32, data: Data, timeoutSeconds: TimeInterval) throws {
        var totalWritten = 0
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        try data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            while totalWritten < data.count {
                let remaining = deadline.timeIntervalSinceNow
                if remaining <= 0 {
                    throw UnixSocketError.timeout
                }
                var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                let pollRes = Darwin.poll(&pfd, 1, Int32(max(1, remaining * 1000)))
                if pollRes == 0 {
                    throw UnixSocketError.timeout
                } else if pollRes < 0 {
                    if errno == EINTR { continue }
                    throw UnixSocketError.writeFailed(errno)
                }
                let written = Darwin.send(fd, base.advanced(by: totalWritten), data.count - totalWritten, 0)
                if written < 0 {
                    if errno == EINTR { continue }
                    throw UnixSocketError.writeFailed(errno)
                }
                totalWritten += written
            }
        }
    }

    private func readAll(fd: Int32, timeoutSeconds: TimeInterval) throws -> Data {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 16384)
        let deadline = Date().addingTimeInterval(timeoutSeconds)

        while true {
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 {
                throw UnixSocketError.timeout
            }
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let pollRes = Darwin.poll(&pfd, 1, Int32(max(1, remaining * 1000)))
            if pollRes == 0 {
                throw UnixSocketError.timeout
            } else if pollRes < 0 {
                if errno == EINTR { continue }
                throw UnixSocketError.readFailed(errno)
            }

            let count = Darwin.recv(fd, &chunk, chunk.count, 0)
            if count > 0 {
                buffer.append(chunk, count: count)
            } else if count == 0 {
                break
            } else {
                if errno == EINTR { continue }
                throw UnixSocketError.readFailed(errno)
            }
        }
        return buffer
    }

    public static func parseHTTPResponse(_ raw: Data) throws -> HTTPResponseData {
        let separator = Data([0x0D, 0x0A, 0x0D, 0x0A]) // \r\n\r\n
        guard let headerEndRange = raw.range(of: separator) else {
            throw UnixSocketError.invalidResponse("缺少 HTTP 响应头分隔符")
        }

        let headerData = raw.subdata(in: 0..<headerEndRange.lowerBound)
        let rawBody = raw.subdata(in: headerEndRange.upperBound..<raw.count)

        guard let headerString = String(data: headerData, encoding: .utf8) else {
            throw UnixSocketError.invalidResponse("响应头无法以 UTF-8 解码")
        }

        let lines = headerString.components(separatedBy: "\r\n")
        guard let statusLine = lines.first else {
            throw UnixSocketError.invalidResponse("空响应头")
        }

        let statusParts = statusLine.split(separator: " ", maxSplits: 2)
        guard statusParts.count >= 2, let statusCode = Int(statusParts[1]) else {
            throw UnixSocketError.invalidResponse("状态行无效: \(statusLine)")
        }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colonIdx = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colonIdx]).trimmingCharacters(in: .whitespaces).lowercased()
            let value = String(line[line.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces)
            headers[key] = value
        }

        // HTTP no-body status codes
        if (100...199).contains(statusCode) || statusCode == 204 || statusCode == 304 {
            return HTTPResponseData(statusCode: statusCode, headers: headers, body: Data())
        }

        let body: Data
        if let te = headers["transfer-encoding"]?.lowercased(), te.contains("chunked") {
            body = try decodeChunkedBody(rawBody)
        } else if let clStr = headers["content-length"] {
            guard let cl = Int(clStr), cl >= 0 else {
                throw UnixSocketError.invalidResponse("无效的 Content-Length: \(clStr)")
            }
            guard rawBody.count >= cl else {
                throw UnixSocketError.invalidResponse("响应体被截断 (期望 \(cl) 字节，实际 \(rawBody.count) 字节)")
            }
            body = rawBody.prefix(cl)
        } else {
            body = rawBody
        }

        return HTTPResponseData(statusCode: statusCode, headers: headers, body: body)
    }

    public static func decodeChunkedBody(_ data: Data) throws -> Data {
        var result = Data()
        var offset = 0
        let crlf = Data([0x0D, 0x0A])
        var sawTerminator = false

        while offset < data.count {
            guard let lineEnd = data.range(of: crlf, in: offset..<data.count) else {
                throw UnixSocketError.invalidResponse("Chunked 编码缺少行尾")
            }
            let sizeData = data.subdata(in: offset..<lineEnd.lowerBound)
            guard let sizeLine = String(data: sizeData, encoding: .ascii) else {
                throw UnixSocketError.invalidResponse("Chunked 长度行无效")
            }
            let hexPart = sizeLine.split(separator: ";").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
            guard !hexPart.isEmpty, let chunkSize = Int(hexPart, radix: 16), chunkSize >= 0 else {
                throw UnixSocketError.invalidResponse("无法解析 Chunk 长度: \(sizeLine)")
            }
            offset = lineEnd.upperBound
            if chunkSize == 0 {
                // Expect trailing CRLF (or trailer headers ending with CRLFCRLF)
                guard offset + 2 <= data.count else {
                    throw UnixSocketError.invalidResponse("Chunked 终止块缺少结尾 CRLF")
                }
                sawTerminator = true
                break
            }
            guard offset + chunkSize + 2 <= data.count else {
                throw UnixSocketError.invalidResponse("Chunk 数据或结尾分隔符被截断")
            }
            result.append(data.subdata(in: offset..<(offset + chunkSize)))
            offset += chunkSize
            guard data[offset] == 0x0D && data[offset + 1] == 0x0A else {
                throw UnixSocketError.invalidResponse("Chunk 负载后缺少 CRLF 分隔符")
            }
            offset += 2
        }

        guard sawTerminator else {
            throw UnixSocketError.invalidResponse("Chunked 响应缺少终止块 0\\r\\n\\r\\n")
        }
        return result
    }
}
