import CoreGraphics
import Foundation

@main
enum SelectionTests {
    static func main() {
        let box = Selection([0.15,0.65,0.08,0.24])
        let frame = CGRect(x:-110,y:45,width:1600,height:900)
        let corners = box.corners.map { CGPoint(x:frame.minX+$0.x*frame.width,y:frame.minY+$0.y*frame.height) }
        let center = CGPoint(x:530,y:189)
        precondition(Selection.hit(center,corners:corners) == .body)
        precondition(Selection.hit(CGPoint(x:530,y:801),corners:corners) == .none)
        let changed = [[0,2],[1,2],[1,3],[0,3],[2],[1],[3],[0],[0,1,2,3]]
        for i in 0..<9 {
            let a = corners[i%4], b = corners[(i+1)%4]
            let p = i < 4 ? a : i == 8 ? center : CGPoint(x:(a.x+b.x)/2, y:(a.y+b.y)/2)
            let part = Selection.hit(p,corners:corners)
            precondition(part.rawValue == i+1)
            let moved = box.moved(part,from:.zero,to:CGPoint(x:0.03,y:0.05))
            for j in 0..<4 {
                let delta = changed[i].contains(j) ? (j < 2 ? 0.03 : 0.05) : 0
                precondition(abs(moved.values[j]-box.values[j]-delta) < 1e-12)
            }
            for x in [-2.0,2.0] {
                for y in [-2.0,2.0] {
                    let result = box.moved(part,from:.zero,to:CGPoint(x:x,y:y))
                    precondition(result.values.allSatisfy { (0...1).contains($0) })
                    precondition(result.values[0] < result.values[1] && result.values[2] < result.values[3])
                    if part == .body {
                        precondition(abs(result.values[1]-result.values[0]-0.5)<1e-12)
                        precondition(abs(result.values[3]-result.values[2]-0.16)<1e-12)
                    }
                }
            }
        }
        precondition(Selection.defaults(0) == [0.1,0.9,0.04,0.18])
        let ids = (0..<Selection.limit).flatMap { slot in (0..<4).map { Selection.parameter(slot, $0) } }
        precondition(Array(ids.prefix(4)) == [100,101,102,103])
        precondition(Set(ids).count == 4*Selection.limit && Set(ids).isDisjoint(with: [104,105,107,108]))
        let boxes = (0..<Selection.limit).map { slot in
            Selection(Selection.defaults(slot)).corners.map { CGPoint(x:$0.x*1600, y:$0.y*900) }
        }
        for (slot, points) in boxes.enumerated() {
            let p = CGPoint(x:800, y:(points[0].y+points[2].y)/2)
            precondition(Selection.target(p, boxes:boxes) == .init(slot:slot, part:.body))
            precondition(Selection.target(p, boxes:Array(boxes.prefix(slot))) == .none)
        }
        let inner = boxes[1], outer = [CGPoint.zero,CGPoint(x:1600,y:0),CGPoint(x:1600,y:900),CGPoint(x:0,y:900)]
        precondition(Selection.target(inner[0], boxes:[inner,outer]) == .init(slot:0, part:.bottomLeft))
        precondition(Selection.target(inner[0], boxes:[inner,inner]) == .init(slot:1, part:.bottomLeft))
        let padded = pictureInTile(image:CGRect(x:-1320,y:-480,width:3840,height:2160),
                                   tile:CGRect(x:-1321,y:-483,width:3842,height:2165))
        precondition(padded == CGRect(x:1,y:2,width:3840,height:2160))
        let region = box.rect(in:padded)
        precondition(region.minX == 577 && abs(region.minY-174.8)<1e-10)
        print("Passed corner, edge, body, mirrored miss, clamping and asymmetric tile tests")
    }
}
