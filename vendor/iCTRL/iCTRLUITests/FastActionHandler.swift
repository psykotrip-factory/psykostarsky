// Modified by the Stardive project (2026) from OpenMinis/iCTRL: adds the `tap_points` method.
// Every change to this file is described in vendor/VENDORED.md.

import XCTest

class FastActionHandler {
    /// Where the last tap/press landed, for the settle check to watch that
    /// spot as well as the whole screen. Cleared per call by the dispatcher.
    var lastTouchPoint: CGPoint?
    /// The last single tap and when, kept across calls: typing that has to
    /// re-focus a field taps it again there.
    private(set) var lastTap: (point: CGPoint, at: Date)?
    private let app: XCUIApplication

    init(app: XCUIApplication) {
        self.app = app
    }

    /// Remembers the last concrete device orientation so an iPad lying flat (.faceUp/.faceDown)
    /// keeps .landscapeRight instead of flipping 180° to a hardcoded .landscapeLeft.
    private static var lastKnownOrientation: UIInterfaceOrientation = .portrait

    /// Creates a synthesized event record stamped with the live UIInterfaceOrientation so taps
    /// on iPad in Landscape land on the exact visible pixels instead of being rotated 90 degrees.
    static func makeEventRecord(name: String, app: XCUIApplication? = nil) -> XCSynthesizedEventRecord {
        let dev = XCUIDevice.shared.orientation
        let uiOrientation: UIInterfaceOrientation
        switch dev {
        case .portrait:
            uiOrientation = .portrait
            lastKnownOrientation = uiOrientation
        case .portraitUpsideDown:
            uiOrientation = .portraitUpsideDown
            lastKnownOrientation = uiOrientation
        case .landscapeLeft:
            uiOrientation = .landscapeRight
            lastKnownOrientation = uiOrientation
        case .landscapeRight:
            uiOrientation = .landscapeLeft
            lastKnownOrientation = uiOrientation
        default:
            if let f = app?.frame, f.width > 0, f.height > 0 {
                let frameIsLandscape = f.width > f.height
                if lastKnownOrientation.isLandscape == frameIsLandscape {
                    uiOrientation = lastKnownOrientation
                } else {
                    uiOrientation = frameIsLandscape ? .landscapeLeft : .portrait
                }
            } else {
                uiOrientation = lastKnownOrientation
            }
        }
        return XCSynthesizedEventRecord(name: name, interfaceOrientation: uiOrientation)
    }

    /// Taps one or more points using Apple's public `XCUICoordinate` API anchored on the
    /// full-screen SpringBoard app so iPadOS handles landscape rotation natively instead of
    /// relying on private `XCSynthesizedEventRecord` orientation flags.
    func tapSequence(_ points: [CGPoint], gap: TimeInterval = 0.1) -> Bool {
        guard !points.isEmpty else { return true }
        let origin = app.coordinate(withNormalizedOffset: .zero)
        for (i, p) in points.enumerated() {
            let reason = ObjCException.catching {
                origin.withOffset(CGVector(dx: p.x, dy: p.y)).tap()
            }
            if let reason {
                iCTRLUITests.logBuffer.append("❌ XCUICoordinate tap failed at (\(Int(p.x)),\(Int(p.y))): \(reason)")
                return false
            }
            if i < points.count - 1, gap > 0 {
                Thread.sleep(forTimeInterval: gap)
            }
        }
        return true
    }

    /// Stardive addition (vendor/VENDORED.md): records a tap sent through `tapSequence` as the
    /// last tap, as `fastTap` does for its own. Typing that has to re-focus a field taps there.
    func noteTap(at point: CGPoint) {
        lastTouchPoint = point
        lastTap = (point, Date())
    }

    func fastTap(x: Double, y: Double) -> ([String: JSONValue]?, JSONRPCError?) {
        lastTouchPoint = CGPoint(x: x, y: y)
        lastTap = (CGPoint(x: x, y: y), Date())
        let origin = app.coordinate(withNormalizedOffset: .zero)
        if let reason = ObjCException.catching({
            origin.withOffset(CGVector(dx: x, dy: y)).tap()
        }) {
            return (nil, .serverError("Fast tap failed: \(reason)"))
        }
        return (["message": .string("Fast tapped via XCUICoordinate at (\(x), \(y))")], nil)
    }

