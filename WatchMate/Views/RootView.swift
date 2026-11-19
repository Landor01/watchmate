import SwiftUI
import SwiftData

struct RootView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var myShowsColumnVisibility: NavigationSplitViewVisibility = .all
    @State private var firstMyShow: Show?
    @State private var selectedSharedListID: String?
    @State private var lastSelectedSharedListID: String?
    @State private var settingsOpen = false
    @State private var showingAirDateInfo = false
    @State private var showingSharingInfo = false
    @State private var searchOpen = false
    @State private var selectedTab = AppStoreScreenshotMode.selectedTab
    @State private var screenshotShow: Show?
    @State private var historyOffersOpen = false
    @State private var widgetEpisodePath: [WidgetEpisodeLink] = []
    var body: some View {
        @Bindable var store = store
        // Reserve a separate row so the banner cannot overlap navigation controls.
        VStack(spacing: 0) {
            if store.settings.demoMode && !AppStoreScreenshotMode.isEnabled {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                    Text("Demo mode · sample progress").font(.caption)
                    Spacer()
                    Button("Connect") { settingsOpen = true }.font(.caption.bold())
                }.padding(.horizontal).padding(.vertical, 8).background(.thinMaterial)
            }

            TabView(selection: $selectedTab) {
                NavigationStack(path: $widgetEpisodePath) {
                    UpNextView()
                        .modifier(ActivityToastModifier())
                        .toolbar { settingsButton }
                        .navigationDestination(for: WidgetEpisodeLink.self) { link in
                            if let episode = store.episode(forWidgetLink: link) {
                                EpisodeDetailView(episode: episode)
                            } else {
                                ContentUnavailableView("Episode unavailable", systemImage: "tv",
                                                       description: Text("This programme is no longer in your current library."))
                            }
                        }
                }
                    .tabItem { Label("Up Next", systemImage: "play.circle.fill") }
                    .tag(0)
                NavigationStack {
                    ComingSoonView().modifier(ActivityToastModifier())
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("About air dates and streaming availability", systemImage: "info.circle") {
                                    showingAirDateInfo = true
                                }
                                .labelStyle(.iconOnly)
                                .imageScale(.large)
                            }
                            if #available(iOS 26.0, *) {
                                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                            }
                            settingsButton
                        }
                        .alert("Air dates and streaming", isPresented: $showingAirDateInfo) {
                            Button("OK", role: .cancel) {}
                        } message: {
                            Text("Air dates can change and may differ from local streaming release dates.")
                        }
                }
                    .tabItem { Label("Coming Soon", systemImage: "calendar") }
                    .tag(1)
                GeometryReader { geometry in
                    // Use the system's available-space traits: closed landscape is compact in height.
                    // Portrait stays in a single stack even when both size classes are regular.
                    let usesTwoColumns = geometry.size.width > geometry.size.height
                        && horizontalSizeClass == .regular && verticalSizeClass == .regular
                    NavigationSplitView(columnVisibility: $myShowsColumnVisibility) {
                        MyShowsView(onFirstShowChange: { firstMyShow = $0 }, usesTwoColumns: usesTwoColumns)
                            .navigationSplitViewColumnWidth(geometry.size.width / 2)
                            .navigationDestination(item: $screenshotShow) { show in
                                MyShowsDetailView(show: show)
                            }
                            .modifier(ActivityToastModifier())
                            .toolbar(removing: .sidebarToggle)
                            .toolbar {
                                ToolbarItem(placement: .topBarLeading) {
                                    Button("Add programme", systemImage: "plus") { searchOpen = true }
                                        .labelStyle(.iconOnly)
                                }
                                if usesTwoColumns {
                                    ToolbarItem(placement: .topBarTrailing) {
                                        Button("Expand show details", systemImage: "sidebar.left") {
                                            myShowsColumnVisibility = .detailOnly
                                        }
                                        .labelStyle(.iconOnly)
                                    }
                                    if #available(iOS 26.0, *) {
                                        ToolbarSpacer(.fixed, placement: .topBarTrailing)
                                    }
                                }
                                settingsButton
                            }
                    } detail: {
                        NavigationStack {
                            Group {
                                if usesTwoColumns, let firstMyShow {
                                    ShowDetailView(show: firstMyShow)
                                        .id(firstMyShow.persistentModelID)
                                } else {
                                    ContentUnavailableView("Select a show", systemImage: "tv",
                                                           description: Text("Choose a programme from My Shows to see its details."))
                                }
                            }
                            .toolbar(removing: .sidebarToggle)

                        }
                    }
                    .navigationSplitViewStyle(.balanced)
                    .padding(.top, myShowsColumnVisibility == .detailOnly &&
                             (usesTwoColumns) ? 4 : 0)
                    // Keep these controls outside the detail stack so every drill-down retains them.
                    .safeAreaInset(edge: .top, spacing: 0) {
                        if myShowsColumnVisibility == .detailOnly &&
                            (usesTwoColumns) {
                            HStack(spacing: 12) {
                                Spacer()
                                Button("Show My Shows list", systemImage: "sidebar.left") {
                                    myShowsColumnVisibility = .all
                                }
                                .labelStyle(.iconOnly)
                                .frame(minWidth: 44, minHeight: 44)

                                Button { settingsOpen = true } label: {
                                    ProfilePhotoView(image: store.settings.profileImage,
                                                     size: store.settings.profileImage == nil ? 28 : 36)
                                        .frame(minWidth: 44, minHeight: 44)
                                }
                                .accessibilityLabel("Settings")
                            }
                            .padding(.horizontal)
                            .background(.bar)
                        }
                    }
                    // Collapse narrow landscape layouts as well as portrait layouts.
                    .environment(\.horizontalSizeClass, usesTwoColumns ? .regular : .compact)
                    .onChange(of: usesTwoColumns) { _, expanded in
                        if expanded {
                            myShowsColumnVisibility = .all
                        }
                    }
                }
                .tabItem { Label("My Shows", systemImage: "tv") }
                .tag(2)
                Group {
                    if let selectedSharedListID {
                        HouseholdListDetailView(listID: selectedSharedListID) {
                            self.selectedSharedListID = nil
                        }
                    } else {
                        NavigationStack {
                            SharedShowsView(onSelectList: {
                                selectedSharedListID = $0
                                lastSelectedSharedListID = $0
                            }, selectedListID: lastSelectedSharedListID)
                                .toolbar {
                                    ToolbarItem(placement: .topBarTrailing) {
                                        Button("About shared shows and viewing history", systemImage: "info.circle") {
                                            showingSharingInfo = true
                                        }
                                        .labelStyle(.iconOnly)
                                        .imageScale(.large)
                                    }
                                    if #available(iOS 26.0, *) {
                                        ToolbarSpacer(.fixed, placement: .topBarTrailing)
                                    }
                                    settingsButton
                                }
                                .alert("Shared Shows and viewing history", isPresented: $showingSharingInfo) {
                                    Button("OK", role: .cancel) {}
                                } message: {
                                    Text("Share programmes and group progress while keeping separate Trakt accounts. Marking shared episodes watched or unwatched also updates your own Trakt history when Shared shows update Trakt history is enabled in Settings. Other participants’ Trakt histories are unchanged.")
                                }
                        }
                    }
                }
                    .tabItem { Label("Shared Shows", systemImage: "person.2") }
                    .tag(3)
            }
        }
        .onChange(of: store.sharedShows.historyOffers.map(\.id)) { _, offers in
            if !offers.isEmpty && !settingsOpen && !searchOpen && !store.sharedHistoryImport.running {
                historyOffersOpen = true
            }
        }
        .sheet(isPresented: $historyOffersOpen) {
            NavigationStack { SharedHistoryInboxView() }
        }
        .onChange(of: store.sharedShows.invitationReceived) { _, received in
            if received {
                selectedTab = 3
                store.sharedShows.invitationReceived = false
            }
        }
        .alert("Shared Shows", isPresented: Binding(
            get: { store.sharedShows.errorMessage != nil },
            set: { if !$0 { store.sharedShows.errorMessage = nil } }
        )) {
            Button("OK") { store.sharedShows.errorMessage = nil }
        } message: { Text(store.sharedShows.errorMessage ?? "") }
        .modifier(SeasonUpdatePresentationModifier())
        .sheet(isPresented: $settingsOpen) {
            NavigationStack { SettingsView() }
                .modifier(AppAppearanceModifier())
        }
        .sheet(isPresented: $searchOpen) {
            NavigationStack {
                SearchView()
                    .modifier(ActivityToastModifier())
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { searchOpen = false }
                        }
                    }
            }
            .modifier(AppAppearanceModifier())
            .modifier(SeasonUpdatePresentationModifier())
            .interactiveDismissDisabled(store.seasonUpdateInProgress)
            .alert("WatchMate", isPresented: Binding(
                get: { store.errorMessage != nil },
                set: { if !$0 { store.errorMessage = nil } }
            )) {
                Button("OK") { store.errorMessage = nil }
            } message: {
                Text(store.errorMessage ?? "")
            }
        }
        .alert("WatchMate", isPresented: Binding(get: { store.errorMessage != nil && !settingsOpen && !searchOpen }, set: { if !$0 { store.errorMessage = nil } })) {
            Button("OK") { store.errorMessage = nil }
        } message: { Text(store.errorMessage ?? "") }
        .task(id: store.widgetEpisodeLink) {
            guard let link = store.widgetEpisodeLink else { return }
            settingsOpen = false
            searchOpen = false
            selectedTab = 0
            widgetEpisodePath = [link]
            store.widgetEpisodeLink = nil
        }
        .task {
            guard AppStoreScreenshotMode.isEnabled,
                  let show = try? store.allShows().first(where: { $0.traktID == -1 }) else { return }
            if AppStoreScreenshotMode.screen == "show" {
                screenshotShow = show
            } else if AppStoreScreenshotMode.screen == "episode",
                      let episode = show.episodes.first(where: { $0.number == 4 }) {
                widgetEpisodePath = [WidgetEpisodeLink(episodeKey: episode.key, accountScope: store.widgetAccountScope)]
            }
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            if store.sharedShows.invitationReceived {
                selectedTab = 3
                store.sharedShows.invitationReceived = false
            }
            await store.start()
            guard !Task.isCancelled else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
                await store.start()
            }
        }
    }
    private var settingsButton: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button { settingsOpen = true } label: {
                ProfilePhotoView(image: store.settings.profileImage, size: store.settings.profileImage == nil ? 28 : 36)
                    .frame(width: 28, height: 28)
            }
            .accessibilityLabel("Settings")
        }
    }
}

