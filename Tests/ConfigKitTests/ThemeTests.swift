import XCTest
@testable import ConfigKit

final class ThemeTests: XCTestCase {

    private func decode(_ json: String) throws -> Appearance {
        try JSONDecoder().decode(Appearance.self, from: Data(json.utf8))
    }

    func testOldFileLoadsWithNoCustomFill() throws {
        let a = try decode(##"{ "edge": "top", "iconSize": 64, "style": "solid", "tintHex": "#0A84FF" }"##)
        XCTAssertEqual(a.style, .solid)
        XCTAssertNil(a.fill)
        XCTAssertNil(a.fillHex)
        XCTAssertNil(a.imagePath)
        XCTAssertEqual(a.gradientAngle, 0)
        XCTAssertNil(a.resolvedFill(fileExists: { _ in true }))
    }

    func testBadValuesFallBackInsteadOfFailing() throws {
        let a = try decode(#"""
        { "fill": "plaid", "fillHex": "red", "fillHex2": 42, "gradientAngle": "steep", "imagePath": "" }
        """#)
        XCTAssertNil(a.fill)
        XCTAssertNil(a.fillHex)
        XCTAssertNil(a.fillHex2)
        XCTAssertEqual(a.gradientAngle, 0)
        XCTAssertNil(a.imagePath)
        XCTAssertEqual(a.iconSize, 52)          // the rest of the file still loads
    }

    func testAngleIsClamped() throws {
        XCTAssertEqual(try decode(#"{ "gradientAngle": 900 }"#).gradientAngle, 360)
        XCTAssertEqual(try decode(#"{ "gradientAngle": -45 }"#).gradientAngle, 0)
        XCTAssertEqual(try decode(#"{ "gradientAngle": 135 }"#).gradientAngle, 135)
    }

    func testRoundTripKeepsCustomFill() throws {
        var a = Appearance()
        a.fill = .gradient
        a.fillHex = "#112233"
        a.fillHex2 = "#445566"
        a.gradientAngle = 45
        a.imagePath = "/tmp/x.png"
        let back = try JSONDecoder().decode(Appearance.self, from: JSONEncoder().encode(a))
        XCTAssertEqual(back, a)
    }

    func testResolvedFill() {
        var a = Appearance()
        a.fill = .color
        XCTAssertNil(a.resolvedFill(), "no colour yet: today's look")
        a.fillHex = "#2B2D31"
        XCTAssertEqual(a.resolvedFill(), .color("#2B2D31"))

        a.fill = .gradient
        XCTAssertNil(a.resolvedFill(), "half a gradient falls back")
        a.fillHex2 = "#5E5CE6"
        a.gradientAngle = 90
        XCTAssertEqual(a.resolvedFill(), .gradient("#2B2D31", "#5E5CE6", angle: 90))
        XCTAssertEqual(a.resolvedFill()?.solidHex, "#2B2D31")
    }

    func testMissingImageFallsBack() {
        var a = Appearance()
        a.fill = .image
        XCTAssertNil(a.resolvedFill(fileExists: { _ in true }), "no path chosen")
        a.imagePath = "/gone.png"
        XCTAssertNil(a.resolvedFill(fileExists: { _ in false }))
        XCTAssertEqual(a.resolvedFill(fileExists: { _ in true }), .image("/gone.png"))
        XCTAssertNil(Appearance.ResolvedFill.image("/x").solidHex)
    }

    func testIsHex() {
        XCTAssertTrue(Appearance.isHex("#A1b2C3"))
        XCTAssertTrue(Appearance.isHex("A1B2C3FF"))
        XCTAssertFalse(Appearance.isHex("#A1B2"))
        XCTAssertFalse(Appearance.isHex("#GGGGGG"))
    }

    func testThemesApplyAndClearFill() {
        let names = Appearance.themes.map(\.name)
        XCTAssertEqual(Set(names).count, names.count, "theme names are menu ids")
        var a = Appearance()
        let aurora = Appearance.themes.first { $0.name == "Aurora" }!
        a.apply(aurora)
        if case .gradient? = a.resolvedFill() {} else { XCTFail("Aurora is a gradient") }
        a.apply(Appearance.themes.first { $0.name == "Frosted" }!)
        XCTAssertNil(a.fill)
        XCTAssertEqual(a.style, .classic)
        for t in Appearance.themes where t.fill != nil {
            var b = Appearance()
            b.apply(t)
            XCTAssertNotNil(b.resolvedFill(), "\(t.name) must draw")
        }
    }

    func testThemesRoundTripCodableAndStayInRange() throws {
        for t in Appearance.themes {
            let back = try JSONDecoder().decode(Appearance.Theme.self, from: JSONEncoder().encode(t))
            XCTAssertEqual(back, t, t.name)
            XCTAssertTrue((0...40).contains(t.cornerRadius), "\(t.name) corner radius")
            XCTAssertTrue((0.2...1).contains(t.backgroundOpacity), "\(t.name) opacity")
            XCTAssertTrue((0...360).contains(t.gradientAngle), "\(t.name) angle")
            for hex in [t.tintHex, t.fillHex, t.fillHex2].compactMap({ $0 }) {
                XCTAssertTrue(Appearance.isHex(hex), "\(t.name) hex \(hex)")
            }
            // Applied and saved, the look survives the clamping decoder unchanged.
            var a = Appearance()
            a.apply(t)
            XCTAssertEqual(try JSONDecoder().decode(Appearance.self, from: JSONEncoder().encode(a)), a, t.name)
        }
    }
}

final class LenientPrefsTests: XCTestCase {
    func testWrongTypesFallBackInsteadOfFailingTheWholeConfig() throws {
        let json = #"{"dwellClick":1,"highContrast":"yes","labelSize":"13","dwellDelay":2,"labelBold":true}"#
        let prefs = try JSONDecoder().decode(AccessPrefs.self, from: Data(json.utf8))
        XCTAssertFalse(prefs.dwellClick)
        XCTAssertFalse(prefs.highContrast)
        XCTAssertEqual(prefs.labelSize, AccessPrefs().labelSize)
        XCTAssertEqual(prefs.dwellDelay, 2)
        XCTAssertTrue(prefs.labelBold)
        let app = try JSONDecoder().decode(AppPrefs.self, from: Data(#"{"showBadge":"no","label":5}"#.utf8))
        XCTAssertTrue(app.showBadge)
        XCTAssertNil(app.label)
    }
}