    /// Two taps back to back, each its own synthesize call and no sleep between.
    /// Spacing is then whatever two IPC round-trips cost — not controlled by us,
    /// which is the whole risk: too slow and the system sees two single taps.
    func fastDoubleTapSeparate(x: Double, y: Double) -> ([String: JSONValue]?, JSONRPCError?) {
        let first = fastTap(x: x, y: y)
        if let err = first.1 { return (nil, err) }
        let second = fastTap(x: x, y: y)
        if let err = second.1 { return (nil, err) }
        return (["message": .string("Fast double tapped at (\(x), \(y)) (two records)")], nil)
    }

    /// Two taps close enough together to read as a double tap.
    ///
    /// Both presses live in ONE event path, so their spacing is set by the
    /// offsets below and nothing else. Sending two separate fastTap calls does
    /// NOT work: each is its own synthesize round-trip, so the real gap is the
    /// sleep plus two IPC hops — past the ~250ms system window, and TikTok read
    /// it as a single tap (the video paused instead of liking).
    func fastDoubleTap(x: Double, y: Double) -> ([String: JSONValue]?, JSONRPCError?) {
        lastTouchPoint = CGPoint(x: x, y: y)
        let origin = app.coordinate(withNormalizedOffset: .zero)
        if let reason = ObjCException.catching({
            origin.withOffset(CGVector(dx: x, dy: y)).doubleTap()
        }) {
            return (nil, .serverError("Fast double tap failed: \(reason)"))
        }
        return (["message": .string("Fast double tapped via XCUICoordinate at (\(x), \(y))")], nil)
    }

    /// Press and hold at a point. Same synthesized path as fastTap, just holding
    /// the touch down for `duration` before lifting, so it never pays the
    /// quiescence wait that XCUICoordinate.press(forDuration:) does.
    func fastLongPress(x: Double, y: Double, duration: Double) -> ([String: JSONValue]?, JSONRPCError?) {
        lastTouchPoint = CGPoint(x: x, y: y)
        let origin = app.coordinate(withNormalizedOffset: .zero)
        if let reason = ObjCException.catching({
            origin.withOffset(CGVector(dx: x, dy: y)).press(forDuration: duration)
        }) {
            return (nil, .serverError("Fast long press failed: \(reason)"))
        }
        return (["message": .string("Fast long-pressed via XCUICoordinate at (\(x), \(y)) for \(duration)s")], nil)
    }

    /// `hold`: how long the finger rests at the end before lifting. A finger
    /// that stops before it lifts leaves with no velocity, so the content
    /// stops where the drag ended — no momentum, whatever the drag speed.
    func fastSwipe(fromX: Double, fromY: Double, toX: Double, toY: Double, duration: Double = 0.3,
                   hold: Double = 0.05) -> ([String: JSONValue]?, JSONRPCError?) {
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let start = origin.withOffset(CGVector(dx: fromX, dy: fromY))
        let end = origin.withOffset(CGVector(dx: toX, dy: toY))
        if let reason = ObjCException.catching({
            start.press(forDuration: max(0.01, hold), thenDragTo: end)
        }) {
            return (nil, .serverError("Fast swipe failed: \(reason)"))
        }
        return (["message": .string("Swiped via XCUICoordinate from (\(Int(fromX)),\(Int(fromY))) to (\(Int(toX)),\(Int(toY)))")], nil)
    }

    func fastTypeText(_ text: String) -> ([String: JSONValue]?, JSONRPCError?) {
        let eventRecord = Self.makeEventRecord(name: "Fast Type", app: app)
        let eventPath = XCPointerEventPath(forTextInput: ())
        eventPath.typeText(text, atOffset: 0.0, typingSpeed: 60, shouldRedact: false)
        eventRecord.add(eventPath)

        do {
            try eventRecord.synthesize()
            return (["message": .string("Fast typed: \(text)")], nil)
        } catch {
            return (nil, .serverError("Fast type failed: \(error.localizedDescription)"))
        }
    }
}
