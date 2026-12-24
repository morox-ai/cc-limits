import AppKit

struct WindowUsage {
    var utilization: Double
    var resetsAt: Date
    var length: TimeInterval

    var startsAt: Date { resetsAt.addingTimeInterval(-length) }
    var isExhausted: Bool { utilization >= 100 }

    func isActive(at date: Date = Date()) -> Bool {
        resetsAt > date
    }
}

struct Forecast {
    let limitAt: Date
    let pace: Double
}

struct TrackedLimit {
    private static let noiseFraction = 0.05

    let lookback: TimeInterval?
    private(set) var usage: WindowUsage?
    private(set) var forecast: Forecast?
    private var samples: [(date: Date, utilization: Double)] = []

    init(lookback: TimeInterval? = nil) {
        self.lookback = lookback
    }

    mutating func record(_ newUsage: WindowUsage?, at now: Date = Date()) {
        usage = newUsage
        forecast = nil
        guard let newUsage else {
            samples = []
            return
        }

        var baseline = (date: newUsage.startsAt, utilization: 0.0)
        if let lookback {
            samples.removeAll { $0.date < newUsage.startsAt }
            if let index = samples.lastIndex(where: { now.timeIntervalSince($0.date) >= lookback }) {
                baseline = samples[index]
                samples.removeFirst(index)
            }
            samples.append((date: now, utilization: newUsage.utilization))
        }
        forecast = Self.forecast(for: newUsage, since: baseline, at: now)
    }

    private static func forecast(
        for usage: WindowUsage,
        since baseline: (date: Date, utilization: Double),
        at now: Date
    ) -> Forecast? {
        let noise = usage.length * noiseFraction
        let elapsed = now.timeIntervalSince(baseline.date)
        let spent = usage.utilization - baseline.utilization
        guard
            !usage.isExhausted,
            now.timeIntervalSince(usage.startsAt) >= noise,
            elapsed > 0,
            spent > 0
        else {
            return nil
        }

        let timeToLimit = (100 - usage.utilization) * elapsed / spent
        let timeToReset = usage.resetsAt.timeIntervalSince(now)
        guard timeToReset - timeToLimit >= noise else { return nil }
        return Forecast(limitAt: now.addingTimeInterval(timeToLimit), pace: timeToReset / timeToLimit)
    }
}

typealias UsageSnapshot = (fiveHour: WindowUsage?, sevenDay: WindowUsage?)
typealias UsageFetcher = (@escaping (UsageSnapshot?) -> Void) -> Void

enum Settings {
    private static let codexEnabledKey = "codexEnabled"

    static var codexEnabled: Bool {
        get { UserDefaults.standard.object(forKey: codexEnabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: codexEnabledKey) }
    }

    private static let zenModeKey = "zenMode"

    static var zenMode: Bool {
        get { UserDefaults.standard.bool(forKey: zenModeKey) }
        set { UserDefaults.standard.set(newValue, forKey: zenModeKey) }
    }
}

final class ProviderState {
    let name: String
    let fetch: UsageFetcher
    var isEnabled: Bool
    var fiveHour = TrackedLimit(lookback: 3_600)
    var sevenDay = TrackedLimit()
    var hasLoaded = false

    init(name: String, isEnabled: Bool = true, fetch: @escaping UsageFetcher) {
        self.name = name
        self.isEnabled = isEnabled
        self.fetch = fetch
    }
}

final class AppState {
    let claude = ProviderState(name: "Claude Code", fetch: fetchClaudeUsage)
    let codex = ProviderState(name: "Codex", isEnabled: Settings.codexEnabled, fetch: fetchCodexUsage)
    var isZenMode = Settings.zenMode

    var providers: [ProviderState] { [claude, codex] }
    var enabledProviders: [ProviderState] { providers.filter(isEnabled) }

    func isEnabled(_ provider: ProviderState) -> Bool {
        isZenMode || provider.isEnabled
    }
}

func readClaudeToken() -> String? {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
    process.arguments = ["find-generic-password", "-s", "Claude Code-credentials", "-w"]

    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = Pipe()

    do {
        try process.run()
    } catch {
        return nil
    }
    process.waitUntilExit()

    guard process.terminationStatus == 0 else { return nil }

    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    guard !data.isEmpty else { return nil }

    guard
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
        let oauth = json["claudeAiOauth"] as? [String: Any],
        let token = oauth["accessToken"] as? String,
        !token.isEmpty
    else {
        return nil
    }

    return token
}

