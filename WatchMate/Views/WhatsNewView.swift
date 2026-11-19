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
            id: "clearer-list-selection",
            systemImage: "list.bullet.rectangle",
            title: "Keep your place",
            detail: "Selected rows now have a full-row highlight in My Shows, Shared Shows, Up Next and Coming Soon. In portrait, the highlight stays when you return from details, so it’s easy to see where you left off."
        ),
        Item(
            id: "adaptive-programme-layouts",
            systemImage: "rectangle.split.2x1",
            title: "More room for your shows",
            detail: "My Shows and shared list contents display programmes alongside their details in landscape on iPad and an open iPhone Duo, starting with the first programme. Portrait and closed Duo layouts stay in a single column, with clearer row arrows and section headings."
        ),
        Item(
            id: "pinned-viewing-summaries",
            systemImage: "pin",
            title: "Useful details stay in view",
            detail: "The Up Next summary stays at the top as you scroll. Shared list information stays above programme details in two-column layouts, and Coming Soon shows a floating date when the calendar scrolls out of view."
        ),
        Item(
            id: "delete-or-leave-shared-lists",
            systemImage: "person.2.slash",
            title: "Delete or leave shared lists",
            detail: "Swipe to delete a list you own or leave one shared with you. Deleting removes the list and its shared history for everyone; leaving keeps it for the other participants. Both ask for confirmation and keep everyone’s personal Trakt history."
        ),
        Item(
            id: "separate-shared-list-toolbar-actions",
            systemImage: "person.badge.plus",
            title: "Simpler shared list controls",
            detail: "Separate Add programme and Manage people buttons make it easier to choose what to watch and who to watch with."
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
    var introduction: LocalizedStringResource = "Keep your place with clearer selection highlights, layouts that adapt to your screen, and viewing summaries that stay in sight. Shared lists are easier to manage too."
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
