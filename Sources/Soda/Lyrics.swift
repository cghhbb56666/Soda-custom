import Foundation
import SwiftUI
import UIKit

// MARK: - Lyric model

/// One timed word (or short run) inside a lyric line: the service's
/// own word timing, or a share of the line spread across its
/// characters when the song only carries line timing.
struct SodaLyricWord: Equatable {
    var text: String
    var start: TimeInterval
    var duration: TimeInterval
    var end: TimeInterval { start + duration }
}

struct SodaLyricLine: Identifiable, Equatable {
    var id: Int
    var time: TimeInterval
    /// When the line's singing ends: the word-timed line duration,
    /// or for a line-timed line the next line's start, capped at
    /// six seconds.
    var end: TimeInterval
    var text: String
    var translation: String?
    var romaji: String?
    /// Per-word timings for the karaoke wipe. Their text joined is
    /// exactly `text`, so the wipe maps one opacity to one
    /// character. Nil when the line has nothing to sing.
    var words: [SodaLyricWord]?
    /// True only for service word timing (YRC); spread LRC timing is estimated and must not drive karaoke.
    var hasWordTiming = false
    /// Background-vocal line: rendered smaller and dimmer.
    var isBackground = false
}

struct SodaLyricInterlude: Equatable {
    var start: TimeInterval
    var end: TimeInterval
    var duration: TimeInterval { end - start }
    var isPrelude: Bool { start == 0 }
}

struct SodaLyrics: Equatable {
    var lines: [SodaLyricLine] = []
    var isInstrumental = false
    /// The request itself failed (network / service), as opposed
    /// to the service answering with no lyrics. The player page
    /// shows a retry for this and plain "暂无歌词" otherwise.
    var loadFailed = false

    var isEmpty: Bool { lines.isEmpty }

