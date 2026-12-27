import SwiftUI
import UsageWidgetKit

struct SettingsView: View {
    @ObservedObject var model: AppModel

    private enum Page { case general, appearance, sources }
    @State private var page: Page = .general

    private static let intervalOptions = Config.refreshIntervals.sorted()
    private static let autoHideOptions = Config.autoHideIntervals.sorted()

    private var strings: Strings { model.strings }

    var body: some View {
        VStack(spacing: 0) {
            Picker(strings.settingsTitle, selection: $page) {
                Text(strings.general).tag(Page.general)
                Text(strings.appearance).tag(Page.appearance)
                Text(strings.sourcesLabel).tag(Page.sources)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .controlSize(.large)
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider()
            Form {
                switch page {
                case .general: general
                case .appearance: appearance
                case .sources: sources
                }
            }
            .formStyle(.grouped)
            .toggleStyle(.switch)
            .id(page)
        }
        .frame(minWidth: 500, idealWidth: 550, maxWidth: 720,
               minHeight: 380, idealHeight: 580, maxHeight: .infinity)
        .environment(\.locale, model.locale)
        .navigationTitle(strings.settingsTitle)
        .task { await model.refreshNotificationAuthorization() }
    }

    @ViewBuilder private var general: some View {
        if let file = model.recoveryFile {
            Section {
                Text(strings.configRecovery).fixedSize(horizontal: false, vertical: true)
                Button(strings.showConfigFile) {
                    NSWorkspace.shared.activateFileViewerSelecting([file])
                }
            }
        }
        Section(strings.refreshSettings) {
            Picker(strings.refreshInterval, selection: $model.refreshSeconds) {
                ForEach(Self.intervalOptions, id: \.self) { seconds in
                    Text(strings.intervalLabel(seconds: seconds)).tag(seconds)
                }
            }

            Toggle(strings.showOnRefreshLabel, isOn: $model.showOnRefresh)

            if model.showOnRefresh {
                Picker(strings.autoHideLabel, selection: $model.autoHideSeconds) {
                    ForEach(Self.autoHideOptions, id: \.self) { seconds in
                        Text(strings.autoHideOption(seconds: seconds)).tag(seconds)
                    }
                }
            }
        }

        Section(strings.systemSettings) {
            Toggle(strings.startAtLogin, isOn: Binding(
                get: { model.autostartEnabled },
                set: { model.setAutostart($0) }
            ))
            if model.autostartError {
                Text(strings.autostartFailed).font(.callout).foregroundStyle(.orange)
            }
            Toggle(strings.notificationsLabel, isOn: $model.notificationsEnabled)
            if model.notificationsEnabled, model.notificationAuthorization == .denied {
                Text(strings.notificationsDenied)
                    .font(.callout)
                    .foregroundStyle(.orange)
                Button(strings.openNotificationSettings) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        }

        Section(strings.regionSettings) {
            Picker(strings.languageLabel, selection: $model.language) {
                Text("🇬🇧 English").tag("en")
                Text("🇵🇱 Polski").tag("pl")
            }
            .pickerStyle(.segmented)

            Picker(strings.timeFormatLabel, selection: $model.clockFormat) {
                Text("12 h").tag(ClockFormat.twelve)
                Text("24 h").tag(ClockFormat.twentyFour)
            }
            .pickerStyle(.segmented)
        }
    }

    @ViewBuilder private var appearance: some View {
        Section(strings.appearance) {
            Picker(strings.themeLabel, selection: $model.theme) {
                Text(strings.themeStandard).tag("standard")
                Text(strings.themeGlass).tag("glass")
            }
            .pickerStyle(.segmented)

            Picker(strings.trayIconLabel, selection: $model.trayIcon) {
                Text(strings.trayIconGauge).tag("gauge")
                Text(strings.trayIconApp).tag("app")
            }
            .pickerStyle(.segmented)
        }

        Section(strings.cardSettings) {
            Picker(strings.densityLabel, selection: $model.density) {
                Text(strings.densityComfortable).tag("comfortable")
                Text(strings.densityCompact).tag("compact")
                Text(strings.densityMinimal).tag("minimal")
            }
            .pickerStyle(.segmented)

            Picker(strings.columnsLabel, selection: $model.columns) {
                Text(strings.columnsOne).tag(1)
                Text(strings.columnsTwo).tag(2)
            }
            .pickerStyle(.segmented)
        }
    }

    @ViewBuilder private var sources: some View {
        Section(strings.sourcesLabel) {
            ForEach(SourceRegistry.names, id: \.self) { source in
                HStack(spacing: 12) {
                    Label(source, systemImage: ToolCardView.symbolName(for: source)).fontWeight(.medium)
                    Spacer()
                    Button(strings.configurationTitle) {
                        ToolConfigWindowController.shared.show(tool: source, model: model)
                    }
                    .accessibilityLabel("\(source) · \(strings.configurationTitle)")
                    Toggle(source, isOn: Binding(
                        get: { model.enabledSources.contains(source) },
                        set: { enabled in
                            if enabled { model.enabledSources.insert(source) }
                            else { model.enabledSources.remove(source) }
                        }
                    ))
                    .labelsHidden()
                }
            }
            Text(strings.grokInfo).font(.callout).foregroundStyle(.secondary)
        }
    }
}
