import Foundation

struct FloatingToolbarLayout {
    let width: Double
    let height: Double
    let panelWidth: Double
    let panelHeight: Double
    let margin: Double

    private func unit(_ value: Double) -> Double {
        value.isFinite ? min(1, max(0, value)) : 0.5
    }
    private func limits(_ length: Double, _ panel: Double) -> (Double, Double) {
        let length = max(0, length)
        let low = min(length / 2, panel / 2 + margin)
        return (low, length - low)
    }
    func position(x: Double, y: Double) -> (x: Double, y: Double) {
        let (left,right) = limits(width,panelWidth)
        let (top,bottom) = limits(height,panelHeight)
        return (left + (right-left)*unit(x), top + (bottom-top)*unit(y))
    }
    func bounded(x: Double, y: Double) -> (x: Double, y: Double) {
        let (left,right) = limits(width,panelWidth)
        let (top,bottom) = limits(height,panelHeight)
        return (x.isFinite ? min(right,max(left,x)) : (left+right)/2,
                y.isFinite ? min(bottom,max(top,y)) : (top+bottom)/2)
    }
    func moved(x: Double, y: Double, dx: Double, dy: Double) -> (x: Double, y: Double) {
        let start = position(x:x,y:y)
        let finish = bounded(x:start.x+dx,y:start.y+dy)
        let (left,right) = limits(width,panelWidth)
        let (top,bottom) = limits(height,panelHeight)
        return (right > left ? unit((finish.x-left)/(right-left)) : unit(x),
                bottom > top ? unit((finish.y-top)/(bottom-top)) : unit(y))
    }
}

/// Direction is fixed for the entire hold, so crossing the midpoint cannot
/// invert the zoom gesture. Use the capsule's center, not the camera icon.
struct HoldZoomGesture {
    let direction: Double
    let pointsPerOctave: Double
    private(set) var factor: Double = 1
    private var lastY: Double
    private var started = false

    init(panelCenterY: Double, height: Double, startY: Double) {
        direction = panelCenterY >= height / 2 ? -1 : 1
        pointsPerOctave = max(76, min(160, height * 0.18))
        lastY = startY
    }

    mutating func update(y: Double, minimum: Double, maximum: Double) -> Double {
        guard y.isFinite, minimum.isFinite, maximum.isFinite, minimum > 0, maximum >= minimum else { return factor }
        let delta = (y-lastY)*direction
        if !started && abs(delta) < 8 { return factor }
        started = true
        lastY = y
        factor = min(maximum, max(minimum, factor * pow(2, delta / pointsPerOctave)))
        return factor
    }

    static func shouldCancel(dx: Double, dy: Double, width: Double) -> Bool {
        abs(dx) > max(64, width * 0.23) && abs(dx) > abs(dy) * 1.4
    }
}

/// Side menu stays inside the current viewport and does not cover the capsule.
struct ClipboardPickerLayout {
    let x: Double, y: Double, width: Double, height: Double
    init(viewWidth: Double, viewHeight: Double, panelMinX: Double, panelMaxX: Double,
         anchorY: Double, count: Int) {
        let margin = 8.0, gap = 8.0
        let left = max(0, panelMinX - margin - gap)
        let right = max(0, viewWidth - margin - gap - panelMaxX)
        width = min(248, max(left,right))
        height = min(max(0, viewHeight - 2*margin), 40 + Double(max(1,count))*54)
        x = left >= right ? panelMinX-gap-width : panelMaxX+gap
        y = max(margin, min(viewHeight-margin-height, anchorY-36-27))
    }
}
