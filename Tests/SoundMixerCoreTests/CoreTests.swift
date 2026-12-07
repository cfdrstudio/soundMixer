import XCTest
@testable import SoundMixerCore

final class BiquadTests: XCTestCase {
    let fs = 48_000.0

    func testPeakingHitsItsGainAtCentre() {
        let b = Biquad(Filter(type: .peaking, frequency: 1000, gainDB: 6, q: 1.41), sampleRate: fs)
        XCTAssertEqual(b.magnitudeDB(at: 1000, sampleRate: fs), 6, accuracy: 0.01)
        XCTAssertEqual(b.magnitudeDB(at: 20, sampleRate: fs), 0, accuracy: 0.05)
    }

    func testShelves() {
        let low = Biquad(Filter(type: .lowShelf, frequency: 105, gainDB: 5.5, q: 0.7), sampleRate: fs)
        XCTAssertEqual(low.magnitudeDB(at: 5, sampleRate: fs), 5.5, accuracy: 0.1)
        XCTAssertEqual(low.magnitudeDB(at: 10_000, sampleRate: fs), 0, accuracy: 0.1)
        let high = Biquad(Filter(type: .highShelf, frequency: 10_000, gainDB: -4, q: 0.7), sampleRate: fs)
        XCTAssertEqual(high.magnitudeDB(at: 23_000, sampleRate: fs), -4, accuracy: 0.1)
        XCTAssertEqual(high.magnitudeDB(at: 100, sampleRate: fs), 0, accuracy: 0.1)
    }

    func testAboveNyquistIsIgnored() {
        XCTAssertEqual(Biquad(Filter(type: .peaking, frequency: 16_000, gainDB: 6, q: 1), sampleRate: 16_000), .identity)
    }
}

final class DSPProcessorTests: XCTestCase {
    private func run(_ dsp: DSPProcessor, _ input: [Float]) -> (l: [Float], r: [Float]) {
        var l = [Float](repeating: 0, count: input.count)
        var r = l
        input.withUnsafeBufferPointer { i in
            l.withUnsafeMutableBufferPointer { ol in
                r.withUnsafeMutableBufferPointer { or in
                    dsp.process(inL: i.baseAddress!, inR: i.baseAddress!, inStride: 1,
                                outL: ol.baseAddress!, outR: or.baseAddress!, outStride: 1, frames: input.count)
                }
            }
        }
        return (l, r)
    }

    func testUnityGainIsBitExact() {
        let dsp = DSPProcessor()
        dsp.update(gain: 1, filters: [])
        let input: [Float] = [0, 0.5, -0.99, 1]
        XCTAssertEqual(run(dsp, input).l, input)
    }

    func testMuteAndAttenuate() {
        let dsp = DSPProcessor()
        dsp.update(gain: 0, filters: [])
        XCTAssertEqual(run(dsp, [0.5, -0.5]).r, [0, 0])
        dsp.update(gain: 0.5, filters: [])
        _ = run(dsp, [0, 0])  // ramp
        XCTAssertEqual(run(dsp, [0.5, -0.5]).l, [0.25, -0.25])
    }

    func testBoostNeverExceedsFullScale() {
        let dsp = DSPProcessor()
        dsp.update(gain: 4, filters: [])
        let out = run(dsp, [0.1, 0.9, -1, 1]).l
        XCTAssertEqual(out[0], 0.4, accuracy: 1e-6)
        XCTAssertTrue(out.allSatisfy { abs($0) <= 1 })
    }

    func testFilterRecoversFromNaN() {
        let dsp = DSPProcessor()
        dsp.update(gain: 1, filters: [Biquad(Filter(type: .peaking, frequency: 1000, gainDB: 6, q: 1), sampleRate: 48_000)])
        _ = run(dsp, [.nan, 0])
        XCTAssertTrue(run(dsp, [0.1, 0.1]).l.allSatisfy(\.isFinite))
    }

    func testMonoOutputAverages() {
        let dsp = DSPProcessor()
        let l: [Float] = [1, 0.5], r: [Float] = [0, 0.5]
        var out = [Float](repeating: 9, count: 2)
        l.withUnsafeBufferPointer { a in r.withUnsafeBufferPointer { b in out.withUnsafeMutableBufferPointer { o in
            dsp.process(inL: a.baseAddress!, inR: b.baseAddress!, inStride: 1,
                        outL: o.baseAddress!, outR: nil, outStride: 1, frames: 2)
        } } }
        XCTAssertEqual(out, [0.5, 0.5])
    }
}

final class PresetTests: XCTestCase {
    func testTwentyPresetsInFiveCategories() {
        XCTAssertEqual(EQPresets.all.count, 20)
        XCTAssertEqual(Set(EQPresets.all.map(\.category)), Set(EQPresets.categories))
        XCTAssertEqual(EQPresets.categories.count, 5)
        XCTAssertEqual(Set(EQPresets.all.map(\.name)).count, 20)
        for p in EQPresets.all {
            XCTAssertEqual(p.gains.count, 10, p.name)
            XCTAssertTrue(p.gains.allSatisfy(EQ.gainRange.contains), p.name)
        }
    }
}

