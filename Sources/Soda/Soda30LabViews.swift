import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

// Soda 3.0 lab surfaces: Visualizer Studio, DNA, Memories,
// Music Intelligence, Audio Lab, Smart Library and backup.
// The visualizer reads real PCM from the EQ tap feed; statistics
// come from the on-device play records and say so when a record
// does not exist yet.

enum SodaVisualizerEffect: String, CaseIterable, Identifiable {
    case spectrum, waveform, particles, aurora, orbit, minimal
    var id: String { rawValue }
    var title: String {
        switch self {
        case .spectrum: return "频谱"
        case .waveform: return "波形"
        case .particles: return "粒子"
        case .aurora: return "极光"
        case .orbit: return "轨道"
        case .minimal: return "极简"
        }
    }
    var icon: String {
        switch self {
        case .spectrum: return "chart.bar.fill"
        case .waveform: return "waveform"
        case .particles: return "sparkles"
        case .aurora: return "rainbow"
        case .orbit: return "circle.dotted"
        case .minimal: return "circle.fill"
        }
    }
}

struct SodaVisualizerView: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var effect: SodaVisualizerEffect = .spectrum
    @State private var levels: [Double] = [Double](repeating: 0, count: 28)
    @State private var wave: [Double] = [Double](repeating: 0, count: 64)
    @State private var level: Double = 0
    @State private var lastCounter: UInt64 = 0
    @State private var staleFrames = 0
    @State private var phase: Double = 0

    var body: some View {
        ZStack {
            LinearGradient(colors: [ThemeStore.shared.palette.playerTop,
                                    ThemeStore.shared.palette.playerBottom],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            VStack(spacing: SodaSpacing.lg) {
                topBar
                canvas
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                songInfo
                effectPicker
                transport
            }
            .padding(.horizontal, SodaLayout.inset)
            .padding(.vertical, SodaSpacing.lg)
        }
        .statusBarHidden(false)
    }

    private var topBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("律动工坊").font(.title3.bold()).foregroundStyle(.white)
                Text(player.isPlaying ? "跟着正在播放的声音律动" : "暂停时律动会停下来")
                    .font(.caption).foregroundStyle(.white.opacity(0.7))
            }
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(.white.opacity(0.14), in: Circle())
            }
            .accessibilityLabel("关闭律动工坊")
        }
    }

    private var canvas: some View {
        TimelineView(.animation(minimumInterval: reduceMotion ? 0.12 : 1.0 / 30.0)) { context in
            Canvas { graphics, size in
                draw(graphics: graphics, size: size)
            }
            .onChange(of: context.date) { _ in tick() }
        }
        .accessibilityLabel("声音律动画面")
    }

    private var songInfo: some View {
        VStack(spacing: 2) {
            Text(player.current?.name ?? "还没有在播放的歌")
                .font(.headline).foregroundStyle(.white).lineLimit(1)
            Text(player.current?.artist ?? "先播一首歌再回来")
                .font(.subheadline).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    private var effectPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: SodaSpacing.sm) {
                ForEach(SodaVisualizerEffect.allCases) { item in
                    Button { effect = item } label: {
                        HStack(spacing: 6) {
                            Image(systemName: item.icon).font(.caption.weight(.semibold))
                            Text(item.title).font(.subheadline.weight(.medium))
                        }
                        .foregroundStyle(effect == item ? sodaOnAccent : .white)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 40)
                        .background(effect == item
                                    ? AnyShapeStyle(sodaGradient)
                                    : AnyShapeStyle(Color.white.opacity(0.14)),
                                    in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(effect == item ? [.isSelected] : [])
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var transport: some View {
        HStack(spacing: 36) {
            Button { player.previous() } label: {
                Image(systemName: "backward.fill").font(.title2)
            }
            .accessibilityLabel("上一首")
            Button { player.toggle() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 34, weight: .semibold))
                    .frame(width: 72, height: 72)
                    .background(sodaGradient, in: Circle())
                    .foregroundStyle(sodaOnAccent)
            }
            .accessibilityLabel(player.isPlaying ? "暂停" : "播放")
            Button { player.next() } label: {
                Image(systemName: "forward.fill").font(.title2)
            }
            .accessibilityLabel("下一首")
        }
        .foregroundStyle(.white)
        .disabled(player.current == nil)
    }

    /// Pull the latest real samples and smooth toward them. When
    /// paused or the tap stops delivering, targets are zero and
    /// the picture settles instead of pretending to move.
    private func tick() {
        let snapshot = SodaVisualizerFeed.shared.snapshot()
        let live = player.isPlaying && snapshot.counter != lastCounter
        if snapshot.counter == lastCounter {
            staleFrames += 1
        } else {
            staleFrames = 0
            lastCounter = snapshot.counter
        }
        let targetLevels: [Double]
        let targetWave: [Double]
        let targetLevel: Double
        if live || (player.isPlaying && staleFrames < 3) {
            targetLevels = SodaVisualizerMath.bands(
                samples: snapshot.samples, sampleRate: snapshot.sampleRate)
            targetWave = SodaVisualizerMath.waveformBuckets(samples: snapshot.samples)
            targetLevel = SodaVisualizerMath.rms(samples: snapshot.samples)
        } else {
            targetLevels = [Double](repeating: 0, count: levels.count)
            targetWave = [Double](repeating: 0, count: wave.count)
            targetLevel = 0
        }
        let release = reduceMotion ? 0.3 : 0.12
        levels = SodaVisualizerMath.smoothed(previous: levels, target: targetLevels,
                                             release: release)
        wave = SodaVisualizerMath.smoothed(previous: wave, target: targetWave,
                                           release: release)
        level = level + (targetLevel - level) * (targetLevel > level ? 0.5 : release)
        if player.isPlaying && !reduceMotion {
            phase += 0.02 + level * 0.05
        }
    }

    private func draw(graphics: GraphicsContext, size: CGSize) {
        switch effect {
        case .spectrum: drawSpectrum(graphics, size)
        case .waveform: drawWaveform(graphics, size)
        case .particles: drawParticles(graphics, size)
        case .aurora: drawAurora(graphics, size)
        case .orbit: drawOrbit(graphics, size)
        case .minimal: drawMinimal(graphics, size)
        }
    }

    private func drawSpectrum(_ graphics: GraphicsContext, _ size: CGSize) {
        guard !levels.isEmpty else { return }
        let gap: CGFloat = 4
        let barWidth = (size.width - gap * CGFloat(levels.count - 1)) / CGFloat(levels.count)
        for (index, value) in levels.enumerated() {
            let height = max(4, CGFloat(value) * size.height * 0.92)
            let rect = CGRect(x: CGFloat(index) * (barWidth + gap),
                              y: size.height - height,
                              width: barWidth, height: height)
            let shade = Double(index) / Double(max(levels.count - 1, 1))
            let color = shade < 0.5 ? sodaLight : (shade < 0.8 ? sodaColor : sodaDeep)
            graphics.fill(Path(roundedRect: rect, cornerRadius: barWidth / 2),
                          with: .color(color.opacity(0.55 + value * 0.45)))
        }
    }

    private func drawWaveform(_ graphics: GraphicsContext, _ size: CGSize) {
        guard wave.count > 1 else { return }
        var path = Path()
        let midY = size.height / 2
        for (index, value) in wave.enumerated() {
            let x = size.width * CGFloat(index) / CGFloat(wave.count - 1)
            let y = midY - CGFloat(value) * size.height * 0.42
            if index == 0 { path.move(to: CGPoint(x: x, y: y)) }
            else { path.addLine(to: CGPoint(x: x, y: y)) }
        }
        for (index, value) in wave.enumerated().reversed() {
            let x = size.width * CGFloat(index) / CGFloat(wave.count - 1)
            let y = midY + CGFloat(value) * size.height * 0.42
            path.addLine(to: CGPoint(x: x, y: y))
        }
        path.closeSubpath()
        graphics.fill(path, with: .color(sodaColor.opacity(0.35 + level * 0.4)))
        graphics.stroke(path, with: .color(sodaLight.opacity(0.9)), lineWidth: 2)
    }

    private func drawParticles(_ graphics: GraphicsContext, _ size: CGSize) {
        let count = reduceMotion ? 28 : 72
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        for index in 0..<count {
            let band = levels.isEmpty ? 0 : levels[index % levels.count]
            let angle = Double(index) * 2.39996 + phase * (0.4 + band)
            let radius = min(size.width, size.height) * CGFloat(0.08 + band * 0.4)
                * CGFloat(0.55 + 0.45 * sin(Double(index) * 1.7))
            let point = CGPoint(x: center.x + cos(angle) * radius,
                                y: center.y + sin(angle) * radius)
            let dot = CGFloat(2 + band * 9)
            let rect = CGRect(x: point.x - dot / 2, y: point.y - dot / 2,
                              width: dot, height: dot)
            graphics.fill(Path(ellipseIn: rect),
                          with: .color(sodaLight.opacity(0.25 + band * 0.75)))
        }
        let core = CGFloat(26 + level * 70)
        let coreRect = CGRect(x: center.x - core / 2, y: center.y - core / 2,
                              width: core, height: core)
        graphics.fill(Path(ellipseIn: coreRect),
                      with: .color(sodaColor.opacity(0.5 + level * 0.4)))
    }

    private func drawAurora(_ graphics: GraphicsContext, _ size: CGSize) {
        let ribbons = 4
        for ribbon in 0..<ribbons {
            var path = Path()
            let baseY = size.height * CGFloat(0.3 + Double(ribbon) * 0.14)
            let steps = 48
            for step in 0...steps {
                let fraction = Double(step) / Double(steps)
                let bandIndex = min(Int(fraction * Double(max(levels.count, 1))),
                                    max(levels.count - 1, 0))
                let band = levels.isEmpty ? 0 : levels[bandIndex]
                let waveY = sin(fraction * 6.28 + phase * 2 + Double(ribbon) * 1.3)
                    * (10 + band * 70)
                let point = CGPoint(x: size.width * CGFloat(fraction),
                                    y: baseY + CGFloat(waveY))
                if step == 0 { path.move(to: point) }
                else { path.addLine(to: point) }
            }
            let colors = [sodaLight, sodaColor, sodaDeep, sodaLight]
            graphics.stroke(path,
                            with: .color(colors[ribbon].opacity(0.35 + level * 0.5)),
                            style: StrokeStyle(lineWidth: CGFloat(10 + level * 22),
                                               lineCap: .round))
        }
    }

    private func drawOrbit(_ graphics: GraphicsContext, _ size: CGSize) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let maxRadius = min(size.width, size.height) / 2
        for ring in 0..<3 {
            let band = levels.isEmpty ? 0
                : levels[min(ring * 9, levels.count - 1)]
            let radius = maxRadius * CGFloat(0.3 + Double(ring) * 0.24 + band * 0.12)
            let rect = CGRect(x: center.x - radius, y: center.y - radius,
                              width: radius * 2, height: radius * 2)
            graphics.stroke(Path(ellipseIn: rect),
                            with: .color(sodaLight.opacity(0.25 + band * 0.6)),
                            lineWidth: CGFloat(2 + band * 5))
            let satellites = 3 + ring * 2
            for satellite in 0..<satellites {
                let angle = phase * Double(ring + 1) * 0.7
                    + Double(satellite) * 6.28318 / Double(satellites)
                let point = CGPoint(x: center.x + cos(angle) * radius,
                                    y: center.y + sin(angle) * radius)
                let dot = CGFloat(5 + band * 12)
                let dotRect = CGRect(x: point.x - dot / 2, y: point.y - dot / 2,
                                     width: dot, height: dot)
                graphics.fill(Path(ellipseIn: dotRect),
                              with: .color(sodaColor.opacity(0.5 + band * 0.5)))
            }
        }
        let core = CGFloat(30 + level * 60)
        let coreRect = CGRect(x: center.x - core / 2, y: center.y - core / 2,
                              width: core, height: core)
        graphics.fill(Path(ellipseIn: coreRect),
                      with: .color(sodaLight.opacity(0.65 + level * 0.35)))
    }

    private func drawMinimal(_ graphics: GraphicsContext, _ size: CGSize) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let base = min(size.width, size.height) * 0.16
        let radius = base * CGFloat(1 + level * 0.9)
        let rect = CGRect(x: center.x - radius, y: center.y - radius,
                          width: radius * 2, height: radius * 2)
        graphics.fill(Path(ellipseIn: rect),
                      with: .color(sodaColor.opacity(0.55 + level * 0.45)))
        let ringRadius = radius * 1.35
        let ringRect = CGRect(x: center.x - ringRadius, y: center.y - ringRadius,
                              width: ringRadius * 2, height: ringRadius * 2)
        graphics.stroke(Path(ellipseIn: ringRect),
                        with: .color(sodaLight.opacity(0.35 + level * 0.5)),
                        lineWidth: 2)
    }
}

