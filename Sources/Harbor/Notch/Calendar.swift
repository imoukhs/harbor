import AppKit
import EventKit
import SwiftUI

/// One calendar event, with its video-call link if it has one.
struct CalEvent: Identifiable, Equatable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let allDay: Bool
    let color: Color
    let location: String?
    let calendar: String
    let meeting: URL?

    /// "Google Meet", "Zoom"… for the Join button.
    var service: String? {
        guard let host = meeting?.host?.lowercased() else { return nil }
        if host.contains("meet.google") { return "Google Meet" }
        if host.contains("zoom") { return "Zoom" }
        if host.contains("teams") { return "Teams" }
        if host.contains("webex") { return "Webex" }
        if host.contains("facetime") { return "FaceTime" }
        if host.contains("whereby") { return "Whereby" }
        return "Call"
    }

    func isNow(_ at: Date = Date()) -> Bool { start <= at && at < end }

    /// "9:30 – 10:00 AM" or "All day".
    var timeText: String {
        if allDay { return "All day" }
        let f = Date.FormatStyle(date: .omitted, time: .shortened)
        return "\(start.formatted(f)) – \(end.formatted(f))"
    }

    /// "in 4 min", "in 1 h 20 min", "now", "ends in 12 min".
    func countdown(_ at: Date = Date()) -> String {
        if isNow(at) {
            let m = Int(ceil(end.timeIntervalSince(at) / 60))
            return m <= 60 ? "ends in \(m) min" : "now"
        }
        let m = max(0, Int(ceil(start.timeIntervalSince(at) / 60)))
        if m == 0 { return "now" }
        return m < 60 ? "in \(m) min" : "in \(m / 60) h" + (m % 60 > 0 ? " \(m % 60) min" : "")
    }
}

/// Reads your calendars (everything in the Calendar app: iCloud, Google, Exchange…) through EventKit.
@MainActor
final class CalendarService: ObservableObject {
    static let shared = CalendarService()

    @Published private(set) var access: EKAuthorizationStatus = EKEventStore.authorizationStatus(for: .event)
    /// Events from the start of today through the next 7 days.
    @Published private(set) var events: [CalEvent] = []
    @Published private(set) var calendars: [(id: String, title: String, color: Color, account: String)] = []
    /// A timed meeting starting within 10 minutes, or in its first 5 minutes; shown on the closed notch.
    @Published private(set) var soon: CalEvent?

    /// Called once, a minute before a meeting with a call link starts.
    var onMeetingSoon: ((CalEvent) -> Void)?

    private let store = EKEventStore()
    private var timer: Timer?
    private var announced = Set<String>()
    private var started = false

    var granted: Bool { demo || access == .fullAccess }
    /// Dev snapshots only: sample events without touching your calendars.
    private var demo = false

    func showDemo(_ on: Bool) {
        demo = on
        guard on else { reload(); return }

        let c = Calendar.current, now = Date()
        func at(_ d: Int, _ h: Int, _ m: Int) -> Date { c.date(bySettingHour: h, minute: m, second: 0, of: c.date(byAdding: .day, value: d, to: now)!)! }
        events = [
            CalEvent(id: "1", title: "Team standup", start: now.addingTimeInterval(-1800), end: now.addingTimeInterval(-600), allDay: false,
                     color: .blue, location: nil, calendar: "Work", meeting: URL(string: "https://meet.google.com/abc-defg-hij")),
            CalEvent(id: "2", title: "Design review", start: now.addingTimeInterval(240), end: now.addingTimeInterval(2040), allDay: false,
                     color: .purple, location: nil, calendar: "Work", meeting: URL(string: "https://zoom.us/j/123456")),
            CalEvent(id: "3", title: "Lunch with Tolu", start: now.addingTimeInterval(7200), end: now.addingTimeInterval(10800), allDay: false,
                     color: .orange, location: "Yellow Chilli, VI", calendar: "Personal", meeting: nil),
            CalEvent(id: "4", title: "Gym", start: at(1, 7, 0), end: at(1, 8, 0), allDay: false,
                     color: .green, location: nil, calendar: "Personal", meeting: nil),
        ]
        soon = events[1]
    }

    func start() {
        guard !started else { return }
        started = true
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { _ in
            MainActor.assumeIsolated { CalendarService.shared.reload() }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
            MainActor.assumeIsolated { CalendarService.shared.tick() }
        }
        reload()
    }

