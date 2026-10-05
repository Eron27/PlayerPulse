import Foundation
import Testing
@testable import PlayerPulse

// Historie (Phase 11.3): Suche, Filter nach Art und Schwerpunkt, Monatsgruppen – nur über vorhandene Felder.

private let october = Date(timeIntervalSinceReferenceDate: 812_600_000) // 2. Oktober 2026, 04:13 (Berlin)

private func session(_ kind: ActivitySession.Kind, title: String = "Training", daysAgo: Double = 0) -> ActivitySession {
    ActivitySession(id: UUID(), source: .playerPulse, kind: kind, start: october.addingTimeInterval(-daysAgo * 86400), duration: 3600,
                    title: title, isIndoor: false, distance: nil, energy: nil, heartRate: nil, hasRoute: nil, rating: nil,
                    football: nil, workoutID: nil, matchID: nil, timeline: nil)
}

struct HistoryFilterCategoryTests {
    @Test func categoriesSeparateTrainingMatchFriendlyIndividualAndOtherSports() {
        let kinds: [ActivitySession.Kind] = [.teamTraining, .warmup, .match, .friendly, .individual, .run, .other]
        func count(_ category: HistoryFilter.Category) -> Int { kinds.filter(category.contains).count }
        #expect(count(.all) == 7)
        #expect(count(.training) == 2) // Aufwärmen gehört zum Training
        #expect(count(.match) == 1 && count(.friendly) == 1 && count(.individual) == 1)
        #expect(count(.otherSport) == 2)
    }

    @Test func emptyFilterMatchesEverythingAndIsInactive() {
        let filter = HistoryFilter()
        #expect(!filter.isActive)
        #expect(filter.matches(session(.run, title: "Laufen"), note: nil))
    }
}

struct HistoryFilterTagTests {
    @Test func tagNeedsTheTagInTheOwnNote() {
        var filter = HistoryFilter()
        filter.tag = .tactics
        let item = session(.teamTraining)
        #expect(!filter.matches(item, note: nil))
        #expect(!filter.matches(item, note: SessionNote(sessionID: item.id, tags: [.technique])))
        #expect(filter.matches(item, note: SessionNote(sessionID: item.id, tags: [.technique, .tactics])))
        #expect(filter.isActive)
    }
}

struct HistoryFilterSearchTests {
    @Test func searchFindsOpponentNoteAndTagIgnoringCase() {
        var match = ActivitySession(match: MatchRecord(date: october, type: .match, opponent: "FC 07 Bensheim", teamGoals: 5, goalsConceded: 1))
        match.title = "Spiel"
        let note = SessionNote(sessionID: match.id, note: "Viel Pressing", tags: [.tactics])
        var filter = HistoryFilter()
        for query in ["bensheim", "PRESSING", "taktik", "sieg", "  fc   bensheim "] {
            filter.query = query
            #expect(filter.matches(match, note: note), "\(query)")
        }
        filter.query = "heppenheim"
        #expect(!filter.matches(match, note: note))
    }

    /// Alle Wörter müssen vorkommen – nicht irgendeines.
    @Test func allTermsMustMatch() {
        var filter = HistoryFilter()
        filter.query = "training regen"
        #expect(!filter.matches(session(.teamTraining), note: nil))
        filter.query = "training"
        #expect(filter.matches(session(.teamTraining), note: nil))
    }

    @Test func blankQueryIsNotAFilter() {
        var filter = HistoryFilter()
        filter.query = "   "
        #expect(!filter.isActive)
    }

    /// Filter und Suche zusammen: Art schließt aus, bevor gesucht wird.
    @Test func categoryAndSearchCombine() {
        var filter = HistoryFilter()
        filter.category = .match
        filter.query = "training"
        #expect(!filter.matches(session(.teamTraining), note: nil))
    }
}

struct HistoryFilterMonthTests {
    @Test func groupsByCalendarMonthKeepingOrder() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        // Neueste zuerst, wie in der Historie.
        let sessions = [session(.match, daysAgo: 0), session(.teamTraining, daysAgo: 1), session(.teamTraining, daysAgo: 40)]
        let months = HistoryFilter.months(sessions, calendar: calendar)
        #expect(months.count == 2)
        #expect(months[0].sessions.map(\.id) == sessions[0...1].map(\.id))
        #expect(months[1].sessions.map(\.id) == [sessions[2].id])
        #expect(months[0].start > months[1].start)
    }

    @Test func noSessionsNoMonths() {
        #expect(HistoryFilter.months([]).isEmpty)
    }
}

// MARK: - Phase 12.4: Monatssumme, sichtbare Chips

struct HistoryMonthSummaryTests {
    @Test func totalDurationOnlyWhenEverySessionHasOne() {
        let withDuration = [session(.teamTraining), session(.match)] // je 3600 s
        let month = HistoryFilter.Month(start: october, sessions: withDuration)
        #expect(month.totalDuration == 7200)
        #expect(HistoryFilter.Month.format(7200) == "2:00 h")
        #expect(HistoryFilter.Month.format(31_320) == "8:42 h")
        let manual = ActivitySession(match: MatchRecord(date: october, type: .match, opponent: "FC 07 Bensheim"))
        #expect(manual.duration == nil)
        #expect(HistoryFilter.Month(start: october, sessions: withDuration + [manual]).totalDuration == nil)
    }

    @Test func quickCategoriesStartWithAllAndKeepOtherSportsInMenu() {
        #expect(HistoryFilter.quickCategories.first == .all)
        #expect(!HistoryFilter.quickCategories.contains(.otherSport))
        #expect(Set(HistoryFilter.quickCategories).count == HistoryFilter.quickCategories.count)
    }
}
