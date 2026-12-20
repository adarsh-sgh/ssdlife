import SwiftUI
import AppKit
import UserNotifications

private extension Color {
    static func telemetry(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.365, green: 0.906, blue: 0.804)
            : Color(red: 0, green: 0.385, blue: 0.34)
    }

    static func excess(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 1, green: 0.687, blue: 0.365)
            : Color(red: 0.69, green: 0.25, blue: 0.035)
    }
}

/// A tick represents 2% of the configured limit. The exact reading stays visible
/// above the scale even after all ticks light up.
private struct WriteScale: View {
    let fraction: Double
    let ink: Color

    var body: some View {
        Canvas { context, size in
            let step = (size.width - 3) / 50
            for index in 0...50 {
                let major = index.isMultiple(of: 5)
                let lit = fraction > 0 && Double(index) <= fraction * 50
                let height = major ? size.height : size.height * 0.57
                let tick = CGRect(x: CGFloat(index) * step, y: size.height - height,
                                  width: 3, height: height)
                let color = lit ? ink : Color.primary.opacity(major ? 0.34 : 0.16)
                context.fill(Path(roundedRect: tick, cornerRadius: 0.75), with: .color(color))
            }
        }
        .frame(height: 23)
        .accessibilityHidden(true)
    }
}

private func quantity(_ value: Double) -> String {
    if value > 0 && value < 0.1 { return "<0.1" }
    return value.formatted(.number.precision(.fractionLength(0...1)))
}