// MARK: - Shared stat rows

struct Soda30BarRow: View {
    let title: String
    let value: Int
    let maxValue: Int
    var unit: String = "次"

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Text(title).font(.body.weight(.semibold)).lineLimit(1)
                Spacer()
                Text("\(value) \(unit)").font(.footnote.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.07))
                    Capsule().fill(sodaGradient)
                        .frame(width: max(10, geo.size.width
                                          * CGFloat(value) / CGFloat(max(maxValue, 1))))
                }
            }
            .frame(height: 8)
        }
    }
}

struct Soda30StatCard: View {
    let title: String
    let value: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(value).font(.title2.bold()).monospacedDigit().lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(SodaSpacing.lg)
        .background(Color.primary.opacity(0.04),
                    in: RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous))
    }
}

// MARK: - DNA

struct SodaDNAView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @State private var shareURL: URL?

    private var dna: SodaDNA {
        return SodaStats.dna(stats: library.stats, playDays: library.playDays,
                             playHours: library.playHours)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SodaSpacing.xxl) {
                SodaPageHeader(eyebrow: "Soda 3.0", title: "音乐基因",
                               subtitle: "从这台手机上的播放记录算出来，不上传。")
                if !dna.hasData {
                    SodaEmptyState(title: "还没有听歌记录", icon: "waveform.path.ecg",
                                   message: "播几首歌，这里就会长出你的音乐基因。")
                } else {
                    statGrid
                    if !dna.topArtists.isEmpty {
                        rankedSection(title: "常听歌手", entries: dna.topArtists)
                    }
                    if !dna.topAlbums.isEmpty {
                        rankedSection(title: "常听专辑", entries: dna.topAlbums)
                    }
                    hourSection
                    Text("年代分布需要歌曲的发行年份，现有记录里没有这一项，所以不显示。")
                        .font(.caption).foregroundStyle(.tertiary)
                    SodaDNAExtraSection()
                    shareButton
                }
                Color.clear.frame(height: 96)
            }
            .padding(.horizontal, SodaLayout.inset)
            .padding(.top, SodaSpacing.sm)
        }
        .themeBackground()
        .navigationTitle("音乐基因")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: dna.totalPlays) { renderShareImage() }
    }

    private var statGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12),
                            GridItem(.flexible(), spacing: 12)], spacing: 12) {
            Soda30StatCard(title: "累计播放", value: "\(dna.totalPlays) 首",
                           detail: "听过 \(dna.distinctSongs) 首歌、\(dna.distinctArtists) 位歌手")
            Soda30StatCard(title: "活跃天数", value: "\(dna.activeDays) 天",
                           detail: String(format: "活跃日平均 %.1f 首", dna.averagePerActiveDay))
            Soda30StatCard(title: "探索新歌",
                           value: "\(Int((dna.explorationRatio * 100).rounded()))%",
                           detail: "只听过一次的歌占听过歌曲的比例")
            Soda30StatCard(title: "重复聆听",
                           value: "\(Int((dna.repeatRatio * 100).rounded()))%",
                           detail: "播放里有多少是再听一遍")
        }
    }

    private func rankedSection(title: String, entries: [(String, Int)]) -> some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: title, subtitle: "按播放次数")
            VStack(spacing: 16) {
                ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                    Soda30BarRow(title: entry.0, value: entry.1,
                                 maxValue: entries.first?.1 ?? 1)
                }
            }
            .padding(SodaSpacing.lg)
            .background(Color.primary.opacity(0.04),
                        in: RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous))
        }
    }

    @ViewBuilder
    private var hourSection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "听歌时段",
                              subtitle: dna.peakHour.map { "最常在 \($0) 点左右听歌" }
                                ?? "时段记录刚开始积累")
            if dna.hourCounts.isEmpty {
                Text("从现在起播放会记录时段，过几天这里就有分布了。")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(0..<24, id: \.self) { hour in
                        VStack(spacing: 4) {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(hour == dna.peakHour
                                      ? AnyShapeStyle(sodaGradient)
                                      : AnyShapeStyle(sodaColor.opacity(0.35)))
                                .frame(height: max(4, 72 * CGFloat(dna.hourCounts[hour] ?? 0)
                                                   / CGFloat(max(dna.hourCounts.values.max() ?? 1, 1))))
                            if hour % 6 == 0 {
                                Text("\(hour)").font(.caption2).foregroundStyle(.tertiary)
                            } else {
                                Text(" ").font(.caption2)
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: 96)
            }
        }
    }

    @ViewBuilder
    private var shareButton: some View {
        if let shareURL {
            ShareLink(item: shareURL, preview: SharePreview("Soda 音乐基因")) {
                Label("分享音乐基因卡片", systemImage: "square.and.arrow.up")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity).frame(height: 52)
                    .foregroundStyle(sodaOnAccent)
                    .background(sodaGradient, in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    @MainActor
    private func renderShareImage() {
        guard dna.hasData else { return }
        let poster = SodaDNAPosterView(dna: dna)
        let renderer = ImageRenderer(content: poster)
        renderer.scale = 3
        guard let image = renderer.uiImage, let data = image.pngData() else { return }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Soda音乐基因.png")
        if (try? data.write(to: url, options: .atomic)) != nil {
            shareURL = url
        }
    }
}

struct SodaDNAPosterView: View {
    let dna: SodaDNA

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("SODA 音乐基因").font(.caption.weight(.bold)).tracking(2)
                .foregroundStyle(sodaAccentText)
            Text("\(dna.totalPlays) 首累计播放")
                .font(.system(size: 34, weight: .bold, design: .rounded))
            Text("听过 \(dna.distinctSongs) 首歌 · \(dna.distinctArtists) 位歌手 · 活跃 \(dna.activeDays) 天")
                .font(.subheadline).foregroundStyle(.secondary)
            ForEach(Array(dna.topArtists.prefix(3).enumerated()), id: \.offset) { _, entry in
                HStack {
                    Text(entry.0).font(.headline).lineLimit(1)
                    Spacer()
                    Text("\(entry.1) 次").foregroundStyle(.secondary)
                }
            }
            Text("探索新歌 \(Int((dna.explorationRatio * 100).rounded()))% · 重复聆听 \(Int((dna.repeatRatio * 100).rounded()))%")
                .font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(28)
        .frame(width: 360, alignment: .leading)
        .background(Color.primary.opacity(0.04))
    }
}

// MARK: - Memories

struct SodaMemoriesView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player

    private var lastYear: [Song] {
        return SodaMemories.lastYearToday(history: library.playHistory, now: Date())
    }
    private var lastMonth: [Song] {
        return SodaMemories.lastMonthTop(stats: library.stats, now: Date())
    }
    private var stale: [Song] {
        return SodaMemories.staleLiked(liked: library.liked, stats: library.stats, now: Date())
    }
    private var monthly: [(month: String, artist: String, plays: Int)] {
        return SodaMemories.monthlyArtists(history: library.playHistory)
    }
    private var thisMonth: [Song] {
        return SodaMemories.thisMonthSongs(stats: library.stats, now: Date())
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SodaSpacing.xxl) {
                SodaPageHeader(eyebrow: "Soda 3.0", title: "音乐回忆",
                               subtitle: "以前听过的歌，都按真实记录找回来。")
                if lastYear.isEmpty {
                    VStack(alignment: .leading, spacing: SodaSpacing.md) {
                        SodaSectionHeader(title: "去年今天", subtitle: "按日期记录找")
                        SodaEmptyState(title: "那天还没有记录", icon: "clock.arrow.circlepath",
                                       message: "日期记录从现在开始积累，明年今天这里就有歌了。")
                    }
                } else {
                    songSection(title: "去年今天", subtitle: "一年前的今天听过", songs: lastYear)
                }
                if !lastMonth.isEmpty {
                    songSection(title: "近一月最常听",
                                subtitle: "近 30 天播过，按累计次数排", songs: lastMonth)
                }
                if !thisMonth.isEmpty {
                    songSection(title: "本月回顾",
                                subtitle: "这个月播过的歌，本月共 \(SodaStats.monthPlays(playDays: library.playDays, now: Date())) 首",
                                songs: thisMonth)
                }
                if !stale.isEmpty {
                    songSection(title: "久未播放的收藏",
                                subtitle: "收藏了，60 天没再听", songs: stale)
                }
                if !monthly.isEmpty {
                    VStack(alignment: .leading, spacing: SodaSpacing.md) {
                        SodaSectionHeader(title: "每个时期的歌手", subtitle: "按月记录")
                        VStack(spacing: 12) {
                            ForEach(Array(monthly.enumerated()), id: \.offset) { _, entry in
                                HStack {
                                    Text(entry.month).font(.subheadline.weight(.semibold))
                                        .monospacedDigit()
                                    Text(entry.artist).lineLimit(1)
                                    Spacer()
                                    Text("\(entry.plays) 次").foregroundStyle(.secondary)
                                        .font(.footnote)
                                }
                            }
                        }
                        .padding(SodaSpacing.lg)
                        .background(Color.primary.opacity(0.04),
                                    in: RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous))
                    }
                }
                if lastMonth.isEmpty && stale.isEmpty && thisMonth.isEmpty {
                    SodaEmptyState(title: "还没有回忆", icon: "clock.arrow.circlepath",
                                   message: "播几首歌、点几首喜欢，这里就会有内容。")
                }
                SodaMemoriesExtraSection()
                Color.clear.frame(height: 96)
            }
            .padding(.horizontal, SodaLayout.inset)
            .padding(.top, SodaSpacing.sm)
        }
        .themeBackground()
        .navigationTitle("音乐回忆")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func songSection(title: String, subtitle: String, songs: [Song]) -> some View {
        return Soda30SongSection(
            title: title, subtitle: subtitle,
            items: songs.map { RoamItem(song: $0, reason: "") })
    }
}

