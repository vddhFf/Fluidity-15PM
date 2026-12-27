import SwiftUI
import UIKit
import Combine

struct ContentView: View {
    private enum Phase: Int {
        case idle = 0
        case kaslr = 1
        case exploit = 2
        case find = 3
        case remote = 4        // applying settings... (1/3)
        case done = 5
        case failed = 6
        case remote2 = 7       // applying settings... (2/3)
        case remote3 = 8       // applying settings... (3/3)
    }

    @AppStorage("animEnabled") private var enabled = true
    @AppStorage("animOpenSpeed") private var openSpeed = 0.70
    @AppStorage("animCloseSpeed") private var closeSpeed = 0.70
    @AppStorage("animSyncHome") private var syncHome = true
    @AppStorage("appWallpaperZoomEnabled") private var wallpaperZoomEnabled = true
    @AppStorage("ios18AppAnimation") private var ios18AppAnimationEnabled = true
    @AppStorage("glassRemoveRingShadow") private var removeGlassRingShadow = true
    @AppStorage("glassRemoveHighlights") private var removeGlassHighlights = true
    @AppStorage("notificationIconFlyInDisabled") private var disableNotificationIconFlyIn = false
    @AppStorage("fullBloodedGlass") private var fullBloodedGlass = false
    @AppStorage("controlCenterAnimations") private var enableControlCenterAnimations = true
    @AppStorage("thermalThrottlingDisabled") private var thermalThrottlingDisabled = true
    @State private var phase: Phase = .idle
    @State private var wallpaperPhase: Phase = .idle
    @State private var glassPhase: Phase = .idle
    @State private var thermalPhase: Phase = .idle
    @State private var thermalStateText =
        ContentView.thermalStateDescription(ProcessInfo.processInfo.thermalState)
    @State private var autoRunsRemaining = 0
    @State private var supported = FluidityIsSupportedDevice()
    @State private var showLog = false

    private var isRunning: Bool {
        phase != .idle && phase != .done && phase != .failed
    }

    private var isWallpaperRunning: Bool {
        wallpaperPhase != .idle && wallpaperPhase != .done && wallpaperPhase != .failed
    }

    private var isGlassRunning: Bool {
        glassPhase != .idle && glassPhase != .done && glassPhase != .failed
    }

    private var isThermalRunning: Bool {
        thermalPhase != .idle && thermalPhase != .done && thermalPhase != .failed
    }

    private var isBusy: Bool {
        isRunning || isWallpaperRunning || isGlassRunning || isThermalRunning
    }

    private var progressTitle: String {
        switch phase {
        case .kaslr:
            return "正在绕过 KASLR…"
        case .exploit:
            return "正在执行漏洞利用…"
        case .find:
            return "正在定位 SpringBoard…"
        case .remote, .remote2:
            return "正在应用动画设置…"
        case .remote3:
            return "正在完成…"
        default:
            return ""
        }
    }

    private var actionButtonTitle: String {
        if isRunning { return progressTitle }
        if phase == .failed { return "重试" }
        if phase == .done { return "再次应用" }
        return "应用到 SpringBoard"
    }

    private var statusText: String {
        switch phase {
        case .idle:
            return "就绪。"
        case .failed:
            return "失败 — 如果重试无效，请重启后再试。"
        case .done:
            return "已应用。可继续修改数值并再次应用，无需重启。"
        default:
            return progressTitle
        }
    }

    private var wallpaperProgressTitle: String {
        switch wallpaperPhase {
        case .kaslr:
            return "正在绕过 KASLR…"
        case .exploit:
            return "正在执行漏洞利用…"
        case .find:
            return "正在查找动画设置…"
        case .remote, .remote2:
            return "正在应用 App 动画…"
        case .remote3:
            return "正在完成…"
        default:
            return ""
        }
    }

    private var wallpaperButtonTitle: String {
        if isWallpaperRunning { return wallpaperProgressTitle }
        if wallpaperPhase == .failed { return "重试" }
        if wallpaperPhase == .done { return "再次应用" }
        return "应用 App 动画"
    }

    private var wallpaperStatusText: String {
        switch wallpaperPhase {
        case .idle:
            return "就绪。"
        case .failed:
            return "失败 — 如果重试无效，请重启后再试。"
        case .done:
            return "已应用。可修改开关后再次应用，无需重启。"
        default:
            return wallpaperProgressTitle
        }
    }

