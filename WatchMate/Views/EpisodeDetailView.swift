import SwiftUI

struct EpisodeDetailView: View {
    @Environment(AppStore.self) private var store
    @State private var resolvedEpisodeIMDbURL: URL?
    @State private var resolvedShowIMDbURL: URL?
    let episode: Episode

    var body: some View {
        EpisodeDetailsScreen(details: EpisodeDetails(episode: episode, episodeIMDbURL: resolvedEpisodeIMDbURL,
                                                     showIMDbURL: resolvedShowIMDbURL), navigationTitle: episode.label) {
            if let show = episode.show {
                EpisodeArtworkView(show: show, episode: episode, width: 120, adaptsToImage: true)
            }
        } streaming: {
            EpisodeStreamingSection(show: episode.show)
        } watching: {
            EpisodeViewingSection(episode: episode)
        }
        .task(id: episode.traktID) {
            resolvedEpisodeIMDbURL = nil
            resolvedShowIMDbURL = nil
            guard let show = episode.show, !PreviewEnvironment.isRunning, !store.settings.demoMode else { return }
            let service = TraktService(auth: store.auth)
            if episode.imdbURL == nil, let episodes = try? await service.episodes(showID: show.traktID), !Task.isCancelled {
                resolvedEpisodeIMDbURL = episodes.first { $0.ids.trakt == episode.traktID }?.ids.imdbURL
            }
            if show.imdbURL == nil, let remote = try? await service.show(showID: show.traktID), !Task.isCancelled {
                resolvedShowIMDbURL = remote.ids.imdbURL
            }
        }
    }
}

private struct EpisodeViewingSection: View {
    @Environment(AppStore.self) private var store
    let episode: Episode

    var body: some View {
        EpisodeWatchSection(
            watchedAt: episode.watchedAt, isSkipped: episode.isSkipped,
            isFuture: episode.isScheduledInFuture, isShared: false,
            isDisabled: store.busy, isUpdating: false,
            toggleWatched: {
                Task { await store.setWatched(episode, watched: episode.watchedAt == nil) }
            },
            toggleSkipped: {
                Task { await store.skip(episode) }
            }
        )
    }
}

#if DEBUG

#Preview("Episode details") {
    PreviewHost { data in
        NavigationStack { EpisodeDetailView(episode: data.episode) }
    }
}

#Preview("Viewing progress") {
    PreviewHost { data in
        List { EpisodeViewingSection(episode: data.episode) }
    }
}
#endif
