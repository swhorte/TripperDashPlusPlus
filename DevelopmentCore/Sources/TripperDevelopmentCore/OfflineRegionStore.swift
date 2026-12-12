import Foundation

/// A local package manifest. Rendering PMTiles requires a separate renderer;
/// this component only manages durable archives and verifies coverage.
public struct OfflineRegion: Codable, Equatable, Sendable {
    public let id: String
    public let filename: String
    public let minLatitude: Double
    public let minLongitude: Double
    public let maxLatitude: Double
    public let maxLongitude: Double
    public init(id: String, filename: String, minLatitude: Double,
                minLongitude: Double, maxLatitude: Double, maxLongitude: Double) {
        self.id = id
        self.filename = filename
        self.minLatitude = minLatitude
        self.minLongitude = minLongitude
        self.maxLatitude = maxLatitude
        self.maxLongitude = maxLongitude
    }
    /// Reject malformed or tampered manifest bounds without constructing
    /// an invalid ClosedRange (which would trap at runtime).
    public var hasValidBounds: Bool {
        [minLatitude, minLongitude, maxLatitude, maxLongitude].allSatisfy(\.isFinite)
            && (-90...90).contains(minLatitude)
            && (-90...90).contains(maxLatitude)
            && (-180...180).contains(minLongitude)
            && (-180...180).contains(maxLongitude)
            && minLatitude < maxLatitude && minLongitude < maxLongitude
    }
    public func contains(_ point: TrackCoordinate) -> Bool {
        guard point.isValid, hasValidBounds else { return false }
        return (minLatitude...maxLatitude).contains(point.latitude)
            && (minLongitude...maxLongitude).contains(point.longitude)
    }
}

/// Stores user-installed PMTiles archives outside the purgeable Caches directory.
/// No implicit downloads, tile.openstreetmap.org requests, or network fallback.
public actor OfflineRegionStore {
    public enum StoreError: Error {
        case invalidIdentifier, invalidBounds, invalidArchive, alreadyInstalled
    }

    public let directory: URL
    private let fileManager: FileManager

    public init(directory: URL? = nil, fileManager: FileManager = .default) throws {
        let root = try directory ?? fileManager.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true
        ).appendingPathComponent("OfflineRegions", isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        self.directory = root
        self.fileManager = fileManager
    }

    public func installed() throws -> [OfflineRegion] {
        let files = try fileManager.contentsOfDirectory(at: directory,
                                                       includingPropertiesForKeys: nil)
        return try files.filter { $0.pathExtension == "json" }.compactMap { url in
            let region = try JSONDecoder().decode(OfflineRegion.self,
                                                   from: Data(contentsOf: url))
            // A manifest is untrusted on-disk data. Prevent traversal,
            // malformed bounds, and references to other archive files.
            guard region.hasValidBounds,
                  !region.id.isEmpty,
                  region.id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }),
                  region.filename == region.id + ".pmtiles",
                  url.lastPathComponent == region.id + ".json" else { return nil }
            return fileManager.fileExists(atPath: directory.appendingPathComponent(region.filename).path)
                ? region : nil
        }.sorted { $0.id < $1.id }
    }

    /// Copy an already-downloaded archive. Atomic replacement of the manifest
    /// makes a partially copied archive invisible to installed() callers.
    public func install(archive: URL, id: String, bounds: (south: Double, west: Double,
                         north: Double, east: Double)) throws {
        guard !id.isEmpty, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") })
        else { throw StoreError.invalidIdentifier }
        guard [bounds.south, bounds.west, bounds.north, bounds.east].allSatisfy(\.isFinite),
              (-90...90).contains(bounds.south), (-90...90).contains(bounds.north),
              (-180...180).contains(bounds.west), (-180...180).contains(bounds.east),
              bounds.south < bounds.north, bounds.west < bounds.east
        else { throw StoreError.invalidBounds }
        let filename = id + ".pmtiles"
        let destination = directory.appendingPathComponent(filename)
        let manifest = directory.appendingPathComponent(id + ".json")
        guard !fileManager.fileExists(atPath: destination.path),
              !fileManager.fileExists(atPath: manifest.path)
        else { throw StoreError.alreadyInstalled }
        // PMTiles v3 header begins with ASCII "PMTiles" followed by version 3.
        let handle = try FileHandle(forReadingFrom: archive)
        defer { try? handle.close() }
        let magic = try handle.read(upToCount: 8) ?? Data()
        guard magic == Data([80,77,84,105,108,101,115,3]) else {
            throw StoreError.invalidArchive
        }
        let region = OfflineRegion(id: id, filename: filename,
                                   minLatitude: bounds.south, minLongitude: bounds.west,
                                   maxLatitude: bounds.north, maxLongitude: bounds.east)
        let staging = directory.appendingPathComponent(id + ".staging")
        defer { try? fileManager.removeItem(at: staging) }
        try fileManager.copyItem(at: archive, to: staging)
        try fileManager.moveItem(at: staging, to: destination)
        do {
            try JSONEncoder().encode(region).write(to: manifest, options: .atomic)
        } catch {
            try? fileManager.removeItem(at: destination)
            throw error
        }
    }

    public func remove(id: String) throws {
        guard id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }),
              !id.isEmpty else { throw StoreError.invalidIdentifier }
        try? fileManager.removeItem(at: directory.appendingPathComponent(id + ".json"))
        try? fileManager.removeItem(at: directory.appendingPathComponent(id + ".pmtiles"))
    }

    public func regions(containing point: TrackCoordinate) throws -> [OfflineRegion] {
        try installed().filter { $0.contains(point) }
    }
}
