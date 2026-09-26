import Charts
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Ana pencere

struct MainView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var ui: UIState

    var body: some View {
        Group {
            if !store.snap.ready {
                ProgressView("Ölçülüyor…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                switch ui.tab {
                case .overview: OverviewView()
                case .cpu: CPUView()
                case .memory: MemoryView()
                case .disk: DiskView()
                case .network: NetworkView()
                case .gpu: GPUView()
                case .battery: BatteryView()
                case .projects: ProjectsView()
                }
            }
        }
        .frame(minWidth: 1000, minHeight: 660)
    }
}

struct TabBar: View {
    @ObservedObject var ui: UIState

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Tab.allCases) { tab in
                Button {
                    ui.tab = tab
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: tab.symbol).font(.system(size: 10.5, weight: .semibold))
                        Text(tab.title).font(.system(size: 12, weight: .medium))
                    }
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .foregroundStyle(ui.tab == tab ? Color.white : Color.primary.opacity(0.8))
                    .background(Capsule().fill(ui.tab == tab ? AnyShapeStyle(tab.color.gradient) : AnyShapeStyle(Color.clear)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
        .fixedSize()
    }
}

@MainActor
func exportCSV(_ store: Store) {
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.commaSeparatedText]
    let stamp = Date().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false)).replacingOccurrences(of: ":", with: "-")
    panel.nameFieldStringValue = "Nabiz-\(stamp).csv"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
        try store.csv().write(to: url, atomically: true, encoding: .utf8)
    } catch {
        NSAlert(error: error).runModal()
    }
}

// MARK: - Genel bakış