    /// Index of the active line for a playback position. A harmony
    /// line starting inside the main line must not steal the
    /// highlight, and a same-timestamp second line must not hide
    /// the original: walk back to the main line at or before here.
    func activeIndex(at time: TimeInterval) -> Int? {
        guard !lines.isEmpty else { return nil }
        var low = 0, high = lines.count - 1, result: Int? = nil
        while low <= high {
            let mid = (low + high) / 2
            if lines[mid].time <= time {
                result = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        guard let found = result else { return nil }
        if lines[found].isBackground {
            // A harmony line never takes the highlight from the
            // main line it sings over; with no main line yet
            // there is nothing to highlight.
            var index = found
            while index > 0, lines[index].isBackground { index -= 1 }
            return lines[index].isBackground ? nil : index
        }
        // Same-timestamp main lines: the first one stays lit
        // instead of the second hiding it in the same instant.
        // A background line at that timestamp does not count.
        var index = found
        while index > 0, lines[index - 1].time == lines[found].time,
              !lines[index - 1].isBackground {
            index -= 1
        }
        return index
    }

    /// The sung gap before `lines[index]`, if it is long enough to
    /// show: the prelude before the first line counts from 5 s, an
    /// interlude between two lines from 3 s.
    func interludeBefore(lineAt index: Int) -> SodaLyricInterlude? {
        guard lines.indices.contains(index) else { return nil }
        if index == 0 {
            let first = lines[0].time
            guard first >= 5 else { return nil }
            return SodaLyricInterlude(start: 0, end: first)
        }
        let gap = lines[index].time - lines[index - 1].end
        guard gap >= 3 else { return nil }
        return SodaLyricInterlude(start: lines[index - 1].end, end: lines[index].time)
    }
}

// MARK: - Parsing

enum SodaLyricsParser {
    /// Builds the lyric sheet from the bodies a service returns.
    /// Word-timed lines win when present; otherwise each line-timed
    /// line gets its time spread across its characters so the wipe
    /// runs there too. Credit rows (词 / 曲 / 编曲 …) never enter
    /// the sheet: they are metadata, not sung lines, and the
    /// word-timed body carries them as JSON the parser skips.
    static func parse(lrc: String, yrc: String, translation: String, romaji: String = "") -> SodaLyrics {
        var out = SodaLyrics()
        var main = parseLRC(lrc)

        let instrumentalMarker = "纯音乐，请欣赏"
        if !main.isEmpty, main.count <= 10,
           main.contains(where: { $0.text.contains(instrumentalMarker) }) {
            out.isInstrumental = true
            main.removeAll {
                $0.text.contains(instrumentalMarker) || isCreditLine($0.text)
            }
            if main.isEmpty { return out }
        }
        main.removeAll { $0.text.isEmpty || isCreditLine($0.text) }

        var lines = parseYRC(yrc).filter { !isCreditLine($0.text) }
        if lines.isEmpty {
            lines = main.indices.map { index in
                let (time, text) = main[index]
                let next = index + 1 < main.count ? main[index + 1].time : TimeInterval.infinity
                let end = min(max(next, time), time + 6)
                return SodaLyricLine(id: index, time: time, end: end, text: text,
                                     words: spreadWords(text, from: time, to: end))
            }
        } else {
            // The line body's [offset:] also shifts the word-timed
            // lines: when those are present the line body is dropped
            // and the offset it carried went with it.
            let offset = lrcOffset(lrc)
            if offset != 0 {
                // Shift in place: rebuilding the line here used
                // to drop hasWordTiming, so an offset tag silently
                // killed the karaoke wipe for the whole song.
                lines = lines.map { line in
                    var line = line
                    line.time = max(0, line.time - offset)
                    line.end = max(line.time, line.end - offset)
                    line.words = line.words?.map {
                        SodaLyricWord(text: $0.text,
                                      start: max(0, $0.start - offset),
                                      duration: $0.duration)
                    }
                    return line
                }
            }
        }
        guard !lines.isEmpty else { return out }

        // Translation and romaji pairing: a line and a secondary
        // line pair up when each is the other's nearest in time,
        // within 1.5 s. Word-timed lines can start a few hundred
        // ms off the grid a translation follows, so the window is
        // wide; the mutual check keeps a stray secondary line off
        // a neighbour and one from serving two lines (romaji used
        // to pair one-to-many where translation did not).
        func pair(_ secondary: [(time: TimeInterval, text: String)])
            -> [(index: Int, text: String)] {
            guard !secondary.isEmpty else { return [] }
            func nearest(to time: TimeInterval,
                         in times: [TimeInterval]) -> Int? {
                var best: Int?
                for (index, candidate) in times.enumerated() {
                    if let current = best,
                       abs(times[current] - time) <= abs(candidate - time) {
                        continue
                    }
                    best = index
                }
                return best
            }
            let lineTimes = lines.map(\.time)
            let secondaryTimes = secondary.map(\.time)
            let lineForSecondary = secondaryTimes.map {
                nearest(to: $0, in: lineTimes)
            }
            var paired: [(index: Int, text: String)] = []
            for (index, time) in lineTimes.enumerated() {
                guard let match = nearest(to: time, in: secondaryTimes),
                      lineForSecondary[match] == index,
                      abs(secondaryTimes[match] - time) < 1.5,
                      secondary[match].text != lines[index].text
                else { continue }
                paired.append((index, secondary[match].text))
            }
            return paired
        }
        for hit in pair(parseLRC(translation).filter {
            !$0.text.isEmpty && !isCreditLine($0.text)
        }) { lines[hit.index].translation = hit.text }
        // Romaji only when the service actually carries it;
        // nothing is generated locally.
        for hit in pair(parseLRC(romaji).filter {
            !$0.text.isEmpty && !isCreditLine($0.text)
        }) { lines[hit.index].romaji = hit.text }

        // Background vocals arrive as a parenthesised line sung
        // over a main line. Mark those (and only those: a lone
        // parenthesised line is the lyric, not a harmony) so
        // they render smaller and never steal the highlight.
        for index in lines.indices where isParenthesised(lines[index].text) {
            let line = lines[index]
            let overlapsMain = lines.indices.contains { other in
                other != index && !isParenthesised(lines[other].text)
                    && lines[other].time < max(line.end, line.time + 0.5)
                    && line.time < max(lines[other].end, lines[other].time + 0.5)
            }
            if overlapsMain { lines[index].isBackground = true }
        }
        out.lines = lines.enumerated().map { index, line in
            var line = line
            line.id = index
            return line
        }
        return out
    }

    static func isCreditLine(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespaces)
        let prefixes = ["词", "曲", "编曲", "制作人", "作词", "作曲", "演唱", "歌手",
                        "专辑", "混音", "母带", "和声", "录音", "吉他", "贝斯", "鼓",
                        "键盘", "弦乐", "发行", "出品", "OP", "SP"]
        return prefixes.contains {
            t.hasPrefix($0 + "：") || t.hasPrefix($0 + ":") || t.hasPrefix($0 + " ")
        }
    }

    static func isParenthesised(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard t.count >= 2 else { return false }
        return (t.hasPrefix("(") && t.hasSuffix(")"))
            || (t.hasPrefix("（") && t.hasSuffix("）"))
    }

    /// The LRC body's global `[offset:]` tag in seconds (0 when
    /// absent). A positive offset shows the lyrics sooner, so it is
    /// subtracted from each tag time.
    static func lrcOffset(_ lrc: String) -> TimeInterval {
        var offset: TimeInterval = 0
        for rawLine in lrc.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("[offset:") || line.hasPrefix("[offset :") else { continue }
            let inner = line.dropFirst("[offset".count)
                .trimmingCharacters(in: CharacterSet(charactersIn: " :[]"))
            if let ms = Double(inner), ms.isFinite, abs(ms) <= 3_600_000 {
                offset = ms / 1000
            }
        }
        return offset
    }

    /// Parses an LRC body into (time, text) pairs. Handles multiple
    /// timestamps per line and both `.` / `:` millisecond
    /// separators.
    static func parseLRC(_ lrc: String) -> [(time: TimeInterval, text: String)] {
        var result: [(time: TimeInterval, text: String)] = []
        let offset = lrcOffset(lrc)
        for rawLine in lrc.components(separatedBy: .newlines) {
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            var stamps: [TimeInterval] = []
            while line.hasPrefix("["), let close = line.firstIndex(of: "]") {
                let stamp = String(line[line.index(after: line.startIndex)..<close])
                guard let time = timestamp(stamp) else { break }
                stamps.append(time)
                line = String(line[line.index(after: close)...])
                    .trimmingCharacters(in: .whitespaces)
            }
            guard !stamps.isEmpty else { continue }
            for stamp in stamps {
                let time = stamp - offset
                // A timestamp past an hour is a corrupt tag, not a
                // lyric line; it would poison the cursor ordering.
                guard time.isFinite, time <= 3600 else { continue }
                result.append((max(0, time), line))
            }
        }
        return result.sorted { $0.time < $1.time }
    }

