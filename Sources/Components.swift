import Charts
import SwiftUI

// MARK: - Tema

extension Color {
    static let cpuC = Color(red: 0.30, green: 0.58, blue: 1.0)
    static let memC = Color(red: 0.63, green: 0.47, blue: 1.0)
    static let gpuC = Color(red: 1.0, green: 0.36, blue: 0.56)
    static let diskC = Color(red: 1.0, green: 0.74, blue: 0.22)
    static let netC = Color(red: 0.20, green: 0.78, blue: 0.62)
    static let batC = Color(red: 0.30, green: 0.84, blue: 0.42)
    static let projC = Color(red: 0.98, green: 0.47, blue: 0.22)
    static let upC = Color(red: 1.0, green: 0.42, blue: 0.38)
    static let downC = Color(red: 0.30, green: 0.62, blue: 1.0)
    static let palette: [Color] = [.cpuC, .memC, .gpuC, .diskC, .netC, .batC]
}

extension Tab {
    var color: Color {
        switch self {
        case .overview, .cpu: .cpuC
        case .memory: .memC
        case .disk: .diskC
        case .network: .netC
        case .gpu: .gpuC
        case .battery: .batC
        case .projects: .projC
        }
    }
}

func pressureColor(_ pressure: Pressure) -> Color {
    switch pressure {
    case .normal: .green
    case .warning: .orange
    case .critical: .red
    }
}

func sysctlInt(_ name: String) -> Int {
    var value: Int32 = 0
    var size = MemoryLayout<Int32>.size
    return sysctlbyname(name, &value, &size, nil, 0) == 0 ? Int(value) : 0
}

let performanceCores = sysctlInt("hw.perflevel0.logicalcpu")
let efficiencyCores = sysctlInt("hw.perflevel1.logicalcpu")

func machineSummary(_ snap: Snapshot) -> String {
    var parts = [snap.gpu.model]
    let cores = ProcessInfo.processInfo.activeProcessorCount
    parts.append(performanceCores > 0 && efficiencyCores > 0 ? "\(cores) çekirdek (\(performanceCores)P + \(efficiencyCores)E)" : "\(cores) çekirdek")
    parts.append(Fmt.mem(snap.memory.total))
    parts.append(Fmt.duration(snap.uptime) + " açık")
    return parts.joined(separator: " · ")
}

// MARK: - Temel parçalar

struct Card<Content: View>: View {
    var padding: CGFloat = 14
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.primary.opacity(0.045)))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
    }
}

struct CardTitle: View {
    let title: String
    let symbol: String
    let color: Color

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 17, height: 17)
                .background(RoundedRectangle(cornerRadius: 4.5, style: .continuous).fill(color.gradient))
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
        }
    }
}

struct Badge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .foregroundStyle(color)
            .background(Capsule().fill(color.opacity(0.16)))
    }
}

struct BigValue: View {
    let value: String
    let unit: String
    var sub: String?
    var size: CGFloat = 30

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(value).font(.system(size: size, weight: .bold, design: .rounded)).monospacedDigit()
            Text(unit).font(.system(size: size * 0.42, weight: .semibold)).foregroundStyle(.secondary)
            if let sub {
                Text(sub).font(.system(size: 11)).foregroundStyle(.secondary).padding(.leading, 6).lineLimit(1)
            }
        }
    }
}

struct MiniStat: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
            Text(value).font(.system(size: 11.5, weight: .medium)).monospacedDigit().lineLimit(1)
        }
    }
}

struct UsageBar: View {
    let fraction: Double
    let color: Color
    var height: CGFloat = 5

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                Capsule().fill(color.gradient).frame(width: geometry.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: height)
    }
}

struct StackedBar: View {
    let parts: [(Double, Color)]
    var height: CGFloat = 8

    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 1.5) {
                ForEach(parts.indices, id: \.self) { index in
                    Rectangle().fill(parts[index].1).frame(width: max(0, geometry.size.width * min(parts[index].0, 1) - 1.5))
                }
                Spacer(minLength: 0)
            }
            .background(Color.primary.opacity(0.08))
            .clipShape(Capsule())
        }
        .frame(height: height)
    }
}

