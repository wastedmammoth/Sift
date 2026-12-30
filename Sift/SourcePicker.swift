import SwiftUI

struct SourcePicker: View {
    @EnvironmentObject private var store: SwipeStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let progress = store.scanProgress {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Checking where everything came from")
                            .font(.headline)
                        ProgressView(value: progress)
                        Text("The first time can take a while with a big library. After that only new items are checked.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(24)
                } else {
                    list
                }
            }
            .navigationTitle("Saved from")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear { store.scanSources() }
    }

    private var list: some View {
        List {
            Section {
                row("Every source", count: nil, isSelected: store.source == nil) {
                    store.setSource(nil)
                }
            }
            Section {
                ForEach(store.sources) { group in
                    row(group.name, count: group.count, isSelected: store.source == group.name) {
                        store.setSource(group.name)
                    }
                }
            } header: {
                Text("Left to sort")
            } footer: {
                if store.sourcesAreAlbums {
                    Text("iOS didn't share which app these came from, so they're grouped by album instead.")
                }
            }
        }
    }

    private func row(
        _ title: String,
        count: Int?,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            action()
            dismiss()
        } label: {
            HStack {
                Text(title)
                Spacer()
                if let count {
                    Text("\(count)")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                if isSelected { Image(systemName: "checkmark") }
            }
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
