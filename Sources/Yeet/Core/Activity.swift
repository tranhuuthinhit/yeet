import AppKit
import Darwin
import Foundation
import Observation
import UserNotifications

// MARK: - Model

/// One process of the current user, with its CPU and memory over the last sample interval.
struct ActivityProcess: Identifiable, Hashable {
    let pid: pid_t
    let name: String
    /// Percent of one core (can exceed 100 on several cores, like Activity Monitor).
    let cpu: Double
    /// Resident memory in bytes.
    let memory: UInt64
    var id: pid_t { pid }
}

/// An app with all its helper processes (or a standalone tool such as `node`).
struct ActivityGroup: Identifiable, Hashable {
    /// Bundle id for apps, process name for tools.
    let id: String
    let name: String
    /// Main process of the app (nil for tools).
    let appPID: pid_t?
    let cpu: Double
    let memory: UInt64
    let processes: [ActivityProcess]

    var isApp: Bool { appPID != nil }
}

enum ActivitySort: String, CaseIterable, Hashable {
    case cpu, memory

    var title: String {
        switch self {
        case .cpu: return "CPU"
        case .memory: return L("Memory", "Bộ nhớ")
        }
    }
}

// MARK: - Sampler (sandbox-safe)

/// Lists the current user's processes with `sysctl(KERN_PROC_ALL)` and reads each one's CPU time and
/// resident memory with `proc_pidinfo(PROC_PIDTASKINFO)`. Both work inside the App Sandbox for the
/// user's own processes (measured on macOS 15); system and root processes are not visible.
enum ProcessSampler {
    struct Raw {
        let pid: pid_t
        let ppid: pid_t
        let name: String
        let start: UInt64       // start time (µs), to tell a reused pid apart
        let cpuNs: UInt64       // total user + system CPU time
        let memory: UInt64
    }

    private static let timebase: (numer: UInt64, denom: UInt64) = {
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        return (UInt64(max(tb.numer, 1)), UInt64(max(tb.denom, 1)))
    }()

    static func sample() -> [Raw] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0, size > 0 else { return [] }
        let stride = MemoryLayout<kinfo_proc>.stride
        var buf = [kinfo_proc](repeating: kinfo_proc(), count: size / stride + 32)
        size = buf.count * stride
        guard sysctl(&mib, 4, &buf, &size, nil, 0) == 0 else { return [] }

        let uid = getuid()
        var out: [Raw] = []
        out.reserveCapacity(size / stride)
        for k in buf.prefix(size / stride) {
            let pid = k.kp_proc.p_pid
            guard pid > 0, k.kp_eproc.e_ucred.cr_uid == uid else { continue }
            var ti = proc_taskinfo()
            let n = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &ti, Int32(MemoryLayout<proc_taskinfo>.size))
            guard n == Int32(MemoryLayout<proc_taskinfo>.size) else { continue }
            // Task times are Mach absolute-time units (not nanoseconds on Apple silicon).
            let ticks = ti.pti_total_user &+ ti.pti_total_system
            let ns = ticks / timebase.denom * timebase.numer
            let tv = k.kp_proc.p_starttime
            let start = UInt64(max(0, tv.tv_sec)) * 1_000_000 + UInt64(max(0, tv.tv_usec))
            out.append(Raw(pid: pid, ppid: k.kp_eproc.e_ppid, name: name(pid, comm: k.kp_proc.p_comm),
                           start: start, cpuNs: ns, memory: ti.pti_resident_size))
        }
        return out
    }

    /// Short process name from the kernel (`p_comm`, up to 16 characters). Apps get their full
    /// name from NSRunningApplication when grouped, so only tools show this one.
    private static func name(_ pid: pid_t, comm: (CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar,
                                                  CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar, CChar)) -> String {
        var c = comm
        return withUnsafeBytes(of: &c) { raw in
            String(cString: raw.bindMemory(to: CChar.self).baseAddress!)
        }
    }

    /// Whole-machine CPU busy fraction (0…1) between two tick snapshots.
    static func cpuTicks() -> (busy: UInt64, total: UInt64)? {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount) == KERN_SUCCESS,
              let info else { return nil }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info),
                          vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride))
        }
        var busy: UInt64 = 0, total: UInt64 = 0
        for i in 0..<Int(count) {
            let base = Int(CPU_STATE_MAX) * i
            let user = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]))
            let sys = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]))
            let nice = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)]))
            let idle = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]))
            busy += user + sys + nice
            total += user + sys + nice + idle
        }
        return (busy, total)
    }

    /// Used memory like Activity Monitor's "Memory Used" (app + wired + compressed), and the total.
    static func memory() -> (used: UInt64, total: UInt64) {
        var vm = vm_statistics64()
        var n = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &n)
            }
        }
        let total = ProcessInfo.processInfo.physicalMemory
        guard kr == KERN_SUCCESS else { return (0, total) }
        let page = UInt64(vm_kernel_page_size)
        let app = UInt64(vm.internal_page_count) - UInt64(min(vm.purgeable_count, vm.internal_page_count))
        let used = (app + UInt64(vm.wire_count) + UInt64(vm.compressor_page_count)) * page
        return (min(used, total), total)
    }
}

