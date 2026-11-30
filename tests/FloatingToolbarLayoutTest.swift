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
        print("Floating toolbar bounds, drag, persisted position, expansion and small viewport: PASS")
    }
}
