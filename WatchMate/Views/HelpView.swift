import SwiftUI

struct HelpView: View {
    var body: some View {
        ThemedList {
            HelpGettingStartedSection()
            HelpShowsSection()
            HelpManualEntriesSection()
            HelpProgressSection()
            HelpSharedShowsSection()
            HelpWidgetsSection()
            HelpSettingsSection()
            HelpInformationSection()
            HelpTroubleshootingSection()
        }
        .navigationTitle("Help")
        .toolbarTitleDisplayMode(.inline)
    }
}

private struct HelpGettingStartedSection: View {
    var body: some View {
        Section("Getting Started") {
            HelpRow(icon: "person.crop.circle", title: "Connect Trakt",
                    description: "Open Settings and connect your Trakt account to import your viewing history and watchlist. Watched episodes sync back to Trakt.")
            HelpRow(icon: "sparkles", title: "Try Demo Mode",
                    description: "Explore WatchMate with real programme artwork and sample viewing progress before connecting an account. Demo actions do not change your Trakt history. Sample shared lists let you try watching and skipping, but adding programmes and managing sharing are disabled.")
            HelpRow(icon: "arrow.clockwise", title: "Refresh Your Shows",
                    description: "Pull down to refresh episode information and viewing progress. My Shows retrieves your personal progress from Trakt; Shared Shows retrieves progress from your shared lists. Cached information remains available between refreshes.")
        }
    }
}

private struct HelpShowsSection: View {
    var body: some View {
        Section("Finding Your Shows") {
            HelpRow(icon: "play.circle", title: "Up Next",
                    description: "Open the Up Next tab to see Watch Now, with the next aired, unwatched episode from My Shows and your shared lists, grouped by shared list. Watched and skipped episodes are left out. Episode counts and viewing-time totals help you see how much you have to catch up on; time totals use known runtimes.")
            HelpRow(icon: "calendar", title: "Coming Soon",
                    description: "Use the Calendar and List toolbar buttons to switch displays. Select a date in the calendar, move between months or tap Today. Choose 30, 60 or 90 days, or All available, to control how far ahead the list shows scheduled episodes. Both displays include My Shows, shared lists and your manual release dates, leaving out watched and skipped episodes. Calendar dots are blue for catalogue dates and orange for manual entries; dates with both show both dots.")
            HelpRow(icon: "tv", title: "My Shows",
                    description: "Browse the programmes you follow and tap one to see its seasons and episodes. Show and episode details include IMDb links when available. Removing a show from My Shows does not delete your Trakt history or watchlist.")
            HelpRow(icon: "rectangle.split.2x1", title: "Use iPhone Duo in Landscape",
                    description: "Open Coming Soon in Calendar mode and turn iPhone Duo to landscape. When there is enough room, the calendar appears beside the selected day’s episodes. With the device partially open, the panels sit either side of the fold. Open it flat and the calendar becomes narrower, giving the episode list more room. In My Shows and shared lists, browse programmes and manual entries beside their details. Select another item to change the detail pane. Use Expand show details to give the details more space, then Show My Shows list to bring the list back. These controls use the sidebar icon.")
            HelpRow(icon: "magnifyingglass", title: "Add a Programme",
                    description: "Tap + in My Shows. The TV shows / Movies selector and search field appear at the top, ready for typing. Results appear below. Choose Add manual entry below the search field to enter your own title and dates. For TV shows, tap a result to explore its details or tap Add to follow it. For movies, tap a result to set a release date and save it to your calendar. Search requires a connected Trakt account.")
            Text("Catalogue air dates come from Trakt and may differ from release dates on your local streaming services. Manual schedules use the dates you enter unless you choose Use Trakt date.")
                .font(.footnote)
                .foregroundStyle(Color.readableSecondary)
        }
    }
}

