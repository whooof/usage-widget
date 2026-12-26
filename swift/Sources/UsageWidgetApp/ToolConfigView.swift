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
                LabeledContent(strings.sourceLabel) {
                    Text(sourcePath)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }

                if tool == "Claude Code" || tool == "Codex" {
                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent(strings.weeklyBudgetLabel) {
                            TextField("", text: $budgetText)
                                .frame(width: 120)
                                .multilineTextAlignment(.trailing)
                                .onSubmit(saveBudget)
                        }
                        Text(strings.weeklyBudgetCaption)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if let stats = model.snapshot.tools.first(where: { $0.tool == tool }) {
                    ForEach(Array(stats.quotas.enumerated()), id: \.offset) { _, quota in
                        if let values = stats.quotaHistory[quota.id], values.count > 1 {
                            LabeledContent(quota.label) {
                                Text(values.map { "\($0)%" }.joined(separator: " → "))
                                    .font(.caption.monospacedDigit()).textSelection(.enabled)
                            }
                        }
                    }
                }
                LabeledContent(strings.statusLabel) {
                    if let health = model.snapshot.tools.first(where: { $0.tool == tool })?.health,
                       let status = strings.sourceStatus(health) {
                        Text(status).font(.caption).foregroundStyle(.orange)
                            .lineLimit(nil)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if currentQuotas.contains(where: { $0.quality == .stale }) {
                        Text(strings.staleQuota)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    } else if currentQuotas.contains(where: { $0.quality == .estimated }) {
                        Text(strings.estimatedQuota)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if !currentQuotas.isEmpty {
                        Text(strings.liveQuotaActive)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("—").foregroundStyle(.secondary)
                    }
                }
            }
            if tool == "Antigravity" {
                if model.recoveryFile != nil {
                    Text(strings.configRecovery).fixedSize(horizontal: false, vertical: true)
                }
                Section("Ping My Agent") {
                    pingToggle(strings.pingShort, key: "5h")
                    pingToggle(strings.pingWeekly, key: "weekly")
                    ForEach(AgentPing.allCases, id: \.rawValue) { group in
                        VStack(alignment: .leading, spacing: 3) {
                            pingToggle(group == .gemini ? "Gemini Hydrogen (Low)" : "Claude/GPT · Sonnet 5.5 (Low)",
                                       key: group.rawValue)
                            if model.pingFailures.contains(group.rawValue) {
                                Text(strings.pingFailed).font(.caption).foregroundStyle(.orange)
                            }
                            if let time = model.pingSuccess[group.rawValue] {
                                Text("\(strings.pingLast) · \(strings.dateTime(Date(timeIntervalSince1970: time)))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    Text(strings.pingHint).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(model.pingRunning ? strings.pingBusy : strings.pingNow, action: model.pingNow)
                        .disabled(model.pingRunning || model.isRefreshing || !model.enabledSources.contains(tool)
                                  || !AgentPing.allCases.contains { model.pingOptions.contains($0.rawValue) })
                }
                .disabled(model.recoveryFile != nil)
            }
        }
        .formStyle(.grouped)
        .frame(width: 420, height: tool == "Antigravity" ? 570 : 260)
        .environment(\.locale, model.locale)
        .onAppear { budgetText = String(model.weeklyBudget(for: tool)) }
        .onDisappear(perform: saveBudget)
    }

    private func saveBudget() {
        guard let value = Int(budgetText), value >= 0, value != model.weeklyBudget(for: tool) else { return }
        model.setWeeklyBudget(min(value, 1_000_000_000_000), for: tool)
    }
}
