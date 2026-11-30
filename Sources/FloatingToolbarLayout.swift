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
