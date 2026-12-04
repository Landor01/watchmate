import CloudKit
import SwiftUI
import SwiftData

struct SharedShowsView: View {
    var onSelectList: ((String) -> Void)? = nil
    var selectedListID: String? = nil
    @Environment(AppStore.self) private var store
    @State private var deleting: HouseholdList?
    @State private var name = ""
    @State private var creating = false
    @State private var working = false

    var body: some View {
        ThemedList {
            if !store.connected && !store.settings.demoMode && !PreviewEnvironment.isRunning {
                ContentUnavailableView("Connect Trakt first", systemImage: "person.crop.circle",
                                       description: Text("Connect your own Trakt account in Settings. Shared Shows also requires iCloud."))
            } else {
                if store.settings.demoMode {
                    Section {
                        Text("Sample shared lists. Try watching or skipping episodes; changes last for this demo session.")
                            .font(.footnote).foregroundStyle(Color.readableSecondary)
                    }
                }
                if store.sharedShows.loading && store.sharedShows.lists.isEmpty { ProgressView("Loading shared lists…").centeredProgressMessage() }
                if let message = store.sharedShows.refreshMessage {
                    Text(message).font(.caption).foregroundStyle(Color.readableSecondary)
                }
                if store.sharedShows.lists.isEmpty && !store.sharedShows.loading {
                    ContentUnavailableView("Watch together", systemImage: "person.2",
                                           description: Text("Create a list, then invite someone to share it."))
                }
                if !store.settings.demoMode && store.sharedShows.lists.contains(where: { !$0.programmes.isEmpty }) {
                    Section {
                        SelectionNavigationLink {
                            SharedHistoryImportView(programmes: store.sharedShows.lists.flatMap(\.programmes))
                        } label: {
                            Text("Match my progress to shared progress")
                                .foregroundStyle(.tint)
                        }
                        .disabled(store.busy)
                    }
                }
                if !store.sharedShows.historyOffers.isEmpty {
                    SelectionNavigationLink("New shared programmes: review viewing history") { SharedHistoryInboxView() }
                }
                ForEach(store.sharedShows.lists) { list in
                    Button {
                        onSelectList?(list.id)
                    } label: {
                        HStack(spacing: 12) {
                            SharedListAvatarView(name: list.name, photoData: list.photoData, size: 44)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading) {
                                Text(list.name).font(.headline)
                                Text("\(list.programmes.count + list.manualProgrammes.count) programmes").font(.caption).foregroundStyle(Color.readableSecondary)
                            }
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(Color.readableSecondary)
                                .accessibilityHidden(true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .modifier(ProgrammeSelectionHighlight(isSelected: selectedListID == list.id))
                    .swipeActions(allowsFullSwipe: false) {
                        if !store.settings.demoMode {
                            Button(list.shared ? "Leave" : "Delete", systemImage: "trash", role: .destructive) {
                                deleting = list
                            }
                            .disabled(working || store.busy)
                        }
                    }
                }
                if !store.settings.demoMode {
                    Button("Create Shared Shows list", systemImage: "plus") { creating = true }
                        .disabled(working)
                }
            }
        }
        .navigationTitle("Shared Shows")
        .navigationBarTitleDisplayMode(.inline)
        .task { if store.connected && !store.settings.demoMode { await store.sharedShows.refresh(automatic: true) } }
        .refreshable { await store.refreshSharedShows() }
        .confirmationDialog(deleting?.shared == true ? "Leave shared list?" : "Delete shared list for everyone?",
                            isPresented: Binding(
                                get: { deleting != nil },
                                set: { if !$0 { deleting = nil } }
                            ), titleVisibility: .visible) {
            if let list = deleting {
                Button(list.shared ? "Leave list" : "Delete list", role: .destructive) {
                    working = true
                    Task {
                        defer { working = false }
                        do { try await store.sharedShows.delete(list) }
                        catch { store.sharedShows.errorMessage = error.localizedDescription }
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if let list = deleting {
                if list.shared {
                    Text("You will leave “\(list.name)” and lose access to its shared progress. Other participants will keep the list. Your Trakt history is kept.")
                } else {
                    Text("“\(list.name)” and its shared viewing history will be permanently deleted for everyone. Everyone’s Trakt history is kept.")
                }
            }
        }
        .alert("New shared list", isPresented: $creating) {
            TextField("List name", text: $name)
            Button("Create") {
                working = true
                Task {
                    defer { working = false }
                    do { try await store.sharedShows.create(name: name); name = "" }
                    catch { store.sharedShows.errorMessage = error.localizedDescription }
                }
            }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Invite people after creating your list. Everyone keeps their own Trakt account.")
        }
    }
}

private enum SharedListSelection: Equatable {
    case programme(Int)
    case manualEntry(UUID)
    case reviewManualEntries
}

/// Adapts the contents of a selected shared list, leaving the shared-list picker single-column.
struct HouseholdListDetailView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var selection: SharedListSelection?
    @State private var preferredCompactColumn: NavigationSplitViewColumn = .sidebar
    let listID: String
    let onBack: () -> Void

    var body: some View {
        GeometryReader { geometry in
            let usesTwoColumns = geometry.size.width > geometry.size.height
                && horizontalSizeClass == .regular && verticalSizeClass == .regular
            NavigationSplitView(columnVisibility: $columnVisibility,
                                preferredCompactColumn: $preferredCompactColumn) {
                HouseholdListView(
                    listID: listID,
                    usesTwoColumns: usesTwoColumns,
                    selectedShowID: { if case .programme(let id) = selection { return id }; return nil }(),
                    onSelectManualEntry: { id in
                        selection = .manualEntry(id)
                        preferredCompactColumn = .detail
                    },
                    onSelectReview: {
                        selection = .reviewManualEntries
                        preferredCompactColumn = .detail
                    },
                    onSelectProgramme: { showID in
                        selection = .programme(showID)
                        preferredCompactColumn = .detail
                    },
                    onDefaultProgramme: { showID in
                        if selection == nil {
                            selection = .programme(showID)
                        }
                    }
                )
                .navigationSplitViewColumnWidth(geometry.size.width / 2)
                .toolbar(removing: .sidebarToggle)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Shared lists", systemImage: "chevron.left", action: onBack)
                    }
                    if usesTwoColumns {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("Expand programme details", systemImage: "sidebar.left") {
                                columnVisibility = .detailOnly
                            }
                            .labelStyle(.iconOnly)
                        }
                    }
                }
            } detail: {
                SharedProgrammeDetailView(listID: listID, selection: selection,
                                          showsNavigationTitle: !usesTwoColumns,
                                          onBackToProgrammes: {
                                              preferredCompactColumn = .sidebar
                                              columnVisibility = .all
                                          })
                    .toolbar(removing: .sidebarToggle)
            }
            .navigationSplitViewStyle(.balanced)
            .padding(.top, columnVisibility == .detailOnly && usesTwoColumns ? 4 : 0)
            .safeAreaInset(edge: .top, spacing: 0) {
                if columnVisibility == .detailOnly && usesTwoColumns {
                    HStack {
                        Button("Show shared programme list", systemImage: "sidebar.left") {
                            columnVisibility = .all
                        }
                        .labelStyle(.iconOnly)
                        .frame(minWidth: 44, minHeight: 44)
                        Spacer()
                    }
                    .padding(.horizontal)
                    .background(.bar)
                }
            }
            .environment(\.horizontalSizeClass, usesTwoColumns ? .regular : .compact)
            .onChange(of: usesTwoColumns) { _, expanded in
                if expanded {
                    columnVisibility = .all
                }
            }
        }
    }
}

/// Keeps episode navigation in the programme detail column.
private struct SharedProgrammeDetailView: View {
    @Environment(AppStore.self) private var store
    @State private var programmePath = NavigationPath()
    let listID: String
    let selection: SharedListSelection?
    let showsNavigationTitle: Bool
    let onBackToProgrammes: () -> Void

