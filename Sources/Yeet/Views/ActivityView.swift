import AppKit
import SwiftUI

/// "Activity": CPU and memory of your own apps and tools (helpers folded into their app),
/// refreshed every 2 s, with alerts when one keeps hogging the Mac.
@MainActor
struct ActivityView: View {
    @Environment(AppModel.self) private var model
    @State private var expanded: Set<String> = []
    private var store: ActivityStore { .shared }

    var body: some View {
        VStack(spacing: 0) {
            ModuleHeader(Module.activity.title,
                         subtitle: L("Your apps and tools, updated every 2 seconds. System processes are left to macOS.",
                                     "App và tool của bạn, cập nhật mỗi 2 giây. Tiến trình hệ thống để macOS lo.")) {
                HStack(spacing: 10) {
                    SegmentedPill(selection: Binding(get: { store.sort }, set: { store.sort = $0 }),
                                  options: ActivitySort.allCases.map { (value: $0, label: $0.title) })
                        .fixedSize()
                    Button {
                        ActivityStore.openActivityMonitor()
                    } label: {
                        Label(L("Activity Monitor", "Activity Monitor"), systemImage: "arrow.up.forward.app")
                    }
                    .buttonStyle(OutlineButtonStyle(height: 32, fontSize: 13, horizontalPadding: 12))
                    .fixedSize()
                }
            }

            VStack(spacing: 14) {
                HStack(alignment: .top, spacing: 14) {
                    meterCard(title: "CPU", value: "\(Int(store.cpuTotal.rounded()))%",
                              note: L("whole Mac · your apps \(Int(store.userCPU.rounded()))% of one core",
                                      "toàn máy · app của bạn \(Int(store.userCPU.rounded()))% một nhân"),
                              fraction: store.cpuTotal / 100, colors: [Color(hex: 0x62CCF7), Color(hex: 0x2585D1)])
                    meterCard(title: L("Memory", "Bộ nhớ"), value: Fmt.size(Int64(store.memUsed)),
                              note: L("used of \(Fmt.capacity(Int64(store.memTotal)))", "đã dùng / \(Fmt.capacity(Int64(store.memTotal)))"),
                              fraction: store.memTotal > 0 ? Double(store.memUsed) / Double(store.memTotal) : 0,
                              colors: [Color(hex: 0xD08CFF), Color(hex: 0x8E4FE0)])
                    alertCard
                }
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

    // MARK: Cards

    private func meterCard(title: String, value: String, note: String, fraction: Double, colors: [Color]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 12.5)).foregroundStyle(DS.text2)
            Text(value).font(.system(size: 26, weight: .bold)).monospacedDigit().foregroundStyle(DS.text)
            GeometryReader { g in
                Capsule()
                    .fill(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
                    .frame(width: g.size.width * CGFloat(min(1, max(0, fraction))))
                    .animation(.easeOut(duration: 0.4), value: fraction)
            }
            .frame(height: 6)
            .background(Capsule().fill(Color.white.opacity(0.12)))
            Text(note).font(.system(size: 11.5)).foregroundStyle(DS.text3).lineLimit(1)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var alertCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L("Alerts", "Cảnh báo")).font(.system(size: 12.5)).foregroundStyle(DS.text2)
                Spacer()
                Chip(text: store.alertsOn ? L("On", "Bật") : L("Off", "Tắt"), tint: store.alertsOn ? DS.success : .white)
            }
            Text(store.alertsOn
                 ? L("Notifies you when an app stays above \(Int(store.cpuThreshold))% CPU for \(store.cpuMinutes) min, or uses over \(Int(store.memoryGB)) GB of memory.",
                     "Báo khi một app dùng trên \(Int(store.cpuThreshold))% CPU liên tục \(store.cpuMinutes) phút, hoặc dùng quá \(Int(store.memoryGB)) GB bộ nhớ.")
                 : L("Turn alerts on below to be notified when an app hogs your Mac, even when this window is closed.",
                     "Bật cảnh báo ở thanh dưới để được báo khi một app ngốn tài nguyên, kể cả khi đã đóng cửa sổ này."))
                .font(.system(size: 12))
                .foregroundStyle(DS.text)
                .fixedSize(horizontal: false, vertical: true)
            if !store.ignored.isEmpty {
                Text(L("Silenced: \(store.ignored.count)", "Đã tắt báo: \(store.ignored.count)"))
                    .font(.system(size: 11.5)).foregroundStyle(DS.text3)
            }
        }
        .padding(16)
        .frame(width: 300, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .card()
    }

    // MARK: Table

