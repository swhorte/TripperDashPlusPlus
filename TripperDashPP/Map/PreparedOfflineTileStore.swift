//
//  PreparedOfflineTileStore.swift
//  TripperDashPP
//
//  Opt-in, user-retained map tiles. Separate from the original author's
//  opportunistic Caches/RouteTiles store; no default behavior is changed.
//
//  IMPORTANT: This actor does not download tiles. Bulk downloading from
//  tile.openstreetmap.org is prohibited by OSM's tile usage policy.
//  A future preparation UI must use a provider that expressly permits
//  offline/bulk downloads, or an authorized user-supplied package.
//

import Foundation
import ImageIO

/// Canonical XYZ address. The namespace must identify the actual tile
/// provider, not just the map's light/dark palette.
struct PreparedTileKey: Hashable, Sendable {
    let namespace: String
    let z: Int
    let x: Int
    let y: Int

    var isValid: Bool {
        guard (0...22).contains(z),
              !namespace.isEmpty,
              namespace.range(of: #"^[A-Za-z0-9_-]+$"#,
                              options: .regularExpression) != nil else { return false }
        let n = 1 << z
        return x >= 0 && x < n && y >= 0 && y < n
    }
}

struct PreparedTileCoverage: Sendable {
    let required: Int
    let present: Int

    var missing: Int { max(0, required - present) }
    var fraction: Double { required == 0 ? 0 : Double(present) / Double(required) }
    var isComplete: Bool { required > 0 && missing == 0 }
}

/// A complete audit of the tiles a route needs. The missing addresses can
/// drive a future authorized provider downloader or an import-pack UI.
struct PreparedTileAudit: Sendable {
    let coverage: PreparedTileCoverage
    let missingKeys: [PreparedTileKey]
}


enum PreparedTileStoreError: Error {
    case invalidKey
    case emptyData
    case invalidImage
}

