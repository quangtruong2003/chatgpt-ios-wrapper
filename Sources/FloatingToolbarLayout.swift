import Foundation

struct FloatingToolbarLayout {
    let width: Double
    let height: Double
    let panelWidth: Double
    let panelHeight: Double
    let margin: Double
    let safeAreaTop: Double
    let safeAreaBottom: Double
    let safeAreaLeft: Double
    let safeAreaRight: Double

    init(width: Double, height: Double, panelWidth: Double, panelHeight: Double, margin: Double,
         safeAreaTop: Double = 0, safeAreaBottom: Double = 0,
         safeAreaLeft: Double = 0, safeAreaRight: Double = 0) {
        self.width = width
        self.height = height
        self.panelWidth = panelWidth
        self.panelHeight = panelHeight
        self.margin = margin
        self.safeAreaTop = safeAreaTop
        self.safeAreaBottom = safeAreaBottom
        self.safeAreaLeft = safeAreaLeft
        self.safeAreaRight = safeAreaRight
    }

    private func unit(_ value: Double) -> Double {
        value.isFinite ? min(1, max(0, value)) : 0.5
    }

    private func limits(_ length: Double, _ panel: Double, leadingInset: Double, trailingInset: Double) -> (Double, Double) {
        let safeLength = max(0, length)
        let leading = leadingInset.isFinite ? max(0, leadingInset) : 0
        let trailing = trailingInset.isFinite ? max(0, trailingInset) : 0
        let low = leading + panel / 2 + margin
        let high = safeLength - trailing - panel / 2 - margin
        if high >= low { return (low, high) }
        let center = min(safeLength / 2, max(0, (leading + safeLength - trailing) / 2))
        return (center, center)
    }

    func position(x: Double, y: Double) -> (x: Double, y: Double) {
        let (left,right) = limits(width,panelWidth,leadingInset:safeAreaLeft,trailingInset:safeAreaRight)
        let (top,bottom) = limits(height,panelHeight,leadingInset:safeAreaTop,trailingInset:safeAreaBottom)
        return (left + (right-left)*unit(x), top + (bottom-top)*unit(y))
    }

    private static func rubberband(_ overshoot: Double, dimension: Double = 32, constant: Double = 0.35) -> Double {
        guard overshoot != 0, dimension > 0 else { return 0 }
        let sign = overshoot < 0 ? -1.0 : 1.0
        let magnitude = abs(overshoot)
        return sign * (magnitude * dimension * constant) / (dimension + constant * magnitude)
    }

    func bounded(x: Double, y: Double) -> (x: Double, y: Double) {
        let (left,right) = limits(width,panelWidth,leadingInset:safeAreaLeft,trailingInset:safeAreaRight)
        let (top,bottom) = limits(height,panelHeight,leadingInset:safeAreaTop,trailingInset:safeAreaBottom)
        return (x.isFinite ? min(right,max(left,x)) : (left+right)/2,
                y.isFinite ? min(bottom,max(top,y)) : (top+bottom)/2)
    }

    func rubberbanded(x: Double, y: Double) -> (x: Double, y: Double) {
        let (left, right) = limits(width, panelWidth, leadingInset: safeAreaLeft, trailingInset: safeAreaRight)
        let (top, bottom) = limits(height, panelHeight, leadingInset: safeAreaTop, trailingInset: safeAreaBottom)
        let resolve = { (value: Double, low: Double, high: Double, span: Double) -> Double in
            guard value.isFinite else { return (low + high) / 2 }
            let adjusted: Double
            if value < low {
                adjusted = low + Self.rubberband(value - low)
            } else if value > high {
                adjusted = high + Self.rubberband(value - high)
            } else {
                adjusted = value
            }
            let half = min(max(0, span) / 2, 16.0)
            return min(max(half, span - half), max(half, adjusted))
        }
        return (resolve(x, left, right, width), resolve(y, top, bottom, height))
    }

