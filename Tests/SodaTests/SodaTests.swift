import XCTest
import SwiftUI
@testable import HAoMusic

final class SodaTests: XCTestCase {
    func testSongDurationText() {
        let song = Song(name: "a", artist: "b", durationMS: 185000, platform: .local, handle: "1")
        XCTAssertEqual(song.durationText, "3:05")
    }
    func testSongDecodesMissingFields() throws {
        let data = Data(#"{"name":"a","artist":"b","platform":"local","handle":"1"}"#.utf8)
        let song = try JSONDecoder().decode(Song.self, from: data)
        XCTAssertEqual(song.album, "")
        XCTAssertEqual(song.durationMS, 0)
    }
    func testLocalFileUsesFileNameOnly() {
        let song = Song(name: "a", artist: "b", platform: .local, handle: "1", localFile: "/etc/passwd")
        XCTAssertEqual(song.localFileURL?.lastPathComponent, "passwd")
        XCTAssertFalse(song.localFileURL?.path.hasPrefix("/etc") ?? true)
    }
    func testQualityNames() {
        XCTAssertEqual(Quality.allCases.count, 5)
        XCTAssertEqual(Quality.master.name, "母带")
    }
}

final class NativeSourceConfigTests: XCTestCase {
    func testDefaultEndpointsAllAllowlisted() {
        for (key, value) in NativeSourceConfig.defaults.endpoints {
            XCTAssertTrue(NativeSourceConfig.isAllowedEndpoint(value), key)
        }
        XCTAssertEqual(NativeSourceConfig.defaults.clamped.endpoints,
                       NativeSourceConfig.defaults.endpoints)
    }
    func testUnknownHostFallsBackToDefault() {
        var config = NativeSourceConfig.defaults
        config.endpoints["wySearch"] = "https://evil.example.com/api"
        XCTAssertEqual(config.clamped.endpoints["wySearch"],
                       NativeSourceConfig.defaults.endpoints["wySearch"])
    }
    func testHttpUserinfoAndPortRejected() {
        XCTAssertFalse(NativeSourceConfig.isAllowedEndpoint("http://music.163.com/api"))
        XCTAssertFalse(NativeSourceConfig.isAllowedEndpoint("https://user@music.163.com/api"))
        XCTAssertFalse(NativeSourceConfig.isAllowedEndpoint("https://music.163.com:8443/api"))
        XCTAssertFalse(NativeSourceConfig.isAllowedEndpoint("https://127.0.0.1/api"))
        XCTAssertTrue(NativeSourceConfig.isAllowedEndpoint("https://music.163.com/api"))
    }
    func testCredentialHeadersStripped() {
        var config = NativeSourceConfig.defaults
        config.headers["wy"] = ["Referer": "https://music.163.com/",
                                "Authorization": "Bearer x", "Cookie": "a=b"]
        let clamped = config.clamped
        XCTAssertNil(clamped.headers["wy"]?["Authorization"])
        XCTAssertNil(clamped.headers["wy"]?["Cookie"])
        XCTAssertNotNil(clamped.headers["wy"]?["Referer"])
    }
    func testUnknownMirrorAndParserHostDropped() {
        var config = NativeSourceConfig.defaults
        config.lists["configMirrors"] = ["https://evil.example.com/c.json",
                                         "https://raw.githubusercontent.com/a/b.json"]
        config.lists["parserHosts"] = ["evil.example.com", "music.haitangw.cc"]
        let clamped = config.clamped
        XCTAssertEqual(clamped.lists["configMirrors"],
                       ["https://raw.githubusercontent.com/a/b.json"])
        XCTAssertEqual(clamped.lists["parserHosts"], ["music.haitangw.cc"])
    }
    func testVersionNeverRollsBack() {
        NativeSourceConfig.resetToDefaults()
        var newer = NativeSourceConfig.defaults
        newer.version = NativeSourceConfig.defaults.version + 5
        newer.save()
        XCTAssertEqual(NativeSourceConfig.current.version, newer.version)
        var older = NativeSourceConfig.defaults
        older.version = NativeSourceConfig.defaults.version
        older.save()
        XCTAssertEqual(NativeSourceConfig.current.version, newer.version)
        NativeSourceConfig.resetToDefaults()
        XCTAssertEqual(NativeSourceConfig.current.version,
                       NativeSourceConfig.defaults.version)
    }
}

final class SameSongMatchingTests: XCTestCase {
    func testFeaturingArtistsSplit() {
        XCTAssertEqual(
            NativeSourceProvider.splitArtists("周杰伦 feat. 温岚"),
            ["周杰伦", "温岚"])
        XCTAssertEqual(
            NativeSourceProvider.splitArtists("A / B、C"),
            ["A", "B", "C"])
    }
    func testDecoratedTitleMatchesPlainTitle() {
        XCTAssertTrue(NativeSourceProvider.sameRecordingTitle(
            candidate: "屋顶 (feat. 温岚)", want: "屋顶", artist: "周杰伦"))
        XCTAssertTrue(NativeSourceProvider.sameRecordingTitle(
            candidate: "江南 - Remastered", want: "江南", artist: "林俊杰"))
        XCTAssertFalse(NativeSourceProvider.sameRecordingTitle(
            candidate: "屋顶二", want: "屋顶", artist: "周杰伦"))
    }
    func testVersionMarkersDistinguishTakes() {
        XCTAssertEqual(
            NativeSourceProvider.versionMarkerSet("屋顶 (Live)"), ["live"])
        XCTAssertTrue(
            NativeSourceProvider.versionMarkerSet("屋顶").isEmpty)
        XCTAssertEqual(
            NativeSourceProvider.versionMarkerSet("江南 伴奏"), ["backing"])
    }
    func testDefaultsCarryCurrentLineConfig() {
        XCTAssertEqual(NativeSourceConfig.defaults.version, 12)
        XCTAssertEqual(
            NativeSourceConfig.defaults.endpoints["parserWy"],
            "https://{host}/music/wy.php")
        XCTAssertEqual(
            NativeSourceConfig.defaults.lists["crossOrder"],
            ["wy", "tx", "kg", "kw"])
        // Mainland parser leads, meting backs up, the
        // blocked mirror sits last.
        XCTAssertEqual(
            NativeSourceConfig.defaults.lists["wyNormalOrder"],
            ["parser", "meting", "mirror"])
        XCTAssertEqual(
            NativeSourceConfig.defaults.endpoints["meting"],
            "https://api.qijieya.cn/meting/")
        XCTAssertTrue(NativeSourceConfig.isAllowedHost("api.qijieya.cn"))
        XCTAssertEqual(NativeSourceConfig.defaults.cacheMinutes, 8)
        XCTAssertEqual(NativeSourceConfig.defaults.matchTier3Seconds, 18)
        XCTAssertEqual(NativeSourceConfig.defaults.resolveBudgetMS, 15000)
    }
    func testCrossRoutesWireAllFourCatalogs() {
        // tx/kg used to be silently dropped from the route
        // table even though the order listed them.
        XCTAssertEqual(
            NativeSourceProvider.crossRouteKeys(
                order: ["wy", "tx", "kg", "kw"], isEnabled: { _ in true }),
            ["wy", "tx", "kg", "kw"])
        XCTAssertEqual(
            NativeSourceProvider.crossRouteKeys(
                order: ["wy", "tx", "kg", "kw", "bogus", "wy"],
                isEnabled: { $0 != "kg" }),
            ["wy", "tx", "kw"])
    }
    func testMatchTiers() {
        func tier(diff: Int?, agrees: Bool = true, exact: Bool = true,
                  title: Bool = true, version: Bool = true) -> Int? {
            NativeSourceProvider.matchTier(
                titleMatches: title, artistAgrees: agrees,
                artistExact: exact, versionMatches: version,
                diffMS: diff, tier1MS: 5000, tier2MS: 8000,
                tier3MS: 18000)
        }
        XCTAssertEqual(tier(diff: 3000), 1)
        XCTAssertEqual(tier(diff: 7000), 2)
        // Tier 3: exact title + exact artist + same version,
        // length up to 18 s apart still counts.
        XCTAssertEqual(tier(diff: 15000), 3)
        XCTAssertEqual(tier(diff: 18000), 3)
        XCTAssertNil(tier(diff: 21000))
        XCTAssertNil(tier(diff: 15000, exact: false))
        XCTAssertNil(tier(diff: 1000, version: false))
        XCTAssertNil(tier(diff: 1000, title: false))
        XCTAssertEqual(tier(diff: nil), 1)
    }
    func testVersionWordBoundaries() {
        // "Alive" is not a live take.
        XCTAssertTrue(
            NativeSourceProvider.versionMarkerSet("Alive").isEmpty)
        XCTAssertEqual(
            NativeSourceProvider.versionMarkerSet("Alive (Live)"),
            ["live"])
        XCTAssertEqual(
            NativeSourceProvider.versionMarkerSet("屋顶 Live版"),
            ["live"])
        XCTAssertTrue(
            NativeSourceProvider.versionMarkerSet("Discovery").isEmpty)
    }
    func testPreviewByPlayableRatio() {
        // 30 s preview at 320k of a 240 s song.
        XCTAssertTrue(NativeSourceProvider.isPreview(
            bytes: 30 * 40_000, streamDurationMS: nil,
            expectedDurationMS: 240_000, declaredKbps: 320))
        // Low-bitrate full song passes.
        XCTAssertFalse(NativeSourceProvider.isPreview(
            bytes: 240 * 8_000, streamDurationMS: nil,
            expectedDurationMS: 240_000, declaredKbps: 64))
        // Stream length far short of the song is a preview.
        XCTAssertTrue(NativeSourceProvider.isPreview(
            bytes: nil, streamDurationMS: 30_000,
            expectedDurationMS: 240_000, declaredKbps: nil))
        // Full lossless passes with no declared rate.
        XCTAssertFalse(NativeSourceProvider.isPreview(
            bytes: 30_000_000, streamDurationMS: 240_000,
            expectedDurationMS: 240_000, declaredKbps: nil))
    }
    func testDurationParsing() {
        XCTAssertEqual(
            NativeSourceProvider.parseDurationMS("5分19秒"), 319_000)
        XCTAssertEqual(
            NativeSourceProvider.parseDurationMS("05:19"), 319_000)
        XCTAssertEqual(
            NativeSourceProvider.parseDurationMS("1:02:03"), 3_723_000)
        XCTAssertEqual(
            NativeSourceProvider.parseDurationMS("319"), 319_000)
        XCTAssertNil(NativeSourceProvider.parseDurationMS(""))
    }
    func testBelowLevelFloorCatchesPreviewStubs() {
        // KuWo lossless stub: 1.62 MB against a 4-minute song.
        XCTAssertTrue(NativeSourceProvider.belowLevelFloor(
            bytes: 1.62 * 1024 * 1024, streamDurationMS: nil,
            expectedDurationMS: 240_000, level: "lossless"))
        // KuGou hq at 48 kbps with no duration field.
        XCTAssertTrue(NativeSourceProvider.belowLevelFloor(
            bytes: 240 * 6_000, streamDurationMS: nil,
            expectedDurationMS: 240_000, level: "hq"))
        // Real lossless and real 320k pass.
        XCTAssertFalse(NativeSourceProvider.belowLevelFloor(
            bytes: 30_000_000, streamDurationMS: nil,
            expectedDurationMS: 240_000, level: "lossless"))
        XCTAssertFalse(NativeSourceProvider.belowLevelFloor(
            bytes: 240 * 40_000, streamDurationMS: nil,
            expectedDurationMS: 240_000, level: "hq"))
        // Standard tier has no floor beyond the preview rule.
        XCTAssertFalse(NativeSourceProvider.belowLevelFloor(
            bytes: 240 * 8_000, streamDurationMS: nil,
            expectedDurationMS: 240_000, level: "standard"))
    }
    func testRouteCapability() {
        // The 320k-ceiling backup never leads a lossless race.
        XCTAssertFalse(
            NativeSourceProvider.routeCanServe("meting", token: "flac"))
        XCTAssertTrue(
            NativeSourceProvider.routeCanServe("meting", token: "320k"))
        XCTAssertTrue(
            NativeSourceProvider.routeCanServe("parser", token: "master"))
    }
}

final class SmartAudioEngineTests: XCTestCase {
    func testQualityLadderNeverExceedsPickedTier() {
        XCTAssertEqual(
            SmartAudioEngine.qualityLadder(from: .lossless),
            [.lossless, .high, .standard])
        XCTAssertEqual(
            SmartAudioEngine.qualityLadder(from: .standard), [.standard])
    }
    func testRecoveryStepsDownAfterFirstAttempt() {
        XCTAssertEqual(
            SmartAudioEngine.recoveryQuality(picked: .master, attempt: 1),
            .master)
        // Second recovery jumps to 320k; third to 128k.
        XCTAssertEqual(
            SmartAudioEngine.recoveryQuality(picked: .master, attempt: 2),
            .high)
        XCTAssertEqual(
            SmartAudioEngine.recoveryQuality(picked: .master, attempt: 3),
            .standard)
        XCTAssertEqual(
            SmartAudioEngine.recoveryQuality(picked: .high, attempt: 9),
            .standard)
    }
    func testFallbackLadderDeduplicatesLosslessGroup() {
        // Master / Hi-Res / lossless ask for the same stream:
        // one attempt, then 320k, then 128k.
        XCTAssertEqual(
            SmartAudioEngine.fallbackLadder(from: .master),
            [.master, .high, .standard])
        XCTAssertEqual(
            SmartAudioEngine.fallbackLadder(from: .hires),
            [.hires, .high, .standard])
        XCTAssertEqual(
            SmartAudioEngine.fallbackLadder(from: .lossless),
            [.lossless, .high, .standard])
        XCTAssertEqual(
            SmartAudioEngine.fallbackLadder(from: .high),
            [.high, .standard])
        XCTAssertEqual(
            SmartAudioEngine.fallbackLadder(from: .standard),
            [.standard])
    }
    func testBufferAndStallPolicy() {
        XCTAssertGreaterThan(
            SmartAudioEngine.bufferSeconds(
                quality: .master, recoveryAttempts: 0),
            SmartAudioEngine.bufferSeconds(
                quality: .standard, recoveryAttempts: 0))
        XCTAssertLessThanOrEqual(
            SmartAudioEngine.bufferSeconds(
                quality: .master, recoveryAttempts: 9), 16)
        XCTAssertLessThan(
            SmartAudioEngine.stallThresholds(recoveryAttempts: 1).recover,
            SmartAudioEngine.stallThresholds(recoveryAttempts: 0).recover)
    }
    func testPrefetchNeedsBufferHeadroom() {
        XCTAssertTrue(SmartAudioEngine.shouldPrefetch(
            remainingSeconds: 60, bufferedAheadSeconds: 20,
            quality: .lossless))
        XCTAssertFalse(SmartAudioEngine.shouldPrefetch(
            remainingSeconds: 60, bufferedAheadSeconds: 5,
            quality: .lossless))
        XCTAssertFalse(SmartAudioEngine.shouldPrefetch(
            remainingSeconds: 300, bufferedAheadSeconds: 60,
            quality: .lossless))
    }
    func testLineHealthLearnsAndOrders() {
        let store = LineHealthStore()
        store.reset()
        for _ in 0..<6 {
            store.record(line: "wy", success: false, latencyMS: nil)
            store.record(line: "tx", success: true, latencyMS: 400)
        }
        XCTAssertLessThan(store.score(line: "wy"), store.score(line: "tx"))
        XCTAssertEqual(store.ordered(["wy", "tx"]).first, "tx")
        XCTAssertEqual(store.score(line: "unknown"), 0.5)
        store.reset()
    }
}

final class LineConfigSignatureTests: XCTestCase {
    // Fixture signed with the publisher key; the signature is
    // public data, the private key is not in the repository.
    private let payload = "eyJjb2RlIjoyMDAsImNvbmZpZyI6eyJ2ZXJzaW9uIjo4fSwib2siOnRydWUsInNvdXJjZXMiOlsid3kiXX0="
    private let signature = "ZBEN577qTM6eqnXiMpm9AVr/avcqCVUZctB0TbHT710uoUNjkxDg0nMI3Hqh/G1wENUefJMP/IteTMwU/gi1CA=="

