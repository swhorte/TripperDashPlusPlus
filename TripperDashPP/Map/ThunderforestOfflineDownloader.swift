//
// ThunderforestOfflineDownloader.swift
// Explicit opt-in. Requires a Thunderforest plan that authorizes advance
// bulk offline downloads (Small Business or higher).
//
import Foundation
import ImageIO

enum ThunderforestOfflineError: LocalizedError {
    case unauthorizedPlan, invalidAPIKey, badResponse(Int), invalidTile
    var errorDescription: String? {
        switch self {
        case .unauthorizedPlan: "Thunderforest Small Business or higher is required for advance downloads."
        case .invalidAPIKey: "Enter a valid 32-character Thunderforest API key."
        case .badResponse(let code): "Thunderforest returned HTTP \(code)."
        case .invalidTile: "The server did not return a valid 256×256 PNG tile."
        }
    }
}

actor ThunderforestOfflineDownloader {
    static let shared = ThunderforestOfflineDownloader()
    static let namespace = "thunderforest_outdoors"
    private let store = PreparedOfflineTileStore.shared

    /// The caller owns the key; it is never persisted or logged here.
    /// Requests are sequential to avoid overloading the provider.
    func download(required: [PreparedTileKey], apiKey: String,
                  paidOfflinePlanConfirmed: Bool,
                  progress: @Sendable (Int, Int) async -> Void) async throws {
        guard paidOfflinePlanConfirmed else { throw ThunderforestOfflineError.unauthorizedPlan }
        guard apiKey.count == 32,
              apiKey.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) })
        else { throw ThunderforestOfflineError.invalidAPIKey }
        // Validate the entire request before auditing retained files. Checking
        // only missing tiles would silently accept foreign-provider addresses
        // when those tiles happened to be present in the local store.
        guard required.allSatisfy({ $0.isValid && $0.namespace == Self.namespace }) else {
            throw PreparedTileStoreError.invalidKey
        }
        let missing = await store.audit(for: required).missingKeys
        var completed = 0
        for key in missing {
            try Task.checkCancellation()
            var url = URLComponents()
            url.scheme = "https"
            url.host = "api.thunderforest.com"
            url.path = "/outdoors/\(key.z)/\(key.x)/\(key.y).png"
            url.queryItems = [URLQueryItem(name: "apikey", value: apiKey)]
            guard let endpoint = url.url else { throw ThunderforestOfflineError.invalidAPIKey }
            var request = URLRequest(url: endpoint)
            request.setValue("TripperDashPP-offline-preparation", forHTTPHeaderField: "User-Agent")
            request.timeoutInterval = 25
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw ThunderforestOfflineError.invalidTile
            }
            guard http.statusCode == 200 else {
                throw ThunderforestOfflineError.badResponse(http.statusCode)
            }
            guard data.count <= 2_000_000,
                  data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]),
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  image.width == 256, image.height == 256
            else { throw ThunderforestOfflineError.invalidTile }
            try await store.store(data, for: key)
            completed += 1
            await progress(completed, missing.count)
        }
    }
}