struct OverviewView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var ui: UIState
    @State private var range = 300.0
    @State private var metric = Metric.network
    @State private var chartRange = 900.0
    @State private var showAll = false

    private var snap: Snapshot { store.snap }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
                    cpuCard
                    memoryCard
                    gpuCard
                    diskCard
                    networkCard
                    batteryCard
                }
                insights
                rightNow
                hardware
                overTime
            }
            .padding(20)
        }
    }

    private var header: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Genel Bakış").font(.system(size: 22, weight: .bold))
                Text(machineSummary(snap)).font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            Spacer()
            Picker("", selection: $range) {
                Text("5 dk").tag(300.0)
                Text("1 sa").tag(3600.0)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 110)
            Button {
                exportCSV(store)
            } label: {
                Label("Dışa Aktar", systemImage: "square.and.arrow.up")
            }
        }
    }

    private func metricCard(_ tab: Tab, _ title: String, value: String, unit: String, sub: String? = nil,
                            badge: (String, Color)? = nil, stats: [(String, String)], points: [ChartPoint],
                            maxY: Double? = nil) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    CardTitle(title: title, symbol: tab.symbol, color: tab.color)
                    Spacer()
                    if let badge { Badge(text: badge.0, color: badge.1) }
                }
                BigValue(value: value, unit: unit, sub: sub)
                HStack(spacing: 16) {
                    ForEach(stats.indices, id: \.self) { MiniStat(label: stats[$0].0, value: stats[$0].1) }
                }
                Sparkline(points: points, color: tab.color, maxY: maxY)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { ui.tab = tab }
    }

    private var cpuCard: some View {
        let cpu = snap.cpu
        return metricCard(.cpu, "CPU", value: String(Int(cpu.total.rounded())), unit: "%",
                          stats: [("Kullanıcı", Fmt.percent(cpu.user)), ("Sistem", Fmt.percent(cpu.system)),
                                  ("Yük", Fmt.num(cpu.load.0, 2)), ("Süreç", "\(snap.processCount)")],
                          points: store.series(range) { $0.cpu }, maxY: 100)
    }

    private var memoryCard: some View {
        let memory = snap.memory
        let (value, unit) = Fmt.sizeParts(Double(memory.used), binary: true)
        return metricCard(.memory, "Bellek", value: value, unit: unit, sub: "/ " + Fmt.mem(memory.total),
                          badge: ("Baskı: " + memory.pressure.title, pressureColor(memory.pressure)),
                          stats: [("Uygulama", Fmt.mem(memory.app)), ("Kablolu", Fmt.mem(memory.wired)),
                                  ("Sıkıştırılmış", Fmt.mem(memory.compressed)), ("Takas", Fmt.mem(memory.swapUsed))],
                          points: store.series(range) { $0.memUsed }, maxY: Double(memory.total))
    }

    private var gpuCard: some View {
        let gpu = snap.gpu
        return metricCard(.gpu, "GPU", value: String(Int(gpu.util.rounded())), unit: "%",
                          stats: [("GPU belleği", Fmt.mem(gpu.memoryInUse)), ("Render", Fmt.percent(gpu.renderer)),
                                  ("Tiler", Fmt.percent(gpu.tiler))],
                          points: store.series(range) { $0.gpu }, maxY: 100)
    }

    private var diskCard: some View {
        let disk = snap.disk
        let (value, unit) = Fmt.sizeParts(Double(disk.free))
        return metricCard(.disk, "Disk", value: value, unit: unit, sub: "boş",
                          stats: [("Okuma", Fmt.rate(disk.readRate)), ("Yazma", Fmt.rate(disk.writeRate)),
                                  ("Kapasite", Fmt.size(Double(disk.total)))],
                          points: store.series(range) { $0.diskR + $0.diskW })
    }

    private var networkCard: some View {
        let net = snap.net
        let (value, unit) = Fmt.rateParts(net.inRate)
        return metricCard(.network, "Ağ", value: value, unit: unit, sub: "↑ " + Fmt.rate(net.outRate),
                          stats: [("İndirilen", Fmt.size(Double(net.inTotal))), ("Yüklenen", Fmt.size(Double(net.outTotal))),
                                  ("IP", net.address.isEmpty ? "—" : net.address)],
                          points: store.series(range) { $0.netIn })
    }

    @ViewBuilder private var batteryCard: some View {
        if let battery = snap.battery {
            metricCard(.battery, "Pil", value: String(Int(battery.percent)), unit: "%", sub: battery.statusText,
                       stats: [("Güç", Fmt.watts(snap.power)), ("Sağlık", Fmt.percent(battery.health)),
                               ("Döngü", "\(battery.cycles)"), ("Sıcaklık", Fmt.temp(battery.temperature))],
                       points: store.series(range) { $0.battery }, maxY: 100)
        } else {
            metricCard(.battery, "Enerji", value: Fmt.watts(snap.power), unit: "", sub: "uygulamalar toplamı",
                       stats: [], points: store.series(range) { $0.power })
        }
    }

    // Göz at

    private var insights: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: "Göz At") {
                if store.insights.count > 4 {
                    Button(showAll ? "Daha az" : "Tümünü göster (\(store.insights.count))") { showAll.toggle() }.buttonStyle(.link)
                }
                if !store.insights.isEmpty {
                    Button("Temizle") { store.clearInsights() }.buttonStyle(.link)
                }
            }
            Card(padding: 0) {
                VStack(spacing: 0) {
                    if store.insights.isEmpty {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
                            Text("Her şey yolunda — dikkat gerektiren bir şey yok.").foregroundStyle(.secondary)
                        }
                        .font(.system(size: 12.5))
                        .padding(14)
                    } else {
                        let list = Array(store.insights.prefix(showAll ? 30 : 4))
                        ForEach(list) { insight in
                            InsightRow(insight: insight)
                            if insight.id != list.last?.id { Divider().padding(.leading, 44) }
                        }
                    }
                }
            }
        }
    }

    // Şu an

    private var rightNow: some View {
        let memory = snap.memory
        return VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Şu An")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 12) {
                DonutCard(title: "Türüne göre bellek", symbol: "memorychip", color: .memC, slices: [
                    Slice(id: "app", name: "Uygulama", value: Double(memory.app), color: .memC, text: Fmt.mem(memory.app)),
                    Slice(id: "wired", name: "Kablolu", value: Double(memory.wired), color: .diskC, text: Fmt.mem(memory.wired)),
                    Slice(id: "comp", name: "Sıkıştırılmış", value: Double(memory.compressed), color: .gpuC, text: Fmt.mem(memory.compressed)),
                    Slice(id: "cache", name: "Önbellek", value: Double(memory.cached), color: .cpuC, text: Fmt.mem(memory.cached)),
                    Slice(id: "free", name: "Boş", value: Double(memory.free), color: .gray.opacity(0.4), text: Fmt.mem(memory.free)),
                ], center: Fmt.percent(memory.usedFraction * 100), caption: "kullanımda")
                DonutCard(title: "Uygulamaya göre bellek", symbol: "square.stack.3d.up", color: .memC,
                          slices: appSlices(snap.apps, total: Double(memory.used), value: \.memD) { Fmt.size($0, binary: true) },
                          center: Fmt.sizeParts(Double(memory.used), binary: true).0, caption: Fmt.sizeParts(Double(memory.used), binary: true).1)
                DonutCard(title: "Uygulamaya göre CPU", symbol: "cpu", color: .cpuC,
                          slices: appSlices(snap.apps, total: 100, value: { $0.cpu / Fmt.cores },
                                            text: { "%" + Fmt.num($0, $0 < 10 ? 1 : 0) }, rest: "Boşta / diğer"),
                          center: Fmt.percent(snap.cpu.total), caption: "tüm Mac")
                DonutCard(title: "Uygulamaya göre güç", symbol: "bolt.fill", color: .batC,
                          slices: appSlices(snap.apps, value: \.power, text: Fmt.watts),
                          center: Fmt.watts(snap.apps.reduce(0) { $0 + $1.power }), caption: "uygulamalar")
                    .help("Uygulamaların kendi enerji sayaçları; ekran ve diğer donanım dahil değil.")
            }
            .frame(minHeight: 150)
        }
    }

    // Donanım

    private var hardware: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Donanım")
            HStack(alignment: .top, spacing: 12) {
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        CardTitle(title: "Sıcaklık", symbol: "thermometer.medium", color: .upC)
                        HStack(spacing: 22) {
                            MiniStat(label: "CPU", value: Fmt.temp(snap.temps.cpu))
                            MiniStat(label: "SSD", value: Fmt.temp(snap.temps.ssd))
                            MiniStat(label: "Pil", value: Fmt.temp(snap.temps.battery))
                        }
                        Sparkline(points: store.series(range) { $0.temperature }, color: .upC, height: 26)
                    }
                }
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        CardTitle(title: "Termal durum", symbol: "flame.fill", color: snap.thermal == .nominal ? .batC : .projC)
                        Text(thermalTitle(snap.thermal)).font(.system(size: 18, weight: .semibold, design: .rounded))
                        Text(thermalDetail(snap.thermal)).font(.system(size: 11.5)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        CardTitle(title: "Pil sağlığı", symbol: "heart.fill", color: .batC)
                        if let battery = snap.battery {
                            Text(Fmt.percent(battery.health)).font(.system(size: 18, weight: .semibold, design: .rounded))
                            Text("\(battery.cycles) döngü · \(battery.maxCapacity) / \(battery.designCapacity) mAh")
                                .font(.system(size: 11.5)).foregroundStyle(.secondary)
                        } else {
                            Text("Bu Mac'te pil yok").foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    // Zaman içinde

    private var overTime: some View {
        let top = store.periodTop(metric, range: chartRange)
        let maxValue = top.first?.value ?? 1
        return VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: "Zaman İçinde") {
                Picker("", selection: $metric) {
                    ForEach(Metric.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 330)
                Picker("", selection: $chartRange) {
                    ForEach(RangeOption.all) { Text($0.title).tag($0.seconds) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 150)
            }
            Card {
                HStack(alignment: .top, spacing: 18) {
                    VStack(alignment: .leading, spacing: 8) {
                        metricHeadline
                        metricChart.frame(height: 210)
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        Text("Bu dönemde en çok").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                        if top.isEmpty {
                            Text("Veri toplanıyor…").font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        ForEach(top) { entry in
                            TopRow(icon: store.icon(for: entry.id), isSystem: entry.isSystem, name: entry.name,
                                   fraction: entry.value / maxValue, text: entry.text, color: metricColor)
                        }
                    }
                    .frame(width: 300)
                }
            }
        }
    }

    private var metricColor: Color {
        switch metric {
        case .network: .netC
        case .cpu: .cpuC
        case .memory: .memC
        case .energy: .batC
        case .disk: .diskC
        }
    }

    @ViewBuilder private var metricHeadline: some View {
        switch metric {
        case .network:
            SeriesLegend(items: [("İndirme", .downC, Fmt.rate(snap.net.inRate)), ("Yükleme", .upC, Fmt.rate(snap.net.outRate)),
                                 ("Dönemde", .secondary, Fmt.size(store.transferred(chartRange) { $0.netIn + $0.netOut }))])
        case .cpu:
            SeriesLegend(items: [("CPU", .cpuC, Fmt.percent(snap.cpu.total))])
        case .memory:
            SeriesLegend(items: [("Kullanılan", .memC, Fmt.mem(snap.memory.used))])
        case .energy:
            SeriesLegend(items: [("Güç", .batC, Fmt.watts(snap.power))])
        case .disk:
            SeriesLegend(items: [("Okuma", .downC, Fmt.rate(snap.disk.readRate)), ("Yazma", .upC, Fmt.rate(snap.disk.writeRate))])
        }
    }

    @ViewBuilder private var metricChart: some View {
        switch metric {
        case .network:
            TimeChart(series: [ChartSeries(name: "İndirme", color: .downC, points: store.series(chartRange, limit: 240, name: "in") { $0.netIn }),
                               ChartSeries(name: "Yükleme", color: .upC, points: store.series(chartRange, limit: 240, name: "out") { $0.netOut })],
                      format: Fmt.rate)
        case .cpu:
            TimeChart(series: [ChartSeries(name: "CPU", color: .cpuC, points: store.series(chartRange, limit: 240) { $0.cpu })],
                      format: Fmt.percent, maxY: 100)
        case .memory:
            TimeChart(series: [ChartSeries(name: "Bellek", color: .memC, points: store.series(chartRange, limit: 240) { $0.memUsed })],
                      format: { Fmt.size($0, binary: true) }, maxY: Double(snap.memory.total))
        case .energy:
            TimeChart(series: [ChartSeries(name: "Güç", color: .batC, points: store.series(chartRange, limit: 240) { $0.power })],
                      format: Fmt.watts)
        case .disk:
            TimeChart(series: [ChartSeries(name: "Okuma", color: .downC, points: store.series(chartRange, limit: 240, name: "r") { $0.diskR }),
                               ChartSeries(name: "Yazma", color: .upC, points: store.series(chartRange, limit: 240, name: "w") { $0.diskW })],
                      format: Fmt.rate)
        }
    }
}

struct InsightRow: View {
    @EnvironmentObject var store: Store
    let insight: Insight

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if let id = insight.appID, id != "macOS", let icon = store.icon(for: id) {
                    AppIconView(icon: icon, isSystem: false, size: 22)
                } else {
                    Image(systemName: insight.symbol).font(.system(size: 13)).foregroundStyle(.orange)
                }
            }
            .frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(insight.title).font(.system(size: 12.5, weight: .medium))
                Text(insight.detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            Badge(text: insight.tag, color: insight.active ? .cpuC : .secondary)
            Text(insight.active ? Fmt.ago(insight.first) : "geçti").font(.system(size: 11)).foregroundStyle(.secondary)
                .frame(width: 90, alignment: .trailing)
            Button {
                store.dismiss(insight.id)
            } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Gizle")
        }
        .opacity(insight.active ? 1 : 0.55)
        .padding(.horizontal, 12).padding(.vertical, 9)
    }
}