    private func envelope(payload: String, signature: String,
                          keyID: String = LineConfigSignature.keyID)
        -> [String: Any] {
        ["alg": "Ed25519", "keyID": keyID,
         "payload": payload, "signature": signature]
    }

    func testSignedPayloadAccepted() {
        let document = LineConfigSignature.verifiedDocument(
            from: envelope(payload: payload, signature: signature))
        XCTAssertNotNil(document)
        XCTAssertEqual((document?["config"] as? [String: Any])?["version"]
                       as? NSNumber, 8)
    }
    func testOneByteTamperRejected() {
        var bytes = Data(base64Encoded: payload)!
        bytes[10] ^= 1
        let tampered = bytes.base64EncodedString()
        XCTAssertNil(LineConfigSignature.verifiedDocument(
            from: envelope(payload: tampered, signature: signature)))
    }
    func testUnsignedAndWrongKeyRejected() {
        XCTAssertNil(LineConfigSignature.verifiedDocument(
            from: ["code": 200, "ok": true, "sources": ["wy"],
                   "config": ["version": 8]]))
        XCTAssertNil(LineConfigSignature.verifiedDocument(
            from: envelope(payload: payload, signature: signature,
                           keyID: "0000000000000000")))
        XCTAssertFalse(LineConfigSignature.verify(
            payload: Data(payload.utf8), signatureBase64: "AAAA"))
    }
}

final class ATSUpgradeTests: XCTestCase {
    func testHttpUpgradedToHttps() {
        let url = URL(string: "http://music.example.com/a.mp3?x=1")!
        XCTAssertEqual(url.httpsUpgraded.absoluteString,
                       "https://music.example.com/a.mp3?x=1")
        XCTAssertTrue(url.httpsUpgraded.isLoadableNetworkURL)
    }
    func testHttpsAndFileUnchanged() {
        let https = URL(string: "https://music.example.com/a.mp3")!
        XCTAssertEqual(https.httpsUpgraded, https)
        let file = URL(fileURLWithPath: "/tmp/a.mp3")
        XCTAssertEqual(file.httpsUpgraded, file)
        XCTAssertFalse(file.isLoadableNetworkURL)
    }
}

final class DiagnosticsSanitizerTests: XCTestCase {
    func testSanitizerStripsURLsAndTokens() {
        let raw = "播放失败 https://cdn.example.com/a.mp3?token=abcdef0123456789abcdef0123456789 超时"
        let clean = SodaDiagnostics.sanitized(raw)
        XCTAssertFalse(clean.contains("https://"))
        XCTAssertFalse(clean.contains("token="))
        XCTAssertFalse(clean.contains("abcdef0123456789"))
        XCTAssertTrue(clean.contains("播放失败"))
    }
    func testSanitizerKeepsPlainMessage() {
        XCTAssertEqual(SodaDiagnostics.sanitized("线路超时"), "线路超时")
    }
}

final class LyricsPresentationTests: XCTestCase {
    func testSixStylesMapToSixLayouts() {
        let mapped = PlayerStyle.allCases.map(\.lyricsPresentation)
        XCTAssertEqual(mapped.count, 6)
        XCTAssertEqual(Set(mapped.map(\.rawValue)).count, 6)
        XCTAssertEqual(PlayerStyle.fullscreen.lyricsPresentation, .karaoke)
    }
    func testEstimatedLRCWordsAreNotKaraokeTiming() {
        let lyrics = SodaLyricsParser.parse(lrc: "[00:01.00]你好世界", yrc: "", translation: "")
        XCTAssertEqual(lyrics.lines.first?.hasWordTiming, false)
    }
    func testYRCWordsAreRealTiming() {
        let yrc = "[1000,2000](1000,1000,0)你好(2000,1000,0)世界"
        let lyrics = SodaLyricsParser.parse(lrc: "", yrc: yrc, translation: "")
        XCTAssertEqual(lyrics.lines.first?.hasWordTiming, true)
        XCTAssertEqual(lyrics.lines.first?.words?.count, 2)
    }
}

final class LyricsUI21Tests: XCTestCase {
    func testSixLayoutsStructurallyDistinct() {
        let styles = LyricsPresentationStyle.allCases
        XCTAssertEqual(Set(styles.map(\.layoutKind)).count, 6)
        // Every player style names its own lyric feature;
        // no two styles present as the same thing.
        XCTAssertEqual(Set(PlayerStyle.allCases.map(\.lyricFeature)).count, 6)
        XCTAssertTrue(PlayerStyle.allCases.allSatisfy {
            !$0.lyricFeature.isEmpty
        })
        XCTAssertEqual(styles.filter(\.showsTimelineRail), [.turntable])
        XCTAssertEqual(styles.filter(\.showsTrackNumber), [.vinyl])
        XCTAssertEqual(styles.filter(\.showsGlassCard), [.glass])
        XCTAssertEqual(styles.filter(\.showsLeadingMark), [.classic])
        XCTAssertEqual(styles.filter(\.showsTimeMark), [.poster])
        XCTAssertEqual(styles.filter(\.showsProgressBar), [.karaoke])
    }
    func testLRCSyncAndReset() {
        let lyrics = SodaLyricsParser.parse(
            lrc: "[00:01.00]第一句\n[00:05.00]第二句", yrc: "", translation: "")
        XCTAssertEqual(lyrics.activeIndex(at: 0), nil)
        XCTAssertEqual(lyrics.activeIndex(at: 2), 0)
        XCTAssertEqual(lyrics.activeIndex(at: 6), 1)
        XCTAssertTrue(SodaLyrics().isEmpty)
        XCTAssertNil(SodaLyrics().activeIndex(at: 10))
    }
    func testInterludeAndInstrumental() {
        let lyrics = SodaLyricsParser.parse(
            lrc: "[00:10.00]开始", yrc: "", translation: "")
        XCTAssertEqual(lyrics.interludeBefore(lineAt: 0)?.isPrelude, true)
        let inst = SodaLyricsParser.parse(
            lrc: "[00:01.00]纯音乐，请欣赏", yrc: "", translation: "")
        XCTAssertTrue(inst.isInstrumental)
    }
    func testTranslationAndRomajiPairing() {
        let lyrics = SodaLyricsParser.parse(
            lrc: "[00:01.00]hello", yrc: "",
            translation: "[00:01.20]你好", romaji: "[00:01.10]haro")
        XCTAssertEqual(lyrics.lines.first?.translation, "你好")
        XCTAssertEqual(lyrics.lines.first?.romaji, "haro")
    }
    func testLongAndEmptyLines() {
        let long = String(repeating: "长", count: 200)
        let lyrics = SodaLyricsParser.parse(
            lrc: "[00:01.00]\(long)\n[00:03.00]\n[00:05.00]尾", yrc: "", translation: "")
        XCTAssertEqual(lyrics.lines.first?.text.count, 200)
        XCTAssertTrue(lyrics.lines.allSatisfy { !$0.text.isEmpty })
    }
    func testDynamicTypeStacksWithAppScale() {
        let base = LyricsView.lyricFontSize(containerWidth: 390, appScale: 1, dynamicFactor: 1)
        let bigger = LyricsView.lyricFontSize(containerWidth: 390, appScale: 1, dynamicFactor: 1.5)
        let appBigger = LyricsView.lyricFontSize(containerWidth: 390, appScale: 1.6, dynamicFactor: 1)
        XCTAssertGreaterThan(bigger, base)
        XCTAssertGreaterThan(appBigger, base)
        XCTAssertLessThanOrEqual(
            LyricsView.lyricFontSize(containerWidth: 390, appScale: 1.6, dynamicFactor: 3), 96)
    }
    func testContainerWidthLayout() {
        XCTAssertLessThan(SodaLayout.heroSide(forContainerWidth: 320), 320)
        XCTAssertEqual(SodaLayout.heroSide(forContainerWidth: 1024), 340)
        XCTAssertLessThan(SodaLayout.posterWidth(forContainerWidth: 320), 300)
        XCTAssertEqual(SodaLayout.posterWidth(forContainerWidth: 1024), 300)
        XCTAssertGreaterThan(SodaLayout.inset(forContainerWidth: 1024),
                             SodaLayout.inset(forContainerWidth: 320))
    }
}

final class SodaUI30Tests: XCTestCase {
    func testReduceMotionAlwaysWins() {
        for kind in [SodaMotion.Kind.theme, .standard, .emphasis, .press] {
            XCTAssertNil(SodaMotion.animation(reduceMotion: true, kind: kind))
            XCTAssertNotNil(SodaMotion.animation(reduceMotion: false, kind: kind))
        }
        XCTAssertEqual(SodaMotion.pressedScale(reduceMotion: true, isPressed: true), 1)
        XCTAssertLessThan(SodaMotion.pressedScale(reduceMotion: false, isPressed: true), 1)
        XCTAssertEqual(SodaMotion.pressedScale(reduceMotion: false, isPressed: false), 1)
    }
    func testMotionDurationsStayInFamily() {
        XCTAssertLessThan(SodaMotion.Kind.press.duration,
                          SodaMotion.Kind.standard.duration)
        XCTAssertLessThan(SodaMotion.Kind.standard.duration,
                          SodaMotion.Kind.theme.duration)
        XCTAssertLessThan(SodaMotion.Kind.theme.duration,
                          SodaMotion.Kind.emphasis.duration)
    }
    func testWideLayoutColumn() {
        XCTAssertEqual(SodaLayout.contentMaxWidth(isRegularWidth: false), 680)
        XCTAssertGreaterThan(SodaLayout.contentMaxWidth(isRegularWidth: true), 680)
        XCTAssertFalse(SodaLayout.isWide(containerWidth: 390))
        XCTAssertTrue(SodaLayout.isWide(containerWidth: 1024))
    }
    func testGridColumnsGrowWithWidth() {
        XCTAssertEqual(SodaLayout.gridColumnCount(containerWidth: 350), 2)
        XCTAssertGreaterThan(SodaLayout.gridColumnCount(containerWidth: 900), 2)
        XCTAssertLessThanOrEqual(SodaLayout.gridColumnCount(containerWidth: 4000), 6)
        XCTAssertEqual(SodaLayout.gridColumnCount(containerWidth: 0), 2)
    }
    func testArtworkRadiusScalesWithSize() {
        XCTAssertEqual(SodaLayout.artworkRadius(forSize: 30), 10)
        XCTAssertEqual(SodaLayout.artworkRadius(forSize: 52), 10)
        XCTAssertEqual(SodaLayout.artworkRadius(forSize: 118), 18)
        XCTAssertEqual(SodaLayout.artworkRadius(forSize: 340), SodaRadius.cover)
    }
    func testProgressClamp() {
        XCTAssertEqual(SodaProgressBar.clamped(-0.5), 0)
        XCTAssertEqual(SodaProgressBar.clamped(0.42), 0.42, accuracy: 0.0001)
        XCTAssertEqual(SodaProgressBar.clamped(1.7), 1)
        XCTAssertEqual(SodaProgressBar.clamped(.nan), 0)
        XCTAssertEqual(SodaProgressBar.clamped(.infinity), 0)
    }
    func testSearchFieldCapsAndDetectsBlank() {
        let long = String(repeating: "歌", count: 240)
        XCTAssertEqual(SodaSearchField.capped(long).count,
                       SodaSearchField.maxQueryLength)
        XCTAssertEqual(SodaSearchField.capped("晴天"), "晴天")
        XCTAssertFalse(SodaSearchField.isSearchable("   "))
        XCTAssertTrue(SodaSearchField.isSearchable(" 晴天 "))
    }
    func testSegmentedSelectionClamps() {
        XCTAssertEqual(SodaSegmentedControl.clampedSelection(-1, count: 4), 0)
        XCTAssertEqual(SodaSegmentedControl.clampedSelection(2, count: 4), 2)
        XCTAssertEqual(SodaSegmentedControl.clampedSelection(9, count: 4), 3)
        XCTAssertEqual(SodaSegmentedControl.clampedSelection(1, count: 0), 0)
    }
    func testCoverCacheCostIsTruePixels() {
        XCTAssertEqual(CoverCache.cost(pixelWidth: 100, pixelHeight: 100), 40_000)
        XCTAssertEqual(CoverCache.cost(pixelWidth: 0, pixelHeight: 100), 1)
        XCTAssertGreaterThan(CoverCache.memoryByteLimit, 0)
        XCTAssertLessThanOrEqual(CoverCache.memoryByteLimit, 48 * 1024 * 1024)
        XCTAssertLessThanOrEqual(CoverCache.memoryCountLimit, 120)
    }
    func testLyricGradingFlattensWhenBrowsing() {
        XCTAssertEqual(LyricsPresentationStyle.inactiveOpacity(
            distance: 3, browsing: true, increasedContrast: false), 0.72)
        XCTAssertEqual(LyricsPresentationStyle.inactiveOpacity(
            distance: -2, browsing: false, increasedContrast: false), 0.30)
        XCTAssertGreaterThan(LyricsPresentationStyle.inactiveOpacity(
            distance: 1, browsing: false, increasedContrast: false),
            LyricsPresentationStyle.inactiveOpacity(
                distance: 4, browsing: false, increasedContrast: false))
    }
    func testLyricBlurCapsAndAccessibility() {
        XCTAssertEqual(LyricsPresentationStyle.inactiveBlur(
            distance: 1, browsing: false, increasedContrast: false,
            reduceTransparency: false), 0.6, accuracy: 0.0001)
        XCTAssertEqual(LyricsPresentationStyle.inactiveBlur(
            distance: 9, browsing: false, increasedContrast: false,
            reduceTransparency: false), 0)
        XCTAssertEqual(LyricsPresentationStyle.inactiveBlur(
            distance: 1, browsing: false, increasedContrast: false,
            reduceTransparency: true), 0)
        XCTAssertLessThanOrEqual(LyricsPresentationStyle.inactiveBlur(
            distance: 4, browsing: false, increasedContrast: false,
            reduceTransparency: false), 2.4)
    }
    func testSheetSizesHaveRestingDetents() {
        XCTAssertTrue(SodaSheetSize.compact.detents.contains(.large))
        XCTAssertTrue(SodaSheetSize.medium.detents.contains(.medium))
        XCTAssertEqual(SodaSheetSize.large.detents, [.large])
        XCTAssertLessThan(SodaLayout.sheetDetentHeights[0],
                          SodaLayout.sheetDetentHeights[1])
    }
    func testButtonKindsFilledOnlyPrimaryAndDestructive() {
        XCTAssertTrue(SodaButtonKind.primary.isFilled)
        XCTAssertTrue(SodaButtonKind.destructive.isFilled)
        XCTAssertFalse(SodaButtonKind.secondary.isFilled)
        XCTAssertFalse(SodaButtonKind.ghost.isFilled)
    }
    func testTouchTargetsMeetMinimum() {
        XCTAssertGreaterThanOrEqual(SodaLayout.touchTarget, 44)
        XCTAssertGreaterThanOrEqual(SodaLayout.rowHeight, SodaLayout.touchTarget)
    }
}

final class SodaThemeTests: XCTestCase {
    private func isolatedDefaults() -> UserDefaults {
        let name = "soda-theme-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    func testTwelvePresetsWithUniqueIDsAndNames() {
        XCTAssertEqual(SodaThemes.all.count, 12)
        XCTAssertEqual(Set(SodaThemes.all.map(\.id)).count, 12)
        XCTAssertEqual(Set(SodaThemes.all.map(\.name)).count, 12)
        XCTAssertEqual(SodaThemes.all.first?.name, "奶油汽水")
        XCTAssertEqual(SodaThemes.all.last?.name, "石墨金")
        // Every theme has a light and a dark palette.
        XCTAssertEqual(SodaThemes.allPalettes.count, 24)
        for theme in SodaThemes.all {
            XCTAssertFalse(theme.light.isDark, theme.id)
            XCTAssertTrue(theme.dark.isDark, theme.id)
            XCTAssertEqual(theme.light.id, theme.id)
            XCTAssertEqual(theme.dark.id, theme.id)
        }
    }

