import Foundation

public struct HotspotStatus: Equatable, Sendable {
    public var isActive: Bool
    public var bridgeInterface: String
    public var gatewayIP: String
    public var subnetCIDR: String
    public var uplinkInterface: String
    public var uplinkIP: String
    public var sharingInterface: String
    public var apMemberInterface: String
    public var ipForwardingEnabled: Bool
    public var configuredSSID: String

    public init(
        isActive: Bool = false,
        bridgeInterface: String = "bridge100",
        gatewayIP: String = "",
        subnetCIDR: String = "",
        uplinkInterface: String = "",
        uplinkIP: String = "",
        sharingInterface: String = "",
        apMemberInterface: String = "",
        ipForwardingEnabled: Bool = false,
        configuredSSID: String = ""
    ) {
        self.isActive = isActive
        self.bridgeInterface = bridgeInterface
        self.gatewayIP = gatewayIP
        self.subnetCIDR = subnetCIDR
        self.uplinkInterface = uplinkInterface
        self.uplinkIP = uplinkIP
        self.sharingInterface = sharingInterface
        self.apMemberInterface = apMemberInterface
        self.ipForwardingEnabled = ipForwardingEnabled
        self.configuredSSID = configuredSSID
    }
}

public struct DhcpLease: Equatable, Sendable {
    public var name: String
    public var ipAddress: String
    public var macAddress: String
    public var leaseHex: String

    public init(name: String, ipAddress: String, macAddress: String, leaseHex: String = "") {
        self.name = name
        self.ipAddress = ipAddress
        self.macAddress = macAddress
        self.leaseHex = leaseHex
    }
}

public struct ArpEntry: Equatable, Sendable {
    public var ipAddress: String
    public var macAddress: String
    public var interfaceName: String
    public var isPermanent: Bool

    public init(ipAddress: String, macAddress: String, interfaceName: String, isPermanent: Bool = false) {
        self.ipAddress = ipAddress
        self.macAddress = macAddress
        self.interfaceName = interfaceName
        self.isPermanent = isPermanent
    }
}

public struct HotspotClient: Identifiable, Equatable, Sendable {
    public var id: String { ipAddress }
    public var ipAddress: String
    public var macAddress: String
    public var hostname: String
    public var isOnlineInArp: Bool
    public var adbSerial: String?

    public init(
        ipAddress: String,
        macAddress: String,
        hostname: String,
        isOnlineInArp: Bool,
        adbSerial: String? = nil
    ) {
        self.ipAddress = ipAddress
        self.macAddress = macAddress
        self.hostname = hostname
        self.isOnlineInArp = isOnlineInArp
        self.adbSerial = adbSerial
    }

    public var displayName: String {
        hostname.isEmpty ? ipAddress : hostname
    }
}

public enum AdbConnectionKind: String, Equatable, Sendable {
    case usb
    case wireless
    case unknown
}

public struct AdbDevice: Identifiable, Equatable, Sendable {
    public var id: String { serial }
    public var serial: String
    public var state: String
    public var product: String
    public var model: String
    public var deviceName: String
    public var transportId: String
    public var kind: AdbConnectionKind

    // Enriched live properties
    public var androidVersion: String
    public var batteryLevel: Int?
    public var isCharging: Bool
    public var wifiEnabled: Bool?
    public var wifiSSID: String
    public var wifiIP: String
    public var wifiRSSI: Int?
    public var tcpPort: Int?
    public var stayAwakeEnabled: Bool
    public var wifiNeverSleep: Bool

    public init(
        serial: String,
        state: String,
        product: String = "",
        model: String = "",
        deviceName: String = "",
        transportId: String = "",
        kind: AdbConnectionKind = .unknown,
        androidVersion: String = "",
        batteryLevel: Int? = nil,
        isCharging: Bool = false,
        wifiEnabled: Bool? = nil,
        wifiSSID: String = "",
        wifiIP: String = "",
        wifiRSSI: Int? = nil,
        tcpPort: Int? = nil,
        stayAwakeEnabled: Bool = false,
        wifiNeverSleep: Bool = false
    ) {
        self.serial = serial
        self.state = state
        self.product = product
        self.model = model
        self.deviceName = deviceName
        self.transportId = transportId
        self.kind = kind
        self.androidVersion = androidVersion
        self.batteryLevel = batteryLevel
        self.isCharging = isCharging
        self.wifiEnabled = wifiEnabled
        self.wifiSSID = wifiSSID
        self.wifiIP = wifiIP
        self.wifiRSSI = wifiRSSI
        self.tcpPort = tcpPort
        self.stayAwakeEnabled = stayAwakeEnabled
        self.wifiNeverSleep = wifiNeverSleep
    }

