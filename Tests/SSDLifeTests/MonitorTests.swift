import Foundation
import Testing
@testable import SSDLife

private let gb: UInt64 = 1_000_000_000

private func gregorian(_ zone: String = "UTC") -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: zone)!
    return calendar
}

private struct Timeline {
    var monitor = Monitor()
    var calendar = gregorian()
    var rules = Rules()
    var authorized = true
    var boot = "boot-1"
    var device = "drive-1"
    var now = Date(timeIntervalSince1970: 1_704_110_400) // 2024-01-01 noon UTC
    var bytes: UInt64 = 0
    var window: [Day] { monitor.window(at: now, calendar: calendar) }
    var today: Day { window[7] }

    @discardableResult
    mutating func sample(_ delta: UInt64 = 0, after seconds: TimeInterval = 300,
                         swap: UInt64? = 0) -> Alert {
        now.addTimeInterval(seconds)
        bytes += delta
        let reading = Reading(boot: boot, device: device, bytes: bytes, swap: swap)
        return monitor.record(reading, at: now, calendar: calendar, rules: rules, authorized: authorized)
    }

    @discardableResult
    mutating func nextDay(_ writtenGB: UInt64) -> Alert {
        sample(writtenGB * gb, after: 86_400)
    }
}

struct MonitorTests {
    @Test func baselineDeltaAndRepeatedReading() {
        var t = Timeline()
        #expect(t.window.allSatisfy { !$0.measured })
        #expect(t.sample(500 * gb, swap: 100) == [])
        #expect(t.today.measured && !t.today.complete)
        #expect(t.today.bytes == 0)
        #expect(t.today.swapPages == 0)
        t.sample(2 * gb, swap: 120)
        t.sample(3 * gb, swap: 122)
        t.sample(after: 0, swap: 122)
        #expect(t.today.gb == 5)
        #expect(t.today.swapPages == 22)
    }

    @Test func dailyThresholdAndRearm() {
        var t = Timeline()
        t.sample()
        #expect(t.sample(100 * gb) == [])
        #expect(t.sample(1) == .daily)
        #expect(t.sample(2 * gb) == [])
        #expect(t.nextDay(101) == .daily)
        #expect(t.today.complete && t.today.overnight)
        #expect(t.today.gb == 101)
        #expect(t.window[6].bytes == 102 * gb + 1)
    }

    @Test func changedLimitAppliesOnNextPollWithoutResending() {
        var t = Timeline()
        t.sample()
        t.sample(60 * gb)
        t.rules.dailyLimit = 59
        #expect(t.sample() == .daily)
        t.rules.dailyLimit = 10
        #expect(t.sample() == [])
    }

    @Test func sameDaySleepAndMissingSwap() {
        var t = Timeline()
        t.sample(swap: nil)
        t.sample(3 * gb, after: 7200, swap: nil)
        #expect(t.today.swapPages == nil)
        #expect(t.today.gb == 3)
        t.sample(2 * gb, swap: 200)
        t.sample(1, swap: 201)
        #expect(t.today.swapPages == 1)
        #expect(t.today.bytes == 5 * gb + 1)
    }

    @Test func confirmedSwapSurvivesFailedReadsAndReboot() {
        var t = Timeline()
        t.sample(swap: 120)
        t.sample(swap: 140)
        t.sample(swap: nil)
        #expect(t.today.swapPages == 20)
        t.sample(swap: 180)
        let beforeRestart = t.today.swapPages
        t.boot = "boot-2"
        t.sample(swap: 2)
        #expect(t.today.swapPages == beforeRestart)
        t.sample(swap: 5)
        #expect(t.today.swapPages == beforeRestart.map { $0 + 3 })
    }

    @Test(arguments: ["boot", "device", "counter"])
    func brokenContinuity(reason: String) {
        var t = Timeline()
        t.sample(500 * gb)
        t.nextDay(5)
        #expect(t.today.complete)
        switch reason {
        case "boot": t.boot = "boot-2"
        case "device": t.device = "drive-2"
        default: t.bytes = 0
        }
        #expect(t.sample(1 * gb) == [])
        #expect(!t.today.complete)
        #expect(t.today.gb == 5)
        t.sample(2 * gb)
        t.boot = "boot-3"
        t.sample(500 * gb)
        t.sample(3 * gb)
        #expect(t.today.gb == 10)
        #expect(t.monitor.unallocated == 0)
    }

    @Test func multiMidnightGap() {
        var t = Timeline()
        t.sample()
        t.nextDay(30)
        #expect(t.sample(250 * gb, after: 2 * 86_400) == [])
        #expect(t.monitor.unallocated == 250 * gb)
        #expect(!t.window[5].complete && t.window[5].gb == 30)
        #expect(!t.window[6].measured)
        #expect(!t.today.complete && t.today.bytes == 0)
        t.sample(2 * gb)
        #expect(t.today.gb == 2)
        #expect(t.monitor.unallocated == 250 * gb)
    }

