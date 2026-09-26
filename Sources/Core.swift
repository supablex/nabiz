import AppKit
import Darwin
import IOKit
import IOKit.ps

let appBundleID = "com.gurayyilmaz.nabiz"

// MARK: - Ayarlar

enum Pref {
    static let defaults = UserDefaults.standard

    static func register() {
        defaults.register(defaults: [
            "appearance": 0, "showInDock": false, "tempF": false, "bits": false, "cpuWhole": false,
            "mb.cpu": true, "mb.memory": false, "mb.gpu": false, "mb.network": false,
            "mb.temperature": false, "mb.battery": false,
        ])
    }

    static var tempF: Bool { defaults.bool(forKey: "tempF") }
    static var bits: Bool { defaults.bool(forKey: "bits") }
    static var cpuWhole: Bool { defaults.bool(forKey: "cpuWhole") }
}

// MARK: - Biçimlendirme

enum Fmt {
    static let cores = Double(ProcessInfo.processInfo.activeProcessorCount)

    static func num(_ value: Double, _ digits: Int) -> String {
        String(format: "%.\(digits)f", value).replacingOccurrences(of: ".", with: ",")
    }

    private static func digits(_ value: Double) -> Int { value >= 100 ? 0 : (value >= 10 ? 1 : 2) }

    /// Bellek: ikili (Etkinlik İzleyicisi gibi). Disk/ağ: onlu.
    static func sizeParts(_ bytes: Double, binary: Bool = false) -> (String, String) {
        let base: Double = binary ? 1024 : 1000
        let units = ["B", "KB", "MB", "GB", "TB"]
        var value = max(bytes, 0), index = 0
        while value >= base && index < units.count - 1 {
            value /= base
            index += 1
        }
        return (index == 0 ? String(Int(value)) : num(value, digits(value)), units[index])
    }

    static func size(_ bytes: Double, binary: Bool = false) -> String {
        let (value, unit) = sizeParts(bytes, binary: binary)
        return "\(value) \(unit)"
    }

    static func mem(_ bytes: UInt64) -> String { size(Double(bytes), binary: true) }

    static func rateParts(_ bytesPerSecond: Double) -> (String, String) {
        if Pref.bits {
            let units = ["bit/sn", "Kbit/sn", "Mbit/sn", "Gbit/sn"]
            var value = max(bytesPerSecond, 0) * 8, index = 0
            while value >= 1000 && index < units.count - 1 {
                value /= 1000
                index += 1
            }
            return (index == 0 ? String(Int(value)) : num(value, digits(value)), units[index])
        }
        let (value, unit) = sizeParts(bytesPerSecond)
        return (value, unit + "/sn")
    }

    static func rate(_ bytesPerSecond: Double) -> String {
        let (value, unit) = rateParts(bytesPerSecond)
        return "\(value) \(unit)"
    }

    /// Menü çubuğu için kısa hız: "1,2M".
    static func shortRate(_ bytesPerSecond: Double) -> String {
        let (value, unit) = rateParts(bytesPerSecond)
        return value + (unit.first.map(String.init) ?? "")
    }

    static func percent(_ value: Double) -> String { "%" + String(Int(max(value, 0).rounded())) }

    /// Uygulama CPU'su: tek çekirdek = %100 ya da tüm Mac = %100.
    static func appCPU(_ value: Double) -> String {
        let scaled = Pref.cpuWhole ? value / cores : value
        return "%" + (scaled < 10 ? num(scaled, 1) : String(Int(scaled.rounded())))
    }

    static func temp(_ celsius: Double?) -> String {
        guard let celsius else { return "—" }
        return Pref.tempF ? "\(Int((celsius * 9 / 5 + 32).rounded())) °F" : "\(Int(celsius.rounded())) °C"
    }

    static func watts(_ value: Double) -> String {
        value < 1 ? "\(Int((value * 1000).rounded())) mW" : num(value, value < 10 ? 2 : 1) + " W"
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        if minutes < 1 { return "1 dk'dan az" }
        if minutes < 60 { return "\(minutes) dk" }
        let hours = minutes / 60
        if hours < 24 { return minutes % 60 == 0 ? "\(hours) sa" : "\(hours) sa \(minutes % 60) dk" }
        return hours % 24 == 0 ? "\(hours / 24) g" : "\(hours / 24) g \(hours % 24) sa"
    }

    static func ago(_ date: Date) -> String {
        let seconds = -date.timeIntervalSinceNow
        return seconds < 60 ? "az önce" : duration(seconds) + " önce"
    }
}

// MARK: - Veri modelleri

struct CPUState {
    var total = 0.0, user = 0.0, system = 0.0
    var perCore: [Double] = []
    var load: (Double, Double, Double) = (0, 0, 0)
    var idle: Double { max(0, 100 - total) }
}

enum Pressure: Int32 {
    case normal = 1, warning = 2, critical = 4

    var title: String {
        switch self {
        case .normal: "Normal"
        case .warning: "Yüksek"
        case .critical: "Kritik"
        }
    }
}

/// Etkinlik İzleyicisi ile aynı formüller.
struct MemoryState {
    var total = ProcessInfo.processInfo.physicalMemory
    var app: UInt64 = 0, wired: UInt64 = 0, compressed: UInt64 = 0, cached: UInt64 = 0, swapUsed: UInt64 = 0
    var pressure = Pressure.normal
    var used: UInt64 { app + wired + compressed }
    var free: UInt64 { total > used + cached ? total - used - cached : 0 }
    var usedFraction: Double { Double(used) / Double(max(total, 1)) }
}

