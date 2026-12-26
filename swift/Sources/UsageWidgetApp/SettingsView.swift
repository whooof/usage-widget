import SwiftUI
import UsageWidgetKit

struct SettingsView: View {
    @ObservedObject var model: AppModel

    private static let intervalOptions = Config.refreshIntervals.sorted()
    private static let autoHideOptions = Config.autoHideIntervals.sorted()

    private var strings: Strings { model.strings }

    var body: some View {
        Form {
            if let file = model.recoveryFile {
                Section {
                    Text(strings.configRecovery).fixedSize(horizontal: false, vertical: true)
                    Button(strings.showConfigFile) {
                        NSWorkspace.shared.activateFileViewerSelecting([file])
                    }
                }
            }
            Section {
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

                Toggle(strings.startAtLogin, isOn: Binding(
                    get: { model.autostartEnabled },
                    set: { model.setAutostart($0) }
                ))
                if model.autostartError {
                    Text(strings.autostartFailed).font(.caption).foregroundStyle(.orange)
                }
                Toggle(strings.notificationsLabel, isOn: $model.notificationsEnabled)
                if model.notificationsEnabled, model.notificationAuthorization == .denied {
                    Text(strings.notificationsDenied)
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Button(strings.openNotificationSettings) {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            }

            Section {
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

            Section(strings.sourcesLabel) {
                ForEach(SourceRegistry.names, id: \.self) { source in
                    Toggle(source, isOn: Binding(
                        get: { model.enabledSources.contains(source) },
                        set: { enabled in
                            if enabled { model.enabledSources.insert(source) }
                            else { model.enabledSources.remove(source) }
                        }
                    ))
                }
                Text(strings.grokInfo).font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 420, height: 540)
        .environment(\.locale, model.locale)
        .navigationTitle(strings.settingsTitle)
        .task { await model.refreshNotificationAuthorization() }
    }
}