// MARK: - Store + alerts

@Observable
final class ActivityStore {
    static let shared = ActivityStore()

    // Live data
    var groups: [ActivityGroup] = []
    var cpuTotal: Double = 0           // 0…100, whole machine
    var memUsed: UInt64 = 0
    var memTotal: UInt64 = ProcessInfo.processInfo.physicalMemory
    var lastSample: Date? = nil
    var sort: ActivitySort = .cpu
    /// Whole-Mac CPU % for the last ~60 s (one value per sample, newest last).
    var cpuHistory: [Double] = []
    /// 1 normal, 2 elevated, 4 high (the kernel's memory-pressure level).
    var pressure: Int = 1
    /// Some app (not silenced) is over a threshold right now: drives the menu bar dot.
    var anyHot = false

    // Alert settings (persisted)
    var alertsOn: Bool { didSet { save() } }
    /// Percent of one core an app must stay above…
    var cpuThreshold: Double { didSet { save() } }
    /// …for this many minutes.
    var cpuMinutes: Int { didSet { save() } }
    /// Memory (GB) that triggers an alert.
    var memoryGB: Double { didSet { save() } }
    /// Apps / tools the user silenced (group ids).
    var ignored: Set<String> { didSet { save() } }

    static let cpuOptions: [Double] = [50, 80, 100, 150, 200]
    static let minuteOptions: [Int] = [1, 3, 5, 10]
    static let memoryOptions: [Double] = [2, 4, 8, 16]

    @ObservationIgnored private var prev: [pid_t: (start: UInt64, cpuNs: UInt64)] = [:]
    @ObservationIgnored private var prevTime: UInt64 = 0
    @ObservationIgnored private var prevTicks: (busy: UInt64, total: UInt64)? = nil
    @ObservationIgnored private var hotSince: [String: Date] = [:]
    @ObservationIgnored private var memSince: [String: Date] = [:]
    @ObservationIgnored private var lastAlert: [String: Date] = [:]
    @ObservationIgnored private var timer: Timer? = nil
    @ObservationIgnored private var visibleCount = 0

    private init() {
        let d = UserDefaults.standard
        alertsOn = d.object(forKey: "activity.alerts") as? Bool ?? true
        cpuThreshold = d.object(forKey: "activity.cpu") as? Double ?? 80
        cpuMinutes = d.object(forKey: "activity.minutes") as? Int ?? 3
        memoryGB = d.object(forKey: "activity.memoryGB") as? Double ?? 4
        ignored = Set(d.stringArray(forKey: "activity.ignored") ?? [])
    }

    private func save() {
        let d = UserDefaults.standard
        d.set(alertsOn, forKey: "activity.alerts")
        d.set(cpuThreshold, forKey: "activity.cpu")
        d.set(cpuMinutes, forKey: "activity.minutes")
        d.set(memoryGB, forKey: "activity.memoryGB")
        d.set(Array(ignored).sorted(), forKey: "activity.ignored")
        reschedule()
    }

