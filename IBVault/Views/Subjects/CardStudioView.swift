import SwiftUI
import SwiftData

struct CardStudioView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(sort: \Subject.name) private var subjects: [Subject]
    var initialSubject: Subject? = nil
    var initialSelection: Set<CardTopicSelection> = []
    @State private var subjectID: UUID?
    @State private var selection: Set<CardTopicSelection> = []
    @State private var formats: Set<CardStyle> = [.basic]
    @State private var options = CardGenerationOptions.preferred
    @State private var showAdvancedOptions = false
    @State private var drafts: [CardDraft] = []
    @State private var issues: [String] = []
    @State private var status: String?
    @State private var progress = 0.0
    @State private var task: Task<Void, Never>?
    @State private var savedMessage: String?
    @State private var showLibrary = false
    @State private var reuseExisting = true
    @State private var reusedCards: [StudyCard] = []
    @State private var practiceCards: [StudyCard] = []
    @State private var showPractice = false

    private var subject: Subject? { subjects.first { $0.id == subjectID } }
    private var jobs: [CardBatchJob]? {
        try? CardBatchService.plan(scopes: Array(selection), styles: Array(formats), count: options.count)
    }
    private var selectionMinimum: Int { selection.count * formats.count }

    var body: some View {
        GeometryReader { geometry in
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    StudioPageHeader(eyebrow: "Practice / Create", title: "Card studio", symbol: "rectangle.stack.badge.plus", tint: IBColors.accent) {
                        Button { showLibrary = true } label: {
                            Label("Your cards", systemImage: "rectangle.stack")
                        }.buttonStyle(SecondaryButtonStyle())
                    }
                    if subjects.isEmpty && initialSubject == nil {
                        ContentUnavailableView("Add a subject first", systemImage: "books.vertical",
                                               description: Text("Your subjects and curriculum appear here after onboarding."))
                    } else {
                        if let savedMessage {
                            Label(savedMessage, systemImage: "checkmark.circle.fill")
                                .font(IBTypography.body).foregroundStyle(IBColors.success)
                        }
                        if drafts.isEmpty && reusedCards.isEmpty {
                            setup(width: geometry.size.width - 64)
                        } else {
                            preview
                        }
                        if !issues.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Label(drafts.isEmpty ? "Couldn't complete this batch" : "Some cards need another attempt", systemImage: "exclamationmark.triangle")
                                    .font(IBTypography.headline)
                                ForEach(Array(issues.enumerated()), id: \.offset) { _, issue in
                                    Text(issue).font(IBTypography.body).textSelection(.enabled)
                                }
                                NavigationLink("Open AI settings") { SettingsView(initialSection: .assistant) }
                                    .font(IBTypography.body)
                            }
                            .foregroundStyle(IBColors.inkSecondary)
                            .padding(20).surfaceCard()
                        }
                    }
                }
                .animation(reduceMotion ? nil : IBAnimation.page, value: drafts.isEmpty && reusedCards.isEmpty)
                .frame(maxWidth: 1200, alignment: .leading)
                .padding(32).frame(maxWidth: .infinity)
            }
            .background(IBColors.canvas)
            .navigationTitle("Card studio")
            .sheet(isPresented: $showLibrary) {
                NavigationStack { CardLibraryView() }
            }
            .sheet(isPresented: $showPractice) { CardPracticeView(cards: practiceCards) }
        }
        }
        .onAppear {
            if subjectID == nil {
                subjectID = (initialSubject ?? subjects.first)?.id
                selection = initialSelection
                formats = [options.style]
            }
        }
        .onDisappear { task?.cancel() }
        .onChange(of: options) { _, value in value.savePreferences() }
        .onChange(of: formats) { _, value in
            if value.count == 1, let format = value.first { options.style = format }
        }
        .tint(IBColors.accent)
    }

    private func setup(width: CGFloat) -> some View {
        let narrow = width < 770
        let layout = narrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 24))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 28))
        return VStack(alignment: .leading, spacing: 24) {
            let columns = max(1, min(subjects.count, Int(width / 185)))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: columns), spacing: 10) {
                ForEach(subjects) { course in
                    let active = course.id == subjectID
                    Button {
                        guard !active else { return }
                        subjectID = course.id
                        selection.removeAll()
                        savedMessage = nil
                        issues = []
                    } label: {
                        HStack(spacing: 10) {
                            Capsule().fill(active ? Color.white : Color(hex: course.accentColorHex))
                                .frame(width: 4, height: 30)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(course.name).font(.headline).lineLimit(2)
                                Text("\(course.level)  ·  \(SyllabusSeeder.curriculum(for: course.name, level: course.level).count) units")
                                    .font(.callout).foregroundStyle(active ? Color.white.opacity(0.84) : IBColors.inkSecondary)
                            }
                            Spacer(minLength: 0)
                            if active { Image(systemName: "checkmark.circle.fill") }
                        }
                        .foregroundStyle(active ? Color.white : IBColors.ink)
                        .padding(14)
                        .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
                        .background {
                            if active { IBGradient.studyHeader } else { IBColors.surface }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(IBPressStyle())
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
            .animation(reduceMotion ? nil : IBAnimation.page, value: subjectID)
            layout {
                if let subject {
                    ScrollView {
                        TopicSelectionView(subject: subject, selection: $selection)
                            .id(subject.id).padding(20)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: narrow ? 410 : 684)
                    .background(IBColors.surface, in: RoundedRectangle(cornerRadius: 16))
                } else {
                    ContentUnavailableView("Choose a subject", systemImage: "books.vertical",
                                           description: Text("Then select the topics you want to practise."))
                        .frame(maxWidth: .infinity)
                }
                configuration
                    .padding(18)
                    .background(IBColors.surface, in: RoundedRectangle(cornerRadius: 16))
                    .frame(width: narrow ? nil : 380, alignment: .leading)
            }
        }
        .animation(reduceMotion ? nil : IBAnimation.page, value: formats)
        .disabled(task != nil)
        .overlay(alignment: .bottom) {
            if let status, task != nil {
                VStack(spacing: 12) {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(status).font(IBTypography.body)
                        Spacer()
                        Button("Cancel") { task?.cancel() }.buttonStyle(SecondaryButtonStyle())
                    }
                    ProgressView(value: progress).tint(IBColors.accent)
                }
                .padding(20).surfaceCard(prominent: true)
                .disabled(false)
            }
        }
    }

    private var configuration: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Practice set").font(.title3.bold())
                Spacer()
                Text("\(formats.count) \(formats.count == 1 ? "format" : "formats")").font(.callout.monospacedDigit()).foregroundStyle(IBColors.inkSecondary)
            }
            CardCountControl(count: $options.count)
            HStack(spacing: 6) {
                ForEach([5, 10, 15, 20, 30, 50], id: \.self) { value in
                    Button { options.count = value } label: {
                        Text("\(value)").font(.callout.weight(.semibold))
                            .frame(maxWidth: .infinity).padding(.vertical, 7)
                            .foregroundStyle(options.count == value ? Color.white : IBColors.ink)
                            .background(options.count == value ? IBColors.accentFill : IBColors.surfaceRaised,
                                        in: RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(IBPressStyle())
                    .accessibilityLabel("\(value) cards")
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Answer style").font(IBTypography.headline)
                    Spacer()
                    Picker("Answer style", selection: $options.tone) {
                        ForEach(CardTone.allCases) { Text($0.label).tag($0) }
                    }
                    .labelsHidden().frame(width: 160)
                }
                Text(options.tone.summary)
                    .font(IBTypography.caption).foregroundStyle(IBColors.inkSecondary)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Card formats").font(IBTypography.headline)
                ForEach(CardStyle.allCases) { style in
                    Button {
                        if formats.contains(style) { formats.remove(style) } else { formats.insert(style) }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: style.symbol).font(.title2).frame(width: 28)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(style.label).font(.system(size: 13, weight: .medium))
                                Text(style.shortDescription).font(IBTypography.caption).foregroundStyle(IBColors.inkSecondary)
                            }
                            Spacer()
                            Image(systemName: formats.contains(style) ? "checkmark.circle.fill" : "circle")
                        }
                        .foregroundStyle(formats.contains(style) ? IBColors.accent : IBColors.ink)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(formats.contains(style) ? IBColors.highlight : IBColors.surfaceRaised, in: RoundedRectangle(cornerRadius: IBRadius.md))
                        .overlay { RoundedRectangle(cornerRadius: IBRadius.md).strokeBorder(formats.contains(style) ? IBColors.accent : Color.clear) }
                        .contentShape(Rectangle())
                        .hoverHighlight(cornerRadius: IBRadius.md)
                    }.buttonStyle(IBPressStyle())
                    .accessibilityValue(formats.contains(style) ? "Selected" : "Not selected")
                }
            }
            DisclosureGroup("Difficulty & practice skills", isExpanded: $showAdvancedOptions) {
                CardStudioOptionsView(options: $options, showsCount: false, compact: true, showsStyle: false, showsTone: false)
                    .padding(.top, 12)
            }
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                Toggle("Reuse saved cards first", isOn: $reuseExisting).toggleStyle(.checkbox)
                if selection.isEmpty {
                    Text("Select at least one topic to prepare a set.")
                        .font(IBTypography.caption).foregroundStyle(IBColors.inkSecondary)
                } else if formats.isEmpty {
                    Text("Choose at least one card format.")
                        .font(IBTypography.caption).foregroundStyle(IBColors.coral)
                }
                if selectionMinimum > options.count || selectionMinimum > CardGenerationOptions.maximumCount {
                    Text(selectionMinimum > CardGenerationOptions.maximumCount ? "Choose fewer topics or formats to fit a \(CardGenerationOptions.maximumCount)-card batch." : "Increase the count to at least \(selectionMinimum) to include every topic and format.")
                        .font(IBTypography.caption).foregroundStyle(IBColors.coral)
                    if selectionMinimum <= CardGenerationOptions.maximumCount {
                        Button("Use \(selectionMinimum) cards") { options.count = selectionMinimum }
                            .buttonStyle(.borderless)
                    }
                }
                Button(action: generate) {
                    Label(reuseExisting ? "Prepare \(options.count) cards" : "Generate \(options.count) new cards", systemImage: "sparkles")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(jobs == nil)
            }
        }
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Your practice set").font(IBTypography.title3)
                    Text("\(reusedCards.count) saved cards · \(drafts.count) new drafts · \(subject?.name ?? "")")
                        .font(IBTypography.body).foregroundStyle(IBColors.inkSecondary)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { previewActions }
                    VStack(alignment: .leading, spacing: 12) { previewActions }
                }
            }
            ForEach(reusedCards) { card in
                HStack {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("From your library · \(card.topicName)", systemImage: "books.vertical")
                            .font(IBTypography.caption).foregroundStyle(IBColors.accent)
                        Text(card.front).font(IBTypography.body)
                    }
                    Spacer()
                    Button("Revise") { practiceCards = [card]; showPractice = true }.buttonStyle(SecondaryButtonStyle())
                }.padding(20).surfaceCard()
            }
            LazyVStack(spacing: 16) {
                ForEach($drafts) { $draft in
                    CardDraftEditor(draft: $draft) { drafts.removeAll { $0.id == draft.id } }
                }
            }
        }
    }

    @ViewBuilder
    private var previewActions: some View {
        Button("Edit setup") { drafts = []; reusedCards = []; issues = [] }
            .buttonStyle(SecondaryButtonStyle())
        Button(drafts.isEmpty ? "Review this set" : "Save & review") {
            if !drafts.isEmpty {
                save()
                guard drafts.isEmpty else { return }
            }
            practiceCards = reusedCards
            showPractice = true
        }.buttonStyle(PrimaryButtonStyle()).disabled(!drafts.allSatisfy(\.isValid))
        if !drafts.isEmpty {
            Button("Save \(drafts.count) new cards", action: save)
                .buttonStyle(SecondaryButtonStyle()).disabled(!drafts.allSatisfy(\.isValid))
        }
    }

    private func generate() {
        guard let subject, let jobs, task == nil else { return }
        savedMessage = nil
        issues = []
        progress = 0
        status = "Preparing your set…"
        let settings = options
        task = Task { @MainActor in
            defer { task = nil; status = nil }
            do {
                let result = try await CardBatchService.generate(subject: subject, jobs: jobs, options: settings, context: context, reuseExisting: reuseExisting) { current, total, label in
                    progress = Double(current) / Double(max(total, 1))
                    status = "Generating \(current + 1) of \(total) · \(label)"
                }
                try Task.checkCancellation()
                drafts = result.drafts
                reusedCards = result.reusedCards
                issues = result.issues
            } catch is CancellationError {
                status = nil
            } catch { issues = [error.localizedDescription] }
        }
    }

    private func save() {
        guard let subject else { return }
        do {
            let count = try CardBatchService.save(drafts, subject: subject, context: context)
            savedMessage = "\(count) cards saved to \(subject.name)."
            let newIDs = Set(drafts.map(\.id))
            reusedCards.append(contentsOf: subject.cards.filter { newIDs.contains($0.id) })
            drafts = []
            issues = []
        } catch { issues = [error.localizedDescription] }
    }
}