private let resetsAtFormatter: ISO8601DateFormatter = {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter
}()

private func parseResetsAt(_ string: String) -> Date? {
    if let date = resetsAtFormatter.date(from: string) {
        return date
    }
    let normalized = string.replacingOccurrences(
        of: #"\.(\d{3})\d+"#,
        with: ".$1",
        options: .regularExpression
    )
    if let date = resetsAtFormatter.date(from: normalized) {
        return date
    }
    let fallback = ISO8601DateFormatter()
    fallback.formatOptions = [.withInternetDateTime]
    let noFraction = string.replacingOccurrences(
        of: #"\.\d+"#,
        with: "",
        options: .regularExpression
    )
    return fallback.date(from: noFraction)
}

private func parseDouble(_ value: Any?) -> Double? {
    if let double = value as? Double { return double }
    if let number = value as? NSNumber { return number.doubleValue }
    return nil
}

private func parseWindow(_ dict: [String: Any]?, length: TimeInterval) -> WindowUsage? {
    guard
        let dict = dict,
        let utilization = parseDouble(dict["utilization"]),
        let resetsAtString = dict["resets_at"] as? String,
        let resetsAt = parseResetsAt(resetsAtString)
    else {
        return nil
    }
    return WindowUsage(utilization: utilization, resetsAt: resetsAt, length: length)
}