    var sorted: [ActivityGroup] {
        switch sort {
        case .cpu: return groups.sorted { $0.cpu > $1.cpu }
        case .memory: return groups.sorted { $0.memory > $1.memory }
        }
    }

    /// Sum of the user's processes' CPU (percent of one core).
    var userCPU: Double { groups.reduce(0) { $0 + $1.cpu } }

    // MARK: Scheduling

    /// Called at launch: keeps sampling in the background (every 10 s) while alerts are on.
    func start() { reschedule() }

    /// The Activity screen samples every 2 s while it is on screen.
    func screenAppeared() { visibleCount += 1; reschedule(); sample() }
    func screenDisappeared() { visibleCount = max(0, visibleCount - 1); reschedule() }

    private func reschedule() {
        let interval: TimeInterval? = visibleCount > 0 ? 2 : (alertsOn ? 10 : nil)
        if let t = timer, let interval, abs(t.timeInterval - interval) < 0.01 { return }
        timer?.invalidate()
        timer = nil
        guard let interval else { return }
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            DispatchQueue.main.async { self?.sample() }
        }
        t.tolerance = interval * 0.2
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    // MARK: Sampling

    func sample() {
        let raw = ProcessSampler.sample()
        let now = mach_absolute_time()
        let ticks = ProcessSampler.cpuTicks()
        let mem = ProcessSampler.memory()

        // Wall time since the last sample, in ns.
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        let wallNs = prevTime == 0 ? 0 : Double(now - prevTime) * Double(tb.numer) / Double(max(tb.denom, 1))

        var processes: [pid_t: ActivityProcess] = [:]
        var next: [pid_t: (start: UInt64, cpuNs: UInt64)] = [:]
        for r in raw {
            var cpu = 0.0
            if wallNs > 0, let p = prev[r.pid], p.start == r.start, r.cpuNs >= p.cpuNs {
                cpu = Double(r.cpuNs - p.cpuNs) / wallNs * 100
            }
            next[r.pid] = (r.start, r.cpuNs)
            processes[r.pid] = ActivityProcess(pid: r.pid, name: r.name, cpu: cpu, memory: r.memory)
        }
        prev = next
        prevTime = now

        if let t = ticks {
            if let p = prevTicks, t.total > p.total {
                cpuTotal = Double(t.busy - p.busy) / Double(t.total - p.total) * 100
            }
            prevTicks = t
        }
        memUsed = mem.used
        memTotal = mem.total
        pressure = Self.memoryPressure(usedFraction: mem.total > 0 ? Double(mem.used) / Double(mem.total) : 0)

        groups = Self.group(raw: raw, processes: processes)
        let date = Date()
        if wallNs > 0 {
            cpuHistory.append(cpuTotal)
            if let first = lastSample {
                // Keep about a minute of history whatever the sampling interval.
                let interval = max(1, date.timeIntervalSince(first))
                let keep = max(10, Int(60 / interval))
                if cpuHistory.count > keep { cpuHistory.removeFirst(cpuHistory.count - keep) }
            }
            trackHot(now: date)
            checkAlerts()
        }
        lastSample = date
    }

    /// Kernel memory-pressure level; falls back to how full memory is.
    static func memoryPressure(usedFraction: Double) -> Int {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0, level > 0 {
            return Int(level)
        }
        return usedFraction > 0.92 ? 4 : (usedFraction > 0.8 ? 2 : 1)
    }

    var pressureLabel: String {
        switch pressure {
        case 4: return L("High", "Cao")
        case 2: return L("Elevated", "Tăng")
        default: return L("Normal", "Bình thường")
        }
    }

    // MARK: Hot tracking (always on, so the screen can show "Hot for 4 min")

    func isCPUHot(_ g: ActivityGroup) -> Bool { g.cpu >= cpuThreshold }
    func isMemoryHot(_ g: ActivityGroup) -> Bool { Double(g.memory) >= memoryGB * 1_000_000_000 }

