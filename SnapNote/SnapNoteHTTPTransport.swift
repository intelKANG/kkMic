import Foundation
import Darwin
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Refuses HTTP redirects so bearer credentials cannot be forwarded to another target.
private final class SnapNoteRedirectBlocker: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

public final class SnapNoteLocalTransport: SnapNoteHTTPTransport, @unchecked Sendable {
    public static let defaultEndpointString = "http://127.0.0.1:31090/snapnote/data-source/mcp"
    public static let defaultPort: Int = 31090
    public static let defaultMCPPath = "/snapnote/data-source/mcp"
    public static let endpoint = URL(string: defaultEndpointString)!
    private static let maxResponseBytes = 5_000_000

    public let endpointURL: URL
    private let endpointValid: Bool
    private let session: URLSession

    public init(endpoint: URL = SnapNoteLocalTransport.endpoint) {
        self.endpointURL = endpoint
        self.endpointValid = (try? Self.validateEndpointURL(endpoint)) != nil
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.connectionProxyDictionary = [:]
        session = URLSession(configuration: config, delegate: SnapNoteRedirectBlocker(), delegateQueue: nil)
    }

    deinit {
        session.finishTasksAndInvalidate()
    }

    public convenience init(endpointString: String) throws {
        let normalized = try Self.normalizeEndpoint(endpointString)
        self.init(endpoint: normalized)
    }

    public static func validateEndpointURL(_ url: URL) throws -> URL {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil,
              components.password == nil,
              components.query == nil,
              components.fragment == nil else {
            throw SnapNoteError.invalidEndpoint
        }
        if let port = components.port, !(1...65535).contains(port) {
            throw SnapNoteError.invalidEndpoint
        }
        guard isAllowedHost(host, scheme: scheme) else {
            throw SnapNoteError.invalidEndpoint
        }
        return url
    }

    public static func normalizeEndpoint(_ raw: String, fallbackPort: Int? = nil) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              var components = URLComponents(string: trimmed) else {
            throw SnapNoteError.invalidEndpoint
        }

