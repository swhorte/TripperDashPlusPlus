//
//  RoutePreferencesView.swift
//  TripperDashPP
//
//  feat/route-waypoints — extracted from RoutePreviewSheet when the
//  under-map alternatives menu was retired in favour of in-map
//  picking. The preferences (avoid highways / tolls) are still reached
//  from the planning toolbar's sliders button.
//

import SwiftUI

struct RoutePreferencesView: View {
    @Environment(NavigationStore.self) private var store
    @AppStorage("offline.storageBudgetGigabytes") private var offlineStorageBudgetGigabytes = 5.0

    var body: some View {
        Form {
            Section("Offline map storage") {
                HStack {
                    Text("Storage allowance")
                    Spacer()
                    TextField("GB", value: $offlineStorageBudgetGigabytes, format: .number)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 85)
                    Text("GB")
                }
                if !offlineStorageBudgetGigabytes.isFinite || offlineStorageBudgetGigabytes <= 0 {
                    Text("Enter a positive storage allowance.")
                        .foregroundStyle(.red)
                }
                Text("Your preferred allowance for offline map packages. Preparation estimates below this amount won't trigger storage-size warnings. Actual downloads must still check available device space.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Route preferences") {
                Toggle("Avoid highways", isOn: Binding(
                    get: { store.settings.avoidHighways },
                    set: { store.setAvoidHighways($0) }
                ))
                Toggle("Avoid tolls", isOn: Binding(
                    get: { store.settings.avoidTolls },
                    set: { store.setAvoidTolls($0) }
                ))
                Text("Apple's MKDirections returns the best matches Apple Maps would for a car. Czech Republic toll preference applies to D-roads where stamped vignettes are required. Changing a preference recalculates every leg of the planned route.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Preferences")
        .navigationBarTitleDisplayMode(.inline)
    }
}
