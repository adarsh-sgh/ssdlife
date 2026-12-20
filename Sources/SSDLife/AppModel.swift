import AppKit
import ServiceManagement
import UserNotifications
import Combine

@MainActor
final class AppModel: NSObject, NSApplicationDelegate, ObservableObject, UNUserNotificationCenterDelegate {
    @Published private(set) var days: [Day] = []
    @Published private(set) var today = Day(date: Date())
    var average: Double? { Monitor.average(days) }
    @Published private(set) var lastSample: Date?
    @Published private(set) var error: String?
    @Published private(set) var notifications: UNAuthorizationStatus = .notDetermined
    @Published private(set) var loginWarning: String?
    @Published private var rules: Rules
    @Published private var loginActive = false
    private let store: Store
    private var monitor = Monitor()
    private var recoveryWarning: String?
    private var timer: Timer?
    private var started = false
    private var stopped = false

    var dailyEnabled: Bool {
        get { rules.dailyEnabled }
        set { rules.dailyEnabled = newValue; UserDefaults.standard.set(newValue, forKey: "dailyEnabled") }
    }
    var weeklyEnabled: Bool {
        get { rules.weeklyEnabled }
        set { rules.weeklyEnabled = newValue; UserDefaults.standard.set(newValue, forKey: "weeklyEnabled") }
    }
    var dailyLimit: Double {
        get { rules.dailyLimit }
        set { updateLimit(newValue, key: "dailyLimit", field: \.dailyLimit) }
    }
    var weeklyLimit: Double {
        get { rules.weeklyLimit }
        set { updateLimit(newValue, key: "weeklyLimit", field: \.weeklyLimit) }
    }

    private func updateLimit(_ value: Double, key: String, field: WritableKeyPath<Rules, Double>) {
        guard value.isFinite && value >= 1 else { return }
        rules[keyPath: field] = value
        UserDefaults.standard.set(value, forKey: key)
    }

    var launchAtLogin: Bool {
        get { loginActive }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() }
                else { try SMAppService.mainApp.unregister() }
                checkLogin()
            } catch {
                loginWarning = "Move SSDLife to Applications and check Login Items in System Settings."
            }
        }
    }

    private func checkLogin() {
        let status = SMAppService.mainApp.status
        loginActive = status == .enabled || status == .requiresApproval
        loginWarning = status == .requiresApproval ? "Approve SSDLife in System Settings → Login Items." : nil
    }

    override convenience init() {
        self.init(store: Store(url: URL.applicationSupportDirectory.appending(path: "SSDLife/state.json")))
    }

    init(store: Store) {
        self.store = store
        let defaults = UserDefaults.standard
        let base = Rules()
        defaults.register(defaults: ["dailyLimit": base.dailyLimit, "weeklyLimit": base.weeklyLimit,
                                     "dailyEnabled": true, "weeklyEnabled": true])
        rules = Rules(dailyEnabled: defaults.bool(forKey: "dailyEnabled"),
                      weeklyEnabled: defaults.bool(forKey: "weeklyEnabled"),
                      dailyLimit: max(1, defaults.double(forKey: "dailyLimit")),
                      weeklyLimit: max(1, defaults.double(forKey: "weeklyLimit")))
        super.init()
        do { monitor = try store.load() }
        catch {
            recoveryWarning = "History couldn’t be read. Recording from a fresh baseline."
        }
        display(at: Date())
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !started else { return }
        started = true
        UNUserNotificationCenter.current().delegate = self
        let events = NSWorkspace.shared.notificationCenter
        events.addObserver(self, selector: #selector(beforeSleep), name: NSWorkspace.willSleepNotification, object: nil)
        events.addObserver(self, selector: #selector(refresh), name: NSWorkspace.didWakeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(stop),
                                                name: NSApplication.willTerminateNotification, object: nil)
        let ticker = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        ticker.tolerance = 15
        timer = ticker
        refresh()
    }

    @objc func refresh() {
        Task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            guard !stopped else { return }
            notifications = settings.authorizationStatus
            checkLogin()
            sample()
        }
    }

    @objc private func beforeSleep() { sample() }
    @objc private func stop() {
        stopped = true
        timer?.invalidate()
        sample()
    }

    private func display(at now: Date) {
        let window = monitor.window(at: now, calendar: .current)
        days = Array(window.dropLast())
        today = window[7]
        lastSample = monitor.lastSample
    }

    private func sample() {
        let reading: Reading
        do { reading = try Counters.read() }
        catch {
            display(at: Date())
            self.error = error.localizedDescription
            return
        }
        let now = Date()
        var next = monitor
        let authorized = notifications == .authorized || notifications == .provisional
        let alerts = next.record(reading, at: now, calendar: .current, rules: rules, authorized: authorized)
        do { try store.save(next) }
        catch {
            self.error = "Couldn’t save measurements. Alerts paused until the next successful save."
            return
        }
        monitor = next
        display(at: now)
        error = recoveryWarning
        recoveryWarning = nil
        if !alerts.isEmpty { notify(alerts) }
    }

    private func notify(_ alerts: Alert) {
        let content = UNMutableNotificationContent()
        content.title = alerts == .daily ? "Daily SSD write limit exceeded"
            : alerts == .weekly ? "Seven-day average exceeded" : "Both SSD write limits exceeded"
        var lines: [String] = []
        if alerts.contains(.daily) {
            lines.append(String(format: "%.2f GB written today (limit %g GB).", today.gb, dailyLimit))
            if (today.swapPages ?? 0) > 0 { lines.append("Swap-outs recorded today. Check memory pressure in Activity Monitor.") }
        }
        if alerts.contains(.weekly), let average {
            lines.append(String(format: "%.2f GB/day over %d complete days (limit %g GB/day).",
                                average, days.filter(\.complete).count, weeklyLimit))
        }
        content.body = lines.joined(separator: "\n")
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { [weak self] failure in
            if failure != nil {
                Task { @MainActor in self?.error = "Notification delivery failed. Check System Settings." }
            }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                           willPresent notification: UNNotification,
                                           withCompletionHandler handler: @escaping (UNNotificationPresentationOptions) -> Void) {
        handler([.banner, .sound])
    }

    func manageNotifications() {
        if notifications == .denied {
            if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                NSWorkspace.shared.open(url)
            }
            return
        }
        Task {
            do {
                _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                refresh()
            } catch { self.error = error.localizedDescription }
        }
    }

    func openActivityMonitor() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") {
            NSWorkspace.shared.open(url)
        }
    }

    func quit() { NSApp.terminate(nil) }
}
