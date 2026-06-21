import Cocoa
import CoreWLAN

// =====================================================================
// MARK: - Model
// =====================================================================

struct Device {
    var ip: String
    var ipValue: UInt32          // host-order, for sorting
    var mac: String?             // "AA:BB:CC:DD:EE:FF"
    var vendor: String?          // from OUI table
    var hostname: String?        // reverse DNS (PTR)
    var bonjourName: String?     // mDNS / Bonjour advertised name
    var services: Set<String> = []   // friendly mDNS service labels
    var rttMs: Double?           // round-trip from the ping sweep
    var isGateway = false
    var isSelf = false

    /// Best human-readable name we could find for this device.
    var displayName: String {
        if let b = bonjourName, !b.isEmpty { return b }
        if let h = hostname, !h.isEmpty {
            // Trim a trailing ".local"/"." that reverse DNS often appends.
            var s = h
            if s.hasSuffix(".") { s.removeLast() }
            if s.lowercased().hasSuffix(".local") { s.removeLast(6) }
            return s
        }
        if !services.isEmpty { return services.sorted().joined(separator: ", ") }
        if let v = vendor, !v.isEmpty { return v }
        return "Unknown device"
    }

    /// True when the MAC is a locally-administered / randomized address
    /// (bit 0x02 of the first octet). Phones rotate these for privacy.
    var hasRandomMAC: Bool {
        guard let mac = mac,
              let first = mac.split(separator: ":").first,
              let byte = UInt8(first, radix: 16) else { return false }
        return (byte & 0x02) != 0 && (byte & 0x01) == 0
    }
}

// =====================================================================
// MARK: - Shell helper
// =====================================================================

enum Shell {
    /// Runs a command, returns stdout (or "" on failure). Synchronous.
    static func run(_ path: String, _ args: [String], timeout: TimeInterval = 8) -> String {
        let task = Process()
        task.launchPath = path
        task.arguments = args
        let outPipe = Pipe()
        task.standardOutput = outPipe
        task.standardError = Pipe()
        do { try task.run() } catch { return "" }

        // Guard against a process that never exits.
        let deadline = DispatchTime.now() + timeout
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            task.waitUntilExit()
            group.leave()
        }
        if group.wait(timeout: deadline) == .timedOut {
            task.terminate()
        }
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8) ?? ""
    }
}

// =====================================================================
// MARK: - IPv4 helpers
// =====================================================================

enum IPv4 {
    static func toUInt32(_ ip: String) -> UInt32? {
        var addr = in_addr()
        let ok = ip.withCString { inet_pton(AF_INET, $0, &addr) }
        guard ok == 1 else { return nil }
        return UInt32(bigEndian: addr.s_addr)   // network -> host order
    }

    static func toString(_ value: UInt32) -> String {
        var addr = in_addr(s_addr: value.bigEndian)   // host -> network order
        var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        inet_ntop(AF_INET, &addr, &buf, socklen_t(INET_ADDRSTRLEN))
        return String(cString: buf)
    }

    static func isPrivate(_ host: UInt32) -> Bool {
        // 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 100.64.0.0/10 (CGNAT)
        if (host & 0xFF00_0000) == 0x0A00_0000 { return true }
        if (host & 0xFFF0_0000) == 0xAC10_0000 { return true }
        if (host & 0xFFFF_0000) == 0xC0A8_0000 { return true }
        if (host & 0xFFC0_0000) == 0x6440_0000 { return true }
        return false
    }
}

// =====================================================================
// MARK: - Network interface discovery
// =====================================================================

struct Interface {
    var name: String
    var ip: UInt32
    var ipString: String
    var netmask: UInt32
    var mac: String?
}