func fetchClaudeUsage(completion: @escaping (UsageSnapshot?) -> Void) {
    func finish(_ result: UsageSnapshot?) {
        DispatchQueue.main.async { completion(result) }
    }

    DispatchQueue.global(qos: .utility).async {
        guard let token = readClaudeToken() else {
            finish(nil)
            return
        }

        guard let url = URL(string: "https://api.anthropic.com/api/oauth/usage") else {
            finish(nil)
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 10
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")

        let task = URLSession.shared.dataTask(with: request) { data, _, error in
            guard
                error == nil,
                let data = data,
                let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                json["error"] == nil
            else {
                finish(nil)
                return
            }

            let fiveHour = parseWindow(json["five_hour"] as? [String: Any], length: 5 * 3_600)
            let sevenDay = parseWindow(json["seven_day"] as? [String: Any], length: 7 * 86_400)
            finish((fiveHour: fiveHour, sevenDay: sevenDay))
        }
        task.resume()
    }
}

func readCodexCredentials() -> (accessToken: String, accountID: String)? {
    let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/auth.json")
    guard
        let data = try? Data(contentsOf: url),
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
        let tokens = json["tokens"] as? [String: Any],
        let accessToken = tokens["access_token"] as? String,
        !accessToken.isEmpty,
        let accountID = tokens["account_id"] as? String,
        !accountID.isEmpty
    else {
        return nil
    }
    return (accessToken: accessToken, accountID: accountID)
}

private func parseCodexWindow(_ dict: [String: Any]?) -> WindowUsage? {
    guard
        let dict = dict,
        let utilization = parseDouble(dict["used_percent"]),
        let seconds = parseDouble(dict["limit_window_seconds"]),
        let resetAt = parseDouble(dict["reset_at"])
    else {
        return nil
    }
    return WindowUsage(utilization: utilization, resetsAt: Date(timeIntervalSince1970: resetAt), length: seconds)
}

func fetchCodexUsage(completion: @escaping (UsageSnapshot?) -> Void) {
    func finish(_ result: UsageSnapshot?) {
        DispatchQueue.main.async { completion(result) }
    }

    DispatchQueue.global(qos: .utility).async {
        guard let credentials = readCodexCredentials() else {
            finish(nil)
            return
        }

        guard let url = URL(string: "https://chatgpt.com/backend-api/wham/usage") else {
            finish(nil)
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 10
        request.setValue("Bearer \(credentials.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue(credentials.accountID, forHTTPHeaderField: "ChatGPT-Account-Id")
        request.setValue("codex-cli", forHTTPHeaderField: "User-Agent")

        let task = URLSession.shared.dataTask(with: request) { data, response, error in
            guard
                error == nil,
                (response as? HTTPURLResponse)?.statusCode == 200,
                let data = data,
                let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                let rateLimit = json["rate_limit"] as? [String: Any]
            else {
                finish(nil)
                return
            }

            let windows = ["primary_window", "secondary_window"].compactMap {
                parseCodexWindow(rateLimit[$0] as? [String: Any])
            }
            let fiveHour = windows.first { $0.length < 86_400 }
            let sevenDay = windows.first { $0.length >= 86_400 }
            finish((fiveHour: fiveHour, sevenDay: sevenDay))
        }
        task.resume()
    }
}

func remaining(until date: Date) -> TimeInterval {
    date.timeIntervalSinceNow
}

func formatFiveHour(_ remaining: TimeInterval) -> String {
    let clamped = max(0, remaining)
    let totalMinutes = Int(clamped) / 60
    let hours = totalMinutes / 60
    let minutes = totalMinutes % 60
    return String(format: "%d:%02d", hours, minutes)
}

func formatSevenDay(_ remaining: TimeInterval) -> String {
    let clamped = max(0, remaining)
    let totalSeconds = Int(clamped)
    let days = totalSeconds / 86_400
    let hours = (totalSeconds % 86_400) / 3_600
    let minutes = (totalSeconds % 3_600) / 60
    if days >= 1 {
        return "\(days)d \(hours)h"
    }
    if hours >= 1 {
        return "\(hours)h \(minutes)m"
    }
    return "\(minutes)m"
}

func formatTimeToLimit(_ remaining: TimeInterval) -> String {
    let totalMinutes = Int(max(0, remaining)) / 60
    let days = totalMinutes / 1_440
    let hours = (totalMinutes % 1_440) / 60
    let minutes = totalMinutes % 60
    if days >= 1 { return "~\(days)d\(hours)h" }
    if hours >= 1 { return "~\(hours)h\(minutes)m" }
    return "~\(minutes)m"
}

func formatFiveHour(resetsAt: Date) -> String {
    formatFiveHour(remaining(until: resetsAt))
}

func formatSevenDay(resetsAt: Date) -> String {
    formatSevenDay(remaining(until: resetsAt))
}

private let menuBarFont = NSFont.systemFont(ofSize: NSFont.systemFontSize(for: .small))
private let barWidth: CGFloat = 22
private let barHeight: CGFloat = 5
private let checkmarkSize = NSSize(width: 13, height: 10)
private let elementGap: CGFloat = 4
private let groupGap: CGFloat = 6
private let imageHeight: CGFloat = 18
private let horizontalPadding: CGFloat = 2

private let amberColor = NSColor(red: 0.85, green: 0.60, blue: 0.0, alpha: 1.0)
private let redColor = NSColor(red: 0.86, green: 0.22, blue: 0.20, alpha: 1.0)

func warningColor(for utilization: Double) -> NSColor? {
    if utilization > 80 { return redColor }
    if utilization > 60 { return amberColor }
    return nil
}

func zenColor(for limit: TrackedLimit, at now: Date) -> NSColor? {
    guard let usage = limit.usage, usage.isActive(at: now) else { return nil }
    if usage.isExhausted { return redColor }
    guard let forecast = limit.forecast else { return nil }
    return forecast.limitAt.timeIntervalSince(now) <= 30 * 60 ? redColor : amberColor
}

private func paceString(_ forecast: Forecast, at now: Date) -> String {
    String(format: "x%.1f ", forecast.pace) + formatTimeToLimit(forecast.limitAt.timeIntervalSince(now))
}

private func percentString(_ utilization: Double) -> String {
    String(format: "%d%%", Int(utilization.rounded()))
}

private enum RenderSegment {
    case text(String, NSColor)
    case bar(Double, NSColor)
    case checkmark(NSColor)
    case separator(String, NSColor)
}

private func textAttributes(_ color: NSColor) -> [NSAttributedString.Key: Any] {
    [.font: menuBarFont, .foregroundColor: color]
}

private func segmentWidth(_ segment: RenderSegment) -> CGFloat {
    switch segment {
    case let .text(string, color):
        return (string as NSString).size(withAttributes: textAttributes(color)).width
    case .bar:
        return barWidth
    case .checkmark:
        return checkmarkSize.width
    case let .separator(glyph, color):
        return (glyph as NSString).size(withAttributes: textAttributes(color)).width
    }
}

private func gapBetween(_ a: RenderSegment, _ b: RenderSegment) -> CGFloat {
    if case .separator = a { return groupGap }
    if case .separator = b { return groupGap }
    return elementGap
}

private func drawText(_ string: String, color: NSColor, x: CGFloat) {
    let attrs = textAttributes(color)
    let size = (string as NSString).size(withAttributes: attrs)
    let y = (imageHeight - size.height) / 2
    (string as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: attrs)
}

private func drawBar(utilization: Double, color: NSColor, x: CGFloat) {
    let y = (imageHeight - barHeight) / 2
    let radius = barHeight / 2

    let trackRect = NSRect(x: x, y: y, width: barWidth, height: barHeight)
    let track = NSBezierPath(roundedRect: trackRect, xRadius: radius, yRadius: radius)
    color.withAlphaComponent(0.25).setFill()
    track.fill()

    let fraction = max(0, min(1, utilization / 100))
    if fraction > 0 {
        let fillWidth = min(barWidth, max(barHeight, barWidth * CGFloat(fraction)))
        let fillRect = NSRect(x: x, y: y, width: fillWidth, height: barHeight)
        let fill = NSBezierPath(roundedRect: fillRect, xRadius: radius, yRadius: radius)
        color.setFill()
        fill.fill()
    }
}

private func drawCheckmark(color: NSColor, x: CGFloat) {
    let lineWidth: CGFloat = 1.8
    let y = (imageHeight - checkmarkSize.height) / 2
    let bounds = NSRect(origin: NSPoint(x: x, y: y), size: checkmarkSize).insetBy(dx: lineWidth / 2, dy: lineWidth / 2)
    let path = NSBezierPath()
    path.move(to: NSPoint(x: bounds.minX, y: bounds.minY + bounds.height * 0.45))
    path.line(to: NSPoint(x: bounds.minX + bounds.width * 0.36, y: bounds.minY))
    path.line(to: NSPoint(x: bounds.maxX, y: bounds.maxY))
    path.lineWidth = lineWidth
    path.lineCapStyle = .round
    path.lineJoinStyle = .round
    color.setStroke()
    path.stroke()
}

private func drawSegment(_ segment: RenderSegment, x: CGFloat) {
    switch segment {
    case let .text(string, color):
        drawText(string, color: color, x: x)
    case let .bar(utilization, color):
        drawBar(utilization: utilization, color: color, x: x)
    case let .checkmark(color):
        drawCheckmark(color: color, x: x)
    case let .separator(glyph, color):
        drawText(glyph, color: color.withAlphaComponent(0.5), x: x)
    }
}

private let statusResetTimeFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateFormat = "h:mm"
    formatter.locale = Locale(identifier: "en_US")
    return formatter
}()

private let statusWeeklyResetTimeFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateFormat = "EEE h:mm"
    formatter.locale = Locale(identifier: "en_US")
    return formatter
}()

private func activeWindow(_ window: WindowUsage?, at date: Date = Date()) -> WindowUsage? {
    guard let window = window, window.isActive(at: date) else { return nil }
    return window
}

private func statusSegments(for provider: ProviderState, at now: Date) -> [RenderSegment] {
    let baseColor = NSColor.labelColor
    guard provider.hasLoaded else {
        return [.text("∞", baseColor.withAlphaComponent(0.4))]
    }

    let five = activeWindow(provider.fiveHour.usage, at: now)
    let utilization = five?.utilization ?? 0
    let tint = warningColor(for: utilization) ?? baseColor

    var segments: [RenderSegment] = [
        .bar(utilization, tint),
        .text(percentString(utilization), tint),
    ]
    if let five {
        segments.append(.text(statusResetTimeFormatter.string(from: five.resetsAt), baseColor))
    }
    return segments
}

private func zenLimitSegments(
    for limit: TrackedLimit,
    resetFormatter: DateFormatter,
    at now: Date
) -> [RenderSegment]? {
    guard let usage = limit.usage, let tint = zenColor(for: limit, at: now) else { return nil }
    var segments: [RenderSegment] = [
        .bar(usage.utilization, tint),
        .text(percentString(usage.utilization), tint),
        .text(resetFormatter.string(from: usage.resetsAt), tint),
    ]
    if let forecast = limit.forecast {
        segments.append(.text(paceString(forecast, at: now), tint))
    }
    return segments
}

private func zenSegments(for provider: ProviderState, at now: Date) -> [RenderSegment] {
    let limits = [
        zenLimitSegments(for: provider.fiveHour, resetFormatter: statusResetTimeFormatter, at: now),
        zenLimitSegments(for: provider.sevenDay, resetFormatter: statusWeeklyResetTimeFormatter, at: now),
    ]
    return Array(limits.compactMap { $0 }.joined(separator: [RenderSegment.separator("·", NSColor.labelColor)]))
}

private func zenProviderSegments(state: AppState, at now: Date) -> [[RenderSegment]] {
    let quietColor = NSColor.labelColor.withAlphaComponent(0.5)
    let claude = zenSegments(for: state.claude, at: now)
    let codex = zenSegments(for: state.codex, at: now)
    let quiet: [RenderSegment] = [state.claude.hasLoaded ? .checkmark(quietColor) : .text("∞", quietColor)]
    return [claude.isEmpty ? quiet : claude, codex].filter { !$0.isEmpty }
}

private func hasWarning(state: AppState, at now: Date) -> Bool {
    state.enabledProviders.contains { provider in
        if state.isZenMode {
            return [provider.fiveHour, provider.sevenDay].contains { zenColor(for: $0, at: now) != nil }
        }
        return warningColor(for: activeWindow(provider.fiveHour.usage, at: now)?.utilization ?? 0) != nil
    }
}

func renderStatusImage(state: AppState, at now: Date = Date()) -> NSImage {
    let providerSegments = state.isZenMode
        ? zenProviderSegments(state: state, at: now)
        : state.enabledProviders.map { statusSegments(for: $0, at: now) }
    let segments = Array(providerSegments.joined(separator: [RenderSegment.separator("│", NSColor.labelColor)]))

    var totalWidth: CGFloat = 0
    for (index, segment) in segments.enumerated() {
        totalWidth += segmentWidth(segment)
        if index < segments.count - 1 {
            totalWidth += gapBetween(segment, segments[index + 1])
        }
    }

    let width = ceil(totalWidth) + horizontalPadding * 2
    let image = NSImage(size: NSSize(width: width, height: imageHeight))
    image.lockFocus()
    var x = horizontalPadding
    for (index, segment) in segments.enumerated() {
        drawSegment(segment, x: x)
        x += segmentWidth(segment)
        if index < segments.count - 1 {
            x += gapBetween(segment, segments[index + 1])
        }
    }
    image.unlockFocus()
    image.isTemplate = !hasWarning(state: state, at: now)
    return image
}

private let fiveHourResetFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateFormat = "h:mm a"
    formatter.locale = Locale(identifier: "en_US")
    return formatter
}()

