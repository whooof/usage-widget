import SwiftUI
import UsageWidgetKit

struct ToolConfigView: View {
    let tool: String
    @ObservedObject var model: AppModel

    @State private var budgetText: String = ""

    private var strings: Strings { model.strings }

    private var sourcePath: String {
        switch tool {
        case "Codex": "codex app-server · ~/.codex/sessions"
        case "Claude Code": "claude get_usage · ~/.claude/projects"
        case "Antigravity": "agy usage --json"
        case "Grok": "grok usage --json · billing"
        default: "—"
        }
    }

    private var currentQuotas: [QuotaWindow] {
        model.snapshot.tools.first { $0.tool == tool }?.quotas ?? []
    }

    private func pingToggle(_ title: String, key: String) -> some View {
        Toggle(title, isOn: Binding(
            get: { model.pingOptions.contains(key) },
            set: { enabled in
                if enabled { model.pingOptions.insert(key) }
                else { model.pingOptions.remove(key) }
            }
        ))
    }

    var body: some View {
        Form {
            Section {
                Label(tool, systemImage: ToolCardView.symbolName(for: tool))
                    .font(.title2.weight(.semibold))
                    .labelStyle(.titleAndIcon)
                    .accessibilityAddTraits(.isHeader)
                LabeledContent(strings.sourceLabel) {
                    Text(sourcePath)
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                LabeledContent(strings.statusLabel) {
                    if let health = model.snapshot.tools.first(where: { $0.tool == tool })?.health,
                       let status = strings.sourceStatus(health) {
                        Text(status).font(.callout).foregroundStyle(.orange)
                            .lineLimit(nil)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if currentQuotas.contains(where: { $0.quality == .stale }) {
                        Text(strings.staleQuota)
                            .font(.callout)
                            .foregroundStyle(.orange)
                    } else if currentQuotas.contains(where: { $0.quality == .estimated }) {
                        Text(strings.estimatedQuota)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    } else if !currentQuotas.isEmpty {
                        Text(strings.liveQuotaActive)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("—").foregroundStyle(.secondary)
                    }
                }
            }
            if tool == "Claude Code" || tool == "Codex" {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent(strings.weeklyBudgetLabel) {
                            TextField(strings.weeklyBudgetLabel, text: $budgetText)
                                .labelsHidden()
                                .textFieldStyle(.roundedBorder)
                                .monospacedDigit()
                                .frame(width: 160)
                                .multilineTextAlignment(.trailing)
                                .onSubmit(saveBudget)
                        }
                        Text(strings.weeklyBudgetCaption)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if let stats = model.snapshot.tools.first(where: { $0.tool == tool }),
               stats.quotas.contains(where: { (stats.quotaHistory[$0.id]?.count ?? 0) > 1 }) {
                Section(strings.quotaHistory) {
                    ForEach(Array(stats.quotas.enumerated()), id: \.offset) { _, quota in
                        if let values = stats.quotaHistory[quota.id], values.count > 1 {
                            LabeledContent(quota.label) {
                                Text(values.map { "\($0)%" }.joined(separator: " → "))
                                    .monospacedDigit()
                                    .multilineTextAlignment(.trailing)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }
            }
            if tool == "Antigravity" {
                if model.recoveryFile != nil {
                    Text(strings.configRecovery).fixedSize(horizontal: false, vertical: true)
                }
                Section {
                    Label("Ping My Agent", systemImage: "paperplane")
                        .font(.headline)
                    Text(strings.pingHint)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    pingToggle(strings.pingShort, key: "5h")
                    pingToggle(strings.pingWeekly, key: "weekly")
                }
                .disabled(model.recoveryFile != nil)
                Section(strings.pingGroups) {
                    ForEach(AgentPing.allCases, id: \.rawValue) { group in
                        VStack(alignment: .leading, spacing: 3) {
                            pingToggle(group == .gemini ? "Gemini Hydrogen (Low)" : "Claude/GPT · Sonnet 5.5 (Low)",
                                       key: group.rawValue)
                            if model.pingFailures.contains(group.rawValue) {
                                Text(strings.pingFailed).font(.callout).foregroundStyle(.orange)
                            }
                            if let time = model.pingSuccess[group.rawValue] {
                                Text("\(strings.pingLast) · \(strings.dateTime(Date(timeIntervalSince1970: time)))")
                                    .font(.callout).foregroundStyle(.secondary)
                            }
                        }
                    }
                    Button(model.pingRunning ? strings.pingBusy : strings.pingNow, action: model.pingNow)
                        .buttonStyle(.borderedProminent)
                        .disabled(model.pingRunning || model.isRefreshing || !model.enabledSources.contains(tool)
                                  || !AgentPing.allCases.contains { model.pingOptions.contains($0.rawValue) })
                }
                .disabled(model.recoveryFile != nil)
            }
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
        .frame(minWidth: 480, idealWidth: 540, maxWidth: 720,
               minHeight: 260, maxHeight: .infinity)
        .environment(\.locale, model.locale)
        .onAppear { budgetText = String(model.weeklyBudget(for: tool)) }
        .onDisappear(perform: saveBudget)
    }

    private func saveBudget() {
        guard let value = Int(budgetText), value >= 0, value != model.weeklyBudget(for: tool) else { return }
        model.setWeeklyBudget(min(value, 1_000_000_000_000), for: tool)
    }
}