    func moved(x: Double, y: Double, dx: Double, dy: Double) -> (x: Double, y: Double) {
        let start = position(x:x,y:y)
        let finish = bounded(x:start.x+dx,y:start.y+dy)
        let (left,right) = limits(width,panelWidth,leadingInset:safeAreaLeft,trailingInset:safeAreaRight)
        let (top,bottom) = limits(height,panelHeight,leadingInset:safeAreaTop,trailingInset:safeAreaBottom)
        return (right > left ? unit((finish.x-left)/(right-left)) : unit(x),
                bottom > top ? unit((finish.y-top)/(bottom-top)) : unit(y))
    }
}

/// A single native coordinate space for both the dock and the WebView.
struct DockedToolbarLayout {
    let width: Double
    let height: Double
    let safeTop: Double
    let safeBottom: Double
    let safeLeft: Double
    let safeRight: Double
    var composerX: Double? = nil
    var composerWidth: Double? = nil
    var trailingSpace: Double = 0
    var controlCount = 7
    var composerGap: Double = DockedToolbarLayout.gap

    static let gap = 5.0
    static let minGap = 0.0
    static let maxGap = 28.0
    static let maxTrailingSpace = 32.0
    private var resolvedGap: Double {
        composerGap.isFinite ? min(Self.maxGap, max(Self.minGap, composerGap)) : Self.gap
    }
    var panelHeight: Double { min(48, max(0, height - safeTop - safeBottom)) }
    var panelTop: Double { max(safeTop, height - safeBottom - panelHeight - 4) }
    var panelWidth: Double {
        let available = max(0, width - safeLeft - safeRight)
        let preferred = measuredComposerWidth ?? min(720, available - 32)
        return min(available, max(Double(controlCount) * 44, preferred))
    }
    var panelX: Double {
        let proposed: Double
        if let composerX, composerX.isFinite, let measuredComposerWidth {
            proposed = composerX + (measuredComposerWidth - panelWidth) / 2
        } else {
            proposed = (width + safeLeft - safeRight - panelWidth) / 2
        }
        return max(safeLeft, min(width - safeRight - panelWidth, proposed))
    }

    private var measuredComposerWidth: Double? {
        guard let composerWidth, composerWidth.isFinite, composerWidth > 0 else { return nil }
        return composerWidth
    }
    var webHeight: Double {
        // The web composer already owns its bottom spacing. Reclaim only
        // measured trailing space, bounded to less than the toolbar height.
        let reclaimed = trailingSpace.isFinite ? min(Self.maxTrailingSpace, max(0, trailingSpace)) : 0
        return min(height, max(0, panelTop - resolvedGap + reclaimed))
    }

    static func webHeight(docked: Bool, viewportHeight: Double, dock: DockedToolbarLayout) -> Double {
        docked ? dock.webHeight : max(0, viewportHeight)
    }
}

struct DockedComposerSpacing {
    private struct Viewport: Equatable {
        let x: CGFloat
        let y: CGFloat
        let width: CGFloat
        let height: CGFloat

        init(_ frame: CGRect) {
            x = frame.origin.x
            y = frame.origin.y
            width = frame.size.width
            height = frame.size.height
        }

        func sameHorizontalGeometry(as other: Viewport) -> Bool {
            abs(x - other.x) <= 1 && abs(width - other.width) <= 1
        }

        func matches(_ other: Viewport) -> Bool {
            sameHorizontalGeometry(as: other) && abs(y - other.y) <= 1 && abs(height - other.height) <= 1
        }
    }

    private struct Sample {
        let viewport: Viewport
        let space: Double
    }

    private(set) var trailingSpace = 0.0
    private var viewport: Viewport?
    private var samples: [Sample] = []
    private var measuredViewport = false

    mutating func updateViewport(_ frame: CGRect) {
        let viewport = Viewport(frame)
        guard viewport != self.viewport else { return }
        self.viewport = viewport
        // Keyboard dismissal can return to a measured viewport while the composer is hidden.
        if let sample = samples.last(where: { $0.viewport.matches(viewport) }) {
            trailingSpace = sample.space
        }
        measuredViewport = false
    }

