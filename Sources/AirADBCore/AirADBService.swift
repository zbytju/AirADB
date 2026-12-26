import Foundation

public struct OperationOutcome: Sendable {
    public let success: Bool
    public let summary: String
    public let logs: [LogEntry]

    public init(success: Bool, summary: String, logs: [LogEntry] = []) {
        self.success = success
        self.summary = summary
        self.logs = logs
    }
}

public final class AirADBService: @unchecked Sendable {
    public init() {}

    // MARK: - Full Snapshot Inspection

    public func inspectSnapshot() -> SnapshotReport {
        let adbPath = ShellRunner.locateAdb()
        let adbRunning = isAdbServerRunning()
        let hotspot = inspectHotspot()
        let proxyTun = inspectProxyTun(hotspot: hotspot)
        let devices = adbPath.map { listAndEnrichAdbDevices(adbPath: $0) } ?? []
        let clients = inspectHotspotClients(hotspot: hotspot, adbDevices: devices)

        return SnapshotReport(
            adbPath: adbPath,
            adbServerRunning: adbRunning,
            hotspot: hotspot,
            proxyTun: proxyTun,
            clients: clients,
            devices: devices,
            refreshedAt: Date()
        )
    }

    public func isAdbServerRunning() -> Bool {
        let res = ShellRunner.run(executable: "/usr/bin/pgrep", arguments: ["-x", "adb"], timeout: 2.0)
        return res.exitCode == 0 && !res.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: - Hotspot Inspection

    public func inspectHotspot() -> HotspotStatus {
        var status = HotspotStatus()

        let bridgeRes = ShellRunner.run(executable: "/sbin/ifconfig", arguments: ["bridge100"], timeout: 3.0)
        if bridgeRes.exitCode == 0 {
            let parsed = AirADBParsers.parseBridgeIfconfig(bridgeRes.stdout)
            status.isActive = parsed.isUp && !parsed.ip.isEmpty
            status.gatewayIP = parsed.ip
            status.apMemberInterface = parsed.apMember
            let prefix = AirADBParsers.ipv4SubnetPrefix(parsed.ip)
            if !prefix.isEmpty {
                status.subnetCIDR = "\(prefix)0/24"
            }
        }

        // Default uplink route
        let routeRes = ShellRunner.run(executable: "/sbin/route", arguments: ["-n", "get", "default"], timeout: 3.0)
        if routeRes.exitCode == 0 {
            let iface = AirADBParsers.parseRouteInterface(routeRes.stdout)
            status.uplinkInterface = iface
            if !iface.isEmpty {
                let ipRes = ShellRunner.run(executable: "/usr/sbin/ipconfig", arguments: ["getifaddr", iface], timeout: 2.0)
                if ipRes.exitCode == 0 {
                    status.uplinkIP = ipRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
        }

        // IP forwarding check
        let fwdRes = ShellRunner.run(executable: "/usr/sbin/sysctl", arguments: ["-n", "net.inet.ip.forwarding"], timeout: 2.0)
        status.ipForwardingEnabled = fwdRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "1"

        // Read NAT plist safely (never read NetworkPassword)
        let natPath = "/Library/Preferences/SystemConfiguration/com.apple.nat.plist"
        if let data = FileManager.default.contents(atPath: natPath),
           let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
           let nat = plist["NAT"] as? [String: Any] {
            if let primary = nat["PrimaryInterface"] as? [String: Any],
               let dev = primary["Device"] as? String,
               status.uplinkInterface.isEmpty {
                status.uplinkInterface = dev
            }
            if let sharingDevices = nat["SharingDevices"] as? [String], let first = sharingDevices.first {
                status.sharingInterface = first
            }
            if let airport = nat["AirPort"] as? [String: Any],
               let name = airport["NetworkName"] as? String {
                status.configuredSSID = name
            }
        }

        return status
    }

    public func inspectHotspotClients(hotspot: HotspotStatus, adbDevices: [AdbDevice]) -> [HotspotClient] {
        guard hotspot.isActive, !hotspot.gatewayIP.isEmpty else { return [] }

        let leaseText = (try? String(contentsOfFile: "/var/db/dhcpd_leases", encoding: .utf8)) ?? ""
        let leases = AirADBParsers.parseDhcpLeases(leaseText)

        let arpRes = ShellRunner.run(
            executable: "/usr/sbin/arp",
            arguments: ["-an", "-i", hotspot.bridgeInterface],
            timeout: 3.0
        )
        let arpEntries = arpRes.exitCode == 0
            ? AirADBParsers.parseArpTable(arpRes.stdout, gatewayIP: hotspot.gatewayIP)
            : []

        return AirADBParsers.mergeHotspotClients(
            leases: leases,
            arpEntries: arpEntries,
            adbDevices: adbDevices,
            gatewayIP: hotspot.gatewayIP
        )
    }

    // MARK: - TUN / Proxy Coexistence Diagnostics

    public func inspectProxyTun(hotspot: HotspotStatus) -> ProxyTunStatus {
        var result = ProxyTunStatus()

        let ifRes = ShellRunner.run(executable: "/sbin/ifconfig", arguments: [], timeout: 3.0)
        if ifRes.exitCode == 0, let tun = AirADBParsers.parseTunInterfaceFromIfconfig(ifRes.stdout) {
            result.tunDetected = true
            result.tunInterface = tun.iface
            result.tunAddress = tun.ip
        }

        // Check Mihomo / Clash Verge Rev unix socket if present
        let uid = getuid()
        let sockPath = "/var/run/clash-verge-service/users/\(uid)/verge-mihomo.sock"
        if FileManager.default.fileExists(atPath: sockPath) {
            result.mihomoSocketDetected = true
            result.mihomoSocketPath = sockPath
            let cfgRes = ShellRunner.run(
                executable: "/usr/bin/curl",
                arguments: ["-s", "--max-time", "2", "--unix-socket", sockPath, "http://localhost/configs"],
                timeout: 3.0
            )
            if cfgRes.exitCode == 0,
               let data = cfgRes.stdout.data(using: .utf8),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                result.mihomoAllowLan = json["allow-lan"] as? Bool
                if let tun = json["tun"] as? [String: Any] {
                    if let enabled = tun["enable"] as? Bool, enabled {
                        result.tunDetected = true
                    }
                    if let dev = tun["device"] as? String, !dev.isEmpty {
                        result.tunInterface = dev
                    }
                    if let stack = tun["stack"] as? String {
                        result.mihomoStack = stack
                    }
                }
            }
        }

        // Check route to hotspot subnet probe IP (e.g. 192.168.2.2)
        if hotspot.isActive, !hotspot.gatewayIP.isEmpty {
            let prefix = AirADBParsers.ipv4SubnetPrefix(hotspot.gatewayIP)
            let probeIP = prefix.isEmpty ? "192.168.2.2" : "\(prefix)2"
            let routeRes = ShellRunner.run(executable: "/sbin/route", arguments: ["-n", "get", probeIP], timeout: 2.0)
            if routeRes.exitCode == 0 {
                result.hotspotRouteInterface = AirADBParsers.parseRouteInterface(routeRes.stdout)
            }
        }

        if !result.tunDetected {
            result.health = .clean
            result.summary = "未检测到 TUN 虚拟网卡"
            result.detail = "当前系统无 TUN 代理干扰，互联网共享直连转发路径清晰。"
        } else if !hotspot.isActive {
            result.health = .compatible
            result.summary = "TUN 已开启（\(result.tunInterface)），等待热点开启"
            result.detail = "开启系统「互联网共享」后将自动检测热点子网路由是否直通 \(hotspot.bridgeInterface)。"
        } else if result.hotspotRouteInterface == hotspot.bridgeInterface {
            result.health = .compatible
            result.summary = "TUN 共存正常（\(result.tunInterface) + \(hotspot.bridgeInterface)）"
            result.detail = "热点网段 \(hotspot.subnetCIDR) 已直走 \(hotspot.bridgeInterface)，未被 TUN 劫持；如出现无线 ADB 连接时报 No route to host，点击「重启 ADB 服务」即可恢复。"
        } else {
            result.health = .warning
            result.summary = "检测到热点网段路由异常"
            result.detail = "热点网段当前指向 \(result.hotspotRouteInterface.isEmpty ? "未知接口" : result.hotspotRouteInterface) 而非 \(hotspot.bridgeInterface)，建议在代理工具 TUN 配置中将 \(hotspot.subnetCIDR) 加入排除网段，或临时关闭 TUN 测试。"
        }

        return result
    }

    // MARK: - ADB Listing & Enrichment

    public func listAndEnrichAdbDevices(adbPath: String) -> [AdbDevice] {
        let res = ShellRunner.run(executable: adbPath, arguments: ["devices", "-l"], timeout: 5.0)
        guard res.exitCode == 0 else { return [] }
        let rawDevices = AirADBParsers.parseAdbDevices(res.stdout)
        return rawDevices.map { device in
            guard device.isOnline else { return device }
            return enrichDevice(device, adbPath: adbPath)
        }
    }

    private func enrichDevice(_ device: AdbDevice, adbPath: String) -> AdbDevice {
        var dev = device
        let script = """
        echo "__VER__=$(getprop ro.build.version.release)"
        echo "__PORT__=$(getprop service.adb.tcp.port)"
        echo "__STAY__=$(settings get global stay_on_while_plugged_in 2>/dev/null)"
        echo "__WSLEEP__=$(settings get global wifi_sleep_policy 2>/dev/null)"
        echo "__IP__"
        ip -o -4 addr show wlan0 2>/dev/null
        echo "__BATT__"
        dumpsys battery 2>/dev/null | head -n 20
        echo "__WIFI__"
        cmd wifi status 2>/dev/null | head -n 8
        """
        let res = ShellRunner.run(
            executable: adbPath,
            arguments: ["-s", device.serial, "shell", script],
            timeout: 4.5
        )
        guard res.exitCode == 0 else { return dev }

        let sections = splitSections(res.stdout)
        for line in res.stdout.split(whereSeparator: \.isNewline) {
            let s = String(line).trimmingCharacters(in: .whitespacesAndNewlines)
            if s.hasPrefix("__VER__=") {
                dev.androidVersion = String(s.dropFirst("__VER__=".count))
            } else if s.hasPrefix("__PORT__=") {
                let raw = String(s.dropFirst("__PORT__=".count))
                dev.tcpPort = Int(raw)
            } else if s.hasPrefix("__STAY__=") {
                let raw = String(s.dropFirst("__STAY__=".count))
                dev.stayAwakeEnabled = (Int(raw) ?? 0) > 0
            } else if s.hasPrefix("__WSLEEP__=") {
                let raw = String(s.dropFirst("__WSLEEP__=".count))
                dev.wifiNeverSleep = (raw == "2")
            }
        }

        if let ipBlock = sections["__IP__"] {
            dev.wifiIP = AirADBParsers.parseWlanIPv4(ipBlock)
        }
        if let battBlock = sections["__BATT__"] {
            let b = AirADBParsers.parseBatteryDump(battBlock)
            dev.batteryLevel = b.level
            dev.isCharging = b.isCharging
        }
        if let wifiBlock = sections["__WIFI__"] {
            let w = AirADBParsers.parseWifiStatus(wifiBlock)
            dev.wifiEnabled = w.enabled
            dev.wifiSSID = w.ssid
            dev.wifiRSSI = w.rssi
        }
        return dev
    }

    private func splitSections(_ text: String) -> [String: String] {
        let markers = ["__IP__", "__BATT__", "__WIFI__"]
        var result: [String: String] = [:]
        var currentKey: String?
        var buffer: [String] = []

        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if markers.contains(trimmed) {
                if let key = currentKey {
                    result[key] = buffer.joined(separator: "\n")
                }
                currentKey = trimmed
                buffer = []
            } else if currentKey != nil {
                buffer.append(line)
            }
        }
        if let key = currentKey {
            result[key] = buffer.joined(separator: "\n")
        }
        return result
    }

    // MARK: - Wireless ADB Actions

    public func restartAdbServer() -> OperationOutcome {
        guard let adbPath = ShellRunner.locateAdb() else {
            return OperationOutcome(success: false, summary: "未找到 adb 命令", logs: [
                LogEntry(level: .error, message: "未找到 adb 可执行文件，请确认已安装 Android platform-tools。")
            ])
        }
        var logs: [LogEntry] = []
        _ = ShellRunner.run(executable: adbPath, arguments: ["kill-server"], timeout: 5.0)
        logs.append(LogEntry(level: .info, message: "已执行 adb kill-server"))
        let start = ShellRunner.run(executable: adbPath, arguments: ["start-server"], timeout: 8.0)
        if start.exitCode == 0 {
            logs.append(LogEntry(level: .success, message: "ADB 服务已重新启动（可解决 macOS 本地网络权限继承导致的 No route to host）。"))
            return OperationOutcome(success: true, summary: "ADB 服务已重启", logs: logs)
        } else {
            logs.append(LogEntry(level: .error, message: "ADB 重启失败：\(start.combined)"))
            return OperationOutcome(success: false, summary: "ADB 重启失败", logs: logs)
        }
    }

    public func connectAddress(host: String, port: Int = 5555) -> OperationOutcome {
        guard let adbPath = ShellRunner.locateAdb() else {
            return OperationOutcome(success: false, summary: "未找到 adb 命令")
        }
        let target = "\(host.trimmingCharacters(in: .whitespacesAndNewlines)):\(port)"
        var logs: [LogEntry] = [LogEntry(level: .info, message: "正在执行 adb connect \(target) ...")]

        var res = ShellRunner.run(executable: adbPath, arguments: ["connect", target], timeout: 6.0)
        var output = res.combined

        // Auto-heal stale macOS Local Network privacy failure ("No route to host") when TCP port is actually reachable
        if output.localizedCaseInsensitiveContains("No route to host") {
            logs.append(LogEntry(level: .warning, message: "ADB 返回 No route to host，正在探测目标端口 \(target) 实际连通性..."))
            if ShellRunner.isTcpPortOpen(host: host, port: port, timeoutSeconds: 2) {
                logs.append(LogEntry(level: .warning, message: "端口 \(target) 实际可达，判定为旧 ADB 守护进程缺少本地网络权限，自动重启 ADB 服务并重试..."))
                _ = ShellRunner.run(executable: adbPath, arguments: ["kill-server"], timeout: 5.0)
                _ = ShellRunner.run(executable: adbPath, arguments: ["start-server"], timeout: 8.0)
                res = ShellRunner.run(executable: adbPath, arguments: ["connect", target], timeout: 6.0)
                output = res.combined
            }
        }

        let lower = output.lowercased()
        let ok = (lower.contains("connected to") || lower.contains("already connected")) && !lower.contains("cannot connect") && !lower.contains("failed to connect")
        logs.append(LogEntry(level: ok ? .success : .error, message: output.isEmpty ? "无返回输出" : output))
        return OperationOutcome(success: ok, summary: ok ? "已连接 \(target)" : "连接 \(target) 失败", logs: logs)
    }

    public func disconnectDevice(serial: String) -> OperationOutcome {
        guard let adbPath = ShellRunner.locateAdb() else {
            return OperationOutcome(success: false, summary: "未找到 adb 命令")
        }
        let res = ShellRunner.run(executable: adbPath, arguments: ["disconnect", serial], timeout: 5.0)
        let ok = res.exitCode == 0
        let msg = res.combined.isEmpty ? "已断开 \(serial)" : res.combined
        return OperationOutcome(success: ok, summary: ok ? "已断开 \(serial)" : "断开失败", logs: [
            LogEntry(level: ok ? .success : .error, message: msg)
        ])
    }

    public func enableWirelessTcpip(serial: String, port: Int = 5555) -> OperationOutcome {
        guard let adbPath = ShellRunner.locateAdb() else {
            return OperationOutcome(success: false, summary: "未找到 adb 命令")
        }
        var logs: [LogEntry] = []

        // First discover device's wlan0 IP before tcpip briefly resets adbd
        let ipRes = ShellRunner.run(
            executable: adbPath,
            arguments: ["-s", serial, "shell", "ip -o -4 addr show wlan0"],
            timeout: 4.0
        )
        let deviceIP = AirADBParsers.parseWlanIPv4(ipRes.stdout)
        if deviceIP.isEmpty {
            logs.append(LogEntry(level: .warning, message: "当前设备 wlan0 尚无 IPv4 地址，仍会开启 tcpip \(port)，请确保设备已连接热点。"))
        } else {
            logs.append(LogEntry(level: .info, message: "检测到设备 Wi-Fi IP：\(deviceIP)"))
        }

        let tcpRes = ShellRunner.run(executable: adbPath, arguments: ["-s", serial, "tcpip", String(port)], timeout: 6.0)
        if tcpRes.exitCode != 0 {
            logs.append(LogEntry(level: .error, message: "adb tcpip \(port) 失败：\(tcpRes.combined)"))
            return OperationOutcome(success: false, summary: "开启无线端口失败", logs: logs)
        }
        logs.append(LogEntry(level: .success, message: tcpRes.combined.isEmpty ? "已切换到 TCP 端口 \(port)" : tcpRes.combined))

        guard !deviceIP.isEmpty else {
            return OperationOutcome(success: true, summary: "已开启端口 \(port)，等待设备连入热点", logs: logs)
        }

        Thread.sleep(forTimeInterval: 1.5)
        let conn = connectAddress(host: deviceIP, port: port)
        logs.append(contentsOf: conn.logs)
        return OperationOutcome(
            success: conn.success,
            summary: conn.success ? "已开启无线调试并连接 \(deviceIP):\(port)" : "已开启端口 \(port)，但连接 \(deviceIP):\(port) 失败",
            logs: logs
        )
    }

    public func pushWifiAndConnect(
        serial: String,
        ssid: String,
        security: WifiSecurityType,
        password: String,
        enableTcpip: Bool,
        port: Int = 5555
    ) -> OperationOutcome {
        guard let adbPath = ShellRunner.locateAdb() else {
            return OperationOutcome(success: false, summary: "未找到 adb 命令")
        }
        let cleanSSID = ssid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSSID.isEmpty else {
            return OperationOutcome(success: false, summary: "热点名称不能为空", logs: [
                LogEntry(level: .warning, message: "请输入热点 Wi-Fi 名称（SSID）。")
            ])
        }
        if security != .open && password.count < 8 {
            return OperationOutcome(success: false, summary: "Wi-Fi 密码至少 8 位", logs: [
                LogEntry(level: .warning, message: "WPA2/WPA3 热点密码至少需要 8 位字符。")
            ])
        }

        var logs: [LogEntry] = []
        logs.append(LogEntry(level: .info, message: "正在开启设备 Wi-Fi 并下发热点「\(cleanSSID)」（\(security.label)，密码已脱敏）..."))

        _ = ShellRunner.run(executable: adbPath, arguments: ["-s", serial, "shell", "cmd wifi set-wifi-enabled enabled"], timeout: 4.0)
        Thread.sleep(forTimeInterval: 1.0)

        let quotedSSID = AirADBParsers.posixShellQuote(cleanSSID)
        let connectCmd: String
        if security == .open {
            connectCmd = "cmd wifi connect-network \(quotedSSID) open"
        } else {
            let quotedPwd = AirADBParsers.posixShellQuote(password)
            connectCmd = "cmd wifi connect-network \(quotedSSID) \(security.rawValue) \(quotedPwd)"
        }

        let pushRes = ShellRunner.run(executable: adbPath, arguments: ["-s", serial, "shell", connectCmd], timeout: 8.0)
        if pushRes.exitCode != 0 {
            logs.append(LogEntry(level: .error, message: "下发 Wi-Fi 凭据失败：\(pushRes.combined)"))
            return OperationOutcome(success: false, summary: "下发 Wi-Fi 失败", logs: logs)
        }
        logs.append(LogEntry(level: .info, message: "已触发设备连接热点，正在等待分配 IPv4 地址..."))

        var obtainedIP = ""
        for _ in 0..<8 {
            Thread.sleep(forTimeInterval: 1.0)
            let ipRes = ShellRunner.run(executable: adbPath, arguments: ["-s", serial, "shell", "ip -o -4 addr show wlan0"], timeout: 3.0)
            let candidate = AirADBParsers.parseWlanIPv4(ipRes.stdout)
            if !candidate.isEmpty {
                obtainedIP = candidate
                break
            }
        }

        guard !obtainedIP.isEmpty else {
            logs.append(LogEntry(level: .warning, message: "等待超时：设备尚未获取到 IPv4 地址。请核对热点名称/密码，或尝试将热点信道切至 2.4GHz。"))
            return OperationOutcome(success: false, summary: "设备未获取到热点 IP", logs: logs)
        }
        logs.append(LogEntry(level: .success, message: "设备已成功连入热点「\(cleanSSID)」，IP：\(obtainedIP)"))

        if enableTcpip {
            let wireless = enableWirelessTcpip(serial: serial, port: port)
            logs.append(contentsOf: wireless.logs)
            return OperationOutcome(success: wireless.success, summary: wireless.summary, logs: logs)
        }
        return OperationOutcome(success: true, summary: "设备已连入热点（\(obtainedIP)）", logs: logs)
    }

    public func autoReconnectHotspotClients(clients: [HotspotClient], port: Int = 5555) -> OperationOutcome {
        let candidates = clients.filter { $0.isOnlineInArp && $0.adbSerial == nil }
        guard !candidates.isEmpty else {
            return OperationOutcome(success: true, summary: "没有待连接的在线热点设备", logs: [
                LogEntry(level: .info, message: "当前没有尚未连接 ADB 的在线热点设备。")
            ])
        }

        var logs: [LogEntry] = [LogEntry(level: .info, message: "正在扫描 \(candidates.count) 台在线热点设备的 :\(port) 端口...")]
        var connectedCount = 0

        for client in candidates {
            if ShellRunner.isTcpPortOpen(host: client.ipAddress, port: port, timeoutSeconds: 1) {
                let res = connectAddress(host: client.ipAddress, port: port)
                logs.append(contentsOf: res.logs)
                if res.success { connectedCount += 1 }
            } else {
                logs.append(LogEntry(level: .info, message: "跳过 \(client.displayName)（\(client.ipAddress)）：端口 :\(port) 未开放"))
            }
        }

        if connectedCount > 0 {
            return OperationOutcome(success: true, summary: "成功自动重连 \(connectedCount) 台设备", logs: logs)
        } else {
            return OperationOutcome(success: false, summary: "未发现开放 :\(port) 的待连设备", logs: logs)
        }
    }

    public func setKeepAwake(serial: String, enabled: Bool) -> OperationOutcome {
        guard let adbPath = ShellRunner.locateAdb() else {
            return OperationOutcome(success: false, summary: "未找到 adb 命令")
        }
        let cmd: String
        if enabled {
            cmd = "settings put global wifi_sleep_policy 2 && settings put global stay_on_while_plugged_in 7 && svc power stayon true"
        } else {
            cmd = "settings put global stay_on_while_plugged_in 0 && svc power stayon false"
        }
        let res = ShellRunner.run(executable: adbPath, arguments: ["-s", serial, "shell", cmd], timeout: 5.0)
        let ok = res.exitCode == 0
        let msg = enabled
            ? "已为 \(serial) 开启调试防休眠（Wi-Fi 永不休眠 + 屏幕常亮保持）。"
            : "已为 \(serial) 关闭调试防休眠，恢复系统默认省电策略。"
        return OperationOutcome(success: ok, summary: ok ? (enabled ? "已开启防休眠" : "已关闭防休眠") : "切换防休眠失败", logs: [
            LogEntry(level: ok ? .success : .error, message: ok ? msg : "设置失败：\(res.combined)")
        ])
    }

    public func pingWirelessKeepAlive(serial: String) -> Bool {
        guard let adbPath = ShellRunner.locateAdb() else { return false }
        let res = ShellRunner.run(executable: adbPath, arguments: ["-s", serial, "shell", "true"], timeout: 3.0)
        return res.exitCode == 0
    }

    public func openSystemSharingSettings() {
        _ = ShellRunner.run(
            executable: "/usr/bin/open",
            arguments: ["x-apple.systempreferences:com.apple.Sharing-Settings.extension"],
            timeout: 3.0
        )
    }
}