private struct WeekPlot: View {
    let days: [Day]
    let limit: Double
    @Environment(\.colorScheme) private var scheme
    private var ceiling: Double { max(1, limit * 1.15, days.map(\.gb).max() ?? 0) }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 0) {
                ForEach(days, id: \.date) { day in
                    column(day)
                }
            }
            .overlay(alignment: .top) {
                Path { path in
                    path.move(to: .zero)
                    path.addLine(to: CGPoint(x: 318, y: 0))
                }
                .stroke(Color.secondary.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                .frame(height: 1)
                .offset(y: 18 + 42 * (1 - limit / ceiling))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            HStack {
                Text("– –  " + quantity(limit) + " GB/day")
                Spacer()
                if days.contains(where: { $0.measured && !$0.complete }) {
                    Text("* Partial day")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private func column(_ day: Day) -> some View {
        let value = day.measured ? quantity(day.gb) : "—"
        let info = day.date.formatted(date: .abbreviated, time: .omitted) + " · " +
            (day.measured ? value + " GB" + (day.complete ? "" : " (partial)") : "No reading")
        return VStack(spacing: 0) {
            Text(value + (day.measured && !day.complete ? "*" : ""))
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(height: 18)
            ZStack(alignment: .bottom) {
                Rectangle()
                    .fill(Color.primary.opacity(0.045))
                if day.measured {
                    Rectangle()
                        .fill(Color.telemetry(scheme).opacity(day.complete ? 0.88 : 0.38))
                        .frame(height: max(1, 42 * day.gb / ceiling))
                }
            }
            .frame(width: 19, height: 42)
            Text(day.date, format: .dateTime.weekday(.abbreviated))
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 5)
        }
        .frame(maxWidth: .infinity)
        .help(info)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(info)
    }
}

@MainActor
struct Panel: View {
    @ObservedObject var model: AppModel
    @State private var preferences: Bool
    @Environment(\.colorScheme) private var scheme

    init(model: AppModel, preferences: Bool = false) {
        self.model = model
        _preferences = State(initialValue: preferences)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "internaldrive.fill")
                    .foregroundStyle(Color.telemetry(scheme))
                Text("SSDLife").fontWeight(.semibold)
                Spacer()
                if preferences {
                    Button("Done") { preferences = false }
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button { model.refresh() } label: {
                        Image(systemName: "arrow.clockwise").frame(width: 22, height: 22)
                    }
                    .buttonStyle(.plain)
                    .help("Refresh now")
                    .accessibilityLabel("Refresh now")
                    Button { preferences = true } label: {
                        Image(systemName: "gearshape").frame(width: 22, height: 22)
                    }
                    .buttonStyle(.plain)
                    .help("Settings")
                    .accessibilityLabel("Settings")
                    .keyboardShortcut(",", modifiers: .command)
                }
            }
            .frame(height: 44)
            Divider()
            if preferences {
                settings
            } else {
                overview
            }
            Divider()
            HStack {
                if let sample = model.lastSample {
                    Text("Updated " + sample.formatted(.dateTime.hour().minute()))
                        .help(sample.formatted())
                } else {
                    Text("Waiting for first sample")
                }
                Spacer()
                Button("Quit SSDLife") { model.quit() }
                    .buttonStyle(.plain).foregroundStyle(Color.telemetry(scheme))
                    .keyboardShortcut("q")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(height: 36)
        }
        .padding(.horizontal, 18)
        .frame(width: 354)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let error = model.error { warning(error) }
            today
            Divider()
            week
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Swap-outs today").font(.callout)
                    Text(model.today.swapPages.map { $0.formatted() + " pages" } ?? "Unavailable")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .help("Pages moved to swap can indicate memory pressure. They are tracked separately from SSD writes.")
                Spacer()
                Button("Activity Monitor ↗") { model.openActivityMonitor() }
                    .buttonStyle(.plain).foregroundStyle(Color.telemetry(scheme))
                    .font(.callout)
            }
            if model.dailyEnabled || model.weeklyEnabled {
                notificationAction
            }
        }
        .padding(.vertical, 16)
    }

    private var today: some View {
        let day = model.today
        let fraction = day.gb / max(model.dailyLimit, 0.001)
        let ink = fraction > 1 ? Color.excess(scheme) : Color.telemetry(scheme)
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Written today").fontWeight(.medium)
                Spacer()
                if !day.complete && day.measured {
                    Text("Partial day").font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(day.measured ? quantity(day.gb) : "—")
                    .font(.system(size: 42, weight: .medium, design: .rounded).monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.6)
                Text("GB").font(.title2).foregroundStyle(.secondary)
                Spacer()
                if day.measured {
                    Text(fraction.formatted(.percent.precision(.fractionLength(0))))
                        .font(.system(.headline, design: .monospaced))
                        .foregroundStyle(ink)
                }
            }
            WriteScale(fraction: day.measured ? fraction : 0, ink: ink)
            HStack {
                Text(fraction > 1 ? "Over daily limit" : "0")
                Spacer()
                Text(quantity(model.dailyLimit) + " GB limit")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            if day.overnight {
                Text("Includes writes recorded across midnight.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var week: some View {
        let count = model.days.filter { $0.complete && $0.measured }.count
        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
                Text("Last 7 days").fontWeight(.medium)
                Spacer()
                if let average = model.average {
                    Text(quantity(average) + " GB/day")
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(average > model.weeklyLimit ? Color.excess(scheme) : Color.primary)
                }
            }
            Text(model.average == nil
                 ? "Average needs 5 complete days · \(count) recorded"
                 : "Average of \(count) complete days through yesterday")
                .foregroundStyle(.secondary).font(.caption)
            WeekPlot(days: model.days, limit: model.weeklyLimit)
        }
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Write alerts").font(.headline)
            alertRow("Daily total", enabled: $model.dailyEnabled, limit: $model.dailyLimit)
            alertRow("7-day average", enabled: $model.weeklyEnabled, limit: $model.weeklyLimit)
            Text("Both limits are in GB per day. The average uses at least five complete days. These budgets help track writes and cannot predict SSD failure.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            notificationAction
            Divider()
            Toggle("Launch at login", isOn: $model.launchAtLogin)
                .toggleStyle(.switch)
                .controlSize(.small)
            if let warning = model.loginWarning { self.warning(warning) }
            Divider()
            Label("On this Mac only", systemImage: "lock")
                .font(.headline)
            Text("SSDLife tracks internal disk writes and swap activity locally. It doesn’t collect filenames or app histories.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 16)
    }

    private func alertRow(_ title: String, enabled: Binding<Bool>, limit: Binding<Double>) -> some View {
        HStack {
            Toggle(title, isOn: enabled)
                .toggleStyle(.switch)
                .controlSize(.small)
            Spacer()
            TextField(title + " limit in GB", value: limit,
                      format: .number.grouping(.never).precision(.fractionLength(0...1)))
                .labelsHidden()
                .frame(width: 70)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .accessibilityLabel(title + " limit in GB")
            Text("GB").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var notificationAction: some View {
        switch model.notifications {
        case .notDetermined:
            Button("Allow notifications…") { model.manageNotifications() }
                .buttonStyle(.plain).foregroundStyle(Color.telemetry(scheme))
        case .denied:
            Button("Notifications off · Open System Settings…") { model.manageNotifications() }
                .buttonStyle(.plain).foregroundStyle(Color.telemetry(scheme))
        default:
            EmptyView()
        }
    }

    private func warning(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle")
            .font(.callout)
            .foregroundStyle(Color.excess(scheme))
            .fixedSize(horizontal: false, vertical: true)
    }
}
