import SwiftUI

struct ManualProgrammeEditor: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var listID: String?
    @State private var entry: ManualProgramme
    @State private var start: Date
    @State private var season = 1
    @State private var firstEpisode = 1
    @State private var count = 1
    @State private var intervalDays = 7
    @State private var saving = false
    @State private var message: String?
    private let existing: Bool

    init(title: String = "", date: Date = Date(), listID: String? = nil, entry: ManualProgramme? = nil,
         candidate: ManualCandidate? = nil, kind: ManualMediaKind = .show) {
        self.listID = listID
        var seed = ManualProgramme(title: candidate?.title ?? title, kind: kind)
        seed.traktID = candidate?.traktID
        seed.tmdbID = candidate?.tmdbID
        seed.year = candidate?.year
        _entry = State(initialValue: entry ?? seed)
        _start = State(initialValue: date)
        existing = entry != nil
    }

    var body: some View {
        ThemedForm {
            Section {
                ManualFeatureHeader(title: existing ? "Your schedule" : "Plan your next watch",
                    subtitle: "Keep a place for a release, even before its dates arrive on Trakt.",
                    systemImage: "calendar.badge.plus", iconBesideTitle: true)
            }
            Section("Programme") {
                TextField("Title", text: $entry.title)
                Picker("Type", selection: $entry.kind) {
                    Text("TV show").tag(ManualMediaKind.show)
                    Text("Movie").tag(ManualMediaKind.movie)
                }
                .disabled(existing || entry.traktID != nil)
                TextField("Notes or source of the date", text: $entry.notes, axis: .vertical)
            }
            if !existing {
                ManualScheduleFields(kind: entry.kind, start: $start, season: $season,
                                     firstEpisode: $firstEpisode, count: $count, intervalDays: $intervalDays)
            } else {
                Section("Scheduled releases") {
                    ForEach($entry.episodes) { $release in
                        VStack(alignment: .leading) {
                            Text(release.title)
                            DatePicker("Your date", selection: Binding(
                                get: { ManualSchedule.date(release.manualDay) ?? Date() },
                                set: { release.manualDay = ManualSchedule.day($0) }
                            ), displayedComponents: .date)
                            if let day = release.catalogueDay {
                                Text("Trakt date: \(day)").font(.caption)
                                Toggle("Use Trakt date", isOn: $release.useCatalogueDate)
                            }
                        }
                    }
                }
            }
            Section {
                Toggle("Check Trakt automatically", isOn: $entry.automaticChecks)
            } footer: {
                Text("Checks at most once a day while WatchMate is active. Possible title matches need your review. Your dates remain until you choose Trakt’s dates.")
            }
            if let message { Text(message).foregroundStyle(.red) }
        }
        .navigationTitle(existing ? "Edit manual entry" : "Add manual entry")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(saving) }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { Task { await save() } }
                    .disabled(saving || entry.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .interactiveDismissDisabled(saving)
    }

    private func save() async {
        let session = store.manualLibrary.session
        saving = true
        defer { saving = false }
        do {
            var saved = entry
            saved.title = entry.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !existing {
                saved.episodes = try ManualSchedule.releases(start: start, season: entry.kind == .movie ? 0 : season,
                    firstEpisode: firstEpisode, count: entry.kind == .movie ? 1 : count,
                    intervalDays: intervalDays)
                if entry.kind == .movie { saved.episodes[0].title = "Movie release" }
            }
            if !existing, saved.traktID != nil {
                saved = try await store.checkManual(saved)
                if !store.settings.demoMode, let tmdbID = saved.tmdbID {
                    saved.posterPath = try? await store.catalogue.manualPoster(tmdbID: tmdbID, kind: saved.kind)
                }
            }
            try store.validateManualSession(session)
            try await store.saveManual(saved, listID: listID, expectedRevision: existing ? entry.revision : nil)
            dismiss()
        } catch { message = error.localizedDescription }
    }
}

