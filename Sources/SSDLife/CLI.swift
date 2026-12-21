import Foundation

// Terminal entry points. Read-only: never writes the app's state.
enum CLI {
    static let version = "0.2.0"
    static let usage = """
    SSDLife \(version) — daily internal SSD writes and swap-outs on macOS

    Usage:
      ssdlife                      Start the menu bar app
      ssdlife status [--json]      Today, 7-day history, limits (history needs the app running)
      ssdlife measure [SECONDS] [--json]
                                   Count writes over an interval (default 60s), no app needed
      ssdlife --check              Print raw counters
      ssdlife --version | --help

    Exit status: 0 ok, 1 counter error, 2 swap unavailable (--check), 3 counters reset mid-measure, 64 usage.
    """

    /// nil means start the GUI.
    static func run(_ args: [String]) -> Int32? {
        let json = args.contains("--json")
        let rest = args.filter { $0 != "--json" }
        guard let command = rest.first else { return json ? usageError() : nil }
        // Finder/launchd pass -psn_ or -NS* arguments.
        if command.hasPrefix("-psn_") || command.hasPrefix("-NS") { return nil }
        switch command {
        case "--help", "-h", "help": print(usage); return 0
        case "--version", "version": print(version); return 0
        case "--check": return check()
        case "status" where rest.count == 1: return status(json: json)
        case "measure" where rest.count <= 2:
            guard let seconds = rest.count == 2 ? Double(rest[1]) : 60, seconds > 0, seconds <= 86_400
            else { return usageError() }
            return measure(seconds: seconds, json: json)
        default: return usageError()
        }
    }

    private static func usageError() -> Int32 {
        FileHandle.standardError.write(Data((usage + "\n").utf8))
        return 64
    }

    private static func check() -> Int32 {
        do {
            let sample = try Counters.read()
            print("Internal SSD writes: \(sample.bytes) bytes")
            print("Swap-outs: \(sample.swap.map(String.init) ?? "unavailable") pages")
            return sample.swap == nil ? 2 : 0
        } catch { return fail(error, json: false) }
    }

    private static func status(json: Bool) -> Int32 {
        let reading: Reading
        do { reading = try Counters.read() } catch { return fail(error, json: json) }
        let store = Store(url: URL.applicationSupportDirectory.appending(path: "SSDLife/state.json"))
        let monitor = (try? store.load()) ?? Monitor()
        let report = StatusReport(monitor: monitor, live: reading, now: Date(),
                                  calendar: .current, rules: savedRules())
        if json { emit(report) } else { print(report.text) }
        return 0
    }

    private static func measure(seconds: Double, json: Bool) -> Int32 {
        do {
            let start = try Counters.read()
            if !json { FileHandle.standardError.write(Data("Measuring for \(seconds.formatted())s…\n".utf8)) }
            Thread.sleep(forTimeInterval: seconds)
            let result = Measurement(start: start, end: try Counters.read(), seconds: seconds)
            if json { emit(result) } else { print(result.text) }
            return result.valid ? 0 : 3
        } catch { return fail(error, json: json) }
    }

    // Same domain the app writes; the suite name must differ from our own bundle ID.
    private static func savedRules() -> Rules {
        let id = "com.ssdlife.SSDLife"
        let defaults = Bundle.main.bundleIdentifier == id ? .standard : UserDefaults(suiteName: id) ?? .standard
        var rules = Rules()
        if defaults.object(forKey: "dailyEnabled") != nil { rules.dailyEnabled = defaults.bool(forKey: "dailyEnabled") }
        if defaults.object(forKey: "weeklyEnabled") != nil { rules.weeklyEnabled = defaults.bool(forKey: "weeklyEnabled") }
        if defaults.double(forKey: "dailyLimit") >= 1 { rules.dailyLimit = defaults.double(forKey: "dailyLimit") }
        if defaults.double(forKey: "weeklyLimit") >= 1 { rules.weeklyLimit = defaults.double(forKey: "weeklyLimit") }
        return rules
    }

    private static func fail(_ error: Error, json: Bool) -> Int32 {
        if json { emit(["error": error.localizedDescription]) }
        else { FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8)) }
        return 1
    }

    static func encode<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .iso8601
        return String(decoding: (try? encoder.encode(value)) ?? Data(), as: UTF8.self)
    }

    private static func emit<T: Encodable>(_ value: T) { print(encode(value)) }
}

private func round2(_ value: Double) -> Double { (value * 100).rounded() / 100 }

struct StatusReport: Encodable {
    struct DayEntry: Encodable {
        let date: String
        let writtenGb: Double
        let swapOutPages: UInt64?
        let complete: Bool
    }
    struct Limits: Encodable {
        let dailyGb: Double
        let dailyEnabled: Bool
        let weeklyAverageGb: Double
        let weeklyEnabled: Bool
    }

