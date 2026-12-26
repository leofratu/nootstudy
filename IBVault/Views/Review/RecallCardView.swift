import SwiftUI

/// The same answer interaction is used by scheduled review and free practice.
struct RecallCardView: View {
    let card: StudyCard
    @Binding var revealed: Bool
    var onAnswer: (Bool) -> Void = { _ in }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedChoice: String?
    @State private var choiceOrder: [String] = []
    @State private var showHint = false
    @AppStorage("showMasteryPercent") private var showMasteryPercent = true

    private var validChoices: [String]? {
        guard card.cardStyle == .multipleChoice else { return nil }
        return CardGeneratorService.validatedChoices(back: card.back, choices: card.choices)
    }

    private var prompt: String {
        CardRecallPresentation.prompt(front: card.front, style: card.cardStyle, revealed: revealed)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(card.topicName).font(.headline).lineLimit(2)
                    Text("\(card.cardStyle.label) · \(card.difficulty.rawValue)")
                        .font(.callout).foregroundStyle(IBColors.inkSecondary)
                }
                Spacer()
                if showMasteryPercent {
                    let mastery = Int((ProficiencyTracker.masteryValue(for: card) * 100).rounded())
                    VStack(alignment: .trailing, spacing: 4) {
                        Text("\(mastery)% mastery").font(.callout.weight(.semibold)).foregroundStyle(IBColors.accent)
                        Text(card.proficiency.stageName).font(.caption).foregroundStyle(IBColors.inkSecondary)
                    }
                    .fixedSize()
                }
            }
            Divider()
            FormattedMessageContent(text: prompt)
                .font(.system(size: 20, weight: .medium))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let choices = validChoices {
                VStack(spacing: 10) {
                    ForEach(Array((choiceOrder.isEmpty ? choices : choiceOrder).enumerated()), id: \.offset) { index, choice in
                        choiceButton(choice, index: index)
                    }
                    if !revealed {
                        Button("Check answer") {
                            guard let selectedChoice else { return }
                            onAnswer(CardRecallPresentation.isCorrect(selectedChoice, answer: card.back))
                            revealed = true
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(selectedChoice == nil)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
            } else if card.cardStyle == .multipleChoice {
                Label("This card has incomplete options. You can still reveal its answer.", systemImage: "exclamationmark.triangle")
                    .font(IBTypography.caption).foregroundStyle(IBColors.coral)
            }
            if revealed {
                Divider()
                if let selectedChoice {
                    Label(CardRecallPresentation.isCorrect(selectedChoice, answer: card.back) ? "Correct" : "Check the answer below",
                          systemImage: CardRecallPresentation.isCorrect(selectedChoice, answer: card.back) ? "checkmark.circle.fill" : "xmark.circle")
                        .font(IBTypography.headline)
                        .foregroundStyle(CardRecallPresentation.isCorrect(selectedChoice, answer: card.back) ? IBColors.success : IBColors.coral)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Answer").font(.headline).foregroundStyle(IBColors.accent)
                    FormattedMessageContent(text: card.back)
                        .textSelection(.enabled)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(IBColors.accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
                .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(y: 6)))
                if let url = card.sourceURL, let title = card.sourceTitle {
                    Link(destination: url) { Label(title, systemImage: "arrow.up.right") }
                        .font(IBTypography.caption)
                }
            } else if let hint = card.hint, !hint.isEmpty {
                if showHint {
                    Label(hint, systemImage: "lightbulb")
                        .font(IBTypography.body).foregroundStyle(IBColors.inkSecondary)
                } else {
                    Button("Show hint") { showHint = true }.buttonStyle(.borderless)
                }
            }
        }
        .foregroundStyle(IBColors.ink)
        .padding(24)
        .frame(maxWidth: .infinity, minHeight: 320, alignment: .topLeading)
        .background(IBColors.surface, in: RoundedRectangle(cornerRadius: 18))
        .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: revealed)
        .animation(reduceMotion ? nil : IBAnimation.page, value: selectedChoice)
        .animation(reduceMotion ? nil : IBAnimation.page, value: showHint)
        .onAppear { resetChoices() }
        .onChange(of: card.id) { _, _ in resetChoices() }
    }

    private func resetChoices() {
        selectedChoice = nil
        showHint = false
        choiceOrder = (validChoices ?? []).shuffled()
    }

    private func choiceButton(_ choice: String, index: Int) -> some View {
        let correct = CardRecallPresentation.isCorrect(choice, answer: card.back)
        let selected = selectedChoice == choice
        let tint = revealed && correct ? IBColors.success : revealed && selected ? IBColors.coral : selected ? IBColors.accent : IBColors.inkSecondary
        return Button {
            selectedChoice = choice
        } label: {
            HStack(alignment: .top, spacing: 14) {
                Text(String(UnicodeScalar(65 + index)!)).font(IBTypography.mono)
                    .frame(width: 26, height: 26)
                    .foregroundStyle((revealed && correct) || selected ? tint : IBColors.ink)
                    .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
                Text(choice).font(IBTypography.body).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                if revealed && (correct || selected) {
                    Image(systemName: correct ? "checkmark.circle.fill" : "xmark.circle.fill")
                } else {
                    Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                }
            }
            .foregroundStyle(tint)
            .padding(12)
            .background((revealed && correct) || selected ? tint.opacity(0.08) : IBColors.canvas, in: RoundedRectangle(cornerRadius: IBRadius.md))
            .overlay {
                RoundedRectangle(cornerRadius: IBRadius.md)
                    .strokeBorder((revealed && correct) || selected ? tint : IBColors.border, lineWidth: 1)
            }
            .contentShape(Rectangle())
            .hoverHighlight(cornerRadius: IBRadius.md)
        }
        .buttonStyle(IBPressStyle())
        .disabled(revealed)
        .accessibilityLabel("Option \(index + 1): \(choice)")
        .accessibilityValue(revealed && correct ? "Correct answer" : selected ? "Selected" : "")
    }
}

nonisolated enum CardRecallPresentation {
    static func prompt(front: String, style: CardStyle, revealed: Bool) -> String {
        guard style == .cloze else { return front }
        return front.replacingOccurrences(of: #"\{\{c\d+::(.*?)(?:::[^}]+)?\}\}"#,
                                         with: revealed ? "$1" : "______",
                                         options: .regularExpression)
    }

    static func isCorrect(_ choice: String, answer: String) -> Bool {
        choice.trimmingCharacters(in: .whitespacesAndNewlines)
            .caseInsensitiveCompare(answer.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
    }
}