enum Interfaces {
    /// Pick the interface we should scan: a physical "en*" interface that is
    /// up, broadcast-capable, not loopback, not point-to-point (VPN tunnels
    /// like utunN are point-to-point and must be skipped), with a private IP.
    static func chooseLAN() -> Interface? {
        struct Raw { var name: String; var ip: UInt32?; var ipStr: String?
                     var mask: UInt32?; var mac: String?; var flags: UInt32 = 0 }
        var byName: [String: Raw] = [:]

        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return nil }
        defer { freeifaddrs(head) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let p = ptr {
            let ifa = p.pointee
            let name = String(cString: ifa.ifa_name)
            var raw = byName[name] ?? Raw(name: name)
            raw.flags = ifa.ifa_flags
            if let addr = ifa.ifa_addr {
                let family = addr.pointee.sa_family
                if family == sa_family_t(AF_INET) {
                    addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { sin in
                        raw.ip = UInt32(bigEndian: sin.pointee.sin_addr.s_addr)
                    }
                    raw.ipStr = IPv4.toString(raw.ip ?? 0)
                    if let nm = ifa.ifa_netmask {
                        nm.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { sin in
                            raw.mask = UInt32(bigEndian: sin.pointee.sin_addr.s_addr)
                        }
                    }
                } else if family == sa_family_t(AF_LINK) {
                    raw.mac = macFromLinkAddr(addr)
                }
            }
            byName[name] = raw
            ptr = ifa.ifa_next
        }

        let IFF_UP_:    UInt32 = 0x1
        let IFF_BCAST_: UInt32 = 0x2
        let IFF_LOOP_:  UInt32 = 0x8
        let IFF_P2P_:   UInt32 = 0x10

        let candidates = byName.values.filter { r in
            guard let ip = r.ip, r.mask != nil else { return false }
            guard (r.flags & IFF_UP_) != 0,
                  (r.flags & IFF_BCAST_) != 0,
                  (r.flags & IFF_LOOP_) == 0,
                  (r.flags & IFF_P2P_) == 0 else { return false }
            return IPv4.isPrivate(ip)
        }

        // Prefer en0, en1, … then anything else; deterministic ordering.
        func rank(_ name: String) -> Int {
            if name.hasPrefix("en") {
                let n = Int(name.dropFirst(2)) ?? 99
                return n
            }
            return 1000
        }
        guard let best = candidates.sorted(by: { rank($0.name) < rank($1.name) }).first,
              let ip = best.ip, let ipStr = best.ipStr, let mask = best.mask else {
            return nil
        }
        return Interface(name: best.name, ip: ip, ipString: ipStr, netmask: mask, mac: best.mac)
    }

    /// Extract a MAC string from an AF_LINK sockaddr_dl.
    private static func macFromLinkAddr(_ addr: UnsafeMutablePointer<sockaddr>) -> String? {
        return addr.withMemoryRebound(to: sockaddr_dl.self, capacity: 1) { sdl -> String? in
            let dl = sdl.pointee
            let nlen = Int(dl.sdl_nlen)
            let alen = Int(dl.sdl_alen)
            guard alen == 6, nlen + alen <= 12 else { return nil }
            var bytes = [UInt8](repeating: 0, count: alen)
            withUnsafePointer(to: dl.sdl_data) { tuplePtr in
                tuplePtr.withMemoryRebound(to: UInt8.self, capacity: nlen + alen) { u in
                    for i in 0..<alen { bytes[i] = u[nlen + i] }
                }
            }
            return bytes.map { String(format: "%02X", $0) }.joined(separator: ":")
        }
    }
}

// =====================================================================
// MARK: - OUI (MAC vendor) lookup — curated, offline, best-effort
// =====================================================================

enum OUI {
    /// First three octets (uppercase, colon-separated) -> vendor.
    static func vendor(for mac: String) -> String? {
        let parts = mac.uppercased().split(separator: ":")
        guard parts.count >= 3 else { return nil }
        let prefix = parts[0...2].joined(separator: ":")
        return table[prefix]
    }

