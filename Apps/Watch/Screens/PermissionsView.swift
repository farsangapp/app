import FarsangUI
import SwiftUI

/// Explains why Farsang needs Health and location access before the system asks for them.
struct PermissionsView: View {
    let request: () async -> Void

    @State private var isRequesting = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.medium) {
                Image(systemName: "heart.text.square.fill")
                    .font(.title2)
                    .foregroundStyle(Palette.red.color)
                Text("Record your runs")
                    .font(.headline)
                Text("Farsang saves each run to Health with your heart rate, distance, energy and route.")
                    .font(.footnote)
                Text("It uses your location during a run to measure distance and pace and to draw the route.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button("Continue") {
                    isRequesting = true
                    Task {
                        await request()
                        isRequesting = false
                    }
                }
                .disabled(isRequesting)
            }
        }
    }
}

/// Shown when Health may not save workouts. HealthKit never asks twice, so the user has to allow it in Settings.
struct HealthDeniedView: View {
    let checkAgain: () async -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.medium) {
                Image(systemName: "heart.slash.fill")
                    .font(.title2)
                    .foregroundStyle(Palette.red.color)
                Text("Health access is off")
                    .font(.headline)
                Text("Farsang can't save runs without permission to save workouts to Health.")
                    .font(.footnote)
                Text("Allow it in the Settings app on your watch, under Health, then come back.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button("Check again") {
                    Task { await checkAgain() }
                }
            }
        }
    }
}

#Preview("Permissions") {
    PermissionsView {}
}

#Preview("Health denied") {
    HealthDeniedView {}
}
