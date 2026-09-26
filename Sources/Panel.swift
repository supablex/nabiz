import ServiceManagement
import SwiftUI

// MARK: - Menü çubuğu paneli

struct PanelActions {
    let openMain: (Tab) -> Void
    let openSettings: () -> Void
    let quit: () -> Void
    let onHeight: (CGFloat) -> Void
}

private struct HeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct PanelView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var ui: UIState
    let actions: PanelActions

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            tabs
            if store.snap.ready {
                content
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 140)
            }
            Divider()
            footer
        }
        .padding(12)
        .frame(width: 340)
        .fixedSize(horizontal: false, vertical: true)
        .background(GeometryReader { Color.clear.preference(key: HeightKey.self, value: $0.size.height) })
        .onPreferenceChange(HeightKey.self) { height in actions.onHeight(height) }
    }

    private var tabs: some View {
        HStack(spacing: 3) {
            ForEach(Tab.allCases) { tab in
                let selected = ui.panelTab == tab
                Button {
                    ui.panelTab = tab
                } label: {
                    Image(systemName: tab.symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 35, height: 26)
                        .foregroundStyle(selected ? Color.white : Color.secondary)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(selected ? AnyShapeStyle(tab.color.gradient) : AnyShapeStyle(Color.primary.opacity(0.05))))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(tab.title)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 14) {
            Button {
                actions.openMain(ui.panelTab)
            } label: {
                Label("Nabız'ı Aç", systemImage: "macwindow")
            }
            Spacer()
            Button(action: actions.openSettings) {
                Image(systemName: "gearshape")
            }
            .help("Ayarlar")
            Button(action: actions.quit) {
                Label("Çık", systemImage: "power")
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.secondary)
    }

    @ViewBuilder private var content: some View {
        let snap = store.snap
        switch ui.panelTab {
        case .overview:
            PanelOverview()
        case .cpu:
            PanelDetail(tab: .cpu, value: String(Int(snap.cpu.total.rounded())), unit: "%", sub: "yük \(Fmt.num(snap.cpu.load.0, 2))",
                        points: store.series(300) { $0.cpu }, maxY: 100,
                        rows: [("Kullanıcı", Fmt.percent(snap.cpu.user), .cpuC), ("Sistem", Fmt.percent(snap.cpu.system), .memC),
                               ("Boşta", Fmt.percent(snap.cpu.idle), .gray), ("Sıcaklık", Fmt.temp(snap.temps.cpu), .upC)],
                        top: top(\.cpu, text: Fmt.appCPU)) {
                CoreBars(values: snap.cpu.perCore, height: 34)
            }
        case .memory:
            let memory = snap.memory
            let total = Double(memory.total)
            let parts = Fmt.sizeParts(Double(memory.used), binary: true)
            PanelDetail(tab: .memory, value: parts.0, unit: parts.1, sub: "/ " + Fmt.mem(memory.total),
                        badge: (memory.pressure.title, pressureColor(memory.pressure)),
                        points: store.series(300) { $0.memUsed }, maxY: total,
                        rows: [("Uygulama", Fmt.mem(memory.app), .memC), ("Kablolu", Fmt.mem(memory.wired), .diskC),
                               ("Sıkıştırılmış", Fmt.mem(memory.compressed), .gpuC), ("Önbellek", Fmt.mem(memory.cached), .cpuC),
                               ("Takas", Fmt.mem(memory.swapUsed), .upC)],
                        top: top(\.memD) { Fmt.size($0, binary: true) }) {
                StackedBar(parts: [(Double(memory.app) / total, .memC), (Double(memory.wired) / total, .diskC),
                                   (Double(memory.compressed) / total, .gpuC), (Double(memory.cached) / total, .cpuC)])
            }
        case .disk:
            let disk = snap.disk
            let parts = Fmt.sizeParts(Double(disk.free))
            PanelDetail(tab: .disk, value: parts.0, unit: parts.1, sub: "boş / " + Fmt.size(Double(disk.total)),
                        points: store.series(300) { $0.diskR + $0.diskW },
                        rows: [("Okuma", Fmt.rate(disk.readRate), .downC), ("Yazma", Fmt.rate(disk.writeRate), .upC),
                               ("SSD sıcaklığı", Fmt.temp(snap.temps.ssd), .diskC)],
                        top: top(\.disk, text: Fmt.rate)) {
                UsageBar(fraction: Double(disk.used) / Double(max(disk.total, 1)), color: .diskC, height: 7)
            }
        case .network:
            let net = snap.net
            let parts = Fmt.rateParts(net.inRate)
            PanelDetail(tab: .network, value: "↓ " + parts.0, unit: parts.1, sub: "↑ " + Fmt.rate(net.outRate),
                        points: store.series(300) { $0.netIn },
                        rows: [("İndirilen (açılıştan)", Fmt.size(Double(net.inTotal)), .downC),
                               ("Yüklenen (açılıştan)", Fmt.size(Double(net.outTotal)), .upC),
                               ("Yerel IP", net.address.isEmpty ? "—" : net.address, .netC)],
                        top: top(\.net, text: Fmt.rate))
        case .gpu:
            let gpu = snap.gpu
            PanelDetail(tab: .gpu, value: String(Int(gpu.util.rounded())), unit: "%", sub: gpu.model,
                        points: store.series(300) { $0.gpu }, maxY: 100,
                        rows: [("GPU belleği", Fmt.mem(gpu.memoryInUse), .gpuC), ("Render", Fmt.percent(gpu.renderer), .memC),
                               ("Tiler", Fmt.percent(gpu.tiler), .cpuC)],
                        top: top(\.gpu) { Fmt.num($0, 1) + " %" })
        case .battery:
            if let battery = snap.battery {
                PanelDetail(tab: .battery, value: String(Int(battery.percent)), unit: "%", sub: battery.statusText,
                            points: store.series(3600) { $0.battery }, maxY: 100,
                            rows: [("Güç", Fmt.watts(snap.power), .batC),
                                   (battery.charging ? "Dolmasına" : "Kalan süre", battery.minutesLeft.map { Fmt.duration(TimeInterval($0 * 60)) } ?? "—", .cpuC),
                                   ("Sağlık", Fmt.percent(battery.health), .memC), ("Döngü", "\(battery.cycles)", .diskC)],
                            top: top(\.power, text: Fmt.watts))
            } else {
                PanelDetail(tab: .battery, value: Fmt.watts(snap.power), unit: "", sub: "uygulamalar",
                            points: store.series(300) { $0.power }, rows: [], top: top(\.power, text: Fmt.watts))
            }
        case .projects:
            PanelProjects()
        }
    }

    private func top(_ key: KeyPath<AppGroup, Double>, text: @escaping (Double) -> String) -> [(AppGroup, Double, String)] {
        let sorted = store.snap.apps.sorted { $0[keyPath: key] > $1[keyPath: key] }.prefix(5).filter { $0[keyPath: key] > 0 }
        let peak = max(sorted.first?[keyPath: key] ?? 1, 0.0001)
        return sorted.map { ($0, $0[keyPath: key] / peak, text($0[keyPath: key])) }
    }
}

struct PanelDetail<Extra: View>: View {
    let tab: Tab
    let value: String
    let unit: String
    var sub: String?
    var badge: (String, Color)?
    let points: [ChartPoint]
    var maxY: Double?
    let rows: [(String, String, Color)]
    let top: [(AppGroup, Double, String)]
    @ViewBuilder var extra: Extra

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(tab.title.uppercased(with: Locale(identifier: "tr_TR")))
                    .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                if let badge { Badge(text: badge.0, color: badge.1) }
            }
            BigValue(value: value, unit: unit, sub: sub, size: 28)
            Sparkline(points: points, color: tab.color, maxY: maxY, height: 42)
            extra
            VStack(spacing: 4) {
                ForEach(rows.indices, id: \.self) { LegendRow(color: rows[$0].2, label: rows[$0].0, value: rows[$0].1) }
            }
            if !top.isEmpty {
                Text("En çok kullananlar").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).padding(.top, 2)
                VStack(spacing: 6) {
                    ForEach(top.indices, id: \.self) { index in
                        let entry = top[index]
                        TopRow(icon: entry.0.icon, isSystem: entry.0.isSystem, name: entry.0.name, fraction: entry.1,
                               text: entry.2, color: tab.color)
                    }
                }
            }
        }
    }
}