private struct ActivityToastModifier: ViewModifier {
    @Environment(AppStore.self) private var store
    @State private var showToast = false

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if (showToast || store.sharedUpdateInProgress) && store.busy && !store.seasonUpdateInProgress && !store.retryingSharedProgressInBackground {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(store.status)
                            .font(.caption)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
                    .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                    .padding(.horizontal)
                    .padding(.bottom, 12)
                    .accessibilityElement(children: .combine)
                    .allowsHitTesting(false)
                }
            }
            .task(id: store.busy) {
                showToast = false
                guard store.busy else { return }
                // Avoid flashing a toast for brief background syncs.
                do {
                    try await Task.sleep(for: .milliseconds(500))
                    showToast = true
                } catch { }
            }
    }
}

struct SeasonUpdatePresentationModifier: ViewModifier {
    @Environment(AppStore.self) private var store

    func body(content: Content) -> some View {
        content
            .disabled(store.seasonUpdateInProgress)
            .accessibilityHidden(store.seasonUpdateInProgress)
            .overlay {
                if store.seasonUpdateInProgress {
                    SeasonUpdateOverlay(total: store.seasonUpdateTotal)
                }
            }
    }
}

struct SeasonUpdateOverlay: View {
    var title: LocalizedStringKey = "Marking season watched…"
    let total: Int