    private var glassProgressTitle: String {
        switch glassPhase {
        case .kaslr:
            return "正在绕过 KASLR…"
        case .exploit:
            return "正在执行漏洞利用…"
        case .find:
            return "正在定位控制中心…"
        case .remote, .remote2:
            return "正在应用控制中心动画…"
        case .remote3:
            return "正在完成…"
        default:
            return ""
        }
    }

    private var glassButtonTitle: String {
        if isGlassRunning { return glassProgressTitle }
        if glassPhase == .failed { return "重试" }
        if glassPhase == .done { return "再次应用" }
        return "应用控制中心动画"
    }

    private var glassStatusText: String {
        switch glassPhase {
        case .idle:
            return "就绪。"
        case .failed:
            return "失败 — 如果重试无效，请重启后再试。"
        case .done:
            return "已应用。可修改选项后再次应用，无需重启。"
        default:
            return glassProgressTitle
        }
    }

    private var thermalProgressTitle: String {
        switch thermalPhase {
        case .kaslr:
            return "正在绕过 KASLR…"
        case .exploit:
            return "正在执行漏洞利用…"
        case .find:
            return "正在查找温控对象…"
        case .remote, .remote2:
            return "正在应用温控设置…"
        case .remote3:
            return "正在完成…"
        default:
            return ""
        }
    }

    private var thermalButtonTitle: String {
        if isThermalRunning { return thermalProgressTitle }
        if thermalPhase == .failed { return "重试" }
        if thermalPhase == .done { return "再次应用" }
        return "应用温控设置"
    }

    private var thermalStatusText: String {
        switch thermalPhase {
        case .idle:
            return "未应用。当前系统温控状态：\(thermalStateText)"
        case .failed:
            return "失败 — 可能未找到 CommonProduct 温控对象，详见日志。"
        case .done:
            return "已请求解除温控。当前系统温控状态：\(thermalStateText)"
        default:
            return thermalProgressTitle
        }
    }