    var body: some View {
        NavigationStack(path: $programmePath) {
            Group {
                switch selection {
                case .programme(let showID):
                    SharedProgrammeView(listID: listID, showID: showID,
                                        showsNavigationTitle: showsNavigationTitle,
                                        onBackToProgrammes: showsNavigationTitle ? onBackToProgrammes : nil)
                        .id(showID)
                case .manualEntry(let id):
                    ManualProgrammeDetailView(id: id, listID: listID)
                        .id(id)
                case .reviewManualEntries:
                    ManualEntriesView()
                case nil:
                    ContentUnavailableView("No programmes", systemImage: "tv",
                                           description: Text("Add a programme to this shared list to see its details."))
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
        }
        .onChange(of: selection) { _, _ in
            programmePath = NavigationPath()
        }
        // Reserve header space without clipping the list at the header's lower edge.
        .safeAreaInset(edge: .top, spacing: 0) {
            if !showsNavigationTitle,
               let list = store.sharedShows.lists.first(where: { $0.id == listID }) {
                SharedListPhotoSection(list: list, horizontal: true)
                    .disabled(store.settings.demoMode)
                    .padding(16)
                    .background(.bar, in: RoundedRectangle(cornerRadius: 16))
                    .padding(.leading, 20)
                    .padding(.vertical, 8)
            }
        }
    }
}

private struct HouseholdListView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.themeAccent) private var themeAccent
    let listID: String
    var usesTwoColumns = false
    var selectedShowID: Int? = nil
    var onSelectManualEntry: ((UUID) -> Void)? = nil
    var onSelectReview: (() -> Void)? = nil
    var onSelectProgramme: ((Int) -> Void)? = nil
    var onDefaultProgramme: ((Int) -> Void)? = nil
    @State private var adding = false
    @State private var share: CKShare?
    @State private var sharing = false
    @State private var working = false
    @State private var removing: SharedProgramme?
    @State private var moving: SharedProgramme?
    @State private var checkedMissingList = false
    @Query(Show.all) private var shows: [Show]
    @State private var catalogues: [Int: [RemoteEpisode]] = [:]

    private var list: HouseholdList? { store.sharedShows.lists.first { $0.id == listID } }

    private var firstProgrammeID: Int? {
        guard let list else { return nil }
        let groups = programmeGroups(in: list)
        return groups.active.first?.id ?? groups.upToDate.first?.id ?? groups.completed.first?.id
    }

