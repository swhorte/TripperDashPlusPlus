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
    @State private var selectedPreparationMode = 0
    @State private var travelDayBoundsDescription: String?
    @State private var travelDayPreviewBounds: OfflineMapBounds?
    @State private var selectedZooms: Set<Int> = [13, 15, 16]
    @State private var audit: PreparedTileAudit?
    @State private var isChecking = false
    @State private var errorMessage: String?
    @State private var showPackagePicker = false
    @State private var packageRightsConfirmed = false
    @State private var importMessage: String?
    @State private var useThunderforest = false
    @State private var thunderforestKey = ""
    @State private var paidPlanConfirmed = false
    @State private var downloadProgress = ""

    // The renderer currently consumes the OSM Carto tile namespace.
    // This is a coverage inspection, NOT permission to bulk-download OSM.
    private var namespace: String { useThunderforest ? ThunderforestOfflineDownloader.namespace : "osm" }
    private let zoomOptions = [13, 15, 16]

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
                        .onChange(of: useThunderforest) { _, _ in audit = nil }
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
                        Text("Thunderforest Outdoors tiles are retained separately from Standard OSM maps. This option does not switch the riding renderer yet.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section("Preparation area") {
                    Picker("Preparation mode", selection: $selectedPreparationMode) {
                        Text("Route corridor").tag(0)
                        Text("Full travel day").tag(1)
                    }
                    .pickerStyle(.segmented)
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
                           !travelBufferKilometers.isFinite || travelBufferKilometers <= 0 {
                            Text("Enter positive distances for both fields.")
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
                        Text("Geographic preview only. Map downloads, storage estimates and offline routing coverage are not yet available for full-day mode.")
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
                    }
                    ForEach(zoomOptions, id: \.self) { zoom in
                        Toggle("Map detail level \(zoom)", isOn: Binding(
                            get: { selectedZooms.contains(zoom) },
                            set: { enabled in
                                if enabled { selectedZooms.insert(zoom) }
                                else { selectedZooms.remove(zoom) }
                                audit = nil
                            }))
                    }
                }
                Section("Retained map coverage") {
                    if selectedPreparationMode == 1 {
                        Text("Full-day coverage checks will become available when the provider-independent area planner is connected.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if selectedPreparationMode == 0, let audit {
                        ProgressView(value: audit.coverage.fraction)
                        Text("\(audit.coverage.present) of \(audit.coverage.required) tiles available")
                        Text("\(audit.coverage.missing) tiles missing")
                        if audit.coverage.isComplete {
                            Label("All requested tiles are retained", systemImage: "checkmark.circle")
                                .foregroundStyle(.green)
                        } else {
                            Text("Not ready for guaranteed offline map display.")
                                .foregroundStyle(.secondary)
                        }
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
            .onChange(of: bufferMeters) { _, _ in audit = nil }
            .onChange(of: selectedPreparationMode) { _, _ in
                audit = nil
                travelDayBoundsDescription = nil
                travelDayPreviewBounds = nil
            }
            .onChange(of: travelDistanceKilometers) { _, _ in
                travelDayBoundsDescription = nil
                travelDayPreviewBounds = nil
            }
            .onChange(of: travelBufferKilometers) { _, _ in
                travelDayBoundsDescription = nil
                travelDayPreviewBounds = nil
            }
        }
    }

    @MainActor
    private func previewTravelDayBounds() {
        do {
            let coordinates = route.points.map(\.coordinate)
            let segments: [[CLLocationCoordinate2D]]
            if let starts = route.trackSegmentStarts, !starts.isEmpty {
                guard starts.first == 0,
                      starts.allSatisfy({ $0 >= 0 && $0 < coordinates.count }),
                      zip(starts, starts.dropFirst()).allSatisfy({ $0.0 < $0.1 })
                else {
                    travelDayBoundsDescription = "Invalid GPX track segment boundaries."
                    return
                }
                let ends = Array(starts.dropFirst()) + [coordinates.count]
                segments = zip(starts, ends).map { Array(coordinates[$0.0..<$0.1]) }
            } else {
                segments = [coordinates]
            }
            let bounds = try OfflineTravelAreaPlanner.travelDayBounds(
                segments: segments,
                distanceMeters: travelDistanceKilometers * 1_000,
                bufferMeters: travelBufferKilometers * 1_000)
            travelDayPreviewBounds = bounds
            travelDayBoundsDescription = String(
                format: "Geographic envelope: S %.4f°, W %.4f°, N %.4f°, E %.4f°.",
                bounds.south, bounds.west, bounds.north, bounds.east)
        } catch {
            travelDayBoundsDescription = "Unable to preview area: \(error.localizedDescription)"
        }
    }

    @MainActor
    private func checkCoverage() async {
        isChecking = true
        errorMessage = nil
        audit = nil
        defer { isChecking = false }
        do {
            audit = try await PreparedOfflineCorridorPlanner.audit(
                for: route, namespace: namespace,
                zoomLevels: selectedZooms.sorted(), bufferMeters: bufferMeters)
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