    private static func thermalStateDescription(
        _ state: ProcessInfo.ThermalState
    ) -> String {
        switch state {
        case .nominal:
            return "正常"
        case .fair:
            return "轻微升温"
        case .serious:
            return "严重升温"
        case .critical:
            return "危急"
        @unknown default:
            return "未知"
        }
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [.cyan, .blue],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                        Image(systemName: "drop.fill")
                            .font(.system(size: 25, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .frame(width: 52, height: 52)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Fluidity")
                            .font(.title2.weight(.bold))
            Text("SpringBoard 动画、壁纸缩放与控制中心动画")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 2)
            }

            if !supported {
                Section {
                    Label("设备或系统版本不受支持", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text("Fluidity 支持 iPhone19,4 / 24A94425、iPhone19,2 / 24A446、iPhone18,1 / 24B156 和 iPhone16,2 / 24A446。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("兼容性")
                }
            }

            Section {
                Toggle("启用动画速度调整", isOn: $enabled)
                    .disabled(isBusy)

                speedSlider(title: "打开动画速度", value: $openSpeed)

                speedSlider(title: "关闭动画速度", value: $closeSpeed)

                Toggle("同步主屏幕与壁纸动画", isOn: $syncHome)
                    .disabled(isBusy || !enabled)

                Button(action: runAnimationSpeed) {
                    HStack(spacing: 8) {
                        if isRunning {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                        }
                        Text(actionButtonTitle)
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(isBusy || !supported)

                if phase != .idle {
                    statusView(phase, statusText)
                    Button {
                        showLog = true
                    } label: {
                        Label("查看日志", systemImage: "doc.text.magnifyingglass")
                    }
                }
            } header: {
                Text("应用动画速度")
            } footer: {
                Text("1.00 为原生速度。数值越小，应用打开/关闭动画越慢、更平滑；数值越大越快。设置会自动保存。\n通过 RemoteCall 实时应用到 SpringBoard，无需注销重启；Fluidity 保持打开时可重复应用。")
            }

            Section {
                Toggle("启用 iOS 18 打开/关闭 App 动画",
                       isOn: $ios18AppAnimationEnabled)
                    .disabled(isBusy)

                Toggle("打开/关闭应用时启用壁纸缩放", isOn: $wallpaperZoomEnabled)
                    .disabled(isBusy)

                Button(action: runWallpaperZoom) {
                    HStack(spacing: 8) {
                        if isWallpaperRunning {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                        }
                        Text(wallpaperButtonTitle)
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(isBusy || !supported)

                if wallpaperPhase != .idle {
                    statusView(wallpaperPhase, wallpaperStatusText)
                    Button {
                        showLog = true
                    } label: {
                        Label("查看日志", systemImage: "doc.text.magnifyingglass")
                    }
                }
            } header: {
                Text("打开/关闭 App 动画")
            } footer: {
                Text("iOS 18 动画：关闭 iOS 26 的 Genie 转场，恢复 iOS 18 风格的全屏缩放动画。壁纸缩放：恢复打开/关闭应用时的 1.20× 缩放。两项可独立开关。\n通过 RemoteCall 实时应用到 SpringBoard，无需注销重启；关闭 iOS 18 动画后再次应用，新的打开/关闭动画会立即恢复默认转场。")
            }

            Section {
                Toggle("开启控制中心背景下沉与按钮渐变动画",
                       isOn: $enableControlCenterAnimations)
                    .disabled(isBusy)

                Button(action: runGlassCleanup) {
                    HStack(spacing: 8) {
                        if isGlassRunning {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                        }
                        Text(glassButtonTitle)
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(isBusy || !supported)

                if glassPhase != .idle {
                    statusView(glassPhase, glassStatusText)
                    Button {
                        showLog = true
                    } label: {
                        Label("查看日志", systemImage: "doc.text.magnifyingglass")
                    }
                }
            } header: {
                Text("控制中心动画")
            } footer: {
                Text("通过 RemoteCall 实时调整 SpringBoard 的控制中心动画：\n• 开启：恢复控制中心下拉时的背景下沉与按钮渐变动画。\n• 仅保留控制中心动画入口；液态玻璃与通知中心设置按钮已移除。\n重启或 SpringBoard 重建图层后，可能需要重新应用。")
            }

            Section {
                Toggle("解除温控限制", isOn: $thermalThrottlingDisabled)
                    .disabled(isBusy)

                Button(action: runThermalControl) {
                    HStack(spacing: 8) {
                        if isThermalRunning {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                        }
                        Text(thermalButtonTitle)
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(isBusy || !supported)

                if thermalPhase != .idle {
                    statusView(thermalPhase, thermalStatusText)
                    Button {
                        showLog = true
                    } label: {
                        Label("查看日志", systemImage: "doc.text.magnifyingglass")
                    }
                }
            } header: {
                Text("温控")
            } footer: {
                Text("尝试通过 RemoteCall 让 thermalmonitord 的 CommonProduct 进入 nominal 温控模拟模式。当前系统温控状态来自 ProcessInfo，解除是否真正生效请以日志中的 THERMAL PASS/FAIL 与 simulation 值为准；若设备没有该对象会显示失败。")
            }
        }
        .navigationTitle("Fluidity")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            supported = FluidityIsSupportedDevice()
            thermalStateText = Self.thermalStateDescription(
                ProcessInfo.processInfo.thermalState)
            applyArgumentOverrides()
            if CommandLine.arguments.contains("--auto-run") {
                // Give the first frame a moment to render before starting.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    runAnimationSpeed()
                }
            }
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: ProcessInfo.thermalStateDidChangeNotification)
        ) { _ in
            thermalStateText = Self.thermalStateDescription(
                ProcessInfo.processInfo.thermalState)
        }
        .sheet(isPresented: $showLog) {
            LogView()
        }
    }

    private func speedSlider(title: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                Spacer()
                Text(String(format: "%.2fx", value.wrappedValue))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: 0.25...2.0, step: 0.05)
                .disabled(isBusy || !enabled)
        }
    }

    private func statusView(_ state: Phase, _ text: String) -> some View {
        HStack(spacing: 8) {
            if state == .failed {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.red)
            } else if state == .done {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                ProgressView()
                    .controlSize(.small)
            }
            Text(text)
                .foregroundStyle(state == .failed ? .red : .primary)
        }
    }

    private func applyArgumentOverrides() {
        let arguments = CommandLine.arguments
        func value(after prefix: String) -> String? {
            for argument in arguments where argument.hasPrefix(prefix) {
                return String(argument.dropFirst(prefix.count))
            }
            return nil
        }
        if let text = value(after: "--anim-enabled=") {
            enabled = (text as NSString).boolValue
        }
        if let text = value(after: "--anim-open="), let parsed = Double(text) {
            openSpeed = min(max(parsed, 0.15), 3.0)
        }
        if let text = value(after: "--anim-close="), let parsed = Double(text) {
            closeSpeed = min(max(parsed, 0.15), 3.0)
        }
        if let text = value(after: "--anim-sync=") {
            syncHome = (text as NSString).boolValue
        }
        if let text = value(after: "--anim-runs="), let parsed = Int(text), parsed > 0 {
            autoRunsRemaining = parsed - 1
        }
        if let text = value(after: "--wallpaper-enabled=") {
            wallpaperZoomEnabled = (text as NSString).boolValue
        }
        if let text = value(after: "--ios18-anim=") {
            ios18AppAnimationEnabled = (text as NSString).boolValue
        }
        if let text = value(after: "--glass-ring=") {
            removeGlassRingShadow = (text as NSString).boolValue
        }
        if let text = value(after: "--glass-highlights=") {
            removeGlassHighlights = (text as NSString).boolValue
        }
        if let text = value(after: "--icon-flyin-disabled=") {
            disableNotificationIconFlyIn = (text as NSString).boolValue
        }
        if let text = value(after: "--full-glass=") {
            fullBloodedGlass = (text as NSString).boolValue
        }
        if let text = value(after: "--cc-animations=") {
            enableControlCenterAnimations = (text as NSString).boolValue
        }
        if let text = value(after: "--thermal=") {
            thermalThrottlingDisabled = (text as NSString).boolValue
        }
    }

    private func finishPhase(_ newPhase: FluidityPhase) {
        guard let mapped = Phase(rawValue: Int(newPhase.rawValue)) else { return }
        phase = mapped
        if mapped == .failed {
            UIApplication.shared.isIdleTimerDisabled = false
        } else if mapped == .done {
            UIApplication.shared.isIdleTimerDisabled = false
            if autoRunsRemaining > 0 {
                autoRunsRemaining -= 1
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    runAnimationSpeed()
                }
            }
        }
    }

    private func runAnimationSpeed() {
        guard !isBusy, supported else { return }
        phase = .kaslr
        showLog = false
        UIApplication.shared.isIdleTimerDisabled = true
        FluidityApplyAnimationSpeed(enabled, openSpeed, closeSpeed, syncHome) { newPhase in
            DispatchQueue.main.async {
                finishPhase(newPhase)
            }
        }
    }

    private func finishWallpaperPhase(_ newPhase: FluidityPhase) {
        guard let mapped = Phase(rawValue: Int(newPhase.rawValue)) else { return }
        wallpaperPhase = mapped
        if mapped == .failed || mapped == .done {
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    private func runWallpaperZoom() {
        guard !isBusy, supported else { return }
        wallpaperPhase = .kaslr
        showLog = false
        UIApplication.shared.isIdleTimerDisabled = true
        FluidityApplyWallpaperZoom(wallpaperZoomEnabled,
                                   ios18AppAnimationEnabled) { newPhase in
            DispatchQueue.main.async {
                finishWallpaperPhase(newPhase)
            }
        }
    }

    private func finishGlassPhase(_ newPhase: FluidityPhase) {
        guard let mapped = Phase(rawValue: Int(newPhase.rawValue)) else { return }
        glassPhase = mapped
        if mapped == .failed || mapped == .done {
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    private func runGlassCleanup() {
        guard !isBusy, supported else { return }
        glassPhase = .kaslr
        showLog = false
        UIApplication.shared.isIdleTimerDisabled = true
        FluidityApplyGlassCleanup(false, false, false, false,
                                  enableControlCenterAnimations) { newPhase in
            DispatchQueue.main.async {
                finishGlassPhase(newPhase)
            }
        }
    }

    private func finishThermalPhase(_ newPhase: FluidityPhase) {
        guard let mapped = Phase(rawValue: Int(newPhase.rawValue)) else { return }
        thermalPhase = mapped
        if mapped == .failed || mapped == .done {
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    private func runThermalControl() {
        guard !isBusy, supported else { return }
        thermalPhase = .kaslr
        showLog = false
        UIApplication.shared.isIdleTimerDisabled = true
        FluidityApplyThermalControl(thermalThrottlingDisabled) { newPhase in
            DispatchQueue.main.async {
                finishThermalPhase(newPhase)
            }
        }
    }
}

private struct LogView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var logText = ""

    var body: some View {
        NavigationStack {
            Group {
                if logText.isEmpty {
                    ContentUnavailableView(
                        "暂无日志",
                        systemImage: "doc.text",
                        description: Text("执行一次应用后会生成日志。")
                    )
                } else {
                    ScrollView {
                        Text(logText)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                    }
                }
            }
            .navigationTitle("Fluidity 日志")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        dismiss()
                    }
                }
            }
            .onAppear(perform: loadLog)
        }
    }

    private func loadLog() {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Fluidity.log")
        logText = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }
}
