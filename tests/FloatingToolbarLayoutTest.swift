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
        precondition(!HoldZoomGesture.shouldCancel(dx: 20,dy: -300,width:390))
        precondition(HoldZoomGesture.shouldCancel(dx: -180,dy: 10,width:390))
        let left = ClipboardPickerLayout(viewWidth:390,viewHeight:750,panelMinX:6,panelMaxX:50,anchorY:50,count:12)
        precondition(left.x >= 50 && left.x+left.width <= 382 && left.y >= 8 && left.y+left.height <= 742)
        let right = ClipboardPickerLayout(viewWidth:390,viewHeight:320,panelMinX:340,panelMaxX:384,anchorY:300,count:12)
        precondition(right.x >= 8 && right.x+right.width <= 340 && right.y >= 8 && right.y+right.height <= 312)
        print("Floating toolbar bounds, drag, persisted position, adaptive zoom, clipboard menu: PASS")
    }
}
