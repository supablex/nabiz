import AppKit
import Combine

struct PeriodApp {
    let id: String
    let name: String
    let cpu, mem, net, disk, power: Double
}

struct HistoryPoint {
    let date: Date
    let cpu, memUsed, memPercent, gpu, netIn, netOut, diskR, diskW, power: Double
    let battery: Double?
    let temperature: Double?
    let apps: [PeriodApp]
}

struct ChartPoint: Identifiable {
    let date: Date
    let value: Double
    var series = ""
    var id: String { series + String(date.timeIntervalSince1970) }
}

enum Metric: String, CaseIterable, Identifiable {
    case network, cpu, memory, energy, disk
    var id: String { rawValue }

    var title: String {
        switch self {
        case .network: "Ağ"
        case .cpu: "CPU"
        case .memory: "Bellek"
        case .energy: "Enerji"
        case .disk: "Disk"
        }
    }
}

struct RangeOption: Identifiable, Hashable {
    let seconds: TimeInterval
    let title: String
    var id: TimeInterval { seconds }
    static let all = [RangeOption(seconds: 300, title: "5 dk"), RangeOption(seconds: 900, title: "15 dk"),
                      RangeOption(seconds: 3600, title: "1 sa")]
}

struct Insight: Identifiable {
    let id: String
    var title: String
    var detail: String
    var tag: String
    var symbol: String
    var appID: String?
    var first: Date
    var last: Date
    var active = true
}

struct TopEntry: Identifiable {
    let id: String
    let name: String
    let value: Double
    let text: String
    let isSystem: Bool
}

@MainActor
final class Store: ObservableObject {
    @Published private(set) var snap = Snapshot()
    @Published private(set) var history: [HistoryPoint] = []
    @Published private(set) var insights: [Insight] = []
    let sampler = Sampler()
    let launched = Date()
    var onUpdate: (() -> Void)?
    private var dismissed: Set<String> = []
    private var appCPU: [String: [(date: Date, cpu: Double, front: Bool)]] = [:]
    private var visible = 0

    func start() {
        sampler.onSample = { [weak self] snapshot in
            MainActor.assumeIsolated { self?.apply(snapshot) }
        }
        sampler.start()
    }

    /// Pencere ya da panel görünürken 2 sn, değilse 5 sn'de bir örnekler.
    func setVisible(_ shown: Bool) {
        visible = max(0, visible + (shown ? 1 : -1))
        sampler.setInterval(visible > 0 ? 2 : 5)
    }

    func apply(_ snapshot: Snapshot) {
        snap = snapshot
        let apps = snapshot.apps
        var keep = Set<String>()
        for key in [\AppGroup.cpu, \AppGroup.memD, \AppGroup.net, \AppGroup.disk, \AppGroup.power] {
            apps.sorted { $0[keyPath: key] > $1[keyPath: key] }.prefix(8).forEach { keep.insert($0.id) }
        }
        let top = apps.filter { keep.contains($0.id) }.map {
            PeriodApp(id: $0.id, name: $0.name, cpu: $0.cpu, mem: $0.memD, net: $0.net, disk: $0.disk, power: $0.power)
        }
        history.append(HistoryPoint(date: snapshot.date, cpu: snapshot.cpu.total, memUsed: Double(snapshot.memory.used),
                                    memPercent: snapshot.memory.usedFraction * 100, gpu: snapshot.gpu.util,
                                    netIn: snapshot.net.inRate, netOut: snapshot.net.outRate,
                                    diskR: snapshot.disk.readRate, diskW: snapshot.disk.writeRate, power: snapshot.power,
                                    battery: snapshot.battery?.percent, temperature: snapshot.temps.cpu, apps: top))
        let cutoff = snapshot.date.addingTimeInterval(-3600)
        if let index = history.firstIndex(where: { $0.date >= cutoff }), index > 0 { history.removeFirst(index) }
        updateInsights(snapshot)
        onUpdate?()
    }

    // MARK: Seriler

    func points(_ range: TimeInterval) -> ArraySlice<HistoryPoint> {
        let cutoff = Date().addingTimeInterval(-range)
        let start = history.firstIndex { $0.date >= cutoff } ?? history.endIndex
        return history[start...]
    }

    func series(_ range: TimeInterval, limit: Int = 180, name: String = "", _ value: (HistoryPoint) -> Double?) -> [ChartPoint] {
        let slice = points(range)
        guard !slice.isEmpty else { return [] }
        let bucket = max(1, Int((Double(slice.count) / Double(limit)).rounded(.up)))
        var result: [ChartPoint] = []
        var index = slice.startIndex
        while index < slice.endIndex {
            let end = min(index + bucket, slice.endIndex)
            let values = slice[index ..< end].compactMap(value)
            if !values.isEmpty {
                result.append(ChartPoint(date: slice[end - 1].date, value: values.reduce(0, +) / Double(values.count), series: name))
            }
            index = end
        }
        return result
    }

