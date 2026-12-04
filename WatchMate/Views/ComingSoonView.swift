import SwiftUI
import SwiftData

struct ComingSoonView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.calendar) private var calendar
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Query(Show.followed) private var shows: [Show]
    @AppStorage("comingSoonCalendar") private var calendarMode = true
    @State private var selectedDate = AppStoreScreenshotMode.calendarDate
    @State private var listDays = 30
    @State private var isHingeFullyOpen = false
    @State private var addingManual = false
    @State private var calendarHasScrolledAbove = false

    @State private var sharedCatalogue = SharedDiscoveryCatalogue()

    private var timeframePicker: some View {
        Picker("Timeframe", selection: $listDays) {
            Text("30 days").tag(30)
            Text("60 days").tag(60)
            Text("90 days").tag(90)
            Text("All available").tag(0)
        }
    }

    private var scheduledEntries: [ScheduledProgramme] {
        let personal = shows.filter {
            $0.isFollowing && (!store.sharedShows.showIDs.contains($0.traktID) || store.sharedShows.personalShowIDs.contains($0.traktID))
        }.flatMap { show in
            show.episodes.compactMap { episode -> ScheduledProgramme? in
                guard let date = episode.firstAired, episode.watchedAt == nil, !episode.isSkipped,
                      store.settings.includeSpecials || episode.season > 0 else { return nil }
                return ScheduledProgramme(show: show, episode: episode, date: AirDates.day(date))
            }
        }
        let sharedEntries = SharedDiscoveryEntry.entries(lists: store.sharedShows.lists, catalogues: sharedCatalogue.episodes,
                                                         includeSpecials: store.settings.includeSpecials)
        let shared = SharedDiscoveryEntry.scheduled(sharedEntries)
            .compactMap { entry -> ScheduledProgramme? in
                guard !entry.watched, !entry.skipped, let date = entry.date else { return nil }
                return ScheduledProgramme(shared: entry, date: date)
            }
        let locations = store.manualLocations
        let manual = locations.flatMap { location in
            location.programme.episodes.compactMap { release -> ScheduledProgramme? in
                guard release.watchedAt == nil, let date = release.date else { return nil }
                return ScheduledProgramme(manual: location, manualRelease: release, date: calendar.startOfDay(for: date))
            }
        }
        // Index each context once so calendar rendering is linear in the number of releases.
        let overrides = Set(locations.flatMap { location -> [ManualEpisodeKey] in
            guard location.programme.kind == .show, let showID = location.programme.traktID else { return [] }
            return location.programme.episodes.map {
                ManualEpisodeKey(listID: location.listID, showID: showID, season: $0.season, number: $0.number)
            }
        })
        let catalogue = (personal + shared).filter { entry in
            guard let showID = entry.show?.traktID ?? entry.shared?.showID,
                  let season = entry.episode?.season ?? entry.shared?.episode.season,
                  let number = entry.episode?.number ?? entry.shared?.episode.number else { return true }
            return !overrides.contains(ManualEpisodeKey(listID: entry.shared?.listID,
                                                       showID: showID, season: season, number: number))
        }
        return (catalogue + manual).sorted {
            $0.date == $1.date ? $0.id < $1.id : $0.date < $1.date
        }
    }

    var body: some View {
        let entries = scheduledEntries
        let catalogueDates = Set(entries.filter { $0.manual == nil }.map { calendar.startOfDay(for: $0.date) })
        let manualDates = Set(entries.filter { $0.manual != nil }.map { calendar.startOfDay(for: $0.date) })
        let now = Date()
        let end = calendar.date(byAdding: .day, value: listDays, to: calendar.startOfDay(for: now)) ?? now
        let visibleEntries = entries.filter {
            calendarMode ? calendar.isDate($0.date, inSameDayAs: selectedDate) : (!AirDates.hasAired($0.date, now: now) && (listDays == 0 || $0.date <= end))
        }
        GeometryReader { geometry in
            let insets = geometry.safeAreaInsets
            let viewportWidth = geometry.size.width + insets.leading + insets.trailing
            let viewportHeight = geometry.size.height + insets.top + insets.bottom
            // Keep seven 44-point date targets and the calendar's horizontal padding.
            let minimumCalendarWidth: CGFloat = 7 * 44 + 48
            let minimumListWidth: CGFloat = 220
            let usesColumns = viewportWidth > viewportHeight
                && horizontalSizeClass == .regular && verticalSizeClass == .regular
                && geometry.size.width >= minimumCalendarWidth + minimumListWidth + 1
            if calendarMode && usesColumns {
                // Keep the divider at the fold while partially open. When flat,
                // cap the calendar width to give programmes more room.
                let centredCalendarWidth = (geometry.size.width - 1 + insets.trailing - insets.leading) / 2
                let preferredCalendarWidth = isHingeFullyOpen ? min(centredCalendarWidth, 400) : centredCalendarWidth
                let calendarWidth = min(
                    max(preferredCalendarWidth, minimumCalendarWidth),
                    geometry.size.width - minimumListWidth - 1
                )
                let listWidth = geometry.size.width - 1 - calendarWidth
                HStack(spacing: 0) {
                    LandscapeCalendarPanel(
                        selectedDate: $selectedDate,
                        scheduledDates: catalogueDates, manualDates: manualDates
                    )
                    .frame(width: calendarWidth)

                    Divider()
                        .frame(width: 1)

                    ThemedList {
                        if sharedCatalogue.loading { ProgressView("Loading shared programmes…").centeredProgressMessage() }
                        if let message = sharedCatalogue.message { Text(message).foregroundStyle(Color.readableSecondary) }
                        ScheduledDateSection(entries: visibleEntries)
                    }
                    .listStyle(.insetGrouped)
                    .contentMargins(.leading, 12, for: .scrollContent)
                    // Keep the entire rounded row clear of the trailing toolbar.
                    .contentMargins(.trailing, 12 + insets.trailing, for: .scrollContent)
                    .refreshable {
                        await store.refresh(showIDs: Set(shows.filter { $0.isFollowing && $0.seriesStatus != "Ended" && $0.seriesStatus != "Canceled" }.map(\.traktID)))
                        await store.refreshSharedShows()
                        await sharedCatalogue.load(store: store, shows: shows, forceRefresh: true)
                    }
                    .frame(width: listWidth)
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
            } else {
                ThemedList {
                    if sharedCatalogue.loading { ProgressView("Loading shared programmes…").centeredProgressMessage() }
                    if let message = sharedCatalogue.message { Text(message).foregroundStyle(Color.readableSecondary) }
                    if calendarMode {
                        Section {
                            ProgrammeCalendar(selectedDate: $selectedDate, scheduledDates: catalogueDates, manualDates: manualDates)
                                .onGeometryChange(for: Bool.self) { proxy in
                                    proxy.frame(in: .named("comingSoonViewport")).maxY <= 0
                                } action: { hasScrolledAbove in
                                    calendarHasScrolledAbove = hasScrolledAbove
                                }
                        }
                        ScheduledDateSection(entries: visibleEntries)
                    } else {
                        Section {
                            ViewThatFits(in: .horizontal) {
                                timeframePicker
                                    .pickerStyle(.segmented)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .hidden()
                                    .frame(maxWidth: .infinity)
                                    .overlay {
                                        timeframePicker.pickerStyle(.segmented)
                                    }
                                timeframePicker
                                    .pickerStyle(.menu)
                            }
                        }
                        Section {
                            ScheduledProgrammeRows(entries: visibleEntries, calendarMode: false)
                        } header: {
                            if listDays == 0 {
                                Text("All upcoming")
                            } else {
                                Text("Next \(listDays) days")
                            }
                        }
                    }
                }
                .coordinateSpace(name: "comingSoonViewport")
                // Overlay without changing the scroll insets, avoiding a jump at the threshold.
                .overlay(alignment: .top) {
                    if calendarMode && calendarHasScrolledAbove {
                        Text(selectedDate, format: .dateTime.weekday(.wide).day().month(.wide).year())
                            .font(.headline)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(16)
                            .background(.bar, in: RoundedRectangle(cornerRadius: 16))
                            .padding(.leading, 20)
                            .padding(.trailing, max(0, 20 - insets.trailing))
                            .padding(.top, 8)
                            .accessibilityAddTraits(.isHeader)
                    }
                }
                .onAppear { calendarHasScrolledAbove = false }
                .onChange(of: calendarMode) { _, _ in calendarHasScrolledAbove = false }
                .refreshable {
                    await store.refresh(showIDs: Set(shows.filter { $0.isFollowing && $0.seriesStatus != "Ended" && $0.seriesStatus != "Canceled" }.map(\.traktID)))
                    await store.refreshSharedShows()
                    await sharedCatalogue.load(store: store, shows: shows, forceRefresh: true)
                }
            }
        }
        .modifier(CalendarHingeObserver(isFullyOpen: $isHingeFullyOpen))
        .task(id: "\(store.sharedShows.showIDs.sorted()):\(store.catalogueRevision)") { await sharedCatalogue.load(store: store, shows: shows) }
        .navigationTitle("Coming Soon")
        .sheet(isPresented: $addingManual) {
            NavigationStack {
                ManualAddView(date: selectedDate)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { addingManual = false }
                        }
                    }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if #available(iOS 27.0, *) {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Add show or movie", systemImage: "plus") { addingManual = true }
                        .labelStyle(.iconOnly)
                    NavigationLink {
                        ManualEntriesView()
                    } label: {
                        Label("Review manual entries", systemImage: "calendar.badge.clock")
                    }
                    .labelStyle(.iconOnly)
                }
                .visibilityPriority(.high)
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button("Calendar", systemImage: "calendar") { calendarMode = true }
                        .labelStyle(.iconOnly)
                        .foregroundStyle(calendarMode ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        .accessibilityAddTraits(calendarMode ? .isSelected : [])
                    Button("List", systemImage: "list.bullet") { calendarMode = false }
                        .labelStyle(.iconOnly)
                        .foregroundStyle(!calendarMode ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        .accessibilityAddTraits(!calendarMode ? .isSelected : [])
                }
            } else {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Add show or movie", systemImage: "plus") { addingManual = true }
                        .labelStyle(.iconOnly)
                    NavigationLink {
                        ManualEntriesView()
                    } label: {
                        Label("Review manual entries", systemImage: "calendar.badge.clock")
                    }
                    .labelStyle(.iconOnly)
                }
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button("Calendar", systemImage: "calendar") { calendarMode = true }
                        .labelStyle(.iconOnly)
                        .foregroundStyle(calendarMode ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        .accessibilityAddTraits(calendarMode ? .isSelected : [])
                    Button("List", systemImage: "list.bullet") { calendarMode = false }
                        .labelStyle(.iconOnly)
                        .foregroundStyle(!calendarMode ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        .accessibilityAddTraits(!calendarMode ? .isSelected : [])
                }
            }
        }
    }
}