    var body: some View {
        ThemedList {
            if let list {
                if !usesTwoColumns {
                    SharedListPhotoSection(list: list)
                        .disabled(store.settings.demoMode)
                }
                if !store.settings.demoMode && !list.programmes.isEmpty {
                    Section {
                        SelectionNavigationLink {
                            SharedHistoryImportView(programmes: list.programmes)
                        } label: {
                            Text("Match my progress to shared progress")
                                .foregroundStyle(.tint)
                        }
                        .disabled(store.busy)
                    }
                }
                ManualEntriesSection(onSelectReview: usesTwoColumns ? onSelectReview : nil)
                if list.programmes.isEmpty && list.manualProgrammes.isEmpty {
                    Text("Add programmes from My Shows or search for something new.")
                }
                let groups = programmeGroups(in: list)
                let manualGroups = list.manualProgrammes.map { ($0, $0.listGroup(includeSpecials: store.settings.includeSpecials)) }
                let activeManual = manualGroups.filter { $0.1 == .toWatch }.map(\.0)
                let upToDateManual = manualGroups.filter { $0.1 == .upToDate }.map(\.0)
                let completedManual = manualGroups.filter { $0.1 == .completed }.map(\.0)
                if !groups.active.isEmpty || !activeManual.isEmpty {
                    Section("To watch") {
                        programmeRows(groups.active, in: list)
                        ManualEntryRows(entries: activeManual, listID: list.id, onSelectEntry: usesTwoColumns ? onSelectManualEntry : nil)
                    }
                }
                if !groups.upToDate.isEmpty || !upToDateManual.isEmpty {
                    Section("Up to date") {
                        programmeRows(groups.upToDate, in: list)
                        ManualEntryRows(entries: upToDateManual, listID: list.id, onSelectEntry: usesTwoColumns ? onSelectManualEntry : nil)
                    }
                }
                if !groups.completed.isEmpty || !completedManual.isEmpty {
                    Section("Completed") {
                        programmeRows(groups.completed, in: list)
                        ManualEntryRows(entries: completedManual, listID: list.id, onSelectEntry: usesTwoColumns ? onSelectManualEntry : nil)
                    }
                }
            } else if store.sharedShows.loading || !checkedMissingList {
                ProgressView("Loading shared list…").centeredProgressMessage()
            } else if store.sharedShows.refreshMessage != nil {
                ContentUnavailableView("Couldn’t load list", systemImage: "arrow.clockwise",
                                       description: Text("Please pull to refresh to try again."))
            } else {
                ContentUnavailableView("List unavailable", systemImage: "person.2.slash",
                                       description: Text("This list could not be found. It may have been deleted or stopped being shared. Pull to refresh to check again."))
            }
        }
        .listStyle(.insetGrouped)
        .onChange(of: firstProgrammeID, initial: true) { _, showID in
            if let showID {
                onDefaultProgramme?(showID)
            }
        }
        .task(id: list == nil) { await recoverMissingList() }
        .task(id: list?.programmes.map(\.id)) { await loadCatalogues() }
        .navigationTitle(list?.name ?? "Shared Shows")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Add programmes", systemImage: "plus") { adding = true }
                    .disabled(list == nil || working || store.busy || store.settings.demoMode)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Manage sharing", systemImage: "person.badge.plus") {
                    guard let list else { return }
                    working = true
                    Task {
                        defer { working = false }
                        do { share = try await store.sharedShows.share(for: list); sharing = true }
                        catch { store.sharedShows.errorMessage = error.localizedDescription }
                    }
                }
                .disabled(list == nil || working || store.busy || store.settings.demoMode)
            }
        }
        .refreshable {
            await store.refreshSharedShows()
            await loadCatalogues(forceRefresh: true)
        }
        .sheet(isPresented: $adding) {
            if let list { NavigationStack { SharedProgrammePicker(list: list) } }
        }
        .sheet(isPresented: $sharing, onDismiss: { Task { await store.sharedShows.refresh() } }) {
            if let share, let list { HouseholdSharingSheet(share: share, service: store.sharedShows, list: list) }
        }
        .sheet(item: $moving) { programme in
            if let list {
                NavigationStack { MoveSharedProgrammeView(programme: programme, source: list) }
            }
        }
        .confirmationDialog("Remove programme for everyone?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), titleVisibility: .visible) {
            Button("Remove from shared list", role: .destructive) {
                guard let list, let removing else { return }
                Task {
                    do { try await store.sharedShows.remove(removing, from: list) }
                    catch { store.sharedShows.errorMessage = error.localizedDescription }
                    self.removing = nil
                }
            }
        } message: {
            Text("This removes the programme from this list for everyone. If it is in no other shared lists, it returns to My Shows. This list’s viewing history is kept in case you add it back. Everyone’s Trakt history is kept.")
        }
    }

    private func recoverMissingList() async {
        checkedMissingList = false
        guard list == nil else { return }
        do {
            // Wait for an existing refresh before retrying. A forced refresh bypasses
            // the automatic-refresh cooldown; a second attempt allows iCloud to settle.
            for attempt in 0..<2 {
                while store.sharedShows.loading {
                    try await Task.sleep(for: .milliseconds(100))
                }
                try Task.checkCancellation()
                guard list == nil else { return }
                if attempt > 0 { try await Task.sleep(for: .seconds(1)) }
                try Task.checkCancellation()
                await store.sharedShows.refresh(reportErrors: false)
            }
            try Task.checkCancellation()
            checkedMissingList = true
        } catch is CancellationError {
            // Leaving the screen or restoring the list cancels recovery.
        } catch {
            checkedMissingList = true
        }
    }

    private func programmeRows(_ programmes: [SharedProgramme], in list: HouseholdList) -> some View {
        ForEach(programmes) { programme in
            Group {
                if let onSelectProgramme {
                    Button {
                        onSelectProgramme(programme.id)
                    } label: {
                        HStack(spacing: 8) {
                            SharedProgrammeRow(list: list, programme: programme)
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(Color.readableSecondary)
                                .accessibilityHidden(true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else {
                    SelectionNavigationLink {
                        SharedProgrammeView(listID: listID, showID: programme.id)
                    } label: {
                        SharedProgrammeRow(list: list, programme: programme)
                    }
                }
            }
            .modifier(ProgrammeSelectionHighlight(isSelected: selectedShowID == programme.id))
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
            .swipeActions(allowsFullSwipe: false) {
                if !store.settings.demoMode {
                    Button("Move", systemImage: "folder") { moving = programme }.tint(themeAccent)
                    Button("Remove", role: .destructive) { removing = programme }
                }
            }
            .contextMenu {
                if !store.settings.demoMode {
                    Button("Move to My Shows or another list", systemImage: "folder") { moving = programme }
                    Button("Remove from shared list", role: .destructive) { removing = programme }
                }
            }
        }
    }

    private func programmeGroups(in list: HouseholdList) -> (active: [SharedProgramme], upToDate: [SharedProgramme], completed: [SharedProgramme]) {
        let now = Date()
        var active: [SharedProgramme] = []
        var upToDate: [SharedProgramme] = []
        var completed: [SharedProgramme] = []
        for programme in list.programmes {
            guard let episodes = episodes(for: programme) else {
                active.append(programme)
                continue
            }
            let watched = Set(programme.episodes.map(\.id))
            let skipped = programme.skippedEpisodeIDs ?? []
            let states = episodes.map {
                EpisodeState(season: $0.season, number: $0.number, firstAired: Dates.parse($0.firstAired),
                             watched: watched.contains($0.ids.trakt), skipped: skipped.contains($0.ids.trakt))
            }
            if EpisodeRules.isComplete(states, includeSpecials: store.settings.includeSpecials) {
                completed.append(programme)
            } else if EpisodeRules.waiting(states, now: now, includeSpecials: store.settings.includeSpecials).isEmpty {
                upToDate.append(programme)
            } else {
                active.append(programme)
            }
        }
        return (active, upToDate, completed)
    }

    private func episodes(for programme: SharedProgramme) -> [RemoteEpisode]? {
        if let loaded = catalogues[programme.id] { return loaded }
        if let show = shows.first(where: { $0.traktID == programme.id }), show.catalogueUpdatedAt != nil {
            return show.episodes.map {
                RemoteEpisode(season: $0.season, number: $0.number, title: $0.title,
                              ids: IDs(trakt: $0.traktID, tmdb: nil), overview: $0.overview,
                              firstAired: $0.firstAired.map { Dates.string($0) }, runtime: $0.runtime)
            }
        }
        return catalogues[programme.id]
    }

    private func loadCatalogues(forceRefresh: Bool = false) async {
        guard let list, !store.settings.demoMode else { return }
        for programme in list.programmes {
            if !forceRefresh, let show = shows.first(where: { $0.traktID == programme.id }), show.catalogueUpdatedAt != nil { continue }
            if !forceRefresh, let cached = await EpisodeCatalogueCache.read(programme.id) {
                guard !Task.isCancelled else { return }
                catalogues[programme.id] = cached.episodes
                continue
            }
            do {
                let service = TraktService(auth: store.auth)
                let episodes = forceRefresh ? try await service.refreshEpisodes(showID: programme.id) : try await service.episodes(showID: programme.id)
                try Task.checkCancellation()
                catalogues[programme.id] = episodes
            } catch {
                if Task.isCancelled { return }
                // Keep programmes with unavailable episode details in the main section.
            }
        }
    }
}

private struct SharedProgrammeRow: View {
    @Environment(AppStore.self) private var store
    let list: HouseholdList
    let programme: SharedProgramme
    @State private var posterPath: String?

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            PosterImageView(posterPath: posterPath)
            VStack(alignment: .leading, spacing: 4) {
                Text(programme.show.title).font(.headline)
                Text("\(programme.episodes.count) episodes watched together")
                    .font(.caption).foregroundStyle(Color.readableSecondary)
                SharedListSummaryView(list: list, programme: programme)
                if !store.settings.demoMode && programme.addedBy != store.settings.traktAccountID {
                    Text("View viewing history").font(.caption).foregroundStyle(.tint)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .task(id: programme.show.ids.tmdb) {
            if PreviewEnvironment.isRunning || store.settings.demoMode {
                posterPath = try? store.show(id: programme.id)?.posterPath
                return
            }
            posterPath = nil
            guard let tmdbID = programme.show.ids.tmdb, store.catalogue.configured else { return }
            if let path = try? await store.catalogue.posterPath(tmdbID: tmdbID), !Task.isCancelled {
                posterPath = path
            }
        }
    }
}

private struct MoveSharedProgrammeView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let programme: SharedProgramme
    let source: HouseholdList
    @State private var destination: HouseholdList?
    @State private var confirming = false
    @State private var working = false
    @State private var errorMessage: String?

    private var destinations: [HouseholdList] {
        store.sharedShows.lists.filter { $0.id != source.id }
    }

    var body: some View {
        ThemedList {
            Section(programme.show.title) {
                Button("Return to My Shows", systemImage: "tv") {
                    destination = nil
                    confirming = true
                }
                Text("Keep your personal Trakt history. To use the shared progress instead, choose Match my progress to shared progress at the top of the shared list before moving it.")
                    .font(.footnote).foregroundStyle(Color.readableSecondary)
            }
            Section("Move to another shared list") {
                ForEach(destinations) { list in
                    let alreadyAdded = list.programmes.contains { $0.id == programme.id }
                    Button {
                        destination = list
                        confirming = true
                    } label: {
                        VStack(alignment: .leading) {
                            Text(list.name)
                            if alreadyAdded {
                                Text("Already contains this programme").font(.caption).foregroundStyle(Color.readableSecondary)
                            }
                        }
                    }
                    .disabled(alreadyAdded)
                }
                if destinations.isEmpty {
                    Text("Create another list in Shared Shows first.")
                        .foregroundStyle(Color.readableSecondary)
                }
            }
            if working { ProgressView("Moving programme…").centeredProgressMessage() }
            if let errorMessage { Text(errorMessage).foregroundStyle(Color.readableSecondary) }
        }
        .disabled(working || store.busy)
        .navigationTitle("Move programme")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }.disabled(working)
            }
        }
        .interactiveDismissDisabled(working)
        .confirmationDialog("Remove from this list for everyone?", isPresented: $confirming, titleVisibility: .visible) {
            Button(destination == nil ? "Return to My Shows" : "Move to selected list", role: .destructive) {
                Task { await move() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if let destination {
                Text("This removes the programme from \(source.name) for everyone and shares its watched and skipped progress with everyone in \(destination.name). Personal Trakt histories are kept.")
            } else {
                Text("This removes the programme from \(source.name) for everyone and adds it to your My Shows. This list’s viewing history is kept in case you add it back. Your personal Trakt history and copies in other shared lists are unchanged.")
            }
        }
    }

    private func move() async {
        working = true
        errorMessage = nil
        defer { working = false }
        do {
            if let destination {
                try await store.sharedShows.move(programme, from: source, to: destination)
            } else {
                try await store.returnToMyShows(programme, from: source)
                await store.refresh(showIDs: [programme.id])
            }
            dismiss()
        } catch { errorMessage = error.localizedDescription }
    }
}

struct SharedProgrammePicker: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Show.title) private var shows: [Show]
    let list: HouseholdList
    var initialShow: RemoteShow? = nil
    @State private var kind: ManualMediaKind = .show
    @State private var movieResults: [ManualCandidate] = []
    @FocusState private var isSearchFocused: Bool
    @State private var query = ""
    @State private var results: [RemoteShow] = []
    @State private var working = false
    @State private var searching = false
    @State private var message: String?
    @State private var lastSelectedShowID: Int?
    @State private var selection: RemoteShow?
    @State private var remindersEnabled = false
    @State private var reminderTime = Date()

    private var existingIDs: Set<Int> {
        Set(store.sharedShows.lists.first(where: { $0.id == list.id })?.programmes.map(\.id) ?? [])
    }

    var body: some View {
        let personal = shows.filter { $0.isFollowing && !existingIDs.contains($0.traktID) }
        ThemedList {
            Section {
                Text("Moving a programme shares its current watched progress across every season. Your Trakt history stays intact. Other people choose whether to overwrite their own progress.")
                    .font(.subheadline).foregroundStyle(Color.readableSecondary)
            }
            NavigationLink {
                ManualProgrammeEditor(title: query, listID: list.id, kind: kind)
            } label: {
                Text("Add manual entry")
                    .foregroundStyle(.tint)
            }
            if working { ProgressView("Reading viewing history and sharing programme…").centeredProgressMessage() }
            if searching { ProgressView("Searching…").centeredProgressMessage() }
            if let message { Text(message).foregroundStyle(Color.readableSecondary) }
            if query.isEmpty && kind == .show {
                Section("Move from My Shows") {
                    ForEach(personal) { show in
                        Button {
                            lastSelectedShowID = show.traktID
                            selection = RemoteShow(title: show.title, year: nil, ids: IDs(trakt: show.traktID, tmdb: show.tmdbID, imdb: show.imdbID))
                        } label: {
                            HStack(spacing: 12) {
                                SharedPickerThumbnail(tmdbID: show.tmdbID, posterPath: show.posterPath)
                                Text(show.title).font(.headline)
                                Spacer(minLength: 0)
                            }
                        }
                        .modifier(ProgrammeSelectionHighlight(isSelected: lastSelectedShowID == show.traktID))
                    }
                }
            } else {
                Section("Search results") {
                    ForEach(movieResults) { movie in
                        SelectionNavigationLink {
                            ManualProgrammeEditor(listID: list.id, candidate: movie, kind: .movie)
                        } label: {
                            ManualCandidateRow(candidate: movie, kind: .movie)
                        }
                    }
                    ForEach(results) { show in
                        Button {
                            lastSelectedShowID = show.id
                            selection = show
                        } label: {
                            HStack(spacing: 12) {
                                SharedPickerThumbnail(tmdbID: show.ids.tmdb)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(show.title).font(.headline)
                                    if let year = show.year {
                                        Text(String(year)).font(.caption).foregroundStyle(Color.readableSecondary)
                                    }
                                }
                                Spacer(minLength: 0)
                                if existingIDs.contains(show.id) { Image(systemName: "checkmark") }
                            }
                        }
                        .modifier(ProgrammeSelectionHighlight(isSelected: lastSelectedShowID == show.id))
                        .disabled(existingIDs.contains(show.id))
                    }
                }
            }
        }
        .disabled(working || store.busy)
        .navigationTitle("Add shared programmes")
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
            }
            .padding(.horizontal)
            .padding(.vertical, 12)
            .background(.bar)
        }
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.disabled(working) } }
        .interactiveDismissDisabled(working)
        .task { if let initialShow, !existingIDs.contains(initialShow.id) { selection = initialShow } }
        .task(id: query + "|" + kind.rawValue) {
            let searchQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
            results = []
            movieResults = []
            message = nil
            searching = false
            guard searchQuery.count >= 2 else { return }
            defer {
                // A superseded request must not hide the new request's spinner.
                if !Task.isCancelled { searching = false }
            }
            do {
                try await Task.sleep(for: .milliseconds(350))
                searching = true
                let service = TraktService(auth: store.auth)
                if kind == .movie {
                    let found = try await service.searchManual(searchQuery, kind: .movie)
                    try Task.checkCancellation()
                    movieResults = found
                } else {
                    let found = try await service.search(searchQuery)
                    try Task.checkCancellation()
                    results = found
                }
                if results.isEmpty && movieResults.isEmpty {
                    message = "No matches found. You can still add a manual entry."
                }
            } catch {
                // URLSession cancellation is a URLError, not necessarily CancellationError.
                guard !Task.isCancelled,
                      !(error is CancellationError),
                      (error as? URLError)?.code != .cancelled else { return }
                message = error.localizedDescription
            }
        }
        .sheet(item: $selection) { show in
            NavigationStack {
                ThemedList {
                    Section {
                        Text(show.title).font(.headline)
                        Text("The programme will appear in this shared list instead of My Shows. Its current Trakt watched progress will be visible to everyone invited to the list.")
                    }
                    Section {
                        Toggle("Remind me on scheduled air dates", isOn: $remindersEnabled)
                        if remindersEnabled {
                            DatePicker("Reminder time", selection: $reminderTime, displayedComponents: .hourAndMinute)
                            Text("Remind me at this local time on each scheduled air date (note that reminders are personal to you).")
                                .font(.caption).foregroundStyle(Color.readableSecondary)
                        }
                    }
                    if working {
                        ProgressView("Sharing programme…").centeredProgressMessage()
                            .frame(maxWidth: .infinity, alignment: .center)
                            .multilineTextAlignment(.center)
                    }
                }
                .disabled(working)
                .navigationTitle("Add shared programme")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { selection = nil }.disabled(working)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Move to Shared Shows") { Task { await add(show) } }
                            .disabled(working)
                    }
                }
                .interactiveDismissDisabled(working)
                .onAppear {
                    let local = shows.first { $0.traktID == show.id }
                    remindersEnabled = local?.notificationsEnabled ?? false
                    let minutes = local?.reminderMinutes ?? 540
                    reminderTime = Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60,
                                                         second: 0, of: Date()) ?? Date()
                }
            }
        }
    }

    private func add(_ show: RemoteShow) async {
        working = true
        store.busy = true
        message = nil
        defer { working = false; store.busy = false; selection = nil }
        do {
            let service = TraktService(auth: store.auth)
            let account = try await service.accountID()
            let history = try await service.watchedShows().first { $0.show.id == show.id }
            let catalogue = try await service.episodes(showID: show.id)
            var episodes: [SharedEpisode] = []
            for season in history?.seasons ?? [] {
                for episode in season.episodes {
                    guard let remote = catalogue.first(where: { $0.season == season.number && $0.number == episode.number }) else {
                        throw APIError.message("A watched episode is missing from Trakt’s catalogue. Nothing has been moved. Please try again later.")
                    }
                    episodes.append(SharedEpisode(id: remote.ids.trakt, season: season.number, number: episode.number,
                                                  watchedAt: Dates.parse(episode.lastWatchedAt) ?? .distantPast))
                }
            }
            if remindersEnabled {
                guard try await Notifications.requestPermission() else {
                    throw APIError.message("Notifications are disabled. Enable them in iPhone Settings.")
                }
            }
            try await store.sharedShows.add(SharedProgramme(show: show, addedBy: account, episodes: episodes), to: list)
            guard store.settings.traktAccountID == account else { throw CancellationError() }
            store.sharedShows.showInMyShows(show.id, visible: false)
            let local = try store.prepareSharedReminderShow(show, episodes: catalogue)
            try store.saveSharedReminders(local, enabled: remindersEnabled, date: reminderTime)
            await store.reschedule()
            message = "\(show.title) added."
        } catch { message = error.localizedDescription }
    }
}

