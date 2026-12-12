//
// PreparedOfflineMapsView.swift
// Opt-in route preparation inspector. Never downloads OSM tiles or changes
// navigation mode. The caller presents this sheet for a selected SavedRoute.
//
import SwiftUI

struct PreparedOfflineMapsView: View {
    let route: SavedRoute
    @State private var bufferMeters: Double = 1_500
    @State private var selectedZooms: Set<Int> = [13, 15, 16]
    @State private var audit: PreparedTileAudit?
    @State private var isChecking = false
    @State private var errorMessage: String?

    // The renderer currently consumes the OSM Carto tile namespace.
    // This is a coverage inspection, NOT permission to bulk-download OSM.
    private let namespace = "osm"
    private let zoomOptions = [13, 15, 16]

    var body: some View {
        NavigationStack {
            Form {
                Section("Route") {
                    Text(route.name).font(.headline)
                    Text("Check which map tiles are retained on this device.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Section("Coverage area") {
                    Picker("Corridor width", selection: $bufferMeters) {
                        Text("500 m each side").tag(500.0)
                        Text("1.5 km each side").tag(1_500.0)
                        Text("3 km each side").tag(3_000.0)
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
                    if let audit {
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
                    } else {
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
                    .disabled(isChecking || selectedZooms.isEmpty)
                }
                Section("Map preparation") {
                    Text("Automatic map downloading is not available yet. The public OpenStreetMap tile server does not permit bulk offline downloads. A licensed provider or authorized offline package must be configured first.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Text("This screen does not enable Prepared Offline mode or change Standard navigation.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Prepare Offline Maps")
            .onChange(of: bufferMeters) { _, _ in audit = nil }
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
}
