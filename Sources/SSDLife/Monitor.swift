import Foundation

struct Reading: Codable {
    let boot: String
    let device: String
    let bytes: UInt64
    let swap: UInt64?
}

struct Day: Codable {
    var date: Date
    var bytes: UInt64 = 0
    var complete = false
    var measured = false
    var overnight = false
    var swapPages: UInt64?
    var dailySent = false
    var gb: Double { Double(bytes) / 1e9 }
}

struct Rules {
    var dailyEnabled = true
    var weeklyEnabled = true
    var dailyLimit = 100.0
    var weeklyLimit = 50.0
}

struct Alert: OptionSet {
    let rawValue: Int
    static let daily = Alert(rawValue: 1)
    static let weekly = Alert(rawValue: 2)
}

struct Monitor: Codable {
    private(set) var version = 1
    private(set) var previous: Reading?
    private(set) var lastSample: Date?
    private var zone: String?
    private var records: [Int: Day] = [:]
    private var weeklyHigh = false
    private(set) var unallocated: UInt64 = 0

    // Index by local civil date, including on 23- and 25-hour days.
    static func key(_ date: Date, _ calendar: Calendar) -> Int {
        let offset = calendar.timeZone.secondsFromGMT(for: date)
        return Int(floor((date.timeIntervalSince1970 + Double(offset)) / 86400))
    }

    func window(at now: Date, calendar: Calendar) -> [Day] {
        let end = Self.key(now, calendar)
        let start = calendar.startOfDay(for: now)
        return (-7...0).map { offset in
            let date = calendar.date(byAdding: .day, value: offset, to: start) ?? start
            var item = records[end + offset] ?? Day(date: date)
            item.date = date
            return item
        }
    }

    static func average(_ finished: [Day]) -> Double? {
        let valid = finished.suffix(7).filter { $0.measured && $0.complete }
        guard valid.count >= 5 else { return nil }
        return valid.reduce(0.0) { $0 + Double($1.bytes) } / Double(valid.count) / 1e9
    }

    mutating func record(_ sample: Reading, at now: Date, calendar: Calendar,
                         rules: Rules, authorized: Bool) -> Alert {
        let key = Self.key(now, calendar)
        let oldZone = zone.flatMap(TimeZone.init(identifier:)) ?? calendar.timeZone
        var oldCalendar = calendar
        oldCalendar.timeZone = oldZone
        let oldKey = lastSample.map { Self.key($0, oldCalendar) } ?? key
        let span = key - oldKey
        var day = records[key] ?? Day(date: calendar.startOfDay(for: now))
        let moved = oldZone != calendar.timeZone && Self.key(now, oldCalendar) != key
        let timeValid = !moved && span >= 0 && (lastSample ?? now) <= now
        if let prior = previous, timeValid, prior.boot == sample.boot,
           prior.device == sample.device, sample.bytes >= prior.bytes, span <= 1 {
            let delta = sample.bytes - prior.bytes
            if span == 1 {
                day.complete = !day.measured
                day.overnight = delta > 0
            }
            day.bytes = day.bytes.saturatingAdd(delta)
            if let swap = sample.swap, let last = prior.swap, swap >= last {
                day.swapPages = (day.swapPages ?? 0).saturatingAdd(swap - last)
            } else if sample.swap != nil && day.swapPages == nil {
                day.swapPages = 0
            }
        } else {
            if let prior = previous, prior.boot == sample.boot, prior.device == sample.device,
               sample.bytes >= prior.bytes {
                unallocated = unallocated.saturatingAdd(sample.bytes - prior.bytes)
            }
            records[oldKey]?.complete = false
            day.complete = false
            if sample.swap != nil && day.swapPages == nil { day.swapPages = 0 }
        }
        day.measured = true
        previous = sample
        lastSample = now
        zone = calendar.timeZone.identifier
        records = records.filter { $0.key >= key - 7 && $0.key <= key + 7 }
        records[key] = day

        // Consume crossings even when muted. Re-enabling never replays old alerts.
        var alert: Alert = []
        if !day.dailySent && Double(day.bytes) > rules.dailyLimit * 1e9 {
            records[key]?.dailySent = true
            if rules.dailyEnabled && authorized { alert.insert(.daily) }
        }
        let finished = Array(window(at: now, calendar: calendar).dropLast())
        if let average = Self.average(finished) {
            let high = average > rules.weeklyLimit
            if high && !weeklyHigh && rules.weeklyEnabled && authorized { alert.insert(.weekly) }
            weeklyHigh = high
        }
        return alert
    }
}

private extension UInt64 {
    func saturatingAdd(_ other: UInt64) -> UInt64 {
        let result = addingReportingOverflow(other)
        return result.overflow ? .max : result.partialValue
    }
}

struct Store {
    let url: URL

    func load() throws -> Monitor {
        guard FileManager.default.fileExists(atPath: url.path) else { return Monitor() }
        let state = try JSONDecoder().decode(Monitor.self, from: Data(contentsOf: url))
        guard state.version == 1 else { throw CocoaError(.fileReadUnsupportedScheme) }
        return state
    }

    func save(_ state: Monitor) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try JSONEncoder().encode(state).write(to: url, options: .atomic)
    }
}
