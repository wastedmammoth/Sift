import Photos
import SwiftUI

extension Color {
    static let keepGreen = Color(red: 0.36, green: 0.80, blue: 0.52)
    static let deleteRed = Color(red: 0.96, green: 0.36, blue: 0.33)
    static let albumBlue = Color(red: 0.42, green: 0.66, blue: 0.98)
}

private enum Swipe {
    case left, right, up

    var label: String {
        switch self {
        case .left: return "Delete"
        case .right: return "Keep"
        case .up: return "Album"
        }
    }

    var color: Color {
        switch self {
        case .left: return .deleteRed
        case .right: return .keepGreen
        case .up: return .albumBlue
        }
    }
}

struct DeckScreen: View {
    @EnvironmentObject private var store: SwipeStore

    @State private var offset: CGSize = .zero
    @State private var isBusy = false
    @GestureState private var isDragging = false

    @State private var albumAsset: AssetBox?
    @State private var showReview = false
    @State private var showSources = false
    @State private var confirmStartOver = false

    /// How far a card must travel (points) before letting go counts as a swipe.
    private let threshold: CGFloat = 110

    var body: some View {
        VStack(spacing: 16) {
            header
            cardArea
            controls
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .background(Color.black.ignoresSafeArea())
        .sensoryFeedback(.impact(weight: .light), trigger: store.history.count)
        .sheet(item: $albumAsset) { box in
            AlbumPicker { album in
                Task { await addToAlbum(box.asset, album) }
            }
        }
        .sheet(isPresented: $showReview) {
            ReviewScreen()
        }
        .sheet(isPresented: $showSources) {
            SourcePicker()
        }
        .alert("Something went wrong", isPresented: errorShown) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.errorMessage ?? "")
        }
        .confirmationDialog(
            "Show everything again?",
            isPresented: $confirmStartOver,
            titleVisibility: .visible
        ) {
            Button("Start over") { store.startOver() }
        } message: {
            Text("Anything you already kept comes back into the deck. Albums and your delete pile stay as they are.")
        }
    }

    /// Hidden while a sheet is open, because the sheet shows its own.
    private var errorShown: Binding<Bool> {
        Binding(
            get: { store.errorMessage != nil && !showReview && !showSources && albumAsset == nil },
            set: { if !$0 { store.errorMessage = nil } }
        )
    }

    // MARK: Header

    private var header: some View {
        HStack {
            optionsMenu
            Spacer(minLength: 8)
            sortMenu
            Button {
                showReview = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "trash")
                    Text("\(store.pendingDelete.count)")
                        .monospacedDigit()
                }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(Color(white: 0.14), in: Capsule())
            }
            .disabled(store.pendingDelete.isEmpty)
            .accessibilityLabel("Review \(store.pendingDelete.count) items to delete")
        }
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort", selection: Binding(get: { store.order }, set: { store.setOrder($0) })) {
                ForEach(DeckOrder.allCases) { Text($0.rawValue).tag($0) }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.up.arrow.down")
                Text(store.order.shortName)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(Color(white: 0.14), in: Capsule())
        }
        .accessibilityLabel("Sort, \(store.order.rawValue)")
    }

    private var countText: String {
        if store.isLoading { return "Loading" }
        if let source = store.source { return "\(source), \(store.deck.count)" }
        return "\(store.deck.count) left"
    }

    private var optionsMenu: some View {
        Menu {
            Button("Choose a source", systemImage: "square.and.arrow.down") {
                showSources = true
            }
            if store.source != nil {
                Button("Show every source", systemImage: "xmark") {
                    store.setSource(nil)
                }
            }
            Picker("Show", selection: Binding(get: { store.filter }, set: { store.setFilter($0) })) {
                ForEach(DeckFilter.allCases) { Text($0.rawValue).tag($0) }
            }
            Divider()
            Button("Start over", systemImage: "arrow.counterclockwise") {
                confirmStartOver = true
            }
        } label: {
            HStack(spacing: 6) {
                Text(countText)
                    .monospacedDigit()
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.bold))
            }
            .font(.subheadline.weight(.semibold))
            .frame(minHeight: 44)
        }
    }

    // MARK: Cards

    private var cardArea: some View {
        GeometryReader { geo in
            ZStack {
                if store.isLoading {
                    ProgressView()
                } else if store.deck.isEmpty {
                    emptyState
                } else {
                    // Bottom card first, so the top card is drawn last.
                    ForEach(store.deck.suffix(2), id: \.localIdentifier) { asset in
                        card(asset, size: geo.size)
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private func card(_ asset: PHAsset, size: CGSize) -> some View {
        let isTop = asset.localIdentifier == store.deck.last?.localIdentifier
        let tilt = isTop ? Double(offset.width / 22) : 0
        return PhotoImage(asset: asset, size: size)
            .overlay {
                if isTop && asset.mediaType == .video {
                    VideoOverlay(asset: asset, isCovered: albumAsset != nil || showReview || showSources)
                }
            }
            .overlay(alignment: .bottomLeading) { dateLabel(asset).allowsHitTesting(false) }
            .overlay(alignment: .bottomTrailing) { durationLabel(asset).allowsHitTesting(false) }
            .overlay { if isTop { stamp } }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .scaleEffect(isTop ? 1 : 0.95)
            .opacity(isTop ? 1 : 0.55)
            .rotationEffect(.degrees(tilt), anchor: .bottom)
            .offset(isTop ? offset : .zero)
            .gesture(drag(asset, size: size), including: isTop ? .all : .none)
            .onChange(of: isDragging) { _, dragging in
                // iOS can cancel a drag without ending it. Don't leave the card stranded.
                if isTop && !dragging && !isBusy && offset != .zero { springBack() }
            }
            .accessibilityHidden(!isTop)
    }

    @ViewBuilder
    private func dateLabel(_ asset: PHAsset) -> some View {
        if let date = asset.creationDate {
            Text(date, format: .dateTime.day().month().year())
                .font(.footnote.weight(.medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.black.opacity(0.55), in: Capsule())
                .padding(14)
        }
    }

    @ViewBuilder
    private func durationLabel(_ asset: PHAsset) -> some View {
        if let text = asset.durationText {
            Label(text, systemImage: "video.fill")
                .font(.footnote.weight(.medium))
                .monospacedDigit()
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.black.opacity(0.55), in: Capsule())
                .padding(14)
        }
    }

    @ViewBuilder
    private var stamp: some View {
        if let swipe = direction(of: offset) {
            let distance = max(abs(offset.width), abs(offset.height))
            let strength = Double(min(distance / threshold, 1))
            ZStack {
                swipe.color.opacity(0.28 * strength)
                Text(swipe.label)
                    .font(.system(size: 40, weight: .heavy))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 10)
                    .background(swipe.color, in: Capsule())
                    .opacity(strength)
            }
            .allowsHitTesting(false)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Text(store.source.map { "\($0) is done" } ?? "Nothing left to sort")
                .font(.title2.bold())
            Text(store.pendingDelete.isEmpty
                 ? "New photos and videos will show up here next time you open the app."
                 : "Your delete pile is waiting for a final look.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if store.source != nil {
                Button("Choose another source") { showSources = true }
                    .buttonStyle(.bordered)
                    .padding(.top, 8)
            }
            if !store.pendingDelete.isEmpty {
                Button("Review \(store.pendingDelete.count) to delete") { showReview = true }
                    .buttonStyle(.bordered)
                    .padding(.top, 8)
            }
        }
        .padding(24)
    }

    // MARK: Swiping

    private func direction(of value: CGSize) -> Swipe? {
        if abs(value.width) >= abs(value.height) {
            if value.width == 0 { return nil }
            return value.width > 0 ? .right : .left
        }
        return value.height < 0 ? .up : nil
    }

    private func drag(_ asset: PHAsset, size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 8)
            .updating($isDragging) { _, state, _ in state = true }
            .onChanged { value in
                if !isBusy { offset = value.translation }
            }
            .onEnded { value in
                guard !isBusy else { return }
                let travelled = max(abs(value.translation.width), abs(value.translation.height))
                let flick = max(abs(value.predictedEndTranslation.width), abs(value.predictedEndTranslation.height))
                let farEnough = travelled > threshold || (travelled > 40 && flick > threshold * 2.5)
                guard farEnough, let swipe = direction(of: value.translation) else {
                    springBack()
                    return
                }
                perform(swipe, on: asset)
            }
    }

    private func perform(_ swipe: Swipe, on asset: PHAsset) {
        guard !isBusy else { return }
        switch swipe {
        case .up:
            springBack()
            albumAsset = AssetBox(asset: asset)
        case .left:
            guard asset.canPerform(.delete) else {
                springBack()
                store.markForDeletion(asset) // shows the reason
                return
            }
            isBusy = true
            Task { await flyOff(.left) { store.markForDeletion(asset) } }
        case .right:
            isBusy = true
            Task { await flyOff(.right) { store.keep(asset) } }
        }
    }

    private func addToAlbum(_ asset: PHAsset, _ album: Album) async {
        guard !isBusy else { return }
        isBusy = true
        let added = await store.add(asset, to: album)
        isBusy = false
        if added {
            await flyOff(.up) { store.finishAlbum(asset) }
        }
    }

    private func flyOff(_ swipe: Swipe, then commit: () -> Void) async {
        isBusy = true
        withAnimation(.easeIn(duration: 0.2)) {
            switch swipe {
            case .left: offset = CGSize(width: -700, height: offset.height)
            case .right: offset = CGSize(width: 700, height: offset.height)
            case .up: offset = CGSize(width: 0, height: -1100)
            }
        }
        try? await Task.sleep(for: .milliseconds(200))
        commit()
        offset = .zero
        isBusy = false
    }

    private func springBack() {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) { offset = .zero }
    }

    // MARK: Buttons

    private var controls: some View {
        HStack(spacing: 14) {
            control("Undo", icon: "arrow.uturn.backward", color: .white, enabled: !store.history.isEmpty) {
                guard !isBusy else { return }
                isBusy = true
                Task {
                    await store.undo()
                    isBusy = false
                }
            }
            control("Delete", icon: "trash", color: .deleteRed, enabled: hasCard) { tap(.left) }
            control("Album", icon: "rectangle.stack.badge.plus", color: .albumBlue, enabled: hasCard) { tap(.up) }
            control("Keep", icon: "checkmark", color: .keepGreen, enabled: hasCard) { tap(.right) }
        }
    }

    private var hasCard: Bool {
        !store.isLoading && !store.deck.isEmpty
    }

    private func tap(_ swipe: Swipe) {
        guard let asset = store.deck.last else { return }
        perform(swipe, on: asset)
    }

    private func control(
        _ title: String,
        icon: String,
        color: Color,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.title3.weight(.semibold))
                    .frame(height: 24)
                Text(title)
                    .font(.caption.weight(.medium))
            }
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(Color(white: 0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
    }
}

struct AssetBox: Identifiable {
    let asset: PHAsset
    var id: String { asset.localIdentifier }
}