    /// True when a Google account's calendars are on this Mac.
    var hasGoogle: Bool {
        calendars.contains { $0.account.localizedCaseInsensitiveContains("google") || $0.account.contains("@gmail.") }
    }

    /// Opens System Settings → Internet Accounts, where Google (and Outlook, Yahoo…) accounts are added.
    /// Calendars turned on there show up in the Calendar app and in Harbor right away.
    func addAccount() {
        let urls = ["x-apple.systempreferences:com.apple.Internet-Accounts-Settings.extension",
                    "x-apple.systempreferences:com.apple.preferences.internetaccounts"]
        for u in urls { if let url = URL(string: u), NSWorkspace.shared.open(url) { return } }
    }

    /// Dev: access state and accounts (no event details) to ~/Library/Logs/Harbor-calendar.txt.
    func dump() {
        reload()
        var out = "access: \(access.rawValue) granted: \(granted)\n"
        for c in calendars { out += "\(c.account.isEmpty ? "?" : c.account) › \(c.title)\n" }
        out += "events this week: \(events.count)\n"
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Harbor-calendar.txt")
        try? out.write(to: url, atomically: true, encoding: .utf8)
    }

    func requestAccess() {
        if access == .denied || access == .restricted {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
            return
        }
        store.requestFullAccessToEvents { _, _ in
            Task { @MainActor in
                CalendarService.shared.access = EKEventStore.authorizationStatus(for: .event)
                CalendarService.shared.reload()
            }
        }
    }

    func reload() {
        access = EKEventStore.authorizationStatus(for: .event)
        if demo { return }
        guard granted else { events = []; calendars = []; soon = nil; return }
        // Picks up accounts added in Internet Accounts since Harbor started.
        store.refreshSourcesIfNecessary()
        let all = store.calendars(for: .event)
        calendars = all.map { ($0.calendarIdentifier, $0.title, Color(nsColor: $0.color), $0.source?.title ?? "") }
            .sorted { ($0.account.lowercased(), $0.title.lowercased()) < ($1.account.lowercased(), $1.title.lowercased()) }
        let hidden = Set(AppSettings.shared.calendarHidden)
        let shown = all.filter { !hidden.contains($0.calendarIdentifier) }
        guard !shown.isEmpty else { events = []; soon = nil; return }
        let today = Calendar.current.startOfDay(for: Date())
        let end = Calendar.current.date(byAdding: .day, value: 8, to: today)!
        let found = store.events(matching: store.predicateForEvents(withStart: today, end: end, calendars: shown))
        events = found.filter { $0.status != .canceled }.map(Self.make).sorted(by: Self.order)
        tick()
    }

    private static func make(_ e: EKEvent) -> CalEvent {
        let id = (e.eventIdentifier ?? UUID().uuidString) + "\(e.startDate.timeIntervalSince1970)"
        let title = (e.title ?? "").isEmpty ? "Untitled" : e.title!
        let place: String? = (e.location ?? "").isEmpty ? nil : e.location
        return CalEvent(id: id, title: title, start: e.startDate, end: e.endDate, allDay: e.isAllDay,
                        color: Color(nsColor: e.calendar.color), location: place,
                        calendar: e.calendar.title, meeting: meetingLink(e))
    }

    /// All-day events first, then by start time.
    private static func order(_ a: CalEvent, _ b: CalEvent) -> Bool {
        if a.allDay != b.allDay { return a.allDay }
        return a.start < b.start
    }

    private func tick() {
        let now = Date()
        let s = events.first { !$0.allDay && $0.start.addingTimeInterval(-600) <= now && now < min($0.end, $0.start.addingTimeInterval(300)) }
        if s != soon { soon = s }
        if let s, s.meeting != nil, s.start.timeIntervalSince(now) <= 75, s.start.timeIntervalSince(now) > -60,
           announced.insert(s.id).inserted, AppSettings.shared.calendarPopOpen {
            onMeetingSoon?(s)
        }
        // Midnight rollover and anything that slipped past the change notification.
        if let first = events.first, !Calendar.current.isDateInToday(first.start), first.start < now { reload() }
        objectWillChange.send()
    }

    func events(on day: Date) -> [CalEvent] {
        let cal = Calendar.current
        let start = cal.startOfDay(for: day), end = cal.date(byAdding: .day, value: 1, to: start)!
        return events.filter { $0.start < end && $0.end > start }
    }

    /// Next timed event today that hasn't ended.
    var upNext: CalEvent? {
        let now = Date()
        return events.first { !$0.allDay && $0.end > now && Calendar.current.isDateInToday($0.start) }
    }