    private static func timestamp(_ stamp: String) -> TimeInterval? {
        let parts = stamp.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let minutes = Double(parts[0]) else { return nil }
        let secondParts = parts[1].split(whereSeparator: { $0 == "." || $0 == ":" })
        guard let seconds = secondParts.first.flatMap({ Double($0) }) else { return nil }
        var fraction = 0.0
        if secondParts.count > 1, let ms = Double(secondParts[1]) {
            fraction = ms / pow(10, Double(secondParts[1].count))
        }
        guard minutes >= 0, seconds >= 0, fraction >= 0 else { return nil }
        let time = minutes * 60 + seconds + fraction
        return time.isFinite ? time : nil
    }

    /// Parses word-timed lyrics: each content line is
    /// `[lineStartMs,lineDurMs](wStartMs,wDurMs,0)word…`. JSON
    /// metadata (credits) lines at the top do not match the
    /// `[num,num]` head and are skipped. A blank token rides on
    /// the word before it, so the words' text joined is the line's
    /// text.
    static func parseYRC(_ yrc: String) -> [SodaLyricLine] {
        var lines: [SodaLyricLine] = []
        for raw in yrc.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("["), let close = line.firstIndex(of: "]") else { continue }
            let head = String(line[line.index(after: line.startIndex)..<close])
                .split(separator: ",")
            guard head.count == 2,
                  let startMs = Double(head[0]), let durationMs = Double(head[1])
            else { continue }
            let lineStart = startMs / 1000
            let lineDuration = durationMs / 1000
            guard lineStart.isFinite, lineStart >= 0, lineStart <= 3600 else { continue }

            var rest = Substring(line[line.index(after: close)...])
            var words: [SodaLyricWord] = []
            while rest.hasPrefix("("), let parenClose = rest.firstIndex(of: ")") {
                let fields = String(rest[rest.index(after: rest.startIndex)..<parenClose])
                    .split(separator: ",")
                guard fields.count >= 2,
                      let wordStartMs = Double(fields[0]),
                      let wordDurationMs = Double(fields[1]) else { break }
                rest = rest[rest.index(after: parenClose)...]
                // The word text runs up to the next word tag.
                var textEnd = rest.endIndex
                var scan = rest.startIndex
                while scan < rest.endIndex {
                    if rest[scan] == "(" {
                        let tail = rest[scan...]
                        if let tailClose = tail.firstIndex(of: ")") {
                            let tailFields = String(tail[tail.index(after: tail.startIndex)..<tailClose])
                                .split(separator: ",")
                            if tailFields.count >= 2,
                               Double(tailFields[0]) != nil, Double(tailFields[1]) != nil {
                                textEnd = scan
                                break
                            }
                        }
                    }
                    scan = rest.index(after: scan)
                }
                let piece = String(rest[..<textEnd])
                rest = rest[textEnd...]
                let start = wordStartMs / 1000
                let duration = wordDurationMs / 1000
                guard start.isFinite, start >= 0, start <= 3600 else { continue }
                if piece.allSatisfy(\.isWhitespace) {
                    if let last = words.indices.last {
                        words[last].text += piece
                    }
                    continue
                }
                words.append(SodaLyricWord(
                    text: piece, start: start,
                    duration: duration.isFinite ? min(max(duration, 0), 3600) : 0))
            }
            if let first = words.indices.first {
                words[first].text = String(words[first].text.drop(while: \.isWhitespace))
            }
            if let last = words.indices.last {
                var text = Substring(words[last].text)
                while let tail = text.last, tail.isWhitespace { text = text.dropLast() }
                words[last].text = String(text)
            }
            words.removeAll { $0.text.isEmpty }
            words.sort { $0.start < $1.start }
            let text = words.map(\.text).joined()
            guard !text.isEmpty else { continue }
            let rawEnd = lineDuration > 0 && lineDuration.isFinite
                ? lineStart + min(lineDuration, 3600)
                : (words.last?.end ?? lineStart)
            lines.append(SodaLyricLine(
                id: lines.count, time: lineStart,
                end: max(lineStart, rawEnd.isFinite ? rawEnd : lineStart),
                text: text, words: words, hasWordTiming: true))
        }
        lines.sort { $0.time < $1.time }
        return lines.enumerated().map { index, line in
            var line = line
            line.id = index
            return line
        }
    }

    /// Spreads a line's time across its characters for a song
    /// without word timing of its own, so the wipe still runs:
    /// each CJK character is a word of its own, anything else
    /// splits on whitespace (the gap rides on the word before it),
    /// and 85 % of the line is shared out by letter count.
    static func spreadWords(_ text: String, from start: TimeInterval,
                            to end: TimeInterval) -> [SodaLyricWord]? {
        var units: [String] = []
        var current = ""
        func flush() {
            guard !current.isEmpty else { return }
            units.append(current)
            current = ""
        }
        for character in text {
            if character.isWhitespace {
                if current.isEmpty, let last = units.indices.last {
                    units[last].append(character)
                } else {
                    current.append(character)
                    if !current.allSatisfy(\.isWhitespace) { flush() }
                }
            } else if isCJK(character) {
                flush()
                units.append(String(character))
            } else {
                current.append(character)
            }
        }
        flush()
        let weights = units.map { $0.filter { $0.isLetter || $0.isNumber }.count }
        let total = weights.reduce(0, +)
        guard total > 0, end > start else { return nil }
        let span = (end - start) * 0.85
        var at = start
        var words: [SodaLyricWord] = []
        for (unit, weight) in zip(units, weights) {
            let duration = span * Double(weight) / Double(total)
            words.append(SodaLyricWord(text: unit, start: at, duration: duration))
            at += duration
        }
        return words
    }

    private static func isCJK(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        switch scalar.value {
        case 0x1100...0x11FF, 0x2E80...0x9FFF, 0xAC00...0xD7AF,
             0xF900...0xFAFF, 0x20000...0x2FA1F:
            return true
        default:
            return false
        }
    }
}

