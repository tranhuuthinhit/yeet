import AppKit
import SwiftUI

/// "Activity" (design: Yeet canvas › 2.3 · Activity): CPU and memory of your own apps and tools,
/// helpers folded into their app, refreshed every 2 s, with alerts when one keeps hogging the Mac.
@MainActor
struct ActivityView: View {
    @Environment(AppModel.self) private var model
    @State private var expanded: Set<String> = []
    @State private var showAll: Set<String> = []
    @State private var hovered: String? = nil
    private var store: ActivityStore { .shared }

    private let cpuWidth: CGFloat = 210
    private let memWidth: CGFloat = 110
    private let actionWidth: CGFloat = 150

    var body: some View {
        VStack(spacing: 0) {
            ModuleHeader(Module.activity.title,
                         subtitle: L("Your apps and tools, updated every 2 seconds",
                                     "App và tool của bạn, cập nhật mỗi 2 giây")) {
                HStack(spacing: 10) {
                    SegmentedPill(selection: Binding(get: { store.sort }, set: { store.sort = $0 }),
                                  options: ActivitySort.allCases.map { (value: $0, label: $0.title) })
                        .fixedSize()
                    Button {
                        ActivityStore.openActivityMonitor()
                    } label: {
                        HStack(spacing: 6) {
                            Text("Activity Monitor")
                            Image(systemName: "arrow.up.right").font(.system(size: 11, weight: .bold))
                        }
                    }
                    .buttonStyle(OutlineButtonStyle(height: 32, fontSize: 13, horizontalPadding: 14))
                    .fixedSize()
                }
            }

            VStack(spacing: 14) {
                HStack(alignment: .top, spacing: 14) {
                    cpuCard
                    memoryCard
                    alertCard.frame(width: 320)
                }
                .fixedSize(horizontal: false, vertical: true)
                table
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            AlertSettingsBar()
        }
        .onAppear { store.screenAppeared() }
        .onDisappear { store.screenDisappeared() }
    }

    // MARK: - Cards

    private var cpuCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("CPU").font(.system(size: 12.5)).foregroundStyle(DS.text2)
                Spacer()
                Text(L("last 60 s", "60 giây qua")).font(.system(size: 11.5)).foregroundStyle(DS.text3)
            }
            HStack(alignment: .bottom, spacing: 12) {
                Text(store.lastSample == nil ? "—" : "\(Int(store.cpuTotal.rounded()))%")
                    .font(.system(size: 30, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(store.lastSample == nil ? DS.text3 : DS.text)
                Sparkline(values: store.cpuHistory)
                    .frame(height: 40)
                    .accessibilityLabel(L("CPU over the last 60 seconds", "CPU trong 60 giây qua"))
            }
            Meter(fraction: store.cpuTotal / 100, colors: [Color(hex: 0x62CCF7), Color(hex: 0x2585D1)])
            Text(store.lastSample == nil
                 ? L("First reading in 2 seconds", "Lần đo đầu sau 2 giây")
                 : L("whole Mac · your apps \(Int(store.userCPU.rounded()))% of one core",
                     "toàn máy · app của bạn \(Int(store.userCPU.rounded()))% một nhân"))
                .font(.system(size: 11.5)).foregroundStyle(DS.text3).lineLimit(1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card()
    }

    private var memoryCard: some View {
        let appsMemory = store.groups.reduce(UInt64(0)) { $0 + $1.memory }
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L("Memory", "Bộ nhớ")).font(.system(size: 12.5)).foregroundStyle(DS.text2)
                Spacer()
                Chip(text: store.pressureLabel,
                     tint: store.pressure >= 4 ? Color(hex: 0xFFB8B8) : (store.pressure >= 2 ? DS.warning : DS.success))
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(Fmt.size(Int64(store.memUsed)))
                    .font(.system(size: 30, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(DS.text)
                Text(L("used of \(Fmt.capacity(Int64(store.memTotal)))", "đã dùng / \(Fmt.capacity(Int64(store.memTotal)))"))
                    .font(.system(size: 13)).foregroundStyle(DS.text2)
            }
            Meter(fraction: store.memTotal > 0 ? Double(store.memUsed) / Double(store.memTotal) : 0,
                  colors: [Color(hex: 0xD08CFF), Color(hex: 0x8E4FE0)])
            Text(L("your apps \(Fmt.size(Int64(appsMemory))) incl. shared memory",
                   "app của bạn \(Fmt.size(Int64(appsMemory))) kể cả bộ nhớ dùng chung"))
                .font(.system(size: 11.5)).foregroundStyle(DS.text3).lineLimit(1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card()
    }

    private var alertCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "bell").font(.system(size: 13, weight: .semibold))
                Text(L("Alerts", "Cảnh báo")).font(.system(size: 12.5)).foregroundStyle(DS.text2)
                Spacer()
                Chip(text: store.alertsOn ? L("On", "Bật") : L("Off", "Tắt"), tint: store.alertsOn ? DS.success : .white)
            }
            if store.alertsOn {
                (Text(L("Yeet notifies you when an app stays above ", "Yeet báo khi một app dùng trên "))
                 + Text(L("\(Int(store.cpuThreshold))% CPU for \(store.cpuMinutes) min", "\(Int(store.cpuThreshold))% CPU liên tục \(store.cpuMinutes) phút")).bold()
                 + Text(L(", or uses more than ", ", hoặc dùng quá "))
                 + Text("\(Int(store.memoryGB)) GB").bold()
                 + Text(L(" of memory.", " bộ nhớ.")))
                    .font(.system(size: 12.5))
                    .foregroundStyle(DS.text)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(L("Turn alerts on in the bar below to hear about apps that hog your Mac, even when this window is closed.",
                       "Bật cảnh báo ở thanh dưới để được báo khi một app ngốn tài nguyên, kể cả khi đã đóng cửa sổ này."))
                    .font(.system(size: 12.5))
                    .foregroundStyle(DS.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !store.ignored.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "bell.slash").font(.system(size: 11))
                    Text(L("Silenced: ", "Đã tắt báo: ") + store.silencedNames.joined(separator: ", "))
                        .lineLimit(1)
                }
                .font(.system(size: 11.5))
                .foregroundStyle(DS.text3)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card()
    }

