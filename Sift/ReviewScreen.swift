import Photos
import SwiftUI

struct ReviewScreen: View {
    @EnvironmentObject private var store: SwipeStore
    @Environment(\.dismiss) private var dismiss
    @State private var isDeleting = false

    private let columns = 3
    private let gap: CGFloat = 3

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                let side = max((geo.size.width - gap * CGFloat(columns - 1)) / CGFloat(columns), 1)
                ScrollView {
                    Text("Tap anything you want to keep.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 12)
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.fixed(side), spacing: gap), count: columns),
                        spacing: gap
                    ) {
                        ForEach(store.pendingDelete, id: \.localIdentifier) { asset in
                            Button {
                                withAnimation { store.rescue(asset) }
                            } label: {
                                PhotoImage(asset: asset, size: CGSize(width: side, height: side), fill: true)
                                    .overlay(alignment: .bottomTrailing) {
                                        if let text = asset.durationText {
                                            Text(text)
                                                .font(.caption2.weight(.semibold))
                                                .monospacedDigit()
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 3)
                                                .background(.black.opacity(0.6), in: Capsule())
                                                .padding(5)
                                        }
                                    }
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(asset.mediaType == .video ? "Keep this video" : "Keep this photo")
                        }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) { deleteButton }
            .navigationTitle("To delete")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .alert("Something went wrong", isPresented: errorShown) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(store.errorMessage ?? "")
            }
            .onChange(of: store.pendingDelete.isEmpty) { _, isEmpty in
                if isEmpty { dismiss() }
            }
        }
    }

    private var errorShown: Binding<Bool> {
        Binding(
            get: { store.errorMessage != nil },
            set: { if !$0 { store.errorMessage = nil } }
        )
    }

    private var deleteButton: some View {
        let count = store.pendingDelete.count
        return Button {
            Task {
                isDeleting = true
                _ = await store.deletePile()
                isDeleting = false
            }
        } label: {
            Text(count == 1 ? "Delete 1 item" : "Delete \(count) items")
                .font(.headline)
                .foregroundStyle(.black)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(Color.deleteRed, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .disabled(isDeleting || count == 0)
        .padding(16)
        .background(.bar)
    }
}
