import AppKit
import SwiftUI

struct CleanerView: View {
    @ObservedObject var model: CleanerModel
    /// Inside Harbor's main window rather than its own window.
    var embedded = false
    var enableReminders: () -> Void = {}
    @ObservedObject var settings = CleanerSettings.shared
    @State private var expanded: Set<CleanCategory> = []
    @State private var confirming = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.4)
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(CleanCategory.allCases) { c in row(c) }
                }
                .padding(18)
            }
            Divider().opacity(0.4)
            footer
        }
        .frame(width: embedded ? nil : 620, height: embedded ? nil : 640)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(embedded ? nil : LiquidGlass(cornerRadius: 0).ignoresSafeArea())
        .alert("Clean \(formatBytes(model.selectedBytes))?", isPresented: $confirming) {
            Button("Clean", role: .destructive) { Task { await model.clean() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(confirmText)
        }
    }

    private var confirmText: String {
        var parts = ["Caches, logs and build data are deleted; apps rebuild them when needed."]
        if model.selected.contains(.installers) { parts.append("Old installers are moved to the Trash.") }
        if model.selected.contains(.trash) { parts.append("The Trash is emptied permanently and can't be undone.") }
        return parts.joined(separator: " ")
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 16) {
            ZStack {
                Circle().fill(LinearGradient(colors: [.teal, .blue], startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "sparkles").font(.system(size: 24, weight: .semibold)).foregroundStyle(.white)
            }
            .frame(width: 54, height: 54)
            VStack(alignment: .leading, spacing: 4) {
                Text(headline).font(.system(size: 20, weight: .bold))
                DiskBar()
            }
            Spacer()
            scheduleControls
        }
        .padding(.horizontal, 22)
        .padding(.top, embedded ? 18 : 34)
        .padding(.bottom, 16)
    }

    private var scheduleControls: some View {
        VStack(alignment: .trailing, spacing: 6) {
            Picker("Check my Mac", selection: $settings.schedule) {
                ForEach(CleanSchedule.allCases) { Text($0.label).tag($0) }
            }
            .fixedSize()
            .onChange(of: settings.schedule) { _, new in if new != .off { enableReminders() } }
            Toggle("Clean caches automatically", isOn: $settings.autoClean)
                .toggleStyle(.switch).controlSize(.small)
                .disabled(settings.schedule == .off)
                .help("On schedule, remove caches, logs and build data without asking. Installers and the Trash are never cleaned automatically.")
            if let next = settings.nextDue, settings.schedule != .off {
                Text(next < Date() ? "Next check within the hour" : "Next check \(next.formatted(date: .abbreviated, time: .omitted))")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }

    private var headline: String {
        switch model.phase {
        case .idle: "Clean My Mac"
        case .scanning: "Scanning…"
        case .ready: "\(formatBytes(total)) can be cleaned"
        case .cleaning: "Cleaning…"
        case .done(let freed): "Freed \(formatBytes(freed))"
        }
    }

    private var total: Int64 { model.results.values.reduce(0) { $0 + $1.bytes } }

    // MARK: Rows

    @ViewBuilder private func row(_ c: CleanCategory) -> some View {
        let r = model.results[c]
        let on = model.selected.contains(c)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Toggle("", isOn: Binding(get: { on }, set: { _ in model.toggle(c) }))
                    .toggleStyle(.checkbox).labelsHidden()
                    .disabled(model.phase == .cleaning)
                Image(systemName: c.symbol)
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(c.color.gradient))
                VStack(alignment: .leading, spacing: 2) {
                    Text(c.title).font(.system(size: 13.5, weight: .semibold))
                    Text(c.detail).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Group {
                    if r == nil && model.phase == .scanning {
                        ProgressView().controlSize(.small)
                    } else if let r, r.unreadable {
                        Text("Needs Full Disk Access").font(.system(size: 11)).foregroundStyle(.secondary)
                    } else if let r {
                        Text(formatBytes(r.bytes)).font(.system(size: 14, weight: .semibold).monospacedDigit())
                            .foregroundStyle(r.bytes > 1_000_000_000 ? Color.primary : Color.secondary)
                    }
                }
                .frame(minWidth: 80, alignment: .trailing)
                if let r, !r.items.isEmpty {
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) {
                            if expanded.contains(c) { expanded.remove(c) } else { expanded.insert(c) }
                        }
                    } label: {
                        Image(systemName: "chevron.right")
                            .rotationEffect(.degrees(expanded.contains(c) ? 90 : 0))
                            .foregroundStyle(.secondary)
                            .frame(width: 18, height: 18)
                    }
                    .buttonStyle(.plain)
                } else {
                    Color.clear.frame(width: 18, height: 18)
                }
            }
            .padding(12)

            if expanded.contains(c), let r {
                VStack(spacing: 0) {
                    ForEach(r.items.prefix(12)) { item in
                        HStack {
                            Text(item.name).font(.system(size: 12)).lineLimit(1)
                            Spacer()
                            Text(formatBytes(item.bytes)).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
                            Button { NSWorkspace.shared.activateFileViewerSelecting([item.url]) } label: {
                                Image(systemName: "magnifyingglass").font(.system(size: 10))
                            }
                            .buttonStyle(.plain).foregroundStyle(.secondary).help("Show in Finder")
                        }
                        .padding(.horizontal, 14).padding(.vertical, 5)
                    }
                    if r.items.count > 12 {
                        Text("and \(r.items.count - 12) more").font(.system(size: 11)).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.vertical, 5)
                    }
                }
                .padding(.leading, 54).padding(.bottom, 8)
                .transition(.opacity)
            }
        }
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(on ? 0.06 : 0.03)))
        .opacity(on ? 1 : 0.7)
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                if let last = settings.lastCleaned {
                    Text("Last cleaned \(last.formatted(.relative(presentation: .named)))")
                } else {
                    Text("Never cleaned with Harbor")
                }
                if settings.totalFreed > 0 { Text("\(formatBytes(settings.totalFreed)) freed in total") }
            }
            .font(.system(size: 11)).foregroundStyle(.secondary)
            Spacer()
            Button("Scan Again") { Task { await model.scan() } }
                .disabled(model.phase == .scanning || model.phase == .cleaning)
            Button {
                confirming = true
            } label: {
                Text(model.phase == .cleaning ? "Cleaning…" : "Clean \(formatBytes(model.selectedBytes))")
                    .frame(minWidth: 120)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(model.phase != .ready || model.selectedBytes == 0 && !trashBlind)
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    /// The Trash can't be measured without Full Disk Access but can still be emptied.
    private var trashBlind: Bool {
        model.selected.contains(.trash) && model.results[.trash]?.unreadable == true
    }
}

/// Used and free space on the startup disk.
private struct DiskBar: View {
    @State private var total: Int64 = 0
    @State private var free: Int64 = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.1))
                    Capsule().fill(LinearGradient(colors: [.teal, .blue], startPoint: .leading, endPoint: .trailing))
                        .frame(width: total > 0 ? g.size.width * CGFloat(total - free) / CGFloat(total) : 0)
                }
            }
            .frame(width: 260, height: 6)
            Text("\(formatBytes(free)) free of \(formatBytes(total))")
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .onAppear(perform: refresh)
        .onReceive(Timer.publish(every: 3, on: .main, in: .common).autoconnect()) { _ in refresh() }
    }

    private func refresh() {
        let url = URL(fileURLWithPath: "/")
        if let v = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]) {
            total = Int64(v.volumeTotalCapacity ?? 0)
            free = v.volumeAvailableCapacityForImportantUsage ?? 0
        }
    }
}
