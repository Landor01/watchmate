import SwiftUI
import SwiftData

struct SearchView: View {
    @Environment(AppStore.self) private var store
    @Query(filter: #Predicate<Show> { $0.isFollowing }) private var followedShows: [Show]
    @State private var query = ""
    @FocusState private var isSearchFocused: Bool
    @State private var hasFocusedSearch = false
    @State private var kind: ManualMediaKind = .show
    @State private var movieResults: [ManualCandidate] = []
    @State private var results: [RemoteShow] = []
    @State private var details: [Int: CatalogueDetails] = [:]
    @State private var searching = false
    @State private var loadingAvailability = false
    @State private var message: String?
    @State private var artworkMessage: String?

    var body: some View {
        let addedShowIDs = Set(followedShows.map(\.traktID)).subtracting(store.settings.hiddenShowIDs)
        ThemedList {
            if store.settings.demoMode {
                ContentUnavailableView("Connect to discover shows", systemImage: "magnifyingglass", description: Text("Search uses Trakt. Connect your account in Settings to find TV shows and movies."))
            } else if !store.connected {
                ContentUnavailableView("Connect Trakt first", systemImage: "person.crop.circle", description: Text("Open Settings to sign in."))
            } else if !query.isEmpty {
                if searching { ProgressView("Searching…").centeredProgressMessage() }
                if loadingAvailability { ProgressView("Checking streaming availability…").centeredProgressMessage() }
                if let message { Text(message).foregroundStyle(Color.readableSecondary) }
                if let artworkMessage { Text(artworkMessage).font(.caption).foregroundStyle(Color.readableSecondary) }
                if !searching && !loadingAvailability && results.isEmpty && movieResults.isEmpty && query.count >= 2 && message == nil {
                    Text("No matches found.")
                    NavigationLink("Add this title as a manual entry") { ManualProgrammeEditor(title: query, kind: kind) }
                }
                ForEach(movieResults) { movie in
                    SelectionNavigationLink {
                        ManualProgrammeEditor(candidate: movie, kind: .movie)
                    } label: {
                        ManualCandidateRow(candidate: movie, kind: .movie)
                    }
                }
                ForEach(results) { show in
                    SelectionNavigationLink {
                        if let saved = followedShows.first(where: { $0.traktID == show.id && !store.settings.hiddenShowIDs.contains($0.traktID) }) {
                            ShowDetailView(show: saved)
                        } else {
                            SearchProgrammeDetailView(show: show, details: details[show.id])
                        }
                    } label: {
                        HStack(spacing: 12) {
                            PosterImageView(posterPath: details[show.id]?.posterPath, width: 40)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(show.title).font(.headline)
                                if let year = show.year { Text(String(year)).font(.caption).foregroundStyle(Color.readableSecondary) }
                                ProgrammeAvailabilityView(details: details[show.id])
                            }
                            Spacer(minLength: 0)
                            Button {
                                Task { await store.follow(show) }
                            } label: {
                                if addedShowIDs.contains(show.id) {
                                    Label("Added", systemImage: "checkmark")
                                } else {
                                    Label("Add", systemImage: "plus")
                                }
                            }
                            .buttonStyle(WatchActionButtonStyle(isSecondary: addedShowIDs.contains(show.id)))
                            .disabled(store.busy || addedShowIDs.contains(show.id))
                        }
                    }
                    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                    .alignmentGuide(.listRowSeparatorTrailing) { $0[.trailing] }
                }
            }
        }
        .navigationTitle("Search")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                Picker("Type", selection: $kind) {
                    Text("TV shows").tag(ManualMediaKind.show)
                    Text("Movies").tag(ManualMediaKind.movie)
                }
                .pickerStyle(.segmented)

                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(Color.readableSecondary)
                        .accessibilityHidden(true)
                    TextField("Search shows or movies", text: $query)
                        .focused($isSearchFocused)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                    if !query.isEmpty {
                        Button("Clear search", systemImage: "xmark.circle.fill") {
                            query = ""
                            isSearchFocused = true
                        }
                        .labelStyle(.iconOnly)
                        .foregroundStyle(Color.readableSecondary)
                    }
                }
                .padding(12)
                .background(.background, in: RoundedRectangle(cornerRadius: 12))

                if query.isEmpty && store.connected && !store.settings.demoMode {
                    Text("Search by title to find your next watch.")
                        .font(.subheadline)
                        .foregroundStyle(Color.readableSecondary)
                }