struct GPUState {
    var util = 0.0, renderer = 0.0, tiler = 0.0
    var memoryInUse: UInt64 = 0
    var model = "GPU"
    var cores = 0
}

struct DiskState {
    var name = "Macintosh HD"
    var total: UInt64 = 0, free: UInt64 = 0
    var readRate = 0.0, writeRate = 0.0
    var readTotal: UInt64 = 0, writeTotal: UInt64 = 0
    var used: UInt64 { total > free ? total - free : 0 }
}

struct NetState {
    var inRate = 0.0, outRate = 0.0
    var inTotal: UInt64 = 0, outTotal: UInt64 = 0
    var interface = "", address = ""
}

struct BatteryState {
    var percent = 0.0
    var charging = false, plugged = false, full = false
    var minutesLeft: Int?
    var cycles = 0
    var health = 100.0
    var designCapacity = 0, maxCapacity = 0
    var temperature: Double?
    var voltage = 0.0
    var amperage = 0.0
    var systemPower: Double?
    var adapter: String?
    var adapterWatts = 0

    var statusText: String {
        if full || (plugged && percent >= 99 && !charging) { return "Tam dolu" }
        if charging { return "Şarj oluyor" }
        return plugged ? "Prize takılı" : "Pilde"
    }
}

struct Temps {
    var cpu: Double?, ssd: Double?, battery: Double?
}

struct AppGroup: Identifiable {
    let id: String
    let name: String
    let pid: pid_t
    let bundleID: String?
    let path: String?
    let isSystem: Bool
    let isRegularApp: Bool
    var icon: NSImage?
    var cpu = 0.0, mem: UInt64 = 0, procs = 0
    var diskR = 0.0, diskW = 0.0, power = 0.0
    var netIn = 0.0, netOut = 0.0, gpu = 0.0
    var isFront = false

    var memD: Double { Double(mem) }
    var net: Double { netIn + netOut }
    var disk: Double { diskR + diskW }
}

struct ProjectProcess: Identifiable {
    let id: pid_t
    let name: String
    let cpu: Double
    let mem: UInt64
    let power: Double
    let ports: [UInt16]
    let started: Date
}

struct Project: Identifiable {
    let id: String
    let name: String
    let displayPath: String
    let kind: String
    var processes: [ProjectProcess]
    var idle = false
    var ports: [UInt16] { Array(Set(processes.flatMap(\.ports))).sorted() }
    var cpu: Double { processes.reduce(0) { $0 + $1.cpu } }
    var mem: UInt64 { processes.reduce(0) { $0 + $1.mem } }
    var power: Double { processes.reduce(0) { $0 + $1.power } }
    var started: Date { processes.map(\.started).min() ?? Date() }
}

struct Snapshot {
    var date = Date()
    var cpu = CPUState()
    var memory = MemoryState()
    var gpu = GPUState()
    var disk = DiskState()
    var net = NetState()
    var battery: BatteryState?
    var temps = Temps()
    var thermal = ProcessInfo.ThermalState.nominal
    var apps: [AppGroup] = []
    var processCount = 0
    var projects: [Project] = []
    var uptime: TimeInterval = 0
    var ready = false

    var power: Double {
        battery?.systemPower ?? apps.reduce(0) { $0 + $1.power }
    }
}

// MARK: - CPU

final class CPUReader {
    private var previous: [[UInt32]] = []

    func read() -> CPUState {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount) == KERN_SUCCESS,
              let info else { return CPUState() }
        var current: [[UInt32]] = []
        for core in 0 ..< Int(count) {
            let base = core * Int(CPU_STATE_MAX)
            current.append([CPU_STATE_USER, CPU_STATE_SYSTEM, CPU_STATE_IDLE, CPU_STATE_NICE]
                .map { UInt32(bitPattern: info[base + Int($0)]) })
        }
        vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)),
                      vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride))

        var state = CPUState()
        var loads = [Double](repeating: 0, count: 3)
        getloadavg(&loads, 3)
        state.load = (loads[0], loads[1], loads[2])
        defer { previous = current }
        guard previous.count == current.count else { return state }
        var user = 0.0, system = 0.0, all = 0.0
        for (now, before) in zip(current, previous) {
            let d = zip(now, before).map { Double($0 &- $1) }
            let total = d.reduce(0, +)
            user += d[0] + d[3]
            system += d[1]
            all += total
            state.perCore.append(total > 0 ? (d[0] + d[1] + d[3]) / total * 100 : 0)
        }
        if all > 0 {
            state.user = user / all * 100
            state.system = system / all * 100
            state.total = state.user + state.system
        }
        return state
    }
}

// MARK: - Bellek

enum MemoryReader {
    private static let host = mach_host_self()

