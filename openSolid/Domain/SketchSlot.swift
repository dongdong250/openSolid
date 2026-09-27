import Foundation
import CoreGraphics

enum SketchSlotMethod: String, CaseIterable, Identifiable {
    case straight = "直槽"
    case centerpoint = "中心点直槽"
    case threePointArc = "三点圆弧槽"
    case centerpointArc = "中心点圆弧槽"
    var id: String { rawValue }
    var requiredPointCount: Int { self == .threePointArc || self == .centerpointArc ? 4 : 3 }
}

enum SketchSlotGeometry {
    /// Straight slots use their two end-center points; the centerpoint version
    /// treats the first point as the slot center and second as the outer tip.
    static func create(_ first: CGPoint, _ second: CGPoint, widthPoint: CGPoint, method: SketchSlotMethod) -> SketchEntity? {
        guard method == .straight || method == .centerpoint else { return nil }
        var a = first, b = second
        if method == .centerpoint {
            let dx = second.x-first.x, dy = second.y-first.y
            let half = hypot(dx,dy)/2
            guard half > 1e-8 else { return nil }
            let angle = atan2(dy,dx)
            let capRadius = abs((widthPoint.x-first.x)*(-sin(angle))+(widthPoint.y-first.y)*cos(angle))
            guard capRadius > 1e-8, half >= capRadius else { return nil }
            let separation = half-capRadius
            a = CGPoint(x:first.x-separation*cos(angle),y:first.y-separation*sin(angle))
            b = CGPoint(x:first.x+separation*cos(angle),y:first.y+separation*sin(angle))
        }
        let dx=b.x-a.x,dy=b.y-a.y, centerDistance=hypot(dx,dy)
        let width=abs(dx*(widthPoint.y-a.y)-dy*(widthPoint.x-a.x))/max(centerDistance,1e-8)*2
        guard width > 1e-8, centerDistance > 1e-8 else { return nil }
        return SketchEntity(tool:.slot,start:a,end:b,slotWidth:Double(width),slotCenterPointMode:method == .centerpoint)
    }

    /// Three-point arc slot: start, end, a point on the arc, then width.
    static func createThreePointArc(_ start: CGPoint, _ end: CGPoint, through: CGPoint, widthPoint: CGPoint) -> SketchEntity? {
        guard let circle = SketchConstruction.circle(through: start, end, through) else { return nil }
        let center = circle.start
        let radius = hypot(start.x-center.x,start.y-center.y)
        let startAngle = atan2(start.y-center.y,start.x-center.x)
        let endAngle = atan2(end.y-center.y,end.x-center.x)
        let throughAngle = atan2(through.y-center.y,through.x-center.x)
        let ccw = positiveAngle(endAngle-startAngle)
        let mid = positiveAngle(throughAngle-startAngle)
        let sweep = mid <= ccw ? ccw : ccw-2 * .pi
        return createArc(center:center,startAngle:startAngle,radius:radius,sweep:sweep,widthPoint:widthPoint)
    }

    /// Centerpoint arc slot: center, start radius point, arc end point, then width.
    static func createCenterpointArc(_ center: CGPoint, start: CGPoint, end: CGPoint, widthPoint: CGPoint) -> SketchEntity? {
        let radius = hypot(start.x-center.x,start.y-center.y)
        guard radius > 1e-8 else { return nil }
        let startAngle = atan2(start.y-center.y,start.x-center.x)
        let endAngle = atan2(end.y-center.y,end.x-center.x)
        var sweep = positiveAngle(endAngle-startAngle)
        if sweep > .pi { sweep -= 2 * .pi }
        return createArc(center:center,startAngle:startAngle,radius:radius,sweep:sweep,widthPoint:widthPoint)
    }

    private static func createArc(center: CGPoint, startAngle: Double, radius: Double, sweep: Double, widthPoint: CGPoint) -> SketchEntity? {
        let halfWidth = abs((widthPoint.x-center.x)*(-sin(startAngle))+(widthPoint.y-center.y)*cos(startAngle))
        guard radius > halfWidth, halfWidth > 1e-8, abs(sweep) > 1e-8, abs(sweep) < 2 * .pi else { return nil }
        let endAngle = startAngle+sweep
        let start = CGPoint(x:center.x+radius*cos(startAngle),y:center.y+radius*sin(startAngle))
        let end = CGPoint(x:center.x+radius*cos(endAngle),y:center.y+radius*sin(endAngle))
        return SketchEntity(tool:.slot,start:start,end:end,slotWidth:halfWidth*2,slotArcCenter:center,slotArcSweepRadians:sweep)
    }

    static func boundary(_ entity: SketchEntity) -> [CGPoint] {
        let half = CGFloat(entity.slotWidth ?? 0)/2
        guard half > 0 else { return [] }
        if let center=entity.slotArcCenter, let sweep=entity.slotArcSweepRadians {
            let dx=entity.start.x-center.x,dy=entity.start.y-center.y
            let radius=hypot(dx,dy), startAngle=atan2(dy,dx)
            guard radius > half, abs(sweep) > 1e-8 else { return [] }
            let segments=max(8,min(128,Int(ceil(abs(sweep)*max(8,radius*2)))))
            let direction: CGFloat = sweep >= 0 ? 1 : -1
            var points:[CGPoint]=[]
            for index in 0...segments {
                let angle=startAngle+CGFloat(sweep)*CGFloat(index)/CGFloat(segments)
                points.append(CGPoint(x:center.x+(radius+half)*cos(angle),y:center.y+(radius+half)*sin(angle)))
            }
            let endAngle=startAngle+CGFloat(sweep)
            let endCenter=CGPoint(x:center.x+radius*cos(endAngle),y:center.y+radius*sin(endAngle))
            let endTangent=endAngle+direction * .pi/2
            for index in 0...16 {
                let angle=endTangent-direction * .pi/2+direction * .pi*CGFloat(index)/16
                points.append(CGPoint(x:endCenter.x+half*cos(angle),y:endCenter.y+half*sin(angle)))
            }
            for index in 0...segments {
                let angle=startAngle+CGFloat(sweep)*(1-CGFloat(index)/CGFloat(segments))
                points.append(CGPoint(x:center.x+(radius-half)*cos(angle),y:center.y+(radius-half)*sin(angle)))
            }
            let startTangent=startAngle-direction * .pi/2
            for index in 0...16 {
                let angle=startTangent-direction * .pi/2+direction * .pi*CGFloat(index)/16
                points.append(CGPoint(x:entity.start.x+half*cos(angle),y:entity.start.y+half*sin(angle)))
            }
            return points
        }
        let dx=entity.end.x-entity.start.x,dy=entity.end.y-entity.start.y,length=hypot(dx,dy)
        guard length > 1e-8 else { return [] }
        let angle=atan2(dy,dx)
        let count=min(256,max(12,Int(ceil(Double.pi*Double(half)*2))))
        var result:[CGPoint]=[]
        for i in 0...count {
            let theta=angle - .pi/2 + .pi*CGFloat(i)/CGFloat(count)
            result.append(CGPoint(x:entity.end.x+half*cos(theta),y:entity.end.y+half*sin(theta)))
        }
        for i in 0...count {
            let theta=angle + .pi/2 + .pi*CGFloat(i)/CGFloat(count)
            result.append(CGPoint(x:entity.start.x+half*cos(theta),y:entity.start.y+half*sin(theta)))
        }
        return result
    }

    private static func positiveAngle(_ angle: Double) -> Double {
        let turn=2 * Double.pi
        return (angle.truncatingRemainder(dividingBy: turn)+turn).truncatingRemainder(dividingBy: turn)
    }
}