    /// "Hot for 4 min" / "Over 4 GB for 2 min", nil when the app is under both limits.
    func hotLabel(_ g: ActivityGroup) -> String? {
        let now = Date()
        if isCPUHot(g), let since = hotSince[g.id] {
            let m = Int(now.timeIntervalSince(since) / 60)
            return m >= 1 ? L("Hot for \(m) min", "Nóng \(m) phút") : L("Hot", "Nóng")
        }
        if isMemoryHot(g), let since = memSince[g.id] {
            let m = Int(now.timeIntervalSince(since) / 60)
            return m >= 1 ? L("Over \(Int(memoryGB)) GB for \(m) min", "Trên \(Int(memoryGB)) GB \(m) phút")
                          : L("Over \(Int(memoryGB)) GB", "Trên \(Int(memoryGB)) GB")
        }
        return nil
    }

    private func trackHot(now: Date) {
        let live = Set(groups.map(\.id))
        hotSince = hotSince.filter { live.contains($0.key) }
        memSince = memSince.filter { live.contains($0.key) }
        var hot = false
        for g in groups {
            if isCPUHot(g) { hotSince[g.id] = hotSince[g.id] ?? now } else { hotSince[g.id] = nil }
            if isMemoryHot(g) { memSince[g.id] = memSince[g.id] ?? now } else { memSince[g.id] = nil }
            if !ignored.contains(g.id) && (isCPUHot(g) || isMemoryHot(g)) { hot = true }
        }
        if hot != anyHot { anyHot = hot }
    }

    /// Display names of the silenced apps (current names when they are running).
    var silencedNames: [String] {
        ignored.map { id in groups.first { $0.id == id }?.name ?? Self.displayName(forGroupID: id) }.sorted()
    }

    static func displayName(forGroupID id: String) -> String {
        if id.hasPrefix("tool.") { return String(id.dropFirst(5)) }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        return id
    }

    /// Folds helper processes into the app that started them (walking up the parent chain).
    static func group(raw: [ProcessSampler.Raw], processes: [pid_t: ActivityProcess]) -> [ActivityGroup] {
        var apps: [pid_t: NSRunningApplication] = [:]
        for a in NSWorkspace.shared.runningApplications {
            apps[a.processIdentifier] = a
        }
        let parent = Dictionary(raw.map { ($0.pid, $0.ppid) }, uniquingKeysWith: { a, _ in a })

        var members: [String: [ActivityProcess]] = [:]
        var meta: [String: (name: String, pid: pid_t?)] = [:]
        for (pid, p) in processes {
            var cur = pid
            var owner: NSRunningApplication? = nil
            for _ in 0..<12 {
                if let a = apps[cur] { owner = a; break }
                guard let up = parent[cur], up > 1 else { break }
                cur = up
            }
            let key: String
            if let a = owner {
                key = a.bundleIdentifier ?? "pid.\(a.processIdentifier)"
                if meta[key] == nil { meta[key] = (a.localizedName ?? p.name, a.processIdentifier) }
            } else if p.name.hasPrefix("com.apple.WebKit") {
                key = "webkit"
                if meta[key] == nil { meta[key] = (L("Web content (Safari & web views)", "Nội dung web (Safari & web view)"), nil) }
            } else {
                key = "tool." + p.name
                if meta[key] == nil { meta[key] = (p.name, nil) }
            }
            members[key, default: []].append(p)
        }
        return members.map { key, list in
            let m = meta[key] ?? (key, nil)
            return ActivityGroup(id: key, name: m.name, appPID: m.pid,
                                 cpu: list.reduce(0) { $0 + $1.cpu },
                                 memory: list.reduce(0) { $0 + $1.memory },
                                 processes: list.sorted { $0.cpu > $1.cpu })
        }
    }

    // MARK: Alerts

