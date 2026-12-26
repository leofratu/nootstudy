import SwiftUI
import Charts
import SwiftData

struct AnalyticsView: View {
    @Query private var subjects: [Subject]
    @Query(sort: \ReviewSession.timestamp, order: .reverse) private var reviewSessions: [ReviewSession]
    @Query(sort: \StudySession.endDate, order: .reverse) private var studySessions: [StudySession]
    @Query private var assessments: [AcademicAssessment]
    @Query private var mappings: [AcademicAssessmentMapping]
    @Query private var reports: [AcademicReportSnapshot]
    @Query(sort: \StudyActivity.date, order: .reverse) private var activities: [StudyActivity]
    @Query private var profiles: [UserProfile]
    @Query private var tracks: [SubjectTrack]
    @State private var selectedRange: AnalyticsRange = .sevenDays

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedDay: Date?
    @State private var chartMetric: ChartMetric = .minutes
    @State private var showActivityList = false

    private enum ChartMetric: String, CaseIterable {
        case minutes = "Minutes"
        case cards = "Cards"
        case xp = "Session XP"
    }

    enum AnalyticsRange: String, CaseIterable, Identifiable {
        case sevenDays = "7 days"
        case thirtyDays = "30 days"
        case allTime = "All time"

        var id: String { rawValue }
        var dayCount: Int? {
            switch self {
            case .sevenDays: return 7
            case .thirtyDays: return 30
            case .allTime: return nil
            }
        }
        func days(through date: Date, calendar: Calendar) -> Range<Date> {
            let today = calendar.startOfDay(for: date)
            let start = dayCount.flatMap { calendar.date(byAdding: .day, value: 1 - $0, to: today) }
            let end = calendar.date(byAdding: .day, value: 1, to: today) ?? date
            return (start ?? .distantPast)..<end
        }
    }

    private var dateRange: Range<Date> {
        selectedRange.days(through: IBLocalClock.now, calendar: IBLocalClock.calendar)
    }

    private var filteredStudySessions: [StudySession] {
        let range = dateRange
        return studySessions.filter { range.contains($0.endDate) }
    }

    private var filteredReviewSessions: [ReviewSession] {
        let range = dateRange
        return reviewSessions.filter { range.contains($0.timestamp) }
    }

    private var activityRows: [(date: Date, cards: Int, xp: Int, minutes: Int)] {
        let calendar = IBLocalClock.calendar
        let sessionsByDay = Dictionary(grouping: filteredStudySessions) { calendar.startOfDay(for: $0.endDate) }
        let reviewsByDay = Dictionary(grouping: filteredReviewSessions) { calendar.startOfDay(for: $0.timestamp) }
        let dates = Set(sessionsByDay.keys).union(reviewsByDay.keys)
        var rows: [(date: Date, cards: Int, xp: Int, minutes: Int)] = []
        rows.reserveCapacity(dates.count)
        for date in dates {
            let sessions = sessionsByDay[date] ?? []
            let reviews = reviewsByDay[date] ?? []
            let xp = sessions.reduce(into: 0) { total, session in total += session.xpEarned }
            let seconds = sessions.reduce(into: 0.0) { total, session in total += max(0, session.duration) }
            rows.append((
                date: date,
                cards: reviews.count,
                xp: xp,
                minutes: Int(seconds / 60)
            ))
        }
        rows.sort { $0.date > $1.date }
        return rows
    }

    private var retentionRows: [(date: Date, rate: Double, count: Int)] {
        let grouped = Dictionary(grouping: filteredReviewSessions) { IBLocalClock.calendar.startOfDay(for: $0.timestamp) }
        return grouped.keys.sorted(by: >).map { date in
            (date: date, rate: ProficiencyTracker.retentionRate(from: grouped[date] ?? []), count: grouped[date]?.count ?? 0)
        }
    }

    private var rangeCards: Int { filteredReviewSessions.count }
    private var rangeXP: Int { filteredStudySessions.reduce(0) { $0 + $1.xpEarned } }
    private var rangeMinutes: Int { Int(filteredStudySessions.reduce(0.0) { $0 + max(0, $1.duration) } / 60) }
    private var rangeRetention: Int? {
        guard !filteredReviewSessions.isEmpty else { return nil }
        return Int(ProficiencyTracker.retentionRate(from: filteredReviewSessions) * 100)
    }