private struct CalendarHingeObserver: ViewModifier {
    @Binding var isFullyOpen: Bool

    func body(content: Content) -> some View {
        if #available(iOS 27.1, *) {
            content.onHingeChange { _, context in
                // Store only the layout-relevant status, not every angle update.
                isFullyOpen = context.hinge?.status == .fullyOpen
            }
        } else {
            content
        }
    }
}

private struct LandscapeCalendarPanel: View {
    @AppStorage("appTheme") private var themeValue = AppTheme.system.rawValue
    @Environment(\.colorScheme) private var colorScheme
    @Binding var selectedDate: Date
    let scheduledDates: Set<Date>
    let manualDates: Set<Date>

    var body: some View {
        let theme = AppTheme(rawValue: themeValue) ?? .system
        ScrollView {
            ProgrammeCalendar(
                selectedDate: $selectedDate,
                scheduledDates: scheduledDates, manualDates: manualDates
            )
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .background(
                theme == .system
                    ? Color(uiColor: .secondarySystemGroupedBackground)
                    : theme.tileColor(for: colorScheme),
                in: RoundedRectangle(cornerRadius: 12)
            )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .background(theme.backgroundColor(for: colorScheme))
    }
}

private struct ScheduledDateSection: View {
    let entries: [ScheduledProgramme]

