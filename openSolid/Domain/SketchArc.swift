import Foundation
import CoreGraphics

struct SketchArcAttachment: Codable, Equatable {
    var sourceEntityID: UUID
    var atEnd: Bool
}

enum SketchArcMethod: String, CaseIterable, Identifiable {
    case center = "圆心圆弧"
    case threePoint = "三点圆弧"
    case tangent = "相切圆弧"
    var id: String { rawValue }
}

extension SketchEntity {
    var arcSweep: CGFloat { CGFloat(arcSweepRadians ?? .pi/2) }
    var arcRadius: CGFloat { hypot(end.x-start.x,end.y-start.y) }
    var arcEndPoint: CGPoint {
        let angle = atan2(end.y-start.y,end.x-start.x)+arcSweep
        return CGPoint(x: start.x+arcRadius*cos(angle),y: start.y+arcRadius*sin(angle))
    }
    func arcContains(angle: CGFloat) -> Bool {
        let first = atan2(end.y-start.y,end.x-start.x)
        let relative = SketchArcGeometry.positive(arcSweep >= 0 ? angle-first : first-angle)
        return relative <= abs(arcSweep)+1e-10
    }
    var arcPoints: [CGPoint] {
        let count = max(8,Int(ceil(abs(arcSweep)*48)))
        let first = atan2(end.y-start.y,end.x-start.x)
        return (0...count).map { index in
            let angle = first+arcSweep*CGFloat(index)/CGFloat(count)
            return CGPoint(x: start.x+arcRadius*cos(angle),y: start.y+arcRadius*sin(angle))
        }
    }
}

enum SketchArcGeometry {
    static func positive(_ angle: CGFloat) -> CGFloat {
        let result = angle.truncatingRemainder(dividingBy: 2 * .pi)
        return result < 0 ? result+2 * .pi : result
    }
    static func create(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, method: SketchArcMethod) -> SketchEntity? {
        guard method != .tangent else { return nil }
        let center: CGPoint, first: CGPoint, last: CGPoint
        if method == .center { center = a; first = b; last = c }
        else {
            guard let circle = SketchConstruction.circle(through: a,b,c) else { return nil }
            center = circle.start; first = a; last = b
        }
        guard hypot(first.x-center.x,first.y-center.y) > 1e-8, hypot(last.x-center.x,last.y-center.y) > 1e-8 else { return nil }
        let angle = atan2(first.y-center.y,first.x-center.x)
        let lastAngle = atan2(last.y-center.y,last.x-center.x)
        var sweep = positive(lastAngle-angle)
        if method == .threePoint {
            let middleAngle = positive(atan2(c.y-center.y,c.x-center.x)-angle)
            if middleAngle > sweep { sweep -= 2 * .pi }
        } else if sweep > .pi { sweep -= 2 * .pi }
        guard abs(sweep) > 1e-8 else { return nil }
        return SketchEntity(tool: .arc,start: center,end: first,arcSweepRadians: Double(sweep))
    }
}

extension SketchArcGeometry {
    static func endpoint(_ source: SketchEntity, atEnd: Bool) -> CGPoint? {
        if source.tool == .line && source.isInfinite != true { return atEnd ? source.end : source.start }
        if source.tool == .arc { return atEnd ? source.arcEndPoint : source.end }
        return nil
    }

    static func tangent(from source: SketchEntity, atEnd: Bool, to last: CGPoint) -> SketchEntity? {
        guard let first = endpoint(source,atEnd: atEnd) else { return nil }
        let direction: CGPoint
        if source.tool == .line {
            direction = atEnd ? CGPoint(x: source.end.x-source.start.x,y: source.end.y-source.start.y) : CGPoint(x: source.start.x-source.end.x,y: source.start.y-source.end.y)
        } else {
            let radial = CGPoint(x: first.x-source.start.x,y: first.y-source.start.y)
            let sign: CGFloat = (source.arcSweep >= 0 ? 1 : -1)*(atEnd ? 1 : -1)
            direction = CGPoint(x: -radial.y*sign,y: radial.x*sign)
        }
        let length = hypot(direction.x,direction.y)
        guard length > 1e-8 else { return nil }
        let normal = CGPoint(x: -direction.y/length,y: direction.x/length)
        let chord = CGPoint(x: last.x-first.x,y: last.y-first.y)
        let projection = chord.x*normal.x+chord.y*normal.y
        guard abs(projection) > 1e-8 else { return nil }
        let signedRadius = (chord.x*chord.x+chord.y*chord.y)/(2*projection)
        let center = CGPoint(x: first.x+normal.x*signedRadius,y: first.y+normal.y*signedRadius)
        let firstAngle = atan2(first.y-center.y,first.x-center.x)
        let lastAngle = atan2(last.y-center.y,last.x-center.x)
        let sweep = signedRadius > 0 ? positive(lastAngle-firstAngle) : -positive(firstAngle-lastAngle)
        guard abs(sweep) > 1e-8 else { return nil }
        return SketchEntity(tool: .arc,start: center,end: first,arcSweepRadians: Double(sweep),tangentAttachment: SketchArcAttachment(sourceEntityID: source.id,atEnd: atEnd))
    }

    // Dependency order permits chains of tangent arcs. A missing source, cycle,
    // fixed follower conflict or collapsed circle rejects the whole edit.
    static func solveAttachments(original: [SketchEntity], proposed: [SketchEntity], drivingID: UUID?) -> [SketchEntity]? {
        var result = proposed
        var visited = Set<UUID>(), visiting = Set<UUID>()
        func visit(_ index: Int) -> Bool {
            let entity = result[index]
            if visited.contains(entity.id) { return true }
            guard visiting.insert(entity.id).inserted else { return false }
            if let attachment = entity.tangentAttachment {
                guard entity.tool == .arc,
                      let sourceIndex = result.firstIndex(where: { $0.id == attachment.sourceEntityID }),
                      visit(sourceIndex),
                      let first = endpoint(result[sourceIndex],atEnd: attachment.atEnd),
                      let oldSource = original.first(where: { $0.id == attachment.sourceEntityID }),
                      let oldFirst = endpoint(oldSource,atEnd: attachment.atEnd) else { return false }
                var last = entity.arcEndPoint
                if entity.id != drivingID {
                    last.x += first.x-oldFirst.x
                    last.y += first.y-oldFirst.y
                }
                guard let shape = tangent(from: result[sourceIndex],atEnd: attachment.atEnd,to: last) else { return false }
                if (entity.relations ?? []).contains(.fixed) {
                    guard hypot(entity.start.x-shape.start.x,entity.start.y-shape.start.y) < 1e-8,
                          hypot(entity.end.x-shape.end.x,entity.end.y-shape.end.y) < 1e-8,
                          abs(entity.arcSweep-shape.arcSweep) < 1e-8 else { return false }
                }
                result[index].start = shape.start
                result[index].end = shape.end
                result[index].arcSweepRadians = shape.arcSweepRadians
            }
            visiting.remove(entity.id)
            visited.insert(entity.id)
            return true
        }
        for index in result.indices { if !visit(index) { return nil } }
        return result
    }
}