    /// Sorted once per render with mastery/weak topics computed a single time
    /// per subject, instead of re-sorting subjects and re-scanning every card
    /// set for each tile.
    private var subjectBreakdownRows: [SubjectBreakdownRow] {
        subjects
            .sorted { $0.name < $1.name }
            .map { SubjectBreakdownRow(
                subject: $0,
                mastery: ProgressEvidenceService.score(
                    subjectName: $0.name,
                    courseLevel: $0.level,
                    cards: $0.cards,
                    assessments: assessments,
                    mappings: mappings,
                    reports: reports,
                    workSessions: studySessions
                ).blendedMastery ?? 0,
                weakTopics: ProficiencyTracker.uniqueWeakTopicNames(for: $0)
            ) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    StudioPageHeader(
                        eyebrow: "Study history",
                        title: "Progress",
                        symbol: "chart.xyaxis.line",
                        tint: IBColors.inkTertiary
                    ) {
                        Picker("Range", selection: $selectedRange) {
                            ForEach(AnalyticsRange.allCases) { range in
                                Text(range.rawValue).tag(range)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 250)
                        .onChange(of: selectedRange) { _, _ in selectedDay = nil }
                    }

                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16), count: 4), spacing: 16) {
                        StudioMetricTile(value: "\(rangeCards)", label: "Cards reviewed", symbol: "square.stack.fill", tint: IBColors.accent, detail: selectedRange.rawValue)
                        StudioMetricTile(value: "\(rangeXP)", label: "XP earned", symbol: "bolt.fill", tint: IBColors.inkTertiary, detail: "Completed sessions")
                        StudioMetricTile(value: "\(rangeMinutes)m", label: "Study time", symbol: "clock.fill", tint: IBColors.inkTertiary, detail: "Completed sessions")
                        StudioMetricTile(value: rangeRetention.map { "\($0)%" } ?? "—", label: "Retention", symbol: "brain.head.profile", tint: IBColors.englishColor, detail: rangeRetention == nil ? "No rated reviews" : "Across rated cards")
                    }

                    activityCard

                    consistencyCard

                    StudyPanelPair { subjectBreakdownCard } right: { retentionCard }

                    rankCard

