import SwiftUI

@main
struct TScribeApp: App {
    var body: some Scene {
        MenuBarExtra {
            Meny()
        } label: {
            // Vilar: SF-symbolen waveform som mallbild (7.1). Röd prick och timglas kommer i steg 4 och 14.
            Image(systemName: "waveform")
        }
        .menuBarExtraStyle(.menu)
    }
}