    /// Hız serisinden aralıktaki toplam bayt.
    func transferred(_ range: TimeInterval, _ value: (HistoryPoint) -> Double) -> Double {
        let slice = Array(points(range))
        guard slice.count > 1 else { return 0 }
        var total = 0.0
        for index in 1 ..< slice.count {
            total += value(slice[index]) * slice[index].date.timeIntervalSince(slice[index - 1].date)
        }
        return total
    }

    func periodTop(_ metric: Metric, range: TimeInterval, limit: Int = 8) -> [TopEntry] {
        let slice = Array(points(range))
        guard !slice.isEmpty else { return [] }
        var totals: [String: (name: String, value: Double)] = [:]
        for (index, point) in slice.enumerated() {
            let elapsed = index > 0 ? point.date.timeIntervalSince(slice[index - 1].date) : 0
            for app in point.apps {
                let value: Double
                switch metric {
                case .cpu: value = app.cpu
                case .memory: value = app.mem
                case .energy: value = app.power
                case .network: value = app.net * elapsed
                case .disk: value = app.disk * elapsed
                }
                totals[app.id, default: (app.name, 0)].value += value
            }
        }
        let count = Double(slice.count)
        return totals.map { id, entry -> TopEntry in
            let value: Double
            let text: String
            switch metric {
            case .cpu:
                value = entry.value / count
                text = Fmt.appCPU(value)
            case .memory:
                value = entry.value / count
                text = Fmt.size(value, binary: true)
            case .energy:
                value = entry.value / count
                text = Fmt.watts(value)
            case .network, .disk:
                value = entry.value
                text = Fmt.size(value)
            }
            return TopEntry(id: id, name: entry.name, value: value, text: text, isSystem: id == "macOS")
        }
        .filter { $0.value > 0 }
        .sorted { $0.value > $1.value }
        .prefix(limit)
        .map { $0 }
    }

    func icon(for id: String) -> NSImage? { snap.apps.first { $0.id == id }?.icon }

    // MARK: Göz at (öneriler)

    private func updateInsights(_ snapshot: Snapshot) {
        let now = snapshot.date
        var active: [String: Insight] = [:]
        func add(_ id: String, _ title: String, _ detail: String, tag: String, symbol: String, app: String? = nil) {
            active[id] = Insight(id: id, title: title, detail: detail, tag: tag, symbol: symbol, appID: app, first: now, last: now)
        }

        let present = Set(snapshot.apps.map(\.id))
        for app in snapshot.apps {
            appCPU[app.id, default: []].append((now, app.cpu, app.isFront))
        }
        appCPU = appCPU.filter { present.contains($0.key) }.mapValues { samples in
            samples.filter { now.timeIntervalSince($0.date) <= 600 }
        }
        for (id, samples) in appCPU where samples.count >= 5 {
            guard let first = samples.first, now.timeIntervalSince(first.date) >= 300 else { continue }
            let average = samples.reduce(0) { $0 + $1.cpu } / Double(samples.count)
            let frontShare = Double(samples.filter(\.front).count) / Double(samples.count)
            guard average >= 50, frontShare < 0.2, let app = snapshot.apps.first(where: { $0.id == id }) else { continue }
            let minutes = Int(now.timeIntervalSince(first.date) / 60)
            add("cpu:" + id, "\(app.name) CPU'yu meşgul ediyor",
                "Son \(minutes) dakikada ortalama \(Fmt.appCPU(average)), arka planda çalışırken.", tag: "CPU", symbol: "cpu", app: id)
        }

        let memory = snapshot.memory
        for app in snapshot.apps where Double(app.mem) >= Double(memory.total) * 0.25 {
            add("mem:" + app.id, "\(app.name) çok bellek kullanıyor",
                "\(Fmt.mem(app.mem)) — toplam belleğin \(Fmt.percent(Double(app.mem) / Double(memory.total) * 100))'si.",
                tag: "Bellek", symbol: "memorychip", app: app.id)
        }
        if memory.pressure != .normal {
            add("pressure", "Bellek baskısı \(memory.pressure.title.lowercased())",
                "Mac sıkıştırma ve takas kullanıyor; kullanmadığın uygulamaları kapatmak hızlandırır.", tag: "Bellek", symbol: "memorychip")
        }
        if memory.swapUsed >= 4 << 30 {
            add("swap", "Takas kullanımı yüksek", "\(Fmt.mem(memory.swapUsed)) takas diske yazılmış durumda.", tag: "Bellek", symbol: "arrow.left.arrow.right")
        }
        let disk = snapshot.disk
        if disk.total > 0, Double(disk.free) < Double(disk.total) * 0.1 {
            add("disk", "Disk dolmak üzere", "Yalnızca \(Fmt.size(Double(disk.free))) boş alan kaldı.", tag: "Disk", symbol: "internaldrive")
        }
        if let battery = snapshot.battery, battery.health < 80 {
            add("battery", "Pil sağlığı düşük", "En yüksek kapasite \(Fmt.percent(battery.health)), \(battery.cycles) döngü.", tag: "Pil", symbol: "battery.25percent")
        }
        if snapshot.thermal == .serious || snapshot.thermal == .critical {
            add("thermal", "Mac ısınıyor", "Termal durum \(thermalTitle(snapshot.thermal).lowercased()); performans düşürülebilir.", tag: "Sıcaklık", symbol: "thermometer.high")
        }
        let idle = snapshot.projects.filter(\.idle)
        if !idle.isEmpty {
            add("idle", "\(idle.count) geliştirme sunucusu boşta çalışıyor",
                "\(idle.map(\.name).prefix(3).joined(separator: ", ")) — toplam \(Fmt.mem(idle.reduce(0) { $0 + $1.mem })) bellek.",
                tag: "Proje", symbol: "folder")
        }

        for (id, insight) in active {
            if let index = insights.firstIndex(where: { $0.id == id }) {
                insights[index].title = insight.title
                insights[index].detail = insight.detail
                insights[index].last = now
                if !insights[index].active {
                    insights[index].active = true
                    insights[index].first = now
                }
            } else if !dismissed.contains(id) {
                insights.append(insight)
            }
        }
        for index in insights.indices where active[insights[index].id] == nil { insights[index].active = false }
        dismissed = dismissed.filter { active[$0] != nil }
        insights.removeAll { !$0.active && now.timeIntervalSince($0.last) > 1800 }
        insights.sort { $0.active != $1.active ? $0.active : $0.first > $1.first }
    }