struct SharedHistoryImportView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let programmes: [SharedProgramme]

    init(programme: SharedProgramme) {
        programmes = [programme]
    }

    init(programmes: [SharedProgramme]) {
        self.programmes = programmes
    }

    private var selectionTitle: String {
        programmes.count == 1 ? programmes[0].show.title : "\(programmes.count) shared programmes"
    }
    @State private var confirming = false

    var body: some View {
        let importer = store.sharedHistoryImport
        ThemedList {
            Section {
                SharedHistoryImportHeader(selectionTitle: selectionTitle)
                    .padding(.vertical, 12)
            }
            if importer.preparing {
                Section {
                    VStack(spacing: 12) {
                        ProgressView("Comparing your progress…").font(.headline)
                        Text("Checking every season and special. Nothing changes until you confirm.")
                            .font(.subheadline).foregroundStyle(Color.readableSecondary)
                    }
                    .centeredProgressMessage()
                    .padding(.vertical, 8)
                }
            }
            if let preview = importer.preview {
                Section("Review your changes") {
                    SharedHistoryChangeSummary(preview: preview)
                    if !preview.changes.isEmpty {
                        SharedHistoryOverwriteNotice()
                        VStack(alignment: .leading, spacing: 16) {
                            Label("Allow at least \(max(1, Int(ceil(Double(preview.batches.count) * 1.1 / 60)))) min", systemImage: "clock")
                                .font(.subheadline.weight(.medium))
                            Text("Large libraries can take several minutes. Keep WatchMate open and connected. Network delays and Trakt limits may add time.")
                                .font(.caption).foregroundStyle(Color.readableSecondary)
                            Button(role: .destructive) { confirming = true } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "arrow.triangle.2.circlepath")
                                        .accessibilityHidden(true)
                                    Text("Use shared progress")
                                        .multilineTextAlignment(.center)
                                }
                                .font(.headline)
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.vertical, 6)
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        .padding(.vertical, 8)
                    }
                }
            }
            if importer.running {
                Section("Matching Trakt to shared progress") {
                    VStack(spacing: 16) {
                        Label("Matching your shared progress", systemImage: "arrow.triangle.2.circlepath")
                            .font(.headline)
                        Text("\(importer.completed) of \(importer.total)")
                            .font(.largeTitle.bold()).monospacedDigit()
                        ProgressView("Episodes updated", value: Double(importer.completed), total: Double(max(1, importer.total)))
                        if !importer.currentShowTitle.isEmpty {
                            Text(importer.currentShowTitle)
                                .font(.headline)
                        }
                        Text(importer.currentEpisode).font(.caption).foregroundStyle(Color.readableSecondary)
                        Text("Keep WatchMate open and connected to the internet.")
                            .font(.subheadline).foregroundStyle(Color.readableSecondary)
                        Button("Stop syncing", role: .cancel) { importer.cancel() }
                            .buttonStyle(.bordered)
                        Text("Stopping keeps changes already made. Review and sync again to finish.")
                            .font(.caption).foregroundStyle(Color.readableSecondary)
                    }
                    .centeredProgressMessage()
                    .padding(.vertical, 8)
                }
            }
            if !importer.status.isEmpty && !importer.preparing && !importer.running && importer.preview?.changes.isEmpty != true {
                Section {
                    Label(importer.status, systemImage: "info.circle")
                        .padding(.vertical, 8)
                }
            }
            if !importer.running && !importer.preparing {
                Section {
                    Button {
                        Task { await importer.prepare(programmes: programmes, store: store) }
                    } label: {
                        Label("Review changes again", systemImage: "arrow.clockwise")
                    }
                }
            }
        }
        .navigationTitle("Match shared progress")
        .navigationBarBackButtonHidden(importer.running || importer.preparing)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(importer.running ? "Syncing…" : "Done") { importer.preview = nil; dismiss() }
                    .disabled(importer.running || importer.preparing)
            }
        }
        .interactiveDismissDisabled(importer.running || importer.preparing)
        .task { if !PreviewEnvironment.isRunning, !importer.running { await importer.prepare(programmes: programmes, store: store) } }
        .alert("Replace your Trakt progress?", isPresented: $confirming) {
            Button("Use shared progress", role: .destructive) { importer.start(store: store) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your Trakt viewing history for \(selectionTitle) will be overwritten to match the shared progress. \(importer.preview?.watchCount ?? 0) episodes will be marked watched and \(importer.preview?.unwatchCount ?? 0) will be marked unwatched. This cannot be automatically undone.")
        }
    }
}