extension PanelDetail where Extra == EmptyView {
    init(tab: Tab, value: String, unit: String, sub: String? = nil, badge: (String, Color)? = nil, points: [ChartPoint],
         maxY: Double? = nil, rows: [(String, String, Color)], top: [(AppGroup, Double, String)]) {
        self.init(tab: tab, value: value, unit: unit, sub: sub, badge: badge, points: points, maxY: maxY, rows: rows, top: top) {
            EmptyView()
        }
    }
}

struct PanelOverview: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var ui: UIState

    var body: some View {
        let snap = store.snap
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("GENEL BAKIŞ").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                Text(Fmt.duration(snap.uptime) + " açık").font(.system(size: 10)).foregroundStyle(.secondary)
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                tile(.cpu, String(Int(snap.cpu.total.rounded())), "%", sub: Fmt.temp(snap.temps.cpu),
                     points: store.series(300) { $0.cpu }, maxY: 100)
                let memory = Fmt.sizeParts(Double(snap.memory.used), binary: true)
                tile(.memory, memory.0, memory.1, sub: "/ " + Fmt.mem(snap.memory.total),
                     points: store.series(300) { $0.memUsed }, maxY: Double(snap.memory.total))
                let down = Fmt.rateParts(snap.net.inRate)
                tile(.network, down.0, down.1, sub: "↑ " + Fmt.shortRate(snap.net.outRate), points: store.series(300) { $0.netIn })
                let free = Fmt.sizeParts(Double(snap.disk.free))
                tile(.disk, free.0, free.1, sub: "boş", points: store.series(300) { $0.diskR + $0.diskW })
                tile(.gpu, String(Int(snap.gpu.util.rounded())), "%", sub: Fmt.mem(snap.gpu.memoryInUse),
                     points: store.series(300) { $0.gpu }, maxY: 100)
                if let battery = snap.battery {
                    tile(.battery, String(Int(battery.percent)), "%", sub: battery.statusText,
                         points: store.series(3600) { $0.battery }, maxY: 100)
                } else {
                    tile(.battery, Fmt.watts(snap.power), "", sub: "güç", points: store.series(300) { $0.power })
                }
            }
            Text("Şu an en yoğun").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).padding(.top, 2)
            let busiest = snap.apps.sorted { $0.cpu > $1.cpu }.prefix(3)
            let peak = max(busiest.first?.cpu ?? 1, 1)
            VStack(spacing: 6) {
                ForEach(Array(busiest)) { app in
                    TopRow(icon: app.icon, isSystem: app.isSystem, name: app.name, fraction: app.cpu / peak,
                           text: Fmt.appCPU(app.cpu), color: .cpuC)
                }
            }
            if let insight = store.insights.first(where: \.active) {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                    Text(insight.title).font(.system(size: 11)).lineLimit(1)
                }
                .padding(.top, 2)
            }
        }
    }

    private func tile(_ tab: Tab, _ value: String, _ unit: String, sub: String, points: [ChartPoint], maxY: Double? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: tab.symbol).font(.system(size: 9, weight: .bold)).foregroundStyle(tab.color)
                Text(tab.title).font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value).font(.system(size: 19, weight: .bold, design: .rounded)).monospacedDigit()
                Text(unit).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                Spacer(minLength: 2)
                Text(sub).font(.system(size: 9.5)).foregroundStyle(.secondary).lineLimit(1)
            }
            Sparkline(points: points, color: tab.color, maxY: maxY, height: 20)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.05)))
        .contentShape(Rectangle())
        .onTapGesture { ui.panelTab = tab }
    }
}