    static func read() -> MemoryState {
        var memory = MemoryState()
        var info = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(host, HOST_VM_INFO64, $0, &count) }
        }
        if result == KERN_SUCCESS {
            let page = UInt64(vm_kernel_page_size)
            let anonymous = UInt64(info.internal_page_count), purgeable = UInt64(info.purgeable_count)
            memory.app = (anonymous - min(anonymous, purgeable)) * page
            memory.wired = UInt64(info.wire_count) * page
            memory.compressed = UInt64(info.compressor_page_count) * page
            memory.cached = (UInt64(info.external_page_count) + purgeable) * page
        }
        var swap = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0) == 0 { memory.swapUsed = swap.xsu_used }
        var level: Int32 = 1
        var levelSize = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &levelSize, nil, 0) == 0 {
            memory.pressure = Pressure(rawValue: level) ?? .normal
        }
        return memory
    }
}

// MARK: - IOKit yardımcıları

func registryProperty(_ entry: io_registry_entry_t, _ key: String) -> Any? {
    IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
}

func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }

// MARK: - GPU

final class GPUReader {
    private let accelerator: io_service_t
    private var previous: [pid_t: UInt64] = [:]
    private var previousTime: UInt64 = 0
    private var model = "GPU", cores = 0

    init() {
        accelerator = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator"))
        if accelerator != 0 {
            model = registryProperty(accelerator, "model") as? String ?? "GPU"
            cores = Int(number(registryProperty(accelerator, "gpu-core-count")) ?? 0)
        }
    }

    func read() -> (GPUState, [pid_t: Double]) {
        var state = GPUState()
        state.model = model
        state.cores = cores
        guard accelerator != 0 else { return (state, [:]) }
        if let stats = registryProperty(accelerator, "PerformanceStatistics") as? [String: Any] {
            state.util = number(stats["Device Utilization %"]) ?? 0
            state.renderer = number(stats["Renderer Utilization %"]) ?? 0
            state.tiler = number(stats["Tiler Utilization %"]) ?? 0
            state.memoryInUse = UInt64(number(stats["In use system memory"]) ?? 0)
        }

        // Her Metal istemcisi (AGXDeviceUserClient) biriken GPU süresini nanosaniye olarak tutar.
        var times: [pid_t: UInt64] = [:]
        var iterator: io_iterator_t = 0
        if IORegistryEntryGetChildIterator(accelerator, kIOServicePlane, &iterator) == KERN_SUCCESS {
            while case let child = IOIteratorNext(iterator), child != 0 {
                defer { IOObjectRelease(child) }
                guard let creator = registryProperty(child, "IOUserClientCreator") as? String,
                      let usage = registryProperty(child, "AppUsage") as? [[String: Any]], !usage.isEmpty,
                      let pidText = creator.split(separator: ",").first?.split(separator: " ").last,
                      let pid = pid_t(pidText) else { continue }
                let total = usage.reduce(UInt64(0)) { $0 + ((($1["accumulatedGPUTime"]) as? NSNumber)?.uint64Value ?? 0) }
                times[pid, default: 0] += total
            }
            IOObjectRelease(iterator)
        }
        let now = DispatchTime.now().uptimeNanoseconds
        var perPID: [pid_t: Double] = [:]
        if previousTime > 0 {
            let elapsed = Double(now - previousTime)
            for (pid, time) in times {
                guard let before = previous[pid], time > before else { continue }
                perPID[pid] = min(100, Double(time - before) / elapsed * 100)
            }
        }
        previous = times
        previousTime = now
        return (state, perPID)
    }
}

// MARK: - Disk

final class DiskReader {
    private var previous: (UInt64, UInt64)?
    private var previousTime: UInt64 = 0
    private var capacity: (name: String, total: UInt64, free: UInt64, date: Date)?

    func read() -> DiskState {
        var state = DiskState()
        // Boş alan sorgusu yavaş (~10 ms); yarım dakikada bir yeter.
        if capacity == nil || -capacity!.date.timeIntervalSinceNow > 30 {
            let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeNameKey]
            if let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys) {
                capacity = (values.volumeName ?? state.name, UInt64(values.volumeTotalCapacity ?? 0),
                            UInt64(max(values.volumeAvailableCapacityForImportantUsage ?? 0, 0)), Date())
            }
        }
        if let capacity {
            state.name = capacity.name
            state.total = capacity.total
            state.free = capacity.free
        }
        var read: UInt64 = 0, write: UInt64 = 0
        var iterator: io_iterator_t = 0
        if IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iterator) == KERN_SUCCESS {
            while case let service = IOIteratorNext(iterator), service != 0 {
                defer { IOObjectRelease(service) }
                guard let stats = registryProperty(service, "Statistics") as? [String: Any] else { continue }
                read += UInt64(number(stats["Bytes (Read)"]) ?? 0)
                write += UInt64(number(stats["Bytes (Write)"]) ?? 0)
            }
            IOObjectRelease(iterator)
        }
        state.readTotal = read
        state.writeTotal = write
        let now = DispatchTime.now().uptimeNanoseconds
        if let previous, previousTime > 0 {
            let elapsed = Double(now - previousTime) / 1e9
            state.readRate = read > previous.0 ? Double(read - previous.0) / elapsed : 0
            state.writeRate = write > previous.1 ? Double(write - previous.1) / elapsed : 0
        }
        previous = (read, write)
        previousTime = now
        return state
    }
}

// MARK: - Ağ

final class NetReader {
    private var previous: (UInt64, UInt64)?
    private var previousTime: UInt64 = 0