    var body: some View {
        ZStack {
            Color.black.opacity(0.25)
                .ignoresSafeArea()
                .accessibilityHidden(true)
            VStack(spacing: 16) {
                ProgressView()
                    .controlSize(.large)
                Text(title)
                    .font(.headline)
                Text("Processing \(total) episodes")
                    .font(.subheadline)
                    .foregroundStyle(Color.readableSecondary)
            }
            .multilineTextAlignment(.center)
            .padding(28)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
            .padding()
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isModal)
        }
    }
}

struct PosterView: View {
    let show: Show
    var width: CGFloat = 64
    var body: some View {
        PosterImageView(posterPath: show.posterPath, width: width)
    }
}

struct PosterImageView: View {
    let posterPath: String?
    var width: CGFloat = 64

    var body: some View {
        Group {
            if let image = DemoLibrary.image(for: posterPath) {
                Image(uiImage: image).resizable().scaledToFill()
            } else if let path = posterPath, let url = URL(string: "https://image.tmdb.org/t/p/w342\(path)") {
                AsyncImage(url: url) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() } else { placeholder }
                }
            } else { placeholder }
        }.frame(width: width, height: width * 1.5).clipShape(RoundedRectangle(cornerRadius: 12))
            .accessibilityHidden(true)
    }
    private var placeholder: some View {
        ZStack {
            LinearGradient(colors: [.teal.opacity(0.75), .indigo], startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "tv.fill").font(.title2).foregroundStyle(.white)
        }
    }
}