    // MARK: - Table

    private var table: some View {
        let rows = Array(store.sorted.prefix(80))
        let peakCPU = max(200, rows.map(\.cpu).max() ?? 200)
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                OverlineText(L("APP OR TOOL", "APP HOẶC TOOL")).frame(maxWidth: .infinity, alignment: .leading)
                OverlineText(store.sort == .cpu ? "CPU ↓" : "CPU").frame(width: cpuWidth, alignment: .leading)
                OverlineText(store.sort == .memory ? L("MEMORY ↓", "BỘ NHỚ ↓") : L("MEMORY", "BỘ NHỚ"))
                    .frame(width: memWidth, alignment: .trailing)
                Color.clear.frame(width: actionWidth, height: 1)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .overlay(alignment: .bottom) { Rectangle().fill(DS.divider).frame(height: 1) }

            if store.lastSample == nil {
                VStack(spacing: 12) {
                    ProgressView().controlSize(.regular)
                    Text(L("Measuring…", "Đang đo…")).font(.system(size: 15, weight: .semibold)).foregroundStyle(DS.text)
                    Text(L("Yeet compares two readings a moment apart to work out how much CPU each app uses. Only your own apps and tools are shown; system processes are left to the system.",
                           "Yeet so sánh hai lần đo cách nhau vài giây để tính CPU của từng app. Chỉ hiện app và tool của bạn; tiến trình hệ thống để hệ thống lo."))
                        .font(.system(size: 13))
                        .foregroundStyle(DS.text2)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 440)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(rows) { g in
                            row(g, peakCPU: peakCPU)
                            if expanded.contains(g.id) {
                                processes(g)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxHeight: .infinity)
        .card()
    }

    private func row(_ g: ActivityGroup, peakCPU: Double) -> some View {
        let cpuHot = store.isCPUHot(g)
        let memHot = store.isMemoryHot(g)
        let silenced = store.ignored.contains(g.id)
        let isHovered = hovered == g.id
        let canExpand = g.processes.count > 1

        return HStack(spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(DS.text3)
                    .rotationEffect(.degrees(expanded.contains(g.id) ? 90 : 0))
                    .opacity(canExpand ? 1 : 0)
                    .frame(width: 12)
                icon(g)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(g.name).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(DS.text).lineLimit(1)
                        if silenced {
                            Image(systemName: "bell.slash").font(.system(size: 11)).foregroundStyle(DS.text3)
                                .accessibilityLabel(L("Alerts silenced", "Đã tắt báo"))
                        }
                        if let tag = store.hotLabel(g) {
                            Text(tag)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color(hex: 0xFFD3B8))
                                .padding(.horizontal, 8)
                                .frame(height: 18)
                                .background(Capsule().fill(Color(hex: 0xFF9A6A).opacity(0.22)))
                        }
                    }
                    Text(subtitle(g)).font(.system(size: 11.5)).foregroundStyle(DS.text3).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 8) {
                Meter(fraction: g.cpu / peakCPU,
                      colors: cpuHot ? [Color(hex: 0xFFC2A0), Color(hex: 0xFF6B6B)] : [Color(hex: 0x62CCF7), Color(hex: 0x2585D1)],
                      height: 7)
                    .frame(width: 130)
                Text(percent(g.cpu))
                    .font(.system(size: 13, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(cpuHot ? DS.warning : DS.text)
                    .frame(width: 60, alignment: .trailing)
            }
            .frame(width: cpuWidth, alignment: .leading)

            Text(Fmt.size(Int64(g.memory)))
                .font(.system(size: 13, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(memHot ? DS.warning : DS.text)
                .frame(width: memWidth, alignment: .trailing)

            HStack(spacing: 6) {
                if isHovered {
                    roundButton(silenced ? "bell" : "bell.slash",
                                label: silenced ? L("Alert me about \(g.name) again", "Báo lại cho \(g.name)")
                                                : L("Don’t alert about \(g.name)", "Không báo cho \(g.name)")) {
                        if silenced { store.ignored.remove(g.id) } else { store.ignored.insert(g.id) }
                    }
                    roundButton("arrow.up.right", label: L("Open in Activity Monitor", "Mở trong Activity Monitor")) {
                        ActivityStore.openActivityMonitor()
                    }
                }
                if g.isApp {
                    Button(L("Quit", "Thoát")) { quit(g) }
                        .buttonStyle(OutlineButtonStyle(height: 26, fontSize: 12, horizontalPadding: 12))
                }
            }
            .frame(width: actionWidth, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(rowBackground(hot: cpuHot || memHot, hovered: isHovered))
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { hovered = g.id } else if hovered == g.id { hovered = nil }
        }
        .onTapGesture {
            guard canExpand else { return }
            withAnimation(.easeInOut(duration: 0.15)) {
                if expanded.contains(g.id) { expanded.remove(g.id) } else { expanded.insert(g.id) }
            }
        }
        .contextMenu {
            if g.isApp {
                Button(L("Quit \(g.name)", "Thoát \(g.name)")) { quit(g) }
            }
            if silenced {
                Button(L("Alert Me About \(g.name) Again", "Báo lại cho \(g.name)")) { store.ignored.remove(g.id) }
            } else {
                Button(L("Don’t Alert About \(g.name)", "Không báo cho \(g.name)")) { store.ignored.insert(g.id) }
            }
            Divider()
            Button(L("Open in Activity Monitor", "Mở trong Activity Monitor")) { ActivityStore.openActivityMonitor() }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(DS.rowDivider).frame(height: 1) }
    }

    @ViewBuilder
    private func rowBackground(hot: Bool, hovered: Bool) -> some View {
        if hovered {
            Color.white.opacity(0.08)
        } else if hot {
            LinearGradient(colors: [Color(hex: 0xFF7A59).opacity(0.14), Color(hex: 0xFF7A59).opacity(0.02)],
                           startPoint: .leading, endPoint: .trailing)
        } else {
            Color.clear
        }
    }

    private func processes(_ g: ActivityGroup) -> some View {
        let all = showAll.contains(g.id)
        let list = all ? g.processes : Array(g.processes.prefix(5))
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(list) { p in
                HStack(spacing: 12) {
                    Text("\(p.name) · PID \(p.pid)")
                        .font(DS.mono(11.5))
                        .foregroundStyle(DS.text2)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.leading, 60)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(percent(p.cpu))
                        .font(.system(size: 12)).monospacedDigit().foregroundStyle(DS.text2)
                        .frame(width: cpuWidth, alignment: .trailing)
                    Text(Fmt.size(Int64(p.memory)))
                        .font(.system(size: 12)).monospacedDigit().foregroundStyle(DS.text2)
                        .frame(width: memWidth, alignment: .trailing)
                    Color.clear.frame(width: actionWidth, height: 1)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
            }
            if g.processes.count > 5 {
                Button(all ? L("Show fewer", "Thu gọn") : L("Show all \(g.processes.count) processes", "Xem cả \(g.processes.count) tiến trình")) {
                    if all { showAll.remove(g.id) } else { showAll.insert(g.id) }
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(DS.text)
                .padding(.leading, 76)
                .padding(.vertical, 6)
            }
        }
        .padding(.vertical, 4)
        .background(Color.black.opacity(0.2))
    }

    // MARK: - Pieces

    private func subtitle(_ g: ActivityGroup) -> String {
        let n = g.processes.count
        let count = n == 1 ? L("1 process", "1 tiến trình") : L("\(n) processes", "\(n) tiến trình")
        return g.isApp || g.id == "webkit" ? count : L("Command-line tool · ", "Tool dòng lệnh · ") + count
    }

    private func percent(_ v: Double) -> String {
        v < 10 ? String(format: "%.1f%%", v) : "\(Int(v.rounded()))%"
    }

    private func quit(_ g: ActivityGroup) {
        if !store.quit(g) {
            model.showToast(L("\(g.name) didn’t quit. Try from its menu or Activity Monitor.",
                              "\(g.name) chưa thoát. Hãy thoát từ menu của app hoặc Activity Monitor."))
        }
    }

    private func roundButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(DS.text)
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color.white.opacity(0.1)))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    @ViewBuilder
    private func icon(_ g: ActivityGroup) -> some View {
        if let pid = g.appPID, let img = NSRunningApplication(processIdentifier: pid)?.icon {
            Image(nsImage: img).resizable().interpolation(.high).frame(width: 28, height: 28)
        } else {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(0.14))
                .frame(width: 28, height: 28)
                .overlay(Group {
                    if g.id == "webkit" {
                        Image(systemName: "globe").font(.system(size: 13, weight: .semibold))
                    } else {
                        Text(">_").font(DS.mono(11)).fontWeight(.semibold)
                    }
                }.foregroundStyle(DS.text))
        }
    }
}

// MARK: - Small views

/// Thin rounded progress bar with a gradient fill.
struct Meter: View {
    let fraction: Double
    let colors: [Color]
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { g in
            Capsule()
                .fill(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
                .frame(width: max(height / 2, g.size.width * CGFloat(min(1, max(0, fraction)))))
                .animation(.easeOut(duration: 0.4), value: fraction)
        }
        .frame(height: height)
        .background(Capsule().fill(Color.white.opacity(0.12)))
    }
}

/// Line + soft fill for the last minute of CPU.
struct Sparkline: View {
    let values: [Double]

