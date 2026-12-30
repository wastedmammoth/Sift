import SwiftUI

@main
struct SiftApp: App {
    @StateObject private var store = SwipeStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
                .tint(.white)
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var store: SwipeStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    var body: some View {
        Group {
            switch store.access {
            case .full:
                DeckScreen()
            case .notAsked:
                accessMessage(
                    title: "Sort your photos and videos by swiping",
                    detail: "Left to delete, right to keep, up to add to an album. Choose Allow Full Access when iOS asks. Nothing is ever sent anywhere by this app.",
                    button: "Continue"
                ) {
                    Task { await store.requestAccess() }
                }
            case .needsSettings:
                accessMessage(
                    title: "Full photo access is off",
                    detail: "In Settings, open Photos and choose Full Access. Limited access doesn't let apps see your albums.",
                    button: "Open Settings"
                ) {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        openURL(url)
                    }
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { store.didEnterBackground() }
            if phase == .active { store.didBecomeActive() }
        }
    }

    private func accessMessage(
        title: String,
        detail: String,
        button: String,
        action: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Spacer()
            Text(title)
                .font(.largeTitle.bold())
            Text(detail)
                .font(.body)
                .foregroundStyle(.secondary)
            Button(action: action) {
                Text(button)
                    .font(.headline)
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 14))
            }
            .padding(.top, 8)
        }
        .padding(24)
    }
}