private let sevenDayResetFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateFormat = "EEE h:mm a"
    formatter.locale = Locale(identifier: "en_US")
    return formatter
}()

private func usageRowTitle(
    _ label: String,
    window: WindowUsage?,
    hasLoaded: Bool,
    resetsIn: (Date) -> String,
    resetFormatter: DateFormatter
) -> String {
    if let window {
        return "\(label): \(percentString(window.utilization)) used • resets in \(resetsIn(window.resetsAt)) • at \(resetFormatter.string(from: window.resetsAt))"
    }
    return hasLoaded ? "\(label): 0% used" : "\(label): loading…"
}

private struct ProviderMenuRows {
    let provider: ProviderState
    let header: NSMenuItem
    let fiveHour = NSMenuItem(title: "5h limit: loading…", action: nil, keyEquivalent: "")
    let sevenDay = NSMenuItem(title: "Weekly limit: loading…", action: nil, keyEquivalent: "")
    let separator = NSMenuItem.separator()

    init(provider: ProviderState) {
        self.provider = provider
        header = NSMenuItem(title: provider.name, action: nil, keyEquivalent: "")
    }

    func update(at now: Date, isEnabled: Bool, isZenMode: Bool) {
        for item in [header, fiveHour, sevenDay, separator] {
            item.isHidden = !isEnabled
        }
        fiveHour.title = usageRowTitle(
            "5h limit",
            window: activeWindow(provider.fiveHour.usage, at: now),
            hasLoaded: provider.hasLoaded,
            resetsIn: formatFiveHour(resetsAt:),
            resetFormatter: fiveHourResetFormatter
        )
        sevenDay.title = usageRowTitle(
            "Weekly limit",
            window: activeWindow(provider.sevenDay.usage, at: now),
            hasLoaded: provider.hasLoaded,
            resetsIn: formatSevenDay(resetsAt:),
            resetFormatter: sevenDayResetFormatter
        )
        guard isZenMode else { return }
        for (item, limit) in [(fiveHour, provider.fiveHour), (sevenDay, provider.sevenDay)] {
            if let forecast = limit.forecast, zenColor(for: limit, at: now) != nil {
                item.title += " • \(paceString(forecast, at: now)) to limit"
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private let state = AppState()
    private var statusItem: NSStatusItem!
    private var fetchTimer: Timer?
    private var redrawTimer: Timer?
    private lazy var menuRows = state.providers.map { ProviderMenuRows(provider: $0) }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.menu = buildMenu()
        redraw()

        fetchTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            self?.refresh()
        }
        redrawTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            self?.redraw()
        }
        refresh()
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        for rows in menuRows {
            for item in [rows.header, rows.fiveHour, rows.sevenDay] {
                item.isEnabled = false
                menu.addItem(item)
            }
            menu.addItem(rows.separator)
        }
        let codexItem = NSMenuItem(title: "Enable Codex support", action: #selector(toggleCodex(_:)), keyEquivalent: "")
        codexItem.state = state.codex.isEnabled ? .on : .off
        menu.addItem(codexItem)
        let zenItem = NSMenuItem(title: "Zen mode", action: #selector(toggleZenMode(_:)), keyEquivalent: "")
        zenItem.state = state.isZenMode ? .on : .off
        menu.addItem(zenItem)
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Refresh now", action: #selector(refreshNow), keyEquivalent: "r"))
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(quit), keyEquivalent: "q"))
        for item in menu.items where item.action != nil {
            item.target = self
        }
        return menu
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard menuItem.action == #selector(toggleCodex(_:)) else { return true }
        menuItem.state = state.isEnabled(state.codex) ? .on : .off
        return !state.isZenMode
    }

