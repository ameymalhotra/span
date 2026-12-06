import SwiftUI

struct FocusNoiseButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: Theme.Space.xs) {
            Picker("Background sound", selection: Binding(
                get: { model.focusNoise },
                set: { model.setFocusNoise($0) }
            )) {
                ForEach(FocusNoise.allCases) { noise in
                    Text(noise.title).tag(noise)
                }
            }
            .labelsHidden()
            .fixedSize()
            .accessibilityIdentifier("focus.noise")

            Button(action: model.toggleFocusNoise) {
                Label("\(model.focusNoise.title): \(model.isFocusNoiseEnabled ? "On" : "Off")",
                      systemImage: model.isFocusNoiseEnabled ? "speaker.wave.2" : "speaker.slash")
            }
            .accessibilityIdentifier("focus.noiseToggle")
            .help("Turn background noise \(model.isFocusNoiseEnabled ? "off" : "on"). Volume follows system volume.")
            if let error = model.focusNoiseError {
                Text(error)
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