private struct ManualScheduleFields: View {
    let kind: ManualMediaKind
    @Binding var start: Date
    @Binding var season: Int
    @Binding var firstEpisode: Int
    @Binding var count: Int
    @Binding var intervalDays: Int

    var body: some View {
        Section("Schedule") {
            DatePicker(kind == .movie ? "Release date" : "First release", selection: $start, displayedComponents: .date)
            if kind == .show {
                Stepper("Season \(season)", value: $season, in: 0...100)
                Stepper("Starting episode \(firstEpisode)", value: $firstEpisode, in: 1...1000)
                Stepper(value: $count, in: 1...100) {
                    Text("^[\(count) episode](inflect: true)")
                }
                Picker("Repeat", selection: $intervalDays) {
                    Text("All on the same day").tag(0)
                    Text("Daily").tag(1)
                    Text("Weekly").tag(7)
                    Text("Every two weeks").tag(14)
                }
            }
        }
    }
}

struct ManualProgrammeRow: View {
    let entry: ManualProgramme
    var subtitle: String?

    var body: some View {
        HStack(spacing: 12) {
            ManualArtwork(entry: entry, width: 40)
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.title).font(.headline)
                Label(entry.kind == .movie ? "Movie" : "Manual schedule", systemImage: entry.kind == .movie ? "film" : "calendar")
                    .font(.caption).foregroundStyle(Color.readableSecondary)
                if let subtitle { Text(subtitle).font(.caption) }
                if entry.traktID != nil { Text("Linked to Trakt").font(.caption).foregroundStyle(Color.readableSecondary) }
            }
        }
    }
}

struct ManualEntriesSection: View {
    var onSelectReview: (() -> Void)?

    var body: some View {
        Section {
            Group {
                if let onSelectReview {
                    Button(action: onSelectReview) {
                        reviewLabel
                    }
                } else {
                    NavigationLink {
                        ManualEntriesView()
                    } label: {
                        reviewLabel
                    }
                }
            }
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
            .alignmentGuide(.listRowSeparatorTrailing) { $0[.trailing] }
        } header: {
            Text("Manual entries")
        }
    }