// MARK: - Lyrics column

/// The portrait lyrics column: big synced lyrics with the current
/// line pinned at 36 % of the viewport, the sung line wiping
/// character by character, translation under each line, interlude
/// markers in the gaps, distance-graded opacity and blur, and a
/// mask that fades the lyrics out under the floating controls.
enum LyricsPresentationStyle: String, CaseIterable {
    case classic, karaoke, poster, turntable, glass, vinyl
    var anchorY: CGFloat { switch self { case .karaoke: return 0.50; case .poster: return 0.42; case .glass: return 0.45; default: return 0.36 } }
    var spacing: CGFloat { switch self { case .karaoke: return 34; case .poster: return 40; case .turntable: return 18; case .glass: return 22; case .vinyl: return 14; case .classic: return 25 } }
    var centered: Bool { self == .karaoke || self == .glass }
    var fontScale: CGFloat { switch self { case .karaoke: return 1.15; case .poster: return 1.08; case .turntable, .vinyl: return 0.72; case .glass: return 0.9; case .classic: return 1 } }
    /// Structural identity of each layout, asserted by tests so
    /// the six styles can never silently collapse into one list.
    var layoutKind: String { rawValue }
    var showsTimelineRail: Bool { self == .turntable }
    var showsTrackNumber: Bool { self == .vinyl }
    var showsGlassCard: Bool { self == .glass }
    var showsLeadingMark: Bool { self == .classic }
    var showsTimeMark: Bool { self == .poster }
    var showsProgressBar: Bool { self == .karaoke }
    /// Distance grading for inactive lines. Browsing and
    /// increased contrast flatten the grade so every line the
    /// reader is scanning stays legible.
    static func inactiveOpacity(distance: Int, browsing: Bool,
                                increasedContrast: Bool) -> Double {
        if browsing || increasedContrast { return 0.72 }
        if distance < 0 { return 0.30 }
        return max(0.30, 0.58 - Double(abs(distance)) * 0.055)
    }
    /// Soft focus for near lines only; far lines, browsing,
    /// increased contrast and Reduce Transparency never blur,
    /// which also caps the number of blurred rows on screen.
    static func inactiveBlur(distance: Int, browsing: Bool,
                             increasedContrast: Bool,
                             reduceTransparency: Bool) -> CGFloat {
        if browsing || increasedContrast || reduceTransparency
            || abs(distance) > 4 { return 0 }
        return min(2.4, CGFloat(abs(distance)) * 0.6)
    }
}
extension PlayerStyle {
    var lyricsPresentation: LyricsPresentationStyle {
        switch self { case .classic: return .classic; case .fullscreen: return .karaoke; case .poster: return .poster; case .turntable: return .turntable; case .glass: return .glass; case .vinyl: return .vinyl }
    }
}
struct LyricsView: View {
    @Environment(\.sodaPalette) private var sodaPalette
    @EnvironmentObject var player: Player
    @ObservedObject var clock = Player.shared.clock
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.accessibilityReduceTransparency) var reduceTransparency
    @Environment(\.colorSchemeContrast) var contrast
    @AppStorage("showTranslation") private var showTranslation = true
    @AppStorage("showRomaji") private var showRomaji = true
    @AppStorage("soda.lyricFontScale") private var lyricFontScale = 1.0
    /// System Dynamic Type, stacked on top of the in-app scale:
    /// 36pt at the default size, growing with the user's setting.
    @ScaledMetric(relativeTo: .largeTitle) private var dynamicBase: CGFloat = 36
    var presentation: LyricsPresentationStyle = .classic
    var bottomOverlayHeight: CGFloat = 0
    var tint: Color = .white
    var serif: Bool = false
    var onTapBlank: () -> Void = {}
    var onSeek: () -> Void = {}
    var onControlsVisibility: (Bool) -> Void = { _ in }

    @State private var browsing = false
    @State private var isVisible = false
    @State private var resumeTask: Task<Void, Never>?
    @State private var seekClearTask: Task<Void, Never>?
    @State private var seekTarget: Int?
    @State private var shareText: String?
    @State private var longPressAt: Date?
    @State private var lastDragHeight: CGFloat?
    @State private var downwardDistance: CGFloat = 0
    @State private var controlsShown = true

    private var anchor: UnitPoint { UnitPoint(x: 0.5, y: presentation.anchorY) }

    private var activeIndex: Int? { player.activeLyricIndex }

    private func primaryFontSize(width: CGFloat) -> CGFloat {
        let base = min(48, max(36, 36 + (width - 600) * 0.035))
        let scale = min(1.6, max(0.8, lyricFontScale))
        // Dynamic Type factor: 1.0 at default, capped so the
        // largest accessibility sizes wrap instead of clipping.
        let dynamic = min(1.8, max(0.85, dynamicBase / 36))
        return min(96, max(24, base * scale * dynamic))
    }
    /// Pure form of the size maths, unit-tested directly.
    static func lyricFontSize(containerWidth: CGFloat, appScale: Double,
                              dynamicFactor: CGFloat) -> CGFloat {
        let base = min(48, max(36, 36 + (containerWidth - 600) * 0.035))
        let scale = min(1.6, max(0.8, appScale))
        let dynamic = min(1.8, max(0.85, dynamicFactor))
        return min(96, max(24, base * scale * dynamic))
    }

    var body: some View {
        GeometryReader { viewport in
            let fontSize = primaryFontSize(width: viewport.size.width) * presentation.fontScale
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: presentation.centered ? .center : .leading, spacing: presentation.spacing * fontSize / 36) {
                        Color.clear.frame(height: viewport.size.height * anchor.y)
                        ForEach(Array(player.lyrics.lines.enumerated()), id: \.element.id) { index, line in
                            if let interlude = player.lyrics.interludeBefore(lineAt: index) {
                                LyricInterludeRow(interlude: interlude, tint: tint,
                                                   presentation: presentation)
                            }
                            lyricRow(index: index, line: line, fontSize: fontSize)
                                .id(line.id)
                        }
                        Color.clear.frame(height: viewport.size.height * (1 - anchor.y))
                    }
                    .frame(maxWidth: .infinity, alignment: presentation.centered ? .center : .leading)
                    .animation(reduceMotion ? nil
                               : .easeInOut(duration: 0.38),
                               value: presentation)
                    .background {
                        // A background receives only unclaimed taps,
                        // which toggle the controls. Lyric buttons
                        // only seek.
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture { onTapBlank() }
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
                .clipped()
                .mask { lyricsViewportMask(height: viewport.size.height) }
                .simultaneousGesture(browseGesture)
                .onAppear {
                    isVisible = true
                    DispatchQueue.main.async {
                        guard isVisible else { return }
                        follow(activeIndex, proxy: proxy, animated: false)
                    }
                    // Lazy rows estimate heights first; settle once
                    // real heights land so the active line is centred.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        guard isVisible, !browsing else { return }
                        follow(activeIndex, proxy: proxy, animated: false)
                    }
                }
                .onChange(of: activeIndex) { index in
                    if let seekTarget {
                        if index == seekTarget { return }
                        self.seekTarget = nil
                    }
                    guard !browsing else { return }
                    follow(index, proxy: proxy, animated: true)
                }
                .onChange(of: player.lyrics) { _ in
                    // Lyrics landing after the song changed (the
                    // usual case) must settle on the active line
                    // even when the new sheet happens to have the
                    // same line count as the old one.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        guard isVisible, !browsing else { return }
                        follow(activeIndex, proxy: proxy, animated: false)
                    }
                }
                .onChange(of: presentation) { _ in
                    // Style switch: spacing, anchor and font
                    // scale all change under the reader; settle
                    // back on the sung line with animation
                    // instead of leaving the column stranded.
                    guard isVisible, !browsing else { return }
                    DispatchQueue.main.async {
                        guard isVisible, !browsing else { return }
                        follow(activeIndex, proxy: proxy, animated: true)
                    }
                }
                .onChange(of: browsing) { isBrowsing in
                    // Manual browsing timed out: return to the
                    // sung line now. Waiting for the next line
                    // change left the column stranded wherever
                    // the reader let go, for a whole long line
                    // or indefinitely while paused.
                    if !isBrowsing, seekTarget == nil {
                        follow(activeIndex, proxy: proxy, animated: true)
                    }
                }
                .onChange(of: player.current?.id) { _ in
                    browsing = false
                    seekTarget = nil
                    resumeTask?.cancel()
                    seekClearTask?.cancel()
                    DispatchQueue.main.async {
                        guard isVisible else { return }
                        follow(activeIndex, proxy: proxy, animated: false)
                    }
                }
                .onDisappear {
                    isVisible = false
                    resumeTask?.cancel()
                    seekClearTask?.cancel()
                    browsing = false
                }
                .overlay(alignment: .bottomTrailing) {
                    if browsing {
                        Button {
                            resumeTask?.cancel()
                            browsing = false
                            follow(activeIndex, proxy: proxy,
                                   animated: true)
                        } label: {
                            Label("回到当前歌词",
                                  systemImage: "location.fill")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .background(.ultraThinMaterial,
                                            in: Capsule())
                                .overlay(Capsule().strokeBorder(
                                    .white.opacity(0.25),
                                    lineWidth: 0.5))
                        }
                        .foregroundStyle(.white)
                        .padding(.trailing, 16)
                        .padding(.bottom, bottomOverlayHeight + 16)
                        .transition(.move(edge: .bottom)
                            .combined(with: .opacity))
                        .accessibilityLabel("回到当前播放歌词")
                    }
                }
                .animation(reduceMotion ? nil
                           : .spring(response: 0.38,
                                     dampingFraction: 0.86),
                           value: browsing)
            }
        }
        .sheet(item: Binding(
            get: { shareText.map { ShareItem(text: $0) } },
            set: { shareText = $0?.text })) { item in
            VStack(spacing: 20) {
                Text(item.text)
                    .font(.title3.bold())
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
                ShareLink(item: item.text) {
                    Label("分享这句歌词", systemImage: "square.and.arrow.up")
                        .font(.headline)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(.vertical, 32)
            .sodaBottomSheet(.compact)
        }
    }

    private struct ShareItem: Identifiable {
        var text: String
        var id: String { text }
    }

    private func follow(_ index: Int?, proxy: ScrollViewProxy, animated: Bool) {
        guard let index, player.lyrics.lines.indices.contains(index) else {
            if let first = player.lyrics.lines.first {
                proxy.scrollTo(first.id, anchor: anchor)
            }
            return
        }
        // The remaining time on this line caps the scroll so the
        // column settles before the next line lands.
        let next = index + 1
        let remaining = player.lyrics.lines.indices.contains(next)
            ? max(0, player.lyrics.lines[next].time - player.currentLyricTime())
            : nil
        if animated, !reduceMotion, (remaining ?? 1) >= 0.12 {
            let duration = min(0.55, max(0.18, (remaining ?? 0.55) * 0.8))
            withAnimation(.spring(response: duration, dampingFraction: 0.9)) {
                proxy.scrollTo(player.lyrics.lines[index].id, anchor: anchor)
            }
        } else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                proxy.scrollTo(player.lyrics.lines[index].id, anchor: anchor)
            }
        }
    }

    /// Manual browsing holds the follow for 3 s after the drag
    /// ends. Scrolling down through the lyrics folds the controls
    /// away past 200 pt; any scroll back up brings them back.
    private var browseGesture: some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                resumeTask?.cancel()
                browsing = true
                if abs(value.translation.height) > abs(value.translation.width),
                   let lastDragHeight {
                    // Finger up scrolls down through the lyrics.
                    let delta = lastDragHeight - value.translation.height
                    if delta < 0 {
                        downwardDistance = 0
                        if !controlsShown {
                            controlsShown = true
                            onControlsVisibility(true)
                        }
                    } else if delta > 0, controlsShown {
                        downwardDistance += delta
                        if downwardDistance >= 200 {
                            downwardDistance = 0
                            controlsShown = false
                            onControlsVisibility(false)
                        }
                    }
                }
                lastDragHeight = value.translation.height
            }
            .onEnded { _ in
                lastDragHeight = nil
                downwardDistance = 0
                resumeTask?.cancel()
                resumeTask = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(3))
                    guard !Task.isCancelled else { return }
                    browsing = false
                }
            }
    }

    private func lyricsViewportMask(height: CGFloat) -> some View {
        let bottom = min(1, max(0.12, (height - bottomOverlayHeight) / max(height, 1)))
        return LinearGradient(stops: [
            .init(color: .clear, location: 0),
            .init(color: .black, location: min(0.10, bottom * 0.2)),
            .init(color: .black, location: max(0.10, bottom - 0.10)),
            .init(color: .clear, location: bottom),
            .init(color: .clear, location: 1),
        ], startPoint: .top, endPoint: .bottom)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.34), value: bottom)
    }

    private func lineProgress(_ line: SodaLyricLine) -> Double {
        let span = max(line.end - line.time, 0.01)
        return min(1, max(0, (player.currentLyricTime() - line.time) / span))
    }

    private func lyricRow(index: Int, line: SodaLyricLine, fontSize: CGFloat) -> some View {
        let isActive = index == activeIndex
        let isSeekTarget = seekTarget == index
        let distance = index - (activeIndex ?? 0)
        let opacity: Double = (isActive || isSeekTarget) ? 1
            : LyricsPresentationStyle.inactiveOpacity(
                distance: distance, browsing: browsing,
                increasedContrast: contrast == .increased)
        let blur: CGFloat = (isActive || isSeekTarget) ? 0
            : LyricsPresentationStyle.inactiveBlur(
                distance: distance, browsing: browsing,
                increasedContrast: contrast == .increased,
                reduceTransparency: reduceTransparency)
        let annotationSize = UIFont.preferredFont(forTextStyle: .title3).pointSize
            * min(1.6, max(0.8, lyricFontScale))
        return Button {
            // The release after a long press ends the share
            // gesture; it is not a seek tap.
            if let longPressAt, Date().timeIntervalSince(longPressAt) < 1 { return }
            onSeek()
            browsing = false
            resumeTask?.cancel()
            seekTarget = index
            player.seek(line.time)
            // Stored and cancelled on the next tap: an earlier
            // tap's timer must not clear a later tap's target.
            seekClearTask?.cancel()
            seekClearTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(reduceMotion ? 150 : 600))
                if !Task.isCancelled, seekTarget == index { seekTarget = nil }
            }
        } label: {
            // One shared engine (sync/scroll/seek/copy above and
            // below); only the visual layout differs per style.
            LyricRowLayout(presentation: presentation, index: index,
                           line: line, isActive: isActive,
                           isNext: distance == 1, tint: tint,
                           progress: lineProgress(line)) {
              VStack(alignment: presentation.centered ? .center : .leading, spacing: 0) {
                LyricMainText(line: line, isActive: isActive, fontSize: fontSize,
                              tint: tint,
                              serif: serif || presentation == .poster || presentation == .vinyl || presentation == .turntable,
                              karaoke: presentation == .karaoke,
                              now: player.currentLyricTime())
                if showRomaji, let romaji = line.romaji, !romaji.isEmpty {
                    Text(romaji)
                        .font(.system(size: annotationSize * 0.85, weight: .medium))
                        .padding(.top, 5)
                        .foregroundStyle(tint.opacity(isActive ? 0.62 : 0.22))
                }
                if showTranslation, let translation = line.translation, !translation.isEmpty {
                    Text(translation)
                        .font(.system(size: annotationSize, weight: .bold))
                        .padding(.top, 7)
                        .padding(.bottom, 4)
                        .foregroundStyle(tint.opacity(isActive ? 0.76 : 0.25))
                }
              }
              .frame(maxWidth: .infinity, alignment: presentation.centered ? .center : .leading)
            }
            .foregroundStyle(tint)
            .multilineTextAlignment(presentation.centered ? .center : .leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: presentation.centered ? .center : .leading)
            .opacity(opacity)
            .scaleEffect(isActive || browsing || isSeekTarget ? 1 : 0.98, anchor: .leading)
            .shadow(color: tint.opacity(isActive ? 0.14 : 0), radius: 12)
            .animation(reduceMotion ? nil
                : .interpolatingSpring(mass: 1, stiffness: 100, damping: 18),
                value: opacity)
            .blur(radius: blur)
            .animation(reduceMotion ? nil
                : .timingCurve(0.33, 0, 0.2, 0.1, duration: 0.12), value: blur)
            .contentShape(Rectangle())
        }
        .buttonStyle(LyricPressButtonStyle(isSeekTarget: isSeekTarget))
        .contextMenu {
            Button {
                UIPasteboard.general.string = line.text
            } label: { Label("复制这句歌词", systemImage: "doc.on.doc") }
            Button {
                UIPasteboard.general.string = player.lyrics.lines.map(\.text)
                    .filter { !$0.isEmpty }.joined(separator: "\n")
            } label: { Label("复制整段歌词", systemImage: "doc.on.doc.fill") }
            Button {
                longPressAt = Date()
                let song = player.current
                shareText = song.map { "\(line.text)\n——《\($0.name)》\($0.artist)" } ?? line.text
            } label: { Label("分享这句歌词", systemImage: "square.and.arrow.up") }
        }
        .accessibilityAddTraits(isActive ? [.isSelected] : [])
        .accessibilityLabel("歌词：\(line.text)")
        .accessibilityHint("点按跳转到这句歌词，长按复制或分享歌词")
        .animation(reduceMotion ? nil : .easeOut(duration: 0.35), value: browsing)
    }
}

