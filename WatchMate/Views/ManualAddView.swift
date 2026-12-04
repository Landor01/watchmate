import SwiftUI

struct ManualAddView: View {
    @Environment(AppStore.self) private var store
    @State private var query = ""
    @State private var kind: ManualMediaKind = .show
    @State private var results: [ManualCandidate] = []
    @State private var message: String?
    @State private var searching = false
    let date: Date
    var listID: String?

    var body: some View {
        ThemedList {
            Section {
                ManualFeatureHeader(title: "Make room for your next watch",
                    subtitle: "Find a show or movie on Trakt, or give a new discovery its own place in your calendar.",
                    systemImage: "calendar.badge.plus")
                Label { Text(date, format: .dateTime.day().month(.wide).year()) } icon: { Image(systemName: "calendar") }
                    .font(.subheadline).foregroundStyle(.tint)
            }
            Picker("Type", selection: $kind) {
                Text("TV shows").tag(ManualMediaKind.show)
                Text("Movies").tag(ManualMediaKind.movie)
            }
            .pickerStyle(.segmented)
            SelectionNavigationLink {
                ManualProgrammeEditor(title: query, date: date, listID: listID, kind: kind)
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Add a manual entry").font(.headline)
                        Text("Set your own release dates").font(.caption).foregroundStyle(Color.readableSecondary)
                    }
                } icon: { Image(systemName: "calendar.badge.plus").foregroundStyle(.tint) }
            }
            if searching { ProgressView("Searching…") }
            if let message { Text(message).foregroundStyle(Color.readableSecondary) }
            ForEach(results) { candidate in
                SelectionNavigationLink {
                    ManualProgrammeEditor(date: date, listID: listID, candidate: candidate, kind: kind)
                } label: {
                    ManualCandidateRow(candidate: candidate, kind: kind)
                }
            }
        }
        .navigationTitle("Add to calendar")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Search shows or movies")
        .task(id: query + "|" + kind.rawValue) {
            results = []
            message = nil
            searching = false
            guard query.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2 else { return }
            do {
                try await Task.sleep(for: .milliseconds(400))
                searching = true
                let found = store.settings.demoMode || PreviewEnvironment.isRunning
                    ? ManualDemoData.checked(ManualProgramme(title: query, kind: kind)).candidates
                    : try await TraktService(auth: store.auth).searchManual(query, kind: kind)
                try Task.checkCancellation()
                results = found
                searching = false
                if found.isEmpty { message = "No matches found. You can still add a manual entry." }
            } catch {
                if !Task.isCancelled { message = error.localizedDescription; searching = false }
            }
        }
    }
}

/// Reused from normal show details so missing seasons can be scheduled in context.
struct ManualShowSchedulesSection: View {
    @Environment(AppStore.self) private var store
    let show: RemoteShow
    var listID: String?

    var body: some View {
        let entries = store.manualLocations.filter { $0.listID == listID && $0.programme.kind == .show && $0.programme.traktID == show.id }
        Section("Manual schedules") {
            ForEach(entries) { location in
                SelectionNavigationLink {
                    ManualProgrammeDetailView(id: location.programme.id, listID: listID)
                } label: { ManualProgrammeRow(entry: location.programme) }
            }
            NavigationLink("Add a missing season or release date") {
                ManualProgrammeEditor(listID: listID,
                    candidate: ManualCandidate(title: show.title, year: show.year, traktID: show.id, tmdbID: show.ids.tmdb))
            }
        }
    }
}

#if DEBUG
#Preview("Search shows and movies for the calendar") {
    PreviewHost { _ in NavigationStack { ManualAddView(date: Date()) } }
}
#Preview("Missing season for an existing show") {
    PreviewHost { data in
        NavigationStack { List { ManualShowSchedulesSection(show: data.remoteShow) } }
    }
}
#endif
