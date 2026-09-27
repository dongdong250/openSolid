import Foundation
import CoreGraphics

enum SketchSplineGeometry {
    static func create(_ input: [CGPoint]) -> SketchEntity? {
        var points: [CGPoint] = []
        for point in input where points.last.map({ hypot($0.x-point.x,$0.y-point.y)>1e-8 }) ?? true { points.append(point) }
        guard points.count >= 2, points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return nil }
        return SketchEntity(tool:.spline,start:points[0],end:points[points.count-1],splinePoints:points)
    }

    static func sample(_ points: [CGPoint], stepsPerSegment: Int = 12) -> [CGPoint] {
        guard points.count >= 2 else { return points }
        let steps=max(2,stepsPerSegment)
        var output:[CGPoint]=[]
        for segment in 0..<(points.count-1) {
            let p0=points[max(0,segment-1)]
            let p1=points[segment]
            let p2=points[segment+1]
            let p3=points[min(points.count-1,segment+2)]
            for index in 0..<steps {
                let t=CGFloat(index)/CGFloat(steps),t2=t*t,t3=t2*t
                func interpolate(_ a:CGFloat,_ b:CGFloat,_ c:CGFloat,_ d:CGFloat)->CGFloat {
                    0.5*((2*b)+(-a+c)*t+(2*a-5*b+4*c-d)*t2+(-a+3*b-3*c+d)*t3)
                }
                output.append(CGPoint(x:interpolate(p0.x,p1.x,p2.x,p3.x),y:interpolate(p0.y,p1.y,p2.y,p3.y)))
            }
        }
        output.append(points[points.count-1])
        return output
    }
}