/// Whole-line lyrics: the active line is full white, the rest
/// are graded by the row opacity. No per-character wipe.
private struct LyricMainText: View {
    @Environment(\.sodaPalette) private var sodaPalette
    let line: SodaLyricLine
    let isActive: Bool
    let fontSize: CGFloat
    var tint: Color = .white
    var serif: Bool = false
    var karaoke: Bool = false
    var now: TimeInterval = 0
    private var size: CGFloat { line.isBackground ? fontSize * 0.72 : fontSize }
    var body: some View {
        if karaoke, isActive, line.hasWordTiming, let words = line.words, !words.isEmpty {
            words.reduce(Text("")) { acc, word in
                let sung = now >= word.end
                let current = now >= word.start && now < word.end
                return acc + Text(word.text).foregroundColor(current ? sodaLight : tint.opacity(sung ? 1 : 0.35))
            }.font(.system(size: size, weight: .bold, design: serif ? .serif : .default))
        } else {
            Text(line.text.isEmpty ? "♪" : line.text)
                .font(.system(size: size, weight: .bold, design: serif ? .serif : .default))
                .foregroundStyle(tint)
        }
    }
}

/// Pressed / seek-target highlight behind a lyric row.
private struct LyricPressButtonStyle: ButtonStyle {
    let isSeekTarget: Bool
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(.white.opacity(configuration.isPressed || isSeekTarget ? 0.12 : 0))
                    .padding(.horizontal, -8)
                    .padding(.vertical, -8)
                    .allowsHitTesting(false)
            }
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(reduceMotion ? nil
                : .easeOut(duration: configuration.isPressed ? 0.10 : 0.38),
                value: configuration.isPressed)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.28), value: isSeekTarget)
    }
}