    private var reviewLabel: some View {
        Text("Review manual entries")
            .foregroundStyle(.tint)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ManualEntryRows: View {
    let entries: [ManualProgramme]
    var listID: String?
    var onSelectEntry: ((UUID) -> Void)?

    var body: some View {
        ForEach(entries) { entry in
            Group {
                if let onSelectEntry {
                    Button { onSelectEntry(entry.id) } label: {
                        ManualProgrammeRow(entry: entry)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else {
                    NavigationLink {
                        ManualProgrammeDetailView(id: entry.id, listID: listID)
                    } label: {
                        ManualProgrammeRow(entry: entry)
                    }
                }
            }
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
            .alignmentGuide(.listRowSeparatorTrailing) { $0[.trailing] }
        }
    }
}

struct ManualEntriesView: View {
    @Environment(AppStore.self) private var store
    @State private var adding = false

    var body: some View {
        let locations = store.manualReviewLocations
        ThemedList {
            Section {
                ManualFeatureHeader(title: "Review manual entries",
                    subtitle: "Review manual entries from My Shows and all your shared lists. Find Trakt matches and keep your dates up to date.",
                    systemImage: "calendar.badge.clock")
                Button("Check all on Trakt", systemImage: "arrow.clockwise") {
                    Task { await store.manualLibrary.checkAll(store: store, automatic: false) }
                }
                .buttonStyle(WatchActionButtonStyle())
                .disabled(store.manualLibrary.checking || (!store.connected && !store.settings.demoMode))
                if let error = store.manualLibrary.loadError { Text(error).foregroundStyle(.red) }
            }
            if locations.isEmpty {
                ContentUnavailableView("No manual entries", systemImage: "calendar.badge.plus",
                                       description: Text("Add a show or movie and the release date you heard about."))
            }
            ForEach(locations) { location in
                SelectionNavigationLink {
                    ManualProgrammeDetailView(id: location.programme.id, listID: location.listID)
                } label: {
                    ManualProgrammeRow(entry: location.programme,
                        subtitle: location.listID.flatMap { id in store.sharedShows.lists.first { $0.id == id }?.name } ?? "My Shows")
                }
                .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
                .alignmentGuide(.listRowSeparatorTrailing) { $0[.trailing] }
            }
        }
        .disabled(store.manualLibrary.checking)
        .accessibilityHidden(store.manualLibrary.checking)
        .overlay {
            if store.manualLibrary.checking {
                ProgressView("Checking entries…")
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityAddTraits(.isModal)
            }
        }
        .navigationTitle("Review manual entries")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Add manual entry", systemImage: "plus") { adding = true } }
        .sheet(isPresented: $adding) { NavigationStack { ManualProgrammeEditor() } }
    }
}

struct ManualProgrammeDetailView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    var listID: String?
    @State private var editing = false
    @State private var searching = false
    @State private var working = false
    @State private var removing = false
    @State private var message: String?
    @State private var imdbURL: URL?
    @State private var episodeIMDbURLs: [Int: URL] = [:]

    var body: some View {
        let entry = store.manualProgramme(id: id, listID: listID)
        ThemedList {
            if let entry {
                Section {
                    ManualProgrammeSummary(entry: entry)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .listRowInsets(EdgeInsets())
                        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] + 16 }
                        .alignmentGuide(.listRowSeparatorTrailing) { $0[.trailing] - 16 }
                    if let imdbURL {
                        Link(destination: imdbURL) {
                            Label(entry.kind == .movie ? "View movie on IMDb" : "View show on IMDb",
                                  systemImage: "arrow.up.right.square")
                        }
                    }
                    Button("Edit dates and details", systemImage: "slider.horizontal.3") { editing = true }
                }
                if !entry.notes.isEmpty {
                    Section("Notes") { Text(entry.notes).font(.subheadline) }
                }
                Section("Trakt") {
                    Button(entry.traktID == nil ? "Find on Trakt" : "Review Trakt match", systemImage: "magnifyingglass") { searching = true }
                    Button("Check Trakt now", systemImage: "arrow.clockwise") {
                        run {
                            let checked = try await store.checkManual(entry)
                            try await store.finishManualCheck(checked, original: entry, listID: listID)
                        }
                    }
                    if let checked = entry.lastChecked { Text("Last checked \(checked.formatted())").font(.caption) }
                    if let status = entry.checkMessage { Text(status).font(.caption) }
                    if entry.episodes.contains(where: { $0.watchedAt != nil && $0.traktID != nil && (!$0.historySynced || listID != nil) }) {
                        Button("Copy watched progress to my Trakt history") {
                            run { try await store.transferManualHistory(entry, listID: listID) }
                        }
                    }
                }
                Section("Schedule") {
                    ForEach(entry.episodes) { release in
                        ManualReleaseRow(entry: entry, release: release, listID: listID,
                                         imdbURL: release.traktID.flatMap { episodeIMDbURLs[$0] },
                                         working: $working, message: $message)
                    }
                }
                if listID == nil && !store.sharedShows.lists.isEmpty {
                    Section("Shared lists") {
                        ForEach(store.sharedShows.lists) { list in
                            Button("Move to \(list.name)") {
                                run {
                                    try await store.moveManual(entry, to: list.id)
                                    dismiss()
                                }
                            }
                        }
                    }
                }
                Section {
                    Button(entry.isTrackedMovie ? "Remove movie" : "Remove manual entry", role: .destructive) { removing = true }
                }
            }
            if let message { Text(message).foregroundStyle(Color.readableSecondary) }
        }
        .disabled(working)
        .task(id: entry?.traktID) {
            await resolveIMDbURL(for: entry)
        }
        .navigationTitle(entry?.title ?? "Manual entry")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $editing) {
            if let entry { NavigationStack { ManualProgrammeEditor(listID: listID, entry: entry) } }
        }
        .sheet(isPresented: $searching) {
            if let entry { NavigationStack { ManualMatchView(entry: entry, listID: listID) } }
        }
        .confirmationDialog(listID != nil ? "Remove this entry from the shared list?" : (entry?.isTrackedMovie == true ? "Remove this movie?" : "Remove this entry and its manual schedule?"), isPresented: $removing, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                guard var entry else { return }
                entry.deleted = true
                run {
                    try await store.saveManual(entry, listID: listID, expectedRevision: entry.revision)
                    dismiss()
                }
            }
        } message: {
            Text(listID == nil
                 ? "Trakt viewing history is kept."
                 : "This removes the entry for everyone in this list. If it is in no other shared lists, it returns to My Shows. Trakt viewing history is kept.")
        }
    }

    private func resolveIMDbURL(for entry: ManualProgramme?) async {
        imdbURL = nil
        episodeIMDbURLs = [:]
        guard let entry, let traktID = entry.traktID else { return }
        if entry.kind == .show, let show = try? store.show(id: traktID) {
            imdbURL = show.imdbURL
            episodeIMDbURLs = Dictionary(show.episodes.compactMap { episode in
                episode.imdbURL.map { (episode.traktID, $0) }
            }, uniquingKeysWith: { first, _ in first })
        }
        guard !PreviewEnvironment.isRunning, !store.settings.demoMode else { return }
        let service = TraktService(auth: store.auth)
        let url: URL?
        if entry.kind == .show {
            if let episodes = try? await service.episodes(showID: traktID), !Task.isCancelled {
                episodeIMDbURLs.merge(Dictionary(episodes.compactMap { episode in
                    episode.ids.imdbURL.map { (episode.ids.trakt, $0) }
                }, uniquingKeysWith: { first, _ in first })) { current, _ in current }
            }
            if let imdbURL {
                url = imdbURL
            } else {
                url = try? await service.show(showID: traktID).ids.imdbURL
            }
        } else {
            url = try? await service.manualMovie(id: traktID).ids.imdbURL
        }
        guard !Task.isCancelled else { return }
        imdbURL = url
    }

    private func run(_ action: @escaping () async throws -> Void) {
        working = true
        Task {
            defer { working = false }
            do { try await action() }
            catch { message = error.localizedDescription }
        }
    }
}