private struct HelpManualEntriesSection: View {
    var body: some View {
        Section("Manual Entries and Release Dates") {
            HelpRow(icon: "calendar.badge.plus", title: "Add a Date You Heard About",
                    description: "In Coming Soon, select a calendar day and tap the + toolbar button (Add show or movie). Choose TV shows or Movies, then search for an existing title or choose Add a manual entry. Enter a title, add notes or the source of the date, set the schedule and tap Save. You can also add manual entries from My Shows search or a shared list. Existing show details offer Add a missing season or release date.")
            HelpRow(icon: "repeat", title: "Create an Episode Schedule",
                    description: "Choose the first release date, season, starting episode and episode count. Repeat daily, weekly, every two weeks or release all episodes on the same day. Edit individual dates later if plans change. Movies have a single release date.")
            HelpRow(icon: "magnifyingglass", title: "Review and Match on Trakt",
                    description: "Open Review manual entries from Coming Soon, My Shows or a shared list. Check all on Trakt searches personal and shared entries; open an entry and choose Check Trakt now to check it individually. For an unlinked title, review the possible matches and choose the correct title and year using Find on Trakt. A matched show replaces its manual entry in My Shows or its shared list. If the show is already in My Shows and the entry is in a shared list, it moves to that list. Checking an already linked show also replaces its manual entry. A linked movie stays in its library and calendar but leaves the review list. To opt into daily checks while WatchMate is active, turn on Check Trakt automatically in Edit dates and details.")
            HelpRow(icon: "calendar", title: "Keep Control of Your Dates",
                    description: "Open a manual entry or linked movie and choose Edit dates and details to change its dates or notes. Your dates remain in the calendar when Trakt supplies different ones; enable Use Trakt date for a release if you want to adopt it. When a manual show is replaced by its Trakt match, its manual dates are removed and the show uses Trakt dates. Travelling does not move manual dates to another calendar day.")
            HelpRow(icon: "checkmark.circle", title: "Keep Your Watched Progress",
                    description: "Mark releases watched manually until a Trakt match exists. When a personal show is replaced by its Trakt match, matched watched episodes are copied to your Trakt history. For a shared show, matched watches are carried into the list if the show is newly added; existing shared progress is kept. Watches for episodes missing from Trakt cannot be transferred when the manual show is removed. For a linked movie, choose Copy watched progress to my Trakt history to transfer earlier watches. New matched watches update Trakt when connected; shared actions respect Shared shows update Trakt history.")
            HelpRow(icon: "person.2", title: "Share a Manual Entry",
                    description: "Tap + in a shared list, select TV shows or Movies, then choose Add manual entry. You can also open a personal manual entry and choose Move to a shared list. Moving preserves its schedule and watched progress and removes it from My Shows. Shared entries appear only in their lists; when removed from their last shared list, they return to My Shows. Editing or removing a shared entry affects everyone in that list. Sharing requires iCloud and an internet connection.")
            HelpRow(icon: "sparkles", title: "Try It in Demo Mode",
                    description: "Demo mode includes a ten-episode show, an unconfirmed future season, a movie and shared manual entries. Try matching or changing progress without contacting Trakt or changing your real library.")
        }
    }
}

private struct HelpProgressSection: View {
    var body: some View {
        Section("Tracking Progress") {
            HelpRow(icon: "checkmark.circle", title: "Mark Watched",
                    description: "Mark an episode watched after you finish it. For personal programmes, WatchMate saves this to Trakt when connected. Shared Shows tracks group progress separately. You can undo a watched status from the app if you make a mistake.")
            HelpRow(icon: "forward.end", title: "Skip an Episode",
                    description: "Skip an episode to leave it out of Up Next without marking it watched on Trakt. You can unskip it from the app to put it back.")
            HelpRow(icon: "checklist", title: "Previous Seasons",
                    description: "When you add a show with unwatched episodes in earlier seasons, choose the season you want to start watching from. Tap Mark as Watched or Skip Previous Seasons to update earlier episodes. Future episodes stay unchanged. If you close the screen, the show stays in My Shows and your progress stays the same. To decide later, open the show and tap Update Previous Seasons.")
            HelpRow(icon: "rectangle.stack", title: "Catch Up on a Season",
                    description: "Open a programme to browse its seasons. Use the season actions to mark aired episodes watched or skip a whole season. Completed seasons stay tucked away until you open them.")
            HelpRow(icon: "star", title: "Include Specials",
                    description: "Turn on Include Specials in Settings if you want season-zero episodes included in Up Next, Coming Soon and the Next Episode widget. With this setting on, Mark as Watched in Previous Seasons also marks specials as watched. Skipping previous seasons leaves specials unchanged.")
        }
    }
}

