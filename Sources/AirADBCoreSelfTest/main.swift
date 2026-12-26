import Foundation
import AirADBCore

@main
struct AirADBCoreSelfTest {
    static var passed = 0
    static var failed = 0

    static func expect(_ condition: Bool, _ message: String) {
        if condition {
            passed += 1
        } else {
            failed += 1
            fputs("FAIL: \(message)\n", stderr)
        }
    }

    static func main() {
        testDhcpLeasesParsing()
        testArpTableParsing()
        testMergeHotspotClients()
        testAdbDevicesParsing()
        testBatteryAndWifiParsing()
        testBridgeAndTunParsing()
        testPosixShellQuoting()

        print("AirADBCoreSelfTest: \(passed) passed, \(failed) failed")
        if failed > 0 {
            exit(1)
        }
    }

    static func testDhcpLeasesParsing() {
        let sample = """
        {
        \tname=DemoWatch
        \tip_address=192.168.2.4
        \thw_address=1,fe:24:5e:16:2a:b0
        \tidentifier=1,fe:24:5e:16:2a:b0
        \tlease=0x6b2e4477
        }
        {
        \tip_address=192.168.2.5
        \thw_address=1,3a:c7:8:b3:d3:1
        \tname=TestPhone
        }
        """
        let leases = AirADBParsers.parseDhcpLeases(sample)
        expect(leases.count == 2, "Expected 2 DHCP leases")
        expect(leases[0].name == "DemoWatch", "Lease 0 name")
        expect(leases[0].ipAddress == "192.168.2.4", "Lease 0 IP")
        expect(leases[0].macAddress == "fe:24:5e:16:2a:b0", "Lease 0 MAC")
        expect(leases[1].macAddress == "3a:c7:08:b3:d3:01", "Lease 1 zero-padded MAC")
    }

    static func testArpTableParsing() {
        let sample = """
        ? (192.168.2.1) at ca:80:6d:43:b2:64 on bridge100 ifscope permanent [bridge]
        ? (192.168.2.4) at fe:24:5e:16:2a:b0 on bridge100 ifscope [bridge]
        ? (192.168.2.9) at (incomplete) on bridge100 ifscope [bridge]
        ? (224.0.0.251) at 1:0:5e:0:0:fb on bridge100 ifscope permanent [ethernet]
        """
        let entries = AirADBParsers.parseArpTable(sample, gatewayIP: "192.168.2.1")
        expect(entries.count == 1, "Only active client ARP entry should remain")
        expect(entries[0].ipAddress == "192.168.2.4", "ARP client IP")
        expect(entries[0].macAddress == "fe:24:5e:16:2a:b0", "ARP client MAC")
        expect(entries[0].interfaceName == "bridge100", "ARP interface")
        expect(!entries[0].isPermanent, "ARP non-permanent")
    }

    static func testMergeHotspotClients() {
        let leases = [
            DhcpLease(name: "OfflineDevice", ipAddress: "192.168.2.2", macAddress: "aa:bb:cc:dd:ee:02"),
            DhcpLease(name: "ActiveWatch", ipAddress: "192.168.2.10", macAddress: "aa:bb:cc:dd:ee:10")
        ]
        let arp = [
            ArpEntry(ipAddress: "192.168.2.10", macAddress: "aa:bb:cc:dd:ee:10", interfaceName: "bridge100", isPermanent: false)
        ]
        let adb = [
            AdbDevice(serial: "192.168.2.10:5555", state: "device", model: "DemoWatch", kind: .wireless)
        ]
        let merged = AirADBParsers.mergeHotspotClients(leases: leases, arpEntries: arp, adbDevices: adb, gatewayIP: "192.168.2.1")
        expect(merged.count == 2, "Merged client count")
        expect(merged[0].ipAddress == "192.168.2.10", "Online client sorted first")
        expect(merged[0].isOnlineInArp, "First client online")
        expect(merged[0].adbSerial == "192.168.2.10:5555", "First client ADB serial matched")
        expect(!merged[1].isOnlineInArp, "Second client historical lease only")
    }

