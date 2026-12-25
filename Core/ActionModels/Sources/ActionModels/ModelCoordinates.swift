import StardiveProtocol

/// The space in which a model is shown positions and writes `tap_xy` points.
public enum ModelCoordinates: Sendable, Equatable {
    /// Screen points, origin top left, the space `Action.tapPoint` uses.
    case points
    /// 0 to 1000 across the screen's width and down its height. Gemini models write tap points
    /// this way whatever the prompt says, so they are shown positions this way too.
    case normalized1000

    /// A point in screen points, expressed in this space for a screen of `width` by `height`.
    func fromScreen(x: Double, y: Double, width: Double, height: Double) -> (x: Double, y: Double) {
        switch self {
        case .points: (x, y)
        case .normalized1000: (width > 0 ? x * 1000 / width : 0, height > 0 ? y * 1000 / height : 0)
        }
    }

    /// `action` with point coordinates written in this space converted to screen points.
    func toScreen(_ action: Action, width: Double, height: Double) -> Action {
        guard self == .normalized1000 else { return action }
        // Keep out-of-range coordinates off screen so the loop rejects them instead of tapping an edge.
        func points(_ value: Double, extent: Double) -> Double {
            let scaled = value * extent / 1000
            return (0...1000).contains(value) ? scaled.rounded() : scaled
        }
        switch action {
        case .tapPoint(let x, let y):
            return .tapPoint(x: points(x, extent: width), y: points(y, extent: height))
        case .doubleTap(let x, let y):
            return .doubleTap(x: points(x, extent: width), y: points(y, extent: height))
        case .longPress(let x, let y, let duration):
            return .longPress(x: points(x, extent: width), y: points(y, extent: height), duration: duration)
        case .drag(let fx, let fy, let tx, let ty, let duration):
            return .drag(fromX: points(fx, extent: width), fromY: points(fy, extent: height),
                         toX: points(tx, extent: width), toY: points(ty, extent: height), duration: duration)
        default:
            return action
        }
    }

    /// `action` with point coordinates in screen points converted to this space.
    func fromScreen(_ action: Action, width: Double, height: Double) -> Action {
        guard self == .normalized1000 else { return action }
        switch action {
        case .tapPoint(let x, let y):
            let p = fromScreen(x: x, y: y, width: width, height: height)
            return .tapPoint(x: p.x.rounded(), y: p.y.rounded())
        case .doubleTap(let x, let y):
            let p = fromScreen(x: x, y: y, width: width, height: height)
            return .doubleTap(x: p.x.rounded(), y: p.y.rounded())
        case .longPress(let x, let y, let duration):
            let p = fromScreen(x: x, y: y, width: width, height: height)
            return .longPress(x: p.x.rounded(), y: p.y.rounded(), duration: duration)
        case .drag(let fx, let fy, let tx, let ty, let duration):
            let p1 = fromScreen(x: fx, y: fy, width: width, height: height)
            let p2 = fromScreen(x: tx, y: ty, width: width, height: height)
            return .drag(fromX: p1.x.rounded(), fromY: p1.y.rounded(),
                         toX: p2.x.rounded(), toY: p2.y.rounded(), duration: duration)
        default:
            return action
        }
    }
}