// MARK: - Ayrıntı sekmeleri

struct DetailHeader: View {
    let tab: Tab
    let title: String
    let subtitle: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: tab.symbol)
                .font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tab.color.gradient))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 20, weight: .bold))
                Text(subtitle).font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
        }
    }
}

struct DetailLayout<Top: View>: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var ui: UIState
    let tab: Tab
    let title: String
    let subtitle: String
    @ViewBuilder var top: Top

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            DetailHeader(tab: tab, title: title, subtitle: subtitle)
            top.fixedSize(horizontal: false, vertical: true)
            AppTable(tab: tab, apps: filtered).id(tab)
        }
        .padding(20)
    }

    private var filtered: [AppGroup] {
        let query = ui.search.trimmingCharacters(in: .whitespaces)
        let apps = store.snap.apps
        return query.isEmpty ? apps : apps.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }
}

struct ChartCard<Legend: View>: View {
    let series: [ChartSeries]
    let format: (Double) -> String
    var maxY: Double?
    @ViewBuilder var legend: Legend

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                legend
                TimeChart(series: series, format: format, maxY: maxY)
            }
        }
    }
}

struct CPUView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        let snap = store.snap
        let cpu = snap.cpu
        DetailLayout(tab: .cpu, title: "CPU", subtitle: machineSummary(snap)) {
            HStack(alignment: .top, spacing: 12) {
                ChartCard(series: [ChartSeries(name: "CPU", color: .cpuC, points: store.series(900, limit: 240) { $0.cpu })],
                          format: Fmt.percent, maxY: 100) {
                    HStack {
                        BigValue(value: String(Int(cpu.total.rounded())), unit: "%", sub: "son 15 dakika")
                        Spacer()
                        SeriesLegend(items: [("Kullanıcı", .cpuC, Fmt.percent(cpu.user)), ("Sistem", .memC, Fmt.percent(cpu.system))])
                    }
                }
                Card {
                    VStack(alignment: .leading, spacing: 10) {
                        CardTitle(title: "Çekirdekler", symbol: "square.grid.3x3.fill", color: .cpuC)
                        CoreBars(values: cpu.perCore, height: 118)
                    }
                }
                .frame(width: 330)
            }
            .frame(height: 210)
            HStack(spacing: 12) {
                StatCard(title: "Kullanıcı", value: Fmt.percent(cpu.user))
                StatCard(title: "Sistem", value: Fmt.percent(cpu.system))
                StatCard(title: "Boşta", value: Fmt.percent(cpu.idle))
                StatCard(title: "Yük ortalaması", value: "\(Fmt.num(cpu.load.0, 2)) · \(Fmt.num(cpu.load.1, 2)) · \(Fmt.num(cpu.load.2, 2))", sub: "1 · 5 · 15 dk")
                StatCard(title: "Süreçler", value: "\(snap.processCount)")
                StatCard(title: "Sıcaklık", value: Fmt.temp(snap.temps.cpu), sub: thermalTitle(snap.thermal))
            }
        }
    }
}