    static let table: [String: String] = [
        // Apple (a small sample; Apple owns hundreds of OUIs)
        "00:03:93": "Apple", "00:0A:27": "Apple", "00:1B:63": "Apple",
        "00:1E:C2": "Apple", "00:25:00": "Apple", "00:26:BB": "Apple",
        "3C:07:54": "Apple", "40:CB:C0": "Apple", "68:AB:1E": "Apple",
        "7C:D1:C3": "Apple", "8C:85:90": "Apple", "A4:83:E7": "Apple",
        "AC:BC:32": "Apple", "B8:E8:56": "Apple", "DC:A9:04": "Apple",
        "F0:18:98": "Apple", "F4:F1:5A": "Apple", "F8:1E:DF": "Apple",
        // Samsung
        "00:12:FB": "Samsung", "00:1A:8A": "Samsung", "5C:0A:5B": "Samsung",
        "78:1F:DB": "Samsung", "8C:77:12": "Samsung", "AC:5F:3E": "Samsung",
        // Google / Nest
        "00:1A:11": "Google", "3C:5A:B4": "Google", "54:60:09": "Google",
        "F4:F5:D8": "Google", "F4:F5:E8": "Google", "DA:A1:19": "Google",
        // Amazon
        "44:65:0D": "Amazon", "68:37:E9": "Amazon", "74:75:48": "Amazon",
        "F0:81:73": "Amazon", "FC:65:DE": "Amazon", "AC:63:BE": "Amazon",
        // Espressif (ESP32/ESP8266 — common DIY/IoT)
        "24:0A:C4": "Espressif", "30:AE:A4": "Espressif", "84:CC:A8": "Espressif",
        "A4:CF:12": "Espressif", "B4:E6:2D": "Espressif", "EC:FA:BC": "Espressif",
        // Raspberry Pi
        "B8:27:EB": "Raspberry Pi", "DC:A6:32": "Raspberry Pi", "E4:5F:01": "Raspberry Pi",
        "28:CD:C1": "Raspberry Pi",
        // Networking gear
        "00:14:BF": "Cisco-Linksys", "00:18:39": "Cisco-Linksys",
        "00:1D:7E": "Cisco-Linksys", "C0:C1:C0": "Cisco",
        "00:0C:42": "Routerboard/MikroTik", "B8:69:F4": "Routerboard/MikroTik",
        "00:1F:33": "Netgear", "20:E5:2A": "Netgear", "A0:40:A0": "Netgear",
        "C4:04:15": "Netgear",
        "14:CC:20": "TP-Link", "50:C7:BF": "TP-Link", "98:DA:C4": "TP-Link",
        "AC:84:C6": "TP-Link", "C0:06:C3": "TP-Link",
        "00:15:6D": "Ubiquiti", "24:5A:4C": "Ubiquiti", "74:83:C2": "Ubiquiti",
        "78:8A:20": "Ubiquiti", "FC:EC:DA": "Ubiquiti", "B4:FB:E4": "Ubiquiti",
        "00:05:5D": "D-Link", "1C:7E:E5": "D-Link", "C8:BE:19": "D-Link",
        "C0:6F:98": "Ubiquiti/UniFi",
        // Media / smart-home
        "00:0E:58": "Sonos", "5C:AA:FD": "Sonos", "94:9F:3E": "Sonos",
        "B8:E9:37": "Sonos", "48:A6:B8": "Sonos",
        "B0:A7:37": "Roku", "CC:6D:A0": "Roku", "DC:3A:5E": "Roku",
        "00:04:4B": "NVIDIA", "48:B0:2D": "NVIDIA",
        "D8:31:34": "LG", "C4:36:6C": "LG", "10:F1:F2": "LG",
        // Phones / misc consumer
        "28:6C:07": "Xiaomi", "64:09:80": "Xiaomi", "F8:A4:5F": "Xiaomi",
        "00:E0:4C": "Realtek", "52:54:00": "QEMU/KVM virtual",
        "00:50:56": "VMware", "00:1C:14": "VMware", "08:00:27": "VirtualBox",
        // PC vendors
        "00:21:9B": "Dell", "18:03:73": "Dell", "B8:CA:3A": "Dell",
        "3C:52:82": "HP", "70:5A:0F": "HP", "A0:48:1C": "HP",
        "00:15:5D": "Microsoft (Hyper-V)", "C8:3F:26": "Microsoft",
        "F0:1F:AF": "Dell", "1C:1B:0D": "Giga-Byte", "00:1B:21": "Intel",
        "3C:97:0E": "Intel", "8C:16:45": "Intel", "A0:88:69": "Intel",
        // Huawei
        "00:E0:FC": "Huawei", "48:46:FB": "Huawei", "AC:E2:15": "Huawei",
    ]
}

// =====================================================================
// MARK: - Bonjour / mDNS discovery (runs continuously, enriches names)
// =====================================================================