    public var displayTitle: String {
        if !model.isEmpty { return model }
        if !deviceName.isEmpty { return deviceName }
        return serial
    }

    public var isOnline: Bool {
        state == "device"
    }

    public var ipAddressIfWireless: String? {
        guard kind == .wireless else { return nil }
        if let colon = serial.lastIndex(of: ":") {
            return String(serial[..<colon])
        }
        return nil
    }
}

public enum ProxyCoexistenceHealth: String, Equatable, Sendable {
    case clean
    case compatible
    case warning
}

public struct ProxyTunStatus: Equatable, Sendable {
    public var tunDetected: Bool
    public var tunInterface: String
    public var tunAddress: String
    public var mihomoSocketDetected: Bool
    public var mihomoSocketPath: String
    public var mihomoAllowLan: Bool?
    public var mihomoStack: String
    public var hotspotRouteInterface: String
    public var health: ProxyCoexistenceHealth
    public var summary: String
    public var detail: String

    public init(
        tunDetected: Bool = false,
        tunInterface: String = "",
        tunAddress: String = "",
        mihomoSocketDetected: Bool = false,
        mihomoSocketPath: String = "",
        mihomoAllowLan: Bool? = nil,
        mihomoStack: String = "",
        hotspotRouteInterface: String = "",
        health: ProxyCoexistenceHealth = .clean,
        summary: String = "未检测到 TUN 代理",
        detail: String = ""
    ) {
        self.tunDetected = tunDetected
        self.tunInterface = tunInterface
        self.tunAddress = tunAddress
        self.mihomoSocketDetected = mihomoSocketDetected
        self.mihomoSocketPath = mihomoSocketPath
        self.mihomoAllowLan = mihomoAllowLan
        self.mihomoStack = mihomoStack
        self.hotspotRouteInterface = hotspotRouteInterface
        self.health = health
        self.summary = summary
        self.detail = detail
    }
}

public enum WifiSecurityType: String, CaseIterable, Identifiable, Sendable {
    case wpa2 = "wpa2"
    case wpa3 = "wpa3"
    case open = "open"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .wpa2: return "WPA2 个人级"
        case .wpa3: return "WPA3"
        case .open: return "无密码"
        }
    }
}

public enum LogLevel: String, Sendable {
    case info
    case success
    case warning
    case error
}

public struct LogEntry: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var timestamp: Date
    public var level: LogLevel
    public var message: String

    public init(id: UUID = UUID(), timestamp: Date = Date(), level: LogLevel = .info, message: String) {
        self.id = id
        self.timestamp = timestamp
        self.level = level
        self.message = message
    }
}

public struct SnapshotReport: Equatable, Sendable {
    public var adbPath: String?
    public var adbServerRunning: Bool
    public var hotspot: HotspotStatus
    public var proxyTun: ProxyTunStatus
    public var clients: [HotspotClient]
    public var devices: [AdbDevice]
    public var refreshedAt: Date

    public init(
        adbPath: String? = nil,
        adbServerRunning: Bool = false,
        hotspot: HotspotStatus = HotspotStatus(),
        proxyTun: ProxyTunStatus = ProxyTunStatus(),
        clients: [HotspotClient] = [],
        devices: [AdbDevice] = [],
        refreshedAt: Date = Date()
    ) {
        self.adbPath = adbPath
        self.adbServerRunning = adbServerRunning
        self.hotspot = hotspot
        self.proxyTun = proxyTun
        self.clients = clients
        self.devices = devices
        self.refreshedAt = refreshedAt
    }
}