    var body: some View {
        Section {
            ScheduledProgrammeRows(entries: entries, calendarMode: true)
        }
    }
}

private struct ScheduledProgramme: Identifiable {
    var show: Show?
    var episode: Episode?
    var shared: SharedDiscoveryEntry?
    var manual: ManualLocation?
    var manualRelease: ManualRelease?
    let date: Date
    var id: String { manual.map { $0.id + ":" + (manualRelease?.id.uuidString ?? "") } ?? shared?.id ?? episode?.key ?? "" }
}

private struct ScheduledProgrammeRows: View {
    @Environment(AppStore.self) private var store
    let entries: [ScheduledProgramme]
    let calendarMode: Bool

    var body: some View {
        if entries.isEmpty {
            ContentUnavailableView(
                calendarMode ? "Nothing scheduled for this date" : "Nothing scheduled yet",
                systemImage: "calendar",
                description: Text("Add a manual release date, or wait for new dates from Trakt.")
            )
        } else {
            ForEach(entries) { entry in
                Group {
                    if let manual = entry.manual, let release = entry.manualRelease {
                        NavigationLink {
                            ManualProgrammeDetailView(id: manual.programme.id, listID: manual.listID)
                        } label: {
                            ManualProgrammeRow(entry: manual.programme,
                                subtitle: manualSubtitle(manual, release: release, date: entry.date))
                        }
                    } else if let shared = entry.shared {
                        SharedDiscoveryRow(entry: shared)
                    } else if let show = entry.show, let episode = entry.episode {
                        HighlightedNavigationRow {
                            SelectionNavigationLink {
                                EpisodeDetailView(episode: episode)
                            } label: {
                                ShowRow(show: show, episode: episode, squareArtwork: true, showsAiredPrefix: true, squareArtworkSize: 96)
                            }
                        }
                    }
                }
                .alignmentGuide(.listRowSeparatorLeading) { dimensions in
                    dimensions[.leading]
                }
            }
        }
    }