    @objc private func toggleCodex(_ sender: NSMenuItem) {
        let isEnabled = !state.codex.isEnabled
        Settings.codexEnabled = isEnabled
        state.codex.isEnabled = isEnabled
        sender.state = isEnabled ? .on : .off
        redraw()
        if isEnabled {
            refresh(state.codex)
        }
    }

    @objc private func toggleZenMode(_ sender: NSMenuItem) {
        let isZenMode = !state.isZenMode
        Settings.zenMode = isZenMode
        state.isZenMode = isZenMode
        sender.state = isZenMode ? .on : .off
        redraw()
        if isZenMode, !state.codex.isEnabled {
            refresh(state.codex)
        }
    }

    @objc private func refreshNow() {
        refresh()
    }

    @objc private func quit() {
        NSApplication.shared.terminate(nil)
    }

    private func refresh() {
        state.enabledProviders.forEach(refresh)
    }

    private func refresh(_ provider: ProviderState) {
        provider.fetch { [weak self] result in
            guard let self = self else { return }
            if let result = result {
                provider.fiveHour.record(result.fiveHour)
                provider.sevenDay.record(result.sevenDay)
                provider.hasLoaded = true
            }
            self.redraw()
        }
    }

    private func redraw() {
        statusItem.button?.image = renderStatusImage(state: state)
        let now = Date()
        for rows in menuRows {
            rows.update(at: now, isEnabled: state.isEnabled(rows.provider), isZenMode: state.isZenMode)
        }
    }
}

let application = NSApplication.shared
application.setActivationPolicy(.accessory)
let delegate = AppDelegate()
application.delegate = delegate
application.run()