// MARK: - Music Intelligence

struct SodaIntelligenceView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @State private var shareURL: URL?

    private var today: Int { return library.todayCount }
    private var week: Int {
        return SodaStats.plays(playDays: library.playDays, daysBack: 7, now: Date())
    }
    private var previousWeek: Int {
        let calendar = Calendar.current
        guard let anchor = calendar.date(byAdding: .day, value: -7, to: Date()) else { return 0 }
        return SodaStats.plays(playDays: library.playDays, daysBack: 7, now: anchor)
    }
    private var month: Int {
        return SodaStats.monthPlays(playDays: library.playDays, now: Date())
    }
    private var last14: [(day: String, plays: Int)] {
        return SodaStats.lastDays(playDays: library.playDays, count: 14, now: Date())
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SodaSpacing.xxl) {
                SodaPageHeader(eyebrow: "Soda 3.0", title: "听歌洞察",
                               subtitle: "按播放次数统计，记录只在这台手机上。")
                if library.totalPlays == 0 {
                    SodaEmptyState(title: "还没有听歌记录", icon: "chart.bar.fill",
                                   message: "播几首歌，这里就会有趋势。")
                } else {
                    statGrid
                    trendSection
                    if !library.topSongs.isEmpty {
                        VStack(alignment: .leading, spacing: SodaSpacing.md) {
                            SodaSectionHeader(title: "歌曲排名", subtitle: "按播放次数，点一首直接播放")
                            VStack(spacing: SodaSpacing.sm) {
                                ForEach(library.topSongs, id: \.song.id) { stat in
                                    HStack(spacing: 8) {
                                        SongRow(song: stat.song,
                                                list: library.topSongs.map(\.song))
                                        Text("\(stat.count) 次")
                                            .font(.footnote.weight(.semibold).monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                    if !library.topArtists.isEmpty {
                        VStack(alignment: .leading, spacing: SodaSpacing.md) {
                            SodaSectionHeader(title: "歌手排名", subtitle: "按播放次数")
                            VStack(spacing: 16) {
                                ForEach(Array(library.topArtists.enumerated()), id: \.offset) { _, entry in
                                    Soda30BarRow(title: entry.0, value: entry.1,
                                                 maxValue: library.topArtists.first?.1 ?? 1)
                                }
                            }
                            .padding(SodaSpacing.lg)
                            .background(Color.primary.opacity(0.04),
                                        in: RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous))
                        }
                    }
                    Text("年代分布需要歌曲的发行年份，现有记录里没有这一项，所以不显示。时长按次数统计，不估算分钟数。")
                        .font(.caption).foregroundStyle(.tertiary)
                    shareButton
                }
                Color.clear.frame(height: 96)
            }
            .padding(.horizontal, SodaLayout.inset)
            .padding(.top, SodaSpacing.sm)
        }
        .themeBackground()
        .navigationTitle("听歌洞察")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: library.totalPlays) { renderShareImage() }
    }

    private var statGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12),
                            GridItem(.flexible(), spacing: 12)], spacing: 12) {
            Soda30StatCard(title: "今日播放", value: "\(today) 首", detail: "今天播过的歌")
            Soda30StatCard(title: "近 7 天", value: "\(week) 首",
                           detail: trendText)
            Soda30StatCard(title: "本月播放", value: "\(month) 首", detail: "这个月累计")
            Soda30StatCard(title: "累计播放", value: "\(library.totalPlays) 首",
                           detail: "听过 \(library.stats.count) 首不同的歌")
        }
    }

    private var trendText: String {
        if previousWeek == 0 { return "上周没有记录" }
        let diff = week - previousWeek
        if diff > 0 { return "比上周多 \(diff) 首" }
        if diff < 0 { return "比上周少 \(-diff) 首" }
        return "和上周一样"
    }

    private var trendSection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "近 14 天趋势", subtitle: "每天播放次数")
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(Array(last14.enumerated()), id: \.offset) { _, entry in
                    VStack(spacing: 4) {
                        Text(entry.plays > 0 ? "\(entry.plays)" : "")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                        RoundedRectangle(cornerRadius: 4)
                            .fill(AnyShapeStyle(sodaGradient))
                            .frame(height: max(4, 84 * CGFloat(entry.plays) / CGFloat(max(last14.map(\.plays).max() ?? 1, 1))))
                        Text(String(entry.day.suffix(2)))
                            .font(.caption2).foregroundStyle(.tertiary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 124)
            .padding(SodaSpacing.lg)
            .background(Color.primary.opacity(0.04),
                        in: RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous))
        }
    }

    @ViewBuilder
    private var shareButton: some View {
        if let shareURL {
            ShareLink(item: shareURL, preview: SharePreview("Soda 听歌洞察")) {
                Label("分享洞察海报", systemImage: "square.and.arrow.up")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity).frame(height: 52)
                    .foregroundStyle(sodaOnAccent)
                    .background(sodaGradient, in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    @MainActor
    private func renderShareImage() {
        guard library.totalPlays > 0 else { return }
        let poster = SodaDNAPosterView(dna: SodaStats.dna(
            stats: library.stats, playDays: library.playDays,
            playHours: library.playHours))
        let renderer = ImageRenderer(content: poster)
        renderer.scale = 3
        guard let image = renderer.uiImage, let data = image.pngData() else { return }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Soda听歌洞察.png")
        if (try? data.write(to: url, options: .atomic)) != nil {
            shareURL = url
        }
    }
}