                    masteryGuideCard
                }
                .frame(maxWidth: 1240, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity, alignment: .center)
            }
            .background(IBColors.canvas)
            .navigationTitle("Progress")
        }
    }

    // MARK: - Consistency
    private var consistencyCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Study calendar")
                .font(IBTypography.sectionTitle)
            HeatmapView(activities: activities)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surfaceCard()
    }

    private var rankCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Rank")
                .font(IBTypography.sectionTitle)
            RankLadderView(
                achieved: profiles.first?.achievedStep ?? RankStep(ordinal: 0),
                liveMastery: RankLadderView.liveMastery(subjects: subjects, tracks: tracks)
            )
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surfaceCard()
    }

    private var masteryGuideCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Mastery levels")
                .font(IBTypography.sectionTitle)
            MasteryLevelsGuideView(counts: Dictionary(grouping: subjects.flatMap(\.cards), by: \.proficiency).mapValues(\.count))
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surfaceCard()
    }

    // MARK: - Activity
    private var activityCard: some View {
        let rows = activityRows
        let range = dateRange
        let start = selectedRange == .allTime ? (rows.last?.date ?? IBLocalClock.now) : range.lowerBound
        let selected = selectedDay.flatMap { day in
            rows.first { IBLocalClock.calendar.isDate($0.date, inSameDayAs: day) }
        } ?? (selectedDay == nil ? rows.first : nil)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Daily activity")
                    .font(IBTypography.sectionTitle)
                Spacer()
                Picker("Activity", selection: $chartMetric) {
                    ForEach(ChartMetric.allCases, id: \.self) { metric in Text(metric.rawValue).tag(metric) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }

            if rows.isEmpty {
                HStack {
                    Spacer()
                    VStack(spacing: 8) {
                        Image(systemName: "chart.bar")
                            .font(.title)
                            .foregroundStyle(.tertiary)
                        Text("No activity in this period.")
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 16)
                    Spacer()
                }
            } else {
                Chart(rows, id: \.date) { row in
                    let value = chartMetric == .minutes ? row.minutes : (chartMetric == .cards ? row.cards : row.xp)
                    BarMark(x: .value("Day", row.date, unit: .day), y: .value(chartMetric.rawValue, value))
                        .foregroundStyle(IBColors.accent.opacity(selected?.date == row.date ? 1 : 0.52))
                        .cornerRadius(5)
                }
                .chartXScale(domain: start...range.upperBound)
                .chartXSelection(value: $selectedDay)
                .frame(height: 174)
                .animation(reduceMotion ? nil : IBAnimation.smooth, value: chartMetric)
                .animation(reduceMotion ? nil : IBAnimation.smooth, value: selectedRange)

                HStack {
                    if let day = selectedDay ?? selected?.date {
                        Text(day, format: .dateTime.weekday().month().day().year())
                    }
                    Spacer()
                    Text("\(selected?.minutes ?? 0) min · \(selected?.cards ?? 0) cards · \(selected?.xp ?? 0) XP")
                        .monospacedDigit()
                }
                .font(.callout.weight(.medium))
                .padding(12)
                .background(IBColors.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))

                DisclosureGroup("Activity by date", isExpanded: $showActivityList) {
                    LazyVStack(spacing: 10) {
                        ForEach(rows, id: \.date) { row in
                            Button { selectedDay = row.date } label: {
                                HStack {
                                    Text(row.date, format: .dateTime.day().month().year())
                                    Spacer()
                                    Text("\(row.cards) cards · \(row.minutes) min · \(row.xp) XP")
                                        .foregroundStyle(.secondary).monospacedDigit()
                                }
                                .contentShape(Rectangle()).hoverHighlight()
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.top, 8)
                }
            }
        }
        .padding(20)
        .surfaceCard()
    }

    // MARK: - Subject Breakdown
    private var subjectBreakdownCard: some View {
        let rows = subjectBreakdownRows
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Subject mastery", systemImage: "books.vertical")
                    .font(IBTypography.sectionTitle)
            }

            if rows.isEmpty {
                Text("No subjects yet.")
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                ForEach(rows, id: \.subject.id) { row in
                    let color = Color(hex: row.subject.accentColorHex)
                    let weak = row.weakTopics

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(color)
                                .frame(width: 3, height: 16)
                            Text(row.subject.name)
                                .font(.callout.weight(.medium))
                            Text(row.subject.level)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(Int(row.mastery * 100))%")
                                .font(.callout.bold())
                                .foregroundStyle(color)
                        }
                        MasteryBar(progress: row.mastery, height: 5, color: color)

                        if !weak.isEmpty {
                            Text("Review \(weak.prefix(2).joined(separator: ", "))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .padding(.vertical, 2)
                    if row.subject.id != rows.last?.subject.id {
                        Divider()
                    }
                }
            }
        }
        .padding(20)
    }

    // MARK: - Retention
    @State private var showAllDays = false
    private var retentionCard: some View {
        let days = retentionRows
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Daily retention", systemImage: "brain.head.profile")
                    .font(IBTypography.sectionTitle)
                Spacer()
                if days.count > 7 { Button(showAllDays ? "Show less" : "All days") { showAllDays.toggle() }.buttonStyle(.link) }
            }

            if days.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "chart.line.uptrend.xyaxis")
                        .font(.title)
                        .foregroundStyle(.tertiary)
                    Text("Complete more reviews to see retention data.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
            } else {
                ForEach(days.prefix(showAllDays ? days.count : 7), id: \.date) { row in
                    HStack {
                        Text(row.date, format: .dateTime.weekday(.abbreviated).day())
                            .font(.callout)
                            .frame(width: 60, alignment: .leading)
                        Text("\(row.count) \(row.count == 1 ? "card" : "cards")").font(.caption).foregroundStyle(.secondary).frame(width: 60, alignment: .leading)
                        MasteryBar(
                            progress: row.rate,
                            height: 8,
                            color: retentionColor(row.rate)
                        )
                        Text("\(Int(row.rate * 100))%")
                            .font(.callout.bold())
                            .foregroundStyle(retentionColor(row.rate))
                            .frame(width: 45, alignment: .trailing)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(20)
    }

    private func retentionColor(_ rate: Double) -> Color {
        if rate >= 0.8 { return IBColors.success }
        if rate >= 0.5 { return IBColors.warning }
        return IBColors.danger
    }
}

// MARK: - Breakdown Row
/// Subject + per-render mastery/weak-topic snapshot used by the breakdown card.
private struct SubjectBreakdownRow {
    let subject: Subject
    let mastery: Double
    let weakTopics: [String]
}