private struct SharedHistoryImportHeader: View {
    @Environment(\.themeAccent) private var accent
    let selectionTitle: String

    var body: some View {
        VStack(spacing: 18) {
            HStack(spacing: 20) {
                Image(systemName: "person.2.fill")
                    .padding(18)
                    .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 22))
                Image(systemName: "arrow.right")
                    .font(.title3.weight(.semibold))
                Image(systemName: "play.rectangle.fill")
                    .padding(18)
                    .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 22))
            }
            .font(.largeTitle)
            .foregroundStyle(accent)
            .accessibilityHidden(true)

            VStack(spacing: 8) {
                Text("Get on the same episode")
                    .font(.title2.bold())
                Text(selectionTitle)
                    .font(.headline).foregroundStyle(accent)
                Text("Match your Trakt viewing history to the shared progress.")
                    .font(.subheadline).foregroundStyle(Color.readableSecondary)
            }
            .multilineTextAlignment(.center)

            Label("Shared progress → Your Trakt", systemImage: "arrow.triangle.2.circlepath")
                .font(.caption.weight(.semibold))
                .foregroundStyle(accent)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(accent.opacity(0.10), in: Capsule())
        }
        .frame(maxWidth: .infinity)
    }
}

private struct SharedHistoryChangeSummary: View {
    let preview: SharedHistoryPreview

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if preview.changes.isEmpty {
                Label("You're in sync", systemImage: "checkmark.circle.fill")
                    .font(.title3.bold())
                Text("Your Trakt viewing history matches the shared progress. There's nothing to change.")
                    .font(.subheadline).foregroundStyle(Color.readableSecondary)
            } else {
                Text("Here's what will change")
                    .font(.headline)
                SharedHistoryChangesDisclosure(changes: preview.changes, watched: true,
                                               title: "Mark watched", symbol: "checkmark.circle.fill", color: .green)
                SharedHistoryChangesDisclosure(changes: preview.changes, watched: false,
                                               title: "Mark unwatched", symbol: "arrow.uturn.backward.circle.fill", color: .orange)
            }
            Label("\(preview.existingCount) currently watched on Trakt", systemImage: "clock.arrow.circlepath")
                .font(.subheadline).foregroundStyle(Color.readableSecondary)
            Text("Includes all seasons and specials for your selection.")
                .font(.caption).foregroundStyle(Color.readableSecondary)
        }
        .padding(.vertical, 8)
    }
}