private struct ManualReleaseRow: View {
    @Environment(AppStore.self) private var store
    let entry: ManualProgramme
    let release: ManualRelease
    let listID: String?
    var imdbURL: URL? = nil
    @Binding var working: Bool
    @Binding var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(entry.kind == .movie ? release.title : "S\(release.season) E\(release.number) · \(release.title)")
                .font(.headline)
            if let date = release.date {
                Label { Text(date, format: .dateTime.day().month().year()) } icon: { Image(systemName: "calendar") }
                    .font(.subheadline).foregroundStyle(.tint)
            }
            if let day = release.catalogueDay, day != release.manualDay {
                Text("Trakt: \(day) · Your date: \(release.manualDay)").font(.caption)
            }
            Text(release.traktID == nil ? "Tracked manually" : "Matched to Trakt").font(.caption).foregroundStyle(Color.readableSecondary)
            if let imdbURL, entry.kind == .show {
                Link(destination: imdbURL) {
                    Label("View episode on IMDb", systemImage: "arrow.up.right.square")
                }
            }
            Button(release.watchedAt == nil ? "Mark watched" : "Mark unwatched",
                   systemImage: release.watchedAt == nil ? "circle" : "checkmark.circle.fill") {
                working = true
                Task {
                    defer { working = false }
                    do { try await store.setManualWatched(entry, releaseID: release.id, watched: release.watchedAt == nil, listID: listID) }
                    catch { message = error.localizedDescription }
                }
            }
            .buttonStyle(WatchActionButtonStyle(isSecondary: release.watchedAt != nil))
        }
        .padding(.vertical, 4)
    }
}