private struct HelpSharedShowsSection: View {
    var body: some View {
        Section("Shared Shows") {
            HelpRow(icon: "person.2", title: "Create a List and Invite People",
                    description: "Connect your own Trakt account in Settings and sign in to iCloud on your device. Open Shared Shows and choose Create Shared Shows list. Open the list and tap Manage sharing at the top. Give participants read/write access so they can add programmes and update progress. Invitees open and accept the invitation on their device.")
            HelpRow(icon: "person.3", title: "Different Lists for Different People",
                    description: "Create as many lists as you need, each with its own invited people. A programme can appear in more than one list, with separate progress in each. Everyone uses their own Trakt account.")
            HelpRow(icon: "plus.circle", title: "Add or Move Programmes",
                    description: "Tap + in a shared list to search or select from Move from My Shows. You can also touch and hold a programme in My Shows and choose Move to Shared Shows. The programme moves out of My Shows and shares your current watched progress across all seasons. Your personal Trakt history is kept.")
            HelpRow(icon: "checkmark.circle", title: "Track Episodes Together",
                    description: "Shared lists group programmes under To watch, Up to date and Completed. Open a programme to browse collapsible seasons, episode artwork, notes and streaming availability for your region. Mark or skip individual episodes, or use the season buttons to update a whole season. Completed seasons appear at the end. The totals show episodes watched together, known time watched and time left for aired, unwatched, unskipped episodes.")
            HelpRow(icon: "arrow.triangle.2.circlepath", title: "Choose Whether to Sync Your History",
                    description: "Shared episode actions update the list’s progress. By default, marking episodes watched or unwatched also updates your own Trakt history. Turn off Shared shows update Trakt history in Settings to keep your history separate. Watched changes also update matching programmes in your other shared lists when this setting is on; skips stay in their own list. Other participants’ Trakt histories are not changed by your actions. When new programmes arrive, use the viewing-history review to keep your history or review a sync. You can also choose Match my progress to shared progress at the top of the shared list.")
            HelpRow(icon: "exclamationmark.triangle", title: "Syncing Replaces Existing Progress",
                    description: "Syncing overwrites your Trakt progress for that programme to match the shared progress across all seasons and specials. Episodes you have watched beyond that progress become unwatched, and their Trakt history, including repeat watches, is removed. Review the watched and unwatched counts before confirming. This cannot be automatically undone.")
            HelpRow(icon: "hourglass", title: "Allow Time for History Sync",
                    description: "Long-running programmes can take several minutes. Keep WatchMate open and connected to the internet while the progress view shows episodes updated. Stop syncing keeps changes already made; review and sync again to finish.")
            HelpRow(icon: "person.crop.circle", title: "Personalise and Manage a List",
                    description: "Lists start with a circle showing their initials. Use the list photo controls to choose a photo from your library or take a new one. Manage sharing at the top of the list lets you manage participants. From Shared Shows, swipe a list to leave an invited list or delete a list you own. Deleting a list removes it and its shared viewing history for everyone; their Trakt history is kept. Swipe or hold a programme and choose Move to return it to My Shows or transfer its watched and skipped progress to another shared list. Moving removes it for everyone in the original list. Returning to My Shows keeps your personal Trakt history; sync first if you want to use the shared progress. Remove returns a programme to My Shows automatically when it leaves its last shared list, including programmes added directly to a shared list. Each list keeps its watched and skipped progress and notes so adding the programme back restores them. Removing your final copy from My Shows clears its local data. Shared history is cleared only after every participant has removed their final copy; Trakt history is always kept.")
            HelpRow(icon: "arrow.clockwise", title: "Refresh Shared Lists",
                    description: "Pull down to retrieve the latest shared progress. To replace your personal Trakt history with shared progress, choose Match my progress to shared progress and review the changes before confirming. Saved lists stay visible while updates arrive, and temporary connection problems show a message. Adding programmes or changing shared progress requires an internet connection. If a list disappears, its owner may have stopped sharing it.")
        }
    }
}

