import SwiftUI

struct SnippetsPage: View {
    @ObservedObject var model: VocabularyModel
    @ObservedObject var settings: AppSettings
    let back: () -> Void
    @ViewState private var draft = ""
    @FocusState private var draftFocused: Bool

    private var canAdd: Bool { !Snippet.parse(draft).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PageBar(title: "Snippets", back: back)
            PanelGroup {
                PanelRow(title: "Expand snippets", detail: "Say a phrase and Voz types the text") {
                    Toggle("Expand snippets", isOn: $settings.snippetsEnabled).labelsHidden()
                }
            }
            if settings.snippetsEnabled {
                PageNote(text: "Type my email → you@example.com. Separate phrases with commas, and write \\n for a new line.")
                field
                CappedScrollView(maxHeight: 320) { chips }
            }
        }
        .animation(Theme.Motion.section, value: settings.snippetsEnabled)
        .animation(Theme.Motion.section, value: model.snapshot)
    }

    private var field: some View {
        HStack(spacing: 8) {
            Icon(.textQuote).foregroundStyle(Theme.inkTertiary)
            TextField("my email → you@example.com", text: $draft)
                .textFieldStyle(.plain)
                .font(.ui(13))
                .foregroundStyle(Theme.ink)
                .focused($draftFocused)
                .onSubmit(add)
            if canAdd {
                Button("Add", action: add)
                    .buttonStyle(.pill(.accent, .small))
                    .help("Add snippet (Return)")
                    .padding(.trailing, -8)
                    .popIn(from: 0.9)
            }
        }
        .fieldBackground()
        .animation(Theme.Motion.hover, value: canAdd)
        .onAppear { draftFocused = true }
    }

    @ViewBuilder
    private var chips: some View {
        if model.snapshot.snippets.isEmpty {
            Text("No snippets yet")
                .font(.ui(13))
                .foregroundStyle(Theme.inkTertiary)
                .frame(maxWidth: .infinity, minHeight: 56)
        } else {
            FlowLayout(spacing: 6) {
                ForEach(model.snapshot.snippets) { snippet in
                    WordChip(heard: [snippet.phrase], word: snippet.text.replacingOccurrences(of: "\n", with: " ⏎ ")) { model.remove(snippet) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func add() {
        guard canAdd else { return }
        model.addSnippets(draft)
        draft = ""
    }
}