    func testDefaultSelectionFollowsSystem() {
        let store = ThemeStore(defaults: isolatedDefaults())
        XCTAssertEqual(store.selection, "cream")
        XCTAssertEqual(store.appearance, ThemeStore.systemSelection)
        store.systemIsDark = false
        XCTAssertEqual(store.palette.id, "cream")
        XCTAssertFalse(store.palette.isDark)
        XCTAssertEqual(store.preferredScheme, .light)
        store.systemIsDark = true
        XCTAssertEqual(store.palette.id, "cream")
        XCTAssertTrue(store.palette.isDark)
        XCTAssertEqual(store.preferredScheme, .dark)
    }

    func testEveryThemeFollowsSystemAndFixedModes() {
        let store = ThemeStore(defaults: isolatedDefaults())
        for theme in SodaThemes.all {
            store.select(theme)
            store.setAppearance(ThemeStore.systemSelection)
            store.systemIsDark = true
            XCTAssertTrue(store.palette.isDark, theme.id)
            XCTAssertEqual(store.palette.id, theme.id)
            store.systemIsDark = false
            XCTAssertFalse(store.palette.isDark, theme.id)
            store.setAppearance("dark")
            XCTAssertTrue(store.palette.isDark, theme.id)
            store.setAppearance("light")
            XCTAssertFalse(store.palette.isDark, theme.id)
        }
    }

    func testLegacyPickedThemeKeepsItsScheme() {
        // A theme picked before themes had both schemes fixed
        // the scheme; upgrading must not flip it overnight.
        let defaults = isolatedDefaults()
        defaults.set("sakura", forKey: ThemeStore.selectionKey)
        let store = ThemeStore(defaults: defaults)
        store.systemIsDark = true
        XCTAssertEqual(store.appearance, "light")
        XCTAssertFalse(store.palette.isDark)
        defaults.set("deep-sea", forKey: ThemeStore.selectionKey)
        defaults.removeObject(forKey: ThemeStore.appearanceKey)
        let dark = ThemeStore(defaults: defaults)
        dark.systemIsDark = false
        XCTAssertEqual(dark.appearance, "dark")
        XCTAssertTrue(dark.palette.isDark)
    }

    func testPickedThemeKeepsAppearanceChoice() {
        let store = ThemeStore(defaults: isolatedDefaults())
        store.setAppearance("dark")
        store.select(SodaThemes.all[7]) // 深海夜蓝
        XCTAssertEqual(store.palette.name, "深海夜蓝")
        XCTAssertEqual(store.preferredScheme, .dark)
        store.select(SodaThemes.all[3]) // 樱花粉也有深色
        XCTAssertEqual(store.palette.name, "樱花粉")
        XCTAssertTrue(store.palette.isDark)
        XCTAssertEqual(store.preferredScheme, .dark)
    }

    func testBackToSystemAfterPickedThemeFollowsDevice() {
        // Regression: picking a light theme forced the window
        // light, and returning to "follow system" then read
        // that forced scheme as the system's, sticking the
        // app light on a dark device. The scheme is now
        // always the palette's own, and the device scheme is
        // read from the screen traits, never the window.
        let store = ThemeStore(defaults: isolatedDefaults())
        store.systemIsDark = true
        store.select(SodaThemes.all[3]) // 樱花粉
        store.setAppearance("light")
        XCTAssertEqual(store.preferredScheme, .light)
        store.selectSystem()
        XCTAssertEqual(store.palette.id, "sakura")
        XCTAssertTrue(store.palette.isDark)
        XCTAssertEqual(store.preferredScheme, .dark)
        store.systemIsDark = false
        XCTAssertFalse(store.palette.isDark)
        XCTAssertEqual(store.preferredScheme, .light)
    }

    func testCustomColoursPersist() {
        let defaults = isolatedDefaults()
        let store = ThemeStore(defaults: defaults)
        store.setCustomAccent(Color(red: 0.1, green: 0.5, blue: 0.9))
        store.setCustomBackground(Color(red: 0.05, green: 0.05, blue: 0.1))
        XCTAssertEqual(store.selection, ThemeStore.customSelection)
        XCTAssertTrue(store.palette.isDark)
        let reopened = ThemeStore(defaults: defaults)
        XCTAssertEqual(reopened.selection, ThemeStore.customSelection)
        XCTAssertEqual(reopened.customAccentHex, store.customAccentHex)
        XCTAssertEqual(reopened.customBackgroundHex,
                       store.customBackgroundHex)
        XCTAssertEqual(reopened.palette.accentRGB,
                       store.palette.accentRGB)
    }

    func testCustomLightBackgroundDerivesDarkText() {
        let palette = SodaThemes.custom(accentHex: "12A150",
                                        backgroundHex: "EEF8F0")
        XCTAssertFalse(palette.isDark)
        XCTAssertLessThan(palette.textRGB.luminance, 0.2)
        XCTAssertGreaterThan(palette.cardRGB.luminance, 0.8)
    }

    func testHexRoundTripAndInvalidFallback() {
        XCTAssertEqual(SodaRGB(hex: "D94B43").hex, "D94B43")
        XCTAssertEqual(SodaRGB(hex: "#0e7fa8").hex, "0E7FA8")
        XCTAssertNil(SodaRGB.parse("not-a-colour"))
        let fallback = SodaThemes.custom(accentHex: "junk",
                                         backgroundHex: "junk")
        XCTAssertEqual(fallback.accentRGB, SodaThemes.cream.accentRGB)
        XCTAssertEqual(fallback.backgroundRGB,
                       SodaThemes.cream.backgroundRGB)
    }

    func testUnknownSelectionFallsBackToSystemPair() {
        let defaults = isolatedDefaults()
        defaults.set("no-such-theme", forKey: ThemeStore.selectionKey)
        let store = ThemeStore(defaults: defaults)
        store.systemIsDark = true
        XCTAssertEqual(store.palette.id, "cream")
        XCTAssertTrue(store.palette.isDark)
    }
}

// MARK: - Soda 4.0

final class EQSnapshotTests: XCTestCase {
    func testPresetPublishesCompleteSnapshot() {
        let state = EQState()
        XCTAssertEqual(state.currentSnapshot, .flat)
        state.set(.rock)
        let snapshot = state.currentSnapshot
        XCTAssertEqual(snapshot.gains, EQPreset.rock.gains)
        XCTAssertEqual(snapshot.makeup, 0.9, accuracy: 0.0001)
        XCTAssertEqual(snapshot.version, 1)
        state.set(.off)
        XCTAssertEqual(state.currentSnapshot.gains, [0, 0, 0, 0, 0])
        XCTAssertEqual(state.currentSnapshot.makeup, 1, accuracy: 0.0001)
        XCTAssertEqual(state.currentSnapshot.version, 2)
    }

    func testTenPresetsFiveBands() {
        XCTAssertEqual(EQPreset.allCases.count, 10)
        for preset in EQPreset.allCases {
            XCTAssertEqual(preset.gains.count, 5, preset.rawValue)
            XCTAssertTrue(preset.gains.allSatisfy { $0.isFinite })
        }
    }

    func testSnapshotSanitizesAbnormalValues() {
        let snapshot = EQSnapshot.sanitized(
            gains: [.nan, .infinity, -100, 100, 3], makeup: .nan, version: 7)
        XCTAssertEqual(snapshot.gains, [0, 0, -12, 12, 3])
        XCTAssertEqual(snapshot.makeup, 1, accuracy: 0.0001)
        XCTAssertEqual(snapshot.version, 7)
        let short = EQSnapshot.sanitized(gains: [2], makeup: 5, version: 0)
        XCTAssertEqual(short.gains, [2, 0, 0, 0, 0])
        XCTAssertEqual(short.makeup, 1, accuracy: 0.0001)
    }

    func testConcurrentPublishAndReadNeverTears() {
        // Writers publish whole presets; readers must only ever
        // see one preset's gains with that preset's makeup.
        let state = EQState()
        let presets = EQPreset.allCases
        DispatchQueue.concurrentPerform(iterations: 400) { index in
            if index % 2 == 0 {
                state.set(presets[index % presets.count])
            } else if let snapshot = state.snapshot() {
                XCTAssertEqual(snapshot.gains.count, 5)
                let matches = presets.contains {
                    $0.gains == snapshot.gains
                        && ($0 == .off) == (snapshot.makeup == 1)
                }
                XCTAssertTrue(matches, "torn snapshot: \(snapshot)")
            }
        }
    }
}

final class SodaThemeContrastTests: XCTestCase {
    func testEveryPresetMeetsContrastFloors() {
        for palette in SodaThemes.allPalettes {
            XCTAssertGreaterThanOrEqual(
                palette.textRGB.contrastRatio(with: palette.backgroundRGB),
                4.5, palette.id)
            XCTAssertGreaterThanOrEqual(
                palette.textRGB.contrastRatio(with: palette.cardRGB),
                4.5, palette.id)
            XCTAssertGreaterThanOrEqual(
                palette.secondaryRGB.contrastRatio(
                    with: palette.backgroundRGB),
                3.5, palette.id)
            // Text on an accent fill and accent as small text.
            XCTAssertGreaterThanOrEqual(
                palette.onAccentRGB.contrastRatio(with: palette.accentRGB),
                4.5, palette.id)
            XCTAssertGreaterThanOrEqual(
                palette.accentTextRGB.contrastRatio(
                    with: palette.backgroundRGB),
                4.5, palette.id)
            XCTAssertGreaterThanOrEqual(
                palette.accentTextRGB.contrastRatio(with: palette.cardRGB),
                4.5, palette.id)
            XCTAssertGreaterThanOrEqual(
                palette.accentTextRGB.contrastRatio(
                    with: palette.selectedRGB),
                4.5, palette.id)
            XCTAssertGreaterThanOrEqual(
                palette.textRGB.contrastRatio(with: palette.selectedRGB),
                4.5, palette.id)
        }
    }