struct MemoryView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        let snap = store.snap
        let memory = snap.memory
        let total = Double(memory.total)
        let biggest = snap.apps.max { $0.mem < $1.mem }
        DetailLayout(tab: .memory, title: "Bellek", subtitle: "\(Fmt.mem(memory.total)) birleşik bellek") {
            HStack(alignment: .top, spacing: 12) {
                ChartCard(series: [ChartSeries(name: "Bellek", color: .memC, points: store.series(900, limit: 240) { $0.memUsed })],
                          format: { Fmt.size($0, binary: true) }, maxY: total) {
                    HStack {
                        let parts = Fmt.sizeParts(Double(memory.used), binary: true)
                        BigValue(value: parts.0, unit: parts.1, sub: "/ \(Fmt.mem(memory.total)) kullanımda")
                        Spacer()
                        Badge(text: "Baskı: " + memory.pressure.title, color: pressureColor(memory.pressure))
                    }
                }
                Card {
                    VStack(alignment: .leading, spacing: 9) {
                        CardTitle(title: "Dağılım", symbol: "chart.bar.fill", color: .memC)
                        StackedBar(parts: [(Double(memory.app) / total, .memC), (Double(memory.wired) / total, .diskC),
                                           (Double(memory.compressed) / total, .gpuC), (Double(memory.cached) / total, .cpuC)], height: 10)
                        LegendRow(color: .memC, label: "Uygulama", value: Fmt.mem(memory.app))
                        LegendRow(color: .diskC, label: "Kablolu", value: Fmt.mem(memory.wired))
                        LegendRow(color: .gpuC, label: "Sıkıştırılmış", value: Fmt.mem(memory.compressed))
                        LegendRow(color: .cpuC, label: "Önbellek", value: Fmt.mem(memory.cached))
                        LegendRow(color: .gray, label: "Boş", value: Fmt.mem(memory.free))
                        LegendRow(color: .upC, label: "Takas", value: Fmt.mem(memory.swapUsed))
                    }
                }
                .frame(width: 330)
            }
            .frame(height: 210)
            HStack(spacing: 12) {
                StatCard(title: "Bellek baskısı", value: memory.pressure.title, color: pressureColor(memory.pressure))
                StatCard(title: "Kullanılabilir", value: Fmt.mem(memory.free + memory.cached), sub: "boş + önbellek")
                StatCard(title: "Takas", value: Fmt.mem(memory.swapUsed))
                StatCard(title: "En büyük uygulama", value: biggest?.name ?? "—", sub: biggest.map { Fmt.mem($0.mem) })
            }
        }
    }
}