                NavigationLink {
                    ManualProgrammeEditor(title: query, kind: kind)
                } label: {
                    Text("Add manual entry")
                        .foregroundStyle(.tint)
                }
                .frame(minHeight: 44, alignment: .leading)
            }
            .padding(.horizontal)
            .padding(.vertical, 12)
            .background(.bar)
        }
        .task {
            guard !hasFocusedSearch else { return }
            hasFocusedSearch = true
            isSearchFocused = true
        }
        .task(id: query + "|" + kind.rawValue + "|" + store.settings.region) {
            results = []; movieResults = []; details = [:]; message = nil; artworkMessage = nil
            searching = false; loadingAvailability = false
            guard query.trimmingCharacters(in: .whitespaces).count >= 2,
                  !store.settings.demoMode, store.connected else { return }
            do {
                try await Task.sleep(for: .milliseconds(400))
                searching = true
                if kind == .movie {
                    let found = try await TraktService(auth: store.auth).searchManual(query, kind: .movie)
                    try Task.checkCancellation()
                    movieResults = found
                    searching = false
                    return
                }
                let found = try await TraktService(auth: store.auth).search(query)
                try Task.checkCancellation()
                results = found; searching = false; loadingAvailability = true
                defer { if !Task.isCancelled { loadingAvailability = false } }
                for show in found {
                    try Task.checkCancellation()
                    guard let tmdbID = show.ids.tmdb else { continue }
                    do {
                        let info = try await store.catalogue.details(tmdbID: tmdbID, region: store.settings.region)
                        try Task.checkCancellation()
                        details[show.id] = info
                    } catch {
                        try Task.checkCancellation()
                        artworkMessage = error.localizedDescription
                    }
                }
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled { message = error.localizedDescription; searching = false }
            }
        }
    }
}

struct ProgrammeAvailabilityView: View {
    @Environment(AppStore.self) private var store
    let details: CatalogueDetails?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let details {
                if details.providers.isEmpty {
                    Text("No streaming services listed in your region.")
                } else {
                    ProviderNamesView(providers: details.providers)
                }
                if !store.settings.selectedProviders.isEmpty &&
                    !details.providers.contains(where: { store.settings.selectedProviders.contains($0.id) }) {
                    Text("Not available on your selected services.")
                }
            } else {
                Text("Streaming availability not confirmed.")
            }
        }
        .font(.caption)
        .foregroundStyle(Color.readableSecondary)
    }
}

private struct SearchProgrammeDetailView: View {
    @Environment(AppStore.self) private var store
    @Query(filter: #Predicate<Show> { $0.isFollowing }) private var followedShows: [Show]
    let show: RemoteShow
    @State private var details: CatalogueDetails?
    @State private var resolvedIMDbURL: URL?
    @State private var loading = false
    @State private var message: String?

    init(show: RemoteShow, details: CatalogueDetails?) {
        self.show = show
        _details = State(initialValue: details)
    }

    private var added: Bool {
        followedShows.contains { $0.traktID == show.id && !store.settings.hiddenShowIDs.contains($0.traktID) }
    }

    var body: some View {
        ThemedList {
            Section {
                HStack(alignment: .top, spacing: 16) {
                    PosterImageView(posterPath: details?.posterPath, width: 96)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(show.title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                        if let year = show.year { Text(String(year)).foregroundStyle(Color.readableSecondary) }
                        ProgrammeAvailabilityView(details: details)
                    }
                }
                Button {
                    Task { await store.follow(show) }
                } label: {
                    if added { Label("Added", systemImage: "checkmark") }
                    else { Label("Add to My Shows", systemImage: "plus") }
                }
                .disabled(added || store.busy)
                if let url = show.ids.imdbURL ?? resolvedIMDbURL {
                    Link(destination: url) {
                        Label("View show on IMDb", systemImage: "arrow.up.right.square")
                    }
                }
            }
            if loading { ProgressView("Loading programme details…").centeredProgressMessage() }
            if let message { Text(message).foregroundStyle(Color.readableSecondary) }
            Section("Synopsis") {
                Text(details?.overview.isEmpty == false ? details?.overview ?? "" : "No synopsis available.")
            }
            Text("Streaming availability powered by JustWatch. Listings are for the series, not individual episodes.")
                .font(.caption).foregroundStyle(Color.readableSecondary)
        }
        .navigationTitle(show.title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: show.id) {
            resolvedIMDbURL = nil
            guard show.ids.imdbURL == nil, !PreviewEnvironment.isRunning, !store.settings.demoMode else { return }
            let result = try? await TraktService(auth: store.auth).show(showID: show.id)
            guard !Task.isCancelled else { return }
            resolvedIMDbURL = result?.ids.imdbURL
        }
        .task(id: store.settings.region) {
            guard let tmdbID = show.ids.tmdb else { return }
            loading = true
            defer { loading = false }
            do {
                let info = try await store.catalogue.details(tmdbID: tmdbID, region: store.settings.region)
                try Task.checkCancellation()
                details = info
            } catch {
                if !Task.isCancelled { message = error.localizedDescription }
            }
        }
    }
}

#if DEBUG

#Preview("Search") {
    PreviewHost { data in
        NavigationStack { SearchView() }
    }
}

#Preview("Programme availability") {
    PreviewHost { data in
        ProgrammeAvailabilityView(details: data.details).padding()
    }
}

#Preview("Search programme") {
    PreviewHost { data in
        NavigationStack { SearchProgrammeDetailView(show: data.remoteShow, details: data.details) }
    }
}
#endif