private struct SharedHistoryChangesDisclosure: View {
    let changes: [SharedHistoryChange]
    let title: LocalizedStringKey
    let symbol: String
    let color: Color

    init(changes: [SharedHistoryChange], watched: Bool, title: LocalizedStringKey, symbol: String, color: Color) {
        self.changes = changes.filter { $0.watched == watched }
        self.title = title
        self.symbol = symbol
        self.color = color
    }

    var body: some View {
        if changes.isEmpty {
            SharedHistoryCountRow(count: 0, title: title, symbol: symbol, color: color)
        } else {
            DisclosureGroup {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(changes) { change in
                        VStack(alignment: .leading, spacing: 4) {
                            if let showTitle = change.showTitle {
                                Text(showTitle).font(.subheadline.weight(.semibold))
                            }
                            Text("S\(change.episode.season) E\(change.episode.number)")
                                .font(.subheadline).monospacedDigit()
                            if let episodeTitle = change.episodeTitle, !episodeTitle.isEmpty {
                                Text(episodeTitle).font(.caption).foregroundStyle(Color.readableSecondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.vertical, 8)
            } label: {
                SharedHistoryCountRow(count: changes.count, title: title, symbol: symbol, color: color)
            }
        }
    }
}

private struct SharedHistoryCountRow: View {
    let count: Int
    let title: LocalizedStringKey
    let symbol: String
    let color: Color

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(count, format: .number)
                    .font(.title.bold()).monospacedDigit()
                Text(title).font(.subheadline.weight(.medium))
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }
}

private struct SharedHistoryOverwriteNotice: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("This replaces your progress", systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
            Text("Episodes watched beyond the shared progress will become unwatched. Their Trakt watch history, including repeat watches, will be removed.")
                .font(.subheadline).foregroundStyle(Color.readableSecondary)
            Text("This cannot be automatically undone.")
                .font(.subheadline.weight(.semibold))
        }
        .padding(.vertical, 8)
    }
}