final class BonjourDiscovery: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
    private var browsers: [NetServiceBrowser] = []
    private var resolving: Set<NetService> = []
    private let lock = NSLock()
    private var byIP: [String: (name: String, types: Set<String>)] = [:]

    // type -> friendly label
    private static let typeLabels: [String: String] = [
        "_companion-link._tcp.": "Apple device",
        "_device-info._tcp.":    "device-info",
        "_airplay._tcp.":        "AirPlay",
        "_raop._tcp.":           "AirPlay audio",
        "_googlecast._tcp.":     "Chromecast",
        "_spotify-connect._tcp.":"Spotify",
        "_printer._tcp.":        "Printer",
        "_ipp._tcp.":            "Printer (IPP)",
        "_ipps._tcp.":           "Printer (IPPS)",
        "_pdl-datastream._tcp.": "Printer (PDL)",
        "_ssh._tcp.":            "SSH",
        "_sftp-ssh._tcp.":       "SFTP",
        "_smb._tcp.":            "File sharing (SMB)",
        "_afpovertcp._tcp.":     "File sharing (AFP)",
        "_homekit._tcp.":        "HomeKit",
        "_hap._tcp.":            "HomeKit accessory",
        "_sleep-proxy._udp.":    "Sleep proxy",
        "_http._tcp.":           "Web UI",
    ]

    func start() {
        for type in BonjourDiscovery.typeLabels.keys {
            let b = NetServiceBrowser()
            b.delegate = self
            b.searchForServices(ofType: type, inDomain: "local.")
            browsers.append(b)
        }
    }

    func snapshot() -> [String: (name: String, types: Set<String>)] {
        lock.lock(); defer { lock.unlock() }
        return byIP
    }

    // MARK: NetServiceBrowserDelegate
    func netServiceBrowser(_ browser: NetServiceBrowser,
                           didFind service: NetService, moreComing: Bool) {
        service.delegate = self
        resolving.insert(service)
        service.resolve(withTimeout: 5)
    }

    // MARK: NetServiceDelegate
    func netServiceDidResolveAddress(_ sender: NetService) {
        let label = BonjourDiscovery.typeLabels[sender.type] ?? sender.type
        let friendly = sender.name
        if let addrs = sender.addresses {
            lock.lock()
            for data in addrs {
                guard let ip = BonjourDiscovery.ipv4String(from: data) else { continue }
                var entry = byIP[ip] ?? (name: "", types: Set<String>())
                // Names from companion-link/device-info are the real device name.
                if entry.name.isEmpty || sender.type == "_companion-link._tcp." {
                    entry.name = friendly
                }
                if label != "device-info" { entry.types.insert(label) }
                byIP[ip] = entry
            }
            lock.unlock()
        }
        resolving.remove(sender)
    }

    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        resolving.remove(sender)
    }

    private static func ipv4String(from data: Data) -> String? {
        return data.withUnsafeBytes { raw -> String? in
            guard raw.count >= MemoryLayout<sockaddr>.size else { return nil }
            let sa = raw.bindMemory(to: sockaddr.self).baseAddress!
            guard sa.pointee.sa_family == sa_family_t(AF_INET) else { return nil }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let r = getnameinfo(sa, socklen_t(data.count), &host,
                                socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            return r == 0 ? String(cString: host) : nil
        }
    }
}

// =====================================================================
// MARK: - Network scanner
// =====================================================================

final class NetworkScanner {
    private let bonjour: BonjourDiscovery
    private let scanQueue = DispatchQueue(label: "mac-ping.scan", qos: .utility)
    private let sweepQueue = DispatchQueue(label: "mac-ping.sweep",
                                           qos: .utility, attributes: .concurrent)
    private(set) var isScanning = false

    init(bonjour: BonjourDiscovery) { self.bonjour = bonjour }

