import SwiftUI
import SwiftData

struct ReviewSessionView: View {
    @AppStorage("autoPlayNext") private var autoPlayNext = false
    @AppStorage("reviewOrder") private var reviewOrder = "spaced"
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(ProgressionEventCenter.self) private var progressionEvents
    @Environment(ReviewQueueManager.self) private var queueManager
    @Query private var profiles: [UserProfile]
    @Query(sort: \StudyCard.nextReviewDate) private var allReviewCards: [StudyCard]
    @Query(sort: \StudySession.endDate, order: .reverse) private var studySessions: [StudySession]
    // `var` + defaults so the memberwise initializer keeps its arguments —
    // callers pass `filterSubject:`/`filterPlan:`/`reviewScopeSession:` — and
    // never mutates them after init.
    var filterSubject: Subject? = nil
    var filterPlan: StudyPlan? = nil
    var reviewScopeSession: StudySession? = nil
    /// Explicit saved-set review may include cards not yet due. The normal
    /// daily allowance and duplicate-review checks still apply.
    var practiceCards: [StudyCard]? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var cardFlipNamespace
    @State private var cards: [StudyCard] = []
    @State private var currentIndex = 0
    @State private var isFlipped = false
    @State private var awaitingNextCard = false
    @State private var sessionComplete = false
    @State private var sessionXP = 0
    /// XP already paid to the profile for rated cards, so finishing doesn't pay it twice.
    @State private var recordedRatingXP = 0
    @State private var sessionQualities: [RecallQuality] = []
    @State private var sessionCorrect = 0
    @State private var sessionStartTime = Date()
    @State private var studySessionID = UUID()
    @State private var showStudyGuide = false
    @State private var generationError: String?
    // Snapshot captured at completion: the reviewed cards are rescheduled on
    // save, so reading cards.count live would show 0 on the completion screen.
    @State private var completedCardCount = 0
    @State private var completedRetentionPercent = 0

