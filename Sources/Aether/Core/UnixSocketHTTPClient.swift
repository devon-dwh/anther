import Foundation
import Darwin

enum SocketHTTPError: LocalizedError, Sendable {
    case invalidPath
    case socketCreationFailed(Int32)
    case connectFailed(Int32, String)
    case writeFailed(Int32)
    case readFailed(Int32)
    case invalidResponse
    case httpStatus(Int, String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .invalidPath: return "无效的 Unix Socket 路径"
        case .socketCreationFailed(let e): return "创建 Socket 失败 (errno \(e))"
        case .connectFailed(let e, let p): return "无法连接 \(p) (errno \(e))"
        case .writeFailed(let e): return "写入 Socket 失败 (errno \(e))"
        case .readFailed(let e): return "读取 Socket 失败 (errno \(e))"
        case .invalidResponse: return "HTTP 响应格式无效"
        case .httpStatus(let code, let msg): return "HTTP \(code): \(msg)"
        case .cancelled: return "请求已取消"
        }
    }
}

struct UnixHTTPResponse: Sendable {
    let statusCode: Int
    let headers: [String: String]
    let body: Data
}

/// Zero-dependency, zero-subprocess BSD Unix Domain Socket HTTP/1.1 client.
/// Runs blocking Darwin socket I/O on dedicated GCD queues so Swift's cooperative thread pool is never starved.
final class UnixSocketHTTPClient: Sendable {
    private static let requestQueue = DispatchQueue(label: "com.jisoo.aether.unix-socket-req", qos: .userInitiated, attributes: .concurrent)
    private static let streamQueue = DispatchQueue(label: "com.jisoo.aether.unix-socket-stream", qos: .utility, attributes: .concurrent)
    static let maxResponseBytes = 32 * 1024 * 1024 // 32 MB response safety cap

    let socketPath: String

    init(socketPath: String) {
        self.socketPath = socketPath
    }

    /// Quick non-intrusive reachability probe to filter out stale/dead socket files.
    func isReachable(timeoutSec: Int = 1) -> Bool {
        guard let fd = try? openConnectedSocket(timeoutSec: timeoutSec) else {
            return false
        }
        Darwin.close(fd)
        return true
    }

    private func openConnectedSocket(timeoutSec: Int = 5) throws -> Int32 {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw SocketHTTPError.socketCreationFailed(errno)
        }