    func read() -> NetState {
        var state = NetState()
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var length = 0
        var totalIn: UInt64 = 0, totalOut: UInt64 = 0
        if sysctl(&mib, 6, nil, &length, nil, 0) == 0, length > 0 {
            var buffer = [UInt8](repeating: 0, count: length)
            if sysctl(&mib, 6, &buffer, &length, nil, 0) == 0 {
                buffer.withUnsafeBytes { raw in
                    var offset = 0
                    while offset + MemoryLayout<if_msghdr>.size <= length {
                        let header = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                        guard header.ifm_msglen > 0 else { break }
                        if Int32(header.ifm_type) == RTM_IFINFO2, offset + MemoryLayout<if_msghdr2>.size <= length {
                            let info = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                            var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE) + 1)
                            if if_indextoname(UInt32(info.ifm_index), &name) != nil {
                                let text = String(cString: name)
                                if text.hasPrefix("en") || text.hasPrefix("pdp_ip") {
                                    totalIn += info.ifm_data.ifi_ibytes
                                    totalOut += info.ifm_data.ifi_obytes
                                }
                            }
                        }
                        offset += Int(header.ifm_msglen)
                    }
                }
            }
        }
        state.inTotal = totalIn
        state.outTotal = totalOut
        let now = DispatchTime.now().uptimeNanoseconds
        if let previous, previousTime > 0 {
            let elapsed = Double(now - previousTime) / 1e9
            state.inRate = totalIn > previous.0 ? Double(totalIn - previous.0) / elapsed : 0
            state.outRate = totalOut > previous.1 ? Double(totalOut - previous.1) / elapsed : 0
        }
        previous = (totalIn, totalOut)
        previousTime = now
        (state.interface, state.address) = Self.primaryAddress()
        return state
    }

    static func primaryAddress() -> (String, String) {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return ("", "") }
        defer { freeifaddrs(list) }
        var candidates: [(String, String)] = []
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = pointer.pointee
            let flags = Int32(entry.ifa_flags)
            guard let address = entry.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  flags & IFF_UP != 0, flags & IFF_RUNNING != 0, flags & IFF_LOOPBACK == 0 else { continue }
            let name = String(cString: entry.ifa_name)
            guard name.hasPrefix("en") else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                candidates.append((name, String(cString: host)))
            }
        }
        return candidates.sorted { $0.0 < $1.0 }.first ?? ("", "")
    }
}

/// Uygulama başına ağ: nettop'un süreç başına biriken baytları.
final class NetTop {
    private var previous: [pid_t: (UInt64, UInt64)] = [:]
    private var previousTime: UInt64 = 0

    func read() -> [pid_t: (Double, Double)] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
        process.arguments = ["-P", "-L", "1", "-n", "-x", "-J", "bytes_in,bytes_out"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return [:] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        var current: [pid_t: (UInt64, UInt64)] = [:]
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            let fields = line.split(separator: ",", omittingEmptySubsequences: false)
            guard fields.count >= 3, let dot = fields[0].lastIndex(of: "."),
                  let pid = pid_t(fields[0][fields[0].index(after: dot)...]),
                  let bytesIn = UInt64(fields[1]), let bytesOut = UInt64(fields[2]) else { continue }
            current[pid] = (bytesIn, bytesOut)
        }
        let now = DispatchTime.now().uptimeNanoseconds
        var rates: [pid_t: (Double, Double)] = [:]
        if previousTime > 0 {
            let elapsed = Double(now - previousTime) / 1e9
            for (pid, value) in current {
                guard let before = previous[pid] else { continue }
                let down = value.0 > before.0 ? Double(value.0 - before.0) / elapsed : 0
                let up = value.1 > before.1 ? Double(value.1 - before.1) / elapsed : 0
                if down > 0 || up > 0 { rates[pid] = (down, up) }
            }
        }
        previous = current
        previousTime = now
        return rates
    }
}

// MARK: - Pil

enum BatteryReader {
    static func read() -> BatteryState? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var properties: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dict = properties?.takeRetainedValue() as? [String: Any],
              (dict["BatteryInstalled"] as? Bool) ?? true else { return nil }
        var state = BatteryState()
        state.percent = number(dict["CurrentCapacity"]) ?? 0
        state.charging = dict["IsCharging"] as? Bool ?? false
        state.plugged = dict["ExternalConnected"] as? Bool ?? false
        state.full = dict["FullyCharged"] as? Bool ?? false
        state.cycles = Int(number(dict["CycleCount"]) ?? 0)
        state.designCapacity = Int(number(dict["DesignCapacity"]) ?? 0)
        state.maxCapacity = Int(number(dict["AppleRawMaxCapacity"]) ?? number(dict["NominalChargeCapacity"]) ?? 0)
        if state.designCapacity > 0, state.maxCapacity > 0 {
            state.health = min(100, Double(state.maxCapacity) / Double(state.designCapacity) * 100)
        }
        if let temperature = number(dict["Temperature"]) { state.temperature = temperature / 100 }
        state.voltage = (number(dict["Voltage"]) ?? 0) / 1000
        state.amperage = Double((dict["InstantAmperage"] as? NSNumber)?.int64Value ?? 0) / 1000
        if let telemetry = dict["PowerTelemetryData"] as? [String: Any], let load = number(telemetry["SystemLoad"]), load > 0 {
            state.systemPower = load / 1000
        } else if !state.plugged {
            state.systemPower = abs(state.voltage * state.amperage)
        }
        if let adapter = dict["AdapterDetails"] as? [String: Any] {
            state.adapterWatts = Int(number(adapter["Watts"]) ?? 0)
            state.adapter = adapter["Name"] as? String
        }
        let key = state.charging ? "AvgTimeToFull" : "AvgTimeToEmpty"
        if let minutes = number(dict[key]), minutes > 0, minutes < 65535, state.charging || !state.plugged {
            state.minutesLeft = Int(minutes)
        }
        return state
    }
}