    func testCustomMidToneBackgroundStaysReadable() {
        for background in ["737373", "8A8A8A", "5A5A5A", "B0B0B0",
                           "2E4A3A", "C9A227"] {
            let palette = SodaThemes.custom(accentHex: "E75480",
                                            backgroundHex: background)
            XCTAssertGreaterThanOrEqual(
                palette.textRGB.contrastRatio(with: palette.backgroundRGB),
                4.5, background)
            XCTAssertGreaterThanOrEqual(
                palette.textRGB.contrastRatio(with: palette.cardRGB),
                4.5, background)
            XCTAssertGreaterThanOrEqual(
                palette.secondaryRGB.contrastRatio(
                    with: palette.backgroundRGB),
                4.5, background)
            XCTAssertGreaterThanOrEqual(
                palette.onAccentRGB.contrastRatio(with: palette.accentRGB),
                4.5, background)
        }
    }

    func testUnknownStoredSelectionNormalizesToSystem() {
        let name = "soda-theme-migration-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        defaults.set("removed-theme", forKey: ThemeStore.selectionKey)
        defaults.set("not-hex", forKey: ThemeStore.customAccentKey)
        defaults.set("#12a150", forKey: ThemeStore.customBackgroundKey)
        let store = ThemeStore(defaults: defaults)
        XCTAssertEqual(store.selection, "cream")
        XCTAssertEqual(store.appearance, ThemeStore.systemSelection)
        XCTAssertEqual(store.customAccentHex,
                       SodaThemes.cream.accentRGB.hex)
        XCTAssertEqual(store.customBackgroundHex, "12A150")
        // A valid stored choice survives untouched.
        defaults.set("sakura", forKey: ThemeStore.selectionKey)
        XCTAssertEqual(ThemeStore(defaults: defaults).selection, "sakura")
        defaults.removePersistentDomain(forName: name)
    }
}

final class LyricsBackgroundAndTimingTests: XCTestCase {
    func testParenthesisedHarmonyIsBackgroundAndDoesNotStealHighlight() {
        let lyrics = SodaLyricsParser.parse(
            lrc: "[00:01.00]主唱一句\n[00:01.20]（和声）\n[00:05.00]下一句",
            yrc: "", translation: "")
        XCTAssertEqual(lyrics.lines.count, 3)
        XCTAssertFalse(lyrics.lines[0].isBackground)
        XCTAssertTrue(lyrics.lines[1].isBackground)
        XCTAssertEqual(lyrics.activeIndex(at: 2), 0)
        XCTAssertEqual(lyrics.activeIndex(at: 6), 2)
    }

    func testLoneParenthesisedLineStaysMain() {
        let lyrics = SodaLyricsParser.parse(
            lrc: "[00:01.00]（只有这一句）", yrc: "", translation: "")
        XCTAssertEqual(lyrics.lines.first?.isBackground, false)
        XCTAssertEqual(lyrics.activeIndex(at: 2), 0)
    }

    func testSameTimestampLinesKeepFirstMain() {
        let lyrics = SodaLyricsParser.parse(
            lrc: "[00:01.00]第一句\n[00:01.00]同时间第二句\n[00:04.00]第三句",
            yrc: "", translation: "")
        XCTAssertEqual(lyrics.activeIndex(at: 2), 0)
        XCTAssertEqual(lyrics.activeIndex(at: 5), 2)
    }

    func testBackgroundBeforeMainAtSameTimestamp() {
        var lyrics = SodaLyrics()
        lyrics.lines = [
            SodaLyricLine(id: 0, time: 1, end: 3, text: "（和声）",
                          isBackground: true),
            SodaLyricLine(id: 1, time: 1, end: 4, text: "主唱"),
        ]
        XCTAssertEqual(lyrics.activeIndex(at: 2), 1)
    }

    func testOffsetTagKeepsWordTiming() {
        let yrc = "[2000,2000](2000,1000,0)你好(3000,1000,0)世界"
        let lyrics = SodaLyricsParser.parse(
            lrc: "[offset:500]\n[00:02.00]你好世界",
            yrc: yrc, translation: "")
        XCTAssertEqual(lyrics.lines.first?.hasWordTiming, true)
        XCTAssertEqual(lyrics.lines.first?.time ?? -1, 1.5, accuracy: 0.001)
        XCTAssertEqual(lyrics.lines.first?.words?.first?.start ?? -1,
                       1.5, accuracy: 0.001)
    }

    func testRomajiPairsOneToOne() {
        let lyrics = SodaLyricsParser.parse(
            lrc: "[00:01.00]一\n[00:01.40]二",
            yrc: "", translation: "",
            romaji: "[00:01.20]ichi")
        let paired = lyrics.lines.compactMap(\.romaji)
        XCTAssertEqual(paired.count, 1)
    }

    func testNegativeAndCorruptTimestampsDropped() {
        let lyrics = SodaLyricsParser.parse(
            lrc: "[-01:00.00]负时间\n[00:02.00]正常\n[99:99.00]太远",
            yrc: "", translation: "")
        XCTAssertEqual(lyrics.lines.map(\.text), ["正常"])
    }
}

final class SearchErrorClassificationTests: XCTestCase {
    func testURLErrorClassification() {
        XCTAssertEqual(
            (SodaError.from(URLError(.timedOut)) as? SodaError),
            .timeout)
        XCTAssertEqual(
            (SodaError.from(URLError(.notConnectedToInternet))
                as? SodaError),
            .offline)
        XCTAssertEqual(
            (SodaError.from(URLError(.cannotFindHost)) as? SodaError),
            .offline)
        XCTAssertTrue(
            SodaError.from(URLError(.cancelled)) is CancellationError)
        XCTAssertTrue(
            SodaError.from(CancellationError()) is CancellationError)
        XCTAssertEqual(
            (SodaError.from(SodaError.server(503)) as? SodaError),
            .server(503))
    }