    private var currentCard: StudyCard? {
        currentIndex < cards.count ? cards[currentIndex] : nil
    }
    private var activeScope: StudyScope? {
        reviewScopeSession?.studyScope ?? filterPlan?.studyScope
    }
    private var studiedScopes: [StudyScope] {
        StudySession.uniqueStudyScopes(from: studySessions)
    }
    private var scopeSummary: String? {
        let summary = activeScope?.summary.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return summary.isEmpty ? nil : summary
    }
    private var progress: Double {
        guard !cards.isEmpty else { return 0 }
        return Double(min(currentIndex + 1, cards.count)) / Double(cards.count)
    }
    private var dedicatedMinutesDouble: Double {
        Double(ARIAService.normalizedDurationMinutes(Date().timeIntervalSince(sessionStartTime) / 60))
    }
    /// Running total for the in-session counter, priced by the same engine
    /// that awards the XP at completion.
    private var liveSessionXP: Int {
        XPCalculator.xp(forQualities: sessionQualities, intensity: profiles.first?.studyIntensity ?? .average)
    }
    private var reloadSignature: String {
        // Cheap change fingerprint. Uses counts rather than boundary ids: a
        // rated card jumps to the end of the nextReviewDate sort, so a boundary
        // id flips on EVERY rating and would trigger a full queue rebuild
        // (resetting the progress header to "Card 1 of N" and re-filtering the
        // whole store per rating). Counts only change on card add/remove —
        // exactly the cases that need a rebuild (generate-more, external edits).
        let latestSessionID = studySessions.first?.id.uuidString ?? ""
        let planID = filterPlan?.id.uuidString ?? ""
        let scopeSessionID = reviewScopeSession?.id.uuidString ?? ""
        let subjectName = filterSubject?.name ?? ""
        return "\(allReviewCards.count)|\(studySessions.count)|\(latestSessionID)|\(planID)|\(scopeSessionID)|\(subjectName)"
    }
    private var fsrsPreviews: [RecallQuality: FSRSReviewPreview] {
        guard let currentCard else { return [:] }
        return Dictionary(
            FSRSScheduler.previews(for: currentCard).map { ($0.quality, $0) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    var body: some View {
        NavigationStack {
            Group {
                if sessionComplete {
                    completionView.transition(.opacity)
                } else if cards.isEmpty {
                    emptyState
                } else if let card = currentCard {
                    activeSession(card: card)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(IBColors.canvas)
            .animation(reduceMotion ? nil : IBAnimation.page, value: sessionComplete)
            .navigationTitle(filterSubject?.name ?? activeScope?.subjectName ?? "Flashcard Review")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { showStudyGuide = true } label: {
                        Label("Guide", systemImage: "book")
                    }
                }
            }
        }
        .onAppear { loadCards() }
        .onChange(of: reloadSignature) { _, _ in
            loadCards()
        }
        .onDisappear {
            // Closing the sheet mid-session still logs the cards already rated.
            // Otherwise they are rescheduled, but their time, XP and session
            // never reach analytics or the study history.
            if !sessionComplete && !sessionQualities.isEmpty {
                cards = Array(cards.prefix(sessionQualities.count))
                completeSession(closedEarly: true)
            }
        }
        .sheet(isPresented: $showStudyGuide) {
            StudyGuideView(subject: filterSubject, mode: sessionComplete ? .weakTopics : .preSession)
        }
        .frame(minWidth: 600, minHeight: 500)
    }

    // MARK: - Active Session
    private func activeSession(card: StudyCard) -> some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Text("Card \(currentIndex + 1) of \(cards.count)")
                        .font(.system(size: 18, weight: .semibold).monospacedDigit())
                        .contentTransition(.numericText())
                    Spacer(minLength: 4)
                    Text("\(queueManager.reviewedTodayCount) of \(queueManager.dailyGoal) today")
                        .font(.callout.monospacedDigit()).foregroundStyle(.white.opacity(0.85))
                    Text("+\(liveSessionXP) XP")
                        .font(.callout.weight(.semibold).monospacedDigit())
                        .contentTransition(.numericText())
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(.white.opacity(0.16), in: Capsule())
                }
                if let subject = card.subject {
                    Text("\(subject.name) \(subject.level)" + (scopeSummary.map { " · \($0)" } ?? ""))
                        .font(.callout).lineLimit(1)
                } else if let scopeSummary {
                    Text(scopeSummary).font(.callout).lineLimit(1)
                }
                GeometryReader { proxy in
                    Capsule().fill(.white.opacity(0.23)).overlay(alignment: .leading) {
                        Capsule().fill(.white).frame(width: proxy.size.width * CGFloat(progress))
                    }
                }
                .frame(height: 5)
                .accessibilityHidden(true)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
            .background(IBGradient.studyHeader)

            ScrollView {
                if let generationError { errorBanner(generationError).padding(.horizontal, 24) }
                RecallCardView(card: card, revealed: $isFlipped)
                    .id(card.id)
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(x: 10)))
                    .frame(maxWidth: 820)
                    .padding(24)
                    .frame(maxWidth: .infinity)
            }