struct MoveToSharedListView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let show: Show

    var body: some View {
        ThemedList {
            Section("Choose a shared list") {
                ForEach(store.sharedShows.lists) { list in
                    SelectionNavigationLink(list.name) {
                        SharedProgrammePicker(list: list, initialShow: RemoteShow(title: show.title, year: nil,
                                                                                ids: IDs(trakt: show.traktID, tmdb: show.tmdbID, imdb: show.imdbID)))
                    }
                }
            }
            if store.sharedShows.lists.isEmpty {
                Text("Create a list in Shared Shows first, then move this programme into it.")
            }
        }
        .navigationTitle("Move to Shared Shows")
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .task { await store.sharedShows.refresh() }
    }
}

struct SharedHistoryInboxView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var offers: [SharedHistoryOffer] = []
    @State private var selectedProgrammes: [SharedProgramme] = []
    @State private var showingReview = false
    private let previewOffers: [SharedHistoryOffer]?

    init(previewOffers: [SharedHistoryOffer]? = nil) {
        self.previewOffers = previewOffers
    }

    var body: some View {
        ThemedList {
            if offers.isEmpty {
                ContentUnavailableView("You're all caught up", systemImage: "checkmark.circle",
                                       description: Text("You can sync later from Shared Shows."))
            } else {
                Section {
                    SharedHistoryInboxHeader(count: offers.count) {
                        review(offers)
                    }
                    .disabled(store.busy)
                }
                Section {
                    ForEach(offers) { offer in
                        SharedHistoryOfferRow(offer: offer) {
                            review([offer])
                        } keepHistory: {
                            store.sharedShows.review(offer)
                            offers.removeAll { $0.id == offer.id }
                        }
                        .disabled(store.busy)
                    }
                } header: {
                    Text("Or choose individually")
                } footer: {
                    Text("Using shared progress replaces your Trakt viewing history to match the shared list. You'll review changes before confirming.")
                }
            }
        }
        .navigationTitle("Match shared progress")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $showingReview) {
            SharedHistoryImportView(programmes: selectedProgrammes)
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }.disabled(store.sharedHistoryImport.running || store.sharedHistoryImport.preparing)
            }
        }
        .interactiveDismissDisabled(store.sharedHistoryImport.running || store.sharedHistoryImport.preparing)
        .onAppear { offers = previewOffers ?? store.sharedShows.historyOffers }
    }

    private func review(_ selection: [SharedHistoryOffer]) {
        selectedProgrammes = selection.map(\.programme)
        for offer in selection {
            store.sharedShows.review(offer)
        }
        showingReview = true
    }
}

