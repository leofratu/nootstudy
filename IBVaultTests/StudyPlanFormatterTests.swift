import Testing
import SwiftData
import Foundation
@testable import IBVault

@Suite("Study Plan Formatter Tests")
struct StudyPlanFormatterTests {
    @MainActor
    @Test("A backed up pause preserves earned time and review credit across days")
    func resumeAfterBackup() throws {
        let plan = StudyPlan(subjectName: "Biology", topicName: "Water", scheduledDate: Date(), durationMinutes: 60)
        var draft = PausedStudySession(elapsed: 745.5)
        draft.completedTaskIDs = [UUID()]
        draft.recordedRatingXP = 12
        draft.examResponse = "My draft"
        try plan.storePause(draft)
        let container = try ModelContainer(for: StudyPlan.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        container.mainContext.insert(plan)
        try container.mainContext.save()
        let reader = ModelContext(container)
        let reopened = try #require(reader.fetch(FetchDescriptor<StudyPlan>()).first)
        let data = try JSONEncoder().encode(StudyPlanBackup(from: reopened))
        let copy = try JSONDecoder().decode(StudyPlanBackup.self, from: data).toModel()
        let saved = try #require(copy.pausedSession)
        let tomorrow = Date().addingTimeInterval(86400)
        #expect(tomorrow.addingTimeInterval(20).timeIntervalSince(saved.resumedStart(at: tomorrow)) == 765.5)
        #expect(saved.activeSessionID == draft.activeSessionID)
        #expect(saved.completedTaskIDs == draft.completedTaskIDs)
        #expect(saved.recordedRatingXP == 12)
        #expect(saved.examResponse == draft.examResponse)
        #expect(saved.timeLabel == "0:12:25")
        copy.pausedSessionData = nil
        #expect(copy.pausedSession == nil)
    }

    @MainActor
    @Test("Unit coverage counts each topic once and ignores other subjects")
    func unitCoverage() throws {
        let bio = Subject(name: "Biology", level: "HL", accentColorHex: "10B981")
        let now = Date()
        func log(_ subject: String, _ names: String, _ start: Date) -> StudySession {
            StudySession(subjectName: subject, topicsCovered: names, startDate: start,
                         cardsReviewed: 0, correctCount: 0, xpEarned: 0)
        }
        let logs = [log("Biology", "A1.1 Water, A1.2 Nucleic acids, Unrelated", now),
                    log("Biology", "A1.1 Water", now.addingTimeInterval(-600)),
                    log("Life", "A1.1 Water", now.addingTimeInterval(60))]
        let units = StudyPlannerView.UnitCoverage.overview(subject: bio, sessions: logs)
        let first = try #require(units.first)
        #expect(first.lastStudied.count == 2)
        #expect(first.lastStudied["A1.1 Water"] == now)
        #expect(first.sessions.count == 2)
        #expect(first.topicSummary(for: logs[0]) == "A1.1 Water, A1.2 Nucleic acids")
        #expect(first.topicSessions["A1.2 Nucleic acids"]?.map(\.id) == [logs[0].id])
        #expect(units.dropFirst().allSatisfy { $0.sessions.isEmpty })
    }

    @MainActor
    @Test("History omits zero minutes for whole hours and preserves partial hours")
    func historyDuration() {
        let start = Date()
        let session = StudySession(subjectName: "Life", topicsCovered: "AI", startDate: start,
                                   endDate: start.addingTimeInterval(3600), cardsReviewed: 18, correctCount: 11, xpEarned: 90)
        #expect(session.durationFormatted == "1h")
        session.endDate = start.addingTimeInterval(3900)
        #expect(session.durationFormatted == "1h 5m")
    }

    @MainActor
    @Test("Month grid includes full Monday weeks across years and leap days")
    func monthGrid() throws {
        let calendar = Calendar(identifier: .gregorian)
        let december = try #require(calendar.date(from: DateComponents(year: 2024, month: 12, day: 31)))
        let grid = StudyCalendarView.monthGrid(containing: december, calendar: calendar)
        #expect(grid.count == 42)
        #expect(grid.first == calendar.date(from: DateComponents(year: 2024, month: 11, day: 25)))
        #expect(grid.last == calendar.date(from: DateComponents(year: 2025, month: 1, day: 5)))
        let leapDay = try #require(calendar.date(from: DateComponents(year: 2024, month: 2, day: 29)))
        #expect(StudyCalendarView.monthGrid(containing: leapDay, calendar: calendar).contains(leapDay))
    }

    @MainActor
    @Test("Weekly chart excludes future and prior-week logs and places Sunday last")
    func weekSummary() throws {
        let calendar = Calendar(identifier: .gregorian)
        let now = try #require(calendar.date(from: DateComponents(year: 2027, month: 1, day: 3, hour: 14)))
        let sessions = [-7, -6, 0, 1].map { offset in
            let start = calendar.date(byAdding: .day, value: offset, to: now)!
            let session = StudySession(subjectName: "Life", topicsCovered: "AI", startDate: start,
                                       cardsReviewed: 0, correctCount: 0, xpEarned: 30)
            session.endDate = start.addingTimeInterval(1800)
            return session
        }
        let summary = StudyPlannerView.WeekSummary(sessions: sessions, now: now, calendar: calendar)
        #expect(summary.minutes == [30, 0, 0, 0, 0, 0, 30])
        #expect(summary.count == 2)
        #expect(summary.xp == 60)
    }

    @MainActor
    @Test("Completed blocks open their own history, even when another session has the same subject")
    func completedBlockDestination() {
        let plan = StudyPlan(subjectName: "Life", topicName: "AI", scheduledDate: Date())
        let logged = StudySession(subjectName: "Life", topicsCovered: "AI", startDate: Date(),
                                  cardsReviewed: 0, correctCount: 0, xpEarned: 450, sourcePlanID: plan.id)
        let other = StudySession(subjectName: "Life", topicsCovered: "AI", startDate: Date(),
                                 cardsReviewed: 0, correctCount: 0, xpEarned: 0)
        typealias Sheet = StudyPlannerView.PresentedSheet
        #expect(Sheet.destination(for: plan, sessions: [logged]).id == Sheet.plan(plan).id)
        plan.isCompleted = true
        #expect(Sheet.destination(for: plan, sessions: [other, logged]).id == Sheet.history(logged).id)
        #expect(Sheet.destination(for: plan, sessions: [other]).id == Sheet.completed(plan).id)
    }

    @MainActor
    @Test("The planner week runs Monday to Monday across a year boundary")
    func plannerWeek() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 1
        let sunday = try #require(calendar.date(from: DateComponents(year: 2027, month: 1, day: 3, hour: 14)))
        let week = StudyCalendarView.week(containing: sunday, calendar: calendar)
        #expect(week.start == calendar.date(from: DateComponents(year: 2026, month: 12, day: 28)))
        #expect(week.end == calendar.date(from: DateComponents(year: 2027, month: 1, day: 4)))
        #expect(StudyCalendarView.week(containing: sunday, offset: 1, calendar: calendar).start == week.end)
    }