        guard let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw SnapNoteError.invalidEndpoint
        }
        components.scheme = scheme

        guard let host = components.host, !host.isEmpty,
              components.user == nil,
              components.password == nil,
              components.query == nil,
              components.fragment == nil else {
            throw SnapNoteError.invalidEndpoint
        }

        guard isAllowedHost(host, scheme: scheme) else {
            throw SnapNoteError.invalidEndpoint
        }

        if let port = components.port {
            guard (1...65535).contains(port) else {
                throw SnapNoteError.invalidEndpoint
            }
        } else {
            // Ensure no invalid ":nonNumericOrOutOfRangePort" was silently dropped by URLComponents
            if let schemeRange = trimmed.range(of: "://") {
                let afterScheme = trimmed[schemeRange.upperBound...]
                let authority = afterScheme.prefix { $0 != "/" }
                if authority.contains(":") && !authority.hasSuffix("]") {
                    throw SnapNoteError.invalidEndpoint
                }
            }
            if let fallbackPort {
                guard (1...65535).contains(fallbackPort) else {
                    throw SnapNoteError.invalidEndpoint
                }
                components.port = fallbackPort
            }
        }

        let path = components.path.trimmingCharacters(in: .whitespacesAndNewlines)
        if path.isEmpty || path == "/" {
            components.path = defaultMCPPath
        } else if path.count > 1 && path.hasSuffix("/") {
            components.path = String(path.dropLast())
        }

        guard let url = components.url else {
            throw SnapNoteError.invalidEndpoint
        }
        return url
    }

    /// Host security policy:
    /// - Link-local metadata ranges (`169.254.0.0/16`, `fe80::/10`, and IPv4-mapped equivalents)
    ///   and unspecified addresses (`0.0.0.0/8`, `::`) are blocked for BOTH `http://` and `https://`.
    /// - Cleartext `http://` is restricted strictly to loopback (`127.0.0.0/8`, `::1`, `localhost`)
    ///   and RFC1918 private LAN IPv4 addresses (`10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`).
    /// - `https://` allows public hostnames/IPs while still rejecting link-local/unspecified targets.
    internal static func isAllowedHost(_ rawHost: String, scheme: String) -> Bool {
        var host = rawHost.lowercased()
        if host.hasPrefix("[") && host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        guard !host.isEmpty else { return false }

        // Strip IPv6 zone identifier (e.g. "fe80::1%en0") before address inspection.
        let addrCandidate: String
        if let percent = host.firstIndex(of: "%") {
            addrCandidate = String(host[..<percent])
        } else {
            addrCandidate = host
        }

        // Standard IPv4 literal check
        var v4 = in_addr()
        if addrCandidate.withCString({ inet_pton(AF_INET, $0, &v4) }) == 1 {
            return isAllowedIPv4(v4.s_addr, scheme: scheme)
        }

        // Standard IPv6 literal check
        var v6 = in6_addr()
        if addrCandidate.withCString({ inet_pton(AF_INET6, $0, &v6) }) == 1 {
            return isAllowedIPv6(v6, scheme: scheme)
        }

        // Catch non-canonical IPv4 forms (decimal, hex, octal, shorthand) via inet_aton.
        var legacyV4 = in_addr()
        if addrCandidate.withCString({ inet_aton($0, &legacyV4) }) != 0 {
            return isAllowedIPv4(legacyV4.s_addr, scheme: scheme)
        }

        if scheme == "http" {
            return host == "localhost"
        }
        return true
    }

    private static func isAllowedIPv4(_ networkOrderAddr: in_addr_t, scheme: String) -> Bool {
        let hostOrder = UInt32(bigEndian: networkOrderAddr)
        let a = UInt8((hostOrder >> 24) & 0xFF)
        let b = UInt8((hostOrder >> 16) & 0xFF)
        // Always reject unspecified 0.0.0.0/8 and link-local 169.254.0.0/16 (cloud metadata).
        if a == 0 || (a == 169 && b == 254) {
            return false
        }
        if scheme == "https" {
            return true
        }
        // Cleartext http:// permits only loopback and RFC1918 private LAN IPs.
        if a == 127 { return true }
        if a == 10 { return true }
        if a == 172 && (16...31).contains(b) { return true }
        if a == 192 && b == 168 { return true }
        return false
    }

    private static func isAllowedIPv6(_ addr: in6_addr, scheme: String) -> Bool {
        var copy = addr
        let bytes: [UInt8] = withUnsafeBytes(of: &copy) { Array($0) }
        guard bytes.count == 16 else { return false }

        // Check IPv4-mapped IPv6 ::ffff:a.b.c.d
        if bytes[0..<10].allSatisfy({ $0 == 0 }) && bytes[10] == 0xFF && bytes[11] == 0xFF {
            let v4HostOrder = (UInt32(bytes[12]) << 24) | (UInt32(bytes[13]) << 16) |
                (UInt32(bytes[14]) << 8) | UInt32(bytes[15])
            return isAllowedIPv4(v4HostOrder.bigEndian, scheme: scheme)
        }
        // Reject unspecified ::
        if bytes.allSatisfy({ $0 == 0 }) {
            return false
        }
        // Reject IPv6 link-local fe80::/10
        if bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80 {
            return false
        }
        // Loopback ::1 is always allowed.
        if bytes[0..<15].allSatisfy({ $0 == 0 }) && bytes[15] == 1 {
            return true
        }
        return scheme == "https"
    }

    public static func validEndpoint(_ raw: String) -> Bool {
        (try? normalizeEndpoint(raw)) != nil
    }

    public static func extractPort(from rawEndpoint: String) -> Int? {
        guard let url = try? normalizeEndpoint(rawEndpoint),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }
        return components.port
    }

    public static func replacingPort(in rawEndpoint: String, with newPort: Int) -> String? {
        guard (1...65535).contains(newPort) else { return nil }
        let baseURL = (try? normalizeEndpoint(rawEndpoint)) ?? endpoint
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            return nil
        }
        components.port = newPort
        if components.path.isEmpty || components.path == "/" {
            components.path = defaultMCPPath
        }
        return components.url?.absoluteString
    }

    public func post(body: Data, headers: [String: String], timeout: TimeInterval) async throws -> SnapNoteHTTPResponse {
        guard endpointValid else { throw SnapNoteError.invalidEndpoint }
        var request = URLRequest(url: endpointURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = "POST"; request.httpBody = body
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        let expectedID = (try? JSONSerialization.jsonObject(with: body) as? [String: Any])?["id"] as? String

        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else { throw SnapNoteError.protocolError }
            if http.expectedContentLength > Int64(Self.maxResponseBytes) {
                throw SnapNoteError.protocolError
            }
            var values: [String: String] = [:]
            for (key, value) in http.allHeaderFields {
                if let key = key as? String, let value = value as? String { values[key] = value }
            }
            let contentType = values.first { $0.key.caseInsensitiveCompare("Content-Type") == .orderedSame }?.value ?? ""
            let isSSE = contentType.lowercased().contains("text/event-stream") && (200..<300).contains(http.statusCode)

            var collected = Data()
            var lineBuffer = Data()
            var currentEventLines: [String] = []
            var sawCR = false

            func processSSELine(_ rawLine: Data) -> Bool {
                if rawLine.isEmpty {
                    guard !currentEventLines.isEmpty else { return false }
                    let joined = currentEventLines.joined(separator: "\n")
                    currentEventLines.removeAll(keepingCapacity: true)
                    if let payload = joined.data(using: .utf8),
                       let obj = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
                       obj["jsonrpc"] as? String == "2.0" {
                        if let expectedID {
                            return obj["id"] as? String == expectedID
                        }
                        return true
                    }
                    return false
                }
                if let text = String(data: rawLine, encoding: .utf8), text.hasPrefix("data:") {
                    var value = text.dropFirst(5)
                    if value.first == " " { value = value.dropFirst() }
                    currentEventLines.append(String(value))
                }
                return false
            }

            for try await byte in bytes {
                if collected.count >= Self.maxResponseBytes {
                    throw SnapNoteError.protocolError
                }
                collected.append(byte)

                if isSSE {
                    if sawCR {
                        sawCR = false
                        if byte == 0x0A {
                            continue
                        }
                    }
                    if byte == 0x0D || byte == 0x0A {
                        if byte == 0x0D { sawCR = true }
                        let matched = processSSELine(lineBuffer)
                        lineBuffer.removeAll(keepingCapacity: true)
                        if matched {
                            break
                        }
                    } else {
                        lineBuffer.append(byte)
                    }
                }
            }

            return SnapNoteHTTPResponse(statusCode: http.statusCode, headers: values, data: collected)
        } catch is CancellationError { throw SnapNoteError.cancelled }
        catch let error as SnapNoteError { throw error }
        catch let error as URLError {
            if error.code == .cancelled { throw SnapNoteError.cancelled }
            if error.code == .timedOut { throw SnapNoteError.timeout }
            throw SnapNoteError.unavailable
        } catch { throw SnapNoteError.unavailable }
    }
}
