import SwiftUI
import os
import SwiftData

struct DashboardView: View {
    @Environment(\.modelContext) private var context
    @Environment(ReviewQueueManager.self) private var queueManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(sort: \StudyPlan.scheduledDate) private var plans: [StudyPlan]
    @State private var activePlan: StudyPlan?
    @Query private var profiles: [UserProfile]
    @Query private var subjects: [Subject]
    @Query(sort: \StudySession.endDate, order: .reverse) private var studySessions: [StudySession]
    @Query private var academicAssessments: [AcademicAssessment]
    @Query private var academicMappings: [AcademicAssessmentMapping]
    @Query private var academicReports: [AcademicReportSnapshot]

    @State private var showReview = false
    @State private var selectedSubjectForReview: Subject?
    @State private var cachedEvidence: [EvidenceRow] = []
    @State private var dueRefreshTask: Task<Void, Never>?

    private let metricColumns = Array(repeating: GridItem(.flexible(), spacing: 14), count: 4)

    private struct EvidenceRow: Identifiable {
        let subject: Subject
        let evidence: ProgressEvidence
        var id: UUID { subject.id }
        var mastery: Double { evidence.blendedMastery ?? evidence.assessmentEvidence ?? 0 }
    }

    private var profile: UserProfile? { profiles.first }
    private var dueCards: [StudyCard] { queueManager.dueCards }
    private var dueBacklogCount: Int { queueManager.totalDueBacklogCount }

    private var sortedSubjects: [Subject] {
        subjects.sorted { $0.name < $1.name }
    }

    private var greeting: String {
        let hour = IBLocalClock.calendar.component(.hour, from: IBLocalClock.now)
        if hour < 12 { return "Good morning" }
        if hour < 18 { return "Good afternoon" }
        return "Good evening"
    }

    private var newCardsCount: Int {
        queueManager.newCardCount
    }

