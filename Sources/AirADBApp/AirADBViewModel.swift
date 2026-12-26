import Foundation
import AppKit
import AirADBCore

@MainActor
final class AirADBViewModel: ObservableObject {
    @Published var snapshot: SnapshotReport = SnapshotReport()
    @Published var isRefreshing: Bool = false
    @Published var isBusy: Bool = false
    @Published var statusBanner: String = "就绪"
    @Published var logs: [LogEntry] = []

    // Form & UI state (stored in ObservableObject to avoid SwiftUIMacros @State dependency)
    @Published var selectedUsbSerial: String = ""
    @Published var wifiSSID: String = ""
    @Published var wifiPassword: String = ""
    @Published var wifiSecurity: WifiSecurityType = .wpa2
    @Published var autoEnableTcpipAfterWifi: Bool = true
    @Published var defaultPortText: String = "5555"
    @Published var manualAddress: String = ""
    @Published var showOfflineLeases: Bool = false
    @Published var showLogsPanel: Bool = true
    @Published var autoRefreshEnabled: Bool = true
    @Published var wirelessHeartbeatEnabled: Bool = true
    @Published var hideToMenuBarOnClose: Bool = false

    private let service = AirADBService()
    private var refreshTimer: Timer?
    private var heartbeatTimer: Timer?

    private enum DefaultsKey {
        static let wifiSSID = "airadb.wifiSSID"
        static let defaultPort = "airadb.defaultPort"
        static let heartbeat = "airadb.wirelessHeartbeat"
    }

    init() {
        let ud = UserDefaults.standard
        self.wifiSSID = ud.string(forKey: DefaultsKey.wifiSSID) ?? ""
        self.defaultPortText = ud.string(forKey: DefaultsKey.defaultPort) ?? "5555"
        if ud.object(forKey: DefaultsKey.heartbeat) != nil {
            self.wirelessHeartbeatEnabled = ud.bool(forKey: DefaultsKey.heartbeat)
        }

        appendLog(.info, "AirADB 已启动，正在检测热点桥接、TUN 路由与 ADB 设备...")
        refreshAll(silent: true)
        startTimers()
    }

    func shutdown() {
        refreshTimer?.invalidate()
        heartbeatTimer?.invalidate()
        refreshTimer = nil
        heartbeatTimer = nil
    }

    var targetPort: Int {
        if let p = Int(defaultPortText.trimmingCharacters(in: .whitespaces)), (1...65535).contains(p) {
            return p
        }
        return 5555
    }

    var usbDevices: [AdbDevice] {
        snapshot.devices.filter { $0.kind == .usb && $0.isOnline }
    }

    var wirelessDevices: [AdbDevice] {
        snapshot.devices.filter { $0.kind == .wireless }
    }

    var visibleClients: [HotspotClient] {
        if showOfflineLeases {
            return snapshot.clients
        }
        let online = snapshot.clients.filter { $0.isOnlineInArp || $0.adbSerial != nil }
        return online.isEmpty ? snapshot.clients : online
    }

    var onlineClientCount: Int {
        snapshot.clients.filter { $0.isOnlineInArp }.count
    }

    func persistFormPreferences() {
        let ud = UserDefaults.standard
        ud.set(wifiSSID.trimmingCharacters(in: .whitespacesAndNewlines), forKey: DefaultsKey.wifiSSID)
        ud.set(String(targetPort), forKey: DefaultsKey.defaultPort)
        ud.set(wirelessHeartbeatEnabled, forKey: DefaultsKey.heartbeat)
    }

    // MARK: - Timers