// MARK: - Sıcaklık (IOHID, Apple Silicon)

final class TempReader {
    private typealias CreateFn = @convention(c) (CFAllocator?) -> Unmanaged<AnyObject>?
    private typealias SetMatchingFn = @convention(c) (AnyObject, CFDictionary) -> Int32
    private typealias CopyServicesFn = @convention(c) (AnyObject) -> Unmanaged<CFArray>?
    private typealias CopyEventFn = @convention(c) (AnyObject, Int64, Int32, Int64) -> Unmanaged<AnyObject>?
    private typealias FloatFn = @convention(c) (AnyObject, Int32) -> Double
    private typealias PropertyFn = @convention(c) (AnyObject, CFString) -> Unmanaged<AnyObject>?

    private var copyEvent: CopyEventFn?
    private var floatValue: FloatFn?
    private var client: AnyObject?
    private var sensors: [(kind: Int, service: AnyObject)] = []

    init() {
        guard let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW) else { return }
        func load<T>(_ name: String) -> T? { dlsym(handle, name).map { unsafeBitCast($0, to: T.self) } }
        guard let create: CreateFn = load("IOHIDEventSystemClientCreate"),
              let setMatching: SetMatchingFn = load("IOHIDEventSystemClientSetMatching"),
              let copyServices: CopyServicesFn = load("IOHIDEventSystemClientCopyServices"),
              let property: PropertyFn = load("IOHIDServiceClientCopyProperty"),
              let client = create(kCFAllocatorDefault)?.takeRetainedValue() else { return }
        copyEvent = load("IOHIDServiceClientCopyEvent")
        floatValue = load("IOHIDEventGetFloatValue")
        self.client = client
        _ = setMatching(client, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary)
        let services = copyServices(client)?.takeRetainedValue() as? [AnyObject] ?? []
        for service in services {
            let name = property(service, "Product" as CFString)?.takeRetainedValue() as? String ?? ""
            if name.hasPrefix("PMU tdie") || name.hasPrefix("pACC MTR") || name.hasPrefix("eACC MTR") {
                sensors.append((0, service))
            } else if name.hasPrefix("NAND") {
                sensors.append((1, service))
            } else if name.hasPrefix("gas gauge") {
                sensors.append((2, service))
            }
        }
    }

    func read() -> Temps {
        guard let copyEvent, let floatValue else { return Temps() }
        var values: [[Double]] = [[], [], []]
        for sensor in sensors {
            guard let event = copyEvent(sensor.service, 15, 0, 0)?.takeRetainedValue() else { continue }
            let value = floatValue(event, 15 << 16)
            if value > 5, value < 130 { values[sensor.kind].append(value) }
        }
        return Temps(cpu: values[0].max(), ssd: values[1].max(),
                     battery: values[2].isEmpty ? nil : values[2].reduce(0, +) / Double(values[2].count))
    }
}

// MARK: - Süreçler

struct ProcRate {
    let pid: pid_t
    let ppid: pid_t
    let uid: uid_t
    let name: String
    let path: String
    let owner: pid_t
    let start: UInt64
    var cpu = 0.0, mem: UInt64 = 0, diskR = 0.0, diskW = 0.0, power = 0.0
}

final class ProcReader {
    private struct Static {
        let name: String, path: String, ppid: pid_t, uid: uid_t, start: UInt64, owner: pid_t
    }

    private struct Counters {
        let cpu: UInt64, diskR: UInt64, diskW: UInt64, energy: UInt64
    }

    private typealias ResponsibleFn = @convention(c) (pid_t) -> pid_t
    private let responsible: ResponsibleFn? =
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
            .map { unsafeBitCast($0, to: ResponsibleFn.self) }
    private var statics: [pid_t: Static] = [:]
    private var previous: [pid_t: Counters] = [:]
    private var previousTime: UInt64 = 0
    private let timebase: Double
    private(set) var totalCount = 0

    init() {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        timebase = Double(info.numer) / Double(info.denom)
    }