        // Prevent SIGPIPE crashes on closed peer sockets
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))

        if timeoutSec > 0 {
            var tv = timeval(tv_sec: timeoutSec, tv_usec: 0)
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
            setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard socketPath.utf8.count < maxLen else {
            Darwin.close(fd)
            throw SocketHTTPError.invalidPath
        }

        _ = withUnsafeMutablePointer(to: &addr.sun_path.0) { ptr in
            socketPath.withCString { cstr in
                strncpy(ptr, cstr, maxLen - 1)
            }
        }

        let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
        let res = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.connect(fd, sa, addrLen)
            }
        }
        guard res == 0 else {
            let err = errno
            Darwin.close(fd)
            throw SocketHTTPError.connectFailed(err, socketPath)
        }
        return fd
    }

    private func writeAll(fd: Int32, data: Data) throws {
        try data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var offset = 0
            while offset < data.count {
                let n = Darwin.send(fd, base.advanced(by: offset), data.count - offset, 0)
                if n < 0 {
                    if errno == EINTR { continue }
                    throw SocketHTTPError.writeFailed(errno)
                }
                if n == 0 {
                    throw SocketHTTPError.writeFailed(EPIPE)
                }
                offset += n
            }
        }
    }

    func request(
        method: String,
        path: String,
        body: Data? = nil,
        secret: String? = nil,
        timeoutSec: Int = 8
    ) async throws -> UnixHTTPResponse {
        let fdHolder = FDHolder()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                Self.requestQueue.async { [self] in
                    do {
                        if Task.isCancelled { throw SocketHTTPError.cancelled }

                        let fd = try openConnectedSocket(timeoutSec: timeoutSec)
                        fdHolder.set(fd)
                        defer {
                            let toClose = fdHolder.take()
                            if toClose >= 0 { Darwin.close(toClose) }
                        }

                        var req = "\(method) \(path) HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n"
                        if let secret, !secret.isEmpty {
                            req += "Authorization: Bearer \(secret)\r\n"
                        }
                        if let body {
                            req += "Content-Type: application/json\r\n"
                            req += "Content-Length: \(body.count)\r\n"
                        }
                        req += "\r\n"

                        var payload = Data(req.utf8)
                        if let body { payload.append(body) }
                        try writeAll(fd: fd, data: payload)

                        var raw = Data()
                        var buf = [UInt8](repeating: 0, count: 16384)
                        var expectedTotalBytes: Int?

                        while true {
                            if Task.isCancelled { throw SocketHTTPError.cancelled }
                            let n = Darwin.recv(fd, &buf, buf.count, 0)
                            if n > 0 {
                                raw.append(buf, count: n)
                                if raw.count > Self.maxResponseBytes {
                                    throw SocketHTTPError.invalidResponse
                                }
                                if expectedTotalBytes == nil,
                                   let sep = raw.range(of: Data("\r\n\r\n".utf8)),
                                   let hdrText = String(data: raw.subdata(in: 0..<sep.lowerBound), encoding: .utf8)
                                {
                                    for line in hdrText.components(separatedBy: "\r\n").dropFirst() {
                                        if let colon = line.firstIndex(of: ":") {
                                            let k = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                                            if k == "content-length",
                                               let len = Int(line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces))
                                            {
                                                expectedTotalBytes = sep.upperBound + len
                                                break
                                            }
                                        }
                                    }
                                }
                                if let expected = expectedTotalBytes, raw.count >= expected {
                                    break
                                }
                            } else if n == 0 {
                                break
                            } else {
                                if errno == EINTR { continue }
                                throw SocketHTTPError.readFailed(errno)
                            }
                        }

                        continuation.resume(returning: try Self.parseHTTPResponse(raw))
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            let fd = fdHolder.take()
            if fd >= 0 {
                Darwin.shutdown(fd, SHUT_RDWR)
                Darwin.close(fd)
            }
        }
    }

    private final class FDHolder: @unchecked Sendable {
        private let lock = NSLock()
        private var fd: Int32 = -1

        func set(_ newFD: Int32) {
            lock.withLock { fd = newFD }
        }

        func take() -> Int32 {
            lock.withLock {
                let current = fd
                fd = -1
                return current
            }
        }
    }

    /// Incremental HTTP/1.1 Transfer-Encoding: chunked decoder for streaming endpoints.
    /// Correctly handles JSON lines split across arbitrary chunk or TCP packet boundaries.
    struct StreamingChunkDecoder {
        private enum State {
            case readingSize
            case readingData(remaining: Int)
            case readingTrailingCRLF
            case finished
        }

        private var state: State = .readingSize
        private var input = Data()

        mutating func feed(_ newData: Data) -> (decoded: Data, eof: Bool) {
            input.append(newData)
            var out = Data()

            loop: while true {
                switch state {
                case .readingSize:
                    guard let crlf = input.range(of: Data("\r\n".utf8)) else { break loop }
                    let sizeLineData = input.subdata(in: 0..<crlf.lowerBound)
                    input.removeSubrange(0..<crlf.upperBound)
                    let sizeStr = String(data: sizeLineData, encoding: .utf8)?
                        .split(separator: ";").first?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? "0"
                    guard let chunkSize = Int(sizeStr, radix: 16) else {
                        state = .finished
                        break loop
                    }
                    if chunkSize == 0 {
                        state = .finished
                        break loop
                    }
                    state = .readingData(remaining: chunkSize)

                case .readingData(let remaining):
                    guard !input.isEmpty else { break loop }
                    let take = min(remaining, input.count)
                    out.append(input.subdata(in: 0..<take))
                    input.removeSubrange(0..<take)
                    if take == remaining {
                        state = .readingTrailingCRLF
                    } else {
                        state = .readingData(remaining: remaining - take)
                    }

                case .readingTrailingCRLF:
                    guard input.count >= 2 else { break loop }
                    input.removeSubrange(0..<2)
                    state = .readingSize

                case .finished:
                    return (out, true)
                }
            }

            return (out, false)
        }
    }

    /// Streams newline-delimited JSON from Mihomo endpoints like `/traffic`, `/memory`, or `/logs`.
    /// Runs on a dedicated GCD queue (never blocking Swift's cooperative pool); cancelling closes the socket immediately.
    func streamLines(path: String, secret: String? = nil) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let fdHolder = FDHolder()
            let cancelled = CancelledFlag()

            continuation.onTermination = { _ in
                cancelled.cancel()
                let fd = fdHolder.take()
                if fd >= 0 {
                    Darwin.shutdown(fd, SHUT_RDWR)
                    Darwin.close(fd)
                }
            }

            Self.streamQueue.async { [self] in
                do {
                    // Use a 3s receive timeout so cancellation checks stay responsive
                    let fd = try openConnectedSocket(timeoutSec: 3)
                    fdHolder.set(fd)
                    if cancelled.isCancelled {
                        let toClose = fdHolder.take()
                        if toClose >= 0 { Darwin.close(toClose) }
                        continuation.finish()
                        return
                    }

                    var req = "GET \(path) HTTP/1.1\r\nHost: localhost\r\nConnection: keep-alive\r\n"
                    if let secret, !secret.isEmpty {
                        req += "Authorization: Bearer \(secret)\r\n"
                    }
                    req += "\r\n"
                    try writeAll(fd: fd, data: Data(req.utf8))

                    var rawHeaderBuf = Data()
                    var lineBuffer = Data()
                    var headerParsed = false
                    var isChunked = false
                    var chunkDecoder = StreamingChunkDecoder()
                    var chunkBuf = [UInt8](repeating: 0, count: 4096)

                    while !cancelled.isCancelled {
                        let n = Darwin.recv(fd, &chunkBuf, chunkBuf.count, 0)
                        if n > 0 {
                            let incoming = Data(bytes: chunkBuf, count: n)
                            var bodySlice: Data

                            if !headerParsed {
                                rawHeaderBuf.append(incoming)
                                if let sepRange = rawHeaderBuf.range(of: Data("\r\n\r\n".utf8)) {
                                    let headerData = rawHeaderBuf.subdata(in: 0..<sepRange.lowerBound)
                                    let headerStr = String(data: headerData, encoding: .utf8) ?? ""
                                    let firstLine = headerStr.components(separatedBy: "\r\n").first ?? ""
                                    let statusParts = firstLine.split(separator: " ", maxSplits: 2)
                                    if statusParts.count >= 2, let code = Int(statusParts[1]), !(200..<300).contains(code) {
                                        throw SocketHTTPError.httpStatus(code, firstLine)
                                    }
                                    isChunked = headerStr.lowercased().contains("transfer-encoding: chunked")
                                    bodySlice = rawHeaderBuf.subdata(in: sepRange.upperBound..<rawHeaderBuf.count)
                                    rawHeaderBuf.removeAll(keepingCapacity: false)
                                    headerParsed = true
                                } else {
                                    continue
                                }
                            } else {
                                bodySlice = incoming
                            }

                            var streamEOF = false
                            if !bodySlice.isEmpty {
                                if isChunked {
                                    let res = chunkDecoder.feed(bodySlice)
                                    lineBuffer.append(res.decoded)
                                    streamEOF = res.eof
                                } else {
                                    lineBuffer.append(bodySlice)
                                }
                            }

                            while let nlIdx = lineBuffer.firstIndex(of: 0x0A) {
                                let lineData = lineBuffer.subdata(in: 0..<nlIdx)
                                lineBuffer.removeSubrange(0...nlIdx)
                                if let line = String(data: lineData, encoding: .utf8)?
                                    .trimmingCharacters(in: .whitespacesAndNewlines),
                                   !line.isEmpty
                                {
                                    continuation.yield(line)
                                }
                            }

                            if streamEOF { break }
                        } else if n == 0 {
                            break
                        } else {
                            let err = errno
                            if err == EAGAIN || err == EWOULDBLOCK || err == EINTR {
                                continue
                            }
                            break
                        }
                    }

                    let fdToClose = fdHolder.take()
                    if fdToClose >= 0 {
                        Darwin.close(fdToClose)
                    }
                    continuation.finish()
                } catch {
                    let fdToClose = fdHolder.take()
                    if fdToClose >= 0 {
                        Darwin.close(fdToClose)
                    }
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    private final class CancelledFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var flag = false

        var isCancelled: Bool {
            lock.withLock { flag }
        }

        func cancel() {
            lock.withLock { flag = true }
        }
    }

    private static func parseHTTPResponse(_ raw: Data) throws -> UnixHTTPResponse {
        guard let sep = raw.range(of: Data("\r\n\r\n".utf8)) else {
            throw SocketHTTPError.invalidResponse
        }
        let headerData = raw.subdata(in: 0..<sep.lowerBound)
        var bodyData = raw.subdata(in: sep.upperBound..<raw.count)

        guard let headerText = String(data: headerData, encoding: .utf8) else {
            throw SocketHTTPError.invalidResponse
        }
        let lines = headerText.components(separatedBy: "\r\n")
        guard let statusLine = lines.first else {
            throw SocketHTTPError.invalidResponse
        }
        let parts = statusLine.split(separator: " ", maxSplits: 2)
        guard parts.count >= 2, let statusCode = Int(parts[1]) else {
            throw SocketHTTPError.invalidResponse
        }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let val = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                headers[key] = val
            }
        }

        if headers["transfer-encoding"]?.lowercased().contains("chunked") == true {
            bodyData = decodeChunked(bodyData)
        }

        return UnixHTTPResponse(statusCode: statusCode, headers: headers, body: bodyData)
    }

    private static func decodeChunked(_ data: Data) -> Data {
        var decoder = StreamingChunkDecoder()
        return decoder.feed(data).decoded
    }
}