    static func testAdbDevicesParsing() {
        let sample = """
        List of devices attached
        ABCDEF01               device usb:34676736X product:watch_demo model:DemoWatch device:watch_demo transport_id:1
        192.168.2.10:5555      device product:watch_demo model:DemoWatch device:watch_demo transport_id:2
        192.168.2.11:5555      offline transport_id:3
        """
        let devs = AirADBParsers.parseAdbDevices(sample)
        expect(devs.count == 3, "Parsed 3 ADB entries")
        expect(devs[0].kind == .usb && devs[0].isOnline, "USB device parsed")
        expect(devs[1].kind == .wireless && devs[1].ipAddressIfWireless == "192.168.2.10", "Wireless device parsed")
        expect(!devs[2].isOnline && devs[2].state == "offline", "Offline wireless device parsed")
    }

    static func testBatteryAndWifiParsing() {
        let batt = """
        Current Battery Service state:
          AC powered: false
          USB powered: true
          Wireless powered: false
          status: 2
          level: 78
        """
        let b = AirADBParsers.parseBatteryDump(batt)
        expect(b.level == 78, "Battery level 78")
        expect(b.isCharging, "Battery charging true")

        let wifi = """
        Wifi is enabled
        Wifi is connected to "DemoHotspot"
        WifiInfo: SSID: DemoHotspot, BSSID: aa:bb:cc:dd:ee:ff, RSSI: -48, Link speed: 150Mbps
        """
        let w = AirADBParsers.parseWifiStatus(wifi)
        expect(w.enabled == true, "Wi-Fi enabled")
        expect(w.ssid == "DemoHotspot", "Wi-Fi SSID extracted")
        expect(w.rssi == -48, "Wi-Fi RSSI extracted")

        let ipOut = "12: wlan0    inet 192.168.2.10/24 brd 192.168.2.255 scope global wlan0"
        expect(AirADBParsers.parseWlanIPv4(ipOut) == "192.168.2.10", "wlan0 IPv4 extracted")
    }

    static func testBridgeAndTunParsing() {
        let bridgeOut = """
        bridge100: flags=8a63<UP,BROADCAST,SMART,RUNNING,ALLMULTI,SIMPLEX,MULTICAST> mtu 1500
        \tinet 192.168.2.1 netmask 0xffffff00 broadcast 192.168.2.255
        \tmember: ap1 flags=3<LEARNING,DISCOVER>
        \tstatus: active
        """
        let b = AirADBParsers.parseBridgeIfconfig(bridgeOut)
        expect(b.isUp && b.ip == "192.168.2.1" && b.apMember == "ap1", "Bridge100 parsed")

        let ifOut = """
        utun3: flags=8051<UP,POINTOPOINT,RUNNING,MULTICAST> mtu 1000
        utun4: flags=8051<UP,POINTOPOINT,RUNNING,MULTICAST> mtu 1500
        \tinet 198.18.0.1 --> 198.18.0.1 netmask 0xfffffffc
        """
        let tun = AirADBParsers.parseTunInterfaceFromIfconfig(ifOut)
        expect(tun?.iface == "utun4" && tun?.ip == "198.18.0.1", "Fake-IP TUN interface preferred")

        let routeOut = """
           route to: 192.168.2.4
        destination: 192.168.2.4
          interface: bridge100
        """
        expect(AirADBParsers.parseRouteInterface(routeOut) == "bridge100", "Route interface parsed")
    }

    static func testPosixShellQuoting() {
        expect(AirADBParsers.posixShellQuote("Demo Hotspot") == "'Demo Hotspot'", "Space quoting")
        expect(AirADBParsers.posixShellQuote("a'b") == "'a'\"'\"'b'", "Single quote escaping")
    }
}