            // Action bar. An unanswered multiple-choice card has its own Check
            // answer button, so there is nothing to show here yet.
            if awaitingNextCard || isFlipped || !hasValidChoices(card) {
                actionBar
            }
        }
    }

    private func hasValidChoices(_ card: StudyCard) -> Bool {
        card.cardStyle == .multipleChoice &&
            CardGeneratorService.validatedChoices(back: card.back, choices: card.choices) != nil
    }

    private var actionBar: some View {
        HStack(spacing: 12) {
            if awaitingNextCard {
                Spacer()
                Button("Next card") { advanceCard() }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.space, modifiers: [])
            } else if isFlipped {
                let previews = fsrsPreviews
                Spacer()
                QualityButton(label: "Again", color: IBColors.danger, detail: previews[.again]?.intervalLabel) { rateCard(.again) }
                    .keyboardShortcut("1", modifiers: [])
                QualityButton(label: "Hard", color: IBColors.warning, detail: previews[.hard]?.intervalLabel) { rateCard(.hard) }
                    .keyboardShortcut("2", modifiers: [])
                QualityButton(label: "Good", color: IBColors.ink, detail: previews[.good]?.intervalLabel) { rateCard(.good) }
                    .keyboardShortcut("3", modifiers: [])
                QualityButton(label: "Easy", color: IBColors.accent, detail: previews[.easy]?.intervalLabel) { rateCard(.easy) }
                    .keyboardShortcut("4", modifiers: [])
            } else {
                Spacer()
                Button {
                    if reduceMotion { isFlipped = true } else { withAnimation(IBAnimation.snappy) { isFlipped = true } }
                    IBHaptics.light()
                } label: {
                    Text("Show answer").frame(minWidth: 160)
                }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.space, modifiers: [])
                Spacer()
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        .background(IBColors.surface)
    }

    // MARK: - Logic
    private func loadCards() {
        // Once a session is complete the queue has been consumed; ignore the
        // post-save @Query reload so the completion screen keeps its snapshot
        // instead of being replaced by an empty state.
        guard !sessionComplete, sessionQualities.isEmpty else { return }
        guard let day = queueManager.refreshDueCardsSynchronously(context: context) else {
            cards = []
            return
        }
        // Every load rebuilds the queue from scratch, so park the cursor on the
        // first card. Keeping an old index can point beyond a shorter queue.
        currentIndex = 0
        isFlipped = false
        let now = Date()
        let startingEmpty = cards.isEmpty
        if let practiceCards {
            cards = orderedForReview(day.limited(practiceCards))
            if startingEmpty { sessionStartTime = Date() }
            return
        }
        // The global session must display exactly the cards counted by the
        // sidebar and dashboard. Scoped sessions keep their explicit filter
        // and fallback behavior below.
        if filterSubject == nil, activeScope == nil {
            cards = orderedForReview(queueManager.dueCards)
            if startingEmpty { sessionStartTime = Date() }
            return
        }
        let allCandidates: [StudyCard]
        if let subject = filterSubject {
            allCandidates = subject.cards
        } else {
            allCandidates = allReviewCards
        }

        let eligibleCandidates: [StudyCard]
        if let activeScope {
            eligibleCandidates = allCandidates.filter { activeScope.matches($0) }
        } else if studiedScopes.isEmpty {
            // The dashboard and queue manager treat all cards as eligible
            // before the learner has created a scoped study session. The
            // review sheet must make the same cards available.
            eligibleCandidates = allCandidates
        } else {
            eligibleCandidates = allCandidates.filter { card in
                studiedScopes.contains { $0.matches(card) }
            }
        }

        let dueCards = eligibleCandidates.filter { $0.nextReviewDate <= now }
        let scopedDueCards = filteredCards(from: dueCards)

        if !scopedDueCards.isEmpty {
            cards = orderedForReview(day.limited(scopedDueCards))
        } else {
            cards = []
        }

        // The session timer starts with the first load.
        if startingEmpty { sessionStartTime = Date() }
    }

    private func filteredCards(from candidates: [StudyCard]) -> [StudyCard] {
        let scopedCards: [StudyCard]
        if let activeScope, activeScope.hasFilters {
            scopedCards = candidates.filter { activeScope.matches($0) }
        } else {
            scopedCards = candidates
        }

        return scopedCards.sorted { $0.nextReviewDate < $1.nextReviewDate }
    }

    private func orderedForReview(_ candidates: [StudyCard]) -> [StudyCard] {
        let ordered: [StudyCard]
        switch reviewOrder {
        case "random": ordered = candidates.shuffled()
        case "weakest":
            ordered = candidates.sorted {
                if $0.proficiency.sortOrder != $1.proficiency.sortOrder {
                    return $0.proficiency.sortOrder < $1.proficiency.sortOrder
                }
                if $0.easeFactor != $1.easeFactor { return $0.easeFactor < $1.easeFactor }
                return $0.nextReviewDate < $1.nextReviewDate
            }
        default: ordered = candidates
        }
        return ReviewDailyLimitPolicy.prioritized(ordered, subject: ReviewDailyLimitPolicy.prioritySubject)
    }

    private func advanceCard() {
        guard awaitingNextCard, currentIndex + 1 < cards.count else { return }
        awaitingNextCard = false
        isFlipped = false
        if reduceMotion { currentIndex += 1 }
        else { withAnimation(IBAnimation.snappy) { currentIndex += 1 } }
    }

    private func fallbackScopedCards(from candidates: [StudyCard], now: Date) -> [StudyCard] {
        let scopedCards = filteredCards(from: candidates)
        return scopedCards.sorted { lhs, rhs in
            let lhsIsDue = lhs.nextReviewDate <= now
            let rhsIsDue = rhs.nextReviewDate <= now
            if lhsIsDue != rhsIsDue {
                return lhsIsDue && !rhsIsDue
            }
            if lhs.proficiency != rhs.proficiency {
                return lhs.proficiency.sortOrder < rhs.proficiency.sortOrder
            }
            if lhs.nextReviewDate != rhs.nextReviewDate {
                return lhs.nextReviewDate < rhs.nextReviewDate
            }
            return lhs.createdDate > rhs.createdDate
        }
    }

    private func rateCard(_ quality: RecallQuality) {
        guard !awaitingNextCard, let card = currentCard else { return }
        let day: ReviewDailyLimitPolicy.Day
        do {
            day = try ReviewDailyLimitPolicy.day(in: context)
            guard day.canReview(card) else {
                generationError = day.remaining == 0
                    ? "You've hit your \(day.maximum)-card daily limit. Turn it off in Settings under Flashcards to keep going."
                    : "This card or a matching copy has already been reviewed today."
                return
            }
            try FSRSScheduler.applyReview(to: card, quality: quality)
        } catch {
            generationError = "Could not schedule this review: \(error.localizedDescription)"
            return
        }
        sessionQualities.append(quality)
        if quality == .good || quality == .easy { sessionCorrect += 1 }
        let review = ReviewSession(
            cardID: card.id,
            subjectName: card.subject?.name ?? "",
            topicName: card.topicName,
            qualityRating: quality.rawValue,
            studySessionID: studySessionID
        )
        FSRSScheduler.configure(review, quality: quality)
        context.insert(review)
        if let p = profiles.first {
            // Safe to repeat: only the first review of the day moves the streak.
            p.checkAndUpdateStreak()
            NotificationService.refreshStreakWarning(for: p)
            let earned = XPCalculator.xp(forQualities: sessionQualities, intensity: p.studyIntensity)
            p.recordXP(earned - recordedRatingXP)
            recordedRatingXP = earned
        }
        queueManager.recordReview(of: card, checkedDay: day)
        switch quality { case .again: IBHaptics.warning(); case .hard: IBHaptics.light(); case .good: IBHaptics.medium(); case .easy: IBHaptics.success() }
        if day.remaining <= 1 || currentIndex + 1 >= cards.count {
            cards = Array(cards.prefix(currentIndex + 1))
            completeSession()
        }
        else {
            awaitingNextCard = true
            if autoPlayNext { advanceCard() }
        }
    }

    private func completeSession(closedEarly: Bool = false) {
        if let p = profiles.first {
            sessionXP = XPCalculator.xp(forQualities: sessionQualities, intensity: p.studyIntensity)
            p.recordXP(sessionXP - recordedRatingXP)
            recordedRatingXP = sessionXP
        }
        // Snapshot before the cards are rescheduled on save so the completion
        // screen shows the real numbers, not the emptied due queue.
        completedCardCount = cards.count
        completedRetentionPercent = cards.isEmpty ? 0 : sessionCorrect * 100 / cards.count
        if !closedEarly { filterPlan?.isCompleted = true }
        let today = Calendar.current.startOfDay(for: Date())
        let pred = #Predicate<StudyActivity> { $0.date == today }
        if let a = try? context.fetch(FetchDescriptor(predicate: pred)).first {
            a.cardsReviewed += cards.count; a.xpEarned += sessionXP; a.minutesStudied += dedicatedMinutesDouble
        } else {
            context.insert(StudyActivity(date: today, cardsReviewed: cards.count, minutesStudied: dedicatedMinutesDouble, xpEarned: sessionXP))
        }

        // Log StudySession
        let topics = if let activeScope, !activeScope.topicNames.isEmpty {
            activeScope.topicNames.joined(separator: ", ")
        } else {
            Set(cards.compactMap { $0.topicName }).sorted().joined(separator: ", ")
        }
        let subjectNames = Set(cards.compactMap { $0.subject?.name })
        let subjectName = filterSubject?.name ?? activeScope?.subjectName
            ?? (subjectNames.count == 1 ? subjectNames.first ?? "Mixed" : "Mixed")
        let groupedRatings = Dictionary(grouping: Array(zip(cards, sessionQualities))) {
            "\($0.0.topicName)|\($0.0.subtopic)"
        }
        let evidence = groupedRatings.values.map { entries in
            let reviewed = entries.count
            let correct = entries.filter { $0.1 == .good || $0.1 == .easy }.count
            let averageConfidence = entries.isEmpty ? 1 : Int(
                round(entries.reduce(0.0) {
                    let value: Double = switch $1.1 {
                    case .again: 1
                    case .hard: 2
                    case .good: 4
                    case .easy: 5
                    }
                    return $0 + value
                } / Double(entries.count))
            )
            return StudySessionSubunitEvidence(
                topicName: entries.first?.0.topicName ?? "",
                subtopicName: entries.first?.0.subtopic ?? "",
                minutes: dedicatedMinutesDouble * Double(reviewed) / Double(max(cards.count, 1)),
                confidenceRating: averageConfidence,
                cardsReviewed: reviewed,
                correctCount: correct
            )
        }
        let session = StudySession(
            id: studySessionID,
            subjectName: subjectName,
            topicsCovered: topics,
            subtopicsCovered: activeScope?.subtopicNames.joined(separator: ", ") ?? "",
            startDate: sessionStartTime,
            endDate: Date(),
            cardsReviewed: cards.count,
            correctCount: sessionCorrect,
            xpEarned: sessionXP,
            sourcePlanID: filterPlan?.id,
            subunitEvidence: evidence,
            reviewedCardIDs: cards.map(\.id)
        )
        context.insert(session)

        ARIAService.recordReviewSession(
            subjectName: subjectName,
            topics: topics.components(separatedBy: ", ").filter { !$0.isEmpty },
            cardsReviewed: cards.count,
            correctCount: sessionCorrect,
            xpEarned: sessionXP,
            durationMinutes: dedicatedMinutesDouble
        )

        do {
            try context.save()
            generationError = nil
        } catch {
            // A failed save must not be swallowed: roll back the pending
            // reschedules/logs so a retry cannot double-log, and stop short of
            // the completion screen (the reviewed card stays on the last card
            // and can be re-rated to retry).
            context.rollback()
            recordedRatingXP = 0
            generationError = "Could not save your review session: \(error.localizedDescription)"
            return
        }

        // Must run after the ReviewSession, StudyActivity and StudySession records
        // are in the context, or this session's work is invisible to the engine.
        progressionEvents.enqueue(ProgressionService.recompute(context: context))
        queueManager.refreshDueCardsSynchronously(context: context)

        if !closedEarly {
            withAnimation(IBAnimation.smooth) { sessionComplete = true }; IBHaptics.success()
        }

        // Schedule due card reminders
        NotificationService.scheduleDueCardReminders(context: context)
    }

    // MARK: - Empty State
    private var emptyState: some View {
            VStack(spacing: 20) {
                if let generationError, !generationError.isEmpty {
                    errorBanner(generationError)
                }
                Spacer()
            Image(systemName: emptyStateSymbol)
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(emptyStateTint)
                .frame(width: 64, height: 64)
                .background(emptyStateTint.opacity(0.10), in: Circle())
            Text(emptyStateTitle)
                .font(IBTypography.title3)
            Text(emptyStateMessage)
                .font(IBTypography.body13)
                .foregroundStyle(IBColors.inkSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 350)
            HStack(spacing: 8) {
                if queueManager.isLimitEnforced && queueManager.remainingDailyAllowance == 0 {
                    Button("Keep reviewing") { liftDailyLimit() }
                        .buttonStyle(PrimaryButtonStyle())
                        .help("Turns off the daily limit. You can turn it back on in Settings.")
                }
                Button("Close") { dismiss() }
                    .buttonStyle(SecondaryButtonStyle())
            }
            Spacer()
        }
    }

    private func liftDailyLimit() {
        UserDefaults.standard.set(false, forKey: ReviewDailyLimitPolicy.enforceLimitKey)
        generationError = nil
        loadCards()
    }

    private var emptyStateTitle: String {
        if queueManager.remainingDailyAllowance == 0 { return "Daily limit reached" }
        return studySessions.isEmpty ? "No revision yet" : "All caught up"
    }

    private var emptyStateSymbol: String {
        return studySessions.isEmpty ? "book.closed.fill" : "checkmark.circle.fill"
    }

    private var emptyStateTint: Color {
        return studySessions.isEmpty ? IBColors.accent : IBColors.success
    }

    // MARK: - Completion View
    private var completionView: some View {
        VStack(spacing: 24) {
            Spacer()

            if let generationError, !generationError.isEmpty {
                errorBanner(generationError)
                    .frame(maxWidth: 500)
            }

            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 42)).foregroundStyle(IBColors.success)
            Text("Session complete")
                .font(IBTypography.pageTitle)
                .foregroundStyle(IBColors.ink)

            HStack(spacing: 32) {
                StatCard(value: "\(completedCardCount)", label: "Cards")
                StatCard(value: "+\(sessionXP)", label: "XP earned")
                StatCard(value: "\(completedRetentionPercent)%", label: "Recalled")
            }
            .padding(18)
            .frame(maxWidth: 460)
            .background(IBColors.surface, in: RoundedRectangle(cornerRadius: 16))

            HStack(spacing: 12) {
                Button {
                    showStudyGuide = true
                } label: {
                    Text("Review weak topics").frame(minWidth: 130)
                }
                .buttonStyle(SecondaryButtonStyle())

                Button {
                    dismiss()
                } label: {
                    Text("Done").frame(minWidth: 130)
                }
                .buttonStyle(PrimaryButtonStyle())
            }

            Spacer()
        }
        .padding(24)
    }

    private var emptyStateMessage: String {
        if let error = queueManager.lastRefreshError { return error }
        if queueManager.remainingDailyAllowance == 0 {
            return "You've reached the \(queueManager.dailyMaximum)-card limit you set for today. The remaining cards can wait until tomorrow, or you can keep going."
        }
        if practiceCards != nil {
            return "These cards have already been reviewed today. You can still use free practice without changing mastery or your schedule."
        }
        if studySessions.isEmpty {
            return "No revision yet. Complete a study session first, then spaced repetition will use that material."
        }
        if let scopeSummary {
            return "No saved flashcards match \(scopeSummary) yet. Study that scope first and useful cards will be added automatically."
        }
        return "No cards are due."
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(IBColors.danger)
            Text(message)
                .font(.callout)
                .foregroundStyle(IBColors.danger)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24)
    }

}
