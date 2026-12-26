import AppKit
import SwiftUI
import UsageWidgetKit

/// Read-only viewer over AppLog's rotating log file — surfaces what the
/// periodic background refresh and the "Refresh from Claude" subprocess
/// actually did (including its full stdout/stderr), so a stuck or slow
/// refresh can be diagnosed without a debugger or Console.app.
struct LogsView: View {
    @ObservedObject var model: AppModel

    @State private var text = ""
    @State private var rawLog = ""
    @State private var autoRefresh = true
    private let timer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()
    private var strings: Strings { model.strings }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(strings.logsTitle)
                    .font(.headline)
                Spacer()
                Toggle(strings.logsAutoRefresh, isOn: $autoRefresh)
                    .toggleStyle(.checkbox)
                Button(strings.logsReveal) {
                    NSWorkspace.shared.activateFileViewerSelecting([AppLog.logPath])
                }
                Button(strings.logsClear) {
                    AppLog.clear()
                    reload()
                }
                Button(strings.logsRefresh) { reload() }
            }

            ScrollViewReader { proxy in
                ScrollView {
                    Text(text.isEmpty ? strings.logsEmpty : text)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .id("bottom")
                }
                .onChange(of: text) { _ in
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .textBackgroundColor))
            .cornerRadius(6)
        }
        .padding(12)
        .frame(minWidth: 640, minHeight: 420)
        .environment(\.locale, model.locale)
        .onAppear(perform: reload)
        .onChange(of: model.clockFormat) { format in text = format.displayLog(rawLog) }
        .onReceive(timer) { _ in
            if autoRefresh { reload() }
        }
    }

    private func reload() {
        let raw = AppLog.tail()
        guard raw != rawLog else { return }
        rawLog = raw
        text = model.clockFormat.displayLog(raw)
    }
}