    /// Discover devices on the LAN. Completion is delivered on the main queue.
    func scan(completion: @escaping ([Device], Interface?) -> Void) {
        scanQueue.async { [weak self] in
            guard let self = self else { return }
            if self.isScanning { return }
            self.isScanning = true
            defer { self.isScanning = false }

            guard let iface = Interfaces.chooseLAN() else {
                DispatchQueue.main.async { completion([], nil) }
                return
            }

            // 1. Enumerate host addresses in the subnet (capped to /24 size).
            let hosts = self.hostAddresses(ip: iface.ip, mask: iface.netmask)

            // 2. Ping-sweep to populate the ARP cache; capture per-host RTT.
            var rtts: [String: Double] = [:]
            let rttLock = NSLock()
            let group = DispatchGroup()
            let sem = DispatchSemaphore(value: 80)   // bound concurrent pings
            for hostValue in hosts {
                let ipStr = IPv4.toString(hostValue)
                sem.wait()
                group.enter()
                self.sweepQueue.async {
                    let ms = self.pingOnce(ipStr)
                    if let ms = ms {
                        rttLock.lock(); rtts[ipStr] = ms; rttLock.unlock()
                    }
                    sem.signal()
                    group.leave()
                }
            }
            group.wait()

            // 3. Read the ARP table for IP -> MAC.
            let arp = self.parseARP(interface: iface.name)

            // 4. Determine the LAN gateway for this interface.
            let gateway = self.gatewayIP(interface: iface.name)

            // 5. Bonjour snapshot (names + service types collected so far).
            let mdns = self.bonjour.snapshot()

            // 6. Union of every IP we have a signal for, then keep only real
            //    unicast hosts inside our subnet (drops multicast like
            //    224.0.0.251, the network/broadcast addresses, and any stray
            //    out-of-subnet ARP entries). We always keep ourselves.
            let network = iface.ip & iface.netmask
            let broadcast = network | ~iface.netmask
            var ipSet = Set(arp.keys)
            ipSet.formUnion(rtts.keys)
            ipSet.formUnion(mdns.keys)
            ipSet.insert(iface.ipString)
            ipSet = ipSet.filter { ip in
                guard let v = IPv4.toUInt32(ip) else { return false }
                if ip == iface.ipString { return true }
                return (v & iface.netmask) == network && v != network && v != broadcast
            }

            // 7. Reverse-DNS every candidate IP, concurrently.
            let names = self.reverseDNS(Array(ipSet))

            // 8. Assemble devices.
            var devices: [Device] = []
            for ip in ipSet {
                guard let value = IPv4.toUInt32(ip) else { continue }
                let mac = (ip == iface.ipString) ? iface.mac : arp[ip]
                var d = Device(ip: ip, ipValue: value, mac: mac)
                if let mac = mac { d.vendor = OUI.vendor(for: mac) }
                d.hostname = names[ip]
                if let m = mdns[ip] {
                    if !m.name.isEmpty { d.bonjourName = m.name }
                    d.services = m.types
                }
                d.rttMs = rtts[ip]
                d.isGateway = (ip == gateway)
                d.isSelf = (ip == iface.ipString)
                devices.append(d)
            }
            devices.sort { $0.ipValue < $1.ipValue }

            DispatchQueue.main.async { completion(devices, iface) }
        }
    }

    // MARK: subnet enumeration

    private func hostAddresses(ip: UInt32, mask: UInt32) -> [UInt32] {
        let network = ip & mask
        let broadcast = network | ~mask
        let count = broadcast - network        // host slots (minus net/bcast)
        // Sweep the whole subnet up to a /22 (1022 hosts). Anything larger
        // (a /21 or wider, rare on home/office Wi-Fi) would mean thousands of
        // pings, so we scan the /22 window around our address instead.
        if mask != 0 && count >= 1 && count <= 1023 {
            guard broadcast > network + 1 else { return [ip] }
            return ((network + 1)..<broadcast).map { $0 }
        }
        let base = ip & 0xFFFF_FC00            // /22 aligned to our address
        return (1...1022).map { base + $0 }
    }

    // MARK: ping