/// Application Support is not subject to the routine cache eviction policy.
/// Files still disappear if the app is deleted or the user removes a pack.
/// This store intentionally does not change the original TileDiskCache.
actor PreparedOfflineTileStore {
    static let shared = PreparedOfflineTileStore()

    private let baseDirectory: URL

    init(baseDirectory: URL? = nil) {
        if let baseDirectory {
            self.baseDirectory = baseDirectory
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory,
                                                    in: .userDomainMask)[0]
            self.baseDirectory = support.appendingPathComponent("PreparedOfflineTiles",
                                                                isDirectory: true)
        }
    }

    private func fileURL(for key: PreparedTileKey) throws -> URL {
        guard key.isValid else { throw PreparedTileStoreError.invalidKey }
        return baseDirectory
            .appendingPathComponent(key.namespace, isDirectory: true)
            .appendingPathComponent(String(key.z), isDirectory: true)
            .appendingPathComponent(String(key.x), isDirectory: true)
            .appendingPathComponent("\(key.y).png")
    }

    /// Check the format and dimensions before treating a retained file as
    /// usable. An existing nonempty file is not necessarily a raster tile.
    private static func isValidTile(_ data: Data) -> Bool {
        guard data.count >= 24, data.count <= 2_000_000,
              data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width == 256, height == 256,
              // Header dimensions alone are insufficient: a truncated PNG
              // can advertise 256×256 while lacking decodable image data.
              CGImageSourceCreateImageAtIndex(source, 0, nil) != nil
        else { return false }
        return true
    }

    func read(_ key: PreparedTileKey) -> Data? {
        guard let url = try? fileURL(for: key),
              let data = try? Data(contentsOf: url),
              Self.isValidTile(data) else { return nil }
        return data
    }

    func contains(_ key: PreparedTileKey) -> Bool {
        read(key) != nil
    }

    /// Caller must validate provider licensing; tile bytes are checked here.
    func store(_ data: Data, for key: PreparedTileKey) throws {
        guard !data.isEmpty else { throw PreparedTileStoreError.emptyData }
        guard Self.isValidTile(data) else { throw PreparedTileStoreError.invalidImage }
        var url = try fileURL(for: key)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true // Downloadable content, not iCloud backup.
        try? url.setResourceValues(values)
    }

    /// Deduplicates required addresses; an empty set is NOT 'ready'.
    func coverage(for required: [PreparedTileKey]) -> PreparedTileCoverage {
        let unique = Set(required)
        let present = unique.reduce(0) { count, key in count + (contains(key) ? 1 : 0) }
        return PreparedTileCoverage(required: unique.count, present: present)
    }

    /// Inspect actual retained files and return the exact missing addresses.
    /// Deduplication and ordering make repeated audits stable for the UI.
    func audit(for required: [PreparedTileKey]) -> PreparedTileAudit {
        let unique = Set(required).sorted {
            if $0.namespace != $1.namespace { return $0.namespace < $1.namespace }
            if $0.z != $1.z { return $0.z < $1.z }
            if $0.x != $1.x { return $0.x < $1.x }
            return $0.y < $1.y
        }
        let missing = unique.filter { !contains($0) }
        return PreparedTileAudit(
            coverage: PreparedTileCoverage(required: unique.count,
                                           present: unique.count - missing.count),
            missingKeys: missing
        )
    }

    /// Exact incremental byte count for a known set of tile addresses.
    /// Missing tiles are deduplicated; already retained tiles cost zero additional bytes.
    /// The byte range is illustrative until provider tile sizes are known.
    func incrementalRasterEstimate(for required: [PreparedTileKey]) -> (missing: Int, minimumBytes: Int64, maximumBytes: Int64) {
        let missing = Set(required).filter { !contains($0) }.count
        return (missing, Int64(missing) * 15_000, Int64(missing) * 60_000)
    }

    /// Count already-retained XYZ tiles inside a geographic envelope without
    /// generating a list of every requested tile. Work scales with retained
    /// files rather than with potentially millions of missing addresses.
    func retainedTileCount(
        namespace: String,
        bounds: OfflineMapBounds,
        zoomLevels: Set<Int>
    ) throws -> Int64 {
        guard !namespace.isEmpty,
              namespace.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil,
              zoomLevels.allSatisfy({ (0...22).contains($0) }),
              bounds.south.isFinite, bounds.north.isFinite,
              bounds.west.isFinite, bounds.east.isFinite,
              bounds.south >= -85.0511, bounds.north <= 85.0511,
              bounds.south <= bounds.north
        else { return 0 }
        let folder = baseDirectory.appendingPathComponent(namespace, isDirectory: true)
        guard FileManager.default.fileExists(atPath: folder.path),
              let enumerator = FileManager.default.enumerator(
                at: folder, includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
              ) else { return 0 }

        func longitude(_ x: Int, zoom: Int) -> Double {
            Double(x) / Double(1 << zoom) * 360 - 180
        }
        func latitude(_ y: Int, zoom: Int) -> Double {
            let n = Double(1 << zoom)
            return atan(sinh(.pi * (1 - 2 * Double(y) / n))) * 180 / .pi
        }
        var count: Int64 = 0
        for case let url as URL in enumerator {
            guard url.pathExtension.lowercased() == "png",
                  (try url.resourceValues(forKeys: [.isRegularFileKey])).isRegularFile == true
            else { continue }
            let yString = url.deletingPathExtension().lastPathComponent
            let xString = url.deletingLastPathComponent().lastPathComponent
            let zString = url.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent
            guard let z = Int(zString), zoomLevels.contains(z),
                  let x = Int(xString), let y = Int(yString) else { continue }
            let key = PreparedTileKey(namespace: namespace, z: z, x: x, y: y)
            guard key.isValid, contains(key) else { continue }
            let tileWest = longitude(x, zoom: z)
            let tileEast = longitude(x + 1, zoom: z)
            let tileNorth = latitude(y, zoom: z)
            let tileSouth = latitude(y + 1, zoom: z)
            guard tileSouth <= bounds.north && tileNorth >= bounds.south else { continue }
            let intersectsLongitude: Bool
            if bounds.west <= bounds.east {
                intersectsLongitude = tileWest <= bounds.east && tileEast >= bounds.west
            } else {
                intersectsLongitude = tileEast >= bounds.west || tileWest <= bounds.east
            }
            if intersectsLongitude { count += 1 }
        }
        return count
    }

    /// Sum actual retained tile file sizes across all provider namespaces.
    /// Shared tiles are counted once, regardless of how many routes need them.
    /// Does not include future vector packages or unrelated iOS caches.
    func retainedBytes() throws -> Int64 {
        guard FileManager.default.fileExists(atPath: baseDirectory.path) else { return 0 }
        guard let enumerator = FileManager.default.enumerator(
            at: baseDirectory,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values.isRegularFile == true else { continue }
            let bytes = Int64(values.fileSize ?? 0)
            let (sum, overflow) = total.addingReportingOverflow(bytes)
            total = overflow ? Int64.max : sum
        }
        return total
    }

    /// Explicit user-controlled deletion; never invoked by cache eviction.
    func removeAll() throws {
        if FileManager.default.fileExists(atPath: baseDirectory.path) {
            try FileManager.default.removeItem(at: baseDirectory)
        }
    }
}