    @Test(arguments: [3, 11])
    func daylightSaving(month: Int) {
        var t = Timeline()
        t.calendar = gregorian("America/Los_Angeles")
        let date = DateComponents(year: 2024, month: month, day: month == 3 ? 10 : 3)
        t.now = t.calendar.date(from: date)!
        t.sample(after: 0)
        t.sample(gb, after: (month == 3 ? 23 : 25) * 3600)
        #expect(t.today.complete && t.today.gb == 1)
        #expect(t.window[6].measured && !t.window[6].complete)
    }

    @Test func zoneChangeAcrossMidnight() {
        var t = Timeline()
        t.sample()
        t.nextDay(12)
        t.calendar = gregorian("Pacific/Kiritimati")
        #expect(t.sample(300 * gb) == [])
        #expect(!t.window[6].complete && !t.today.complete)
        #expect(t.monitor.unallocated == 300 * gb)
        #expect(t.today.bytes == 0)
    }

    @Test func clockRollbackDoesNotReplayAlert() {
        var t = Timeline()
        t.sample()
        #expect(t.nextDay(110) == .daily)
        t.sample(gb, after: -86_400)
        t.sample(gb)
        #expect(t.nextDay(110) == [])
        #expect(t.today.gb == 220)
        #expect(!t.today.complete)
    }

    @Test(arguments: [4, 5, 6, 7])
    func averageExcludesPartialAndMissingDays(count: Int) {
        var t = Timeline()
        t.sample()
        t.sample(500 * gb)
        for (index, amount) in [70, 65, 80, 75, 60, 70, 70].prefix(count).enumerated() {
            let result = t.nextDay(UInt64(amount))
            #expect(result == (index == 5 ? .weekly : []))
        }
        let alert = t.nextDay(0)
        let average = Monitor.average(Array(t.window.dropLast()))
        #expect(average == (count < 5 ? nil : 70))
        #expect(alert == (count == 5 ? .weekly : []))
    }

    @Test func exactWeeklyThresholdAndRearm() {
        var t = Timeline()
        t.sample()
        for _ in 0..<5 { t.nextDay(50) }
        #expect(t.nextDay(50) == [])
        #expect(t.sample(1) == [])
        #expect(t.nextDay(50) == .weekly)
        #expect(t.nextDay(0) == [])
        #expect(t.nextDay(110) == .daily)
        #expect(t.nextDay(0) == .weekly)
    }

    @Test func insufficientHistoryDoesNotRearmWeeklyAlert() {
        var t = Timeline()
        t.sample()
        for _ in 0..<5 { t.nextDay(70) }
        #expect(t.nextDay(70) == .weekly)
        t.sample(after: 3 * 86_400)
        #expect(Monitor.average(Array(t.window.dropLast())) == nil)
        for _ in 0..<6 { #expect(t.nextDay(70) == []) }
        #expect(Monitor.average(Array(t.window.dropLast())) == 70)
    }

    @Test(arguments: [false, true], [false, true])
    func independentSwitches(daily: Bool, weekly: Bool) {
        var t = Timeline()
        t.rules.dailyEnabled = daily
        t.rules.weeklyEnabled = weekly
        t.sample()
        for _ in 0..<5 { t.nextDay(70) }
        let alert = t.nextDay(101)
        #expect(alert.contains(.daily) == daily)
        #expect(alert.contains(.weekly) == weekly)
        t.rules = Rules()
        #expect(t.sample() == [])
    }

    @Test func deniedPermissionStillRecordsWithoutBacklog() {
        var t = Timeline()
        t.authorized = false
        t.sample()
        for _ in 0..<6 { #expect(t.nextDay(110) == []) }
        #expect(t.today.gb == 110)
        t.authorized = true
        #expect(t.sample() == [])
        #expect(t.nextDay(110) == .daily)
    }
}

struct StoreTests {
    private func withStore(_ test: (Store) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try test(Store(url: directory.appendingPathComponent("state.json")))
    }

    @Test func relaunchPreservesAlertsAndRecoversWrites() throws {
        try withStore { store in
            var t = Timeline()
            t.monitor = try store.load()
            #expect(t.monitor.previous == nil)
            t.sample()
            try store.save(t.monitor)
            for _ in 0..<5 { t.nextDay(70) }
            #expect(t.nextDay(101) == [.daily, .weekly])
            try store.save(t.monitor)
            t.monitor = try store.load()
            #expect(t.monitor.lastSample == t.now)
            #expect(t.sample(2 * gb, after: 3600) == [])
            #expect(t.today.gb == 103)
            #expect(t.nextDay(105) == .daily)
        }
    }

    @Test func invalidStateRejected() throws {
        try withStore { store in
            try store.save(Monitor())
            var object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: store.url)) as? [String: Any])
            object["version"] = 999
            try JSONSerialization.data(withJSONObject: object).write(to: store.url)
            #expect(throws: (any Error).self) { try store.load() }
            try Data("{".utf8).write(to: store.url)
            #expect(throws: (any Error).self) { try store.load() }
        }
    }

    @Test func saveFailureLeavesExistingFileIntact() throws {
        try withStore { store in
            try store.save(Monitor())
            let blocked = Store(url: store.url.appendingPathComponent("cannot-create.json"))
            #expect(throws: (any Error).self) { try blocked.save(Monitor()) }
            let previous = try store.load()
            #expect(previous.previous == nil)
        }
    }
}