struct DiskView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        let snap = store.snap
        let disk = snap.disk
        let busiest = snap.apps.max { $0.disk < $1.disk }
        DetailLayout(tab: .disk, title: "Disk", subtitle: "\(disk.name) · \(Fmt.size(Double(disk.total)))") {
            HStack(alignment: .top, spacing: 12) {
                ChartCard(series: [ChartSeries(name: "Okuma", color: .downC, points: store.series(900, limit: 240, name: "r") { $0.diskR }),
                                   ChartSeries(name: "Yazma", color: .upC, points: store.series(900, limit: 240, name: "w") { $0.diskW })],
                          format: Fmt.rate) {
                    SeriesLegend(items: [("Okuma", .downC, Fmt.rate(disk.readRate)), ("Yazma", .upC, Fmt.rate(disk.writeRate))])
                }
                Card {
                    VStack(alignment: .leading, spacing: 9) {
                        CardTitle(title: disk.name, symbol: "internaldrive.fill", color: .diskC)
                        let parts = Fmt.sizeParts(Double(disk.free))
                        BigValue(value: parts.0, unit: parts.1, sub: "boş", size: 26)
                        UsageBar(fraction: Double(disk.used) / Double(max(disk.total, 1)), color: .diskC, height: 9)
                        LegendRow(color: .diskC, label: "Kullanılan", value: Fmt.size(Double(disk.used)))
                        LegendRow(color: .gray, label: "Boş (temizlenebilir dahil)", value: Fmt.size(Double(disk.free)))
                        LegendRow(color: .secondary, label: "Kapasite", value: Fmt.size(Double(disk.total)))
                    }
                }
                .frame(width: 330)
            }
            .frame(height: 210)
            HStack(spacing: 12) {
                StatCard(title: "Okuma", value: Fmt.rate(disk.readRate))
                StatCard(title: "Yazma", value: Fmt.rate(disk.writeRate))
                StatCard(title: "Açılıştan beri okunan", value: Fmt.size(Double(disk.readTotal)))
                StatCard(title: "Açılıştan beri yazılan", value: Fmt.size(Double(disk.writeTotal)))
                StatCard(title: "SSD sıcaklığı", value: Fmt.temp(snap.temps.ssd))
                StatCard(title: "En aktif", value: busiest.map { $0.disk > 0 ? $0.name : "—" } ?? "—",
                         sub: busiest.map { $0.disk > 0 ? Fmt.rate($0.disk) : "" })
            }
        }
    }
}

struct NetworkView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        let snap = store.snap
        let net = snap.net
        let busiest = snap.apps.max { $0.net < $1.net }
        let hourIn = store.transferred(3600) { $0.netIn }, hourOut = store.transferred(3600) { $0.netOut }
        DetailLayout(tab: .network, title: "Ağ",
                     subtitle: net.address.isEmpty ? "Bağlantı yok" : "\(net.interface) · \(net.address)") {
            HStack(alignment: .top, spacing: 12) {
                ChartCard(series: [ChartSeries(name: "İndirme", color: .downC, points: store.series(900, limit: 240, name: "in") { $0.netIn }),
                                   ChartSeries(name: "Yükleme", color: .upC, points: store.series(900, limit: 240, name: "out") { $0.netOut })],
                          format: Fmt.rate) {
                    HStack(spacing: 18) {
                        VStack(alignment: .leading, spacing: 0) {
                            let down = Fmt.rateParts(net.inRate)
                            BigValue(value: "↓ " + down.0, unit: down.1, size: 26)
                            let up = Fmt.rateParts(net.outRate)
                            BigValue(value: "↑ " + up.0, unit: up.1, size: 17)
                        }
                        Spacer()
                        SeriesLegend(items: [("İndirme", .downC, ""), ("Yükleme", .upC, "")])
                    }
                }
                Card {
                    VStack(alignment: .leading, spacing: 9) {
                        CardTitle(title: "Bağlantı", symbol: "wifi", color: .netC)
                        LegendRow(color: .netC, label: "Arayüz", value: net.interface.isEmpty ? "—" : net.interface)
                        LegendRow(color: .netC, label: "Yerel IP", value: net.address.isEmpty ? "—" : net.address)
                        LegendRow(color: .downC, label: "Son 1 saatte indirilen", value: Fmt.size(hourIn))
                        LegendRow(color: .upC, label: "Son 1 saatte yüklenen", value: Fmt.size(hourOut))
                        Text("Uygulama başına trafik nettop ile ölçülür.").font(.system(size: 10.5)).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 330)
            }
            .frame(height: 210)
            HStack(spacing: 12) {
                StatCard(title: "Açılıştan beri indirilen", value: Fmt.size(Double(net.inTotal)))
                StatCard(title: "Açılıştan beri yüklenen", value: Fmt.size(Double(net.outTotal)))
                StatCard(title: "Son 1 saat", value: Fmt.size(hourIn + hourOut))
                StatCard(title: "En aktif", value: busiest.map { $0.net > 0 ? $0.name : "—" } ?? "—",
                         sub: busiest.map { $0.net > 0 ? Fmt.rate($0.net) : "" })
            }
        }
    }
}

struct GPUView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        let snap = store.snap
        let gpu = snap.gpu
        let busiest = snap.apps.max { $0.gpu < $1.gpu }
        DetailLayout(tab: .gpu, title: "GPU", subtitle: gpu.cores > 0 ? "\(gpu.model) · \(gpu.cores) çekirdekli GPU" : gpu.model) {
            HStack(alignment: .top, spacing: 12) {
                ChartCard(series: [ChartSeries(name: "GPU", color: .gpuC, points: store.series(900, limit: 240) { $0.gpu })],
                          format: Fmt.percent, maxY: 100) {
                    BigValue(value: String(Int(gpu.util.rounded())), unit: "%", sub: "son 15 dakika")
                }
                Card {
                    VStack(alignment: .leading, spacing: 9) {
                        CardTitle(title: gpu.model, symbol: "cube.transparent.fill", color: .gpuC)
                        LegendRow(color: .gpuC, label: "Kullanım", value: Fmt.percent(gpu.util))
                        LegendRow(color: .memC, label: "Render birimi", value: Fmt.percent(gpu.renderer))
                        LegendRow(color: .cpuC, label: "Tiler", value: Fmt.percent(gpu.tiler))
                        LegendRow(color: .diskC, label: "Kullanılan GPU belleği", value: Fmt.mem(gpu.memoryInUse))
                        if gpu.cores > 0 { LegendRow(color: .secondary, label: "GPU çekirdeği", value: "\(gpu.cores)") }
                    }
                }
                .frame(width: 330)
            }
            .frame(height: 210)
            HStack(spacing: 12) {
                StatCard(title: "Kullanım", value: Fmt.percent(gpu.util))
                StatCard(title: "GPU belleği", value: Fmt.mem(gpu.memoryInUse))
                StatCard(title: "En çok kullanan", value: busiest.map { $0.gpu > 0.05 ? $0.name : "—" } ?? "—",
                         sub: busiest.map { $0.gpu > 0.05 ? Fmt.percent($0.gpu) : "" })
            }
        }
    }
}