private struct SharedHistoryInboxHeader: View {
    @Environment(\.themeAccent) private var accent
    let count: Int
    let syncAll: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "person.2.fill")
                .font(.largeTitle)
                .foregroundStyle(accent)
                .padding(18)
                .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 22))
                .accessibilityHidden(true)
            VStack(spacing: 6) {
                Text("Watch together")
                    .font(.title2.bold())
                Text("Match your Trakt viewing history to the shared progress for \(count) programmes.")
                    .font(.subheadline)
                    .foregroundStyle(Color.readableSecondary)
            }
            .multilineTextAlignment(.center)
            Button(action: syncAll) {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .accessibilityHidden(true)
                    Text("Use shared progress for all")
                        .multilineTextAlignment(.center)
                    // Balance the icon so the title stays centered in the button.
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .hidden()
                        .accessibilityHidden(true)
                }
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityHint("Review changes for all shared programmes.")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }
}

private struct SharedHistoryOfferRow: View {
    let offer: SharedHistoryOffer
    let sync: () -> Void
    let keepHistory: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                SharedPickerThumbnail(tmdbID: offer.programme.show.ids.tmdb)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(offer.programme.show.title)
                        .font(.headline)
                    Text(offer.listName)
                        .font(.caption)
                        .foregroundStyle(Color.readableSecondary)
                    Label("\(offer.programme.episodes.count) watched", systemImage: "checkmark.circle")
                        .font(.caption)
                        .foregroundStyle(Color.readableSecondary)
                }
            }
            .accessibilityElement(children: .combine)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    SharedHistoryOfferActions(sync: sync, keepHistory: keepHistory)
                }
                VStack(alignment: .leading, spacing: 8) {
                    SharedHistoryOfferActions(sync: sync, keepHistory: keepHistory)
                }
            }
        }
        .padding(.vertical, 6)
    }
}

private struct SharedHistoryOfferActions: View {
    let sync: () -> Void
    let keepHistory: () -> Void

    var body: some View {
        Button("Use shared progress", systemImage: "arrow.triangle.2.circlepath", action: sync)
            .buttonStyle(.bordered)
        Button("Keep my progress", action: keepHistory)
            .buttonStyle(.borderless)
    }
}

#if DEBUG

#Preview("Shared Shows") {
    PreviewHost { data in
        NavigationStack { SharedShowsView() }
    }
}

#Preview("Household list") {
    PreviewHost { data in
        NavigationStack { HouseholdListView(listID: data.list.id) }
    }
}

#Preview("Shared programme row") {
    PreviewHost { data in
        List { SharedProgrammeRow(list: data.list, programme: data.programme) }
    }
}

#Preview("Move shared programme") {
    PreviewHost { data in
        NavigationStack { MoveSharedProgrammeView(programme: data.programme, source: data.list) }
    }
}

#Preview("Programme picker") {
    PreviewHost { data in
        NavigationStack { SharedProgrammePicker(list: data.list) }
    }
}

#Preview("Import history") {
    PreviewHost { data in
        NavigationStack { SharedHistoryImportView(programme: data.programme) }
    }
}

#Preview("Move to shared list") {
    PreviewHost { data in
        NavigationStack { MoveToSharedListView(show: data.show) }
    }
}

#Preview("History inbox") {
    PreviewHost { data in
        NavigationStack { SharedHistoryInboxView(previewOffers: data.historyOffers) }
    }
}

#Preview("History inbox — All caught up") {
    PreviewHost { _ in
        NavigationStack { SharedHistoryInboxView(previewOffers: []) }
    }
}
#endif

private struct SharedPickerThumbnail: View {
    @Environment(AppStore.self) private var store
    let tmdbID: Int?
    var posterPath: String? = nil
    @State private var fetchedPath: String?

    var body: some View {
        PosterImageView(posterPath: posterPath ?? fetchedPath, width: 40)
            .task(id: tmdbID) {
                fetchedPath = nil
                guard posterPath == nil, !PreviewEnvironment.isRunning,
                      let tmdbID, store.catalogue.configured else { return }
                let path = try? await store.catalogue.posterPath(tmdbID: tmdbID)
                guard !Task.isCancelled else { return }
                fetchedPath = path
            }
    }
}