final class AutoEQTests: XCTestCase {
    func testParsesProfile() throws {
        let text = """
        Preamp: -6.0 dB
        Filter 1: ON LSC Fc 105 Hz Gain 5.5 dB Q 0.70
        Filter 2: ON PK Fc 180 Hz Gain -3.3 dB Q 0.57
        Filter 3: ON HSC Fc 10000 Hz Gain -1.1 dB Q 0.70
        Filter 4: OFF PK Fc 50 Hz Gain 9 dB Q 1
        """
        let p = try XCTUnwrap(CorrectionProfile.parse(text, name: "X"))
        XCTAssertEqual(p.preampDB, -6)
        XCTAssertEqual(p.filters.map(\.type), [.lowShelf, .peaking, .highShelf])
        XCTAssertEqual(p.filters[1], Filter(type: .peaking, frequency: 180, gainDB: -3.3, q: 0.57))
        XCTAssertNil(CorrectionProfile.parse("<html>404</html>", name: "X"))
    }

    func testParsesIndexAndBuildsURL() throws {
        let md = """
        # Index
        - [1MORE Aero (ANC On)](./HypetheSonics/GRAS%20RA0045%20in-ear/1MORE%20Aero%20(ANC%20On)) by HypetheSonics on GRAS RA0045
        - [1MORE ComfoBuds Mini](./DHRME/in-ear/1MORE%20ComfoBuds%20Mini) by DHRME
        """
        let entries = AutoEQIndex.parse(md)
        XCTAssertEqual(entries.map(\.name), ["1MORE Aero (ANC On)", "1MORE ComfoBuds Mini"])
        XCTAssertEqual(entries[1].source, "DHRME")
        XCTAssertEqual(AutoEQIndex.profileURL(for: entries[0])?.absoluteString,
                       AutoEQIndex.baseURL + "HypetheSonics/GRAS%20RA0045%20in-ear/1MORE%20Aero%20(ANC%20On)/1MORE%20Aero%20(ANC%20On)%20ParametricEQ.txt")
        XCTAssertEqual(AutoEQIndex.search(entries, query: "aero 1more").count, 1)
        XCTAssertNil(AutoEQIndex.profileURL(for: HeadphoneEntry(name: "x", path: "../../x", source: "")))
    }
}

final class RoutingAndSettingsTests: XCTestCase {
    func testTargetsFallBackToDefault() {
        XCTAssertEqual(Routing.targets(chosen: ["a", "b"], connected: ["b", "c"], defaultUID: "c"), ["b"])
        XCTAssertEqual(Routing.targets(chosen: ["a"], connected: ["c"], defaultUID: "c"), ["c"])
        XCTAssertEqual(Routing.targets(chosen: [], connected: ["c"], defaultUID: nil), [])
        XCTAssertEqual(Routing.preferredOutput(priority: ["x", "y"], connected: ["y"]), "y")
    }

    func testRoundTripAndMissingKeys() throws {
        var s = Settings()
        var app = AppSettings(name: "Music")
        app.volume = 2.5
        app.outputUIDs = ["a", "b"]
        s.apps["com.apple.Music"] = app
        XCTAssertEqual(try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(s)), s)
        let sparse = try JSONDecoder().decode(Settings.self, from: Data("{}".utf8))
        XCTAssertEqual(sparse, Settings())
    }
}

final class URLCommandTests: XCTestCase {
    private func parse(_ s: String) -> URLCommand? { URLCommand(url: URL(string: s)!) }

    func testCommands() {
        XCTAssertEqual(parse("soundmixer://set-volume?app=com.spotify.client&volume=150"),
                       .setVolume(app: "com.spotify.client", percent: 150))
        XCTAssertEqual(parse("soundmixer://set-volume?app=Spotify&volume=9000"), .setVolume(app: "Spotify", percent: 400))
        XCTAssertEqual(parse("soundmixer://toggle-mute?app=Discord"), .mute(app: "Discord", .toggle))
        XCTAssertEqual(parse("soundmixer://route?app=Spotify&device=MacBook%20Pro%20Speakers&device=External%20Headphones"),
                       .route(app: "Spotify", devices: ["MacBook Pro Speakers", "External Headphones"]))
        XCTAssertEqual(parse("soundmixer://set-eq?preset=Rock"), .setEQ(app: nil, preset: "Rock"))
    }

    func testRejectsBadInput() {
        XCTAssertNil(parse("soundmixer://set-volume?app=x&volume=nan"))
        XCTAssertNil(parse("soundmixer://set-volume?volume=10"))
        XCTAssertNil(parse("soundmixer://explode"))
        XCTAssertNil(parse("https://set-volume?app=x&volume=10"))
    }
}

final class DDCTests: XCTestCase {
    func testPackets() {
        let set = DDC.setPacket(code: DDC.volumeCode, value: 50)
        XCTAssertEqual(Array(set.dropLast()), [0x84, 0x03, 0x62, 0x00, 0x32])
        XCTAssertEqual(set.last, set.dropLast().reduce(0x6E ^ 0x51, ^))
        XCTAssertEqual(Array(DDC.getPacket(code: 0x62).dropLast()), [0x82, 0x01, 0x62])
    }

    func testReply() {
        var r: [UInt8] = [0x6E, 0x88, 0x02, 0x00, 0x62, 0x00, 0x00, 0x64, 0x00, 0x2A]
        r.append(r.reduce(0x50, ^))
        let v = DDC.parseReply(r, code: 0x62)
        XCTAssertEqual(v?.current, 42)
        XCTAssertEqual(v?.maximum, 100)
        r[9] = 1
        XCTAssertNil(DDC.parseReply(r, code: 0x62))
    }
}
