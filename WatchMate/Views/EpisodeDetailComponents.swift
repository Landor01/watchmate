import SwiftUI

/// Display values only; each caller retains its own source of watch progress.
struct EpisodeDetails {
    let title: String
    let showTitle: String?
    let season: Int
    let number: Int
    let firstAired: Date?
    let runtime: Int?
    let overview: String
    let episodeIMDbURL: URL?
    let showIMDbURL: URL?

    init(episode: Episode, episodeIMDbURL: URL? = nil, showIMDbURL: URL? = nil) {
        title = episode.title
        showTitle = episode.show?.title
        season = episode.season
        number = episode.number
        firstAired = episode.firstAired
        runtime = episode.runtime
        overview = episode.overview
        self.episodeIMDbURL = episode.imdbURL ?? episodeIMDbURL
        self.showIMDbURL = episode.show?.imdbURL ?? showIMDbURL
    }

    init(episode: RemoteEpisode, showTitle: String?, showIMDbURL: URL?, episodeIMDbURL: URL? = nil) {
        title = episode.title ?? String(localized: "Episode")
        self.showTitle = showTitle
        season = episode.season
        number = episode.number
        firstAired = Dates.parse(episode.firstAired)
        runtime = episode.runtime
        overview = episode.overview ?? ""
        self.episodeIMDbURL = episode.ids.imdbURL ?? episodeIMDbURL
        self.showIMDbURL = showIMDbURL
    }
}

/// One layout for personal and shared episodes, with source-specific content.
struct EpisodeDetailsScreen<Artwork: View, Streaming: View, Watching: View>: View {
    let details: EpisodeDetails
    let navigationTitle: String
    @ViewBuilder let artwork: Artwork
    @ViewBuilder let streaming: Streaming
    @ViewBuilder let watching: Watching

    var body: some View {
        ThemedList {
            EpisodeSummarySection(details: details) { artwork }
            EpisodeSynopsisSection(overview: details.overview)
            streaming
            watching
        }
        .navigationTitle(navigationTitle)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct EpisodeSynopsisSection: View {
    let overview: String

    var body: some View {
        Section("Synopsis") {
            if overview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("No synopsis is available for this episode yet.")
                    .foregroundStyle(Color.readableSecondary)
            } else {
                Text(overview)
            }
        }
    }
}

struct EpisodeSummarySection<Artwork: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let details: EpisodeDetails
    @ViewBuilder let artwork: Artwork

    var body: some View {
        Section {
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
                : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
            layout {
                artwork
                VStack(alignment: .leading, spacing: 8) {
                    if let showTitle = details.showTitle {
                        Text(showTitle).font(.subheadline).foregroundStyle(Color.readableSecondary)
                    }
                    Text(details.title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Text("Season \(details.season) · Episode \(details.number)")
                        .font(.subheadline)
                }
            }
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            if let date = details.firstAired {
                LabeledContent(!AirDates.hasAired(date) ? "Scheduled air date" : "First aired") {
                    Text(date, format: .dateTime.day().month(.wide).year())
                }
            } else {
                LabeledContent("First aired", value: "Unknown")
            }
            if let runtime = details.runtime, runtime > 0 {
                LabeledContent("Runtime") {
                    Text("\(runtime) minutes")
                }
            }
            if let imdbURL = details.episodeIMDbURL {
                Link(destination: imdbURL) {
                    Label("View episode on IMDb", systemImage: "arrow.up.right.square")
                }
            }
            if let imdbURL = details.showIMDbURL, imdbURL != details.episodeIMDbURL {
                Link(destination: imdbURL) {
                    Label("View show on IMDb", systemImage: "arrow.up.right.square")
                }
            }
        }
    }
}

struct EpisodeStreamingSection: View {
    @Environment(AppStore.self) private var store
    var show: Show? = nil
    var providers: [Provider]? = nil

    var body: some View {
        let availableProviders = providers ?? (show?.providerRegion == store.settings.region ? show?.providers : nil)
        Section {
            if let availableProviders, !availableProviders.isEmpty {
                ProviderNamesView(providers: availableProviders)
            } else {
                Text("Streaming availability unknown")
                    .foregroundStyle(Color.readableSecondary)
            }
        } header: {
            Text("Where to watch")
        } footer: {
            Text("Streaming availability powered by JustWatch. Listings are for the series, not individual episodes.")
        }
    }
}

struct EpisodeWatchSection: View {
    let watchedAt: Date?
    let isSkipped: Bool
    let isFuture: Bool
    let isShared: Bool
    let isDisabled: Bool
    let isUpdating: Bool
    let toggleWatched: () -> Void
    let toggleSkipped: () -> Void

    var body: some View {
        Section("Watch status") {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    watchStatus
                    Spacer(minLength: 16)
                    watchActions
                }
                VStack(alignment: .leading, spacing: 8) {
                    watchStatus
                    VStack(alignment: .trailing, spacing: 8) {
                        watchActions
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .buttonStyle(WatchActionButtonStyle())
            .font(.caption)
            .disabled(isDisabled)
            if isUpdating {
                ProgressView("Updating shared progress…").centeredProgressMessage()
            }
        }
    }

    @ViewBuilder
    private var watchStatus: some View {
        if let watchedAt {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.tint)
                .accessibilityLabel(isShared ? Text("Watched together") : Text("Watched"))
            if watchedAt != .distantPast {
                Text(watchedAt, format: .dateTime.day().month(.abbreviated).year())
                    .font(.body)
                    .foregroundStyle(Color.readableSecondary)
                    .accessibilityLabel(isShared
                        ? Text("Watched together on \(watchedAt.formatted(date: .abbreviated, time: .omitted))")
                        : Text("Watched on \(watchedAt.formatted(date: .abbreviated, time: .omitted))"))
            }
        } else if isSkipped {
            Image(systemName: "forward.end.circle")
                .foregroundStyle(Color.readableSecondary)
                .accessibilityLabel(isShared ? Text("Skipped in this shared list") : Text("Skipped"))
        } else {
            Label("Unwatched", systemImage: "circle")
                .font(.body)
                .foregroundStyle(Color.readableSecondary)
        }
    }

    @ViewBuilder
    private var watchActions: some View {
        Button(watchedAt == nil ? "Mark watched" : "Unwatch", action: toggleWatched)
            .disabled(watchedAt == nil && isFuture)
        Button(isSkipped ? "Unskip" : "Skip", action: toggleSkipped)
            .buttonStyle(WatchActionButtonStyle(isSecondary: true))
            .disabled(watchedAt != nil)
    }
}

#if DEBUG

#Preview("Episode summary") {
    PreviewHost { data in
        List {
            EpisodeSummarySection(details: EpisodeDetails(episode: data.episode)) {
                EpisodeArtworkView(show: data.show, episode: data.episode, width: 120, adaptsToImage: true)
            }
        }
    }
}

#Preview("Streaming") {
    PreviewHost { data in
        List { EpisodeStreamingSection(show: data.show) }
    }
}

#endif