    private func manualSubtitle(_ location: ManualLocation, release: ManualRelease, date: Date) -> String {
        let dateText = date.formatted(date: .abbreviated, time: .omitted)
        let releaseText = location.programme.kind == .movie ? dateText : "S\(release.season) E\(release.number) · \(dateText)"
        guard let listID = location.listID,
              let name = store.sharedShows.lists.first(where: { $0.id == listID })?.name else { return releaseText }
        return "\(name) · \(releaseText)"
    }
}

private struct ProgrammeCalendar: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.calendar) private var calendar
    @Binding var selectedDate: Date
    let scheduledDates: Set<Date>
    let manualDates: Set<Date>

    // Calendar arithmetic preserves local day boundaries across daylight-saving changes.
    private var days: [Date] {
        guard let month = calendar.dateInterval(of: .month, for: selectedDate),
              let range = calendar.range(of: .day, in: .month, for: selectedDate) else { return [] }
        let leading = (calendar.component(.weekday, from: month.start) - calendar.firstWeekday + 7) % 7
        let count = ((leading + range.count + 6) / 7) * 7
        return (0..<count).compactMap { calendar.date(byAdding: .day, value: $0 - leading, to: month.start) }
    }

    var body: some View {
        let dates = days
        VStack(spacing: 12) {
            HStack {
                Button { moveMonth(-1) } label: {
                    Image(systemName: "chevron.backward")
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("Previous month")
                Spacer(minLength: 0)
                Text(selectedDate, format: .dateTime.month(.wide).year())
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button { moveMonth(1) } label: {
                    Image(systemName: "chevron.forward")
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("Next month")
            }
            if dynamicTypeSize.isAccessibilitySize {
                ScrollView(.horizontal) {
                    ProgrammeCalendarGrid(dates: dates, selectedDate: $selectedDate, scheduledDates: scheduledDates, manualDates: manualDates)
                        .fixedSize(horizontal: true, vertical: false)
                }
            } else {
                ProgrammeCalendarGrid(dates: dates, selectedDate: $selectedDate, scheduledDates: scheduledDates, manualDates: manualDates)
            }
            Button("Today") { selectedDate = Date() }
                .frame(minHeight: 44)
        }
        .buttonStyle(.borderless)
    }

    private func moveMonth(_ offset: Int) {
        guard let start = calendar.dateInterval(of: .month, for: selectedDate)?.start,
              let next = calendar.date(byAdding: .month, value: offset, to: start) else { return }
        selectedDate = next
    }
}

private struct ProgrammeCalendarGrid: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.calendar) private var calendar
    let dates: [Date]
    @Binding var selectedDate: Date
    let scheduledDates: Set<Date>
    let manualDates: Set<Date>

    var body: some View {
        Grid(horizontalSpacing: dynamicTypeSize.isAccessibilitySize ? 8 : 0, verticalSpacing: 4) {
            GridRow {
                ForEach(Array(dates.prefix(7)), id: \.self) { date in
                    Text(date, format: .dateTime.weekday(.narrow))
                        .font(.caption)
                        .foregroundStyle(Color.readableSecondary)
                        .frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                }
            }
            ForEach(dates.filter { calendar.component(.weekday, from: $0) == calendar.firstWeekday }, id: \.self) { weekStart in
                GridRow {
                    ForEach(dates.filter { $0 >= weekStart && $0 < (calendar.date(byAdding: .day, value: 7, to: weekStart) ?? weekStart) }, id: \.self) { date in
                        CalendarDateButton(
                            date: date,
                            selected: calendar.isDate(date, inSameDayAs: selectedDate),
                            inMonth: calendar.isDate(date, equalTo: selectedDate, toGranularity: .month),
                            scheduled: scheduledDates.contains(calendar.startOfDay(for: date)),
                            manuallyScheduled: manualDates.contains(calendar.startOfDay(for: date))
                        ) {
                            selectedDate = date
                        }
                    }
                }
            }
        }
    }
}

