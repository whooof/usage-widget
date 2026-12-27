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
            if tool == "Claude Code" { claudePingSection }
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

    private var claudePingSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 5) {
                Label("Ping My Agent", systemImage: "paperplane").font(.headline)
                Text(strings.claudePingHint)
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Toggle(strings.pingShort, isOn: $model.claudePing.automatic)
            Picker(strings.pingModel, selection: $model.claudePing.model) {
                ForEach(ClaudePing.Model.allCases, id: \.self) { choice in
                    Text(choice.rawValue.capitalized).tag(choice)
                }
            }
            .pickerStyle(.segmented)
            if model.claudePing.automatic {
                Toggle(strings.pingSchedule, isOn: $model.claudePing.scheduled)
                if model.claudePing.scheduled {
                    HStack(spacing: 16) {
                        hourPicker(strings.pingStart, selection: $model.claudePing.start)
                        hourPicker(strings.pingEnd, selection: $model.claudePing.end)
                    }
                    if model.claudePing.start == model.claudePing.end {
                        Text(strings.pingHoursError).foregroundStyle(.orange)
                    }
                }
            }
            HStack {
                Button(model.claudePingRunning ? strings.pingBusy : strings.pingNow, action: model.pingClaudeNow)
                    .disabled(model.isRefreshing || model.claudePingRunning || !model.enabledSources.contains(tool))
                Spacer()
                if let time = model.claudePingSuccess {
                    Text("\(strings.pingLast) · \(strings.dateTime(Date(timeIntervalSince1970: time)))")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            if let status = model.claudePingStatus {
                Text(strings.pingResult(status)).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
        }
        .disabled(model.recoveryFile != nil)
    }

    private func hourPicker(_ label: String, selection: Binding<Int>) -> some View {
        Picker(label, selection: selection) {
            ForEach(0..<24, id: \.self) { hour in
                let time = Date(timeIntervalSince1970: Double(hour * 3600))
                Text(model.clockFormat.time(time, calendar: Self.utc)).tag(hour)
            }
        }
    }

    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    private func saveBudget() {
        guard let value = Int(budgetText), value >= 0, value != model.weeklyBudget(for: tool) else { return }
        model.setWeeklyBudget(min(value, 1_000_000_000_000), for: tool)
    }
}