    static func allPIDs() -> [pid_t] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let got = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return pids.prefix(Int(max(got, 0))).filter { $0 > 0 }
    }

    private func staticInfo(_ pid: pid_t) -> Static? {
        var bsd = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, size) == size else { return nil }
        if let cached = statics[pid], cached.start == bsd.pbi_start_tvsec, cached.ppid == pid_t(bsd.pbi_ppid) { return cached }
        var nameBuffer = [CChar](repeating: 0, count: 256)
        proc_name(pid, &nameBuffer, UInt32(nameBuffer.count))
        var pathBuffer = [CChar](repeating: 0, count: 4096)
        proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count))
        let path = String(cString: pathBuffer)
        var name = String(cString: nameBuffer)
        if name.isEmpty { name = path.isEmpty ? "pid \(pid)" : (path as NSString).lastPathComponent }
        let owner = responsible.map { $0(pid) }.flatMap { $0 > 0 ? $0 : nil } ?? pid
        let info = Static(name: name, path: path, ppid: pid_t(bsd.pbi_ppid), uid: bsd.pbi_uid,
                          start: bsd.pbi_start_tvsec, owner: owner)
        statics[pid] = info
        return info
    }

    func read() -> [ProcRate] {
        let now = DispatchTime.now().uptimeNanoseconds
        let elapsed = previousTime == 0 ? 0 : Double(now - previousTime) / 1e9
        previousTime = now
        let pids = Self.allPIDs()
        totalCount = pids.count
        var next: [pid_t: Counters] = [:]
        var alive = Set<pid_t>()
        var result: [ProcRate] = []
        result.reserveCapacity(pids.count)
        func delta(_ a: UInt64, _ b: UInt64) -> Double { a > b ? Double(a - b) : 0 }
        for pid in pids {
            guard let info = staticInfo(pid) else { continue }
            alive.insert(pid)
            var usage = rusage_info_v6()
            let status = withUnsafeMutablePointer(to: &usage) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V6, $0) }
            }
            guard status == 0 else { continue }
            let counters = Counters(cpu: usage.ri_user_time + usage.ri_system_time, diskR: usage.ri_diskio_bytesread,
                                    diskW: usage.ri_diskio_byteswritten, energy: usage.ri_energy_nj)
            next[pid] = counters
            var rate = ProcRate(pid: pid, ppid: info.ppid, uid: info.uid, name: info.name, path: info.path,
                                owner: info.owner, start: info.start, mem: usage.ri_phys_footprint)
            if elapsed > 0, let before = previous[pid] {
                rate.cpu = delta(counters.cpu, before.cpu) * timebase / 1e9 / elapsed * 100
                rate.diskR = delta(counters.diskR, before.diskR) / elapsed
                rate.diskW = delta(counters.diskW, before.diskW) / elapsed
                rate.power = delta(counters.energy, before.energy) / 1e9 / elapsed
            }
            result.append(rate)
        }
        previous = next
        statics = statics.filter { alive.contains($0.key) }
        return result
    }

    func name(of pid: pid_t) -> String? { statics[pid]?.name }
    func parent(of pid: pid_t) -> pid_t? { statics[pid]?.ppid }
}

// MARK: - Projeler (çalışan geliştirme sunucuları)

final class ProjectReader {
    private let uid = getuid()
    private let home = NSHomeDirectory()
    private var rootCache: [String: (root: String?, date: Date)] = [:]
    private var kindCache: [String: String] = [:]
    private var cpuHistory: [String: [(date: Date, cpu: Double)]] = [:]
    private static let markers = [".git", "package.json", "Cargo.toml", "go.mod", "pyproject.toml", "requirements.txt",
                                  "Gemfile", "composer.json", "pom.xml", "build.gradle", "Package.swift", "deno.json",
                                  "manage.py", "mix.exs"]
    private static let ignored: Set<String> = ["zsh", "-zsh", "bash", "-bash", "sh", "fish", "login", "tmux", "screen",
                                               "vim", "nvim", "vi", "nano", "less", "more", "man", "ssh", "top", "htop",
                                               "sudo", "script", "caffeinate", "git", "watch"]

    static func cwd(_ pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        return withUnsafeBytes(of: &info.pvi_cdir.vip_path) { raw in
            String(cString: raw.bindMemory(to: CChar.self).baseAddress!)
        }
    }

