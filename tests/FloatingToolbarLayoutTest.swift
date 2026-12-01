import Foundation

@main
struct FloatingToolbarLayoutTest {
    static func main() {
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
        precondition(!HoldZoomGesture.shouldCancel(dx: 20,dy: -300,width:390))
        precondition(HoldZoomGesture.shouldCancel(dx: -180,dy: 10,width:390))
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
        print("Floating toolbar bounds, drag, persisted position, adaptive zoom, clipboard menu: PASS")
    }
}