    /// One ping; returns RTT in ms if the host replied, else nil. We run ping
    /// directly (not via Shell.run) because ping self-bounds with -t/-W and its
    /// output is tiny — avoiding a helper thread per ping keeps the sweep fast.
    /// Discovery itself relies on ARP, not ping success: sending the packet
    /// triggers ARP resolution even for hosts that ignore ICMP echo.
    private func pingOnce(_ ip: String) -> Double? {
        let task = Process()
        task.launchPath = "/sbin/ping"
        task.arguments = ["-c", "1", "-n", "-W", "500", "-t", "1", ip]
        let outPipe = Pipe()
        task.standardOutput = outPipe
        task.standardError = Pipe()
        do { try task.run() } catch { return nil }
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { return nil }
        let out = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(),
                         encoding: .utf8) ?? ""
        let pattern = #"time=([\d.]+)\s*ms"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let m = regex.firstMatch(in: out, range: NSRange(out.startIndex..., in: out)),
              let r = Range(m.range(at: 1), in: out) else { return 0 }
        return Double(out[r])
    }

    // MARK: ARP

    private func parseARP(interface: String) -> [String: String] {
        let out = Shell.run("/usr/sbin/arp", ["-a", "-n"])
        var map: [String: String] = [:]
        let pattern = #"\(([\d.]+)\) at ([0-9a-fA-F:]+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return map }
        out.enumerateLines { line, _ in
            if line.contains("(incomplete)") { return }
            // Restrict to the chosen interface to avoid bridge/VPN noise.
            if !line.contains(" on \(interface) ") { return }
            let range = NSRange(line.startIndex..., in: line)
            guard let m = regex.firstMatch(in: line, range: range),
                  let ipR = Range(m.range(at: 1), in: line),
                  let macR = Range(m.range(at: 2), in: line) else { return }
            let ip = String(line[ipR])
            let mac = NetworkScanner.normalizeMAC(String(line[macR]))
            map[ip] = mac
        }
        return map
    }

    /// arp prints "0:11:22:..." — pad each octet to two uppercase hex digits.
    static func normalizeMAC(_ raw: String) -> String {
        raw.split(separator: ":").map { part -> String in
            let v = UInt8(part, radix: 16) ?? 0
            return String(format: "%02X", v)
        }.joined(separator: ":")
    }

    // MARK: gateway

    private func gatewayIP(interface: String) -> String? {
        // Use the per-interface router so we find the real LAN gateway even
        // when the system default route is a VPN tunnel (utunN).
        let summary = Shell.run("/usr/sbin/ipconfig", ["getsummary", interface])
        if let ip = firstIPv4(in: summary, near: "Router") { return ip }
        // Fallback: the system default route.
        for line in Shell.run("/sbin/route", ["-n", "get", "default"]).split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("gateway:") {
                let g = t.replacingOccurrences(of: "gateway:", with: "").trimmingCharacters(in: .whitespaces)
                if IPv4.toUInt32(g) != nil { return g }
            }
        }
        return nil
    }

    /// First IPv4 address found on a line that mentions `keyword`.
    private func firstIPv4(in text: String, near keyword: String) -> String? {
        let pattern = #"(\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3})"#
        let regex = try? NSRegularExpression(pattern: pattern)
        for raw in text.split(separator: "\n") {
            let line = String(raw)
            guard line.localizedCaseInsensitiveContains(keyword) else { continue }
            guard let m = regex?.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                  let r = Range(m.range(at: 1), in: line) else { continue }
            let ip = String(line[r])
            if IPv4.toUInt32(ip) != nil { return ip }
        }
        return nil
    }

    // MARK: reverse DNS

    private func reverseDNS(_ ips: [String]) -> [String: String] {
        var result: [String: String] = [:]
        let lock = NSLock()
        let group = DispatchGroup()
        let sem = DispatchSemaphore(value: 16)
        for ip in ips {
            sem.wait(); group.enter()
            sweepQueue.async {
                defer { sem.signal(); group.leave() }
                guard let name = NetworkScanner.ptr(for: ip) else { return }
                lock.lock(); result[ip] = name; lock.unlock()
            }
        }
        group.wait()
        return result
    }

    static func ptr(for ip: String) -> String? {
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        guard ip.withCString({ inet_pton(AF_INET, $0, &addr.sin_addr) }) == 1 else { return nil }
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let r = withUnsafePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                getnameinfo(sa, socklen_t(MemoryLayout<sockaddr_in>.size),
                            &host, socklen_t(host.count), nil, 0, NI_NAMEREQD)
            }
        }
        guard r == 0 else { return nil }
        let name = String(cString: host)
        return name.isEmpty ? nil : name
    }
}

// =====================================================================
// MARK: - Wi-Fi info (best-effort; SSID/BSSID need Location permission)
// =====================================================================

