import Foundation

/// The selected hour cycle is independent of the app language and system preferences.
public enum ClockFormat: Int, Sendable {
    case twelve = 12
    case twentyFour = 24

    public func time(_ date: Date, calendar: Calendar = .current) -> String {
        let hour = calendar.component(.hour, from: date)
        let minute = calendar.component(.minute, from: date)
        switch self {
        case .twentyFour:
            return String(format: "%02d:%02d", hour, minute)
        case .twelve:
            let displayHour = hour % 12 == 0 ? 12 : hour % 12
            return String(format: "%d:%02d", displayHour, minute) + (hour < 12 ? " AM" : " PM")
        }
    }

    /// Convert only the leading log timestamp for display, keeping millisecond precision.
    public func displayLog(_ raw: String, timeZone: TimeZone = .current) -> String {
        let parser = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = self == .twelve ? "yyyy-MM-dd h:mm:ss.SSS a" : "yyyy-MM-dd HH:mm:ss.SSS"
        return raw.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            guard line.first == "[", let end = line.prefix(36).firstIndex(of: "]"),
                  let date = try? parser.parse(String(line[..<end].dropFirst())) else { return String(line) }
            return "[" + formatter.string(from: date) + line[end...]
        }.joined(separator: "\n")
    }
}
