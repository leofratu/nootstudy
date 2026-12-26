import SwiftUI

struct TopicSelectionView: View {
    let subject: Subject
    @Binding var selection: Set<CardTopicSelection>
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var collapsed: Set<String> = []
    @State private var search = ""
    @State private var expanded: Set<String> = []

    static func togglingUnit(_ names: Set<String>, in selection: Set<CardTopicSelection>) -> Set<CardTopicSelection> {
        let whole = Set(names.map { CardTopicSelection(topic: $0) })
        let other = selection.filter { !names.contains($0.topic) }
        return whole.isSubset(of: selection) ? other : other.union(whole)
    }

    private var curriculum: [CurriculumUnit] {
        SyllabusSeeder.curriculum(for: subject.name, level: subject.level)
    }

    private func matches(_ topic: CurriculumTopic) -> Bool {
        search.isEmpty || topic.name.localizedCaseInsensitiveContains(search)
            || topic.subtopics.contains { $0.localizedCaseInsensitiveContains(search) }
            || (SyllabusSeeder.unitName(for: subject.name, level: subject.level, topicName: topic.name)?.localizedCaseInsensitiveContains(search) == true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("Topics", systemImage: "list.bullet.indent").font(IBTypography.sectionTitle)
                Spacer()
                if !selection.isEmpty {
                    Text("\(selection.count) selected").font(.caption).foregroundStyle(IBColors.inkSecondary)
                    Button("Clear") { selection.removeAll() }.buttonStyle(.borderless)
                }
            }
            TextField("Search units, topics or subtopics", text: $search)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Search topics or subtopics")
            if curriculum.isEmpty {
                Text("No curriculum is available for this subject.")
                    .foregroundStyle(IBColors.inkSecondary)
            } else if !curriculum.flatMap(\.topics).contains(where: matches) {
                ContentUnavailableView.search(text: search)
            } else {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(curriculum, id: \.name) { unit in
                        let visible = unit.topics.filter(matches)
                        if !visible.isEmpty {
                            VStack(alignment: .leading, spacing: 1) {
                                let names = Set(visible.map(\.name))
                                let allSelected = visible.allSatisfy { selection.contains(CardTopicSelection(topic: $0.name)) }
                                let open = !collapsed.contains(unit.name) || !search.isEmpty
                                HStack {
                                    Button {
                                        if open { collapsed.insert(unit.name) } else { collapsed.remove(unit.name) }
                                    } label: {
                                        HStack {
                                            Image(systemName: "chevron.right").font(.caption.bold())
                                                .rotationEffect(.degrees(open ? 90 : 0))
                                            Text(unit.name).font(.headline)
                                            Spacer()
                                        }.contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(!search.isEmpty)
                                    if search.isEmpty {
                                        Button(allSelected ? "Clear unit" : "Select unit") {
                                            selection = Self.togglingUnit(names, in: selection)
                                        }.buttonStyle(.link).font(.callout).fixedSize()
                                    }
                                }
                                .padding(10)
                                .background(IBColors.surfaceRaised, in: RoundedRectangle(cornerRadius: 8))
                                if open {
                                    ForEach(visible, id: \.name) { topic in topicRow(topic) }
                                }
                            }
                        }
                    }
                }
            }
        }
        .foregroundStyle(IBColors.ink)
        .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: collapsed)
    }

    private func topicRow(_ topic: CurriculumTopic) -> some View {
        let whole = CardTopicSelection(topic: topic.name)
        let selected = selection.contains(whole)
        let partialCount = selection.filter { $0.topic == topic.name && !$0.subtopic.isEmpty }.count
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Button {
                    if selected { selection.remove(whole) }
                    else {
                        selection = selection.filter { $0.topic != topic.name }
                        selection.insert(whole)
                    }
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: selected ? "checkmark.square.fill" : (partialCount > 0 ? "minus.square.fill" : "square"))
                            .font(.system(size: 14))
                            .foregroundStyle(selected || partialCount > 0 ? IBColors.accent : IBColors.inkSecondary)
                        Text(topic.name).font(.system(size: 13))
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Text(partialCount > 0 ? "\(partialCount) of \(topic.subtopics.count)" : "\(topic.subtopics.count)")
                            .font(IBTypography.caption.monospacedDigit()).foregroundStyle(IBColors.inkTertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(IBPressStyle())
                .accessibilityLabel("Select \(topic.name)")
                .accessibilityValue(selected ? "Selected" : partialCount > 0 ? "Partially selected" : "Not selected")
                if !topic.subtopics.isEmpty {
                    Button {
                        withAnimation(reduceMotion ? nil : IBAnimation.smooth) {
                            if expanded.contains(topic.name) { expanded.remove(topic.name) }
                            else { expanded.insert(topic.name) }
                        }
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(IBColors.inkTertiary)
                            .rotationEffect(.degrees(expanded.contains(topic.name) ? 90 : 0))
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(IBPressStyle())
                    .accessibilityLabel("\(expanded.contains(topic.name) ? "Collapse" : "Expand") \(topic.name)")
                }
            }
            .padding(.leading, 8).padding(.trailing, 2).padding(.vertical, 3)
            .background(selected || partialCount > 0 ? IBColors.accent.opacity(0.08) : Color.clear, in: RoundedRectangle(cornerRadius: 7))
            .hoverHighlight()

            if expanded.contains(topic.name) || (!search.isEmpty && !topic.name.localizedCaseInsensitiveContains(search)) {
                ForEach(topic.subtopics.filter { search.isEmpty || topic.name.localizedCaseInsensitiveContains(search) || $0.localizedCaseInsensitiveContains(search) }, id: \.self) { subtopic in
                    let scope = CardTopicSelection(topic: topic.name, subtopic: subtopic)
                    Toggle(subtopic, isOn: Binding(
                        get: { selected || selection.contains(scope) },
                        set: { checked in
                            if selected {
                                selection.remove(whole)
                                for sub in topic.subtopics { selection.insert(CardTopicSelection(topic: topic.name, subtopic: sub)) }
                            }
                            if checked { selection.insert(scope) } else { selection.remove(scope) }
                        }
                    ))
                    .toggleStyle(.checkbox)
                    .font(IBTypography.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 30).padding(.vertical, 2)
                }
            }
        }
    }
}