    let version = CLI.version
    let measuredAt: Date
    let historyAvailable: Bool
    let lastAppSample: Date?
    let today: DayEntry
    let history: [DayEntry]
    let weeklyAverageGb: Double?
    let completeDays: Int
    let limits: Limits
    let dailyLimitExceeded: Bool
    let weeklyLimitExceeded: Bool?
    let ssdBytesWrittenSinceBoot: UInt64
    let swapOutPagesSinceBoot: UInt64?
    let note: String

    /// Replays the live reading on a copy of the app's state so today includes writes since its last sample.
    init(monitor: Monitor, live: Reading, now: Date, calendar: Calendar, rules: Rules) {
        let lastAppSample = monitor.lastSample
        var copy = monitor
        _ = copy.record(live, at: now, calendar: calendar, rules: rules, authorized: false)
        let window = copy.window(at: now, calendar: calendar)
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        func entry(_ day: Day) -> DayEntry {
            DayEntry(date: formatter.string(from: day.date), writtenGb: round2(day.gb),
                     swapOutPages: day.swapPages, complete: day.complete)
        }
        let finished = Array(window.dropLast())
        let average = Monitor.average(finished)
        measuredAt = now
        historyAvailable = lastAppSample != nil
        self.lastAppSample = lastAppSample
        today = entry(window[7])
        history = finished.filter(\.measured).map(entry)
        weeklyAverageGb = average.map(round2)
        completeDays = finished.filter { $0.measured && $0.complete }.count
        limits = Limits(dailyGb: rules.dailyLimit, dailyEnabled: rules.dailyEnabled,
                        weeklyAverageGb: rules.weeklyLimit, weeklyEnabled: rules.weeklyEnabled)
        dailyLimitExceeded = window[7].gb > rules.dailyLimit
        weeklyLimitExceeded = average.map { $0 > rules.weeklyLimit }
        ssdBytesWrittenSinceBoot = live.bytes
        swapOutPagesSinceBoot = live.swap
        note = lastAppSample == nil
            ? "No history: the SSDLife menu bar app has not recorded yet. Run `ssdlife measure 300` for an immediate rate, or start the app to build daily history."
            : average == nil
                ? "Weekly average needs 5 complete days. Today counts from midnight or the first reading."
                : "Today counts from local midnight. GB = 10^9 bytes."
    }

    var text: String {
        var lines = [String(format: "Today (%@): %.2f GB written%@", today.date, today.writtenGb,
                            dailyLimitExceeded ? " — over \(limits.dailyGb.formatted()) GB limit" : "")]
        if let pages = today.swapOutPages { lines.append("Swap-outs today: \(pages) pages") }
        if let average = weeklyAverageGb {
            lines.append(String(format: "7-day average: %.2f GB/day over %d complete days", average, completeDays))
        }
        for day in history.reversed() {
            lines.append(String(format: "  %@  %8.2f GB%@", day.date, day.writtenGb, day.complete ? "" : "  (partial)"))
        }
        lines.append(note)
        return lines.joined(separator: "\n")
    }
}

struct Measurement: Encodable {
    let seconds: Double
    let valid: Bool
    let writtenBytes: UInt64
    let writtenGb: Double
    let gbPerHour: Double
    let projectedGbPerDay: Double
    let swapOutPages: UInt64?
    let note: String

    init(start: Reading, end: Reading, seconds: Double) {
        self.seconds = seconds
        valid = start.boot == end.boot && start.device == end.device && end.bytes >= start.bytes
        writtenBytes = valid ? end.bytes - start.bytes : 0
        let gb = Double(writtenBytes) / 1e9
        writtenGb = round2(gb)
        gbPerHour = round2(gb / seconds * 3600)
        projectedGbPerDay = round2(gb / seconds * 86_400)
        if valid, let a = start.swap, let b = end.swap, b >= a { swapOutPages = b - a } else { swapOutPages = nil }
        note = valid
            ? "Projection assumes this rate holds all day. Compare with Activity Monitor → Disk → Bytes Written to find the process."
            : "Counters reset during measurement (reboot or driver reset). Run again."
    }

    var text: String {
        guard valid else { return note }
        let size = ByteCountFormatter.string(fromByteCount: Int64(clamping: writtenBytes), countStyle: .decimal)
        return String(format: "%@ written in %@s → %.2f GB/hour, ~%.0f GB/day if sustained\nSwap-outs: %@ pages",
                      size, seconds.formatted(), gbPerHour, projectedGbPerDay,
                      swapOutPages.map(String.init) ?? "unavailable")
    }
}
