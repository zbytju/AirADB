import SwiftUI
import AirADBCore

struct DashboardView: View {
    @ObservedObject var vm: AirADBViewModel

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            ScrollView {
                VStack(spacing: 14) {
                    statusOverviewRow

                    HStack(alignment: .top, spacing: 14) {
                        VStack(spacing: 14) {
                            adbDevicesCard
                            wifiProvisionCard
                        }
                        .frame(maxWidth: .infinity)

                        VStack(spacing: 14) {
                            hotspotClientsCard
                            manualConnectCard
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(16)
            }

            if vm.showLogsPanel {
                Divider()
                logPanel
                    .frame(height: 165)
            }

            Divider()
            footerBar
        }
        .background(AirTheme.windowBg)
    }

    // MARK: - Header Bar

    private var headerBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [AirTheme.accent, AirTheme.wirelessPurple],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 34, height: 34)
                    Image(systemName: "wifi.router.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 8) {
                        Text("AirADB")
                            .font(.system(size: 17, weight: .bold))
                        StatusPill(
                            text: vm.snapshot.hotspot.isActive ? "热点运行中" : "热点未开启",
                            color: vm.snapshot.hotspot.isActive ? AirTheme.success : AirTheme.warning
                        )
                    }
                    Text("macOS 热点桥接与无线 ADB 调试工作台")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            HStack(spacing: 8) {
                Button {
                    vm.autoReconnectHotspot()
                } label: {
                    Label("自动重连热点", systemImage: "bolt.horizontal.circle")
                }
                .buttonStyle(.borderedProminent)
                .tint(AirTheme.accent)
                .disabled(vm.isBusy || !vm.snapshot.hotspot.isActive)

                Button {
                    vm.restartAdbServer()
                } label: {
                    Label("重启 ADB", systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(.bordered)
                .disabled(vm.isBusy)

                Button {
                    vm.openSystemSharingSettings()
                } label: {
                    Label("共享设置", systemImage: "gearshape")
                }
                .buttonStyle(.bordered)

                Button {
                    vm.refreshAll(silent: false)
                } label: {
                    if vm.isRefreshing || vm.isBusy {
                        ProgressView()
                            .controlSize(.small)
                            .frame(width: 16, height: 16)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .buttonStyle(.bordered)
                .help("刷新热点、路由与 ADB 状态")
                .disabled(vm.isRefreshing || vm.isBusy)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(AirTheme.cardBg)
    }

    // MARK: - 3-Card Status Row

    private var statusOverviewRow: some View {
        HStack(spacing: 12) {
            // Card 1: Hotspot Bridge
            SectionCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("热点桥接", systemImage: "personalhotspot")
                            .font(.system(size: 13, weight: .semibold))
                        Spacer()
                        StatusPill(
                            text: vm.snapshot.hotspot.isActive ? "已激活" : "未启动",
                            color: vm.snapshot.hotspot.isActive ? AirTheme.success : AirTheme.danger
                        )
                    }

                    if vm.snapshot.hotspot.isActive {
                        HStack(spacing: 6) {
                            MonoChip(text: vm.snapshot.hotspot.bridgeInterface)
                            MonoChip(text: vm.snapshot.hotspot.gatewayIP)
                            if !vm.snapshot.hotspot.apMemberInterface.isEmpty {
                                MonoChip(text: vm.snapshot.hotspot.apMemberInterface)
                            }
                        }
                        Text("上联：\(vm.snapshot.hotspot.uplinkInterface.isEmpty ? "-" : vm.snapshot.hotspot.uplinkInterface) (\(vm.snapshot.hotspot.uplinkIP.isEmpty ? "无 IP" : vm.snapshot.hotspot.uplinkIP)) · 转发：\(vm.snapshot.hotspot.ipForwardingEnabled ? "开" : "关")")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    } else {
                        Text("请在 macOS「系统设置 → 通用 → 共享 → 互联网共享」中将有线网络共享给 Wi-Fi。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 86, alignment: .topLeading)
            }

            // Card 2: TUN Coexistence
            SectionCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("TUN 路由共存", systemImage: "network.badge.shield.half.filled")
                            .font(.system(size: 13, weight: .semibold))
                        Spacer()
                        StatusPill(
                            text: tunBadgeText,
                            color: tunBadgeColor
                        )
                    }

                    HStack(spacing: 6) {
                        if vm.snapshot.proxyTun.tunDetected {
                            MonoChip(text: vm.snapshot.proxyTun.tunInterface.isEmpty ? "utun" : vm.snapshot.proxyTun.tunInterface)
                            if !vm.snapshot.proxyTun.tunAddress.isEmpty {
                                MonoChip(text: vm.snapshot.proxyTun.tunAddress)
                            }
                        }
                        if !vm.snapshot.proxyTun.hotspotRouteInterface.isEmpty {
                            MonoChip(text: "子网 → \(vm.snapshot.proxyTun.hotspotRouteInterface)")
                        }
                    }

                    Text(vm.snapshot.proxyTun.detail.isEmpty ? vm.snapshot.proxyTun.summary : vm.snapshot.proxyTun.detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
                .frame(maxWidth: .infinity, minHeight: 86, alignment: .topLeading)
            }

            // Card 3: ADB Daemon
            SectionCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("ADB 服务", systemImage: "terminal")
                            .font(.system(size: 13, weight: .semibold))
                        Spacer()
                        StatusPill(
                            text: vm.snapshot.adbPath == nil ? "未安装" : (vm.snapshot.adbServerRunning ? "运行中" : "空闲"),
                            color: vm.snapshot.adbPath == nil ? AirTheme.danger : (vm.snapshot.adbServerRunning ? AirTheme.success : AirTheme.warning)
                        )
                    }

                    HStack(spacing: 6) {
                        MonoChip(text: "USB: \(vm.usbDevices.count)")
                        MonoChip(text: "无线: \(vm.wirelessDevices.filter(\.isOnline).count)")
                        MonoChip(text: "端口 :\(vm.targetPort)")
                    }

                    Toggle(isOn: $vm.wirelessHeartbeatEnabled) {
                        Text("无线连接保活心跳（每 25 秒防休眠）")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    .toggleStyle(.checkbox)
                    .onChange(of: vm.wirelessHeartbeatEnabled) { _ in
                        vm.persistFormPreferences()
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 86, alignment: .topLeading)
            }
        }
    }

    private var tunBadgeText: String {
        switch vm.snapshot.proxyTun.health {
        case .clean: return "无代理"
        case .compatible: return "共存正常"
        case .warning: return "路由告警"
        }
    }

    private var tunBadgeColor: Color {
        switch vm.snapshot.proxyTun.health {
        case .clean: return AirTheme.success
        case .compatible: return AirTheme.accent
        case .warning: return AirTheme.warning
        }
    }

    // MARK: - ADB Devices Card

    private var adbDevicesCard: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("已连接 ADB 设备", systemImage: "applewatch.radiowaves.left.and.right")
                        .font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Text("\(vm.snapshot.devices.count) 台")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }

                if vm.snapshot.devices.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "cable.connector.slash")
                            .font(.system(size: 22))
                            .foregroundStyle(.secondary)
                        Text("当前没有检测到 ADB 设备")
                            .font(.system(size: 12.5, weight: .medium))
                        Text("可插上 USB 线一键转无线调试，或在右侧热点列表中直接连接已开放 :\(vm.targetPort) 的设备。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 22)
                } else {
                    VStack(spacing: 8) {
                        ForEach(vm.snapshot.devices) { device in
                            adbDeviceRow(device)
                        }
                    }
                }
            }
        }
    }

    private func adbDeviceRow(_ device: AdbDevice) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: device.kind == .wireless ? "wifi" : "cable.connector")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(device.kind == .wireless ? AirTheme.wirelessPurple : AirTheme.accent)
                    .frame(width: 24, height: 24)
                    .background((device.kind == .wireless ? AirTheme.wirelessPurple : AirTheme.accent).opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(device.displayTitle)
                            .font(.system(size: 13, weight: .semibold))
                        StatusPill(
                            text: device.kind == .wireless ? "无线 ADB" : "USB",
                            color: device.kind == .wireless ? AirTheme.wirelessPurple : AirTheme.accent
                        )
                        if !device.isOnline {
                            StatusPill(text: device.state, color: AirTheme.danger)
                        }
                    }
                    HStack(spacing: 6) {
                        Text(device.serial)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                        if !device.androidVersion.isEmpty {
                            Text("· Android \(device.androidVersion)")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Spacer()

                if let batt = device.batteryLevel {
                    HStack(spacing: 3) {
                        Image(systemName: device.isCharging ? "battery.100.bolt" : "battery.75")
                            .foregroundStyle(batt <= 20 ? AirTheme.danger : AirTheme.success)
                        Text("\(batt)%")
                            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.05))
                    .clipShape(Capsule())
                }
            }

            if device.isOnline {
                HStack(spacing: 6) {
                    if !device.wifiSSID.isEmpty {
                        MonoChip(text: "Wi-Fi: \(device.wifiSSID)")
                    }
                    if !device.wifiIP.isEmpty {
                        MonoChip(text: device.wifiIP)
                    }
                    if let rssi = device.wifiRSSI {
                        MonoChip(text: "\(rssi) dBm")
                    }
                    if let tcp = device.tcpPort, tcp > 0 {
                        MonoChip(text: "TCP :\(tcp)")
                    }
                }

                HStack(spacing: 8) {
                    if device.kind == .usb {
                        Button {
                            vm.enableWireless(for: device)
                        } label: {
                            Label("一键转无线 (:\(vm.targetPort))", systemImage: "antenna.radiowaves.left.and.right")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .tint(AirTheme.wirelessPurple)
                        .disabled(vm.isBusy)
                    } else {
                        Button {
                            vm.disconnect(serial: device.serial)
                        } label: {
                            Label("断开无线", systemImage: "xmark.circle")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(vm.isBusy)
                    }

                    Button {
                        vm.toggleKeepAwake(for: device)
                    } label: {
                        Label(
                            device.stayAwakeEnabled ? "已防休眠" : "防休眠",
                            systemImage: device.stayAwakeEnabled ? "sun.max.fill" : "moon.zzz"
                        )
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(device.stayAwakeEnabled ? AirTheme.warning : .secondary)
                    .disabled(vm.isBusy)

                    if !device.wifiIP.isEmpty {
                        Button {
                            vm.copyToClipboard("\(device.wifiIP):\(vm.targetPort)", label: "无线调试地址")
                        } label: {
                            Label("复制地址", systemImage: "doc.on.doc")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
        }
        .padding(11)
        .background(AirTheme.subtleBg)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(AirTheme.border, lineWidth: 1)
        )
    }

    // MARK: - Wi-Fi Provisioning Card

    private var wifiProvisionCard: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("向 USB 设备一键下发热点 Wi-Fi", systemImage: "wifi.circle")
                        .font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Text("免小屏输入密码")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                if vm.usbDevices.isEmpty {
                    Text("通过 USB 连接设备后，可直接把本机热点 SSID 和密码推送到设备并自动开启无线调试（密码仅驻留内存，不写日志）。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Text("目标设备")
                                .font(.system(size: 12))
                                .frame(width: 60, alignment: .leading)
                            Picker("", selection: $vm.selectedUsbSerial) {
                                ForEach(vm.usbDevices) { dev in
                                    Text("\(dev.displayTitle) (\(dev.serial))").tag(dev.serial)
                                }
                            }
                            .labelsHidden()
                        }

                        HStack(spacing: 8) {
                            Text("热点名称")
                                .font(.system(size: 12))
                                .frame(width: 60, alignment: .leading)
                            TextField("输入本机热点 SSID", text: $vm.wifiSSID)
                                .textFieldStyle(.roundedBorder)
                        }

                        HStack(spacing: 8) {
                            Text("加密方式")
                                .font(.system(size: 12))
                                .frame(width: 60, alignment: .leading)
                            Picker("", selection: $vm.wifiSecurity) {
                                ForEach(WifiSecurityType.allCases) { sec in
                                    Text(sec.label).tag(sec)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                        }

                        if vm.wifiSecurity != .open {
                            HStack(spacing: 8) {
                                Text("热点密码")
                                    .font(.system(size: 12))
                                    .frame(width: 60, alignment: .leading)
                                SecureField("输入热点密码（仅内存使用，不落盘）", text: $vm.wifiPassword)
                                    .textFieldStyle(.roundedBorder)
                            }
                        }

                        HStack {
                            Toggle("连上后自动执行 tcpip :\(vm.targetPort) 并连接", isOn: $vm.autoEnableTcpipAfterWifi)
                                .toggleStyle(.checkbox)
                                .font(.system(size: 12))
                            Spacer()
                            Button {
                                vm.pushWifiToSelectedUsb()
                            } label: {
                                Label("下发并启用无线 ADB", systemImage: "paperplane.fill")
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(AirTheme.accent)
                            .disabled(vm.isBusy || vm.wifiSSID.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Hotspot Clients Card

    private var hotspotClientsCard: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("热点连接设备列表", systemImage: "list.bullet.rectangle.portrait")
                        .font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Toggle("含历史租约", isOn: $vm.showOfflineLeases)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 11.5))
                }

                if !vm.snapshot.hotspot.isActive {
                    VStack(spacing: 6) {
                        Image(systemName: "wifi.exclamationmark")
                            .font(.system(size: 22))
                            .foregroundStyle(AirTheme.warning)
                        Text("热点尚未激活")
                            .font(.system(size: 12.5, weight: .medium))
                        Text("点击顶部「共享设置」开启互联网共享后，连入热点的设备将自动出现在这里。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                } else if vm.visibleClients.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "dot.radiowaves.left.and.right")
                            .font(.system(size: 22))
                            .foregroundStyle(.secondary)
                        Text("暂无设备连入热点")
                            .font(.system(size: 12.5, weight: .medium))
                        Text("让目标设备连接本机热点，或使用左侧「下发热点 Wi-Fi」自动接入。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                } else {
                    VStack(spacing: 8) {
                        ForEach(vm.visibleClients) { client in
                            clientRow(client)
                        }
                    }
                }
            }
        }
    }

    private func clientRow(_ client: HotspotClient) -> some View {
        HStack(spacing: 10) {
            Circle()
                .fill(client.isOnlineInArp ? AirTheme.success : Color.secondary.opacity(0.4))
                .frame(width: 9, height: 9)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(client.displayName)
                        .font(.system(size: 13, weight: .semibold))
                    if client.adbSerial != nil {
                        StatusPill(text: "已连 ADB", color: AirTheme.wirelessPurple)
                    } else if client.isOnlineInArp {
                        StatusPill(text: "在线", color: AirTheme.success)
                    } else {
                        StatusPill(text: "历史租约", color: .secondary)
                    }
                }
                HStack(spacing: 6) {
                    MonoChip(text: client.ipAddress)
                    if !client.macAddress.isEmpty {
                        MonoChip(text: client.macAddress)
                    }
                }
            }

            Spacer()

            HStack(spacing: 6) {
                if let serial = client.adbSerial {
                    Button("断开") {
                        vm.disconnect(serial: serial)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(vm.isBusy)
                } else {
                    Button("连接 :\(vm.targetPort)") {
                        vm.connectClient(client)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .tint(AirTheme.accent)
                    .disabled(vm.isBusy)
                }

                Button {
                    vm.copyToClipboard(client.ipAddress, label: "设备 IP")
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("复制 IP")
            }
        }
        .padding(10)
        .background(AirTheme.subtleBg)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(AirTheme.border, lineWidth: 1)
        )
    }

    // MARK: - Manual Connect Card

    private var manualConnectCard: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: 8) {
                Label("手动连接无线地址", systemImage: "link")
                    .font(.system(size: 13.5, weight: .semibold))

                HStack(spacing: 8) {
                    TextField("例如 192.168.2.4 或 192.168.2.4:5555", text: $vm.manualAddress)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                        .onSubmit {
                            vm.connectManualAddress()
                        }

                    Text("默认端口")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)

                    TextField("5555", text: $vm.defaultPortText)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                        .frame(width: 62)

                    Button("连接") {
                        vm.connectManualAddress()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AirTheme.accent)
                    .disabled(vm.isBusy || vm.manualAddress.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    // MARK: - Live Log Panel

    private var logPanel: some View {
        VStack(spacing: 0) {
            HStack {
                Label("实时调试日志", systemImage: "text.alignleft")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Button("复制全部") {
                    vm.copyAllLogs()
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11.5))

                Button("清空") {
                    vm.clearLogs()
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11.5))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(AirTheme.cardBg)

            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(vm.logs) { entry in
                            HStack(alignment: .top, spacing: 8) {
                                Text(AirADBViewModel.timeFormatter.string(from: entry.timestamp))
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                Text(levelLabel(entry.level))
                                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(levelColor(entry.level))
                                    .frame(width: 36, alignment: .leading)
                                Text(entry.message)
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .id(entry.id)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }
                .background(Color(nsColor: .textBackgroundColor))
                .onChange(of: vm.logs.count) { _ in
                    if let last = vm.logs.last {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }
        }
    }

    private func levelLabel(_ level: LogLevel) -> String {
        switch level {
        case .info: return "INFO"
        case .success: return "OK"
        case .warning: return "WARN"
        case .error: return "ERR"
        }
    }

    private func levelColor(_ level: LogLevel) -> Color {
        switch level {
        case .info: return .secondary
        case .success: return AirTheme.success
        case .warning: return AirTheme.warning
        case .error: return AirTheme.danger
        }
    }

    // MARK: - Footer Bar

    private var footerBar: some View {
        HStack(spacing: 10) {
            Text(vm.statusBanner)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer()

            Toggle("每 6 秒自动刷新", isOn: $vm.autoRefreshEnabled)
                .toggleStyle(.checkbox)
                .font(.system(size: 11.5))

            Button {
                vm.showLogsPanel.toggle()
            } label: {
                Label(vm.showLogsPanel ? "隐藏日志" : "显示日志", systemImage: "terminal")
                    .font(.system(size: 11.5))
            }
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(AirTheme.cardBg)
    }
}