    func join(_ e: CalEvent) {
        guard let url = e.meeting else { return }
        NSWorkspace.shared.open(url)
    }

    func openInCalendar(_ day: Date = Date()) {
        // ical://… isn't documented; open the Calendar app on today.
        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") {
            NSWorkspace.shared.openApplication(at: app, configuration: .init())
        }
    }

    // MARK: Call links

    private static let linkPattern = try! NSRegularExpression(
        pattern: #"https?://(?:[a-z0-9-]+\.)*(?:meet\.google\.com/[a-z0-9-]+|zoom\.us/(?:j|my|w)/[^\s<>"']+|zoomgov\.com/j/[^\s<>"']+|teams\.microsoft\.com/l/meetup-join/[^\s<>"']+|teams\.live\.com/meet/[^\s<>"']+|[a-z0-9-]+\.webex\.com/[^\s<>"']+|facetime\.apple\.com/join[^\s<>"']+|whereby\.com/[^\s<>"']+)"#,
        options: [.caseInsensitive])

    static func meetingLink(_ e: EKEvent) -> URL? {
        for text in [e.url?.absoluteString, e.location, e.notes].compactMap({ $0 }) {
            let r = NSRange(text.startIndex..., in: text)
            if let m = linkPattern.firstMatch(in: text, range: r), let range = Range(m.range, in: text) {
                let s = String(text[range]).trimmingCharacters(in: CharacterSet(charactersIn: ").,;>"))
                if let url = URL(string: s) { return url }
            }
        }
        return nil
    }
}

// MARK: - Notch tab

struct CalendarTab: View {
    @ObservedObject var cal = CalendarService.shared
    /// Off for offscreen snapshots, which can't draw scroll views.
    var scrolls = true
    @State private var day = Calendar.current.startOfDay(for: Date())

    var body: some View {
        Group {
            if !cal.granted {
                VStack(spacing: 8) {
                    Image(systemName: "calendar").font(.system(size: 28)).foregroundStyle(.red)
                    Text("See your day in the notch").font(.system(size: 14, weight: .semibold))
                    Text("Harbor shows your events and a Join button for Meet, Zoom and Teams calls. Nothing leaves your Mac.")
                        .font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.55)).multilineTextAlignment(.center)
                        .frame(maxWidth: 360)
                    PillButton(title: cal.access == .denied ? "Open Privacy Settings" : "Allow Calendar Access") { cal.requestAccess() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(alignment: .top, spacing: 16) {
                    days.frame(width: 190)
                    Rectangle().fill(Color.white.opacity(0.1)).frame(width: 1)
                    list.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            }
        }
        .onAppear { cal.start(); cal.reload() }
    }

    private var days: some View {
        let c = Calendar.current
        let today = c.startOfDay(for: Date())
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(day.formatted(.dateTime.weekday(.wide)))
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                Text(c.isDate(day, inSameDayAs: today) ? "Today · " + day.formatted(.dateTime.month(.wide).day())
                                                      : day.formatted(.dateTime.month(.wide).day()))
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.55))
            }
            HStack(spacing: 2) {
                ForEach(0..<7, id: \.self) { i in
                    let d = c.date(byAdding: .day, value: i, to: today)!
                    let picked = c.isDate(d, inSameDayAs: day)
                    let count = cal.events(on: d).count
                    Button { withAnimation(.spring(response: 0.3)) { day = d } } label: {
                        VStack(spacing: 2) {
                            Text(d.formatted(.dateTime.weekday(.narrow)))
                                .font(.system(size: 9, weight: .semibold)).foregroundStyle(.white.opacity(0.45))
                            Text("\(c.component(.day, from: d))")
                                .font(.system(size: 11, weight: .semibold))
                                .frame(width: 24, height: 24)
                                .background(Circle().fill(picked ? Color.red : (i == 0 ? Color.white.opacity(0.14) : .clear)))
                            Circle().fill(count > 0 ? Color.white.opacity(0.6) : .clear).frame(width: 4, height: 4)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack(spacing: 6) {
                PillButton(title: "Open Calendar") { cal.openInCalendar(day) }
                if !cal.hasGoogle { PillButton(title: "Add Google") { cal.addAccount() } }
            }
        }
    }

    private var list: some View {
        let items = cal.events(on: day)
        return Group {
            if items.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "sun.max.fill").font(.system(size: 22)).foregroundStyle(.yellow.opacity(0.8))
                    Text(Calendar.current.isDateInToday(day) ? "Nothing else today" : "Nothing planned")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Your calendar is clear.").font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let rows = TimelineView(.periodic(from: .now, by: 30)) { ctx in
                    VStack(spacing: 6) {
                        ForEach(items) { EventRow(event: $0, now: ctx.date) }
                    }
                }
                if scrolls { ScrollView(showsIndicators: false) { rows } } else { rows }
            }
        }
    }
}

