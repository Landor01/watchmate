import Foundation

enum ManualDemoData {
    static func entries(now: Date = Date()) -> [ManualProgramme] {
        let calendar = Calendar.current
        let start = calendar.date(byAdding: .day, value: 3, to: now) ?? now
        var rumour = ManualProgramme(title: "The Harbour Files")
        rumour.notes = "Demo: a new weekly drama mentioned in a magazine. Ten episodes expected."
        rumour.automaticChecks = true
        rumour.episodes = (try? ManualSchedule.releases(start: start, season: 1, firstEpisode: 1, count: 10, intervalDays: 7)) ?? []
        rumour.candidates = [
            ManualCandidate(title: "The Harbour Files", year: 2027, traktID: 9_000_001, tmdbID: nil),
            ManualCandidate(title: "Harbour Stories", year: 2024, traktID: 9_000_002, tmdbID: nil)
        ]
        rumour.checkMessage = "Two possible demo matches. Review the title and year."

        var season = ManualProgramme(title: "Severance")
        season.traktID = -1
        season.posterPath = "fixture:pPHpeI2X1qEd1CS1SeyrdhZ4qnT.jpg"
        season.notes = "Demo: an unconfirmed date for a future season of an existing show."
        season.episodes = (try? ManualSchedule.releases(start: start, season: 3, firstEpisode: 1, count: 10, intervalDays: 7)) ?? []
        if !season.episodes.isEmpty {
            season.episodes[0].catalogueDay = ManualSchedule.day(calendar.date(byAdding: .day, value: 2, to: start) ?? start)
            season.episodes[0].traktID = 9_100_001
        }

        var movie = ManualProgramme(title: "A Night on Europa", kind: .movie)
        movie.notes = "Demo: a cinema release date. Movies can also have a manual streaming date."
        movie.episodes = [ManualRelease(season: 0, number: 1, title: "Movie release", manualDay: ManualSchedule.day(start))]
        return [rumour, season, movie]
    }

    static func shared(now: Date = Date()) -> ManualProgramme {
        var entry = entries(now: now)[0]
        entry.title = "Our Friday Mystery"
        entry.notes = "Demo shared manual entry. Progress is shared within this list."
        if !entry.episodes.isEmpty { entry.episodes[0].watchedAt = now }
        return entry
    }

    static func checked(_ entry: ManualProgramme) -> ManualProgramme {
        var checked = entry
        checked.lastChecked = Date()
        if entry.traktID == nil {
            checked.candidates = [
                ManualCandidate(title: entry.title, year: 2027, traktID: 9_000_001, tmdbID: nil),
                ManualCandidate(title: entry.title + " (original)", year: 2024, traktID: 9_000_002, tmdbID: nil)
            ]
            checked.checkMessage = "Demo matches are ready to review."
        } else {
            for index in checked.episodes.indices {
                checked.episodes[index].traktID = 9_100_001 + index
                checked.episodes[index].catalogueDay = checked.episodes[index].manualDay
            }
            checked.checkMessage = "Demo schedule matched. No Trakt data was changed."
        }
        return checked
    }
}