    func dismiss(_ id: String) {
        dismissed.insert(id)
        insights.removeAll { $0.id == id }
    }

    func clearInsights() {
        dismissed.formUnion(insights.filter(\.active).map(\.id))
        insights.removeAll()
    }

    // MARK: Dışa aktarma

    func csv() -> String {
        let formatter = ISO8601DateFormatter()
        var lines = ["tarih,cpu_yuzde,bellek_bayt,bellek_yuzde,gpu_yuzde,ag_indirme_bps,ag_yukleme_bps,disk_okuma_bps,disk_yazma_bps,guc_w,pil_yuzde,cpu_sicaklik_c"]
        for point in history {
            let values: [String] = [
                formatter.string(from: point.date), String(format: "%.1f", point.cpu), String(format: "%.0f", point.memUsed),
                String(format: "%.1f", point.memPercent), String(format: "%.1f", point.gpu), String(format: "%.0f", point.netIn),
                String(format: "%.0f", point.netOut), String(format: "%.0f", point.diskR), String(format: "%.0f", point.diskW),
                String(format: "%.2f", point.power), point.battery.map { String(format: "%.0f", $0) } ?? "",
                point.temperature.map { String(format: "%.1f", $0) } ?? "",
            ]
            lines.append(values.joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

func thermalTitle(_ state: ProcessInfo.ThermalState) -> String {
    switch state {
    case .nominal: "Normal"
    case .fair: "Ilık"
    case .serious: "Sıcak"
    case .critical: "Kritik"
    @unknown default: "Bilinmiyor"
    }
}

func thermalDetail(_ state: ProcessInfo.ThermalState) -> String {
    switch state {
    case .nominal: "Mac serin çalışıyor, performans kısıtlaması yok."
    case .fair: "Biraz ısınmış; henüz performans düşürülmüyor."
    case .serious: "Isınma nedeniyle performans düşürülüyor olabilir."
    case .critical: "Çok sıcak — ağır işleri durdurmak iyi olur."
    @unknown default: ""
    }
}

final class UIState: ObservableObject {
    @Published var tab: Tab = .overview
    @Published var panelTab: Tab = .overview
    @Published var search = ""
}

enum Tab: String, CaseIterable, Identifiable {
    case overview, cpu, memory, disk, network, gpu, battery, projects
    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: "Genel Bakış"
        case .cpu: "CPU"
        case .memory: "Bellek"
        case .disk: "Disk"
        case .network: "Ağ"
        case .gpu: "GPU"
        case .battery: "Pil"
        case .projects: "Projeler"
        }
    }

    var symbol: String {
        switch self {
        case .overview: "square.grid.2x2.fill"
        case .cpu: "cpu"
        case .memory: "memorychip"
        case .disk: "internaldrive"
        case .network: "network"
        case .gpu: "cube.transparent"
        case .battery: "battery.100percent"
        case .projects: "folder.fill"
        }
    }

    var hasSearch: Bool { self != .overview }
}
