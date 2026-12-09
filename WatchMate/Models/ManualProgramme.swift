import Foundation

enum ManualMediaKind: String, Codable, CaseIterable, Identifiable {
    case show, movie
    var id: String { rawValue }
}

/// Local identity remains unchanged when catalogue identifiers become available.
struct ManualProgramme: Codable, Identifiable, Equatable {
    var id = UUID()
    var revision = UUID()
    var title: String
    var kind: ManualMediaKind = .show
    var year: Int?
    var traktID: Int?
    var tmdbID: Int?
    var posterPath: String?
    var notes = ""
    var automaticChecks = false
    var lastChecked: Date?
    var checkMessage: String?
    var candidates: [ManualCandidate] = []
    var episodes: [ManualRelease] = []
    var deleted = false
    var handledSharedRemovals: [UUID]?
    var convertedToTrakt: Bool?

    /// Older shared copies received a new programme ID but kept their release IDs.
    func representsSameProgramme(as other: ManualProgramme) -> Bool {
        guard kind == other.kind else { return false }
        if id == other.id { return true }
        if let traktID, traktID == other.traktID { return true }
        return !Set(episodes.map(\.id)).isDisjoint(with: other.episodes.map(\.id))
    }

    enum ListGroup {
        case toWatch, upToDate, completed
    }

    func listGroup(now: Date = Date(), includeSpecials: Bool) -> ListGroup {
        let states = episodes.map {
            EpisodeState(season: $0.season, number: $0.number, firstAired: $0.date,
                         watched: $0.watchedAt != nil, skipped: false)
        }
        let includeAll = kind == .movie || includeSpecials
        if EpisodeRules.isComplete(states, includeSpecials: includeAll) { return .completed }
        if EpisodeRules.isUpToDate(states, now: now, includeSpecials: includeAll) { return .upToDate }
        return .toWatch
    }

    /// Linked movies remain in the library, but no longer need manual matching review.
    var isTrackedMovie: Bool { kind == .movie && traktID != nil }

    var hasUnmatchedReleases: Bool { episodes.contains { $0.traktID == nil } }

    func needsCheck(automatic: Bool, now: Date = Date()) -> Bool {
        guard !deleted else { return false }
        if !automatic { return true }
        return automaticChecks && lastChecked.map { now.timeIntervalSince($0) >= 86_400 } != false
    }
}

struct ManualRelease: Codable, Identifiable, Equatable {
    var id = UUID()
    var season: Int
    var number: Int
    var title: String
    /// Date-only values avoid a release moving day when the device changes time zone.
    var manualDay: String
    var catalogueDay: String?
    var useCatalogueDate = false
    var traktID: Int?
    var watchedAt: Date?
    var historySynced = false

    var date: Date? { ManualSchedule.date(useCatalogueDate ? catalogueDay ?? manualDay : manualDay) }
}

struct ManualCandidate: Codable, Identifiable, Equatable {
    let title: String
    let year: Int?
    let traktID: Int
    let tmdbID: Int?
    var id: Int { traktID }
}

struct ManualEpisodeKey: Hashable {
    let listID: String?
    let showID: Int
    let season: Int
    let number: Int
}

enum ManualSchedule {
    /// Persist Gregorian dates regardless of the user's display calendar.
    private static func storageCalendar(in timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    static func day(_ date: Date, calendar: Calendar = .current) -> String {
        let calendar = storageCalendar(in: calendar.timeZone)
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 2000, parts.month ?? 1, parts.day ?? 1)
    }

    static func date(_ day: String, calendar: Calendar = .current) -> Date? {
        let calendar = storageCalendar(in: calendar.timeZone)
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        guard let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)),
              self.day(date, calendar: calendar) == day else { return nil }
        return date
    }

    static func releases(start: Date, season: Int, firstEpisode: Int, count: Int,
                         intervalDays: Int, calendar: Calendar = .current) throws -> [ManualRelease] {
        guard (1...100).contains(count), (0...365).contains(intervalDays),
              season >= 0, firstEpisode > 0, firstEpisode <= 10_000 else {
            throw APIError.message("Choose 1–100 episodes and a valid schedule.")
        }
        return try (0..<count).map { index in
            guard let date = calendar.date(byAdding: .day, value: index * intervalDays, to: start) else {
                throw APIError.message("This release date could not be calculated.")
            }
            return ManualRelease(season: season, number: firstEpisode + index,
                                 title: "Episode \(firstEpisode + index)", manualDay: day(date, calendar: calendar))
        }
    }

    static func appending(_ incoming: ManualProgramme, to existing: ManualProgramme) throws -> ManualProgramme {
        guard incoming.kind == existing.kind, incoming.traktID != nil, incoming.traktID == existing.traktID else {
            throw APIError.message("These entries refer to different programmes.")
        }
        let keys = Set(existing.episodes.map { "\($0.season):\($0.number)" })
        guard !incoming.episodes.contains(where: { keys.contains("\($0.season):\($0.number)") }) else {
            throw APIError.message("These episodes already have a manual schedule. Edit the existing entry to change their dates.")
        }
        var combined = existing
        combined.episodes += incoming.episodes
        combined.episodes.sort { ($0.season, $0.number) < ($1.season, $1.number) }
        if combined.posterPath == nil { combined.posterPath = incoming.posterPath }
        combined.automaticChecks = existing.automaticChecks || incoming.automaticChecks
        if !incoming.notes.isEmpty { combined.notes += (combined.notes.isEmpty ? "" : "\n\n") + incoming.notes }
        return combined
    }

    /// Follow confirmed personal history without discarding watches still waiting to be transferred.
    static func adoptingHistory(_ programme: ManualProgramme, watched: [Int: Date],
                                knownEpisodeIDs: Set<Int>) -> ManualProgramme {
        var result = programme
        for index in result.episodes.indices {
            let release = result.episodes[index]
            guard let id = release.traktID, knownEpisodeIDs.contains(id),
                  release.historySynced || release.watchedAt == nil else { continue }
            result.episodes[index].watchedAt = watched[id]
            result.episodes[index].historySynced = watched[id] != nil
        }
        return result
    }

    /// Only explicitly selected programmes are reconciled; title similarity never authorizes a merge.
    static func reconcile(_ programme: ManualProgramme, episodes: [RemoteEpisode]) -> ManualProgramme {
        var result = programme
        let catalogue = Dictionary(grouping: episodes.filter { $0.ids.trakt > 0 }) {
            "\($0.season):\($0.number)"
        }
        for index in result.episodes.indices {
            let release = result.episodes[index]
            let matches = catalogue["\(release.season):\(release.number)"] ?? []
            guard matches.count == 1, let match = matches.first else { continue }
            if result.episodes[index].traktID != match.ids.trakt { result.episodes[index].historySynced = false }
            result.episodes[index].traktID = match.ids.trakt
            result.episodes[index].catalogueDay = match.firstAired.flatMap(Dates.parse).map { day($0) }
            if let title = match.title { result.episodes[index].title = title }
        }
        return result
    }
}
