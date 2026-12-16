//
// PreparedOfflineMapsView.swift
// Opt-in route preparation inspector. Never downloads OSM tiles or changes
// navigation mode. The caller presents this sheet for a selected SavedRoute.
//
import SwiftUI
import UniformTypeIdentifiers
import ImageIO
import CoreLocation
import MapKit

struct PreparedOfflineMapsView: View {
    let route: SavedRoute
    @State private var bufferMeters: Double = 1_500
    @AppStorage("offline.travelDistanceKilometers") private var travelDistanceKilometers = 500.0
    @AppStorage("offline.travelBufferKilometers") private var travelBufferKilometers = 75.0
    @AppStorage("offline.storageBudgetGigabytes") private var offlineStorageBudgetGigabytes = 5.0
    @State private var selectedPreparationMode = 0
    @State private var travelDayBoundsDescription: String?
    @State private var travelDayPreviewBounds: OfflineMapBounds?
    @State private var retainedOfflineBytes: Int64?
    @State private var availableDeviceBytes: Int64?
    @State private var fullDayRetainedTiles: Int64?
    @State private var selectedZooms: Set<Int> = [13, 15, 16]
    @State private var audit: PreparedTileAudit?
    @State private var incrementalCorridorBytes: (minimum: Int64, maximum: Int64)?
    @State private var isChecking = false
    @State private var errorMessage: String?
    @State private var showPackagePicker = false
    @State private var packageRightsConfirmed = false
    @State private var importMessage: String?
    @AppStorage("offline.preferredLicensedMapSource") private var preferredLicensedMapSource = false
    @State private var useThunderforest = false
    @State private var thunderforestKey = ""
    @State private var paidPlanConfirmed = false
    @State private var downloadProgress = ""

    // The renderer currently consumes the OSM Carto tile namespace.
    // This is a coverage inspection, NOT permission to bulk-download OSM.
    private var namespace: String { useThunderforest ? ThunderforestOfflineDownloader.namespace : "osm" }
    private let zoomOptions = [13, 15, 16]

