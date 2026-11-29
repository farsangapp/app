import FarsangCore
import FarsangUI
import SwiftUI

/// The last recorder failure, in words, for any screen the controller can be on.
struct RecorderErrorText: View {
    let error: WorkoutRecorderError

    var body: some View {
        Text(Self.message(for: error))
            .font(.footnote)
            .foregroundStyle(Palette.red.color)
    }

    static func message(for error: WorkoutRecorderError) -> String {
        switch error {
        case .healthDataUnavailable: "Health isn't available on this watch."
        case .notAuthorized: "Farsang may not save workouts to Health."
        case .sessionFailed(let reason): "The workout stopped: \(reason)"
        case .saveFailed(let reason): "The run couldn't be saved: \(reason)"
        }
    }
}
