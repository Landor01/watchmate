import SwiftUI

struct EpisodeDetailView: View {
    let episode: Episode

    var body: some View {
        EpisodeDetailsScreen(details: EpisodeDetails(episode: episode), navigationTitle: episode.label) {
            if let show = episode.show {
                EpisodeArtworkView(show: show, episode: episode, width: 120, adaptsToImage: true)
            }
        } streaming: {
            EpisodeStreamingSection(show: episode.show)
        } watching: {
            EpisodeViewingSection(episode: episode)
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
