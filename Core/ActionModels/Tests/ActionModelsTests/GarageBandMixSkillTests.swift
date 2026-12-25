import XCTest
import StardiveProtocol
@testable import ActionModels

final class GarageBandMixSkillTests: XCTestCase {
    func testParsesAndFormatsMixGestures() {
        XCTAssertEqual(ActionLine.parse("drag 100 200 100 140"), .drag(fromX: 100, fromY: 200, toX: 100, toY: 140, duration: 0.45))
        XCTAssertEqual(ActionLine.parse("drag 100, 200 -> 160, 200 0.6s"), .drag(fromX: 100, fromY: 200, toX: 160, toY: 200, duration: 0.6))
        XCTAssertEqual(ActionLine.parse("drag(from_x=10, from_y=20, to_x=50, to_y=20, duration=0.4)"),
                       .drag(fromX: 10, fromY: 20, toX: 50, toY: 20, duration: 0.4))
        XCTAssertEqual(ActionLine.parse("double_tap 240 180"), .doubleTap(x: 240, y: 180))
        XCTAssertEqual(ActionLine.parse("double-tap(240, 180)"), .doubleTap(x: 240, y: 180))
        XCTAssertEqual(ActionLine.parse("long_press 300 400"), .longPress(x: 300, y: 400, duration: 0.7))
        XCTAssertEqual(ActionLine.parse("long_press 300 400 1.2s"), .longPress(x: 300, y: 400, duration: 1.2))

        XCTAssertEqual(ActionLine.format(.drag(fromX: 10, fromY: 20, toX: 30, toY: 20)), "drag 10 20 30 20")
        XCTAssertEqual(ActionLine.format(.drag(fromX: 10, fromY: 20, toX: 30, toY: 20, duration: 0.6)), "drag 10 20 30 20 0.6")
        XCTAssertEqual(ActionLine.format(.doubleTap(x: 240, y: 180)), "double_tap 240 180")
        XCTAssertEqual(ActionLine.format(.longPress(x: 300, y: 400)), "long_press 300 400")
        XCTAssertEqual(ActionLine.format(.longPress(x: 300, y: 400, duration: 1.1)), "long_press 300 400 1.1")
    }

    func testActionLineParserSplitsChainedGestures() {
        var parser = ActionLineParser()
        let actions = parser.feed("drag 100 200 140 200, double_tap 100 200\n")
        XCTAssertEqual(actions, [
            .drag(fromX: 100, fromY: 200, toX: 140, toY: 200, duration: 0.45),
            .doubleTap(x: 100, y: 200),
        ])
    }

    func testNormalizedCoordinatesConvertMixGestures() {
        let drag = Action.drag(fromX: 500, fromY: 250, toX: 600, toY: 250, duration: 0.4)
        XCTAssertEqual(ModelCoordinates.normalized1000.toScreen(drag, width: 1000, height: 800),
                       .drag(fromX: 500, fromY: 200, toX: 600, toY: 200, duration: 0.4))
        XCTAssertEqual(ModelCoordinates.normalized1000.toScreen(.doubleTap(x: 250, y: 500), width: 400, height: 800),
                       .doubleTap(x: 100, y: 400))
        XCTAssertEqual(ModelCoordinates.normalized1000.toScreen(.longPress(x: 500, y: 500, duration: 0.8), width: 400, height: 800),
                       .longPress(x: 200, y: 400, duration: 0.8))
    }

    func testGarageBandSkillActivatesConditionally() {
        let gbScreen = Observation(jpeg: nil, width: 1194, height: 834, elements: [
            ScreenElement(index: 1, kind: "Slider", label: "Volume (-2.0 dB)", x: 130, y: 160, width: 220, height: 32),
        ], appBundleID: "com.apple.mobilegarageband")
        let calcScreen = Observation(jpeg: nil, width: 440, height: 956, elements: [
            ScreenElement(index: 1, kind: "Slider", label: "Brightness", x: 100, y: 200, width: 200, height: 30),
        ], appBundleID: "com.apple.calculator")

        let gbReq = ModelRequest(instruction: "baisse un peu le volume", observation: gbScreen)
        let keywordReq = ModelRequest(instruction: "baisse la reverb de 2 dB", observation: calcScreen)
        let calcReq = ModelRequest(instruction: "Work out 7 times 8", observation: calcScreen)

        XCTAssertTrue(GarageBandMixSkill.isActive(for: gbReq))
        XCTAssertTrue(GarageBandMixSkill.isActive(for: keywordReq))
        XCTAssertFalse(GarageBandMixSkill.isActive(for: calcReq))

        XCTAssertTrue(ActionPrompt.system(for: gbReq).contains("GarageBand Mix Control Skill"))
        XCTAssertFalse(ActionPrompt.system(for: calcReq).contains("GarageBand Mix Control Skill"))

        XCTAssertTrue(ActionPrompt.userText(for: gbReq).contains(#"1 Slider "Volume (-2.0 dB)" at 240,176 [220x32]"#))
        XCTAssertFalse(ActionPrompt.userText(for: calcReq).contains("[200x30]"))
    }
}