/// A prelude/interlude row: three dots that fill as the gap
/// passes, 前奏/间奏, and the gap length ticking down while
/// playback is inside the gap.
private struct LyricInterludeRow: View {
    @EnvironmentObject var player: Player
    let interlude: SodaLyricInterlude
    var tint: Color = .white
    var presentation: LyricsPresentationStyle = .classic
    private var rowAlignment: Alignment {
        presentation.centered ? .center : .leading
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0)) { _ in
            let now = player.currentLyricTime()
            let isCurrent = now >= interlude.start && now < interlude.end
            let remaining = max(0, interlude.end - now)
            let progress = isCurrent
                ? min(max((now - interlude.start) / interlude.duration, 0), 1) : 0
            HStack(spacing: presentation == .vinyl ? 10 : 8) {
                if presentation == .poster {
                    Text(String(format: "%d:%02d", Int(interlude.start) / 60,
                                Int(interlude.start) % 60))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(tint.opacity(0.55))
                }
                if presentation == .turntable {
                    Capsule()
                        .fill(tint.opacity(0.35))
                        .frame(width: 2, height: 22)
                } else if presentation == .vinyl {
                    ZStack {
                        Circle().strokeBorder(tint.opacity(0.55), lineWidth: 1)
                        Circle().fill(tint.opacity(isCurrent ? 0.9 : 0.35))
                            .frame(width: 5, height: 5)
                    }
                    .frame(width: 20, height: 20)
                } else {
                    HStack(spacing: 3) {
                        ForEach(0..<3, id: \.self) { dot in
                            Circle()
                                .frame(width: 5, height: 5)
                                .foregroundStyle(tint.opacity(
                                    progress > Double(dot) / 3
                                        ? (isCurrent ? 0.9 : 0.5) : 0.3))
                        }
                    }
                }
                Text(interlude.isPrelude ? "前奏" : "间奏")
                if presentation == .karaoke {
                    Spacer(minLength: 4)
                    Text(isCurrent ? "即将开始" : "等待演唱")
                }
                Text(isCurrent ? "\(Int(ceil(remaining)))s" : "\(Int(interlude.duration))s")
                    .monospacedDigit()
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(tint.opacity(isCurrent ? 0.72 : 0.42))
            .padding(.horizontal, presentation == .glass ? 12 : 0)
            .padding(.vertical, presentation == .glass ? 9 : 5)
            .frame(maxWidth: .infinity, alignment: rowAlignment)
            .background {
                if presentation == .glass {
                    Capsule().fill(Color.white.opacity(isCurrent ? 0.12 : 0.05))
                } else if presentation == .vinyl {
                    Capsule().strokeBorder(tint.opacity(0.18), lineWidth: 0.7)
                }
            }
        }
    }
}