private struct HelpWidgetsSection: View {
    var body: some View {
        Section("Widgets") {
            HelpRow(icon: "rectangle.and.hand.point.up.left", title: "Add the Next Episode Widget",
                    description: "Open WatchMate once to make your shows available. Touch and hold the Home Screen, choose Edit, then Add Widget. Search for WatchMate and add the small, medium or large Next Episode widget.")
            HelpRow(icon: "tv", title: "Choose Your Show",
                    description: "Touch and hold the widget, choose Edit Widget, then select a programme from My Shows. You can add several widgets and choose a different show for each one.")
            HelpRow(icon: "play.rectangle", title: "See What’s Next",
                    description: "The widget shows the next aired, unwatched episode with its season and episode number and title. At standard text sizes, every size includes the aired date. Medium and large widgets add square artwork and runtime when available, using season or show artwork if an episode image is unavailable. The large widget also includes the synopsis. At larger text sizes, widgets simplify the layout to prioritise programme and episode information and action buttons. Full episode titles and air dates remain available to VoiceOver. Tap the widget outside its buttons to open that episode in WatchMate. It uses your Include Specials preference.")
            HelpRow(icon: "checkmark.circle", title: "Mark Watched or Skip",
                    description: "Tap Mark watched or Skip directly in the widget. On the small widget, use the checkmark to mark watched and the skip icon to skip. After the change is saved, it advances to the next episode without opening the app. Mark watched needs a working Trakt connection outside demo mode. Skips sync through iCloud when available.")
            HelpRow(icon: "checkmark.seal", title: "All Caught Up",
                    description: "When no aired episodes remain, the widget shows that you’re caught up and the next known air date, if available. Open WatchMate and refresh to check for new episode information.")
            Text("The widget uses the latest information saved by WatchMate. Home Screen updates are scheduled by iOS, so changes may take a moment to appear. Undo watched or skipped episodes from the app.")
                .font(.footnote)
                .foregroundStyle(Color.readableSecondary)
        }
    }
}

private struct HelpSettingsSection: View {
    var body: some View {
        Section("Make WatchMate Yours") {
            HelpRow(icon: "gearshape", title: "Find Settings",
                    description: "Settings is the last tab, after Shared Shows. It uses your profile photo when one is set, or a cog otherwise. Open Help for explanations of dates, streaming availability and progress in the Dates, Availability and Progress section.")
            HelpRow(icon: "play.tv", title: "Streaming Services",
                    description: "Choose your region and streaming services in Settings. Enable Highlight available services to show your selected services in the highlight colour while keeping all other services visible. Listings come from TMDB and JustWatch and apply to the whole series.")
            HelpRow(icon: "bell", title: "Air-Day Reminders",
                    description: "Enable reminders for a programme to receive notifications on its catalogue air dates. Allow notifications on each device where you want reminders. Manual release dates appear in Coming Soon; adding a manual schedule does not create notification alerts.")
            HelpRow(icon: "paintpalette", title: "Appearance",
                    description: "Use Settings to choose a theme and light, dark or system appearance. Add a profile photo from your photo library or camera.")
            HelpRow(icon: "icloud", title: "Sync Between Devices",
                    description: "Use the same Apple Account and Trakt account on each device. WatchMate syncs followed and hidden shows, skips, reminder choices, viewing preferences and your profile photo through private iCloud storage. Viewing history syncs through Trakt.")
        }
    }
}

