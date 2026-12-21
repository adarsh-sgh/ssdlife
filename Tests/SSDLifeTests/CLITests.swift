import Foundation
import Testing
@testable import SSDLife

private let gb: UInt64 = 1_000_000_000

struct CLITests {
    @Test func statusReplaysLiveReadingOverSavedHistory() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        var monitor = Monitor()
        var now = Date(timeIntervalSince1970: 1_704_110_400) // 2024-01-01 noon UTC
        var bytes: UInt64 = 0
        func sample(_ delta: UInt64, after seconds: TimeInterval) {
            now.addTimeInterval(seconds)
            bytes += delta
            _ = monitor.record(Reading(boot: "b", device: "d", bytes: bytes, swap: 0), at: now,
                               calendar: calendar, rules: Rules(), authorized: true)
        }
        sample(0, after: 0)
        for _ in 0..<6 { sample(60 * gb, after: 86_400) }

        // App last sampled at noon; 45 GB more written since.
        now.addTimeInterval(3600)
        let live = Reading(boot: "b", device: "d", bytes: bytes + 45 * gb, swap: 7)
        let report = StatusReport(monitor: monitor, live: live, now: now, calendar: calendar,
                                  rules: Rules(dailyLimit: 100, weeklyLimit: 55))
        let json = try #require(try JSONSerialization.jsonObject(with: Data(CLI.encode(report).utf8)) as? [String: Any])
        let today = try #require(json["today"] as? [String: Any])
        #expect(today["date"] as? String == "2024-01-07")
        #expect(today["written_gb"] as? Double == 105)
        #expect(today["swap_out_pages"] as? Int == 7)
        #expect(json["daily_limit_exceeded"] as? Bool == true)
        #expect(json["weekly_average_gb"] as? Double == 60)
        #expect(json["weekly_limit_exceeded"] as? Bool == true)
        #expect(json["complete_days"] as? Int == 5)
        #expect((json["history"] as? [Any])?.count == 6)
        #expect(json["history_available"] as? Bool == true)
        #expect(report.text.contains("over 100 GB limit"))

        // No app state: today starts from the live baseline and the note points to `measure`.
        let fresh = StatusReport(monitor: Monitor(), live: live, now: now, calendar: calendar, rules: Rules())
        #expect(!fresh.historyAvailable && fresh.today.writtenGb == 0 && fresh.history.isEmpty)
        #expect(fresh.note.contains("ssdlife measure"))
    }

    @Test func measurementRatesAndCounterReset() {
        let start = Reading(boot: "b", device: "d", bytes: 10 * gb, swap: 100)
        let m = Measurement(start: start, end: Reading(boot: "b", device: "d", bytes: 13 * gb, swap: 140), seconds: 3600)
        #expect(m.valid && m.writtenGb == 3 && m.gbPerHour == 3 && m.projectedGbPerDay == 72 && m.swapOutPages == 40)
        let reboot = Measurement(start: start, end: Reading(boot: "x", device: "d", bytes: 20 * gb, swap: 1), seconds: 60)
        #expect(!reboot.valid && reboot.writtenBytes == 0 && reboot.swapOutPages == nil)
    }

    @Test func argumentRouting() {
        #expect(CLI.run([]) == nil)
        #expect(CLI.run(["-psn_0_12345"]) == nil)
        #expect(CLI.run(["--version"]) == 0)
        #expect(CLI.run(["measure", "0"]) == 64)
        #expect(CLI.run(["status", "extra"]) == 64)
        #expect(CLI.run(["nope"]) == 64)
    }
}