    var body: some View {
        GeometryReader { g in
            let pts = points(in: g.size)
            ZStack {
                if pts.count > 1 {
                    Path { p in
                        p.move(to: CGPoint(x: pts[0].x, y: g.size.height))
                        pts.forEach { p.addLine(to: $0) }
                        p.addLine(to: CGPoint(x: pts[pts.count - 1].x, y: g.size.height))
                        p.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [Color(hex: 0x7FD3FF).opacity(0.45), Color(hex: 0x7FD3FF).opacity(0)],
                                         startPoint: .top, endPoint: .bottom))
                    Path { p in
                        p.move(to: pts[0])
                        pts.dropFirst().forEach { p.addLine(to: $0) }
                    }
                    .stroke(Color(hex: 0x7FD3FF), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
            }
        }
    }

    private func points(in size: CGSize) -> [CGPoint] {
        guard values.count > 1 else { return [] }
        let step = size.width / CGFloat(values.count - 1)
        return values.enumerated().map { i, v in
            CGPoint(x: CGFloat(i) * step, y: size.height - 2 - CGFloat(min(100, max(0, v)) / 100) * (size.height - 4))
        }
    }
}

/// Bottom bar: alert switch and inline rule menus.
@MainActor
private struct AlertSettingsBar: View {
    private var store: ActivityStore { .shared }