    static func listeningPorts(_ pid: pid_t) -> [UInt16] {
        let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard size > 0 else { return [] }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(size) / stride + 8)
        let got = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(fds.count * stride))
        guard got > 0 else { return [] }
        var ports = Set<UInt16>()
        for fd in fds.prefix(Int(got) / stride) where fd.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            var socket = socket_fdinfo()
            let infoSize = Int32(MemoryLayout<socket_fdinfo>.size)
            guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDSOCKETINFO, &socket, infoSize) == infoSize,
                  socket.psi.soi_kind == Int32(SOCKINFO_TCP),
                  socket.psi.soi_proto.pri_tcp.tcpsi_state == TSI_S_LISTEN else { continue }
            let port = UInt16(bigEndian: UInt16(truncatingIfNeeded: socket.psi.soi_proto.pri_tcp.tcpsi_ini.insi_lport))
            if port > 0 { ports.insert(port) }
        }
        return ports.sorted()
    }

    private func root(for directory: String) -> String? {
        if let cached = rootCache[directory], -cached.date.timeIntervalSinceNow < 120 { return cached.root }
        var found: String?
        var path = directory
        let manager = FileManager.default
        let blocked = [home + "/Library", home + "/.Trash", home + "/.cache", home + "/.npm", home + "/.vscode", home + "/.cursor"]
        if !blocked.contains(where: { path.hasPrefix($0) }) {
            while path.hasPrefix(home + "/"), path != home {
                let markers = Self.markers.filter { manager.fileExists(atPath: path + "/" + $0) }
                if markers.contains(".git") {
                    found = path
                    break
                }
                if found == nil, !markers.isEmpty { found = path }
                path = (path as NSString).deletingLastPathComponent
            }
        }
        rootCache[directory] = (found, Date())
        return found
    }

    private func kind(for root: String) -> String {
        if let cached = kindCache[root] { return cached }
        let manager = FileManager.default
        var kind = ""
        if let data = manager.contents(atPath: root + "/package.json"),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let deps = ((json["dependencies"] as? [String: Any]) ?? [:]).merging((json["devDependencies"] as? [String: Any]) ?? [:]) { a, _ in a }
            let frameworks = [("next", "Next.js"), ("nuxt", "Nuxt"), ("astro", "Astro"), ("@remix-run/dev", "Remix"),
                              ("@sveltejs/kit", "SvelteKit"), ("vite", "Vite"), ("electron", "Electron"),
                              ("react-scripts", "React"), ("express", "Express"), ("@nestjs/core", "NestJS")]
            kind = frameworks.first { deps[$0.0] != nil }?.1 ?? "Node"
        } else {
            let map = [("Cargo.toml", "Rust"), ("go.mod", "Go"), ("pyproject.toml", "Python"), ("requirements.txt", "Python"),
                       ("manage.py", "Django"), ("Gemfile", "Ruby"), ("composer.json", "PHP"), ("Package.swift", "Swift"),
                       ("pom.xml", "Java"), ("build.gradle", "Java"), ("deno.json", "Deno"), ("mix.exs", "Elixir")]
            kind = map.first { manager.fileExists(atPath: root + "/" + $0.0) }?.1 ?? ""
        }
        kindCache[root] = kind
        return kind
    }

    func read(_ processes: [ProcRate]) -> [Project] {
        let own = processes.filter { $0.uid == uid }
        let byPID = Dictionary(own.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        var children: [pid_t: [pid_t]] = [:]
        for process in own { children[process.ppid, default: []].append(process.pid) }

        func hasShellAncestor(_ pid: pid_t) -> Bool {
            var current = byPID[pid]?.ppid ?? 0
            var steps = 0
            while current > 1, steps < 30, let process = byPID[current] {
                if ["zsh", "-zsh", "bash", "-bash", "fish", "sh"].contains(process.name) { return true }
                current = process.ppid
                steps += 1
            }
            return false
        }

        var members: [String: [pid_t: [UInt16]]] = [:]
        for process in own where !Self.ignored.contains(process.name) {
            guard let directory = Self.cwd(process.pid), directory.hasPrefix(home + "/"), let root = root(for: directory) else { continue }
            let ports = Self.listeningPorts(process.pid)
            // Editörlerin dil sunucuları proje klasöründe çalışır ama kabuktan başlatılmaz; onları sayma.
            guard !ports.isEmpty || hasShellAncestor(process.pid) else { continue }
            members[root, default: [:]][process.pid] = ports
        }
        // Sunucunun alt süreçleri (ör. headless tarayıcılar) başka klasörde çalışsa da projeye aittir.
        for (root, group) in members {
            var queue = Array(group.keys)
            var all = group
            while let pid = queue.popLast() {
                for child in children[pid] ?? [] where all[child] == nil {
                    guard let process = byPID[child], !Self.ignored.contains(process.name) else { continue }
                    all[child] = Self.listeningPorts(child)
                    queue.append(child)
                }
            }
            members[root] = all
        }

        let now = Date()
        var projects: [Project] = []
        for (root, group) in members {
            let processes = group.compactMap { pid, ports -> ProjectProcess? in
                guard let process = byPID[pid] else { return nil }
                return ProjectProcess(id: pid, name: process.name, cpu: process.cpu, mem: process.mem, power: process.power,
                                      ports: ports, started: Date(timeIntervalSince1970: TimeInterval(process.start)))
            }.sorted { $0.mem > $1.mem }
            guard !processes.isEmpty else { continue }
            let display = root.hasPrefix(home) ? "~" + root.dropFirst(home.count) : root
            var project = Project(id: root, name: (root as NSString).lastPathComponent, displayPath: String(display),
                                  kind: kind(for: root), processes: processes)
            var history = cpuHistory[root, default: []]
            history.append((now, project.cpu))
            history.removeAll { now.timeIntervalSince($0.date) > 600 }
            cpuHistory[root] = history
            let average = history.reduce(0) { $0 + $1.cpu } / Double(history.count)
            project.idle = now.timeIntervalSince(project.started) > 600 && history.count >= 10
                && now.timeIntervalSince(history[0].date) > 480 && average < 0.5
            projects.append(project)
        }
        cpuHistory = cpuHistory.filter { members[$0.key] != nil }
        return projects.sorted { $0.mem > $1.mem }
    }
}

// MARK: - Örnekleyici

final class Sampler {
    private let queue = DispatchQueue(label: "nabiz.sampler", qos: .utility)
    private var timer: DispatchSourceTimer?
    private let cpu = CPUReader(), gpu = GPUReader(), disk = DiskReader(), net = NetReader()
    private let temps = TempReader(), procs = ProcReader(), nettop = NetTop(), projectReader = ProjectReader()
    private var lastProjects = Date.distantPast
    private var lastNettop = Date.distantPast
    private var netRates: [pid_t: (Double, Double)] = [:]
    private var projects: [Project] = []
    private var icons: [String: NSImage] = [:]
    private var interval: TimeInterval = 5
    private static let systemPrefixes = ["/System/", "/usr/", "/sbin/", "/bin/", "/Library/Apple/", "/private/", "/Library/Developer/CommandLineTools/"]
    var onSample: ((Snapshot) -> Void)?