struct BatteryView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        let snap = store.snap
        let hungriest = snap.apps.max { $0.power < $1.power }
        if let battery = snap.battery {
            DetailLayout(tab: .battery, title: "Pil", subtitle: "\(battery.statusText) · \(battery.cycles) döngü") {
                HStack(alignment: .top, spacing: 12) {
                    ChartCard(series: [ChartSeries(name: "Pil", color: .batC, points: store.series(3600, limit: 240) { $0.battery })],
                              format: Fmt.percent, maxY: 100) {
                        HStack {
                            BigValue(value: String(Int(battery.percent)), unit: "%", sub: "son 1 saat")
                            Spacer()
                            SeriesLegend(items: [("Güç", .batC, Fmt.watts(snap.power))])
                        }
                    }
                    Card {
                        VStack(alignment: .leading, spacing: 9) {
                            CardTitle(title: "Durum", symbol: battery.charging ? "battery.100percent.bolt" : "battery.75percent", color: .batC)
                            LegendRow(color: .batC, label: "Durum", value: battery.statusText)
                            LegendRow(color: .batC, label: battery.charging ? "Dolmasına" : "Kalan süre",
                                      value: battery.minutesLeft.map { Fmt.duration(TimeInterval($0 * 60)) } ?? "—")
                            LegendRow(color: .diskC, label: "Sistem gücü", value: Fmt.watts(snap.power))
                            LegendRow(color: .cpuC, label: "Gerilim", value: Fmt.num(battery.voltage, 2) + " V")
                            LegendRow(color: .upC, label: "Sıcaklık", value: Fmt.temp(battery.temperature))
                            LegendRow(color: .secondary, label: "Adaptör",
                                      value: battery.plugged ? (battery.adapter ?? "\(battery.adapterWatts) W") : "Takılı değil")
                        }
                    }
                    .frame(width: 330)
                }
                .frame(height: 210)
                HStack(spacing: 12) {
                    StatCard(title: "Güç", value: Fmt.watts(snap.power), sub: battery.plugged ? "adaptörden" : "pilden")
                    StatCard(title: "En yüksek kapasite", value: Fmt.percent(battery.health),
                             sub: "\(battery.maxCapacity) / \(battery.designCapacity) mAh",
                             color: battery.health < 80 ? .orange : .primary)
                    StatCard(title: "Döngü sayısı", value: "\(battery.cycles)")
                    StatCard(title: "En çok tüketen", value: hungriest?.name ?? "—", sub: hungriest.map { Fmt.watts($0.power) })
                }
            }
        } else {
            DetailLayout(tab: .battery, title: "Enerji", subtitle: "Bu Mac'te pil yok") {
                HStack(spacing: 12) {
                    StatCard(title: "Uygulamalar toplamı", value: Fmt.watts(snap.power))
                    StatCard(title: "En çok tüketen", value: hungriest?.name ?? "—", sub: hungriest.map { Fmt.watts($0.power) })
                }
            }
        }
    }
}

// MARK: - Uygulama tablosu

struct NameCell: View {
    let app: AppGroup

    var body: some View {
        HStack(spacing: 7) {
            AppIconView(icon: app.icon, isSystem: app.isSystem, size: 16)
            Text(app.name).lineLimit(1)
            if app.isFront { Circle().fill(Color.cpuC).frame(width: 5, height: 5).help("Önde") }
        }
    }
}

struct BarCell: View {
    let fraction: Double
    let text: String
    let color: Color

    var body: some View {
        HStack(spacing: 8) {
            UsageBar(fraction: fraction, color: color, height: 4).frame(width: 70)
            Text(text).monospacedDigit().frame(minWidth: 64, alignment: .trailing)
        }
    }
}

struct AppTable: View {
    let tab: Tab
    let apps: [AppGroup]
    @State private var sort: [KeyPathComparator<AppGroup>]
    @State private var selection = Set<String>()

    init(tab: Tab, apps: [AppGroup]) {
        self.tab = tab
        self.apps = apps
        let key: KeyPathComparator<AppGroup> = switch tab {
        case .memory: KeyPathComparator(\AppGroup.memD, order: .reverse)
        case .disk: KeyPathComparator(\AppGroup.disk, order: .reverse)
        case .network: KeyPathComparator(\AppGroup.net, order: .reverse)
        case .gpu: KeyPathComparator(\AppGroup.gpu, order: .reverse)
        case .battery: KeyPathComparator(\AppGroup.power, order: .reverse)
        default: KeyPathComparator(\AppGroup.cpu, order: .reverse)
        }
        _sort = State(initialValue: [key])
    }