    mutating func record(_ measuredSpace: Double) -> Bool {
        guard let viewport, !measuredViewport,
              (0...DockedToolbarLayout.maxTrailingSpace).contains(measuredSpace) else { return false }
        measuredViewport = true
        let changed = abs(trailingSpace - measuredSpace) >= 0.75
        if changed { trailingSpace = measuredSpace }
        samples.removeAll { $0.viewport.matches(viewport) }
        samples.append(Sample(viewport: viewport, space: trailingSpace))
        // The keyboard animation can produce many intermediate viewports.
        // Preserve the tallest sample for each horizontal geometry instead of
        // letting transient keyboard frames evict the full-screen reserve.
        if samples.count > 8 {
            let transient = samples.indices.dropLast().first { i in
                samples.contains { other in
                    other.viewport.sameHorizontalGeometry(as: samples[i].viewport) &&
                    other.viewport.height > samples[i].viewport.height + 1
                }
            }
            samples.remove(at: transient ?? samples.startIndex)
        }
        return changed
    }
}

/// Direction is fixed for the entire hold, so crossing the midpoint cannot
/// invert the zoom gesture. Near the midpoint, the first intentional movement
/// chooses which direction means zoom-in. Use the capsule's center.
struct HoldZoomGesture {
    private(set) var direction: Double?
    let pointsPerOctave: Double
    private(set) var factor: Double = 1
    private var lastY: Double
    private var started = false
    private let viewportHeight: Double
    private let initialY: Double

    init(panelCenterY: Double, height: Double, startY: Double, neutralBand: Double? = nil) {
        let safeHeight = height.isFinite ? max(0, height) : 0
        let midpoint = safeHeight / 2
        let band = neutralBand.flatMap { $0.isFinite ? max(0, $0) : nil } ?? max(18, safeHeight * 0.04)
        let offset = panelCenterY - midpoint
        if !offset.isFinite || abs(offset) <= band {
            direction = nil
        } else {
            direction = offset > 0 ? -1 : 1
        }
        pointsPerOctave = max(76, min(160, safeHeight * 0.18))
        viewportHeight = safeHeight
        initialY = startY.isFinite ? startY : midpoint
        lastY = initialY
    }

    mutating func update(y: Double, minimum: Double, maximum: Double) -> Double {
        guard y.isFinite, minimum.isFinite, maximum.isFinite, minimum > 0, maximum >= minimum else { return factor }
        let rawDelta = y - lastY
        if !started {
            guard abs(rawDelta) >= 8 else { return factor }
            if direction == nil { direction = rawDelta < 0 ? -1 : 1 }
            started = true
        }
        let delta = rawDelta * (direction ?? 1)
        lastY = y
        // Reserve enough reverse travel for ultra-wide even when the hold
        // begins next to the top/bottom edge (especially the docked toolbar).
        // Above 1× retain the existing smooth logarithmic sensitivity.
        let reverseRoom = direction == -1 ? viewportHeight - initialY : initialY
        let outOctaves = minimum < 1 ? -log2(minimum) : 0
        let wideSensitivity = outOctaves > 0 ?
            max(12, min(pointsPerOctave, max(12, reverseRoom - 10) / outOctaves)) : pointsPerOctave
        let forwardRoom = direction == -1 ? initialY : viewportHeight - initialY
        let inOctaves = maximum > 1 ? log2(maximum) : 0
        let inSensitivity = inOctaves > 0 ?
            max(18, min(pointsPerOctave, max(18, forwardRoom - 12) / inOctaves)) : pointsPerOctave
        var level = log2(factor)
        if delta < 0 && level > 0 {
            let remaining = min(0, delta + level * inSensitivity)
            level = max(0, level + delta / inSensitivity) + remaining / wideSensitivity
        } else if delta > 0 && level < 0 {
            let remaining = max(0, delta + level * wideSensitivity)
            level = min(0, level + delta / wideSensitivity) + remaining / inSensitivity
        } else {
            level += delta / ((level < 0 || (level == 0 && delta < 0)) ? wideSensitivity : inSensitivity)
        }
        factor = min(maximum, max(minimum, pow(2, level)))
        return factor
    }