    func testFailureLabelsAreUserFacing() {
        XCTAssertEqual(SodaError.offline.failureLabel, "网络不可用")
        XCTAssertEqual(SodaError.timeout.failureLabel, "请求超时")
        XCTAssertEqual(SodaError.server(500).failureLabel, "服务暂时不可用")
        XCTAssertEqual(SodaError.invalidData.failureLabel, "数据无法识别")
    }
}

final class DataMigrationRecoveryTests: XCTestCase {
    func testOldSongJSONWithoutNewerFields() throws {
        let data = Data(
            #"{"name":"旧歌","artist":"歌手","platform":"netease","handle":"42"}"#.utf8)
        let song = try JSONDecoder().decode(Song.self, from: data)
        XCTAssertEqual(song.name, "旧歌")
        XCTAssertNil(song.mediaMid)
        XCTAssertNil(song.localFile)
    }

    func testUnknownPlatformFallsBackToLocal() throws {
        let data = Data(
            #"{"name":"a","artist":"b","platform":"gone","handle":"1"}"#.utf8)
        let song = try JSONDecoder().decode(Song.self, from: data)
        XCTAssertEqual(song.platform, .local)
    }

    func testOldPlaylistJSONWithoutCoverFields() throws {
        let data = Data(
            #"{"name":"旧歌单","songs":[{"name":"a","artist":"b","platform":"local","handle":"1"}]}"#.utf8)
        let playlist = try JSONDecoder().decode(Playlist.self, from: data)
        XCTAssertEqual(playlist.name, "旧歌单")
        XCTAssertEqual(playlist.songs.count, 1)
        XCTAssertFalse(playlist.id.isEmpty)
        XCTAssertNil(playlist.coverFile)
    }

    func testSongRoundTripPreservesIdentity() throws {
        let song = Song(name: "歌", artist: "人", album: "专辑",
                        cover: "https://example.com/c.jpg",
                        durationMS: 200000, platform: .qq, handle: "mid1",
                        mediaMid: "mm", numericID: "9")
        let data = try JSONEncoder().encode(song)
        let decoded = try JSONDecoder().decode(Song.self, from: data)
        XCTAssertEqual(decoded, song)
        XCTAssertEqual(decoded.id, song.id)
    }
}

// MARK: - Playback P0: start gate and seek completion

final class StartGateTests: XCTestCase {
    func testCurrentStartApplies() {
        XCTAssertTrue(StartGate.isCurrent(
            generation: 3, currentGeneration: 3,
            songID: "a", currentSongID: "a"))
    }
    func testSameSongNewerStartSupersedes() {
        // Restarting the same song must not let the older
        // start's lyrics, seek, or install land on top.
        XCTAssertFalse(StartGate.isCurrent(
            generation: 3, currentGeneration: 4,
            songID: "a", currentSongID: "a"))
    }
    func testDifferentSongRejected() {
        XCTAssertFalse(StartGate.isCurrent(
            generation: 3, currentGeneration: 3,
            songID: "a", currentSongID: "b"))
        XCTAssertFalse(StartGate.isCurrent(
            generation: 3, currentGeneration: 3,
            songID: "a", currentSongID: nil))
    }
}

final class SeekContinuationBoxTests: XCTestCase {
    func testResumeBeforeInstallIsDeliveredOnInstall() async {
        let box = SeekContinuationBox()
        box.resume(returning: true)
        XCTAssertTrue(box.isFinished)
        let value: Bool = await withCheckedContinuation { box.install($0) }
        XCTAssertTrue(value)
    }
    func testFirstResumeWins() async {
        let box = SeekContinuationBox()
        let task = Task<Bool, Never> {
            await withCheckedContinuation { box.install($0) }
        }
        // Cancellation lands first; the late seek callback and
        // the timeout must both be ignored, not crash.
        box.resume(returning: false)
        box.resume(returning: true)
        box.resume(returning: false)
        let value = await task.value
        XCTAssertFalse(value)
    }
    func testConcurrentResumesResumeExactlyOnce() async {
        let box = SeekContinuationBox()
        let task = Task<Bool, Never> {
            await withCheckedContinuation { box.install($0) }
        }
        DispatchQueue.concurrentPerform(iterations: 64) { index in
            box.resume(returning: index % 2 == 0)
        }
        // Reaching here at all proves exactly one resume: a
        // second would trap, zero would hang the test.
        _ = await task.value
        XCTAssertTrue(box.isFinished)
    }
}

// MARK: - Playback P0: stream cache validation

final class ContentRangeParseTests: XCTestCase {
    func testValidRange() {
        XCTAssertEqual(
            StreamCache.parseContentRange("bytes 100-199/1000"),
            StreamCache.ContentRange(start: 100, end: 199, total: 1000))
    }
    func testUnknownTotal() {
        XCTAssertEqual(
            StreamCache.parseContentRange("bytes 0-99/*"),
            StreamCache.ContentRange(start: 0, end: 99, total: nil))
    }
    func testMalformedRejected() {
        for header in ["bytes */1000", "bytes -/1000", "bytes 199-100/1000",
                       "bytes 0-1000/1000", "bytes 0-99/99", "items 0-99/100",
                       "bytes a-b/c", "bytes 0-99", "bytes 0-99/100/200",
                       "bytes -5-99/100", ""] {
            XCTAssertNil(StreamCache.parseContentRange(header), header)
        }
    }
}

final class StreamCacheVerdictTests: XCTestCase {
    func testFullBodySkipsToFetchStart() {
        XCTAssertEqual(
            StreamCache.verdict(statusCode: 200, contentRange: nil,
                                expectedLength: 1000, fetchStart: 400),
            .accept(writeOffset: 0, skip: 400, total: 1000, rangeEnd: 999))
    }
    func testFullBodyUnknownLength() {
        XCTAssertEqual(
            StreamCache.verdict(statusCode: 200, contentRange: nil,
                                expectedLength: -1, fetchStart: 0),
            .accept(writeOffset: 0, skip: 0, total: 0, rangeEnd: nil))
    }
    func testFullBodyShorterThanFetchStartFailsFast() {
        XCTAssertEqual(
            StreamCache.verdict(statusCode: 200, contentRange: nil,
                                expectedLength: 300, fetchStart: 400),
            .failFast)
    }
    func testPartialRangeAccepted() {
        XCTAssertEqual(
            StreamCache.verdict(statusCode: 206,
                                contentRange: "bytes 400-999/1000",
                                expectedLength: 600, fetchStart: 400),
            .accept(writeOffset: 400, skip: 0, total: 1000, rangeEnd: 999))
    }
    func testPartialRangeStartingEarlySkips() {
        XCTAssertEqual(
            StreamCache.verdict(statusCode: 206,
                                contentRange: "bytes 0-999/1000",
                                expectedLength: 1000, fetchStart: 400),
            .accept(writeOffset: 0, skip: 400, total: 1000, rangeEnd: 999))
    }
    func testPartialWithoutContentRangeRetries() {
        XCTAssertEqual(
            StreamCache.verdict(statusCode: 206, contentRange: nil,
                                expectedLength: 600, fetchStart: 400),
            .retry)
        XCTAssertEqual(
            StreamCache.verdict(statusCode: 206, contentRange: "bytes */1000",
                                expectedLength: 600, fetchStart: 400),
            .retry)
    }
    func testPartialWithGapFailsFast() {
        // Bytes starting after the wanted offset would be
        // delivered at the wrong position.
        XCTAssertEqual(
            StreamCache.verdict(statusCode: 206,
                                contentRange: "bytes 500-999/1000",
                                expectedLength: 500, fetchStart: 400),
            .failFast)
        XCTAssertEqual(
            StreamCache.verdict(statusCode: 206,
                                contentRange: "bytes 0-399/1000",
                                expectedLength: 400, fetchStart: 400),
            .failFast)
    }
    func testDeadAddressAndUnsatisfiableRangeFailFast() {
        for code in [403, 404, 410, 416] {
            XCTAssertEqual(
                StreamCache.verdict(statusCode: code, contentRange: nil,
                                    expectedLength: -1, fetchStart: 0),
                .failFast, "\(code)")
        }
    }
    func testServerErrorRetries() {
        for code in [408, 429, 500, 502, 503] {
            XCTAssertEqual(
                StreamCache.verdict(statusCode: code, contentRange: nil,
                                    expectedLength: -1, fetchStart: 0),
                .retry, "\(code)")
        }
    }
}

final class StreamCacheMetaTests: XCTestCase {
    private func meta(total: Int64, ranges: [[Int64]]) -> StreamCache.Meta {
        var meta = StreamCache.Meta()
        meta.total = total
        meta.ranges = ranges
        return meta
    }
    func testCompleteOnlyWhenFileHoldsTotal() {
        let whole = meta(total: 1000, ranges: [[0, 1000]])
        XCTAssertTrue(StreamCache.isComplete(meta: whole, fileBytes: 1000))
        // Truncated file: metadata claims complete, disk disagrees.
        XCTAssertFalse(StreamCache.isComplete(meta: whole, fileBytes: 600))
        XCTAssertFalse(StreamCache.isComplete(meta: whole, fileBytes: 0))
    }
    func testPartialNeverComplete() {
        XCTAssertFalse(StreamCache.isComplete(
            meta: meta(total: 1000, ranges: [[0, 999]]), fileBytes: 1000))
        XCTAssertFalse(StreamCache.isComplete(
            meta: meta(total: 1000, ranges: [[100, 1000]]), fileBytes: 1000))
        XCTAssertFalse(StreamCache.isComplete(
            meta: meta(total: 0, ranges: [[0, 1000]]), fileBytes: 1000))
    }
    func testSanitizeClampsMergesAndDropsDamage() {
        var damaged = meta(total: 1000,
                           ranges: [[500, 2000], [0, 600], [-10, 50],
                                    [700, 700], [1, 2, 3], [900, 800]])
        damaged.contentType = "not a type"
        damaged.sanitize(fileBytes: 800)
        XCTAssertEqual(damaged.ranges, [[0, 800]])
        XCTAssertNil(damaged.contentType)
        XCTAssertFalse(damaged.isComplete)
    }
    func testSanitizeNegativeTotal() {
        var damaged = meta(total: -5, ranges: [[0, 100]])
        damaged.sanitize()
        XCTAssertEqual(damaged.total, 0)
        XCTAssertFalse(damaged.isComplete)
    }
    func testAddMergesAndClampsToTotal() {
        var meta = meta(total: 100, ranges: [])
        meta.add(0, 60)
        meta.add(50, 500)
        XCTAssertEqual(meta.ranges, [[0, 100]])
        XCTAssertTrue(meta.isComplete)
        meta.add(-10, 10)
        XCTAssertEqual(meta.ranges, [[0, 100]])
    }
    func testCorruptMetadataFileLoadsAsNil() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("soda-meta-test-\(UUID().uuidString).meta")
        try Data("not json at all".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertNil(StreamCache.Meta.load(from: url))
    }
    func testDamagedMetadataFileIsRebuiltSanitized() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("soda-meta-test-\(UUID().uuidString).meta")
        let json = #"{"total":1000,"ranges":[[0,600],[400,5000],[9,9]]}"#
        try Data(json.utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let loaded = StreamCache.Meta.load(from: url)
        XCTAssertEqual(loaded?.ranges, [[0, 1000]])
        // Ranges alone still do not prove the file holds them.
        XCTAssertFalse(StreamCache.isComplete(
            meta: try XCTUnwrap(loaded), fileBytes: 700))
    }
}

final class StreamCachePruneTests: XCTestCase {
    private func entry(_ name: String, _ bytes: Int64,
                       _ age: TimeInterval) -> StreamCache.PruneEntry {
        StreamCache.PruneEntry(
            name: name, bytes: bytes,
            modified: Date(timeIntervalSince1970: age))
    }
    func testUnderLimitRemovesNothing() {
        let entries = [entry("a.mp3", 100, 1), entry("b.mp3", 100, 2)]
        XCTAssertEqual(StreamCache.pruneSelection(
            entries: entries, limitBytes: 500, keep: []), [])
    }
    func testOldestFirstUntilLimitFits() {
        let entries = [entry("new.mp3", 300, 3),
                       entry("old.mp3", 300, 1),
                       entry("mid.mp3", 300, 2)]
        XCTAssertEqual(StreamCache.pruneSelection(
            entries: entries, limitBytes: 500, keep: []),
            ["old.mp3", "mid.mp3"])
    }
    func testKeptFileNeverSelected() {
        // The in-use file is the oldest and alone over the
        // limit: everything else goes, it stays.
        let entries = [entry("playing.mp3", 900, 1),
                       entry("other.mp3", 300, 2)]
        XCTAssertEqual(StreamCache.pruneSelection(
            entries: entries, limitBytes: 500, keep: ["playing.mp3"]),
            ["other.mp3"])
    }
    func testInUseRegistryPinsAndReleases() {
        let name = "pin-test-\(UUID().uuidString).mp3"
        XCTAssertFalse(StreamCache.isInUse(name))
        StreamCache.pinInUse(name)
        StreamCache.pinInUse(name)
        XCTAssertTrue(StreamCache.isInUse(name))
        XCTAssertEqual(StreamCache.inUseCount(name), 2)
        XCTAssertTrue(StreamCache.inUseNames.contains(name))
        StreamCache.unpinInUse(name)
        XCTAssertTrue(StreamCache.isInUse(name))
        StreamCache.unpinInUse(name)
        XCTAssertFalse(StreamCache.isInUse(name))
        // Extra release is harmless.
        StreamCache.unpinInUse(name)
        XCTAssertFalse(StreamCache.isInUse(name))
    }
}

final class StreamCacheRetryTests: XCTestCase {
    func testBudgetExhaustsWithoutProgress() {
        var attempts = 0
        for _ in 1...6 {
            let decision = StreamCache.retryDecision(
                attempts: attempts, progressedBytes: 0)
            attempts = decision.attempts
            XCTAssertTrue(decision.shouldRetry)
        }
        let last = StreamCache.retryDecision(
            attempts: attempts, progressedBytes: 0)
        XCTAssertFalse(last.shouldRetry)
    }
    func testProgressEarnsFreshBudget() {
        let decision = StreamCache.retryDecision(
            attempts: 6, progressedBytes: 1024 * 1024)
        XCTAssertEqual(decision.attempts, 1)
        XCTAssertTrue(decision.shouldRetry)
    }
    func testTrickleDoesNotResetBudget() {
        let decision = StreamCache.retryDecision(
            attempts: 6, progressedBytes: 1024)
        XCTAssertFalse(decision.shouldRetry)
    }
}

final class Soda30Tests: XCTestCase {
    private func song(_ name: String, _ artist: String,
                      platform: Platform = .netease,
                      handle: String? = nil,
                      album: String = "",
                      cover: String? = nil,
                      localFile: String? = nil) -> Song {
        return Song(name: name, artist: artist, album: album, cover: cover,
                    durationMS: 200000, platform: platform,
                    handle: handle ?? name, localFile: localFile)
    }

    func testDiscoveryDedupeAcrossLines() {
        let a = song("晴天", "周杰伦", platform: .netease, handle: "1")
        let b = song("晴天", "周杰伦", platform: .qq, handle: "2")
        let c = song("七里香", "周杰伦", handle: "3")
        XCTAssertEqual(Soda30Logic.deduped([a, b, c]).map(\.id), [a.id, c.id])
    }

    func testFeedbackFiltersNeverDislikedAndReduced() {
        let now = Date()
        var feedback = SodaFeedback()
        let never = song("甲", "歌手一", handle: "n")
        let disliked = song("乙", "歌手二", handle: "d")
        let reduced1 = song("丙", "歌手三", handle: "r1")
        let reduced2 = song("丁", "歌手三", handle: "r2")
        let kept = song("戊", "歌手四", handle: "k")
        feedback.neverIDs = [never.id]
        feedback.dislikedUntil = [disliked.id: now.addingTimeInterval(3600).timeIntervalSince1970]
        feedback.reducedArtists = [Soda30Logic.normalize("歌手三")]
        let filtered = feedback.filterSongs(
            [never, disliked, reduced1, reduced2, kept], now: now)
        XCTAssertEqual(filtered.map(\.id), [reduced1.id, kept.id])
    }

    func testDislikeExpires() {
        var feedback = SodaFeedback()
        let item = song("甲", "歌手一", handle: "x")
        feedback.dislikedUntil = [item.id: Date().addingTimeInterval(-3600).timeIntervalSince1970]
        XCTAssertFalse(feedback.isBlocked(item, now: Date()))
    }

    func testDailySeedIsDeterministic() {
        let pool = (0..<20).map { song("歌\($0)", "歌手", handle: "\($0)") }
        let seed = Soda30Logic.dateSeed(Date(timeIntervalSince1970: 1767225600))
        XCTAssertEqual(Soda30Logic.seededShuffle(pool, seed: seed).map(\.id),
                       Soda30Logic.seededShuffle(pool, seed: seed).map(\.id))
        XCTAssertEqual(Set(Soda30Logic.seededShuffle(pool, seed: seed).map(\.id)).count, 20)
    }

    func testSmartPlaylists() {
        let now = Date()
        let old = song("旧歌", "歌手一", handle: "old")
        let fresh = song("新歌", "歌手二", handle: "fresh")
        let unplayed = song("没播过", "歌手三", handle: "un")
        let lossless = song("无损", "歌手四", platform: .local, handle: "loss",
                            localFile: "a.flac")
        let stats = [
            PlayStat(song: old, count: 9,
                     lastMS: Int(now.addingTimeInterval(-90 * 24 * 3600).timeIntervalSince1970 * 1000)),
            PlayStat(song: fresh, count: 2,
                     lastMS: Int(now.timeIntervalSince1970 * 1000)),
        ]
        let liked = [old, unplayed]
        let most = SodaSmartPlaylist.mostPlayed.songs(
            liked: liked, recent: [], downloads: [lossless],
            playlists: [], stats: stats, now: now)
        XCTAssertEqual(most.first?.id, old.id)
        let never = SodaSmartPlaylist.neverPlayed.songs(
            liked: liked, recent: [], downloads: [lossless],
            playlists: [], stats: stats, now: now)
        XCTAssertTrue(never.contains { $0.id == unplayed.id })
        XCTAssertFalse(never.contains { $0.id == old.id })
        let stale = SodaSmartPlaylist.stale.songs(
            liked: liked, recent: [], downloads: [],
            playlists: [], stats: stats, now: now)
        XCTAssertTrue(stale.contains { $0.id == old.id })
        let high = SodaSmartPlaylist.highQuality.songs(
            liked: liked, recent: [], downloads: [lossless],
            playlists: [], stats: stats, now: now)
        XCTAssertEqual(high.map(\.id), [lossless.id])
    }

    func testDNAStatistics() {
        let a = song("甲", "歌手一", handle: "a", album: "专辑一")
        let b = song("乙", "歌手一", handle: "b", album: "专辑一")
        let c = song("丙", "歌手二", handle: "c", album: "专辑二")
        let stats = [PlayStat(song: a, count: 5, lastMS: 1),
                     PlayStat(song: b, count: 1, lastMS: 2),
                     PlayStat(song: c, count: 1, lastMS: 3)]
        let dna = SodaStats.dna(stats: stats,
                                playDays: ["2026-01-01": 4, "2026-01-02": 3],
                                playHours: ["21": 5, "9": 2])
        XCTAssertEqual(dna.totalPlays, 7)
        XCTAssertEqual(dna.distinctSongs, 3)
        XCTAssertEqual(dna.topArtists.first?.0, "歌手一")
        XCTAssertEqual(dna.topArtists.first?.1, 6)
        XCTAssertEqual(dna.activeDays, 2)
        XCTAssertEqual(dna.explorationRatio, 2.0 / 3.0, accuracy: 0.001)
        XCTAssertEqual(dna.peakHour, 21)
    }

    func testMemoriesFilters() {
        let now = Date(timeIntervalSince1970: 1798761600) // 2027-01-01-ish
        let lastYearSong = song("去年", "歌手", handle: "ly")
        guard let lastYear = Calendar.current.date(byAdding: .year, value: -1, to: now) else {
            return XCTFail("date math")
        }
        let history = [PlayHistoryEntry(song: lastYearSong,
                                        day: Soda30Logic.dayKey(lastYear))]
        XCTAssertEqual(SodaMemories.lastYearToday(history: history, now: now)
            .map(\.id), [lastYearSong.id])
        XCTAssertTrue(SodaMemories.lastYearToday(history: [], now: now).isEmpty)
        let stale = song("久未听", "歌手", handle: "st")
        let recentSong = song("最近", "歌手", handle: "rc")
        let stats = [
            PlayStat(song: stale, count: 3,
                     lastMS: Int(now.addingTimeInterval(-100 * 24 * 3600).timeIntervalSince1970 * 1000)),
            PlayStat(song: recentSong, count: 1,
                     lastMS: Int(now.timeIntervalSince1970 * 1000)),
        ]
        XCTAssertEqual(SodaMemories.staleLiked(liked: [stale, recentSong],
                                               stats: stats, now: now).map(\.id),
                       [stale.id])
        XCTAssertEqual(SodaMemories.lastMonthTop(stats: stats, now: now).map(\.id),
                       [recentSong.id])
    }

    func testBackupChecksumAndPreview() throws {
        let item = song("甲", "歌手", handle: "a")
        var backup = SodaBackup(exportedAt: "2026-01-01T00:00:00Z",
                                liked: [item], playlists: [],
                                recent: [], stats: [])
        backup.version = 2
        backup.checksum = backup.computedChecksum()
        XCTAssertTrue(backup.checksumIsValid)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(backup)
        let decoded = try JSONDecoder().decode(SodaBackup.self, from: data)
        XCTAssertTrue(decoded.checksumIsValid)
        var tampered = decoded
        tampered.liked = [song("乙", "歌手", handle: "b")]
        XCTAssertFalse(tampered.checksumIsValid)
        var legacy = backup
        legacy.version = 1
        legacy.checksum = nil
        XCTAssertTrue(legacy.checksumIsValid)
    }

    func testVisualizerSilenceAndSine() {
        let silence = [Float](repeating: 0, count: 2048)
        let silentBands = SodaVisualizerMath.bands(samples: silence, sampleRate: 44100)
        XCTAssertEqual(silentBands.count, 28)
        XCTAssertTrue(silentBands.allSatisfy { $0 < 0.01 })
        var sine: [Float] = []
        for index in 0..<2048 {
            sine.append(Float(sin(2 * Double.pi * 440 * Double(index) / 44100)) * 0.8)
        }
        let bands = SodaVisualizerMath.bands(samples: sine, sampleRate: 44100)
        let peak = bands.enumerated().max { $0.element < $1.element }
        XCTAssertNotNil(peak)
        XCTAssertGreaterThan(peak?.element ?? 0, 0.5)
        // 440 Hz sits in the lower-middle log bands, not the top.
        XCTAssertLessThan(peak?.offset ?? 99, 20)
        XCTAssertGreaterThan(SodaVisualizerMath.rms(samples: sine), 0.3)
        XCTAssertEqual(SodaVisualizerMath.rms(samples: silence), 0)
    }

    func testVisualizerSmoothingDecaysWhenPaused() {
        var levels = [Double](repeating: 1, count: 4)
        let zero = [Double](repeating: 0, count: 4)
        for _ in 0..<60 {
            levels = SodaVisualizerMath.smoothed(previous: levels, target: zero)
        }
        XCTAssertTrue(levels.allSatisfy { $0 < 0.01 })
        let attacked = SodaVisualizerMath.smoothed(previous: zero,
                                                   target: [1, 1, 1, 1])
        XCTAssertTrue(attacked.allSatisfy { $0 > 0.4 })
    }

    func testRadioWindowCapAndDedupe() {
        let queue = (0..<28).map { song("歌\($0)", "歌手", handle: "\($0)") }
        let candidates = queue + (28..<60).map { song("歌\($0)", "歌手", handle: "\($0)") }
        let window = SodaRadioLogic.refill(queue: queue, candidates: candidates)
        XCTAssertEqual(window.count, SodaRadioLogic.windowCap)
        XCTAssertEqual(Set(window.map(\.id)).count, window.count)
        XCTAssertTrue(SodaRadioLogic.shouldRefill(currentIndex: 26, queueCount: 30))
        XCTAssertFalse(SodaRadioLogic.shouldRefill(currentIndex: 0, queueCount: 30))
    }

    func testDuplicatesAndMissingCover() {
        let a = song("同名", "歌手", platform: .netease, handle: "1")
        let b = song("同名", "歌手", platform: .qq, handle: "2", cover: "x.jpg")
        let c = song("别的", "歌手", handle: "3", cover: "y.jpg")
        let groups = SodaLibraryLogic.duplicateGroups([a, b, c])
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups.first?.count, 2)
        XCTAssertEqual(SodaLibraryLogic.missingCover([a, b, c]).map(\.id), [a.id])
    }

    func testEQPresetSanitizes() {
        let preset = SodaEQPresetFile(name: "测试", gains: [99, -99, .nan, 3])
        XCTAssertEqual(preset.gains, [12, -12, 0, 3, 0])
    }

    func testMoodLocalMatches() {
        let night = song("夜晚的歌", "歌手", handle: "n")
        let other = song("白天", "歌手", handle: "d")
        XCTAssertEqual(SodaMood.night.localMatches(in: [night, other]).map(\.id),
                       [night.id])
        XCTAssertEqual(SodaMood.allCases.count, 8)
    }
}


// MARK: - Soda 4.0 intelligence

@MainActor
final class SodaIntelligenceTests: XCTestCase {
    private func song(_ name: String, _ artist: String,
                      handle: String, durationMS: Int = 200000) -> Song {
        return Song(name: name, artist: artist, durationMS: durationMS,
                    platform: .local, handle: handle)
    }

    private func freshDefaults() -> UserDefaults {
        let name = "soda40.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    func testEventStoreRecordIsIdempotentByID() {
        let store = SodaEventStore(defaults: freshDefaults(), key: "events")
        let event = SodaEvent(type: .trackStarted,
                              song: song("晴天", "周杰伦", handle: "1"),
                              source: "test")
        store.record(event)
        store.record(event)
        XCTAssertEqual(store.events.count, 1)
        store.record(SodaEvent(type: .trackStarted,
                               song: song("晴天", "周杰伦", handle: "1"),
                               source: "test"))
        XCTAssertEqual(store.events.count, 2)
    }

    func testEventStoreCapDropsOldestAndClearEmpties() throws {
        let defaults = freshDefaults()
        let seeded = (0..<SodaEventStore.cap).map { index in
            SodaEvent(type: .trackStarted, atMS: index, source: "test")
        }
        defaults.set(try JSONEncoder().encode(seeded), forKey: "events")
        let store = SodaEventStore(defaults: defaults, key: "events")
        XCTAssertEqual(store.events.count, SodaEventStore.cap)
        store.record(SodaEvent(type: .trackStarted, atMS: 999999, source: "test"))
        XCTAssertEqual(store.events.count, SodaEventStore.cap)
        XCTAssertEqual(store.events.first?.atMS, 1)
        XCTAssertEqual(store.events.last?.atMS, 999999)
        store.clear()
        XCTAssertTrue(store.events.isEmpty)
        store.rebuild()
        XCTAssertTrue(store.events.isEmpty)
    }

    func testEventStoreCorruptDataDegradesToEmpty() {
        let defaults = freshDefaults()
        defaults.set(Data("not json".utf8), forKey: "events")
        let store = SodaEventStore(defaults: defaults, key: "events")
        XCTAssertTrue(store.events.isEmpty)
        store.record(.moodSelected, detail: SodaMood.night.rawValue, source: "test")
        XCTAssertEqual(store.currentMood, .night)
        let reloaded = SodaEventStore(defaults: defaults, key: "events")
        XCTAssertEqual(reloaded.events.count, 1)
        XCTAssertEqual(reloaded.currentMood, .night)
    }

    func testIdentityMergesDecorationAndFeat() {
        let plain = song("晴天", "周杰伦", handle: "1")
        let decorated = song("晴天（完整版）", "周杰伦", handle: "2")
        let featured = song("晴天 feat. 某人", "周杰伦", handle: "3")
        XCTAssertTrue(SodaSongIdentity.sameIdentity(plain, decorated))
        XCTAssertTrue(SodaSongIdentity.sameIdentity(plain, featured))
        XCTAssertEqual(SodaSongIdentity.identityKey(plain),
                       SodaSongIdentity.identityKey(decorated))
    }

    func testIdentityKeepsVersionsApart() {
        let plain = song("晴天", "周杰伦", handle: "1")
        let live = song("晴天 (Live)", "周杰伦", handle: "2")
        let accompaniment = song("晴天（伴奏）", "周杰伦", handle: "3")
        let cover = song("晴天（翻唱）", "周杰伦", handle: "4")
        XCTAssertFalse(SodaSongIdentity.sameIdentity(plain, live))
        XCTAssertFalse(SodaSongIdentity.sameIdentity(plain, accompaniment))
        XCTAssertFalse(SodaSongIdentity.sameIdentity(plain, cover))
        XCTAssertFalse(SodaSongIdentity.sameIdentity(live, accompaniment))
    }

    func testIdentityDurationGapDoesNotMerge() {
        let short = song("晴天", "周杰伦", handle: "1", durationMS: 200000)
        let long = song("晴天", "周杰伦", handle: "2", durationMS: 220000)
        let close = song("晴天", "周杰伦", handle: "3", durationMS: 207000)
        let unknown = song("晴天", "周杰伦", handle: "4", durationMS: 0)
        XCTAssertFalse(SodaSongIdentity.sameIdentity(short, long))
        XCTAssertTrue(SodaSongIdentity.sameIdentity(short, close))
        XCTAssertTrue(SodaSongIdentity.sameIdentity(short, unknown))
    }

    func testProfileWeightsLikeBeatsSkipDislikeStrongest() {
        let events = [
            SodaEvent(type: .trackLiked, song: song("甲", "歌手一", handle: "1"), source: "test"),
            SodaEvent(type: .trackSkipped, song: song("乙", "歌手二", handle: "2"), source: "test"),
            SodaEvent(type: .trackDisliked, song: song("丙", "歌手三", handle: "3"), source: "test"),
            SodaEvent(type: .trackCompleted, song: song("丁", "歌手四", handle: "4"), source: "test"),
        ]
        let profile = MusicProfile.derive(events: events, stats: [],
                                          playDays: [:], playHours: [:])
        XCTAssertGreaterThan(profile.weight(forArtist: "歌手一"), 0)
        XCTAssertLessThan(profile.weight(forArtist: "歌手二"), 0)
        XCTAssertLessThan(profile.weight(forArtist: "歌手三"),
                          profile.weight(forArtist: "歌手二"))
        XCTAssertGreaterThan(profile.weight(forArtist: "歌手一"),
                             profile.weight(forArtist: "歌手四"))
        XCTAssertEqual(profile.topArtists.first?.artist, "歌手一")
        XCTAssertTrue(profile.insufficient)
    }

    func testProfileSufficientAfterEnoughSignalsAndExplorationMatchesDNA() {
        let events = (0..<10).map { index in
            SodaEvent(type: .trackStarted,
                      song: song("歌\(index)", "歌手", handle: "\(index)"),
                      source: "test")
        }
        let stats = [
            PlayStat(song: song("甲", "歌手一", handle: "a"), count: 3, lastMS: 1),
            PlayStat(song: song("乙", "歌手二", handle: "b"), count: 1, lastMS: 1),
        ]
        let profile = MusicProfile.derive(events: events, stats: stats,
                                          playDays: ["2026-12-21": 4],
                                          playHours: ["21": 4])
        XCTAssertFalse(profile.insufficient)
        let dna = SodaStats.dna(stats: stats, playDays: ["2026-12-21": 4],
                                playHours: ["21": 4])
        XCTAssertEqual(profile.explorationRatio, dna.explorationRatio)
        XCTAssertEqual(profile.hourDistribution[21], 4)
        XCTAssertEqual(profile.peakHour, 21)
    }

    func testRecommendationDedupesIdentityAndCapsArtist() {
        let candidates = [
            song("晴天", "周杰伦", handle: "1"),
            song("晴天（完整版）", "周杰伦", handle: "2"),
            song("七里香", "周杰伦", handle: "3"),
            song("稻香", "周杰伦", handle: "4"),
            song("夜曲", "周杰伦", handle: "5"),
            song("别的歌", "别的歌手", handle: "6"),
        ]
        let result = SodaRecommender.score(candidates: candidates,
                                           profile: MusicProfile(),
                                           feedback: SodaFeedback(),
                                           queueIDs: [])
        let titles = result.map { $0.song.name }
        XCTAssertEqual(titles.filter { $0.hasPrefix("晴天") }.count, 1)
        XCTAssertEqual(result.filter { $0.song.artist == "周杰伦" }.count, 2)
        XCTAssertTrue(titles.contains("别的歌"))
    }

    func testRecommendationFiltersNegativeFeedbackQueueAndStrongNegativeArtist() {
        let never = song("不要", "歌手一", handle: "n")
        let disliked = song("不喜欢", "歌手二", handle: "d")
        let queued = song("在队列", "歌手三", handle: "q")
        let hatedArtistSong = song("讨厌的歌手", "歌手四", handle: "h")
        let fine = song("可以", "歌手五", handle: "f")
        var feedback = SodaFeedback()
        feedback.neverIDs = [never.id]
        feedback.dislikedUntil = [disliked.id: Date().addingTimeInterval(3600).timeIntervalSince1970]
        let profile = MusicProfile.derive(
            events: [SodaEvent(type: .trackDisliked,
                               song: song("旧歌", "歌手四", handle: "old"),
                               source: "test")],
            stats: [], playDays: [:], playHours: [:])
        let result = SodaRecommender.score(
            candidates: [never, disliked, queued, hatedArtistSong, fine],
            profile: profile, feedback: feedback, queueIDs: [queued.id])
        XCTAssertEqual(result.map { $0.song.id }, [fine.id])
    }

    func testRecommendationRanksKnownArtistFirstWithRealReason() {
        let events = (0..<3).map { index in
            SodaEvent(type: .trackLiked,
                      song: song("旧歌\(index)", "常听歌手", handle: "old\(index)"),
                      source: "test")
        }
        let profile = MusicProfile.derive(events: events, stats: [],
                                          playDays: [:], playHours: [:])
        let known = song("新歌", "常听歌手", handle: "k")
        let unknown = song("另一首", "没听过", handle: "u")
        let result = SodaRecommender.score(candidates: [unknown, known],
                                           profile: profile,
                                           feedback: SodaFeedback(),
                                           queueIDs: [])
        XCTAssertEqual(result.first?.song.id, known.id)
        XCTAssertTrue(result.first?.reason.contains("常听歌手") ?? false)
        XCTAssertGreaterThan(result[0].score, result[1].score)
    }
}

final class Soda60DetailTests: XCTestCase {
    private func song(_ name: String, _ artist: String, album: String = "",
                      handle: String, durationMS: Int = 0) -> Song {
        Song(name: name, artist: artist, album: album,
             durationMS: durationMS, platform: .local, handle: handle)
    }







    func testSongListFilterSearchKeepsOriginalIndex() {
        let songs = [
            song("Alpha", "歌手一", handle: "1"),
            song("Beta", "歌手二", handle: "2"),
            song("Alphabet", "歌手三", handle: "3"),
        ]
        let rows = SongListFilter.apply(songs, query: "alpha", sort: .original)
        XCTAssertEqual(rows.map(\.index), [0, 2])
    }

    func testSongListFilterSortsByDurationWithoutMutating() {
        let songs = [
            song("长", "歌手", handle: "1", durationMS: 300_000),
            song("短", "歌手", handle: "2", durationMS: 60_000),
        ]
        let rows = SongListFilter.apply(songs, query: "", sort: .duration)
        XCTAssertEqual(rows.map(\.song.name), ["短", "长"])
        XCTAssertEqual(songs.map(\.name), ["长", "短"])
    }

    func testDetailCatalogEPClassification() {
        XCTAssertEqual(DetailCatalog.trackCount(detail: "12 首"), 12)
        XCTAssertNil(DetailCatalog.trackCount(detail: ""))
        XCTAssertTrue(DetailCatalog.isEPOrSingle(
            AlbumHit(id: "1", name: "单曲", artist: "歌手", cover: nil, detail: "1 首")))
        XCTAssertFalse(DetailCatalog.isEPOrSingle(
            AlbumHit(id: "2", name: "专辑", artist: "歌手", cover: nil, detail: "10 首")))
        XCTAssertFalse(DetailCatalog.isEPOrSingle(
            AlbumHit(id: "3", name: "未知", artist: "歌手", cover: nil, detail: "")))
        // Catalog kind wins over track count; zero is unknown.
        XCTAssertTrue(DetailCatalog.isEPOrSingle(
            AlbumHit(id: "4", name: "EP", artist: "歌手", cover: nil,
                     detail: "6 首", type: "EP")))
        XCTAssertFalse(DetailCatalog.isEPOrSingle(
            AlbumHit(id: "5", name: "专辑", artist: "歌手", cover: nil,
                     detail: "2 首", type: "专辑")))
        XCTAssertFalse(DetailCatalog.isEPOrSingle(
            AlbumHit(id: "6", name: "未知", artist: "歌手", cover: nil,
                     detail: "0 首")))
    }

    func testDetailCatalogHotSinglesAlwaysShown() {
        let songs = (1...12).map { song("歌\($0)", "歌手", handle: "\($0)") }
        XCTAssertEqual(DetailCatalog.hotSingles(songs).count, 10)
        XCTAssertEqual(DetailCatalog.hotSingles(Array(songs.prefix(3))).count, 3)
        XCTAssertTrue(DetailCatalog.hotSingles([]).isEmpty)
    }

    func testDetailCatalogAllSongsEntryOnlyBeyondHotSingles() {
        // The entry lives inside the hot-singles section and
        // only appears when it would reveal more songs.
        XCTAssertFalse(DetailCatalog.hasSongsBeyondHotSingles(
            total: 10, featured: 10))
        XCTAssertFalse(DetailCatalog.hasSongsBeyondHotSingles(
            total: 3, featured: 3))
        XCTAssertFalse(DetailCatalog.hasSongsBeyondHotSingles(
            total: 0, featured: 0))
        XCTAssertTrue(DetailCatalog.hasSongsBeyondHotSingles(
            total: 11, featured: 10))
        XCTAssertTrue(DetailCatalog.hasSongsBeyondHotSingles(
            total: 60, featured: 10))
    }

    func testDetailCatalogSongsAfterHotSinglesCompletesCatalogue() {
        let songs = (1...12).map { song("歌\($0)", "歌手", handle: "\($0)") }
        let hot = DetailCatalog.hotSingles(songs)
        let rest = DetailCatalog.songsAfterHotSingles(
            songs, featuredCount: hot.count)
        XCTAssertEqual(rest.map(\.name), ["歌11", "歌12"])
        // Hot singles plus the expanded remainder is the
        // whole catalogue, in order, with nothing repeated.
        XCTAssertEqual((hot + rest).map(\.name), songs.map(\.name))
        // At or under the hot limit there is no remainder.
        XCTAssertTrue(DetailCatalog.songsAfterHotSingles(
            Array(songs.prefix(3)), featuredCount: 3).isEmpty)
        XCTAssertTrue(DetailCatalog.songsAfterHotSingles(
            [], featuredCount: 0).isEmpty)
    }

    func testDetailCatalogLatestAlbumByPublishTime() {
        let old = AlbumHit(id: "1", name: "旧专辑", artist: "歌手",
                           cover: nil, detail: "10 首",
                           publishTime: 1_000_000_000_000)
        let new = AlbumHit(id: "2", name: "新专辑", artist: "歌手",
                           cover: nil, detail: "30 首",
                           publishTime: 1_800_000_000_000)
        let undated = AlbumHit(id: "3", name: "无日期", artist: "歌手",
                               cover: nil, detail: "5 首")
        XCTAssertEqual(
            DetailCatalog.latestAlbum([old, undated, new])?.id, "2")
        // No dates at all: no honest latest to feature.
        XCTAssertNil(DetailCatalog.latestAlbum([undated]))
        XCTAssertNil(DetailCatalog.latestAlbum([]))
        XCTAssertNotNil(DetailCatalog.releaseDateText(new))
        XCTAssertNil(DetailCatalog.releaseDateText(undated))
    }

    func testAppleArtistArtworkParse() {
        let parsed = AppleArtistArtwork.parse(attributes: [
            "name": "歌手",
            "artwork": ["url": "https://img.example/a/{w}x{h}bb.jpg"],
            "editorialArtwork": [
                "centeredFullscreenBackground": [
                    "url": "https://img.example/tall/{w}x{h}sr.jpg"],
            ],
            "editorialVideo": [
                "motionArtistSquare1x1": [
                    "video": "https://video.example/square.m3u8"],
                "motionArtistFullscreen16x9": [
                    "video": "https://video.example/wide.m3u8"],
            ],
        ])
        XCTAssertEqual(parsed?.videoURL,
                       "https://video.example/square.m3u8")
        XCTAssertEqual(parsed?.imageURL,
                       "https://img.example/tall/1200x1200sr.jpg")
        // Still only, and nothing at all.
        XCTAssertEqual(
            AppleArtistArtwork.parse(attributes: [
                "artwork": ["url": "https://img.example/a/{w}x{h}bb.jpg"],
            ])?.imageURL, "https://img.example/a/1200x1200bb.jpg")
        XCTAssertNil(AppleArtistArtwork.parse(attributes: [:]))
        // Genre + biography for the info sheet, HTML cleaned.
        let info = AppleArtistArtwork.parse(attributes: [
            "genreNames": ["粤语流行"],
            "editorialNotes": [
                "standard": "第一段。\n<br />\n第二段<b>加粗</b>。"],
        ])
        XCTAssertEqual(info?.genre, "粤语流行")
        XCTAssertEqual(info?.bio, "第一段。\n\n第二段加粗。")
    }

    func testDetailCatalogGroupedAlbumsMarkedLocal() {
        let songs = [
            song("甲", "歌手", album: "专辑", handle: "1"),
            song("乙", "歌手", album: "专辑", handle: "2"),
        ]
        let albums = DetailCatalog.groupedAlbums(songs: songs)
        XCTAssertEqual(albums.count, 1)
        XCTAssertEqual(albums.first?.detail, "2 首")
        XCTAssertTrue(albums.first.map(DetailCatalog.isLocalAlbum) ?? false)
    }

    func testDetailCatalogDedupedAlbumsKeepsFirst() {
        let albums = [
            AlbumHit(id: "1", name: "专辑", artist: "歌手", cover: nil, detail: "10 首"),
            AlbumHit(id: "2", name: "专辑", artist: "歌手", cover: nil, detail: "10 首"),
            AlbumHit(id: "3", name: "另一张", artist: "歌手", cover: nil, detail: "9 首"),
        ]
        XCTAssertEqual(DetailCatalog.dedupedAlbums(albums).map(\.id),
                       ["1", "3"])
    }

    func testFavouriteHitsRoundTripCodable() throws {
        let artist = ArtistHit(id: "1", name: "歌手", cover: nil, detail: "3 首")
        let album = AlbumHit(id: "2", name: "专辑", artist: "歌手",
                             cover: nil, detail: "10 首")
        let artistData = try JSONEncoder().encode(artist)
        let albumData = try JSONEncoder().encode(album)
        XCTAssertEqual(try JSONDecoder().decode(ArtistHit.self, from: artistData), artist)
        XCTAssertEqual(try JSONDecoder().decode(AlbumHit.self, from: albumData), album)
    }

    func testDetailHitsDecodeLegacyJSONWithoutNewFields() throws {
        // Stores written before alias / bio / publishTime / type /
        // creator existed must still decode, with nil new fields.
        let artist = try JSONDecoder().decode(
            ArtistHit.self,
            from: Data(#"{"id":"1","name":"歌手","detail":"3 首"}"#.utf8))
        XCTAssertNil(artist.alias)
        XCTAssertNil(artist.bio)
        let album = try JSONDecoder().decode(
            AlbumHit.self,
            from: Data(#"{"id":"2","name":"专辑","artist":"歌手","detail":"10 首"}"#.utf8))
        XCTAssertNil(album.publishTime)
        XCTAssertNil(album.type)
        let hit = try JSONDecoder().decode(
            PlaylistHit.self,
            from: Data(#"{"id":"3","name":"歌单","detail":"5 首"}"#.utf8))
        XCTAssertNil(hit.creator)
        XCTAssertNil(hit.description)
        XCTAssertNil(hit.createdAt)
        let playlist = try JSONDecoder().decode(
            Playlist.self,
            from: Data(#"{"id":"4","name":"我的","songs":[]}"#.utf8))
        XCTAssertNil(playlist.creator)
        XCTAssertNil(playlist.description)
        XCTAssertNil(playlist.createdAt)
    }

    func testDetailHitsRoundTripNewFields() throws {
        let artist = ArtistHit(id: "1", name: "歌手", cover: nil,
                               detail: "3 首", alias: "别名", bio: "简介")
        let album = AlbumHit(id: "2", name: "专辑", artist: "歌手",
                             cover: nil, detail: "10 首",
                             publishTime: 1_700_000_000_000, type: "专辑")
        let hit = PlaylistHit(id: "3", name: "歌单", cover: nil,
                              detail: "5 首", creator: "创建者",
                              description: "说明",
                              createdAt: 1_700_000_000_000)
        XCTAssertEqual(
            try JSONDecoder().decode(
                ArtistHit.self, from: JSONEncoder().encode(artist)),
            artist)
        XCTAssertEqual(
            try JSONDecoder().decode(
                AlbumHit.self, from: JSONEncoder().encode(album)),
            album)
        XCTAssertEqual(
            try JSONDecoder().decode(
                PlaylistHit.self, from: JSONEncoder().encode(hit)),
            hit)
    }
}

final class SodaGapFillTests: XCTestCase {
    private func song(_ name: String, _ artist: String, album: String = "",
                      handle: String, durationMS: Int = 0,
                      platform: Platform = .local) -> Song {
        return Song(name: name, artist: artist, album: album,
                    durationMS: durationMS, platform: platform,
                    handle: handle)
    }

    private func freshDefaults() -> UserDefaults {
        let name = "soda-gapfill-tests-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    // 4.0: all sixteen event types with stable wire names.
    func testSixteenEventTypes() {
        XCTAssertEqual(SodaEventType.allCases.count, 16)
        let wires = Set(SodaEventType.allCases.map(\.wireName))
        XCTAssertEqual(wires.count, 16)
        XCTAssertTrue(wires.contains("track_started"))
        XCTAssertTrue(wires.contains("playlist_updated"))
        XCTAssertTrue(wires.contains("download_completed"))
        XCTAssertTrue(wires.contains("artist_followed"))
        XCTAssertTrue(wires.contains("artist_unfollowed"))
        XCTAssertTrue(wires.contains("queue_changed"))
    }

    // 4.0: identity separates live / cover / remaster / edit.
    func testIdentitySeparatesVersions() {
        let studio = song("歌", "歌手", handle: "1")
        let live = song("歌 (Live)", "歌手", handle: "2")
        let cover = song("歌 翻唱", "歌手", handle: "3")
        let remaster = song("歌 (Remastered)", "歌手", handle: "4")
        let edit = song("歌 (Radio Edit)", "歌手", handle: "5")
        let sameOtherLine = song("歌", "歌手", handle: "9",
                                 platform: .netease)
        XCTAssertFalse(SodaSongIdentity.sameIdentity(studio, live))
        XCTAssertFalse(SodaSongIdentity.sameIdentity(studio, cover))
        XCTAssertFalse(SodaSongIdentity.sameIdentity(studio, remaster))
        XCTAssertFalse(SodaSongIdentity.sameIdentity(studio, edit))
        XCTAssertTrue(SodaSongIdentity.sameIdentity(studio, sameOtherLine))
    }

    // 4.0: v1 events decode, new events carry identity+context.
    func testEventMigrationAndContext() throws {
        let old = Data(#"{"type":"trackStarted","atMS":1,"source":"x","version":1}"#.utf8)
        let decoded = try JSONDecoder().decode(SodaEvent.self, from: old)
        XCTAssertEqual(decoded.version, 1)
        XCTAssertNil(decoded.identityKey)
        XCTAssertNil(decoded.context)
        let context = SodaPlaybackContext(source: "radio", queueCount: 12,
                                          index: 3, shuffle: true,
                                          repeatOne: false)
        let event = SodaEvent(type: .queueChanged,
                              song: song("歌", "歌手", handle: "1"),
                              source: "radio", context: context)
        XCTAssertEqual(event.version, 2)
        XCTAssertEqual(event.context, context)
        XCTAssertNotNil(event.identityKey)
        let roundTrip = try JSONDecoder().decode(
            SodaEvent.self, from: JSONEncoder().encode(event))
        XCTAssertEqual(roundTrip, event)
    }

    @MainActor
    func testEventMergeRestoredIdempotent() {
        let store = SodaEventStore(defaults: freshDefaults(), key: "events")
        let event = SodaEvent(type: .trackStarted, atMS: 5, source: "test")
        store.mergeRestored([event])
        store.mergeRestored([event])
        XCTAssertEqual(store.events.count, 1)
    }

    // 3.0 report ranges from dated history; unknown duration
    // never becomes an invented minute.
    func testRangeSummary() {
        let now = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01 UTC-ish
        let today = Soda30Logic.dayKey(now)
        let known = song("甲", "歌手一", handle: "1", durationMS: 180_000)
        let unknown = song("乙", "歌手二", handle: "2")
        let history = [
            PlayHistoryEntry(song: known, day: today),
            PlayHistoryEntry(song: known, day: today),
            PlayHistoryEntry(song: unknown, day: today),
            PlayHistoryEntry(song: known, day: "2020-01-01"),
        ]
        let day = SodaRangeLogic.summary(history: history, range: .day,
                                         now: now)
        XCTAssertEqual(day.plays, 3)
        XCTAssertEqual(day.knownMinutes, 6)
        XCTAssertEqual(day.unknownDurationPlays, 1)
        XCTAssertEqual(day.topArtists.first?.0, "歌手一")
        let all = SodaRangeLogic.summary(history: history, range: .all,
                                         now: now)
        XCTAssertEqual(all.plays, 4)
        let trend = SodaRangeLogic.trend(
            playDays: [today: 3], range: .week, now: now)
        XCTAssertEqual(trend.count, 7)
        XCTAssertEqual(trend.last?.plays, 3)
    }

    func testCompletionAndScenePicks() {
        let events = [
            SodaEvent(type: .trackCompleted, atMS: 1, source: "t"),
            SodaEvent(type: .trackCompleted, atMS: 2, source: "t"),
            SodaEvent(type: .trackSkipped, atMS: 3, source: "t"),
            SodaEvent(type: .moodSelected, atMS: 4, detail: "night",
                      source: "mood"),
            SodaEvent(type: .recommendationAccepted, atMS: 5,
                      detail: "流行电台", source: "radio"),
        ]
        XCTAssertEqual(SodaDNAExtras.completionRate(events: events) ?? 0,
                       2.0 / 3.0, accuracy: 0.001)
        XCTAssertNil(SodaDNAExtras.completionRate(events: []))
        let scenes = SodaDNAExtras.scenePicks(events: events)
        XCTAssertEqual(Set(scenes.map(\.0)), ["夜晚心情", "流行电台"])
    }

    func testAutoMixVerdict() {
        XCTAssertTrue(SodaAutoMixLogic.canMix(
            enabled: true, duration: 200, repeatOne: false,
            sleepAfterCurrent: false, hasNext: true))
        XCTAssertFalse(SodaAutoMixLogic.canMix(
            enabled: false, duration: 200, repeatOne: false,
            sleepAfterCurrent: false, hasNext: true))
        XCTAssertFalse(SodaAutoMixLogic.canMix(
            enabled: true, duration: 10, repeatOne: false,
            sleepAfterCurrent: false, hasNext: true))
        XCTAssertTrue(SodaAutoMixLogic.verdict(
            enabled: false, duration: 200, repeatOne: false,
            sleepAfterCurrent: false, hasNext: true).contains("普通衔接"))
    }

    // 3.0 rule smart playlist: filters, dedupes same recording.
    func testSmartRuleEvaluate() {
        let liked = [song("甲", "歌手一", handle: "1"),
                     song("甲", "歌手一", handle: "9", platform: .netease),
                     song("乙", "歌手二", handle: "2")]
        let stats = [PlayStat(song: liked[2], count: 5, lastMS: 1)]
        var rule = SodaSmartRule()
        rule.artistContains = "歌手一"
        rule.likedOnly = true
        let matched = rule.evaluate(liked: liked, recent: [],
                                    downloads: [], playlists: [],
                                    stats: stats, now: Date())
        XCTAssertEqual(matched.count, 1)
        var never = SodaSmartRule()
        never.neverPlayed = true
        XCTAssertEqual(never.evaluate(liked: liked, recent: [],
                                      downloads: [], playlists: [],
                                      stats: stats, now: Date()).count, 1)
        var minPlays = SodaSmartRule()
        minPlays.minPlays = 3
        XCTAssertEqual(minPlays.evaluate(liked: liked, recent: [],
                                         downloads: [], playlists: [],
                                         stats: stats, now: Date())
            .map(\.name), ["乙"])
    }

    @MainActor
    func testMoodPrefsAndRadioHistory() {
        let moods = SodaMoodPrefsStore(defaults: freshDefaults())
        moods.toggleFavourite(.night)
        XCTAssertTrue(moods.isFavourite(.night))
        moods.recordHistory(key: "night")
        moods.recordHistory(key: "happy")
        moods.recordHistory(key: "night")
        XCTAssertEqual(moods.prefs.historyKeys.first, "night")
        XCTAssertEqual(moods.prefs.historyKeys.count, 2)
        let custom = moods.addCustom(name: "开车", keyword: "公路")
        XCTAssertNotNil(custom)
        XCTAssertNil(moods.addCustom(name: "", keyword: "x"))
        if let custom {
            XCTAssertEqual(custom.localMatches(in: [
                song("公路之歌", "歌手", handle: "1"),
                song("别的", "歌手", handle: "2"),
            ]).count, 1)
        }
        let radio = SodaRadioHistoryStore(defaults: freshDefaults())
        radio.record(stationName: "我的电台")
        radio.record(stationName: "流行电台")
        XCTAssertEqual(radio.entries.first?.stationName, "流行电台")
        radio.mergeRestored(radio.entries)
        XCTAssertEqual(radio.entries.count, 2)
    }

    func testDiscoveryCacheFreshness() {
        let now = Date()
        let cached = SodaCachedDiscovery(
            day: Soda30Logic.dayKey(now), savedAtMS: 0,
            daily: [song("甲", "歌手", handle: "1")], roam: [],
            reasons: [:])
        XCTAssertTrue(cached.isFresh(now: now))
        let stale = SodaCachedDiscovery(
            day: "2020-01-01", savedAtMS: 0,
            daily: [song("甲", "歌手", handle: "1")], roam: [],
            reasons: [:])
        XCTAssertFalse(stale.isFresh(now: now))
    }

    func testLibrarySuggestionsAndIncomplete() {
        let liked = (1...5).map {
            song("歌\($0)", "歌手一", album: "专辑一", handle: "\($0)")
        } + [song("孤", "", handle: "9")]
        let suggestions = SodaLibrarySuggestions.suggestions(
            liked: liked, recent: [], downloads: [], playlists: [],
            stats: [])
        XCTAssertFalse(suggestions.isEmpty)
        XCTAssertEqual(SodaLibrarySuggestions.incomplete(liked).count, 1)
        let covered = SodaLibrarySuggestions.suggestions(
            liked: liked, recent: [], downloads: [],
            playlists: [Playlist(name: "歌手一", songs: []),
                        Playlist(name: "专辑一", songs: [])],
            stats: [])
        XCTAssertTrue(covered.isEmpty)
    }

    // Backup carries intelligence records and old files decode.
    func testBackupIntelligenceFieldsDecode() throws {
        let old = Data(#"{"app":"Soda","version":2,"liked":[],"playlists":[],"recent":[],"stats":[]}"#.utf8)
        let decoded = try JSONDecoder().decode(SodaBackup.self, from: old)
        XCTAssertNil(decoded.events)
        XCTAssertNil(decoded.smartRules)
        var backup = SodaBackup(exportedAt: "", liked: [], playlists: [],
                                recent: [], stats: [])
        backup.events = [SodaEvent(type: .downloadCompleted, atMS: 1,
                                   source: "test")]
        backup.smartRules = [SodaSmartRule()]
        let roundTrip = try JSONDecoder().decode(
            SodaBackup.self, from: JSONEncoder().encode(backup))
        XCTAssertEqual(roundTrip.events?.count, 1)
        XCTAssertEqual(roundTrip.smartRules?.count, 1)
    }

    // Drag open / close thresholds match HAoMusic.
    func testDragMetricsThresholds() {
        XCTAssertFalse(SodaDragMetrics.shouldDismiss(
            translation: 110, predicted: 190))
        XCTAssertTrue(SodaDragMetrics.shouldDismiss(
            translation: 111, predicted: 0))
        XCTAssertTrue(SodaDragMetrics.shouldDismiss(
            translation: 40, predicted: 191))
        XCTAssertFalse(SodaDragMetrics.shouldExpand(
            translation: -28, predicted: -72))
        XCTAssertTrue(SodaDragMetrics.shouldExpand(
            translation: -29, predicted: 0))
        XCTAssertTrue(SodaDragMetrics.shouldExpand(
            translation: -10, predicted: -73))
    }

    func testDragProgressScaleAndRubberBand() {
        XCTAssertEqual(SodaMotion.dragProgress(offset: 0,
                                               pageLength: 800), 0)
        XCTAssertEqual(SodaMotion.dragProgress(offset: 400,
                                               pageLength: 800), 0.5)
        XCTAssertEqual(SodaMotion.dragProgress(offset: 1600,
                                               pageLength: 800), 1)
        XCTAssertEqual(SodaMotion.dragScale(progress: 0), 1)
        XCTAssertEqual(SodaMotion.dragScale(progress: 1), 0.94,
                       accuracy: 0.001)
        XCTAssertEqual(SodaMotion.dragCornerRadius(progress: 1), 28)
        // Rubber band resists and keeps the sign.
        XCTAssertLessThan(SodaMotion.rubberBand(56, limit: 56), 56)
        XCTAssertGreaterThan(SodaMotion.rubberBand(-56, limit: 56), -56)
        XCTAssertEqual(SodaMotion.rubberBand(0, limit: 56), 0)
    }
}

final class ShareDeepLinkTests: XCTestCase {
    func testSongShareRoundTrip() {
        let song = Song(name: "晴天", artist: "周杰伦", album: "叶惠美",
                        cover: "https://example.com/c.jpg",
                        durationMS: 269000, platform: .netease,
                        handle: "186016", numericID: "186016")
        let payload = SodaSharePayload.song(song)
        XCTAssertTrue(payload.webURL.absoluteString
            .hasPrefix("https://hao-music-source.hao030610.workers.dev/share?d="))
        // No blocked web link in the text WeChat receives.
        XCTAssertFalse(payload.text.contains("http"))
        guard case .song(let parsed)? = SodaDeepLink.parse(payload.appURL)
        else { return XCTFail("song link did not parse") }
        XCTAssertEqual(parsed.name, "晴天")
        XCTAssertEqual(parsed.artist, "周杰伦")
        XCTAssertEqual(parsed.handle, "186016")
        XCTAssertEqual(parsed.platform, .netease)
        guard case .song? = SodaDeepLink.parse(payload.webURL)
        else { return XCTFail("web link did not parse") }
        // WeChat copy code: the whole share text copied
        // out of WeChat must parse back to the song.
        XCTAssertTrue(payload.text.contains("SODA口令："))
        guard case .song(let copied)? =
                SodaDeepLink.parse(text: payload.text)
        else { return XCTFail("copy code did not parse") }
        XCTAssertEqual(copied.handle, "186016")
    }
    func testArtistAndOwnPlaylistRoundTrip() {
        let artist = SodaSharePayload.artist(
            ArtistHit(id: "6452", name: "周杰伦", cover: nil, detail: ""))
        guard case .artist(let hit)? = SodaDeepLink.parse(artist.appURL)
        else { return XCTFail("artist link did not parse") }
        XCTAssertEqual(hit.id, "6452")
        let list = Playlist(name: "我的歌单", songs: [
            Song(name: "a", artist: "b", platform: .qq, handle: "m1"),
            Song(name: "local", artist: "b", platform: .local, handle: ""),
        ])
        let payload = SodaSharePayload.ownPlaylist(list)
        guard case .ownPlaylist(let parsed)? =
            SodaDeepLink.parse(payload.appURL)
        else { return XCTFail("playlist link did not parse") }
        XCTAssertEqual(parsed.name, "我的歌单")
        XCTAssertEqual(parsed.songs.count, 1)
        XCTAssertEqual(parsed.songs.first?.platform, .qq)
    }
    func testGarbageLinkRejected() {
        XCTAssertNil(SodaDeepLink.parse(
            URL(string: "soda://share/d/not-base64!!")!))
        XCTAssertNil(SodaDeepLink.parse(
            URL(string: "https://example.com/")!))
    }
}