    private var table: some View {
        let rows = Array(store.sorted.prefix(60))
        let peakCPU = max(100, rows.map(\.cpu).max() ?? 100)
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                OverlineText(L("APP OR TOOL", "APP HOẶC TOOL")).frame(maxWidth: .infinity, alignment: .leading)
                OverlineText("CPU").frame(width: 190, alignment: .leading)
                OverlineText(L("MEMORY", "BỘ NHỚ")).frame(width: 90, alignment: .trailing)
                Color.clear.frame(width: 70)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .overlay(alignment: .bottom) { Rectangle().fill(DS.divider).frame(height: 1) }

            if store.lastSample == nil {
                ModuleEmptyState(symbol: "gauge.with.dots.needle.67percent", title: L("Measuring…", "Đang đo…"), busy: true)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(rows) { g in
                            row(g, peakCPU: peakCPU)
                            if expanded.contains(g.id) {
                                ForEach(g.processes.prefix(20)) { p in processRow(p) }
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
        let hot = g.cpu >= store.cpuThreshold || Double(g.memory) >= store.memoryGB * 1_000_000_000
        let silenced = store.ignored.contains(g.id)
        return HStack(spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(DS.text3)
                    .rotationEffect(.degrees(expanded.contains(g.id) ? 90 : 0))
                    .opacity(g.processes.count > 1 ? 1 : 0)
                    .frame(width: 12)
                icon(g)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(g.name).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(DS.text).lineLimit(1)
                        if silenced { Image(systemName: "bell.slash.fill").font(.system(size: 10)).foregroundStyle(DS.text3) }
                    }
                    Text(g.processes.count == 1 ? L("1 process", "1 tiến trình") : L("\(g.processes.count) processes", "\(g.processes.count) tiến trình"))
                        .font(.system(size: 11.5)).foregroundStyle(DS.text3)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 8) {
                GeometryReader { geo in
                    Capsule()
                        .fill(hot ? AnyShapeStyle(LinearGradient(colors: [Color(hex: 0xFFC2A0), Color(hex: 0xFF6B6B)], startPoint: .leading, endPoint: .trailing))
                                  : AnyShapeStyle(LinearGradient(colors: [Color(hex: 0x62CCF7), Color(hex: 0x2585D1)], startPoint: .leading, endPoint: .trailing)))
                        .frame(width: max(3, geo.size.width * CGFloat(min(1, g.cpu / peakCPU))))
                }
                .frame(width: 120, height: 7)
                .background(Capsule().fill(Color.white.opacity(0.1)))
                Text("\(g.cpu < 10 ? String(format: "%.1f", g.cpu) : String(Int(g.cpu.rounded())))%")
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(hot ? DS.warning : DS.text)
                    .frame(width: 56, alignment: .trailing)
            }
            .frame(width: 190, alignment: .leading)

            Text(Fmt.size(Int64(g.memory)))
                .font(.system(size: 13, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(DS.text)
                .frame(width: 90, alignment: .trailing)

            Group {
                if g.isApp {
                    Button(L("Quit", "Thoát")) {
                        if !store.quit(g) {
                            model.showToast(L("\(g.name) didn’t quit. Try from its menu or Activity Monitor.",
                                              "\(g.name) chưa thoát. Hãy thoát từ menu của app hoặc Activity Monitor."))
                        }
                    }
                    .buttonStyle(OutlineButtonStyle(height: 26, fontSize: 12, horizontalPadding: 10))
                } else {
                    Color.clear
                }
            }
            .frame(width: 70, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .onTapGesture {
            guard g.processes.count > 1 else { return }
            if expanded.contains(g.id) { expanded.remove(g.id) } else { expanded.insert(g.id) }
        }
        .contextMenu {
            if silenced {
                Button(L("Alert Me About \(g.name) Again", "Báo lại cho \(g.name)")) { store.ignored.remove(g.id) }
            } else {
                Button(L("Don’t Alert About \(g.name)", "Không báo cho \(g.name)")) { store.ignored.insert(g.id) }
            }
            if g.isApp {
                Button(L("Quit \(g.name)", "Thoát \(g.name)")) { _ = store.quit(g) }
            }
            Button(L("Open Activity Monitor", "Mở Activity Monitor")) { ActivityStore.openActivityMonitor() }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(DS.rowDivider).frame(height: 1) }
    }

    private func processRow(_ p: ActivityProcess) -> some View {
        HStack(spacing: 12) {
            Text("\(p.name)  ·  PID \(p.pid)")
                .font(DS.mono(11.5))
                .foregroundStyle(DS.text2)
                .lineLimit(1)
                .padding(.leading, 62)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(String(format: "%.1f%%", p.cpu))
                .font(.system(size: 12)).monospacedDigit().foregroundStyle(DS.text2)
                .frame(width: 190, alignment: .trailing)
            Text(Fmt.size(Int64(p.memory)))
                .font(.system(size: 12)).monospacedDigit().foregroundStyle(DS.text2)
                .frame(width: 90, alignment: .trailing)
            Color.clear.frame(width: 70)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .background(Color.black.opacity(0.12))
    }

    @ViewBuilder
    private func icon(_ g: ActivityGroup) -> some View {
        if let pid = g.appPID, let img = NSRunningApplication(processIdentifier: pid)?.icon {
            Image(nsImage: img).resizable().interpolation(.high).frame(width: 28, height: 28)
        } else {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.white.opacity(0.12))
                .frame(width: 28, height: 28)
                .overlay(Image(systemName: g.id == "webkit" ? "globe" : "terminal.fill")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(DS.text2))
        }
    }
}

/// Alert switches: on/off, CPU threshold and duration, memory limit.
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
            Group {
                picker(L("CPU above", "CPU trên"), selection: Binding(get: { store.cpuThreshold }, set: { store.cpuThreshold = $0 }),
                       options: ActivityStore.cpuOptions) { "\(Int($0))%" }
                picker(L("for", "trong"), selection: Binding(get: { store.cpuMinutes }, set: { store.cpuMinutes = $0 }),
                       options: ActivityStore.minuteOptions) { L("\($0) min", "\($0) phút") }
                picker(L("or memory above", "hoặc bộ nhớ trên"), selection: Binding(get: { store.memoryGB }, set: { store.memoryGB = $0 }),
                       options: ActivityStore.memoryOptions) { "\(Int($0)) GB" }
            }
            .disabled(!store.alertsOn)
            .opacity(store.alertsOn ? 1 : 0.5)
        }
    }

    private func picker<T: Hashable>(_ label: String, selection: Binding<T>, options: [T],
                                     title: @escaping (T) -> String) -> some View {
        HStack(spacing: 6) {
            Text(label).font(.system(size: 12.5)).foregroundStyle(DS.text2)
            Picker(label, selection: selection) {
                ForEach(options, id: \.self) { Text(title($0)).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
        }
    }
}