private struct HelpInformationSection: View {
    var body: some View {
        Section("Dates, Availability and Progress") {
            HelpRow(icon: "calendar", title: "Air Dates and Local Releases",
                    description: "Catalogue air dates come from Trakt. Dates can change and may differ from release dates on your local streaming services. Manual schedules keep your chosen dates until you select Use Trakt date.")
            HelpRow(icon: "play.tv", title: "Streaming Availability",
                    description: "Streaming availability is powered by JustWatch, with listings supplied through TMDB for your selected region. Listings apply to the whole series, not individual episodes. Check your streaming service to confirm that a particular episode is available.")
            HelpRow(icon: "clock", title: "Viewing Time Totals",
                    description: "Time left covers aired, unwatched episodes and excludes skipped episodes. Totals follow your Include Specials setting and use known episode runtimes only. Missing runtimes are not estimated, so totals may be incomplete.")
            HelpRow(icon: "person.2", title: "Shared Progress and Trakt History",
                    description: "Shared lists track group progress while everyone keeps their own Trakt account. When Shared shows update Trakt history is on in Settings, marking shared episodes watched or unwatched updates your own Trakt history and matching programmes in your other shared lists. When it is off, shared progress stays separate. Skips stay in their own list. Your actions do not change other participants’ Trakt histories.")
            HelpRow(icon: "arrow.triangle.2.circlepath", title: "Matching Your Progress",
                    description: "Match my progress to shared progress replaces your personal Trakt progress with the list’s progress after you review and confirm. Episodes watched beyond the shared progress become unwatched, and their history, including repeat watches, is removed. This cannot be automatically undone.")
        }
    }
}

private struct HelpTroubleshootingSection: View {
    var body: some View {
        Section("Troubleshooting") {
            HelpRow(icon: "line.3.horizontal.decrease.circle", title: "A Programme Is Missing",
                    description: "Check My Shows or the programme’s shared list. Up Next shows aired, unwatched, unskipped episodes, and Coming Soon also leaves out watched and skipped episodes. Check Include Specials in Settings for season-zero episodes. Streaming availability may not yet be confirmed for your region.")
            HelpRow(icon: "arrow.triangle.2.circlepath", title: "An Update Didn’t Save",
                    description: "Check your internet connection and Trakt sign-in, then try again. If the app is already refreshing, wait for it to finish. The widget keeps the episode visible when a watched update fails.")
            HelpRow(icon: "rectangle", title: "The Widget Is Empty",
                    description: "Open WatchMate and check My Shows, then edit the widget to select a programme. If you removed the selected show or changed accounts, choose a show from your current library.")
        }
    }
}

private struct HelpRow: View {
    let icon: String
    let title: LocalizedStringResource
    let description: LocalizedStringResource

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(description)
                    .font(.subheadline)
                    .foregroundStyle(Color.readableSecondary)
            }
            .padding(.vertical, 2)
        } icon: {
            Image(systemName: icon)
                .foregroundStyle(.tint)
                .frame(width: 28)
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    NavigationStack {
        HelpView()
    }
}

#if DEBUG

#Preview("HelpGettingStartedSection") {
    PreviewHost { data in
        List { HelpGettingStartedSection() }
    }
}

#Preview("HelpShowsSection") {
    PreviewHost { data in
        List { HelpShowsSection() }
    }
}

#Preview("Manual schedules help") {
    NavigationStack { List { HelpManualEntriesSection() } }
}

#Preview("HelpProgressSection") {
    PreviewHost { data in
        List { HelpProgressSection() }
    }
}

#Preview("HelpSharedShowsSection") {
    PreviewHost { data in
        List { HelpSharedShowsSection() }
    }
}

#Preview("HelpWidgetsSection") {
    PreviewHost { data in
        List { HelpWidgetsSection() }
    }
}

#Preview("HelpSettingsSection") {
    PreviewHost { data in
        List { HelpSettingsSection() }
    }
}

#Preview("HelpTroubleshootingSection") {
    PreviewHost { data in
        List { HelpTroubleshootingSection() }
    }
}

#Preview("Help row") {
    PreviewHost { data in
        HelpRow(icon: "tv", title: "My Shows", description: "Keep your favourite programmes together.").padding()
    }
}
#endif