    var body: some View {
        let rows = apps.sorted(using: sort)
        let maxMem = max(rows.map(\.memD).max() ?? 1, 1)
        let maxCPU = max(rows.map(\.cpu).max() ?? 1, 1)
        Group {
            switch tab {
            case .memory:
                Table(rows, selection: $selection, sortOrder: $sort) {
                    TableColumn("Ad", value: \.name) { NameCell(app: $0) }.width(min: 220, ideal: 320)
                    TableColumn("Bellek", value: \.memD) { BarCell(fraction: $0.memD / maxMem, text: Fmt.mem($0.mem), color: .memC) }
                    TableColumn("CPU", value: \.cpu) { Text(Fmt.appCPU($0.cpu)).monospacedDigit() }
                    TableColumn("Süreç", value: \.procs) { Text("\($0.procs)").monospacedDigit() }.width(70)
                }
            case .disk:
                Table(rows, selection: $selection, sortOrder: $sort) {
                    TableColumn("Ad", value: \.name) { NameCell(app: $0) }.width(min: 220, ideal: 320)
                    TableColumn("Okuma", value: \.diskR) { Text(Fmt.rate($0.diskR)).monospacedDigit() }
                    TableColumn("Yazma", value: \.diskW) { Text(Fmt.rate($0.diskW)).monospacedDigit() }
                    TableColumn("CPU", value: \.cpu) { Text(Fmt.appCPU($0.cpu)).monospacedDigit() }
                    TableColumn("Bellek", value: \.memD) { Text(Fmt.mem($0.mem)).monospacedDigit() }
                    TableColumn("Süreç", value: \.procs) { Text("\($0.procs)").monospacedDigit() }.width(70)
                }
            case .network:
                Table(rows, selection: $selection, sortOrder: $sort) {
                    TableColumn("Ad", value: \.name) { NameCell(app: $0) }.width(min: 220, ideal: 320)
                    TableColumn("İndirme", value: \.netIn) { Text(Fmt.rate($0.netIn)).monospacedDigit() }
                    TableColumn("Yükleme", value: \.netOut) { Text(Fmt.rate($0.netOut)).monospacedDigit() }
                    TableColumn("CPU", value: \.cpu) { Text(Fmt.appCPU($0.cpu)).monospacedDigit() }
                    TableColumn("Bellek", value: \.memD) { Text(Fmt.mem($0.mem)).monospacedDigit() }
                    TableColumn("Süreç", value: \.procs) { Text("\($0.procs)").monospacedDigit() }.width(70)
                }
            case .gpu:
                Table(rows, selection: $selection, sortOrder: $sort) {
                    TableColumn("Ad", value: \.name) { NameCell(app: $0) }.width(min: 220, ideal: 320)
                    TableColumn("GPU", value: \.gpu) { BarCell(fraction: $0.gpu / 100, text: Fmt.num($0.gpu, 1) + " %", color: .gpuC) }
                    TableColumn("CPU", value: \.cpu) { Text(Fmt.appCPU($0.cpu)).monospacedDigit() }
                    TableColumn("Bellek", value: \.memD) { Text(Fmt.mem($0.mem)).monospacedDigit() }
                    TableColumn("Süreç", value: \.procs) { Text("\($0.procs)").monospacedDigit() }.width(70)
                }
            case .battery:
                Table(rows, selection: $selection, sortOrder: $sort) {
                    TableColumn("Ad", value: \.name) { NameCell(app: $0) }.width(min: 220, ideal: 320)
                    TableColumn("Güç", value: \.power) { Text(Fmt.watts($0.power)).monospacedDigit() }
                    TableColumn("CPU", value: \.cpu) { Text(Fmt.appCPU($0.cpu)).monospacedDigit() }
                    TableColumn("GPU", value: \.gpu) { Text(Fmt.num($0.gpu, 1) + " %").monospacedDigit() }
                    TableColumn("Bellek", value: \.memD) { Text(Fmt.mem($0.mem)).monospacedDigit() }
                    TableColumn("Süreç", value: \.procs) { Text("\($0.procs)").monospacedDigit() }.width(70)
                }
            default:
                Table(rows, selection: $selection, sortOrder: $sort) {
                    TableColumn("Ad", value: \.name) { NameCell(app: $0) }.width(min: 220, ideal: 320)
                    TableColumn("CPU", value: \.cpu) { BarCell(fraction: $0.cpu / maxCPU, text: Fmt.appCPU($0.cpu), color: .cpuC) }
                    TableColumn("Bellek", value: \.memD) { Text(Fmt.mem($0.mem)).monospacedDigit() }
                    TableColumn("Güç", value: \.power) { Text(Fmt.watts($0.power)).monospacedDigit() }
                    TableColumn("Süreç", value: \.procs) { Text("\($0.procs)").monospacedDigit() }.width(70)
                }
            }
        }
        .contextMenu(forSelectionType: String.self) { ids in
            let chosen = apps.filter { ids.contains($0.id) }
            let quittable = chosen.filter { $0.isRegularApp && $0.pid > 0 && $0.bundleID != appBundleID }
            if !quittable.isEmpty {
                Button(quittable.count == 1 ? "\(quittable[0].name) uygulamasından çık" : "\(quittable.count) uygulamadan çık") {
                    quittable.forEach { NSRunningApplication(processIdentifier: $0.pid)?.terminate() }
                }
            }
            let paths = chosen.compactMap(\.path)
            if !paths.isEmpty {
                Button("Finder'da göster") {
                    NSWorkspace.shared.activateFileViewerSelecting(paths.map { URL(fileURLWithPath: $0) })
                }
            }
            Button("Etkinlik İzleyicisi'ni aç") {
                NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"),
                                                   configuration: NSWorkspace.OpenConfiguration())
            }
        }
    }
}

// MARK: - Projeler

@MainActor
func stopProcesses(_ pids: [pid_t], title: String, store: Store) {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = "Süreçlere normal kapatma sinyali (SIGTERM) gönderilir; kaydedilmemiş iş kaybolabilir."
    alert.addButton(withTitle: "Durdur")
    alert.addButton(withTitle: "Vazgeç")
    guard alert.runModal() == .alertFirstButtonReturn else { return }
    let own = getuid()
    for pid in pids where pid > 1 {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_uid == own else { continue }
        kill(pid, SIGTERM)
    }
    store.sampler.refreshProjectsSoon()
}

