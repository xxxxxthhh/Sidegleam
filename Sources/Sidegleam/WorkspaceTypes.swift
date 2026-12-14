import Foundation
import Security

struct Position: Codable, Identifiable, Hashable, Sendable {
    var symbol: String
    var shares: Double
    var cost: Double?
    var since: String? = nil
    var id: String { symbol }

    static func validStart(_ day: String) -> Bool {
        guard let ordinal = DayStamp.ordinal(day), day >= "0001-01-01" else { return false }
        return DayStamp.string(ordinal: ordinal) == day
    }
}

struct DailyPrice: Codable, Hashable, Sendable {
    let day: String
    let close: Double
    var high: Double? = nil
    var low: Double? = nil
    var open: Double? = nil

    var candleOpen: Double? {
        guard hasRange, let low, let high, let open, open.isFinite, low <= open, open <= high else { return nil }
        return open
    }

    var hasRange: Bool {
        guard let high, let low else { return false }
        return high.isFinite && low.isFinite && low > 0 && low <= close && close <= high
    }
}

struct QuoteHistory: Codable, Sendable {
    let symbol: String
    let currency: String
    let timezone: String
    let bars: [DailyPrice]
    let fetchedAt: Date
    var instrumentType: String? = nil

    static func indexType(_ type: String?) -> Bool {
        ["index", "stock index", "equity index"].contains(type?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "")
    }

    var isIndex: Bool { symbol.hasPrefix("^") || Self.indexType(instrumentType) }
    func displayUnit(chinese: Bool) -> String { isIndex ? (chinese ? "点" : "pts") : currency }
    var chartCurrency: String { isIndex ? "" : currency }

    var supportsExtended: Bool {
        guard !isPair, !isIndex, !symbol.hasSuffix(":TSX"), currency == "USD" else { return false }
        guard let instrumentType else { return true }
        return ["common stock", "etf", "american depositary receipt", "adr", "stock", "equity"].contains(instrumentType.lowercased())
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct WebClient: Sendable {
    let send: @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    static let live = bounded(limit: 8 * 1024 * 1024)
    static let article = bounded(limit: 400_000)

    private static func bounded(limit: Int) -> WebClient {
        WebClient { input in
            guard await WorkspaceAccess.shared.enabled else { throw URLError(.userAuthenticationRequired) }
            guard let url = input.url, url.scheme?.lowercased() == "https", url.host?.isEmpty == false,
                  url.user == nil, url.password == nil else { throw URLError(.badURL) }
            let config = URLSessionConfiguration.ephemeral
            config.httpShouldSetCookies = false
            config.urlCredentialStorage = nil
            config.urlCache = nil
            config.timeoutIntervalForResource = 45
            let session = URLSession(configuration: config)
            defer { session.invalidateAndCancel() }
            let (bytes, response) = try await session.bytes(for: input, delegate: NoRedirect())
            guard let http = response as? HTTPURLResponse, !(300..<400).contains(http.statusCode) else {
                throw URLError(.badServerResponse)
            }
            guard response.expectedContentLength <= limit else { throw URLError(.dataLengthExceedsMaximum) }
            var data = Data()
            for try await byte in bytes {
                if data.count >= limit { throw URLError(.dataLengthExceedsMaximum) }
                if data.count.isMultiple(of: 8192) { try Task.checkCancellation() }
                data.append(byte)
            }
            return (data, http)
        }
    }
}

@MainActor final class WorkspaceAccess {
    static let shared = WorkspaceAccess()
    private(set) var enabled = false
    func enter() { enabled = true }
    func leave() { enabled = false }
}

enum Vault {
    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "io.github.xxxxxthhh.sidegleam.providers",
         kSecAttrAccount as String: account]
    }
    private static func check(_ result: OSStatus) throws {
        guard result == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(result)) }
    }
    static func read(_ account: String) throws -> String? {
        var request = query(account)
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        try check(status)
        guard let data = result as? Data, let key = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return key
    }
    static func save(_ secret: String?, for account: String) throws {
        var request = query(account)
        guard let secret, !secret.isEmpty else {
            let status = SecItemDelete(request as CFDictionary)
            if status != errSecItemNotFound { try check(status) }
            return
        }
        let attributes = [kSecValueData as String: Data(secret.utf8)]
        let status = SecItemUpdate(request as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            request[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            request[kSecValueData as String] = Data(secret.utf8)
            try check(SecItemAdd(request as CFDictionary, nil))
        } else { try check(status) }
    }
}
