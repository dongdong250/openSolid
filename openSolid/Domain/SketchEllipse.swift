import Foundation
import CoreGraphics

enum SketchEllipseGeometry {
    static func create(center: CGPoint, majorPoint: CGPoint, minorPoint: CGPoint) -> SketchEntity? {
        let major = CGPoint(x:majorPoint.x-center.x,y:majorPoint.y-center.y)
        let length=hypot(major.x,major.y)
        guard length > 1e-8 else { return nil }
        let unit=CGPoint(x:major.x/length,y:major.y/length)
        let normal=CGPoint(x:-unit.y,y:unit.x)
        let signedMinor=(minorPoint.x-center.x)*normal.x+(minorPoint.y-center.y)*normal.y
        guard abs(signedMinor)>1e-8 else { return nil }
        let minor=CGPoint(x:center.x+normal.x*signedMinor,y:center.y+normal.y*signedMinor)
        return SketchEntity(tool:.ellipse,start:center,end:majorPoint,ellipseMinorEnd:minor)
    }

    static func boundary(_ entity: SketchEntity, samples: Int = 128) -> [CGPoint] {
        guard let minorEnd=entity.ellipseMinorEnd else { return [] }
        let u=CGPoint(x:entity.end.x-entity.start.x,y:entity.end.y-entity.start.y)
        let v=CGPoint(x:minorEnd.x-entity.start.x,y:minorEnd.y-entity.start.y)
        guard hypot(u.x,u.y)>1e-8,hypot(v.x,v.y)>1e-8 else { return [] }
        return (0..<max(24,samples)).map { index in
            let t=2 * .pi*CGFloat(index)/CGFloat(max(24,samples))
            return CGPoint(x:entity.start.x+u.x*cos(t)+v.x*sin(t),y:entity.start.y+u.y*cos(t)+v.y*sin(t))
        }
    }

    static func minorRadius(_ entity: SketchEntity) -> CGFloat {
        guard let minor=entity.ellipseMinorEnd else { return 0 }
        return hypot(minor.x-entity.start.x,minor.y-entity.start.y)
    }
}