struct EventRow: View {
    let event: CalEvent
    let now: Date
    @ObservedObject var cal = CalendarService.shared

    var body: some View {
        let past = !event.allDay && event.end <= now
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 2).fill(event.color).frame(width: 4, height: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.title).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                HStack(spacing: 6) {
                    Text(event.timeText)
                    if let s = event.service { Text("· " + s) } else if let l = event.location { Text("· " + l).lineLimit(1) }
                }
                .font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.55))
            }
            Spacer(minLength: 6)
            if !event.allDay && !past && event.start.timeIntervalSince(now) < 3 * 3600 {
                Text(event.countdown(now)).font(.system(size: 10.5, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(event.isNow(now) ? .green : .orange)
            }
            if event.meeting != nil && !past {
                Button { cal.join(event) } label: {
                    Label("Join", systemImage: "video.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Capsule().fill(Color.green.opacity(event.isNow(now) || event.start.timeIntervalSince(now) < 600 ? 0.9 : 0.35)))
                }
                .buttonStyle(.plain)
                .help("Join \(event.service ?? "the call")")
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(event.isNow(now) ? 0.12 : 0.06)))
        .opacity(past ? 0.45 : 1)
    }
}

/// "Up next" line for the notch Home tab.
struct UpNextRow: View {
    @ObservedObject var cal = CalendarService.shared

    var body: some View {
        if let e = cal.upNext {
            TimelineView(.periodic(from: .now, by: 30)) { ctx in
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 1.5).fill(e.color).frame(width: 3, height: 26)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(e.title).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                        Text(e.countdown(ctx.date)).font(.system(size: 10)).foregroundStyle(e.isNow(ctx.date) ? .green : .orange)
                    }
                    Spacer(minLength: 0)
                    if e.meeting != nil {
                        Button { cal.join(e) } label: {
                            Image(systemName: "video.fill").font(.system(size: 10, weight: .bold))
                                .frame(width: 26, height: 20).background(Capsule().fill(Color.green.opacity(0.85)))
                        }
                        .buttonStyle(.plain).help("Join \(e.service ?? "the call")")
                    }
                }
            }
        }
    }
}

/// Settings → Notch → Calendar: access, which calendars, pop-open.
struct CalendarSettings: View {
    @ObservedObject var cal = CalendarService.shared
    @ObservedObject var settings = AppSettings.shared

    var body: some View {
        Section("Calendar") {
            if cal.granted {
                ForEach(cal.calendars, id: \.id) { c in
                    let label = c.account.isEmpty ? c.title : "\(c.title)  ·  \(c.account)"
                    Toggle(isOn: Binding(get: { !settings.calendarHidden.contains(c.id) }, set: { on in
                        if on { settings.calendarHidden.removeAll { $0 == c.id } } else { settings.calendarHidden.append(c.id) }
                        cal.reload()
                    })) {
                        HStack(spacing: 8) { Circle().fill(c.color).frame(width: 9, height: 9); Text(label) }
                    }
                }
                HStack {
                    Text(cal.hasGoogle ? "Add another account (Google, Outlook, Exchange…)" : "Link your Google Calendar")
                    Spacer()
                    Button(cal.hasGoogle ? "Add Account…" : "Add Google Account…") { cal.addAccount() }
                }
                Note("In System Settings, choose Google, sign in, and leave Calendars switched on. Its calendars and Google Meet links appear here within a minute. Outlook, Exchange and Yahoo work the same way.")
                Toggle("Open the notch a minute before a call with a Join link", isOn: $settings.calendarPopOpen)
                Note("Harbor reads the calendars in the Calendar app. Join works for Google Meet, Zoom, Teams, Webex and FaceTime links.")
            } else {
                HStack {
                    Text("Harbor needs Calendar access to show your events.")
                    Spacer()
                    Button(cal.access == .denied ? "Open Privacy Settings" : "Allow Access") { cal.requestAccess() }
                }
            }
        }
        .onAppear { cal.start() }
    }
}