    var body: some View {
        ActionBar {
            Toggle(isOn: Binding(get: { store.alertsOn }, set: { on in
                store.alertsOn = on
                if on { GrowthStore.requestNotificationPermission { _ in } }
            })) {
                Text(L("Alert me when an app hogs my Mac", "Báo khi một app ngốn tài nguyên"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(DS.text)
            }
            .toggleStyle(.switch)
            .fixedSize()
        } actions: {
            HStack(spacing: 8) {
                Text(L("CPU above", "CPU trên"))
                menu(selection: Binding(get: { store.cpuThreshold }, set: { store.cpuThreshold = $0 }),
                     options: ActivityStore.cpuOptions) { "\(Int($0))%" }
                Text(L("for", "trong"))
                menu(selection: Binding(get: { store.cpuMinutes }, set: { store.cpuMinutes = $0 }),
                     options: ActivityStore.minuteOptions) { L("\($0) min", "\($0) phút") }
                Text(L("· or memory above", "· hoặc bộ nhớ trên"))
                menu(selection: Binding(get: { store.memoryGB }, set: { store.memoryGB = $0 }),
                     options: ActivityStore.memoryOptions) { "\(Int($0)) GB" }
            }
            .font(.system(size: 12.5))
            .foregroundStyle(DS.text2)
            .disabled(!store.alertsOn)
            .opacity(store.alertsOn ? 1 : 0.45)
        }
    }

    private func menu<T: Hashable>(selection: Binding<T>, options: [T], title: @escaping (T) -> String) -> some View {
        Menu {
            ForEach(options, id: \.self) { o in
                Button { selection.wrappedValue = o } label: {
                    if o == selection.wrappedValue { Label(title(o), systemImage: "checkmark") } else { Text(title(o)) }
                }
            }
        } label: {
            Text(title(selection.wrappedValue) + " ▾")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(DS.text)
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(DS.inputBg))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}