struct LegendRow: View {
    let color: Color
    let label: String
    let value: String

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text(value).monospacedDigit()
        }
        .font(.system(size: 11.5))
    }
}

struct AppIconView: View {
    let icon: NSImage?
    let isSystem: Bool
    var size: CGFloat = 16

    var body: some View {
        Group {
            if let icon {
                Image(nsImage: icon).resizable().interpolation(.high)
            } else {
                Image(systemName: isSystem ? "applelogo" : "terminal.fill")
                    .resizable().scaledToFit().padding(size * 0.12)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
    }
}

struct Chip: View {
    let text: String
    var color: Color = .secondary

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .medium, design: .monospaced))
            .padding(.horizontal, 6).padding(.vertical, 1.5)
            .foregroundStyle(color)
            .background(RoundedRectangle(cornerRadius: 4).fill(color.opacity(0.14)))
    }
}

struct SectionTitle<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack {
            Text(title).font(.system(size: 15, weight: .semibold))
            Spacer()
            trailing
        }
    }
}

extension SectionTitle where Trailing == EmptyView {
    init(_ title: String) {
        self.title = title
        trailing = EmptyView()
    }
}

// MARK: - Grafikler

struct Sparkline: View {
    let points: [ChartPoint]
    let color: Color
    var maxY: Double?
    var height: CGFloat = 34