    private func startTimers() {
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 6.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.autoRefreshEnabled, !self.isBusy, !self.isRefreshing else { return }
                self.refreshAll(silent: true)
            }
        }

        heartbeatTimer?.invalidate()
        heartbeatTimer = Timer.scheduledTimer(withTimeInterval: 25.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.wirelessHeartbeatEnabled, !self.isBusy else { return }
                let targets = self.snapshot.devices.filter { $0.kind == .wireless && $0.isOnline }.map(\.serial)
                guard !targets.isEmpty else { return }
                let svc = self.service
                DispatchQueue.global(qos: .utility).async {
                    for serial in targets {
                        _ = svc.pingWirelessKeepAlive(serial: serial)
                    }
                }
            }
        }
    }

    // MARK: - Actions

    func refreshAll(silent: Bool = false) {
        guard !isRefreshing else { return }
        isRefreshing = true
        if !silent {
            statusBanner = "正在刷新状态..."
        }

        let svc = self.service
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let report = svc.inspectSnapshot()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.snapshot = report
                self.isRefreshing = false

                // Auto-select first online USB device if needed
                let onlineUsb = report.devices.filter { $0.kind == .usb && $0.isOnline }
                if !onlineUsb.contains(where: { $0.serial == self.selectedUsbSerial }) {
                    self.selectedUsbSerial = onlineUsb.first?.serial ?? ""
                }

                // Prefill SSID from connected device or NAT config if still empty
                if self.wifiSSID.isEmpty {
                    if let connectedSSID = report.devices.first(where: { !$0.wifiSSID.isEmpty })?.wifiSSID {
                        self.wifiSSID = connectedSSID
                    } else if !report.hotspot.configuredSSID.isEmpty {
                        self.wifiSSID = report.hotspot.configuredSSID
                    }
                }

                if !silent {
                    self.statusBanner = "已刷新（热点客户端 \(self.onlineClientCount) 台，ADB 设备 \(report.devices.count) 台）"
                    self.appendLog(.info, self.statusBanner)
                }
            }
        }
    }

    func enableWireless(for device: AdbDevice) {
        let port = targetPort
        runBackgroundAction("正在为 \(device.displayTitle) 开启无线 ADB (:\(port))...") { svc in
            svc.enableWirelessTcpip(serial: device.serial, port: port)
        }
    }

    func connectClient(_ client: HotspotClient) {
        let port = targetPort
        runBackgroundAction("正在连接 \(client.ipAddress):\(port)...") { svc in
            svc.connectAddress(host: client.ipAddress, port: port)
        }
    }

    func connectManualAddress() {
        let raw = manualAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            appendLog(.warning, "请输入目标 IP 或 IP:端口。")
            return
        }
        let host: String
        let port: Int
        if let colon = raw.lastIndex(of: ":"), let parsedPort = Int(raw[raw.index(after: colon)...]) {
            host = String(raw[..<colon])
            port = parsedPort
        } else {
            host = raw
            port = targetPort
        }
        runBackgroundAction("正在连接 \(host):\(port)...") { svc in
            svc.connectAddress(host: host, port: port)
        }
    }

    func disconnect(serial: String) {
        runBackgroundAction("正在断开 \(serial)...") { svc in
            svc.disconnectDevice(serial: serial)
        }
    }

    func autoReconnectHotspot() {
        let clients = snapshot.clients
        let port = targetPort
        runBackgroundAction("正在扫描在线热点设备的 :\(port) 端口...") { svc in
            svc.autoReconnectHotspotClients(clients: clients, port: port)
        }
    }

    func pushWifiToSelectedUsb() {
        guard !selectedUsbSerial.isEmpty else {
            appendLog(.warning, "请先通过 USB 连接一台设备。")
            return
        }
        persistFormPreferences()
        let serial = selectedUsbSerial
        let ssid = wifiSSID
        let sec = wifiSecurity
        let pwd = wifiPassword
        let enableTcp = autoEnableTcpipAfterWifi
        let port = targetPort

        runBackgroundAction("正在向 USB 设备下发热点 Wi-Fi 并配置无线调试...") { svc in
            svc.pushWifiAndConnect(
                serial: serial,
                ssid: ssid,
                security: sec,
                password: pwd,
                enableTcpip: enableTcp,
                port: port
            )
        }
    }

    func toggleKeepAwake(for device: AdbDevice) {
        let target = !device.stayAwakeEnabled
        runBackgroundAction(target ? "正在开启防休眠..." : "正在关闭防休眠...") { svc in
            svc.setKeepAwake(serial: device.serial, enabled: target)
        }
    }

    func restartAdbServer() {
        runBackgroundAction("正在重启 ADB 守护进程...") { svc in
            svc.restartAdbServer()
        }
    }

    func openSystemSharingSettings() {
        service.openSystemSharingSettings()
        appendLog(.info, "已打开 macOS「系统设置 → 通用 → 共享」。")
    }

    func copyToClipboard(_ text: String, label: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        statusBanner = "已复制 \(label)：\(text)"
        appendLog(.info, statusBanner)
    }

    func copyAllLogs() {
        let formatter = Self.timeFormatter
        let joined = logs.map { "[\(formatter.string(from: $0.timestamp))] [\($0.level.rawValue.uppercased())] \($0.message)" }
            .joined(separator: "\n")
        copyToClipboard(joined, label: "全部日志")
    }

    func clearLogs() {
        logs.removeAll()
    }

    // MARK: - Helpers

    private func runBackgroundAction(_ label: String, work: @escaping @Sendable (AirADBService) -> OperationOutcome) {
        guard !isBusy else { return }
        isBusy = true
        statusBanner = label
        let svc = self.service

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let outcome = work(svc)
            let updatedSnapshot = svc.inspectSnapshot()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.isBusy = false
                self.snapshot = updatedSnapshot
                self.statusBanner = outcome.summary
                for entry in outcome.logs {
                    self.logs.append(entry)
                }
                if self.logs.count > 200 {
                    self.logs.removeFirst(self.logs.count - 200)
                }

                let onlineUsb = updatedSnapshot.devices.filter { $0.kind == .usb && $0.isOnline }
                if !onlineUsb.contains(where: { $0.serial == self.selectedUsbSerial }) {
                    self.selectedUsbSerial = onlineUsb.first?.serial ?? ""
                }
            }
        }
    }

    func appendLog(_ level: LogLevel, _ message: String) {
        logs.append(LogEntry(level: level, message: message))
        if logs.count > 200 {
            logs.removeFirst(logs.count - 200)
        }
    }

    static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()
}