    @Test("Planning starts round up to the next local quarter hour")
    func planningStartRoundsForward() throws {
        let calendar = IBLocalClock.calendar
        let base = try #require(calendar.date(from: DateComponents(
            year: 2026,
            month: 8,
            day: 5,
            hour: 13,
            minute: 48,
            second: 42
        )))
        let rounded = IBLocalClock.nextQuarterHour(after: base)

        #expect(calendar.component(.hour, from: rounded) == 14)
        #expect(calendar.component(.minute, from: rounded) == 0)
        #expect(calendar.component(.second, from: rounded) == 0)
    }

    @Test("An exact quarter hour is preserved")
    func planningStartKeepsExactQuarter() throws {
        let calendar = IBLocalClock.calendar
        let base = try #require(calendar.date(from: DateComponents(
            year: 2026,
            month: 8,
            day: 5,
            hour: 14,
            minute: 15,
            second: 0
        )))

        #expect(IBLocalClock.nextQuarterHour(after: base) == base)
    }

    @Test("scheduledTimeFormatted always returns a non-empty formatted string")
    func scheduledTimeFormattedIsNonEmpty() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let plan = StudyPlan(
            subjectName: "Biology",
            topicName: "Genetics",
            subtopicName: "Gene expression",
            scheduledDate: date,
            durationMinutes: 60
        )

        #expect(!plan.scheduledTimeFormatted.isEmpty)
        #expect(!plan.scheduledEndTimeFormatted.isEmpty)
        #expect(plan.scheduledTimeFormatted != plan.scheduledEndTimeFormatted)
    }

    @Test("Formatted times are deterministic for the same date")
    func formattedTimesAreDeterministic() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let first = StudyPlan(subjectName: "Economics", topicName: "Demand", scheduledDate: date, durationMinutes: 45)
        let second = StudyPlan(subjectName: "Economics", topicName: "Demand", scheduledDate: date, durationMinutes: 45)

        #expect(first.scheduledTimeFormatted == second.scheduledTimeFormatted)
        #expect(first.scheduledEndTimeFormatted == second.scheduledEndTimeFormatted)
    }

    @Test("A plan whose scheduled date is in the past is not active or upcoming")
    func pastPlanIsNotActive() {
        let past = Date(timeIntervalSince1970: 1_500_000_000)
        let plan = StudyPlan(subjectName: "Biology", topicName: "Cells", scheduledDate: past, durationMinutes: 60)

        #expect(!plan.isUpcoming)
        #expect(!plan.isActive)
        #expect(plan.isPast)
    }

    @Test("A plan scheduled in the future is upcoming and not yet active")
    func upcomingPlanState() {
        let future = Calendar.current.date(byAdding: .day, value: 1, to: Date())!
        let plan = StudyPlan(subjectName: "Biology", topicName: "Genetics", scheduledDate: future, durationMinutes: 60)

        #expect(plan.isUpcoming)
        #expect(!plan.isActive)
        #expect(!plan.isPast)
    }

    @Test("A plan inside its scheduled window is active")
    func activePlanState() {
        let start = Calendar.current.date(byAdding: .minute, value: -30, to: Date())!
        // A 120-minute plan started 30 minutes ago is still running.
        let plan = StudyPlan(subjectName: "Biology", topicName: "Genetics", scheduledDate: start, durationMinutes: 120)

        #expect(!plan.isUpcoming)
        #expect(plan.isActive)
        #expect(!plan.isPast)
    }

    @Test("A completed plan is past even while its window is still open")
    func completedPlanIsPast() {
        let future = Calendar.current.date(byAdding: .day, value: 1, to: Date())!
        let plan = StudyPlan(subjectName: "Biology", topicName: "Genetics", scheduledDate: future, durationMinutes: 60)
        plan.isCompleted = true

        #expect(!plan.isUpcoming)
        #expect(!plan.isActive)
        #expect(plan.isPast)
    }

    @Test("An empty review schedule does not create calendar review chains")
    func emptyReviewScheduleStaysEmpty() {
        let plan = StudyPlan(
            subjectName: "Biology",
            topicName: "Genetics",
            scheduledDate: Date(),
            reviewScheduleOffsets: []
        )

        #expect(plan.reviewScheduleOffsets.isEmpty)
        #expect(plan.revisitCount == 0)
    }

    @Test("Review schedule offsets drop non-positive values and deduplicate")
    func reviewScheduleFiltersAndDedupes() {
        let plan = StudyPlan(
            subjectName: "Biology",
            topicName: "Genetics",
            scheduledDate: Date(),
            reviewScheduleOffsets: [2, 2, 5, 0, -3, 1]
        )

        #expect(plan.reviewScheduleOffsets == [2, 5, 1])
        #expect(plan.revisitCount == 3)
    }

    @Test("AI plan JSON without task IDs decodes and fills a thirty minute session")
    func planDraftDecodesAndNormalizes() throws {
        let response = """
        Here is the plan:
        {"overview":"Explain cell membranes","objectives":["Recall transport"],"tasks":[{"title":"Retrieve","minutes":10,"activityType":"active-recall","topicName":"Cells","subtopicName":"Cell membrane","instructions":"Write what you know.","successCriterion":"Explain it without notes.","flashcardTarget":3}]}
        """

        let plan = try StudyPlanDraft.decode(from: response).normalized(
            durationMinutes: 30,
            topicNames: ["Cells"],
            subtopicNames: ["Cell membrane"]
        )

        #expect(plan.tasks.count == 4)
        #expect(plan.tasks.reduce(0) { $0 + $1.minutes } == 30)
        #expect(plan.tasks.allSatisfy { $0.minutes > 0 })
        #expect(plan.tasks.allSatisfy { $0.topicName == "Cells" })
        #expect(plan.tasks.first?.title == "Orient with a trusted source")
        #expect(plan.tasks.last?.title == "Exit ticket and next gap")
    }

    @Test("Economics sessions introduce a trusted resource before testing")
    func economicsPlanStartsWithResource() {
        let draft = StudyPlanDraft(overview: "Understand demand", objectives: [], tasks: [])
        let plan = draft.normalized(
            durationMinutes: 60,
            topicNames: ["Demand and supply"],
            subtopicNames: ["Demand"],
            subjectName: "Economics"
        )

        #expect(plan.tasks.first?.activityType == "introduction")
        #expect(plan.tasks.first?.instructions.contains("EcoNinja") == true)
        #expect(plan.tasks[2].activityType == "active-recall")
        #expect(plan.tasks[3].activityType == "break")
        #expect(plan.tasks[3].minutes == 15)
        #expect(plan.tasks[4].activityType == "feedback")
    }

    @Test("Longer sessions receive proportionate task depth with an exact time budget")
    func planDepthScalesWithDuration() {
        let draft = StudyPlanDraft(overview: "Practise mechanics", objectives: [], tasks: [])

        let sixty = draft.normalized(durationMinutes: 60, topicNames: ["Mechanics"], subtopicNames: [])
        let ninety = draft.normalized(durationMinutes: 90, topicNames: ["Mechanics"], subtopicNames: [])
        let oneTwenty = draft.normalized(durationMinutes: 120, topicNames: ["Mechanics"], subtopicNames: [])

        #expect(sixty.tasks.count == 7)
        #expect(ninety.tasks.count == 9)
        #expect(oneTwenty.tasks.count == 12)
        #expect(sixty.tasks.reduce(0) { $0 + $1.minutes } == 60)
        #expect(ninety.tasks.reduce(0) { $0 + $1.minutes } == 90)
        #expect(oneTwenty.tasks.reduce(0) { $0 + $1.minutes } == 120)
    }
}