    var body: some View {
        let top = maxY ?? max((points.map(\.value).max() ?? 0) * 1.15, 0.0001)
        Chart(points) { point in
            AreaMark(x: .value("Zaman", point.date), y: .value("Değer", point.value))
                .foregroundStyle(LinearGradient(colors: [color.opacity(0.35), color.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                .interpolationMethod(.monotone)
            LineMark(x: .value("Zaman", point.date), y: .value("Değer", point.value))
                .foregroundStyle(color)
                .lineStyle(StrokeStyle(lineWidth: 1.4))
                .interpolationMethod(.monotone)
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartYScale(domain: 0 ... top)
        .chartLegend(.hidden)
        .frame(height: height)
    }
}

struct ChartSeries: Identifiable {
    let name: String
    let color: Color
    let points: [ChartPoint]
    var id: String { name }
}

struct TimeChart: View {
    let series: [ChartSeries]
    let format: (Double) -> String
    var maxY: Double?

    var body: some View {
        let peak = series.flatMap(\.points).map(\.value).max() ?? 0
        let top = maxY ?? max(peak * 1.15, 0.0001)
        Chart {
            ForEach(series) { line in
                ForEach(line.points) { point in
                    LineMark(x: .value("Zaman", point.date), y: .value("Değer", point.value), series: .value("Seri", line.name))
                        .foregroundStyle(line.color)
                        .lineStyle(StrokeStyle(lineWidth: 1.6))
                        .interpolationMethod(.monotone)
                }
            }
            if series.count == 1, let line = series.first {
                ForEach(line.points) { point in
                    AreaMark(x: .value("Zaman", point.date), y: .value("Değer", point.value))
                        .foregroundStyle(LinearGradient(colors: [line.color.opacity(0.32), line.color.opacity(0.02)],
                                                        startPoint: .top, endPoint: .bottom))
                        .interpolationMethod(.monotone)
                }
            }
        }
        .chartYScale(domain: 0 ... top)
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                AxisValueLabel {
                    if let number = value.as(Double.self) { Text(format(number)).font(.system(size: 9)) }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                AxisValueLabel(format: .dateTime.hour().minute(), centered: false).font(.system(size: 9))
            }
        }
    }
}

struct SeriesLegend: View {
    let items: [(String, Color, String)]

    var body: some View {
        HStack(spacing: 12) {
            ForEach(items.indices, id: \.self) { index in
                HStack(spacing: 5) {
                    Circle().fill(items[index].1).frame(width: 7, height: 7)
                    Text(items[index].0).foregroundStyle(.secondary)
                    Text(items[index].2).monospacedDigit()
                }
            }
        }
        .font(.system(size: 11))
    }
}

struct Slice: Identifiable {
    let id: String
    let name: String
    let value: Double
    let color: Color
    let text: String
}

struct Donut: View {
    let slices: [Slice]
    let center: String
    let caption: String
    var size: CGFloat = 96

    var body: some View {
        ZStack {
            Chart(slices) { slice in
                SectorMark(angle: .value("Değer", max(slice.value, 0.0001)), innerRadius: .ratio(0.7), angularInset: 1.2)
                    .foregroundStyle(slice.color)
                    .cornerRadius(2)
            }
            .chartLegend(.hidden)
            VStack(spacing: 0) {
                Text(center).font(.system(size: 15, weight: .bold, design: .rounded)).monospacedDigit()
                Text(caption).font(.system(size: 9)).foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
    }
}

struct DonutCard: View {
    let title: String
    let symbol: String
    let color: Color
    let slices: [Slice]
    let center: String
    let caption: String

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                CardTitle(title: title, symbol: symbol, color: color)
                HStack(spacing: 14) {
                    Donut(slices: slices, center: center, caption: caption)
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(slices.prefix(6)) { slice in
                            LegendRow(color: slice.color, label: slice.name, value: slice.text)
                                .lineLimit(1)
                        }
                    }
                }
            }
        }
    }
}

/// İlk n uygulama + "Diğer".
func appSlices(_ apps: [AppGroup], total: Double? = nil, count: Int = 5, value: (AppGroup) -> Double,
               text: @escaping (Double) -> String, rest: String = "Diğer") -> [Slice] {
    let sorted = apps.sorted { value($0) > value($1) }
    var slices = sorted.prefix(count).enumerated().map { index, app in
        Slice(id: app.id, name: app.name, value: value(app), color: Color.palette[index % Color.palette.count], text: text(value(app)))
    }
    let shown = slices.reduce(0) { $0 + $1.value }
    let other = (total ?? sorted.reduce(0) { $0 + value($1) }) - shown
    if other > 0 { slices.append(Slice(id: "_other", name: rest, value: other, color: .gray.opacity(0.55), text: text(other))) }
    return slices
}

// MARK: - Küçük kartlar

struct StatCard: View {
    let title: String
    let value: String
    var sub: String?
    var color: Color = .primary

    var body: some View {
        Card(padding: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                Text(value).font(.system(size: 19, weight: .semibold, design: .rounded)).foregroundStyle(color)
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                if let sub { Text(sub).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1) }
            }
            .frame(maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

struct TopRow: View {
    let icon: NSImage?
    let isSystem: Bool
    let name: String
    let fraction: Double
    let text: String
    let color: Color

    var body: some View {
        HStack(spacing: 8) {
            AppIconView(icon: icon, isSystem: isSystem, size: 16)
            Text(name).font(.system(size: 12)).lineLimit(1)
            Spacer(minLength: 6)
            UsageBar(fraction: fraction, color: color, height: 4).frame(width: 60)
            Text(text).font(.system(size: 11.5)).monospacedDigit().frame(minWidth: 58, alignment: .trailing)
        }
    }
}

struct CoreBars: View {
    let values: [Double]
    var height: CGFloat = 90

    var body: some View {
        HStack(alignment: .bottom, spacing: 5) {
            ForEach(values.indices, id: \.self) { index in
                VStack(spacing: 3) {
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 3).fill(Color.primary.opacity(0.08))
                        RoundedRectangle(cornerRadius: 3).fill(Color.cpuC.gradient)
                            .frame(height: height * min(max(values[index], 0), 100) / 100)
                    }
                    .frame(height: height)
                    Text("\(index + 1)").font(.system(size: 9)).foregroundStyle(.secondary)
                }
            }
        }
    }
}
