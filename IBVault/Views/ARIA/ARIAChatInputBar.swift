import SwiftUI

/// Isolated input bar + configuration rail so streaming token writes do not invalidate the parent chat view.
/// Only this view and the streaming row observe `ARIAStreamStore`.
struct ARIAChatInputBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool
    var streamStore: ARIAStreamStore
    @Binding var inputText: String

    let selectedProvider: AIProviderKind
    let selectedModel: String
    let selectedReasoningEffort: AIReasoningEffort
    let selectedVerbosity: AIResponseVerbosity
    let selectedWebSearchMode: AIWebSearchMode
    let geminiCreativityName: String

    @Binding var reasoningEffortRaw: String
    @Binding var verbosityRaw: String
    @Binding var webSearchModeRaw: String
    @Binding var ariaTemperature: Double

    let onSend: (String) -> Void
    let onCancel: () -> Void
    let onSelectProvider: (AIProviderKind) -> Void
    let onSetModel: (String) -> Void

    var body: some View {
        VStack(spacing: 8) {
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Ask ARIA…", text: $inputText, axis: .vertical)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .font(.body)
                    .lineLimit(1...5)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 9)
                    .onSubmit { onSend(inputText) }
                    .disabled(streamStore.isLoading)

                Button {
                    if streamStore.isLoading {
                        onCancel()
                    } else {
                        onSend(inputText)
                    }
                } label: {
                    let canSend = !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || streamStore.isLoading
                    Image(systemName: streamStore.isLoading ? "stop.fill" : "arrow.up")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                        .background(canSend ? IBColors.accentFill : IBColors.inkTertiary, in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !streamStore.isLoading)
                .help(streamStore.isLoading ? "Stop response" : "Send message")
                .accessibilityLabel(streamStore.isLoading ? "Stop response" : "Send message")
            }
            Divider()
            configurationRail.padding(.horizontal, 6)
        }
        .padding(10)
        .background(IBColors.surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(focused ? IBColors.accent : IBColors.border, lineWidth: focused ? 1.5 : 1)
        }
        .animation(reduceMotion ? nil : IBAnimation.page, value: focused)
        .frame(maxWidth: 850)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(IBColors.canvas)
    }

    private var configurationRail: some View {
        HStack(spacing: 8) {
            Menu {
                Section("Provider") {
                    ForEach(AIProviderKind.allCases) { provider in
                        Button {
                            onSelectProvider(provider)
                        } label: {
                            Label(
                                provider.displayName,
                                systemImage: provider == selectedProvider ? "checkmark" : provider.symbolName
                            )
                        }
                    }
                }

                Section("Model") {
                    ForEach(AIConfiguration.knownModels[selectedProvider] ?? []) { option in
                        Button {
                            onSetModel(option.id)
                        } label: {
                            Label(
                                "\(option.name) · \(option.role)",
                                systemImage: option.id == selectedModel ? "checkmark" : "cpu"
                            )
                        }
                    }

                    if !(AIConfiguration.knownModels[selectedProvider] ?? []).contains(where: { $0.id == selectedModel }) {
                        Text("Custom: \(selectedModel)")
                    }
                }

                if selectedProvider == .gemini {
                    Section("Response style") {
                        Button {
                            ariaTemperature = 0.2
                        } label: {
                            Label("Precise", systemImage: geminiCreativityName == "Precise" ? "checkmark" : "scope")
                        }
                        Button {
                            ariaTemperature = 0.7
                        } label: {
                            Label("Balanced", systemImage: geminiCreativityName == "Balanced" ? "checkmark" : "dial.medium")
                        }
                        Button {
                            ariaTemperature = 1.1
                        } label: {
                            Label("Exploratory", systemImage: geminiCreativityName == "Exploratory" ? "checkmark" : "wand.and.stars")
                        }
                    }
                } else {
                    Section("Reasoning") {
                        ForEach(AIConfiguration.supportedReasoningEfforts(for: selectedProvider)) { effort in
                            Button {
                                reasoningEffortRaw = effort.rawValue
                            } label: {
                                let isSelected = effort == selectedReasoningEffort
                                Label(
                                    effort.displayName,
                                    systemImage: isSelected ? "checkmark" : "brain.head.profile"
                                )
                            }
                        }
                    }

                    Section("Answer detail") {
                        ForEach(AIResponseVerbosity.allCases) { verbosity in
                            Button {
                                verbosityRaw = verbosity.rawValue
                            } label: {
                                Label(
                                    verbosity.displayName,
                                    systemImage: verbosity == selectedVerbosity ? "checkmark" : "text.alignleft"
                                )
                            }
                        }
                    }
                }

                if selectedProvider == .codexCLI {
                    Section("Web search") {
                        ForEach(AIWebSearchMode.allCases) { mode in
                            Button {
                                webSearchModeRaw = mode.rawValue
                            } label: {
                                Label(
                                    mode.displayName,
                                    systemImage: mode == selectedWebSearchMode ? "checkmark" : "globe"
                                )
                            }
                        }
                    }
                }
            } label: {
                Label(
                    "\(selectedProvider.shortName) · \(AIConfiguration.modelDisplayName(selectedModel, for: selectedProvider))",
                    systemImage: "slider.horizontal.3"
                )
                .font(.caption.weight(.medium))
                .foregroundStyle(IBColors.inkSecondary)
            }
            .menuStyle(.borderlessButton)
            .lineLimit(1)
            .help("Response settings")

            Spacer()

            if streamStore.isLoading {
                Text(streamStore.statusText)
                    .font(.caption)
                    .foregroundStyle(IBColors.inkSecondary)
                    .lineLimit(1)
            }
        }
        .disabled(streamStore.isLoading)
    }
}
