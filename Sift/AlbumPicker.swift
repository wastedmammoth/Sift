import SwiftUI

struct AlbumPicker: View {
    let onPick: (Album) -> Void

    @EnvironmentObject private var store: SwipeStore
    @Environment(\.dismiss) private var dismiss

    @State private var recent: [Album] = []
    @State private var others: [Album] = []
    @State private var search = ""
    @State private var namingAlbum = false
    @State private var newName = ""
    @State private var createFailed = false

    var body: some View {
        NavigationStack {
            List {
                Button("New album", systemImage: "plus") {
                    newName = ""
                    namingAlbum = true
                }
                section("Recent", matching(recent))
                section("Albums", matching(others))
            }
            .searchable(text: $search, prompt: "Find an album")
            .navigationTitle("Add to album")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .alert("New album", isPresented: $namingAlbum) {
                TextField("Name", text: $newName)
                Button("Cancel", role: .cancel) {}
                Button("Create") { create() }
            }
            .alert("Couldn't create the album", isPresented: $createFailed) {
                Button("OK", role: .cancel) {}
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear(perform: load)
    }

    @ViewBuilder
    private func section(_ title: String, _ albums: [Album]) -> some View {
        if !albums.isEmpty {
            Section(title) {
                ForEach(albums) { album in
                    Button {
                        dismiss()
                        onPick(album)
                    } label: {
                        HStack {
                            Text(album.title)
                            Spacer()
                            if let count = album.count {
                                Text("\(count)")
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }
                    }
                }
            }
        }
    }

    private func matching(_ albums: [Album]) -> [Album] {
        guard !search.isEmpty else { return albums }
        return albums.filter { $0.title.localizedCaseInsensitiveContains(search) }
    }

    private func load() {
        let result = store.albums()
        recent = result.recent
        others = result.others
    }

    private func create() {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let existing = Set((recent + others).map(\.id))
        Task {
            do {
                try await PhotoLibrary.createAlbum(named: name)
                load()
                // Put the photo straight into the album that was just made.
                if let created = (recent + others).first(where: { !existing.contains($0.id) && $0.title == name }) {
                    dismiss()
                    onPick(created)
                }
            } catch {
                createFailed = true
            }
        }
    }
}