struct ShowRow: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let show: Show
    var episode: Episode?
    var squareArtwork = false
    var showsAirDate = true
    var showsAiredPrefix = false
    var squareArtworkSize: CGFloat = 112

    private var displayedProviders: [Provider] {
        guard show.providerRegion == store.settings.region else { return [] }
        return show.providers
    }

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 14))
        layout {
            if let episode {
                EpisodeArtworkView(show: show, episode: episode, width: squareArtwork ? squareArtworkSize : 96, squareCrop: squareArtwork)
            } else {
                PosterView(show: show)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(show.title).font(.headline)
                if let episode {
                    Text("\(episode.label) · \(episode.title)")
                        .font(.subheadline)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    if showsAirDate, let date = episode.firstAired {
                        Group {
                            if showsAiredPrefix {
                                if !AirDates.hasAired(date) {
                                    Text("Airs: \(Text(date, style: .date))")
                                } else {
                                    Text("Aired: \(Text(date, style: .date))")
                                }
                            } else {
                                Text(date, style: .date)
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(Color.readableSecondary)
                    }
                } else {
                    let total = show.episodes.filter { store.settings.includeSpecials || $0.season > 0 }.count
                    let seen = show.episodes.filter { $0.watchedAt != nil && (store.settings.includeSpecials || $0.season > 0) }.count
                    Text("\(seen) of \(total) episodes watched").font(.subheadline).foregroundStyle(Color.readableSecondary)
                    if total > 0 { ProgressView(value: Double(seen), total: Double(total)).frame(maxWidth: 150) }
                }
                if !displayedProviders.isEmpty {
                    ProviderNamesView(providers: displayedProviders).font(.caption).foregroundStyle(Color.readableSecondary)
                } else { Text("Streaming availability unknown").font(.caption).foregroundStyle(Color.readableSecondary) }
            }
            if !dynamicTypeSize.isAccessibilitySize {
                Spacer(minLength: 0)
            }
        }.padding(.vertical, 6)
    }
}

#if DEBUG

#Preview("App tabs") {
    PreviewHost { data in
        RootView()
    }
}

#Preview("Programme poster") {
    PreviewHost { data in
        PosterView(show: data.show, width: 160)
    }
}

#Preview("Poster image") {
    PreviewHost { data in
        PosterImageView(posterPath: data.show.posterPath, width: 160)
    }
}

#Preview("Programme row") {
    PreviewHost { data in
        List { ShowRow(show: data.show, episode: data.episode) }
    }
}

#Preview("Season update in search sheet") {
    PreviewHost { data in
        Color.clear
            .sheet(isPresented: .constant(true)) {
                NavigationStack { ShowDetailView(show: data.show) }
                    .modifier(SeasonUpdatePresentationModifier())
                    .interactiveDismissDisabled()
            }
            .task {
                data.store.seasonUpdateTotal = 9
                data.store.seasonUpdateCompleted = 3
                data.store.seasonUpdateInProgress = true
            }
    }
}

#Preview("Season update") {
    PreviewHost { data in
        SeasonUpdateOverlay(total: 9)
    }
}
#endif