    mutating func rebase(y: Double) {
        if y.isFinite { lastY = y }
    }
}

/// Keep camera power decisions deterministic and independently testable.
struct CameraPowerPolicy {
    let lowPower: Bool
    let thermalLevel: Int // ProcessInfo.ThermalState raw value: nominal...critical

    // A stopped graph may still retain ISP/AVFoundation resources. Keep it
    // only for a short burst of deliberate holds on a cool device.
    static let idleGraphRetentionNanoseconds: UInt64 = 12_000_000_000
    var allowsSpeculativeWarmup: Bool { !lowPower && thermalLevel == 0 }
    var economicalResolution: Bool { lowPower || thermalLevel >= 1 }
    var targetFrameRate: Int32 {
        if thermalLevel >= 3 { return 15 }
        if thermalLevel >= 2 { return 20 }
        return economicalResolution ? 24 : 30
    }
    var zoomUpdateInterval: Double { 1 / Double(targetFrameRate) }
}

/// Resolve zoom against actual optical base factors, not rounded display text.
/// A narrow detent around each native focal length makes it reachable with a finger.
struct OpticalZoomPlan {
    let bases: [Double]

    func resolve(_ requested: Double, currentIndex: Int? = nil) -> (index: Int, factor: Double, localZoom: Double)? {
        guard requested.isFinite, requested > 0, !bases.isEmpty,
              bases.allSatisfy({ $0.isFinite && $0 > 0 }),
              zip(bases, bases.dropFirst()).allSatisfy({ $0.0 < $0.1 }) else { return nil }
        let factor = bases.first(where: { abs(requested - $0) <= min(0.05, $0 * 0.025) + 0.000001 }) ?? max(bases[0], requested)
        var index = bases.lastIndex(where: { $0 <= factor }) ?? 0
        // Reverse-only hysteresis prevents repeated input switches near the detent.
        // Never delay entry into a real telephoto lens when zooming in.
        if let currentIndex, bases.indices.contains(currentIndex), index < currentIndex {
            let boundary = bases[currentIndex]
            if requested >= boundary - min(0.10, boundary * 0.04) { index = currentIndex }
        }
        let effective = max(bases[index], factor)
        return (index, effective, effective / bases[index])
    }
}

/// Slide cancellation is reversible and commits only on release.
struct CameraCancelIntent {
    private(set) var armed = false

    mutating func update(dx: Double, dy: Double, width: Double, overTarget: Bool) {
        guard dx.isFinite, dy.isFinite, width.isFinite else { return }
        let threshold = min(112, max(48, width * 0.18))
        let enter = abs(dx) >= threshold && abs(dx) >= abs(dy) * 1.25
        // Once armed, vertical jitter cannot silently turn cancel into capture.
        // Only moving horizontally back toward the starting point disarms it.
        let stay = abs(dx) >= threshold * 0.70
        armed = overTarget || (armed ? stay : enter)
    }

    func shouldCapture(released: Bool) -> Bool { released && !armed }
}

/// Side menu stays inside the current viewport and does not cover the capsule.
struct ClipboardPickerLayout {
    let x: Double, y: Double, width: Double, height: Double
    init(viewWidth: Double, viewHeight: Double, panelMinX: Double, panelMaxX: Double,
         anchorY: Double, count: Int, rowHeight: Double = 54, headerHeight: Double = 40,
         safeAreaTop: Double = 0, safeAreaBottom: Double = 0,
         safeAreaLeft: Double = 0, safeAreaRight: Double = 0) {
        let margin = 8.0, gap = 8.0
        let topInset = safeAreaTop.isFinite ? max(0, safeAreaTop) : 0
        let bottomInset = safeAreaBottom.isFinite ? max(0, safeAreaBottom) : 0
        let leftInset = safeAreaLeft.isFinite ? max(0, safeAreaLeft) : 0
        let rightInset = safeAreaRight.isFinite ? max(0, safeAreaRight) : 0
        let left = max(0, panelMinX - margin - gap - leftInset)
        let right = max(0, viewWidth - rightInset - margin - gap - panelMaxX)
        let safeRowHeight = rowHeight.isFinite ? max(1, rowHeight) : 54
        let safeHeaderHeight = headerHeight.isFinite ? max(24, headerHeight) : 40
        width = min(248, max(left,right))
        height = min(max(0, viewHeight - topInset - bottomInset - 2*margin),
                     safeHeaderHeight + 4 + Double(max(1,count))*safeRowHeight)
        x = left >= right ? panelMinX-gap-width : panelMaxX+gap
        let minimumY = topInset + margin
        let maximumY = max(minimumY, viewHeight - bottomInset - margin - height)
        y = max(minimumY, min(maximumY, anchorY-safeHeaderHeight-safeRowHeight/2))
    }
}