enum WiFi {
    static func summary() -> String? {
        guard let iface = CWWiFiClient.shared().interface() else { return nil }
        var parts: [String] = []
        if let ssid = iface.ssid(), !ssid.isEmpty { parts.append(ssid) }
        let rssi = iface.rssiValue()
        if rssi != 0 { parts.append("\(rssi) dBm") }
        if let ch = iface.wlanChannel() { parts.append("ch \(ch.channelNumber)") }
        let rate = iface.transmitRate()
        if rate > 0 { parts.append("\(Int(rate)) Mbps") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

// =====================================================================
// MARK: - Reporting (shared by the menu, clipboard, and CLI)
// =====================================================================

func describeDevice(_ d: Device) -> String {
    var lines = ["\(d.ip)   \(d.displayName)"]
    if let mac = d.mac { lines.append("  MAC:      \(mac)\(d.hasRandomMAC ? " (randomized)" : "")") }
    if let v = d.vendor { lines.append("  Vendor:   \(v)") }
    if let h = d.hostname { lines.append("  Hostname: \(h)") }
    if let b = d.bonjourName { lines.append("  Bonjour:  \(b)") }
    if !d.services.isEmpty { lines.append("  Services: \(d.services.sorted().joined(separator: ", "))") }
    if let rtt = d.rttMs { lines.append("  Ping:     \(String(format: "%.1f", rtt)) ms") }
    if d.isGateway { lines.append("  Role:     default gateway") }
    if d.isSelf { lines.append("  Role:     this Mac") }
    return lines.joined(separator: "\n")
}

func buildReport(_ devices: [Device], _ iface: Interface?, wifi: String?) -> String {
    var lines: [String] = []
    if let iface = iface { lines.append("Network: \(iface.name) \(iface.ipString)") }
    if let wifi = wifi { lines.append("Wi-Fi: \(wifi)") }
    lines.append("Devices: \(devices.count)")
    lines.append("")
    for d in devices { lines.append(describeDevice(d)); lines.append("") }
    return lines.joined(separator: "\n")
}

func buildJSON(_ devices: [Device], _ iface: Interface?, wifi: String?) -> String {
    var arr: [[String: Any]] = []
    for d in devices {
        var o: [String: Any] = ["ip": d.ip]
        if let m = d.mac { o["mac"] = m; o["randomizedMac"] = d.hasRandomMAC }
        if let v = d.vendor { o["vendor"] = v }
        if let h = d.hostname { o["hostname"] = h }
        if let b = d.bonjourName { o["bonjourName"] = b }
        if !d.services.isEmpty { o["services"] = d.services.sorted() }
        if let r = d.rttMs { o["rttMs"] = r }
        o["gateway"] = d.isGateway
        o["self"] = d.isSelf
        arr.append(o)
    }
    var root: [String: Any] = ["count": devices.count, "devices": arr]
    if let iface = iface { root["interface"] = iface.name; root["ip"] = iface.ipString }
    if let wifi = wifi { root["wifi"] = wifi }
    let data = (try? JSONSerialization.data(withJSONObject: root,
                options: [.prettyPrinted, .sortedKeys])) ?? Data()
    return String(data: data, encoding: .utf8) ?? "{}"
}

// =====================================================================
// MARK: - App
// =====================================================================

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var pingTimer: Timer?
    private let host = "google.com"
    private let pingQueue = DispatchQueue(label: "mac-ping.ping", qos: .utility)

    private let bonjour = BonjourDiscovery()
    private lazy var scanner = NetworkScanner(bonjour: bonjour)

    private var devices: [Device] = []
    private var iface: Interface?
    private var lastScan: Date?
    private var scanInProgress = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "…"

        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        rebuildMenu()

        bonjour.start()

        pingInternet()
        pingTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            self?.pingInternet()
        }
        // The LAN scan is click-driven only — it runs when the menu opens
        // (see menuWillOpen) or via "Scan now", never on a timer.
    }

    // MARK: internet ping (the menu-bar headline)

    private func pingInternet() {
        pingQueue.async { [weak self] in
            guard let self = self else { return }
            let title = self.runInternetPing()
            DispatchQueue.main.async { self.statusItem.button?.title = title }
        }
    }

    private func runInternetPing() -> String {
        let out = Shell.run("/sbin/ping", ["-c", "1", "-W", "2000", host], timeout: 4)
        guard out.contains("bytes from") else { return "—" }
        let pattern = #"time=([\d.]+)\s*ms"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let m = regex.firstMatch(in: out, range: NSRange(out.startIndex..., in: out)),
              let r = Range(m.range(at: 1), in: out),
              let ms = Double(out[r]) else { return "—" }
        return "\(Int(ms.rounded())) ms"
    }

    // MARK: LAN scan

    private func startScan() {
        if scanInProgress { return }
        scanInProgress = true
        rebuildMenu()   // reflect "Scanning…"
        scanner.scan { [weak self] devices, iface in
            guard let self = self else { return }
            self.devices = devices
            self.iface = iface
            self.lastScan = Date()
            self.scanInProgress = false
            self.rebuildMenu()
        }
    }