    func start() {
        queue.async {
            _ = self.sample()
            self.schedule()
        }
    }

    func setInterval(_ seconds: TimeInterval) {
        queue.async {
            guard self.interval != seconds else { return }
            self.interval = seconds
            self.schedule()
        }
    }

    func refreshProjectsSoon() {
        queue.async { self.lastProjects = .distantPast }
    }

    private func schedule() {
        timer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1, repeating: interval, leeway: .milliseconds(Int(interval * 150)))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let snapshot = self.sample()
            DispatchQueue.main.async { self.onSample?(snapshot) }
        }
        timer.resume()
        self.timer = timer
    }

    /// Tek seferlik okuma (`--dump` için).
    func sampleNow() -> Snapshot { queue.sync { sample() } }

    private func sample() -> Snapshot {
        var snapshot = Snapshot()
        snapshot.cpu = cpu.read()
        snapshot.memory = MemoryReader.read()
        let (gpuState, gpuByPID) = gpu.read()
        snapshot.gpu = gpuState
        snapshot.disk = disk.read()
        snapshot.net = net.read()
        snapshot.battery = BatteryReader.read()
        snapshot.temps = temps.read()
        if snapshot.temps.battery == nil { snapshot.temps.battery = snapshot.battery?.temperature }
        snapshot.thermal = ProcessInfo.processInfo.thermalState
        snapshot.uptime = ProcessInfo.processInfo.systemUptime
        let rates = procs.read()
        snapshot.processCount = procs.totalCount
        // nettop her çağrıda yeni süreç başlatır; 4 sn'den sık çalıştırmaya değmez.
        if Date().timeIntervalSince(lastNettop) >= 3.5 {
            lastNettop = Date()
            netRates = nettop.read()
        }
        snapshot.apps = group(rates, gpu: gpuByPID, net: netRates)
        if Date().timeIntervalSince(lastProjects) >= 5 {
            lastProjects = Date()
            projects = projectReader.read(rates)
        } else {
            // Arada yalnızca CPU/bellek değerlerini tazele.
            let byPID = Dictionary(rates.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
            projects = projects.map { project in
                var updated = project
                updated.processes = project.processes.compactMap { process in
                    guard let rate = byPID[process.id] else { return nil }
                    return ProjectProcess(id: process.id, name: process.name, cpu: rate.cpu, mem: rate.mem, power: rate.power,
                                          ports: process.ports, started: process.started)
                }
                return updated
            }.filter { !$0.processes.isEmpty }
        }
        snapshot.projects = projects
        snapshot.ready = true
        return snapshot
    }

    private func group(_ rates: [ProcRate], gpu: [pid_t: Double], net: [pid_t: (Double, Double)]) -> [AppGroup] {
        let running = Dictionary(NSWorkspace.shared.runningApplications.map { ($0.processIdentifier, $0) },
                                 uniquingKeysWith: { a, _ in a })
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let owners = Dictionary(rates.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        var groups: [String: AppGroup] = [:]
        for rate in rates {
            let key: String
            if let app = running[rate.owner] {
                key = "p\(rate.owner)"
                if groups[key] == nil {
                    let icon = icons[key] ?? app.icon
                    icons[key] = icon
                    groups[key] = AppGroup(id: key, name: app.localizedName ?? rate.name, pid: rate.owner,
                                           bundleID: app.bundleIdentifier, path: app.bundleURL?.path, isSystem: false,
                                           isRegularApp: app.activationPolicy == .regular, icon: icon)
                }
            } else {
                let owner = owners[rate.owner] ?? rate
                let isSystem = owner.uid == 0 || Self.systemPrefixes.contains { owner.path.hasPrefix($0) } || owner.path.isEmpty
                key = isSystem ? "macOS" : "p\(owner.pid)"
                if groups[key] == nil {
                    var icon: NSImage?
                    if !isSystem {
                        icon = icons[key] ?? NSWorkspace.shared.icon(forFile: owner.path)
                        icons[key] = icon
                    }
                    groups[key] = AppGroup(id: key, name: isSystem ? "macOS" : owner.name, pid: isSystem ? 0 : owner.pid,
                                           bundleID: nil, path: isSystem ? nil : owner.path, isSystem: isSystem,
                                           isRegularApp: false, icon: icon)
                }
            }
            groups[key]!.cpu += rate.cpu
            groups[key]!.mem += rate.mem
            groups[key]!.procs += 1
            groups[key]!.diskR += rate.diskR
            groups[key]!.diskW += rate.diskW
            groups[key]!.power += rate.power
            groups[key]!.gpu += gpu[rate.pid] ?? 0
            if let traffic = net[rate.pid] {
                groups[key]!.netIn += traffic.0
                groups[key]!.netOut += traffic.1
            }
            if rate.pid == front { groups[key]!.isFront = true }
        }
        let alive = Set(groups.keys)
        icons = icons.filter { alive.contains($0.key) }
        for key in groups.keys { groups[key]!.gpu = min(groups[key]!.gpu, 100) }
        return groups.values.sorted { $0.cpu > $1.cpu }
    }
}
