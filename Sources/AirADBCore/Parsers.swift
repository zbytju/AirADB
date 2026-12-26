import Foundation

public enum AirADBParsers {

    // MARK: - DHCP Leases (/var/db/dhcpd_leases)

    public static func parseDhcpLeases(_ text: String) -> [DhcpLease] {
        var results: [DhcpLease] = []
        var inBlock = false
        var name = ""
        var ip = ""
        var mac = ""
        var leaseHex = ""

        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line == "{" {
                inBlock = true
                name = ""
                ip = ""
                mac = ""
                leaseHex = ""
                continue
            }
            if line == "}" {
                if inBlock, !ip.isEmpty {
                    results.append(DhcpLease(name: name, ipAddress: ip, macAddress: mac, leaseHex: leaseHex))
                }
                inBlock = false
                continue
            }
            guard inBlock, let eq = line.firstIndex(of: "=") else { continue }
            let key = String(line[..<eq]).trimmingCharacters(in: .whitespaces)
            let value = String(line[line.index(after: eq)...]).trimmingCharacters(in: .whitespaces)

            switch key {
            case "name":
                name = value
            case "ip_address":
                ip = value
            case "hw_address":
                mac = normalizeMac(value)
            case "lease":
                leaseHex = value
            default:
                break
            }
        }
        return results
    }

    public static func normalizeMac(_ raw: String) -> String {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let comma = cleaned.firstIndex(of: ",") {
            cleaned = String(cleaned[cleaned.index(after: comma)...])
        }
        let parts = cleaned.split(separator: ":").map { seg -> String in
            let s = String(seg).lowercased()
            return s.count == 1 ? "0" + s : s
        }
        if parts.count == 6 {
            return parts.joined(separator: ":")
        }
        return cleaned.lowercased()
    }

    // MARK: - ARP Table (`arp -an -i bridge100`)

    public static func parseArpTable(_ text: String, gatewayIP: String = "") -> [ArpEntry] {
        var entries: [ArpEntry] = []
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = String(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            guard let openParen = line.firstIndex(of: "("),
                  let closeParen = line.firstIndex(of: ")"),
                  openParen < closeParen else { continue }
            let ip = String(line[line.index(after: openParen)..<closeParen])
            if ip == gatewayIP { continue }
            if isMulticastOrBroadcast(ip) { continue }

            let afterParen = String(line[line.index(after: closeParen)...])
            let tokens = afterParen.split(whereSeparator: \.isWhitespace).map(String.init)
            guard let atIdx = tokens.firstIndex(of: "at"), atIdx + 1 < tokens.count else { continue }
            let rawMac = tokens[atIdx + 1]
            if rawMac == "(incomplete)" || rawMac.lowercased() == "ff:ff:ff:ff:ff:ff" { continue }

            var iface = ""
            if let onIdx = tokens.firstIndex(of: "on"), onIdx + 1 < tokens.count {
                iface = tokens[onIdx + 1]
            }
            let isPerm = tokens.contains("permanent")
            entries.append(
                ArpEntry(
                    ipAddress: ip,
                    macAddress: normalizeMac(rawMac),
                    interfaceName: iface,
                    isPermanent: isPerm
                )
            )
        }
        return entries
    }

    public static func isMulticastOrBroadcast(_ ip: String) -> Bool {
        let parts = ip.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return true }
        if parts[0] >= 224 { return true }
        if parts[3] == 255 || parts[3] == 0 { return true }
        return false
    }

    // MARK: - Merge Hotspot Clients (ARP + DHCP + ADB)

    public static func mergeHotspotClients(
        leases: [DhcpLease],
        arpEntries: [ArpEntry],
        adbDevices: [AdbDevice],
        gatewayIP: String
    ) -> [HotspotClient] {
        let subnetPrefix = ipv4SubnetPrefix(gatewayIP)

        var byIP: [String: HotspotClient] = [:]
        var nameByMac: [String: String] = [:]

        for lease in leases {
            if !lease.macAddress.isEmpty && !lease.name.isEmpty {
                nameByMac[lease.macAddress] = lease.name
            }
            if !subnetPrefix.isEmpty && !lease.ipAddress.hasPrefix(subnetPrefix) { continue }
            if lease.ipAddress == gatewayIP || isMulticastOrBroadcast(lease.ipAddress) { continue }

            byIP[lease.ipAddress] = HotspotClient(
                ipAddress: lease.ipAddress,
                macAddress: lease.macAddress,
                hostname: lease.name,
                isOnlineInArp: false,
                adbSerial: nil
            )
        }

        for arp in arpEntries {
            if !subnetPrefix.isEmpty && !arp.ipAddress.hasPrefix(subnetPrefix) { continue }
            if arp.ipAddress == gatewayIP || isMulticastOrBroadcast(arp.ipAddress) { continue }
            if arp.isPermanent { continue }

            if var existing = byIP[arp.ipAddress] {
                existing.isOnlineInArp = true
                if existing.macAddress.isEmpty {
                    existing.macAddress = arp.macAddress
                }
                if existing.hostname.isEmpty, let matchedName = nameByMac[arp.macAddress] {
                    existing.hostname = matchedName
                }
                byIP[arp.ipAddress] = existing
            } else {
                byIP[arp.ipAddress] = HotspotClient(
                    ipAddress: arp.ipAddress,
                    macAddress: arp.macAddress,
                    hostname: nameByMac[arp.macAddress] ?? "",
                    isOnlineInArp: true,
                    adbSerial: nil
                )
            }
        }

        // Attach wireless ADB serial matches
        for device in adbDevices where device.kind == .wireless && device.isOnline {
            guard let ip = device.ipAddressIfWireless else { continue }
            if var client = byIP[ip] {
                client.adbSerial = device.serial
                client.isOnlineInArp = true
                if client.hostname.isEmpty && !device.model.isEmpty {
                    client.hostname = device.model
                }
                byIP[ip] = client
            } else if !subnetPrefix.isEmpty && ip.hasPrefix(subnetPrefix) {
                byIP[ip] = HotspotClient(
                    ipAddress: ip,
                    macAddress: "",
                    hostname: device.model,
                    isOnlineInArp: true,
                    adbSerial: device.serial
                )
            }
        }

        return byIP.values.sorted { lhs, rhs in
            if lhs.isOnlineInArp != rhs.isOnlineInArp {
                return lhs.isOnlineInArp && !rhs.isOnlineInArp
            }
            if (lhs.adbSerial != nil) != (rhs.adbSerial != nil) {
                return lhs.adbSerial != nil
            }
            return compareIPv4(lhs.ipAddress, rhs.ipAddress)
        }
    }

    public static func ipv4SubnetPrefix(_ gatewayIP: String) -> String {
        let parts = gatewayIP.split(separator: ".")
        guard parts.count == 4 else { return "" }
        return "\(parts[0]).\(parts[1]).\(parts[2])."
    }

    public static func compareIPv4(_ a: String, _ b: String) -> Bool {
        let pa = a.split(separator: ".").compactMap { Int($0) }
        let pb = b.split(separator: ".").compactMap { Int($0) }
        if pa.count == 4 && pb.count == 4 {
            for idx in 0..<4 where pa[idx] != pb[idx] {
                return pa[idx] < pb[idx]
            }
        }
        return a < b
    }

    // MARK: - ADB Devices (`adb devices -l`)

    public static func parseAdbDevices(_ text: String) -> [AdbDevice] {
        var devices: [AdbDevice] = []
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("List of devices") || line.hasPrefix("*") {
                continue
            }
            let tokens = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard tokens.count >= 2 else { continue }
            let serial = tokens[0]
            let state = tokens[1]

            var product = ""
            var model = ""
            var deviceName = ""
            var transportId = ""

            for token in tokens.dropFirst(2) {
                if let colon = token.firstIndex(of: ":") {
                    let k = String(token[..<colon])
                    let v = String(token[token.index(after: colon)...])
                    switch k {
                    case "product": product = v
                    case "model": model = v
                    case "device": deviceName = v
                    case "transport_id": transportId = v
                    default: break
                    }
                }
            }

            let kind: AdbConnectionKind
            if serial.contains(":") || serial.contains("_adb-tls-connect") {
                kind = .wireless
            } else if !serial.isEmpty {
                kind = .usb
            } else {
                kind = .unknown
            }

            devices.append(
                AdbDevice(
                    serial: serial,
                    state: state,
                    product: product,
                    model: model,
                    deviceName: deviceName,
                    transportId: transportId,
                    kind: kind
                )
            )
        }
        return devices
    }

    // MARK: - Device Detail Parsing (Battery, Wi-Fi, IP)

    public static func parseBatteryDump(_ text: String) -> (level: Int?, isCharging: Bool) {
        var level: Int?
        var ac = false
        var usb = false
        var wireless = false
        var statusCharging = false

        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("level:") {
                level = Int(line.replacingOccurrences(of: "level:", with: "").trimmingCharacters(in: .whitespaces))
            } else if line.hasPrefix("AC powered:") {
                ac = line.lowercased().contains("true")
            } else if line.hasPrefix("USB powered:") {
                usb = line.lowercased().contains("true")
            } else if line.hasPrefix("Wireless powered:") {
                wireless = line.lowercased().contains("true")
            } else if line.hasPrefix("status:") {
                let code = line.replacingOccurrences(of: "status:", with: "").trimmingCharacters(in: .whitespaces)
                statusCharging = (code == "2" || code == "5")
            }
        }
        return (level, ac || usb || wireless || statusCharging)
    }

    public static func parseWlanIPv4(_ text: String) -> String {
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let inetRange = line.range(of: "inet ") else { continue }
            let rest = line[inetRange.upperBound...]
            if let token = rest.split(whereSeparator: \.isWhitespace).first {
                let ip = String(token).split(separator: "/").first.map(String.init) ?? ""
                if !ip.isEmpty && !ip.hasPrefix("127.") {
                    return ip
                }
            }
        }
        return ""
    }

    public static func parseWifiStatus(_ text: String) -> (enabled: Bool?, ssid: String, rssi: Int?) {
        var enabled: Bool?
        var ssid = ""
        var rssi: Int?

        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("Wifi is enabled") || line.hasPrefix("Wi-Fi is enabled") {
                enabled = true
            } else if line.hasPrefix("Wifi is disabled") || line.hasPrefix("Wi-Fi is disabled") {
                enabled = false
            }

            if let range = line.range(of: "Wifi is connected to \"") {
                let tail = line[range.upperBound...]
                if let endQuote = tail.firstIndex(of: "\"") {
                    ssid = String(tail[..<endQuote])
                }
            } else if ssid.isEmpty, let ssidRange = line.range(of: "SSID: ") {
                let tail = line[ssidRange.upperBound...]
                let candidate = tail.split(separator: ",").first.map {
                    String($0).trimmingCharacters(in: CharacterSet(charactersIn: " \""))
                } ?? ""
                if !candidate.isEmpty && candidate != "<unknown ssid>" {
                    ssid = candidate
                }
            }

            if let rssiRange = line.range(of: "RSSI: ") {
                let tail = line[rssiRange.upperBound...]
                if let first = tail.split(whereSeparator: { $0 == "," || $0.isWhitespace }).first,
                   let val = Int(first), val > -120 && val < 0 {
                    rssi = val
                }
            }
        }
        return (enabled, ssid, rssi)
    }

    // MARK: - macOS Bridge & Route Parsing

    public static func parseBridgeIfconfig(_ text: String) -> (isUp: Bool, ip: String, apMember: String) {
        var isUp = false
        var ip = ""
        var apMember = ""

        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("status: active") {
                isUp = true
            } else if line.hasPrefix("inet ") {
                let parts = line.split(whereSeparator: \.isWhitespace).map(String.init)
                if parts.count >= 2 {
                    ip = parts[1]
                }
            } else if line.hasPrefix("member: ") {
                let parts = line.split(whereSeparator: \.isWhitespace).map(String.init)
                if parts.count >= 2 {
                    apMember = parts[1]
                }
            }
        }
        if !ip.isEmpty && !isUp {
            isUp = text.contains("UP") && text.contains("RUNNING")
        }
        return (isUp, ip, apMember)
    }

    public static func parseRouteInterface(_ text: String) -> String {
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("interface:") {
                return line.replacingOccurrences(of: "interface:", with: "").trimmingCharacters(in: .whitespaces)
            }
        }
        return ""
    }

    public static func parseTunInterfaceFromIfconfig(_ text: String) -> (iface: String, ip: String)? {
        var currentIface = ""
        var fallback: (String, String)?
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let raw = String(rawLine)
            if !raw.hasPrefix("\t") && !raw.hasPrefix(" "), let colon = raw.firstIndex(of: ":") {
                currentIface = String(raw[..<colon])
                continue
            }
            guard currentIface.hasPrefix("utun") else { continue }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("inet ") {
                let parts = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
                if parts.count >= 2 {
                    let ip = parts[1]
                    if ip.hasPrefix("198.18.") || ip.hasPrefix("198.19.") {
                        return (currentIface, ip)
                    }
                    if fallback == nil {
                        fallback = (currentIface, ip)
                    }
                }
            }
        }
        return fallback
    }

    /// Safely quotes a single argument for Android `adb shell` sh execution.
    public static func posixShellQuote(_ raw: String) -> String {
        "'" + raw.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
    }
}