    var body: some View {
        let evidence = evidenceRows
        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    dashboardHeader
                    dailyOverview
                    focusGrid
                    subjectPortfolio(evidence: evidence)
                    footerRows(evidence: evidence)
                }
                .frame(maxWidth: 1080, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity, alignment: .center)
            }
            .background(IBColors.canvas)
            .navigationTitle("Today")
            .sheet(isPresented: $showReview, onDismiss: {
                recomputeDueCards()
                refreshEvidenceIfNeeded()
            }) {
                ReviewSessionView(filterSubject: selectedSubjectForReview)
            }
            .sheet(item: $activePlan) { plan in ActiveStudySessionView(plan: plan) }
            .task {
                await Task.yield()
                guard !Task.isCancelled else { return }
                recomputeDueCards()
                refreshEvidenceIfNeeded()
            }
            .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in scheduleDueRefresh() }
            .onChange(of: studySessions) { _, _ in scheduleDueRefresh() }
            .onChange(of: subjects) { _, _ in refreshEvidenceIfNeeded() }
            .onChange(of: academicAssessments) { _, _ in refreshEvidenceIfNeeded() }
            .onChange(of: academicMappings) { _, _ in refreshEvidenceIfNeeded() }
            .onChange(of: academicReports) { _, _ in refreshEvidenceIfNeeded() }
            .onDisappear { dueRefreshTask?.cancel() }
        }
    }

    private func recomputeDueCards() {
        queueManager.ensureLoaded(context: context)
    }

    private var dashboardHeader: some View {
        StudioPageHeader(
            eyebrow: IBLocalClock.now.formatted(.dateTime.weekday(.wide).day().month(.wide)),
            title: "\(greeting), \(profile?.studentName.isEmpty == false ? profile?.studentName ?? "" : "there")",
            subtitle: headerSubtitle,
            symbol: "rectangle.3.group"
        ) {
            HStack(spacing: 8) {
                NavigationLink { CardStudioView() } label: { Text("Create flashcards") }
                    .buttonStyle(SecondaryButtonStyle())
                if dueCards.isEmpty {
                    NavigationLink { StudyPlannerView() } label: { Text("Plan a session") }
                        .buttonStyle(PrimaryButtonStyle())
                } else {
                    Button("Start review") {
                        selectedSubjectForReview = nil
                        showReview = true
                    }
                    .buttonStyle(PrimaryButtonStyle())
                }
            }
        }
    }

    private var headerSubtitle: String {
        if let error = queueManager.lastRefreshError { return error }
        if queueManager.remainingDailyAllowance == 0 {
            return "You've hit your daily limit. Your remaining cards will wait until tomorrow."
        }
        if !dueCards.isEmpty {
            return "\(dueCards.count) cards are ready for review."
        }
        if studySessions.isEmpty {
            return "Pick a topic, make a set, and build your understanding."
        }
        return "Your queue is clear. Use the time to plan your next focused session."
    }

    private var evidenceRows: [EvidenceRow] {
        cachedEvidence
    }

    private func refreshEvidenceIfNeeded() {
        let state = PerformanceSignposts.signposter.beginInterval("dashboard.evidence")
        defer { PerformanceSignposts.signposter.endInterval("dashboard.evidence", state) }
        let scores = ProgressEvidenceService.scoreBySubject(subjects: subjects,
            assessments: academicAssessments, mappings: academicMappings,
            reports: academicReports, workSessions: studySessions)
        cachedEvidence = sortedSubjects.compactMap { subject in
            scores[subject.id].map { EvidenceRow(subject: subject, evidence: $0) }
        }
    }

    private func scheduleDueRefresh() {
        dueRefreshTask?.cancel()
        dueRefreshTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(180))
            if Task.isCancelled { return }
            recomputeDueCards()
            refreshEvidenceIfNeeded()
        }
    }

    private func footerRows(evidence: [EvidenceRow]) -> some View {
        let scoredCount = scoredEvidenceCount(evidence: evidence)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(scoredCount == 0
                     ? "Add a report or assessment to calibrate subject mastery."
                     : "Mastery includes \(scoredCount) scored assessments, averaging \(averageEvidenceMastery(evidence: evidence))%.")
                    .foregroundStyle(IBColors.inkTertiary)
            }
            HStack(spacing: 6) {
                Text("Worked outside Noot?")
                    .foregroundStyle(IBColors.inkTertiary)
                NavigationLink("Add tutoring, Anki or reading") { ExternalActivityView() }
                    .buttonStyle(.link)
            }
        }
        .font(IBTypography.caption)
    }

    private func scoredEvidenceCount(evidence: [EvidenceRow]) -> Int {
        evidence.reduce(0) { $0 + $1.evidence.scoredAssessmentCount }
    }

    private func averageEvidenceMastery(evidence: [EvidenceRow]) -> Int {
        let scored = evidence.filter { $0.evidence.assessmentEvidence != nil }
        guard !scored.isEmpty else { return 0 }
        let total = scored.reduce(0.0) { $0 + $1.mastery }
        return Int((total / Double(scored.count)) * 100)
    }

    private var dailyOverview: some View {
        let reviewed = queueManager.reviewedTodayCount
        let goal = queueManager.dailyGoal
        let progress = min(1, Double(reviewed) / Double(max(goal, 1)))
        let today = studySessions.filter { IBLocalClock.calendar.isDate($0.endDate, inSameDayAs: IBLocalClock.now) }
        let minutes = Int(today.reduce(0) { $0 + max(0, $1.duration) } / 60)
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 20) {
                ZStack {
                    Circle().stroke(.white.opacity(0.2), lineWidth: 7)
                    Circle().trim(from: 0, to: progress)
                        .stroke(.white, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(reduceMotion ? nil : IBAnimation.smooth, value: progress)
                    Text("\(Int(progress * 100))%").font(.headline.monospacedDigit())
                }
                .frame(width: 66, height: 66)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Daily review goal").font(.callout.weight(.medium))
                    Text("\(reviewed) of \(goal) cards")
                        .font(.system(size: 25, weight: .bold, design: .rounded))
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 6) {
                    Label("\(profile?.activeStreak() ?? 0) day streak", systemImage: "flame.fill")
                        .font(.headline)
                    Text("\(minutes) min studied today").font(.callout)
                }
            }
            .foregroundStyle(.white)
            .padding(24)
            .background(IBGradient.studyHeader, in: RoundedRectangle(cornerRadius: 16))

            LazyVGrid(columns: metricColumns, spacing: 12) {
                StudioMetricTile(value: "\(dueBacklogCount)", label: "Cards due", symbol: "tray")
                StudioMetricTile(value: "\(newCardsCount)", label: "New cards", symbol: "square.stack")
                StudioMetricTile(value: "\(today.count)", label: "Sessions today", symbol: "calendar")
                StudioMetricTile(value: "\(today.reduce(0) { $0 + $1.xpEarned })", label: "Session XP today", symbol: "bolt.fill")
            }
        }
    }

    private var nextPlans: some View {
        let upcoming = plans.filter { !$0.isCompleted && $0.pausedSessionData != nil }
            + plans.filter { $0.pausedSessionData == nil && !$0.isFollowUpReview && ($0.isActive || $0.isUpcoming) }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Up next", systemImage: "calendar").font(IBTypography.sectionTitle)
                Spacer()
                NavigationLink("Calendar") { StudyPlannerView() }.buttonStyle(.link)
            }
            if upcoming.isEmpty {
                Text("No sessions scheduled.").foregroundStyle(.secondary)
                NavigationLink("Plan a session") { StudyPlannerView() }.buttonStyle(.link)
            }
            ForEach(upcoming.prefix(3)) { plan in
                Button { activePlan = plan } label: {
                    HStack(spacing: 10) {
                        Capsule().fill(IBColors.subjectColor(for: plan.subjectName)).frame(width: 4, height: 40)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(plan.subjectName).font(.headline)
                            if !plan.selectionSummary.isEmpty {
                                Text(plan.selectionSummary).font(.callout).lineLimit(1).help(plan.selectionSummary)
                            }
                            Text(plan.pausedSession.map { "Resume · \($0.timeLabel) saved" } ?? "\(plan.scheduledTimeFormatted) · \(plan.durationMinutes) min")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: plan.isActive || plan.pausedSessionData != nil ? "play.fill" : "chevron.right")
                            .foregroundStyle(IBColors.accent)
                    }
                    .padding(.vertical, 4).contentShape(Rectangle()).hoverHighlight()
                }
                .buttonStyle(IBPressStyle())
            }
        }
        .padding(20)
    }

    private var focusGrid: some View {
        VStack(spacing: 16) {
            StudyPanelPair { nextPlans } right: { reviewFocus }
            workspaceSignal
        }
    }

    private var reviewFocus: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("Review queue", systemImage: "rectangle.stack").font(IBTypography.sectionTitle)
                Spacer()
                Text("\(dueCards.count) ready").font(.callout).foregroundStyle(.secondary)
            }

            if dueCards.isEmpty {
                Text(queueManager.remainingDailyAllowance == 0
                     ? "You've hit today's limit. It resets tomorrow."
                     : "You're caught up. Cards appear here when they are ready.")
                    .font(IBTypography.body13)
                    .foregroundStyle(IBColors.inkSecondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(subjectsWithDueCards.prefix(5), id: \.id) { subject in
                        Button {
                            selectedSubjectForReview = subject
                            showReview = true
                        } label: {
                            DashboardQueueRow(subject: subject, dueCount: queueManager.dueCount(for: subject))
                        }
                        .buttonStyle(IBPressStyle())
                    }
                }
            }
        }
        .padding(20)
    }

    private var subjectsWithDueCards: [Subject] {
        sortedSubjects
            .filter { queueManager.dueCount(for: $0) > 0 }
            .sorted { queueManager.dueCount(for: $0) > queueManager.dueCount(for: $1) }
    }

    private var workspaceSignal: some View {
        HStack(spacing: 12) {
            Image(systemName: "sparkles").font(.title3).foregroundStyle(IBColors.accent)
            Text(studySignalText).font(.body).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            NavigationLink("Ask ARIA") { ARIAChatView() }.buttonStyle(.link)
        }
        .padding(16)
        .background(IBColors.accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
    }

    private var studySignalText: String {
        if queueManager.remainingDailyAllowance == 0 {
            return "Your review limit resets tomorrow."
        }
        if let card = dueCards.first(where: { !$0.topicName.isEmpty && $0.subject != nil }),
           let subject = card.subject {
            return "Start with \(card.topicName) in \(subject.name). Try answering from memory before checking the card."
        }
        if let weakest = evidenceRows.min(by: { $0.mastery < $1.mastery }), weakest.mastery < 0.7 {
            return "\(weakest.subject.name) is your current focus (\(Int(weakest.mastery*100))% mastery). Generate a few fresh cards or review its weakest subunit."
        }
        if let first = sortedSubjects.first {
            return "Choose a topic in \(first.name) for your next session."
        }
        return "Choose a subject to start studying."
    }

    private func subjectPortfolio(evidence: [EvidenceRow]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            StudioSectionHeader(
                "Subjects",
                symbol: "books.vertical"
            ) {
                NavigationLink("View all") {
                    SubjectsGridView()
                }
                .buttonStyle(.link)
                .font(IBTypography.caption)
            }

            if sortedSubjects.isEmpty {
                EmptyStateView(icon: "books.vertical", title: "No subjects yet", message: "Complete onboarding or add subjects to begin building a study plan.")
                    .frame(maxWidth: .infinity)
            } else {
                let masteryBySubject = Dictionary(uniqueKeysWithValues: evidence.map { ($0.subject.id, $0.evidence.blendedMastery ?? 0) })
                LazyVStack(spacing: 0) {
                    ForEach(sortedSubjects, id: \.id) { subject in
                        NavigationLink {
                            SubjectDetailView(subject: subject)
                        } label: {
                            SubjectWorkspaceRow(subject: subject, dueCount: scopedDueCount(for: subject), mastery: masteryBySubject[subject.id] ?? 0)
                                .hoverHighlight(cornerRadius: IBRadius.card)
                        }
                        .buttonStyle(IBPressStyle())
                    }
                }
                .surfaceCard()
            }
        }
    }

    private func scopedDueCount(for subject: Subject) -> Int {
        dueCards.filter { $0.subject?.id == subject.id }.count
    }
}

private struct DashboardQueueRow: View {
    let subject: Subject
    let dueCount: Int
    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(IBColors.subjectColor(for: subject.name))
                .frame(width: 7, height: 7)
            Text(subject.name)
                .font(.system(size: 13))
                .foregroundStyle(IBColors.ink)
            Text(subject.level)
                .font(IBTypography.caption11)
                .foregroundStyle(IBColors.inkTertiary)
            Spacer()
            Text("\(dueCount)")
                .font(.system(size: 13).monospacedDigit())
                .foregroundStyle(IBColors.inkSecondary)
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(IBColors.inkTertiary)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 7)
        .contentShape(Rectangle())
        .hoverHighlight()
    }
}