struct ProjectsView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var ui: UIState

    var body: some View {
        let all = store.snap.projects
        let query = ui.search.trimmingCharacters(in: .whitespaces)
        let projects = query.isEmpty ? all : all.filter {
            $0.name.localizedCaseInsensitiveContains(query) || $0.displayPath.localizedCaseInsensitiveContains(query)
        }
        let idle = all.filter(\.idle)
        let ports = Array(Set(all.flatMap(\.ports))).sorted()
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                DetailHeader(tab: .projects, title: "\(all.count) proje çalışıyor",
                             subtitle: "Terminalden başlatılan geliştirme sunucuları, portları ve kaynak kullanımları")
                HStack(alignment: .top, spacing: 12) {
                    StatCard(title: "Bellek", value: Fmt.mem(all.reduce(0) { $0 + $1.mem }), sub: "tüm projeler")
                    StatCard(title: "CPU", value: Fmt.appCPU(all.reduce(0) { $0 + $1.cpu }))
                    StatCard(title: "Süreçler", value: "\(all.reduce(0) { $0 + $1.processes.count })")
                    Card(padding: 12) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Açık portlar").font(.system(size: 11)).foregroundStyle(.secondary)
                            Text("\(ports.count)").font(.system(size: 19, weight: .semibold, design: .rounded))
                            HStack(spacing: 4) {
                                ForEach(ports.prefix(6), id: \.self) { Chip(text: String($0), color: .projC) }
                            }
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                if !idle.isEmpty {
                    HStack(spacing: 10) {
                        Image(systemName: "moon.zzz.fill").foregroundStyle(Color.projC)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(idle.count) geliştirme sunucusu boşta çalışıyor").font(.system(size: 12.5, weight: .semibold))
                            Text("\(idle.map(\.name).joined(separator: ", ")) — 10 dakikadır neredeyse hiç CPU kullanmadı, toplam \(Fmt.mem(idle.reduce(0) { $0 + $1.mem })).")
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Hepsini durdur") {
                            stopProcesses(idle.flatMap { $0.processes.map(\.id) }, title: "\(idle.count) boştaki sunucu durdurulsun mu?", store: store)
                        }
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.projC.opacity(0.12)))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.projC.opacity(0.35)))
                }
                if projects.isEmpty {
                    Card {
                        VStack(spacing: 6) {
                            Image(systemName: "folder.badge.questionmark").font(.system(size: 28)).foregroundStyle(.secondary)
                            Text(all.isEmpty ? "Çalışan proje yok" : "Aramayla eşleşen proje yok").font(.system(size: 14, weight: .semibold))
                            Text("Terminalden bir geliştirme sunucusu başlattığında (npm run dev, python manage.py runserver…) burada görünür.")
                                .font(.system(size: 11.5)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity).padding(20)
                    }
                }
                ForEach(projects) { ProjectRow(project: $0) }
            }
            .padding(20)
        }
    }
}

struct ProjectRow: View {
    @EnvironmentObject var store: Store
    let project: Project
    @State private var expanded = false

    var body: some View {
        Card(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary).frame(width: 12)
                    Image(systemName: "folder.fill").foregroundStyle(Color.projC).font(.system(size: 17))
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(project.name).font(.system(size: 13.5, weight: .semibold))
                            if !project.kind.isEmpty { Chip(text: project.kind) }
                            ForEach(project.ports.prefix(5), id: \.self) { port in
                                Button {
                                    if let url = URL(string: "http://localhost:\(port)") { NSWorkspace.shared.open(url) }
                                } label: {
                                    Chip(text: ":\(port)", color: .projC)
                                }
                                .buttonStyle(.plain)
                                .help("http://localhost:\(port) aç")
                            }
                            if project.idle { Badge(text: "boşta", color: .orange) }
                        }
                        Text("\(project.displayPath) · \(project.processes.count) süreç · \(Fmt.ago(project.started)) başladı")
                            .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    MiniStat(label: "CPU", value: Fmt.appCPU(project.cpu)).frame(width: 60, alignment: .leading)
                    MiniStat(label: "Güç", value: Fmt.watts(project.power)).frame(width: 70, alignment: .leading)
                    MiniStat(label: "Bellek", value: Fmt.mem(project.mem)).frame(width: 76, alignment: .leading)
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: project.id)])
                    } label: {
                        Image(systemName: "folder")
                    }
                    .help("Finder'da göster")
                    Button("Durdur") {
                        stopProcesses(project.processes.map(\.id), title: "\(project.name) durdurulsun mu?", store: store)
                    }
                }
                .padding(12)
                .contentShape(Rectangle())
                .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { expanded.toggle() } }
                if expanded {
                    Divider()
                    VStack(spacing: 5) {
                        ForEach(project.processes) { process in
                            HStack(spacing: 8) {
                                Text(process.name).font(.system(size: 12, design: .monospaced)).lineLimit(1)
                                Text("pid \(process.id)").font(.system(size: 10.5)).foregroundStyle(.tertiary)
                                ForEach(process.ports, id: \.self) { Chip(text: ":\($0)", color: .projC) }
                                Spacer()
                                Text(Fmt.appCPU(process.cpu)).frame(width: 60, alignment: .trailing)
                                Text(Fmt.mem(process.mem)).frame(width: 80, alignment: .trailing)
                            }
                            .font(.system(size: 11.5)).monospacedDigit()
                        }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 10)
                }
            }
        }
    }
}