    private func checkAlerts() {
        guard alertsOn, GrowthStore.canNotify else { return }
        let now = Date()
        for g in groups where !ignored.contains(g.id) {
            // CPU: above the threshold for N minutes in a row.
            if isCPUHot(g), let since = hotSince[g.id], now.timeIntervalSince(since) >= Double(cpuMinutes) * 60 {
                notify(g, kind: "cpu",
                       title: L("\(g.name) is using a lot of CPU", "\(g.name) đang dùng nhiều CPU"),
                       body: L("\(Int(g.cpu.rounded()))% for over \(cpuMinutes) minutes. Your Mac may run hot and drain the battery.",
                               "\(Int(g.cpu.rounded()))% liên tục hơn \(cpuMinutes) phút. Máy có thể nóng và hao pin."))
            }
            // Memory: above the limit for a minute (ignores short spikes).
            if isMemoryHot(g), let since = memSince[g.id], now.timeIntervalSince(since) >= 60 {
                notify(g, kind: "mem",
                       title: L("\(g.name) is using a lot of memory", "\(g.name) đang dùng nhiều bộ nhớ"),
                       body: L("\(Fmt.size(Int64(g.memory))) of memory. Other apps may slow down.",
                               "Dùng \(Fmt.size(Int64(g.memory))) bộ nhớ. Các app khác có thể chậm đi."))
            }
        }
    }

    @ObservationIgnored private var categories: [String: UNNotificationCategory] = [:]

    /// At most one alert per app and kind every 30 minutes. Apps get a "Quit <name>" button.
    private func notify(_ g: ActivityGroup, kind: String, title: String, body: String) {
        let key = g.id + "#" + kind
        let now = Date()
        if let last = lastAlert[key], now.timeIntervalSince(last) < 30 * 60 { return }
        lastAlert[key] = now

        let categoryID = "yeet.activity." + g.id
        if categories[categoryID] == nil {
            var actions: [UNNotificationAction] = []
            if g.isApp {
                actions.append(UNNotificationAction(identifier: NotificationRouter.quitAction,
                                                    title: L("Quit \(g.name)", "Thoát \(g.name)"), options: []))
            }
            actions.append(UNNotificationAction(identifier: NotificationRouter.openAction,
                                                title: L("Open Yeet", "Mở Yeet"), options: [.foreground]))
            categories[categoryID] = UNNotificationCategory(identifier: categoryID, actions: actions,
                                                            intentIdentifiers: [], options: [])
            UNUserNotificationCenter.current().setNotificationCategories(Set(categories.values))
        }

        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.categoryIdentifier = categoryID
        content.threadIdentifier = "yeet.activity"
        var info: [String: Any] = ["module": Module.activity.rawValue, "group": g.id]
        if let pid = g.appPID { info["pid"] = Int(pid) }
        content.userInfo = info
        let req = UNNotificationRequest(identifier: "yeet.activity.\(key).\(Int(now.timeIntervalSince1970))",
                                        content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    // MARK: Actions

    /// Asks the app to quit normally (it may ask to save documents).
    @discardableResult
    func quit(_ g: ActivityGroup) -> Bool {
        guard let pid = g.appPID, let app = NSRunningApplication(processIdentifier: pid) else { return false }
        return app.terminate()
    }

    @MainActor
    static func openActivityMonitor() {
        let url = URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app")
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}

// MARK: - Notification routing

/// Shows Yeet's alerts even while Yeet is in front, and opens the right screen when one is clicked.
final class NotificationRouter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationRouter()
    static let openModule = Notification.Name("yeet.openModule")
    static let quitAction = "yeet.quit"
    static let openAction = "yeet.open"

    /// Set by the main window: reopens it even after it was closed (menu bar mode).
    @MainActor static var showMainWindow: (() -> Void)?
    /// Screen to show when the main window appears next.
    @MainActor static var pendingModule: String?

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        let module = info["module"] as? String
        let pid = (info["pid"] as? Int).map { pid_t($0) }
        let action = response.actionIdentifier
        Task { @MainActor in
            if action == Self.quitAction {
                if let pid { _ = NSRunningApplication(processIdentifier: pid)?.terminate() }
                return
            }
            Self.pendingModule = module
            if let open = Self.showMainWindow {
                open()
            } else {
                NSApp.setActivationPolicy(.regular)
                NSApp.activate(ignoringOtherApps: true)
            }
            if let module {
                NotificationCenter.default.post(name: Self.openModule, object: module)
            }
        }
        completionHandler()
    }
}