struct ManualMatchView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let entry: ManualProgramme
    var listID: String?
    @State private var query: String
    @State private var results: [ManualCandidate]
    @State private var selected: ManualCandidate?
    @State private var working = false
    @State private var message: String?

    init(entry: ManualProgramme, listID: String?) {
        self.entry = entry
        self.listID = listID
        _query = State(initialValue: entry.title)
        _results = State(initialValue: entry.candidates)
    }

    var body: some View {
        ThemedList {
            Section {
                ManualProgrammeRow(entry: entry)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .listRowInsets(EdgeInsets())
                    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] + 16 }
                    .alignmentGuide(.listRowSeparatorTrailing) { $0[.trailing] - 16 }
                Text(entry.kind == .show ? "Choose the correct title and year. The Trakt show replaces this manual entry." : "Choose the correct title and year. Your dates and watched progress stay with this entry.")
                    .font(.subheadline).foregroundStyle(Color.readableSecondary)
            }
            if working { ProgressView("Checking Trakt…") }
            if let message { Text(message).foregroundStyle(Color.readableSecondary) }
            ForEach(results) { candidate in
                Button {
                    selected = candidate
                } label: {
                    ManualCandidateRow(candidate: candidate, kind: entry.kind)
                }
                .disabled(working)
            }
        }
        .navigationTitle(entry.kind == .movie ? "Find movie" : "Find show")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query)
        .task(id: query) {
            do {
                try await Task.sleep(for: .milliseconds(400))
                guard query.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2 else { results = []; return }
                let found = store.settings.demoMode || PreviewEnvironment.isRunning
                    ? ManualDemoData.checked(ManualProgramme(title: query, kind: entry.kind)).candidates
                    : try await TraktService(auth: store.auth).searchManual(query, kind: entry.kind)
                try Task.checkCancellation()
                results = found
                message = found.isEmpty ? "No matches. Try another title or keep tracking manually." : nil
            } catch {
                if !Task.isCancelled { message = error.localizedDescription }
            }
        }
        .toolbar { Button("Done") { dismiss() }.disabled(working) }
        .confirmationDialog("Link this Trakt title?", isPresented: Binding(
            get: { selected != nil }, set: { if !$0 { selected = nil } }
        ), titleVisibility: .visible) {
            if let selected {
                Button("Link \(selected.title)") {
                    working = true
                    Task {
                        defer { working = false }
                        do {
                            try await store.linkManual(entry, candidate: selected, listID: listID)
                            dismiss()
                        } catch { message = error.localizedDescription }
                    }
                }
            }
        } message: {
            Text(entry.kind == .show
                 ? "Check the title and year carefully. The manual entry and its dates will be removed. Watched episodes that match Trakt can be transferred; existing shared show progress is kept."
                 : "Check the title and year carefully. Your manual schedule will be matched by season and episode number.")
        }
    }
}


/// Uses the same poster proportions and accent as programme rows throughout the app.
struct ManualArtwork: View {
    @Environment(\.themeAccent) private var accent
    let entry: ManualProgramme
    let width: CGFloat

    var body: some View {
        if let path = entry.posterPath {
            PosterImageView(posterPath: path, width: width)
        } else {
            RoundedRectangle(cornerRadius: 8)
                .fill(accent.opacity(0.12))
                .overlay {
                    Image(systemName: entry.kind == .movie ? "film" : "tv")
                        .font(.system(size: width * 0.4, weight: .light))
                        .foregroundStyle(accent)
                }
                .frame(width: width, height: width * 1.5)
                .accessibilityHidden(true)
        }
    }
}

