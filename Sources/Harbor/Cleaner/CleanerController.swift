import AppKit
import SwiftUI
import UserNotifications

enum CleanSchedule: String, CaseIterable, Identifiable {
    case off, daily, weekly, monthly
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    var interval: TimeInterval? {
        switch self {
        case .off: nil
        case .daily: 86_400
        case .weekly: 7 * 86_400
        case .monthly: 30 * 86_400
        }
    }
}

/// Cleaner preferences, kept apart from AppSettings.
final class CleanerSettings: ObservableObject {
    static let shared = CleanerSettings()
    private let d = UserDefaults.standard

    @Published var schedule: CleanSchedule { didSet { d.set(schedule.rawValue, forKey: "cleaner.schedule") } }
    /// On schedule, clean caches and logs automatically instead of just reminding.
    @Published var autoClean: Bool { didSet { d.set(autoClean, forKey: "cleaner.autoClean") } }
    @Published var categories: Set<CleanCategory> {
        didSet { d.set(categories.map(\.rawValue), forKey: "cleaner.categories") }
    }
    @Published var lastCleaned: Date? { didSet { d.set(lastCleaned, forKey: "cleaner.lastCleaned") } }
    @Published var lastReminded: Date? { didSet { d.set(lastReminded, forKey: "cleaner.lastReminded") } }
    @Published var totalFreed: Int64 { didSet { d.set(totalFreed, forKey: "cleaner.totalFreed") } }

    private init() {
        schedule = CleanSchedule(rawValue: d.string(forKey: "cleaner.schedule") ?? "weekly") ?? .weekly
        autoClean = d.bool(forKey: "cleaner.autoClean")
        if let raw = d.stringArray(forKey: "cleaner.categories") {
            categories = Set(raw.compactMap(CleanCategory.init(rawValue:)))
        } else {
            categories = Set(CleanCategory.allCases.filter(\.defaultOn))
        }
        lastCleaned = d.object(forKey: "cleaner.lastCleaned") as? Date
        lastReminded = d.object(forKey: "cleaner.lastReminded") as? Date
        totalFreed = Int64(d.integer(forKey: "cleaner.totalFreed"))
    }

    var nextDue: Date? {
        guard let interval = schedule.interval else { return nil }
        let last = [lastCleaned, lastReminded].compactMap { $0 }.max() ?? .distantPast
        return last.addingTimeInterval(interval)
    }
}

@MainActor
final class CleanerController: NSObject, UNUserNotificationCenterDelegate {
    let model = CleanerModel()
    private var window: NSWindow?
    private var timer: Timer?
    private let settings = CleanerSettings.shared

    func start() {
        UNUserNotificationCenter.current().delegate = self
        if settings.schedule != .off { requestNotifications() }
        // First check shortly after launch, then hourly.
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in self?.checkSchedule() }
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in
            MainActor.assumeIsolated { [weak self] in self?.checkSchedule() }
        }
    }

    /// Shows the cleaner inside Harbor's main window when set.
    var openUI: (() -> Void)?

    func show() {
        model.selected = settings.categories
        if let openUI { openUI(); return }
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: CleanerView(model: model)))
            w.title = "Clean My Mac"
            w.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        if model.phase == .idle || isDone { Task { await model.scan() } }
    }

    private var isDone: Bool { if case .done = model.phase { true } else { false } }

    func requestNotifications() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func checkSchedule() {
        guard AppSettings.shared.cleanerEnabled else { return }
        guard let due = settings.nextDue, Date() >= due else { return }
        guard model.phase != .scanning, model.phase != .cleaning else { return }
        model.selected = settings.categories
        Task {
            await model.scan()
            if settings.autoClean {
                let routine = model.selected.filter(\.isRoutine)
                let freed = await model.clean(only: routine)
                notify(title: "Harbor cleaned your Mac",
                       body: freed > 0 ? "Freed \(formatBytes(freed)) of caches and logs." : "Nothing needed cleaning.")
            } else {
                settings.lastReminded = Date()
                let bytes = model.selectedBytes
                guard bytes > 200_000_000 else { return }
                notify(title: "Time to clean up your Mac",
                       body: "\(formatBytes(bytes)) of caches and leftovers can be removed. Click to review.")
            }
        }
    }

    private func notify(title: String, body: String) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "harbor.cleaner", content: c, trigger: nil))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated { self.show() } }
        completionHandler()
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
