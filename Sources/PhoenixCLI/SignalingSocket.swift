#if os(Linux)
import Dispatch
import Foundation
import Glibc
import NetherNet

final class SignalingSocket: Sendable {
    private enum Failure: Error {
        case invalidAddress
        case socket(Int32)
        case request
    }

    private struct Request {
        let method: String
        let path: String
        let body: Data
    }

    private let fd: Int32
    private static let separator = Data([13, 10, 13, 10])
    private static let maximumHeader = 8 * 1024
    private static let maximumBody = 256 * 1024

    init(address: String, port: UInt16) throws {
        var endpoint = sockaddr_in()
        endpoint.sin_family = sa_family_t(AF_INET)
        endpoint.sin_port = port.bigEndian
        guard address.withCString({ inet_pton(AF_INET, $0, &endpoint.sin_addr) }) == 1 else {
            throw Failure.invalidAddress
        }

        let socket = Glibc.socket(AF_INET, Int32(SOCK_STREAM.rawValue | SOCK_CLOEXEC.rawValue), 0)
        guard socket >= 0 else { throw Failure.socket(errno) }
        var enabled: Int32 = 1
        _ = setsockopt(socket, SOL_SOCKET, SO_REUSEADDR, &enabled, socklen_t(MemoryLayout<Int32>.size))
        let length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafePointer(to: &endpoint) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(socket, $0, length) }
        }
        guard bound == 0, listen(socket, 32) == 0 else {
            let error = errno
            Glibc.close(socket)
            throw Failure.socket(error)
        }
        fd = socket
    }

    deinit { Glibc.close(fd) }

    func run(handler: NetherNetHTTPHandler) async throws {
        try await withCheckedThrowingContinuation { (exit: CheckedContinuation<Void, any Error>) in
            DispatchQueue.global().async {
                let slots = DispatchSemaphore(value: 16)
                while true {
                    var peer = sockaddr_in()
                    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
                    let client = withUnsafeMutablePointer(to: &peer) {
                        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Glibc.accept(self.fd, $0, &length) }
                    }
                    if client < 0 {
                        if errno == EINTR { continue }
                        exit.resume(throwing: Failure.socket(errno))
                        return
                    }

                    guard slots.wait(timeout: .now()) == .success else {
                        Glibc.close(client)
                        continue
                    }

                    let source = HTTPJoinSource.ipv4(UInt32(bigEndian: peer.sin_addr.s_addr))
                    DispatchQueue.global().async {
                        var timeout = timeval(tv_sec: 5, tv_usec: 0)
                        let size = socklen_t(MemoryLayout<timeval>.size)
                        _ = setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, size)
                        _ = setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &timeout, size)
                        guard let request = try? Self.readRequest(from: client) else {
                            Self.writeResponse(to: client, status: 400, contentType: nil, body: Data())
                            Glibc.close(client)
                            slots.signal()
                            return
                        }
                        Task {
                            defer {
                                Glibc.close(client)
                                slots.signal()
                            }
                            let reply = await handler.handle(
                                method: request.method, path: request.path, body: request.body, source: source
                            )
                            Self.writeResponse(
                                to: client, status: reply.statusCode, contentType: reply.contentType, body: reply.body
                            )
                        }
                    }
                }
            }
        }
    }

    private static func readRequest(from fd: Int32) throws -> Request {
        let deadline = ContinuousClock.now.advanced(by: .seconds(8))
        var buffer = Data()
        var scratch = [UInt8](repeating: 0, count: 4096)

        func receive() throws {
            guard .now < deadline else { throw Failure.request }
            let count = scratch.withUnsafeMutableBytes { recv(fd, $0.baseAddress, $0.count, 0) }
            guard count > 0 else { throw Failure.request }
            buffer.append(contentsOf: scratch.prefix(count))
        }

        var boundary = buffer.range(of: separator)
        while boundary == nil {
            guard buffer.count < maximumHeader else { throw Failure.request }
            try receive()
            boundary = buffer.range(of: separator)
        }
        guard let boundary, boundary.lowerBound <= maximumHeader,
              let header = String(data: buffer[..<boundary.lowerBound], encoding: .utf8) else {
            throw Failure.request
        }
        let lines = header.components(separatedBy: "\r\n")
        let request = lines[0].split(separator: " ", omittingEmptySubsequences: false)
        guard request.count == 3, request[1].hasPrefix("/"),
              request[2] == "HTTP/1.1" || request[2] == "HTTP/1.0" else { throw Failure.request }

        var length: Int?
        for line in lines.dropFirst() {
            guard let separator = line.firstIndex(of: ":") else { throw Failure.request }
            let name = line[..<separator].lowercased()
            guard name == name.trimmingCharacters(in: .whitespaces), name != "transfer-encoding" else {
                throw Failure.request
            }
            if name == "content-length" {
                let value = line[line.index(after: separator)...].trimmingCharacters(in: .whitespaces)
                guard length == nil, !value.isEmpty, value.utf8.allSatisfy({ (48...57).contains($0) }),
                      let size = Int(value), size <= maximumBody else { throw Failure.request }
                length = size
            }
        }

        let bodyEnd = boundary.upperBound + (length ?? 0)
        while buffer.count < bodyEnd { try receive() }
        return Request(method: String(request[0]), path: String(request[1]), body: buffer[boundary.upperBound..<bodyEnd])
    }

    private static func writeResponse(to fd: Int32, status: Int, contentType: String?, body: Data) {
        let reason: String
        switch status {
        case 200: reason = "OK"
        case 400: reason = "Bad Request"
        case 403: reason = "Forbidden"
        case 404: reason = "Not Found"
        case 405: reason = "Method Not Allowed"
        case 413: reason = "Content Too Large"
        case 503: reason = "Service Unavailable"
        case 504: reason = "Gateway Timeout"
        default: reason = "Internal Server Error"
        }
        var header = "HTTP/1.1 \(status) \(reason)\r\nConnection: close\r\nContent-Length: \(body.count)\r\n"
        if let contentType { header += "Content-Type: \(contentType)\r\n" }
        var response = Data((header + "\r\n").utf8)
        response.append(body)
        response.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            var offset = 0
            while offset < bytes.count {
                let written = send(fd, base.advanced(by: offset), bytes.count - offset, Int32(MSG_NOSIGNAL))
                if written < 0 && errno == EINTR { continue }
                guard written > 0 else { return }
                offset += written
            }
        }
    }
}
#endif
