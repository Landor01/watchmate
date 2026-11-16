import SwiftUI

struct WhatsNewView: View {
    struct Item: Identifiable {
        let id: String
        let systemImage: String
        let title: LocalizedStringResource
        let detail: LocalizedStringResource
    }

    // Release highlights. Give each feature a unique, stable ID when updating future releases.
    static let defaultItems: [Item] = [
        Item(
            id: "consistent-episode-details",
            systemImage: "list.bullet.rectangle",
            title: "Clearer, more consistent episode details",
            detail: "Episode details now use a consistent layout across My Shows and shared lists. Shared programmes also show synopses and streaming services for your selected region, with streaming links available from episode details."
        ),
        Item(
            id: "shared-list-progress-groups",
            systemImage: "checkmark.circle",
            title: "Shared lists, organised like My Shows",
            detail: "Shared lists now separate programmes with episodes to watch, Up to date programmes waiting for upcoming episodes, and Completed programmes. Each list uses its own watched progress and your Include Specials setting."
        ),
        Item(
            id: "shared-programme-removal",
            systemImage: "arrow.uturn.backward.circle",
            title: "Keep your shows when sharing changes",
            detail: "Remove a programme directly from its shared programme screen. When it leaves its last shared list, it returns to My Shows. Adding it back to the same list restores that list’s watched and skipped progress and notes."
        ),
        Item(
            id: "removed-show-cleanup",
            systemImage: "trash",
            title: "Clear out shows you no longer need",
            detail: "Removing your final copy from My Shows clears its local data. Retained shared history is only cleared after every participant has removed their final copy. Your Trakt viewing history is kept."
        )
    ]

    static let currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    static let currentVersionDisplay: String = {
        guard let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
              !build.isEmpty else { return currentVersion }
        return "\(currentVersion) (\(build))"
    }()

    @AppStorage("appTheme") private var themeValue = AppTheme.system.rawValue
    @Environment(\.colorScheme) private var colorScheme

    let version: String
    var items: [Item] = Self.defaultItems
    var navigationTitle: LocalizedStringResource = "What’s New"
    var introduction: LocalizedStringResource = "This update brings clearer programme details, better organised shared lists and improvements to managing your shows."
    var footerText: LocalizedStringResource = "Thanks for using WatchMate!"
    var dismissButtonTitle: LocalizedStringResource = "Continue"
    let onDismiss: () -> Void

    var body: some View {
        let theme = AppTheme(rawValue: themeValue) ?? .system
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    WhatsNewHeader(version: version, introduction: introduction)
                    VStack(alignment: .leading, spacing: 20) {
                        ForEach(items) { item in
                            WhatsNewFeatureRow(item: item)
                        }
                    }
                    Divider()
                    Text(footerText)
                        .foregroundStyle(Color.readableSecondary)
                }
                .frame(maxWidth: 600, alignment: .leading)
                .padding(24)
                .frame(maxWidth: .infinity)
            }
            .background(theme.backgroundColor(for: colorScheme))
            .navigationTitle(Text(navigationTitle))
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(action: onDismiss) {
                        Text(dismissButtonTitle)
                    }
                }
            }
        }
    }
}

private struct WhatsNewHeader: View {
    let version: String
    let introduction: LocalizedStringResource

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(introduction)
                .font(.subheadline)
                .foregroundStyle(Color.readableSecondary)
            Divider()
            Text("What’s New in \(version)")
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
        }
    }
}

private struct WhatsNewFeatureRow: View {
    let item: WhatsNewView.Item

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: item.systemImage)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.headline)
                Text(item.detail)
                    .font(.subheadline)
                    .foregroundStyle(Color.readableSecondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview("Current release") {
    WhatsNewView(version: WhatsNewView.currentVersionDisplay, onDismiss: {})
}

#Preview("Custom release") {
    WhatsNewView(
        version: "2.0",
        items: [
            .init(
                id: "example",
                systemImage: "sparkles",
                title: "Your feature title",
                detail: "Describe the new feature here."
            )
        ],
        introduction: "Customise this introduction for your next release.",
        footerText: "Enjoy the update!",
        dismissButtonTitle: "Done",
        onDismiss: {}
    )
}

#Preview("Large text") {
    WhatsNewView(version: WhatsNewView.currentVersionDisplay, onDismiss: {})
        .environment(\.dynamicTypeSize, .accessibility3)
}

#if DEBUG

#Preview("Release header") {
    PreviewHost { data in
        WhatsNewHeader(version: WhatsNewView.currentVersionDisplay, introduction: "Welcome to WatchMate").padding()
    }
}

#Preview("Feature row") {
    PreviewHost { data in
        if let item = WhatsNewView.defaultItems.first { WhatsNewFeatureRow(item: item).padding() }
    }
}
#endif
