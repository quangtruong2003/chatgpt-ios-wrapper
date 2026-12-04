import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

@main
struct FloatingToolbarLayoutTest {
    static func main() {
        // Floating must never reserve any WebView space, even with safe areas.
        var dock = DockedToolbarLayout(width: 390, height: 844, safeTop: 59, safeBottom: 34,
                                      safeLeft: 0, safeRight: 0, composerX: 16, composerWidth: 358)
        precondition(DockedToolbarLayout.webHeight(docked: false, viewportHeight: 844, dock: dock) == 844)
        precondition(dock.panelHeight == 48 && dock.panelTop == 758)
        precondition(dock.panelX == 16 && dock.panelWidth == 358)
        precondition(dock.webHeight == 753)
        dock.trailingSpace = 20
        precondition(dock.panelTop - (dock.webHeight - 20) == 5)
        precondition(DockedToolbarLayout.webHeight(docked: false, viewportHeight: 844, dock: dock) == 844)
        dock.trailingSpace = 200
        precondition(dock.webHeight == 785)
        let keyboard = DockedToolbarLayout(width: 390, height: 460, safeTop: 59, safeBottom: 0,
                                          safeLeft: 0, safeRight: 0, composerX: 16, composerWidth: 358, trailingSpace: 12)
        precondition(keyboard.panelTop == 408 && keyboard.webHeight == 415)
        precondition(keyboard.panelTop - (keyboard.webHeight - 12) == 5)
        let customGap = DockedToolbarLayout(width: 390, height: 844, safeTop: 59, safeBottom: 34,
                                            safeLeft: 0, safeRight: 0, composerX: 16, composerWidth: 358,
                                            trailingSpace: 20, controlCount: 8, composerGap: 16)
        precondition(customGap.panelTop - (customGap.webHeight - 20) == 16)
        let clampedGap = DockedToolbarLayout(width: 390, height: 844, safeTop: 59, safeBottom: 34,
                                             safeLeft: 0, safeRight: 0, composerGap: 100)
        precondition(clampedGap.panelTop - clampedGap.webHeight == DockedToolbarLayout.maxGap)
        let tablet = DockedToolbarLayout(width: 1194, height: 820, safeTop: 24, safeBottom: 20,
                                        safeLeft: 0, safeRight: 0, composerX: 213, composerWidth: 768)
        precondition(tablet.panelX == 213 && tablet.panelWidth == 768)
        let landscape = DockedToolbarLayout(width: 844, height: 390, safeTop: 0, safeBottom: 21,
                                           safeLeft: 47, safeRight: 47, composerX: 0, composerWidth: 844)
        precondition(landscape.panelX == 47 && landscape.panelWidth == 750)
        let small = DockedToolbarLayout(width: 320, height: 80, safeTop: 20, safeBottom: 34,
                                       safeLeft: 0, safeRight: 0)
        precondition(small.panelHeight == 26 && small.webHeight >= 0)
        precondition(small.panelWidth >= 7 * 44)
        let compactDock = DockedToolbarLayout(width: 320, height: 450, safeTop: 0, safeBottom: 0,
                                              safeLeft: 2, safeRight: 2, composerX: 20, composerWidth: 280)
        precondition(compactDock.panelWidth == 308)
        precondition(compactDock.panelX == 6)
        let constrainedDock = DockedToolbarLayout(width: 300, height: 450, safeTop: 0, safeBottom: 0,
                                                  safeLeft: 10, safeRight: 20, composerX: 42, composerWidth: 220)
        precondition(constrainedDock.panelX == 10 && constrainedDock.panelWidth == 270)
        var spacing = DockedComposerSpacing()
        let fullViewport = CGRect(x: 0, y: 59, width: 390, height: 751)
        let keyboardViewport = CGRect(x: 0, y: 59, width: 390, height: 401)
        spacing.updateViewport(fullViewport)
        precondition(spacing.record(20))
        precondition(!spacing.record(28) && spacing.trailingSpace == 20)
        spacing.updateViewport(keyboardViewport)
        precondition(spacing.trailingSpace == 20)
        precondition(spacing.record(12) && spacing.trailingSpace == 12)
        // Hiding the editor can dismiss the keyboard before WebKit can report geometry.
        spacing.updateViewport(fullViewport)
        precondition(spacing.trailingSpace == 20)
        precondition(!spacing.record(20) && spacing.trailingSpace == 20)
        // Keyboard transitions can yield more than eight intermediate safe
        // viewports. The original full-screen reserve must survive them.
        for height in stride(from: 730, through: 380, by: -35) {
            spacing.updateViewport(CGRect(x: 0, y: 59, width: 390, height: height))
            _ = spacing.record(8)
        }
        precondition(spacing.trailingSpace == 8)
        spacing.updateViewport(CGRect(x: 0, y: 59, width: 390, height: 750.5))
        precondition(spacing.trailingSpace == 20)
        let full = FloatingToolbarLayout(width:390,height:750,panelWidth:44,panelHeight:248,margin:6)
        let compact = FloatingToolbarLayout(width:390,height:750,panelWidth:44,panelHeight:44,margin:6)
        func near(_ a: Double,_ b: Double) { precondition(abs(a-b)<0.00001) }
        near(full.position(x:1,y:1).x,362)
        near(full.position(x:1,y:1).y,620)
        near(compact.position(x:1,y:1).y,722)
        let safeArea = FloatingToolbarLayout(width:390,height:750,panelWidth:44,panelHeight:328,margin:6,
                                             safeAreaTop:59,safeAreaBottom:34)
        let safeTop = safeArea.position(x:0,y:0)
        let safeBottom = safeArea.position(x:1,y:1)
        precondition(safeTop.y >= 59 + 328/2 + 6)
        precondition(safeBottom.y <= 750 - 34 - 328/2 - 6)
        let moved = full.moved(x:0.5,y:0.5,dx:900,dy:-900)
        near(moved.x,1); near(moved.y,0)
        let restored = full.position(x:moved.x,y:moved.y)
        near(restored.x,362); near(restored.y,130)
        let mid = full.moved(x:0.5,y:0.5,dx:24,dy:42)
        let point = full.position(x:mid.x,y:mid.y)
        let start = full.position(x:0.5,y:0.5)
        near(point.x,start.x+24); near(point.y,start.y+42)
        let tiny = FloatingToolbarLayout(width:40,height:100,panelWidth:44,panelHeight:248,margin:6)
        near(tiny.position(x:1,y:1).x,20); near(tiny.position(x:1,y:1).y,50)
        let preserved = tiny.moved(x:0.7,y:0.3,dx:10,dy:10)
        near(preserved.x,0.7); near(preserved.y,0.3)
        let invalid = full.position(x:.nan,y:.infinity)
        near(invalid.x,start.x); near(invalid.y,start.y)
        var lower = HoldZoomGesture(panelCenterY: 600, height: 750, startY: 650)
        near(lower.update(y: 646, minimum: 1, maximum: 6), 1)
        near(lower.update(y: 515, minimum: 1, maximum: 6), 2)
        near(lower.update(y: 380, minimum: 1, maximum: 6), 4)
        near(lower.update(y: 245, minimum: 1, maximum: 6), 6)
        near(lower.update(y: 380, minimum: 1, maximum: 6), 3)
        var upper = HoldZoomGesture(panelCenterY: 150, height: 750, startY: 180)
        near(upper.update(y: 315, minimum: 1, maximum: 6), 2)
        near(upper.update(y: 450, minimum: 1, maximum: 6), 4)
        near(upper.update(y: 315, minimum: 1, maximum: 6), 2)

        // A capsule close to the viewport midpoint resolves direction from
        // the first intentional movement, then keeps it for the whole hold.
        var neutralUp = HoldZoomGesture(panelCenterY: 380, height: 750, startY: 380)
        precondition(neutralUp.direction == nil)
        let upZoom = neutralUp.update(y: 368, minimum: 1, maximum: 8)
        precondition(upZoom > 1)
        precondition(neutralUp.direction == -1)
        let upThenDown = neutralUp.update(y: 500, minimum: 1, maximum: 8)
        precondition(upThenDown < upZoom)
        precondition(neutralUp.direction == -1)

        var neutralDown = HoldZoomGesture(panelCenterY: 370, height: 750, startY: 370)
        precondition(neutralDown.direction == nil)
        let downZoom = neutralDown.update(y: 382, minimum: 1, maximum: 8)
        precondition(downZoom > 1)
        precondition(neutralDown.direction == 1)
        precondition(neutralDown.update(y: 250, minimum: 1, maximum: 8) < downZoom)

        var bounded = HoldZoomGesture(panelCenterY: 700, height: 750, startY: 700)
        near(bounded.update(y: -5000, minimum: 1, maximum: 3), 3)
        precondition(bounded.update(y: .nan, minimum: 1, maximum: 3) == 3)

        // A reverse gesture must reach ultra-wide even with only a small
        // amount of travel below a bottom-docked toolbar.
        var dockZoom = HoldZoomGesture(panelCenterY: 720, height: 750, startY: 720)
        near(dockZoom.factor, 1)
        near(dockZoom.update(y: 740, minimum: 0.5, maximum: 12), 0.5)
        near(dockZoom.update(y: 720, minimum: 0.5, maximum: 12), 1)
        near(dockZoom.update(y: 585, minimum: 0.5, maximum: 12), 2)
        near(dockZoom.update(y: 740, minimum: 0.5, maximum: 12), 0.5)
        var topZoom = HoldZoomGesture(panelCenterY: 30, height: 750, startY: 30)
        near(topZoom.update(y: 10, minimum: 0.5, maximum: 12), 0.5)
        near(topZoom.update(y: 30, minimum: 0.5, maximum: 12), 1)
        // Dragging inside bounds tracks 1:1; past bounds resists progressively and stays onscreen.
        let insideDrag = full.rubberbanded(x: 200, y: 300)
        near(insideDrag.x, 200); near(insideDrag.y, 300)
        let rightEdge = full.position(x: 1, y: 0.5).x
        let slightOvershoot = full.rubberbanded(x: rightEdge + 24, y: 300).x
        let heavyOvershoot = full.rubberbanded(x: rightEdge + 400, y: 300).x
        precondition(slightOvershoot > rightEdge && slightOvershoot < rightEdge + 24)
        precondition(heavyOvershoot >= slightOvershoot && heavyOvershoot <= 390 - 16)
        let nanRubber = full.rubberbanded(x: .nan, y: .infinity)
        near(nanRubber.x, start.x); near(nanRubber.y, start.y)
        // Camera power policy is independent of hardware/SDK and safe to test.
        let normal = CameraPowerPolicy(lowPower: false, thermalLevel: 0)
        precondition(!normal.economicalResolution && normal.targetFrameRate == 30)
        let low = CameraPowerPolicy(lowPower: true, thermalLevel: 0)
        precondition(low.economicalResolution && low.targetFrameRate == 24)
        precondition(CameraPowerPolicy(lowPower: false, thermalLevel: 1).targetFrameRate == 24)
        precondition(CameraPowerPolicy(lowPower: false, thermalLevel: 2).targetFrameRate == 20)
        precondition(CameraPowerPolicy(lowPower: true, thermalLevel: 3).targetFrameRate == 15)
        near(low.zoomUpdateInterval, 1.0 / 24)
        precondition(normal.allowsSpeculativeWarmup)
        precondition(!low.allowsSpeculativeWarmup)
        for level in 1...3 {
            precondition(!CameraPowerPolicy(lowPower: false, thermalLevel: level).allowsSpeculativeWarmup)
        }
        precondition(CameraPowerPolicy.idleGraphRetentionNanoseconds == 12_000_000_000)
        // Native focal lengths are mapped relative to the wide camera.
        let dual = OpticalZoomPlan(bases: [1, 2])
        precondition(dual.resolve(1.7)?.index == 0)
        precondition(dual.resolve(1.95)?.index == 1)
        near(dual.resolve(2)?.localZoom ?? 0, 1)
        near(dual.resolve(3)?.localZoom ?? 0, 1.5)
        precondition(dual.resolve(1.93, currentIndex: 1)?.index == 1)
        near(dual.resolve(1.93, currentIndex: 1)?.localZoom ?? 0, 1)
        precondition(dual.resolve(1.90, currentIndex: 1)?.index == 0)
        precondition(dual.resolve(1.93, currentIndex: 0)?.index == 0)
        precondition(OpticalZoomPlan(bases: [2, 1]).resolve(2) == nil)
        precondition(OpticalZoomPlan(bases: [0, 1]).resolve(2) == nil)
        let five = OpticalZoomPlan(bases: [0.5, 1, 5])
        precondition(five.resolve(2)?.index == 1)
        near(five.resolve(5)?.localZoom ?? 0, 1)
        let triple = OpticalZoomPlan(bases: [0.5, 1, 3])
        precondition(triple.resolve(0.7)?.index == 0)
        precondition(triple.resolve(2)?.index == 1)
        precondition(triple.resolve(3)?.index == 2)
        near(triple.resolve(3)?.localZoom ?? 0, 1)
        precondition(OpticalZoomPlan(bases: [1]).resolve(2)?.index == 0)
        precondition(triple.resolve(.nan) == nil)
        var cancel = CameraCancelIntent()
        cancel.update(dx: -120, dy: 0, width: 390, overTarget: false)
        precondition(cancel.armed)
        precondition(!cancel.shouldCapture(released: false))
        precondition(!cancel.shouldCapture(released: true))
        cancel.update(dx: -60, dy: 0, width: 390, overTarget: false)
        precondition(cancel.armed) // hysteresis prevents edge flicker
        cancel.update(dx: -100, dy: 230, width: 390, overTarget: false)
        precondition(cancel.armed) // vertical jitter must not turn cancel into capture
        precondition(!cancel.shouldCapture(released: true))
        cancel.update(dx: -12, dy: 0, width: 390, overTarget: false)
        precondition(!cancel.armed && cancel.shouldCapture(released: true))
        cancel.update(dx: 0, dy: -150, width: 390, overTarget: false)
        precondition(!cancel.armed)
        cancel.update(dx: 20, dy: 15, width: 390, overTarget: true)
        precondition(cancel.armed)
        cancel.update(dx: 0, dy: 0, width: 390, overTarget: false)
        precondition(!cancel.armed && !cancel.shouldCapture(released: false))
        let left = ClipboardPickerLayout(viewWidth:390,viewHeight:750,panelMinX:6,panelMaxX:50,anchorY:50,count:12)
        precondition(left.x >= 50 && left.x+left.width <= 382 && left.y >= 8 && left.y+left.height <= 742)
        let largeText = ClipboardPickerLayout(viewWidth:390,viewHeight:750,panelMinX:6,panelMaxX:50,
                                              anchorY:50,count:8,rowHeight:70,headerHeight:56)
        precondition(largeText.height == 620)
        let safePicker = ClipboardPickerLayout(viewWidth:390,viewHeight:750,panelMinX:340,panelMaxX:384,
                                               anchorY:730,count:5,safeAreaTop:59,safeAreaBottom:34)
        precondition(safePicker.y >= 67)
        precondition(safePicker.y + safePicker.height <= 708)
        let right = ClipboardPickerLayout(viewWidth:390,viewHeight:320,panelMinX:340,panelMaxX:384,anchorY:300,count:12)
        precondition(right.x >= 8 && right.x+right.width <= 340 && right.y >= 8 && right.y+right.height <= 312)

        // Quick menu popup stays beside floating capsule, above docked bar, and scrolls cleanly in cramped viewports.
        let floatingRightPopup = ToolbarPopupLayout(viewWidth: 390, viewHeight: 844,
            panelMinX: 340, panelMinY: 420, panelMaxX: 384, panelMaxY: 748,
            anchorX: 362, anchorY: 726, preferredHeight: 248, docked: false,
            safeAreaTop: 59, safeAreaBottom: 34)
        precondition(floatingRightPopup.x + floatingRightPopup.width <= 332.001)
        precondition(floatingRightPopup.y >= 67 && floatingRightPopup.y + floatingRightPopup.height <= 802.001)

        let dockedPopup = ToolbarPopupLayout(viewWidth: 390, viewHeight: 844,
            panelMinX: 6, panelMinY: 754, panelMaxX: 384, panelMaxY: 804,
            anchorX: 356, anchorY: 779, preferredHeight: 248, docked: true,
            safeAreaTop: 59, safeAreaBottom: 34)
        precondition(dockedPopup.y + dockedPopup.height <= 746.001)
        precondition(dockedPopup.height == 248)

        let crampedPopup = ToolbarPopupLayout(viewWidth: 667, viewHeight: 190,
            panelMinX: 53, panelMinY: 134, panelMaxX: 614, panelMaxY: 184,
            anchorX: 590, anchorY: 159, preferredHeight: 248, docked: true,
            safeAreaTop: 0, safeAreaBottom: 0, safeAreaLeft: 47, safeAreaRight: 47)
        precondition(crampedPopup.height >= 118 && crampedPopup.height < 248)
        precondition(crampedPopup.y >= 8 && crampedPopup.y + crampedPopup.height <= 182.001)

        print("Floating toolbar bounds, drag, persisted position, adaptive zoom, quick menu & clipboard menu: PASS")
    }
}