struct ManualFeatureHeader: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    let systemImage: String
    var iconBesideTitle = false

    var body: some View {
        let headingLayout = iconBesideTitle
            ? AnyLayout(HStackLayout(alignment: .center, spacing: 10))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 10))

        VStack(alignment: .leading, spacing: 10) {
            headingLayout {
                Image(systemName: systemImage)
                    .font(.title).foregroundStyle(.tint).accessibilityHidden(true)
                Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            }
            Text(subtitle).font(.subheadline).foregroundStyle(Color.readableSecondary)
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ManualProgrammeSummary: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let entry: ManualProgramme

    var body: some View {
        let watched = entry.episodes.filter { $0.watchedAt != nil }.count
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
        layout {
            ManualArtwork(entry: entry, width: 96)
            VStack(alignment: .leading, spacing: 8) {
                Text(entry.title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Label(entry.kind == .movie ? "Movie" : "TV show",
                      systemImage: entry.kind == .movie ? "film" : "tv")
                    .font(.subheadline).foregroundStyle(Color.readableSecondary)
                Text("\(watched) of \(entry.episodes.count) watched").foregroundStyle(.tint)
                if !entry.episodes.isEmpty {
                    ProgressView(value: Double(watched), total: Double(entry.episodes.count))
                        .accessibilityLabel("Watched progress")
                }
                Label(entry.traktID == nil ? "Tracked manually" : "Linked to Trakt",
                      systemImage: entry.traktID == nil ? "calendar" : "link")
                    .font(.caption).foregroundStyle(Color.readableSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 4)
    }
}

struct ManualCandidateRow: View {
    let candidate: ManualCandidate
    let kind: ManualMediaKind

    var body: some View {
        HStack(spacing: 12) {
            ManualArtwork(entry: ManualProgramme(title: candidate.title, kind: kind), width: 40)
            VStack(alignment: .leading, spacing: 4) {
                Text(candidate.title).font(.headline).foregroundStyle(Color.primary)
                if let year = candidate.year {
                    Text(String(year)).font(.subheadline).foregroundStyle(Color.readableSecondary)
                }
                Text("Trakt match").font(.caption).foregroundStyle(.tint)
            }
        }
        .padding(.vertical, 2)
    }
}

#if DEBUG
#Preview("Add a weekly manual entry") {
    PreviewHost { _ in NavigationStack { ManualProgrammeEditor(title: "The Harbour Files") } }
}
#Preview("Add a movie date") {
    PreviewHost { _ in NavigationStack { ManualProgrammeEditor(title: "A Night on Europa", kind: .movie) } }
}
#Preview("Edit conflicting dates") {
    PreviewHost { _ in NavigationStack { ManualProgrammeEditor(entry: ManualDemoData.entries()[1]) } }
}
#Preview("Manual entries and bulk review") {
    PreviewHost { _ in NavigationStack { ManualEntriesView() } }
}
#Preview("Manual programme details") {
    PreviewHost { data in
        if let entry = data.store.manualLibrary.entries.first {
            NavigationStack { ManualProgrammeDetailView(id: entry.id) }
        }
    }
}
#Preview("Shared manual entry details") {
    PreviewHost { data in
        if let entry = data.list.manualProgrammes.first {
            NavigationStack { ManualProgrammeDetailView(id: entry.id, listID: data.list.id) }
        }
    }
}
#Preview("Possible Trakt matches") {
    PreviewHost { _ in NavigationStack { ManualMatchView(entry: ManualDemoData.entries()[0], listID: nil) } }
}
#Preview("Manual entry row at large text") {
    PreviewHost { _ in
        ManualProgrammeRow(entry: ManualDemoData.entries()[0], subtitle: "10 weekly episodes")
            .padding().environment(\.dynamicTypeSize, .accessibility3)
    }
}
#Preview("Weekly schedule fields") {
    ThemedForm {
        ManualScheduleFields(kind: .show, start: .constant(Date()), season: .constant(2),
                             firstEpisode: .constant(1), count: .constant(10), intervalDays: .constant(7))
    }
}
#Preview("Manual artwork and summaries") {
    PreviewHost { _ in
        ThemedList {
            ManualProgrammeSummary(entry: ManualDemoData.shared())
            ManualProgrammeSummary(entry: ManualDemoData.entries()[1])
            ManualCandidateRow(candidate: ManualDemoData.entries()[0].candidates[0], kind: .show)
        }
    }
}
#Preview("Watched manual release") {
    PreviewHost { _ in
        let entry = ManualDemoData.shared()
        if let release = entry.episodes.first {
            ThemedList { ManualReleaseRow(entry: entry, release: release, listID: nil,
                                    working: .constant(false), message: .constant(nil)) }
        }
    }
}
#endif