/// Six structurally different row layouts over one shared lyric
/// engine. Classic: accent bar. Karaoke: centred stage + progress
/// bar + next-line cue. Poster: asymmetric offset + time mark.
/// Turntable: continuous timeline rail with nodes. Glass: material
/// card. Vinyl: track number, groove rings, sleeve divider.
struct LyricRowLayout<Content: View>: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let presentation: LyricsPresentationStyle
    let index: Int
    let line: SodaLyricLine
    let isActive: Bool
    let isNext: Bool
    let tint: Color
    let progress: Double
    @ViewBuilder var content: () -> Content
    private var gold: Color { Color(red: 0.85, green: 0.65, blue: 0.25) }
    private var amber: Color { Color(red: 0.85, green: 0.55, blue: 0.15) }
    var body: some View {
        switch presentation {
        case .classic:
            HStack(alignment: .top, spacing: 14) {
                Circle()
                    .fill(isActive ? tint : tint.opacity(0.18))
                    .frame(width: isActive ? 9 : 6,
                           height: isActive ? 9 : 6)
                    .padding(.top, 14)
                    .frame(width: 12)
                content()
            }
        case .karaoke:
            VStack(spacing: 10) {
                if isActive {
                    Text("正在演唱").font(.caption2.weight(.bold)).tracking(2)
                        .foregroundStyle(tint.opacity(0.8))
                } else if isNext {
                    Text("下一句").font(.caption2.weight(.semibold)).tracking(2)
                        .foregroundStyle(tint.opacity(0.45))
                }
                content()
                if isActive {
                    SodaProgressBar(fraction: progress, height: 4,
                                    tint: tint, trackOpacity: 0.18)
                        .frame(width: 160)
                }
            }
            .frame(maxWidth: .infinity)
        case .poster:
            VStack(alignment: .leading, spacing: 6) {
                if isActive {
                    Text(String(format: "%d:%02d", Int(line.time) / 60, Int(line.time) % 60))
                        .font(.caption.monospacedDigit()).tracking(1)
                        .foregroundStyle(tint.opacity(0.55))
                }
                content()
            }
            .padding(.leading, isActive ? 0 : 36)
            .frame(maxWidth: .infinity, alignment: .leading)
        case .turntable:
            HStack(alignment: .top, spacing: 16) {
                VStack(spacing: 0) {
                    ZStack {
                        if isActive {
                            Circle().strokeBorder(gold.opacity(0.5), lineWidth: 1)
                                .frame(width: 18, height: 18)
                        }
                        Circle().fill(isActive ? gold : tint.opacity(0.3))
                            .frame(width: isActive ? 10 : 6, height: isActive ? 10 : 6)
                    }
                    .frame(width: 18, height: 18)
                    Rectangle().fill(tint.opacity(0.2)).frame(width: 1)
                        .frame(maxHeight: .infinity)
                }
                content()
            }
        case .glass:
            content()
                .padding(isActive ? 20 : 14)
                .background {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(reduceTransparency
                              ? AnyShapeStyle(Color.black.opacity(0.55))
                              : AnyShapeStyle(.ultraThinMaterial))
                        .opacity(isActive ? 1 : 0.35)
                        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(.white.opacity(isActive ? 0.3 : 0.1), lineWidth: 0.5))
                }
        case .vinyl:
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    ZStack {
                        Circle().strokeBorder(amber.opacity(isActive ? 0.9 : 0.35), lineWidth: 1)
                        Circle().strokeBorder(amber.opacity(0.35), lineWidth: 0.5).padding(4)
                        Circle().fill(amber.opacity(isActive ? 1 : 0.4)).frame(width: 4, height: 4)
                    }
                    .frame(width: 22, height: 22)
                    Text(String(format: "TRACK %02d", index + 1))
                        .font(.caption2.weight(.bold).monospacedDigit()).tracking(1.5)
                        .foregroundStyle(amber.opacity(isActive ? 1 : 0.5))
                    Spacer()
                    Text(String(format: "%d:%02d", Int(line.time) / 60, Int(line.time) % 60))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(tint.opacity(0.45))
                }
                content()
                Rectangle().fill(tint.opacity(0.12)).frame(height: 0.5)
            }
        }
    }
}
