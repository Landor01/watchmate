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
        Item(id: "manual-release-schedules", systemImage: "calendar.badge.plus",
             title: "Add your own release dates",
             detail: "In Coming Soon, tap + to add a show or movie. Search for a title or add a placeholder for a new show, missing season or movie. Plan daily, weekly or fortnightly episodes, or a whole season arriving on one day."),
        Item(id: "placeholder-trakt-review", systemImage: "magnifyingglass",
             title: "Find the match when it arrives",
             detail: "Open Review placeholders from the Placeholders section in My Shows or a shared list, or from the calendar-and-clock button in Coming Soon. Review all personal and shared schedules and choose Check all on Trakt. Enable Check Trakt automatically for daily checks while the app is active. Review possible matches yourself; your dates stay in place until you choose Use Trakt date."),
        Item(id: "manual-shared-progress", systemImage: "person.2",
             title: "Track placeholders together",
             detail: "Move placeholders from My Shows to a shared list with their schedule and progress intact. They return to My Shows when removed from their last shared list. Copy watched progress to Trakt once the episodes have matches."),
        Item(id: "show-and-movie-search", systemImage: "magnifyingglass",
             title: "Search shows and movies",
             detail: "Tap + in My Shows to start typing. Choose TV shows or Movies above the search field, browse results below, or choose Add placeholder to enter your own release dates."),
        Item(id: "settings-tab-and-help", systemImage: "gearshape",
             title: "Settings has its own tab",
             detail: "Find Settings after Shared Shows, with your profile photo or a cog as its icon. Coming Soon keeps its view and calendar actions at the top. Explanations of dates, availability and progress are together in Help.")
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
    var introduction: LocalizedStringResource = "Your calendar can now include the shows, seasons and movies you hear about before their dates reach Trakt."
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