    // MARK: menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        rebuildMenu()
    }

    // Scan every time the user opens the menu (the only automatic trigger).
    func menuWillOpen(_ menu: NSMenu) {
        startScan()
    }

    private func rebuildMenu() {
        guard let menu = statusItem.menu else { return }
        menu.removeAllItems()

        // Header: network identity.
        let net = iface.map { "\($0.name) · \($0.ipString)" } ?? "No LAN interface"
        addDisabled("Network: \(net)", to: menu)
        if let wifi = WiFi.summary() { addDisabled("Wi-Fi: \(wifi)", to: menu) }

        menu.addItem(.separator())

        // Device list.
        if scanInProgress && devices.isEmpty {
            addDisabled("Scanning…", to: menu)
        } else if devices.isEmpty {
            addDisabled("No devices found", to: menu)
        } else {
            let header = scanInProgress ? "Devices (\(devices.count)) · scanning…"
                                        : "Devices (\(devices.count))"
            addDisabled(header, to: menu)
            for d in devices { menu.addItem(deviceItem(d)) }
        }

        menu.addItem(.separator())

        if let last = lastScan {
            let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
            addDisabled("Last scan: \(f.string(from: last))", to: menu)
        }

        let scanItem = NSMenuItem(title: scanInProgress ? "Scanning…" : "Scan now",
                                  action: #selector(scanNow), keyEquivalent: "r")
        scanItem.target = self
        scanItem.isEnabled = !scanInProgress
        menu.addItem(scanItem)

        let copyItem = NSMenuItem(title: "Copy report", action: #selector(copyReport), keyEquivalent: "c")
        copyItem.target = self
        menu.addItem(copyItem)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "Quit MacPing", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
    }

    /// One row per device, with a submenu of details + a copy action.
    private func deviceItem(_ d: Device) -> NSMenuItem {
        var tag = ""
        if d.isSelf { tag = "  (this Mac)" }
        else if d.isGateway { tag = "  (gateway)" }
        let rtt = d.rttMs.map { "  ·  \(String(format: "%.0f", $0)) ms" } ?? ""
        let item = NSMenuItem(title: "\(d.ip)   \(d.displayName)\(tag)\(rtt)",
                              action: nil, keyEquivalent: "")

        let sub = NSMenu()
        addDisabled("IP: \(d.ip)", to: sub)
        if let mac = d.mac {
            addDisabled("MAC: \(mac)\(d.hasRandomMAC ? "  (randomized)" : "")", to: sub)
        } else {
            addDisabled("MAC: unknown", to: sub)
        }
        if let v = d.vendor { addDisabled("Vendor: \(v)", to: sub) }
        if let h = d.hostname { addDisabled("Hostname: \(h)", to: sub) }
        if let b = d.bonjourName { addDisabled("Bonjour: \(b)", to: sub) }
        if !d.services.isEmpty { addDisabled("Services: \(d.services.sorted().joined(separator: ", "))", to: sub) }
        if let rtt = d.rttMs { addDisabled("Ping: \(String(format: "%.1f", rtt)) ms", to: sub) }
        if d.isGateway { addDisabled("Role: default gateway", to: sub) }
        if d.isSelf { addDisabled("Role: this Mac", to: sub) }
        sub.addItem(.separator())
        let copy = NSMenuItem(title: "Copy this device", action: #selector(copyDevice(_:)), keyEquivalent: "")
        copy.target = self
        copy.representedObject = describeDevice(d)
        sub.addItem(copy)

        item.submenu = sub
        return item
    }

    private func addDisabled(_ title: String, to menu: NSMenu) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        menu.addItem(item)
    }

    // MARK: actions

    @objc private func scanNow() { startScan() }

    @objc private func copyReport() {
        setClipboard(buildReport(devices, iface, wifi: WiFi.summary()))
    }

    @objc private func copyDevice(_ sender: NSMenuItem) {
        if let text = sender.representedObject as? String { setClipboard(text) }
    }

    private func setClipboard(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }
}

// =====================================================================
// MARK: - Entry point
// =====================================================================

let cliArgs = Set(CommandLine.arguments.dropFirst())
if cliArgs.contains("--scan-once") || cliArgs.contains("--json") {
    // One-shot scan to stdout, then exit. Reuses the GUI's scan pipeline.
    let wantJSON = cliArgs.contains("--json")
    let bonjour = BonjourDiscovery()
    bonjour.start()
    let scanner = NetworkScanner(bonjour: bonjour)
    FileHandle.standardError.write(Data("Scanning the local network…\n".utf8))

    // Give Bonjour a few seconds to gather names before assembling the report.
    Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { _ in
        scanner.scan { devices, iface in
            let out = wantJSON ? buildJSON(devices, iface, wifi: WiFi.summary())
                               : buildReport(devices, iface, wifi: WiFi.summary())
            print(out)
            exit(0)
        }
    }
    // Safety valve so we never hang indefinitely.
    Timer.scheduledTimer(withTimeInterval: 60, repeats: false) { _ in
        FileHandle.standardError.write(Data("Scan timed out.\n".utf8)); exit(1)
    }
    RunLoop.main.run()
} else {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory) // menu-bar-only, no Dock icon
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