    @ViewBuilder
    private var fullDayStorageEstimate: some View {
                        if let bounds = travelDayPreviewBounds, !selectedZooms.isEmpty {
                            let estimate = OfflineRasterStorageEstimate.estimate(
                                bounds: bounds, zoomLevels: selectedZooms)
                            Text("Raster tile estimate: \(estimate.tileCount.formatted()) tiles")
                                .font(.subheadline)
                            if let fullDayRetainedTiles {
                                Text("Already present in selected map source: \(fullDayRetainedTiles.formatted()) tiles")
                                    .font(.footnote)
                                Text("Additional tiles estimated: \(max(0, estimate.tileCount - fullDayRetainedTiles).formatted())")
                                    .font(.footnote)
                            }
                            let missingTileCount = max(0, estimate.tileCount - (fullDayRetainedTiles ?? 0))
                            let incrementalUpperMB = Double(missingTileCount) * 60_000 / 1_000_000
                            Text("Additional raster storage estimate: \((Double(missingTileCount) * 15_000 / 1_000_000).formatted(.number.precision(.fractionLength(0))))–\(incrementalUpperMB.formatted(.number.precision(.fractionLength(0)))) MB")
                                .font(.subheadline)
                            if let retainedOfflineBytes {
                                Text("Already retained: \((Double(retainedOfflineBytes) / 1_000_000_000).formatted(.number.precision(.fractionLength(2)))) GB across offline raster maps.")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                            if let availableDeviceBytes {
                                Text("Device space available: \((Double(availableDeviceBytes) / 1_000_000_000).formatted(.number.precision(.fractionLength(2)))) GB")
                                    .font(.footnote).foregroundStyle(.secondary)
                                if incrementalUpperMB * 1_000_000 > Double(availableDeviceBytes) {
                                    Label("Upper raster estimate exceeds reported device free space. Downloading is not enabled.", systemImage: "externaldrive.badge.exclamationmark")
                                        .foregroundStyle(.orange).font(.footnote)
                                }
                            }
                            if offlineStorageBudgetGigabytes.isFinite && offlineStorageBudgetGigabytes > 0 {
                                if incrementalUpperMB + Double(retainedOfflineBytes ?? 0) / 1_000_000 > offlineStorageBudgetGigabytes * 1_000 {
                                    Label("Existing retained maps plus estimated missing tiles exceed your \(offlineStorageBudgetGigabytes.formatted()) GB allowance.", systemImage: "exclamationmark.triangle")
                                        .foregroundStyle(.orange)
                                        .font(.footnote)
                                }
                            } else {
                                Text("Set a positive offline-map storage allowance in Preferences to enable budget warnings.")
                                    .font(.footnote).foregroundStyle(.orange)
                            }
                            Text("Assumes 15–60 KB per 256×256 PNG tile. This counts all tiles in the bounding rectangle, not just the GPX corridor. Actual storage depends on provider, terrain and compression; vector packages cannot be estimated from raster counts.")
                                .font(.caption).foregroundStyle(.secondary)
                        }

    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Route") {
                    Text(route.name).font(.headline)
                    Text("Check which map tiles are retained on this device.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Section("Map source") {
                    Toggle("Thunderforest Outdoors (licensed offline)", isOn: $useThunderforest)
                        .onChange(of: useThunderforest) { _, _ in
                            audit = nil
                            incrementalCorridorBytes = nil
                            importMessage = nil
                        }
                    if useThunderforest {
                        SecureField("Thunderforest API key", text: $thunderforestKey)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Toggle("My plan permits bulk offline downloads (Small Business or higher)",
                               isOn: $paidPlanConfirmed)
                        Button("Download missing route tiles") {
                            Task { await downloadThunderforest() }
                        }
                        .disabled(isChecking || !paidPlanConfirmed || thunderforestKey.count != 32 || selectedZooms.isEmpty || selectedPreparationMode != 0)
                        if !downloadProgress.isEmpty { Text(downloadProgress).font(.footnote) }
                        Toggle("Prefer retained licensed tiles for future rides", isOn: $preferredLicensedMapSource)
                        Text("Future rides use retained Thunderforest tiles only when this is enabled. Missing licensed tiles are not downloaded or replaced with OSM tiles. Turn this off to use Standard navigation maps.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section("Preparation area") {
                    Picker("Preparation mode", selection: $selectedPreparationMode) {
                        Text("Route corridor").tag(0)
                        Text("Full travel day").tag(1)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: selectedPreparationMode) { _, _ in
                        audit = nil
                        incrementalCorridorBytes = nil
                    }
                    if selectedPreparationMode == 1 {
                        HStack {
                            Text("Expected travel distance")
                            Spacer()
                            TextField("km", value: $travelDistanceKilometers, format: .number)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 90)
                            Text("km")
                        }
                        HStack {
                            Text("Buffer each side")
                            Spacer()
                            TextField("km", value: $travelBufferKilometers, format: .number)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 90)
                            Text("km")
                        }
                        if !travelDistanceKilometers.isFinite || travelDistanceKilometers <= 0 ||
                           !travelBufferKilometers.isFinite || travelBufferKilometers < 0 {
                            Text("Enter a positive travel distance and a nonnegative buffer.")
                                .foregroundStyle(.red)
                        }
                        Button("Preview travel-day coverage") {
                            previewTravelDayBounds()
                        }
                        .disabled(!travelDistanceKilometers.isFinite || travelDistanceKilometers <= 0 ||
                                  !travelBufferKilometers.isFinite || travelBufferKilometers < 0)
                        if let bounds = travelDayPreviewBounds {
                            if bounds.west <= bounds.east {
                                Map(initialPosition: .region(MKCoordinateRegion(
                                    center: CLLocationCoordinate2D(
                                        latitude: (bounds.south + bounds.north) / 2,
                                        longitude: (bounds.west + bounds.east) / 2),
                                    span: MKCoordinateSpan(
                                        latitudeDelta: max(0.01, (bounds.north - bounds.south) * 1.3),
                                        longitudeDelta: max(0.01, (bounds.east - bounds.west) * 1.3))
                                ))) {
                                    MapPolygon(coordinates: [
                                        CLLocationCoordinate2D(latitude: bounds.south, longitude: bounds.west),
                                        CLLocationCoordinate2D(latitude: bounds.south, longitude: bounds.east),
                                        CLLocationCoordinate2D(latitude: bounds.north, longitude: bounds.east),
                                        CLLocationCoordinate2D(latitude: bounds.north, longitude: bounds.west)
                                    ])
                                    .foregroundStyle(.blue.opacity(0.18))
                                    .stroke(.blue, lineWidth: 2)
                                }
                                .frame(height: 250)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                Text("Shaded rectangle is the geographic envelope, not confirmed downloaded coverage.")
                                    .font(.caption).foregroundStyle(.secondary)
                            } else {
                                Text("This envelope crosses the date line. Coordinates appear below; the map is withheld to avoid a misleading worldwide rectangle.")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        if let travelDayBoundsDescription {
                            Text(travelDayBoundsDescription)
                                .font(.footnote)
                                .textSelection(.enabled)
                        }
                        fullDayStorageEstimate
                        Button("Check existing full-day tiles") {
                            Task { await inspectFullDayOverlap() }
                        }
                        .disabled(travelDayPreviewBounds == nil || selectedZooms.isEmpty || isChecking)
                        Text("Preview and estimate only. No full-day download or offline routing is enabled.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else {
                        Text("Prepare only the selected GPX route and its corridor.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section("Coverage area") {
                    if selectedPreparationMode == 0 {
                    Picker("Corridor width", selection: $bufferMeters) {
                        Text("500 m each side").tag(500.0)
                        Text("1.5 km each side").tag(1_500.0)
                        Text("3 km each side").tag(3_000.0)
                    }
                    .onChange(of: bufferMeters) { _, _ in
                        audit = nil
                        incrementalCorridorBytes = nil
                    }
                    }
                    ForEach(zoomOptions, id: \.self) { zoom in
                        Toggle("Map detail level \(zoom)", isOn: Binding(
                            get: { selectedZooms.contains(zoom) },
                            set: { enabled in
                                if enabled { selectedZooms.insert(zoom) }
                                else { selectedZooms.remove(zoom) }
                                audit = nil
                                incrementalCorridorBytes = nil
                            }))
                    }
                }
                Section("Retained map coverage") {
                    if selectedPreparationMode == 1 {
                        Text("Full-day checks inspect retained tiles within the geographic envelope. They do not prove continuous map coverage along the route.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if selectedPreparationMode == 0, let audit {
                        ProgressView(value: audit.coverage.fraction)
                        Text("\(audit.coverage.present) of \(audit.coverage.required) tiles available")
                        Text("\(audit.coverage.missing) tiles missing")
                        if let incrementalCorridorBytes {
                            Text("Additional raster storage: \((Double(incrementalCorridorBytes.minimum) / 1_000_000).formatted(.number.precision(.fractionLength(0))))–\((Double(incrementalCorridorBytes.maximum) / 1_000_000).formatted(.number.precision(.fractionLength(0)))) MB")
                                .font(.footnote)
                            if let retainedOfflineBytes,
                               offlineStorageBudgetGigabytes.isFinite,
                               offlineStorageBudgetGigabytes > 0,
                               Double(retainedOfflineBytes) + Double(incrementalCorridorBytes.maximum) > offlineStorageBudgetGigabytes * 1_000_000_000 {
                                Label("Existing maps plus missing corridor tiles exceed your storage allowance.", systemImage: "exclamationmark.triangle")
                                    .foregroundStyle(.orange).font(.footnote)
                            }
                        }
                        if audit.coverage.isComplete {
                            Label("All requested raster tiles are retained for this source and zoom selection", systemImage: "checkmark.circle")
                                .foregroundStyle(.green)
                        } else {
                            Label("Raster coverage incomplete for this source and zoom selection", systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.orange)
                        }
                        Text("This checks retained tile files only. It does not verify tile image integrity, offline routing, turn instructions, or whether the riding renderer uses this map source. Standard navigation remains active.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else if selectedPreparationMode == 0 {
                        Text("Run a coverage check to inspect retained tiles.")
                            .foregroundStyle(.secondary)
                    }
                    if let errorMessage {
                        Text(errorMessage).foregroundStyle(.red)
                    }
                    Button {
                        Task { await checkCoverage() }
                    } label: {
                        if isChecking { ProgressView() }
                        else { Text("Check coverage") }
                    }
                    .disabled(isChecking || selectedZooms.isEmpty || selectedPreparationMode != 0)
                }
                Section("Import authorized map tiles") {
                    Toggle("I have permission to retain these map tiles offline",
                           isOn: $packageRightsConfirmed)
                    Button("Import XYZ tile folder") { showPackagePicker = true }
                        .disabled(!packageRightsConfirmed || isChecking || useThunderforest || selectedPreparationMode != 0)
                    Text("Choose a folder of z/x/y.png tiles matching the current map style. Only tiles needed for this route are imported. The package must be authorized for offline use.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if let importMessage { Text(importMessage).font(.footnote) }
                }
                Section("Map preparation") {
                    Text("Automatic map downloading is not available yet. Public OpenStreetMap tiles must not be bulk-downloaded. Import only compatible tiles from a source whose license expressly allows offline retention.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Text("This screen does not enable Prepared Offline mode or change Standard navigation.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Prepare Offline Maps")
            .fileImporter(isPresented: $showPackagePicker,
                          allowedContentTypes: [.folder]) { result in
                switch result {
                case .success(let url): Task { await importFolder(url) }
                case .failure(let error): errorMessage = error.localizedDescription
                }
            }
            .task {
                retainedOfflineBytes = try? await PreparedOfflineTileStore.shared.retainedBytes()
                if let attributes = try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory()),
                   let free = attributes[.systemFreeSize] as? NSNumber {
                    availableDeviceBytes = free.int64Value
                }
            }
            .onChange(of: bufferMeters) { _, _ in audit = nil }
            .onChange(of: selectedPreparationMode) { _, _ in
                audit = nil
                travelDayBoundsDescription = nil
                travelDayPreviewBounds = nil
                fullDayRetainedTiles = nil
            }
            .onChange(of: selectedZooms) { _, _ in fullDayRetainedTiles = nil }
            .onChange(of: useThunderforest) { _, _ in fullDayRetainedTiles = nil }
            .onChange(of: travelDistanceKilometers) { _, _ in
                travelDayBoundsDescription = nil
                travelDayPreviewBounds = nil
                fullDayRetainedTiles = nil
            }
            .onChange(of: travelBufferKilometers) { _, _ in
                travelDayBoundsDescription = nil
                travelDayPreviewBounds = nil
                fullDayRetainedTiles = nil
            }
        }
    }

    @MainActor
    private func previewTravelDayBounds() {
        do {
            // Use the same validated recorded segments as corridor planning.
            // Do not invent a straight-line bridge across GPX track breaks.
            guard let recordedSegments = route.recordedTrackSegments else {
                travelDayPreviewBounds = nil
                fullDayRetainedTiles = nil
                travelDayBoundsDescription = "This route has no valid recorded GPX segments."
                return
            }
            let segments = recordedSegments.map { $0.map(\.coordinate) }
            let bounds = try OfflineTravelAreaPlanner.travelDayBounds(
                segments: segments,
                distanceMeters: travelDistanceKilometers * 1_000,
                bufferMeters: travelBufferKilometers * 1_000)
            travelDayPreviewBounds = bounds
            fullDayRetainedTiles = nil
            travelDayBoundsDescription = String(
                format: "Geographic envelope: S %.4f°, W %.4f°, N %.4f°, E %.4f°.",
                bounds.south, bounds.west, bounds.north, bounds.east)
        } catch {
            travelDayPreviewBounds = nil
            fullDayRetainedTiles = nil
            travelDayBoundsDescription = "Unable to preview area: \(error.localizedDescription)"
        }
    }

    @MainActor
    private func inspectFullDayOverlap() async {
        guard let bounds = travelDayPreviewBounds else { return }
        isChecking = true
        defer { isChecking = false }
        do {
            fullDayRetainedTiles = try await PreparedOfflineTileStore.shared.retainedTileCount(
                namespace: namespace, bounds: bounds, zoomLevels: selectedZooms)
            retainedOfflineBytes = try await PreparedOfflineTileStore.shared.retainedBytes()
            errorMessage = nil
        } catch {
            fullDayRetainedTiles = nil
            errorMessage = "Unable to inspect existing full-day tiles: \(error.localizedDescription)"
        }
    }

    @MainActor
    private func checkCoverage() async {
        isChecking = true
        errorMessage = nil
        audit = nil
        incrementalCorridorBytes = nil
        defer { isChecking = false }
        do {
            let required = try PreparedOfflineCorridorPlanner.requiredTiles(
                for: route, namespace: namespace,
                zoomLevels: selectedZooms.sorted(), bufferMeters: bufferMeters)
            audit = await PreparedOfflineTileStore.shared.audit(for: required)
            let estimate = await PreparedOfflineTileStore.shared.incrementalRasterEstimate(for: required)
            incrementalCorridorBytes = (estimate.minimumBytes, estimate.maximumBytes)
            retainedOfflineBytes = try? await PreparedOfflineTileStore.shared.retainedBytes()
        } catch {
            errorMessage = "Unable to calculate coverage for this route: \(error.localizedDescription)"
        }
    }

    @MainActor
    private func importFolder(_ url: URL) async {
        guard packageRightsConfirmed else { return }
        isChecking = true
        errorMessage = nil
        importMessage = nil
        defer { isChecking = false }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let required = try PreparedOfflineCorridorPlanner.requiredTiles(
                for: route, namespace: namespace,
                zoomLevels: selectedZooms.sorted(), bufferMeters: bufferMeters)
            let missing = await PreparedOfflineTileStore.shared.audit(for: required).missingKeys
            var imported = 0
            for key in missing {
                let file = url.appendingPathComponent("\(key.z)/\(key.x)/\(key.y).png")
                guard let data = try? Data(contentsOf: file),
                      data.count <= 2_000_000,
                      data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]),
                      let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                      image.width == 256, image.height == 256
                else { continue }
                try await PreparedOfflineTileStore.shared.store(data, for: key)
                imported += 1
            }
            audit = await PreparedOfflineTileStore.shared.audit(for: required)
            importMessage = "Imported \(imported) route tiles. \(audit?.coverage.missing ?? 0) still missing."
        } catch {
            errorMessage = "Tile import failed: \(error.localizedDescription)"
        }
    }


    @MainActor
    private func downloadThunderforest() async {
        guard useThunderforest, paidPlanConfirmed else { return }
        isChecking = true
        errorMessage = nil
        downloadProgress = "Preparing download…"
        defer { isChecking = false }
        do {
            let required = try PreparedOfflineCorridorPlanner.requiredTiles(
                for: route, namespace: ThunderforestOfflineDownloader.namespace,
                zoomLevels: selectedZooms.sorted(), bufferMeters: bufferMeters)
            try await ThunderforestOfflineDownloader.shared.download(
                required: required, apiKey: thunderforestKey,
                paidOfflinePlanConfirmed: paidPlanConfirmed) { done, total in
                    await MainActor.run { downloadProgress = "\(done) / \(total) tiles downloaded" }
                }
            audit = await PreparedOfflineTileStore.shared.audit(for: required)
            downloadProgress = "Download complete. \(audit?.coverage.missing ?? 0) tiles missing."
        } catch {
            errorMessage = "Download stopped: \(error.localizedDescription)"
        }
    }

}

 
/// Planning-only estimate for raster XYZ tiles; never a download authorization.
private enum OfflineRasterStorageEstimate {
    struct Result {
        let tileCount: Int64
        var minimumMegabytes: Double { Double(tileCount) * 15_000 / 1_000_000 }
        var maximumMegabytes: Double { Double(tileCount) * 60_000 / 1_000_000 }
    }

    static func estimate(bounds: OfflineMapBounds, zoomLevels: Set<Int>) -> Result {
        let west = bounds.west, east = bounds.east
        guard bounds.south.isFinite, bounds.north.isFinite,
              west.isFinite, east.isFinite,
              bounds.south >= -85.0511, bounds.north <= 85.0511,
              bounds.south <= bounds.north,
              zoomLevels.allSatisfy({ (0...22).contains($0) })
        else { return Result(tileCount: 0) }
        var total: Int64 = 0
        for zoom in zoomLevels {
            let n = Int64(1) << zoom
            let latitudeToY: (Double) -> Int64 = { latitude in
                let radians = latitude * .pi / 180
                let projected = (1 - log(tan(radians) + 1 / cos(radians)) / .pi) / 2
                return min(n - 1, max(0, Int64(floor(projected * Double(n)))))
            }
            let minY = latitudeToY(bounds.north)
            let maxY = latitudeToY(bounds.south)
            let widthDegrees = west <= east ? east - west : (180 - west) + (east + 180)
            let xCount: Int64
            if widthDegrees >= 360 {
                xCount = n
            } else {
                let start = Int64(floor((west + 180) / 360 * Double(n)))
                let end = Int64(floor((west + widthDegrees + 180) / 360 * Double(n)))
                xCount = min(n, max(1, end - start + 1))
            }
            let rows = maxY - minY + 1
            let (tiles, multipliedOverflow) = xCount.multipliedReportingOverflow(by: rows)
            if multipliedOverflow { return Result(tileCount: Int64.max) }
            let (sum, addedOverflow) = total.addingReportingOverflow(tiles)
            if addedOverflow { return Result(tileCount: Int64.max) }
            total = sum
        }
        return Result(tileCount: total)
    }
}