@Suite("Flashcard Batch Allocator Tests")
struct FlashcardBatchAllocatorTests {
    @Test("Requested cards are distributed exactly across selected topics")
    func distributesExactBatch() {
        #expect(FlashcardBatchAllocator.counts(total: 10, topicCount: 3) == [4, 3, 3])
        #expect(FlashcardBatchAllocator.counts(total: 5, topicCount: 2) == [3, 2])
        #expect(FlashcardBatchAllocator.counts(total: 10, topicCount: 0).isEmpty)
    }
}

@Suite("Calendar Timeline Layout Tests")
struct CalendarTimelineLayoutTests {
    @Test("Minute offsets and duration heights use one consistent hour scale")
    func timelineGeometryIsContinuous() {
        let hourHeight: CGFloat = 72

        #expect(CalendarTimelineLayout.offset(hour: 9, minute: 0, firstHour: 8, hourHeight: hourHeight) == 72)
        #expect(CalendarTimelineLayout.offset(hour: 9, minute: 30, firstHour: 8, hourHeight: hourHeight) == 108)
        #expect(CalendarTimelineLayout.blockHeight(durationMinutes: 90, hourHeight: hourHeight) == 108)
        #expect(CalendarTimelineLayout.blockHeight(durationMinutes: 15, hourHeight: hourHeight) == 48)
    }
}
