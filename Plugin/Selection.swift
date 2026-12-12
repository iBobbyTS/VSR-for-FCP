import CoreGraphics
import Foundation

/// Parameter order is Left, Right, Bottom, Top. Object coordinates are Y-up.
struct Selection {
    enum Part: Int {
        case none, bottomLeft, bottomRight, topRight, topLeft, bottom, right, top, left, body
    }

    private(set) var values: [Double]
    init(_ values: [Double]) {
        self.values = values.prefix(4).map { min(1, max(0, $0)) }
    }

    var corners: [CGPoint] {
        let x = values[0], X = values[1], y = values[2], Y = values[3]
        return [CGPoint(x:x,y:y), CGPoint(x:X,y:y), CGPoint(x:X,y:Y), CGPoint(x:x,y:Y)]
    }

    func rect(in image: CGRect) -> CGRect {
        CGRect(x: image.minX + min(values[0],values[1])*image.width,
               y: image.minY + min(values[2],values[3])*image.height,
               width: abs(values[1]-values[0])*image.width,
               height: abs(values[3]-values[2])*image.height)
    }

    /// Use the mouse-down snapshot throughout, including when the pointer leaves the image.
    func moved(_ part: Part, from start: CGPoint, to end: CGPoint) -> Selection {
        var next = values
        for axis in [0,2] {
            let d = axis == 0 ? end.x-start.x : end.y-start.y
            let a = values[axis], b = values[axis+1]
            if part == .body {
                let shift = min(1-max(a,b), max(-min(a,b), d))
                next[axis] += shift
                next[axis+1] += shift
                continue
            }
            let low: [Part] = axis == 0 ? [.left,.bottomLeft,.topLeft] : [.bottom,.bottomLeft,.bottomRight]
            let high: [Part] = axis == 0 ? [.right,.bottomRight,.topRight] : [.top,.topLeft,.topRight]
            guard low.contains(part) || high.contains(part) else { continue }
            let i = low.contains(part) ? axis : axis+1
            let fixed = values[i ^ 1]
            // Match one inspector increment. Support inverted pairs entered in the inspector.
            let below = a <= b ? i == axis : i != axis
            let limit = fixed + (below ? -0.001 : 0.001)
            next[i] = below ? min(values[i]+d,limit) : max(values[i]+d,limit)
        }
        return Selection(next)
    }

    static func hit(_ p: CGPoint, corners c: [CGPoint]) -> Part {
        func distance(_ q: CGPoint) -> Double { hypot(p.x-q.x,p.y-q.y) }
        let handles = c.map(distance)
        let edges = c.indices.map { i -> Double in
            let a = c[i], b = c[(i+1)%4]
            let dx = b.x-a.x, dy = b.y-a.y
            let dot = (p.x-a.x)*dx + (p.y-a.y)*dy
            let s = min(1, max(0, dot/max(1e-12,dx*dx+dy*dy)))
            return distance(CGPoint(x:a.x+s*dx, y:a.y+s*dy))
        }
        // Leave room to grab the middle of very thin bands.
        let inset = min(6, min(hypot(c[0].x-c[1].x,c[0].y-c[1].y),
                               hypot(c[0].x-c[3].x,c[0].y-c[3].y))/4)
        if let i = handles.indices.min(by: { handles[$0] < handles[$1] }), handles[i] <= 10 {
            return Part(rawValue: i+1)!
        }
        if let i = edges.indices.min(by: { edges[$0] < edges[$1] }), edges[i] <= inset {
            return Part(rawValue: i+5)!
        }
        var inside = false
        for i in c.indices {
            let a = c[i], b = c[(i+1)%4]
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x-a.x)*(p.y-a.y)/(b.y-a.y)+a.x {
                inside.toggle()
            }
        }
        return inside ? .body : .none
    }
}

/// Physical Metal rows and Core Image Y both increase from the bottom of the FxPlug picture.
func pictureInTile(image: CGRect, tile: CGRect) -> CGRect {
    CGRect(x: image.minX-tile.minX, y: tile.maxY-image.maxY, width: image.width, height: image.height)
}

extension Selection {
    static let countID: UInt32 = 108
    static let limit = 8

    // Slot zero retains the original published IDs and animation channels.
    static func parameter(_ slot: Int, _ edge: Int) -> UInt32 {
        UInt32((slot == 0 ? 100 : 200 + (slot-1)*4) + edge)
    }

    static func defaults(_ slot: Int) -> [Double] {
        if slot == 0 { return [0.1, 0.9, 0.04, 0.18] }
        let bottom = Double(22 + (slot-1)*11)/100
        return [0.25, 0.75, bottom, bottom + 0.08]
    }

    struct Target: Equatable {
        let slot: Int
        let part: Part
        static let none = Target(slot: 0, part: .none)
        var id: Int { slot * 10 + part.rawValue }
    }

    static func target(_ point: CGPoint, boxes: [[CGPoint]]) -> Target {
        // Handles take priority over edges and interiors. Later boxes win ties.
        var best = Target.none
        for slot in boxes.indices.reversed() {
            let part = hit(point, corners: boxes[slot])
            if part == .none { continue }
            let candidate = Target(slot: slot, part: part)
            if part.rawValue <= 4 { return candidate }
            if best == .none || best.part == .body && part != .body { best = candidate }
        }
        return best
    }
}
