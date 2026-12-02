import AppKit
import SwiftUI

/// Settings key: show the menu bar item and keep running in the background after the
/// window is closed (default on).
enum BackgroundMode {
    static let key = "menuBarEnabled"
    static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
}

/// Small panel shown from the menu bar icon.
struct MenuBarView: View {
    @Environment(GrowthStore.self) private var growth
    @Environment(\.openWindow) private var openWindow
    @AppStorage(AppLanguage.key) private var language = AppLanguage.en.rawValue

    private var disk: DiskInfo {
        var info = DiskInfo()
        if let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeTotalCapacityKey,
                                                                          .volumeAvailableCapacityForImportantUsageKey]) {
            info.total = Int64(v.volumeTotalCapacity ?? 0)
            info.free = v.volumeAvailableCapacityForImportantUsage ?? 0
        }
        return info
    }

    var body: some View {
        let delta: Int64? = growth.current.flatMap { c in growth.baseline.map { c.diskUsed - $0.diskUsed } }
        let cause = GrowthScanner.topCause(growth.tree)

        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Yeet").font(.system(size: 14, weight: .semibold))
                    Text(L("\(Fmt.size(disk.free)) free of \(Fmt.capacity(disk.total))", "\(Fmt.size(disk.free)) trống / \(Fmt.capacity(disk.total))"))
                        .font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer()
            }

            MenuBarActivity { 
                NotificationRouter.pendingModule = Module.activity.rawValue
                AppActivation.showMainWindow(openWindow)
                NotificationCenter.default.post(name: NotificationRouter.openModule, object: Module.activity.rawValue)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(growth.baseline.map { L("Compared with \(Fmt.modified($0.date))", "So với \(Fmt.modified($0.date))") }
                     ?? L("No data to compare yet", "Chưa có số liệu để so sánh"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                if let delta {
                    Text(Fmt.delta(delta))
                        .font(.system(size: 22, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(delta > 0 ? DS.danger : DS.success)
                }
                if let cause, cause.delta > 0 {
                    Text(L("Biggest growth: \(cause.displayPath) (\(Fmt.delta(cause.delta)))", "Tăng nhiều nhất: \(cause.displayPath) (\(Fmt.delta(cause.delta)))"))
                        .font(.system(size: 12))
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: 6) {
                if growth.isCapturing {
                    ProgressView().controlSize(.mini)
                    Text(L("Analyzing… \(Fmt.count(growth.progressFiles)) \(growth.progressFiles == 1 ? "file" : "files")",
                           "Đang phân tích… \(Fmt.count(growth.progressFiles)) tệp"))
                } else {
                    Text(growth.lastCaptureDate.map { L("Last snapshot: \(Fmt.modified($0))", "Lần chụp gần nhất: \(Fmt.modified($0))") }
                         ?? L("No snapshots yet", "Chưa chụp lần nào"))
                }
            }
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)
            .monospacedDigit()

            Divider()

            VStack(spacing: 6) {
                if growth.isCapturing {
                    Button {
                        growth.cancelCapture()
                    } label: {
                        Label(growth.isCancelling ? L("Stopping…", "Đang dừng…") : L("Stop Analysis", "Dừng phân tích"), systemImage: "stop.circle")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .disabled(growth.isCancelling)
                } else {
                    Button {
                        growth.capture()
                    } label: {
                        Label(L("Analyze Now", "Phân tích ngay"), systemImage: "camera.metering.center.weighted")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                Button {
                    AppActivation.showMainWindow(openWindow)
                } label: {
                    Label(L("Open Yeet", "Mở Yeet"), systemImage: "macwindow")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                Button {
                    NSApp.terminate(nil)
                } label: {
                    Label(L("Quit Yeet", "Thoát Yeet"), systemImage: "power")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .keyboardShortcut("q")
            }
            .buttonStyle(.borderless)
            .font(.system(size: 13))
        }
        .padding(14)
        .frame(width: 300)
        .id(language)
    }
}

/// Dock icon / window handling for background mode.
enum AppActivation {
    /// Brings the main window back (and the Dock icon).
    @MainActor
    static func showMainWindow(_ openWindow: OpenWindowAction) {
        NSApp.setActivationPolicy(.regular)
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }

    /// After the last regular window closes in background mode, drop the Dock icon.
    @MainActor
    static func windowWillClose(_ closing: NSWindow) {
        guard BackgroundMode.isOn else { return }
        // Minimized windows count too: in .accessory mode their Dock tile would vanish.
        let others = NSApp.windows.filter {
            $0 !== closing && ($0.isVisible || $0.isMiniaturized) && $0.canBecomeMain && !($0 is NSPanel)
        }
        if others.isEmpty { NSApp.setActivationPolicy(.accessory) }
    }

    /// A regular window became key while the Dock icon was hidden: show the Dock icon again.
    @MainActor
    static func windowDidBecomeKey(_ window: NSWindow) {
        guard NSApp.activationPolicy() == .accessory, window.canBecomeMain, !(window is NSPanel) else { return }
        NSApp.setActivationPolicy(.regular)
    }
}


/// "Activity" block of the menu bar panel: the top 3 apps by CPU, flagged when over a limit.
@MainActor
private struct MenuBarActivity: View {
    let openActivity: () -> Void
    private var store: ActivityStore { .shared }

    var body: some View {
        let top = Array(store.groups.sorted { $0.cpu > $1.cpu }.prefix(3))
        let hot = top.first { !store.ignored.contains($0.id) && (store.isCPUHot($0) || store.isMemoryHot($0)) }

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L("ACTIVITY", "HOẠT ĐỘNG"))
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(.secondary)
                Spacer()
                if store.lastSample != nil {
                    Text(L("CPU \(Int(store.cpuTotal.rounded()))% · Memory \(memoryPercent)%",
                           "CPU \(Int(store.cpuTotal.rounded()))% · Bộ nhớ \(memoryPercent)%"))
                        .font(.system(size: 11.5))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            if top.isEmpty {
                Text(store.alertsOn ? L("Measuring…", "Đang đo…") : L("Turn on alerts in Activity to keep an eye on your apps.",
                                                                       "Bật cảnh báo trong Hoạt động để theo dõi app của bạn."))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(top) { g in
                let over = !store.ignored.contains(g.id) && (store.isCPUHot(g) || store.isMemoryHot(g))
                HStack(spacing: 9) {
                    if let pid = g.appPID, let img = NSRunningApplication(processIdentifier: pid)?.icon {
                        Image(nsImage: img).resizable().frame(width: 22, height: 22)
                    } else {
                        Image(systemName: "terminal").frame(width: 22, height: 22)
                    }
                    Text(g.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    Spacer()
                    if over {
                        Circle().fill(Color(hex: 0xFF5A5A)).frame(width: 7, height: 7)
                            .accessibilityLabel(L("Over the alert limit", "Vượt ngưỡng cảnh báo"))
                    }
                    Text("\(Int(g.cpu.rounded()))%")
                        .font(.system(size: 13, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(over ? DS.warning : Color.primary)
                }
            }
            if let hot, let label = store.hotLabel(hot) {
                Text("\(hot.name): \(label)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color(hex: 0xFFD3B8))
            }
            Button(L("Open Activity…", "Mở Hoạt động…"), action: openActivity)
                .buttonStyle(.borderless)
                .font(.system(size: 12.5, weight: .semibold))
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
        .onAppear { if store.lastSample == nil { store.sample() } }
    }

    private var memoryPercent: Int {
        store.memTotal > 0 ? Int((Double(store.memUsed) / Double(store.memTotal) * 100).rounded()) : 0
    }
}

/// Menu bar icon; gains a red dot while an app is over an alert limit.
struct MenuBarLabel: View {
    private var store: ActivityStore { .shared }

    var body: some View {
        if store.anyHot {
            Image(nsImage: Self.hotImage)
        } else {
            Image(systemName: "arrow.up.right.circle")
        }
    }

    /// Drawn at display time so the glyph follows the menu bar's light/dark appearance.
    private static let hotImage: NSImage = {
        let size = NSSize(width: 18, height: 16)
        let image = NSImage(size: size, flipped: false) { rect in
            let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
                .applying(NSImage.SymbolConfiguration(paletteColors: [NSColor.labelColor]))
            if let symbol = NSImage(systemSymbolName: "arrow.up.right.circle", accessibilityDescription: nil)?
                .withSymbolConfiguration(config) {
                let s = symbol.size
                symbol.draw(in: NSRect(x: 0, y: (rect.height - s.height) / 2, width: s.width, height: s.height))
            }
            NSColor.systemRed.setFill()
            NSBezierPath(ovalIn: NSRect(x: rect.width - 7, y: rect.height - 7, width: 6, height: 6)).fill()
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = "Yeet: an app is using a lot of resources"
        return image
    }()
}
