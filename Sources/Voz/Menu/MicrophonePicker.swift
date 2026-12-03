import SwiftUI

struct MicrophonePicker: View {
    @Binding var selection: String
    @Binding var headphoneQuality: Bool
    @ViewState private var microphones = InputDevice.microphones()
    @ViewState private var defaultName = InputDevice.defaultName()

    var body: some View {
        ModelPicker(
            title: "Microphone",
            selection: $selection,
            options: MicrophoneOptions.make(microphones, defaultName: defaultName, selection: selection),
            tile: IconTile(.mic, Color(nsColor: .systemPink))
        ) {
            HStack(spacing: 8) {
                Icon(.headphones, size: 13)
                    .foregroundStyle(Theme.inkSecondary)
                    .frame(width: 14)
                VStack(alignment: .leading, spacing: 1) {
                    Text("High quality headphones").font(.ui(13)).foregroundStyle(Theme.ink)
                    Text("Keep this mic when headphones connect").font(.meta).foregroundStyle(Theme.inkTertiary)
                }
                Spacer(minLength: 0)
                Toggle("High quality headphones", isOn: $headphoneQuality).labelsHidden()
            }
            .padding(.horizontal, 8)
            .padding(.top, 6)
        }
        .task {
            while !Task.isCancelled {
                refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func refresh() {
        let latest = InputDevice.microphones()
        if latest != microphones { microphones = latest }
        let latestDefault = InputDevice.defaultName()
        if latestDefault != defaultName { defaultName = latestDefault }
    }
}

enum MicrophoneOptions {
    static let systemDefault = ""

    static func make(_ microphones: [Microphone], defaultName: String?, selection: String) -> [ModelOption] {
        let systemDefault = ModelOption(id: systemDefault, name: "System default", detail: defaultName ?? "No microphone")
        let connected = microphones.map { ModelOption(id: $0.uid, name: $0.name, detail: $0.kind) }
        let selectionIsUnplugged = selection != Self.systemDefault && !microphones.contains { $0.uid == selection }
        let unplugged = selectionIsUnplugged ? [ModelOption(id: selection, name: "Unplugged microphone", detail: "Not connected, using default")] : []
        return [systemDefault] + connected + unplugged
    }
}