struct PanelProjects: View {
    @EnvironmentObject var store: Store

    var body: some View {
        let projects = store.snap.projects
        let idle = projects.filter(\.idle)
        VStack(alignment: .leading, spacing: 9) {
            Text("PROJELER").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(projects.count)").font(.system(size: 28, weight: .bold, design: .rounded))
                Text("proje çalışıyor").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                Text(Fmt.mem(projects.reduce(0) { $0 + $1.mem })).font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
            }
            if !idle.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "moon.zzz.fill").foregroundStyle(Color.projC)
                    Text("\(idle.count) sunucu boşta").font(.system(size: 11.5))
                    Spacer()
                    Button("Durdur") {
                        stopProcesses(idle.flatMap { $0.processes.map(\.id) }, title: "\(idle.count) boştaki sunucu durdurulsun mu?", store: store)
                    }
                    .controlSize(.small)
                }
                .padding(7)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color.projC.opacity(0.12)))
            }
            if projects.isEmpty {
                Text("Terminalden başlatılan geliştirme sunucuları burada görünür.")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            VStack(spacing: 7) {
                ForEach(projects.prefix(8)) { project in
                    HStack(spacing: 7) {
                        Image(systemName: "folder.fill").foregroundStyle(Color.projC).font(.system(size: 12))
                        Text(project.name).font(.system(size: 12)).lineLimit(1)
                        if let port = project.ports.first {
                            Button {
                                if let url = URL(string: "http://localhost:\(port)") { NSWorkspace.shared.open(url) }
                            } label: {
                                Chip(text: ":\(port)", color: .projC)
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer()
                        Text(Fmt.mem(project.mem)).font(.system(size: 11.5)).monospacedDigit()
                    }
                }
            }
            if projects.count > 8 {
                Text("ve \(projects.count - 8) proje daha").font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Ayarlar

struct SettingsView: View {
    @AppStorage("appearance") private var appearance = 0
    @AppStorage("showInDock") private var showInDock = false
    @AppStorage("tempF") private var tempF = false
    @AppStorage("bits") private var bits = false
    @AppStorage("cpuWhole") private var cpuWhole = false
    @AppStorage("mb.cpu") private var mbCPU = true
    @AppStorage("mb.memory") private var mbMemory = false
    @AppStorage("mb.gpu") private var mbGPU = false
    @AppStorage("mb.network") private var mbNetwork = false
    @AppStorage("mb.temperature") private var mbTemperature = false
    @AppStorage("mb.battery") private var mbBattery = false
    @State private var page = 0
    @State private var login = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                pageButton(0, "Genel", "gearshape")
                pageButton(1, "Menü Çubuğu", "menubar.rectangle")
                pageButton(2, "Hakkında", "info.circle")
            }
            .padding(.vertical, 10)
            Divider()
            Group {
                switch page {
                case 0: general
                case 1: menuBar
                default: about
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func pageButton(_ index: Int, _ title: String, _ symbol: String) -> some View {
        Button {
            page = index
        } label: {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: 17))
                Text(title).font(.system(size: 11))
            }
            .frame(width: 92, height: 46)
            .foregroundStyle(page == index ? Color.accentColor : Color.secondary)
            .background(RoundedRectangle(cornerRadius: 8).fill(page == index ? Color.primary.opacity(0.08) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func row<Control: View>(_ title: String, _ detail: String, @ViewBuilder control: () -> Control) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.system(size: 13, weight: .medium))
                Spacer()
                control()
            }
            Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var general: some View {
        VStack(alignment: .leading, spacing: 16) {
            row("Görünüm", "Otomatik, macOS'un açık/koyu ayarını izler.") {
                Picker("", selection: $appearance) {
                    Text("Otomatik").tag(0)
                    Text("Açık").tag(1)
                    Text("Koyu").tag(2)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 220)
            }
            row("Dock'ta göster", "Etkinlik İzleyicisi gibi Dock'ta durur. Kapalıyken yalnızca menü çubuğunda (⌥5) yaşar.") {
                Toggle("", isOn: $showInDock).toggleStyle(.switch).labelsHidden()
            }
            row("Girişte aç", loginError ?? "Mac açıldığında Nabız menü çubuğunda başlar; geçmiş ve öneriler hemen birikmeye başlar.") {
                Toggle("", isOn: $login).toggleStyle(.switch).labelsHidden()
                    .onChange(of: login) { _, on in
                        do {
                            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                            loginError = nil
                        } catch {
                            loginError = "Ayarlanamadı: \(error.localizedDescription)"
                            login = SMAppService.mainApp.status == .enabled
                        }
                    }
            }
            row("Sıcaklık", "CPU, SSD ve pil sıcaklıkları bu birimde gösterilir.") {
                Picker("", selection: $tempF) {
                    Text("°C").tag(false)
                    Text("°F").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 120)
            }
            row("Ağ hızı", "Bayt: indirme dosya boyutlarıyla uyumlu (MB/sn). Bit: internet paketleriyle uyumlu (Mbit/sn).") {
                Picker("", selection: $bits) {
                    Text("Bayt (MB/sn)").tag(false)
                    Text("Bit (Mbit/sn)").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 220)
            }
            row("Uygulama başına CPU", "Tek çekirdek: tam dolu bir çekirdek %100 (Etkinlik İzleyicisi gibi). Tüm Mac: \(ProcessInfo.processInfo.activeProcessorCount) çekirdeğin tamamı %100.") {
                Picker("", selection: $cpuWhole) {
                    Text("Tek çekirdek").tag(false)
                    Text("Tüm Mac").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 200)
            }
        }
    }

    private var menuBar: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Menü çubuğunda gösterilecek değerler").font(.system(size: 13, weight: .semibold))
            Text("Hiçbiri seçili değilse yalnızca Nabız simgesi görünür. Menü çubuğun kalabalıksa simge çentiğin arkasında kalabilir; paneli her zaman ⌥5 ile açabilirsin.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 8) {
                Toggle("CPU kullanımı", isOn: $mbCPU)
                Toggle("Bellek kullanımı", isOn: $mbMemory)
                Toggle("GPU kullanımı", isOn: $mbGPU)
                Toggle("Ağ hızı (↓ ↑)", isOn: $mbNetwork)
                Toggle("CPU sıcaklığı", isOn: $mbTemperature)
                Toggle("Pil", isOn: $mbBattery)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
        }
    }

    private var about: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 72, height: 72)
            VStack(alignment: .leading, spacing: 6) {
                Text("Nabız").font(.system(size: 20, weight: .bold))
                Text("Sürüm \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Text("Mac'inin nabzı: CPU, bellek, GPU, disk, ağ, pil ve çalışan geliştirme projeleri tek yerde. Tüm ölçümler yerel olarak yapılır; hiçbir veri dışarı gönderilmez.")
                    .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                Text("Kısayol: ⌥5 menü panelini açar/kapatır.").font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }
}