struct CardDraftEditor: View {
    @Binding var draft: CardDraft
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label(draft.style.label, systemImage: draft.style.symbol).font(IBTypography.captionBold)
                Text("· \(draft.topic)").font(IBTypography.caption).foregroundStyle(IBColors.inkSecondary)
                Spacer()
                Button(action: remove) { Image(systemName: "trash") }
                    .buttonStyle(.borderless).accessibilityLabel("Remove card from batch")
            }
            Text("QUESTION").font(IBTypography.captionBold).tracking(1)
                .foregroundStyle(IBColors.accent)
            TextField("Question", text: $draft.front, axis: .vertical)
                .font(.system(size: 19, weight: .semibold)).textFieldStyle(.plain)
                .accessibilityLabel("Card question")
            Divider()
            Text("ANSWER").font(IBTypography.captionBold).tracking(1)
                .foregroundStyle(IBColors.accent)
            TextField("Answer", text: $draft.back, axis: .vertical)
                .textFieldStyle(.roundedBorder).accessibilityLabel("Correct answer")
            if draft.style == .multipleChoice {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Answer choices").font(IBTypography.captionBold)
                    ForEach(draft.choices.indices, id: \.self) { index in
                        HStack {
                            Text(String(UnicodeScalar(65 + index)!)).font(IBTypography.mono)
                            TextField("Option \(index + 1)", text: $draft.choices[index])
                                .textFieldStyle(.roundedBorder)
                        }
                    }
                }
            }
            if !draft.isValid {
                Label(draft.style == .multipleChoice ? "The answer must match exactly one unique choice." : "Check the question, answer and any cloze blank.",
                      systemImage: "exclamationmark.circle")
                    .font(IBTypography.caption).foregroundStyle(IBColors.coral)
            }
        }
        .padding(24).surfaceCard()
    }
}
