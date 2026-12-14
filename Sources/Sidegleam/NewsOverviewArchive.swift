import CryptoKit
import Foundation

extension NewsRankedEvent {
    // Match news.json timestamp precision across relaunches. The digest stays local.
    var snapshotDigest: Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(self) else { return nil }
        return Data(SHA256.hash(data: data))
    }
}