private struct CalendarDateButton: View {
    @Environment(\.themeAccent) private var themeAccent
    @Environment(\.calendar) private var calendar
    @Environment(\.colorScheme) private var colorScheme
    let date: Date
    let selected: Bool
    let inMonth: Bool
    let scheduled: Bool
    let manuallyScheduled: Bool
    let select: () -> Void

    private var accessibilitySchedule: LocalizedStringResource {
        if scheduled && manuallyScheduled { return "Catalogue and manual entries scheduled" }
        if scheduled { return "Catalogue programmes scheduled" }
        if manuallyScheduled { return "Manual entries scheduled" }
        return "No programmes scheduled"
    }

    var body: some View {
        let selectedForeground: Color = colorScheme == .dark ? .black : .white
        Button(action: select) {
            VStack(spacing: 4) {
                Text(date, format: .dateTime.day())
                    .font(.body)
                    .fontWeight(calendar.isDateInToday(date) ? .bold : .regular)
                HStack(spacing: 3) {
                    if scheduled {
                        Circle().fill(.blue).frame(width: 5, height: 5)
                    }
                    if manuallyScheduled {
                        Circle().fill(.orange).frame(width: 5, height: 5)
                    }
                }
                .frame(minWidth: 13, minHeight: 5)
                .background(selected && (scheduled || manuallyScheduled) ? Color.white : Color.clear,
                            in: Capsule())
            }
            .frame(maxWidth: .infinity)
            .frame(minWidth: 44, minHeight: 44)
            .foregroundStyle(selected ? selectedForeground : (inMonth ? Color.primary : Color.readableSecondary))
            .background(selected ? themeAccent : Color.clear, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .accessibilityLabel(date.formatted(date: .complete, time: .omitted))
        .accessibilityValue(accessibilitySchedule)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

#if DEBUG

#Preview("Coming Soon") {
    PreviewHost { data in
        NavigationStack { ComingSoonView() }
    }
}

#Preview("Calendar") {
    PreviewHost { data in
        ProgrammeCalendar(selectedDate: .constant(DemoLibrary.calendarDate), scheduledDates: [DemoLibrary.calendarDate], manualDates: [DemoLibrary.calendarDate]).padding()
    }
}

#Preview("Landscape calendar") {
    PreviewHost { data in
        LandscapeCalendarPanel(selectedDate: .constant(DemoLibrary.calendarDate), scheduledDates: [DemoLibrary.calendarDate], manualDates: [DemoLibrary.calendarDate])
    }
}

#Preview("Calendar date") {
    PreviewHost { data in
        CalendarDateButton(date: DemoLibrary.calendarDate, selected: true, inMonth: true, scheduled: true, manuallyScheduled: true, select: {})
    }
}

#Preview("Scheduled date") {
    PreviewHost { data in
        List { ScheduledDateSection(entries: [ScheduledProgramme(show: data.show, episode: data.episode, date: DemoLibrary.calendarDate)]) }
    }
}

#Preview("Scheduled rows") {
    PreviewHost { data in
        List { ScheduledProgrammeRows(entries: [ScheduledProgramme(show: data.show, episode: data.episode, date: DemoLibrary.calendarDate)], calendarMode: true) }
    }
}
#endif