/// Positions the toolbar quick-actions / layout menu beside a floating capsule or
/// above/below a docked bar, clamping height so cramped keyboard viewports scroll
/// instead of silently failing to open.
struct ToolbarPopupLayout {
    let x: Double, y: Double, width: Double, height: Double

    init(viewWidth: Double, viewHeight: Double,
         panelMinX: Double, panelMinY: Double, panelMaxX: Double, panelMaxY: Double,
         anchorX: Double, anchorY: Double,
         preferredWidth: Double = 236, preferredHeight: Double,
         docked: Bool,
         safeAreaTop: Double = 0, safeAreaBottom: Double = 0,
         safeAreaLeft: Double = 0, safeAreaRight: Double = 0) {
        let margin = 8.0, gap = 8.0
        let topInset = safeAreaTop.isFinite ? max(0, safeAreaTop) : 0
        let bottomInset = safeAreaBottom.isFinite ? max(0, safeAreaBottom) : 0
        let leftInset = safeAreaLeft.isFinite ? max(0, safeAreaLeft) : 0
        let rightInset = safeAreaRight.isFinite ? max(0, safeAreaRight) : 0
        let minX = leftInset + margin
        let maxX = max(minX, (viewWidth.isFinite ? viewWidth : 0) - rightInset - margin)
        let minY = topInset + margin
        let maxY = max(minY, (viewHeight.isFinite ? viewHeight : 0) - bottomInset - margin)
        let safePreferredWidth = preferredWidth.isFinite ? max(150, preferredWidth) : 236
        let safePreferredHeight = preferredHeight.isFinite ? max(64, preferredHeight) : 120
        let leftSpace = panelMinX - gap - minX
        let rightSpace = maxX - (panelMaxX + gap)

        if !docked, max(leftSpace, rightSpace) >= 168 {
            width = min(safePreferredWidth, max(leftSpace, rightSpace))
            height = min(safePreferredHeight, max(0, maxY - minY))
            x = leftSpace >= rightSpace ? panelMinX - gap - width : panelMaxX + gap
            let safeAnchorY = anchorY.isFinite ? anchorY : (minY + maxY) / 2
            y = max(minY, min(max(minY, maxY - height), safeAnchorY - height / 2))
            return
        }

        width = min(safePreferredWidth, max(0, maxX - minX))
        let safeAnchorX = anchorX.isFinite ? anchorX : (minX + maxX) / 2
        x = max(minX, min(max(minX, maxX - width), safeAnchorX - width / 2))
        let aboveSpace = panelMinY - gap - minY
        let belowSpace = maxY - (panelMaxY + gap)
        if aboveSpace >= safePreferredHeight || (aboveSpace >= belowSpace && aboveSpace >= 84) {
            height = min(safePreferredHeight, max(0, aboveSpace))
            y = max(minY, panelMinY - gap - height)
        } else if belowSpace >= 84 {
            height = min(safePreferredHeight, max(0, belowSpace))
            y = min(maxY - height, panelMaxY + gap)
        } else {
            height = min(safePreferredHeight, max(0, maxY - minY))
            y = max(minY, min(max(minY, maxY - height), (minY + maxY - height) / 2))
        }
    }
}
