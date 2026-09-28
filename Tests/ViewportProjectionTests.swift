import Foundation
import simd

@main
struct ViewportProjectionTests {
    @MainActor static func main() {
        let camera=ViewportCamera()
        let size=CGSize(width:1200,height:700)
        for plane in ReferencePlane.allCases {
            camera.align(to:plane)
            camera.pan(by:CGPoint(x:24,y:-17))
            camera.zoom(by:1.4)
            camera.beginOrbit(at:CGPoint(x:370,y:290),in:size)
            camera.orbit(by:CGPoint(x:22,y:18))
            let transform=camera.sketchTransform(plane:plane,support:nil,in:size)
            let scale=min(size.width,size.height)*0.39*camera.zoom
            let center=CGPoint(x:size.width/2+camera.pan.x,y:size.height/2+camera.pan.y)
            let local=CGPoint(x:0.37,y:-0.21)
            let virtual=CGPoint(x:center.x+local.x*scale,y:center.y-local.y*scale)
            let world: SIMD3<Float>
            switch plane {
            case .front: world=SIMD3(Float(local.x),0,Float(local.y))
            case .top: world=SIMD3(Float(local.x),Float(local.y),0)
            case .right: world=SIMD3(0,Float(local.x),Float(local.y))
            }
            let actual=camera.project(world,in:size),mapped=virtual.applying(transform)
            precondition(hypot(mapped.x-actual.x,mapped.y-actual.y)<0.001)
            let restored=mapped.applying(transform.inverted())
            precondition(hypot(restored.x-virtual.x,restored.y-virtual.y)<1e-7)
        }
        camera.reset()
        for plane in ReferencePlane.allCases {
            for point in camera.corners(of:plane,in:size) {
                precondition(point.x>0 && point.x<size.width && point.y>0 && point.y<size.height)
            }
        }
        let a=CADPoint3D(x:-1,y:0,z:-1),b=CADPoint3D(x:1,y:0,z:-1)
        let c=CADPoint3D(x:1,y:0,z:1),d=CADPoint3D(x:-1,y:0,z:1)
        let mesh=ExtrusionMesh(triangles:[CADTriangle(a:a,b:b,c:c),CADTriangle(a:a,b:c,c:d)],edges:[(a,b),(b,c),(c,d),(d,a)],volume:0)
        camera.align(to:.front)
        let face=camera.face(at:camera.project(SIMD3<Float>(0.2,0,0.3),in:size),in:size,mesh:mesh)!
        precondition(abs(face.normal.y-1)<1e-6 && abs(face.origin.y)<1e-6)
        precondition(camera.face(at:CGPoint(x:5,y:5),in:size,mesh:mesh) == nil)
        camera.align(to:.top)
        let top=[CADPoint3D(x:-1,y:-1,z:1),CADPoint3D(x:1,y:-1,z:1),CADPoint3D(x:1,y:1,z:1),CADPoint3D(x:-1,y:1,z:1)]
        let cover=ExtrusionMesh(triangles:[CADTriangle(a:top[0],b:top[1],c:top[2]),CADTriangle(a:top[0],b:top[2],c:top[3])],edges:[],volume:0)
        let center=camera.project(SIMD3<Float>(0,0,0),in:size)
        precondition(!camera.isVisible(SIMD3<Float>(0,0,0),at:center,in:size,mesh:cover))
        precondition(camera.isVisible(SIMD3<Float>(0,0,1),at:center,in:size,mesh:cover))
        precondition(camera.isVisible(SIMD3<Float>(0,0,2),at:center,in:size,mesh:cover))
        precondition(camera.isVisible(SIMD3<Float>(0,0,0),at:center,in:size,mesh:nil))
        camera.align(to:face)
        let t=camera.sketchTransform(plane:.front,support:face,in:size)
        precondition(abs(t.a-1)<1e-6 && abs(t.d-1)<1e-6)
        let n=Float(1/sqrt(2.0))
        let worldOrigin=SIMD3<Float>(0,2*n,2*n),u=SIMD3<Float>(1,0,0),v=SIMD3<Float>(0,-n,n)
        func cad(_ p:SIMD3<Float>)->CADPoint3D { CADPoint3D(x:Double(p.x),y:Double(p.y),z:Double(p.z)) }
        let tiltedPoints=[worldOrigin-u-v,worldOrigin+u-v,worldOrigin+u+v,worldOrigin-u+v].map(cad)
        let tilted=ExtrusionMesh(triangles:[CADTriangle(a:tiltedPoints[0],b:tiltedPoints[1],c:tiltedPoints[2]),CADTriangle(a:tiltedPoints[0],b:tiltedPoints[2],c:tiltedPoints[3])],edges:[(tiltedPoints[0],tiltedPoints[1]),(tiltedPoints[1],tiltedPoints[2]),(tiltedPoints[2],tiltedPoints[3]),(tiltedPoints[3],tiltedPoints[0])],volume:0)
        camera.reset()
        let tiltedFace=camera.face(at:camera.project(worldOrigin,in:size),in:size,mesh:tilted)!
        precondition(abs(tiltedFace.u.x*tiltedFace.normal.x+tiltedFace.u.y*tiltedFace.normal.y+tiltedFace.u.z*tiltedFace.normal.z)<1e-6)
        precondition(abs(tiltedFace.v.x*tiltedFace.normal.x+tiltedFace.v.y*tiltedFace.normal.y+tiltedFace.v.z*tiltedFace.normal.z)<1e-6)
        camera.align(to:tiltedFace)
        let tiltedTransform=camera.sketchTransform(plane:.front,support:tiltedFace,in:size)
        precondition(abs(tiltedTransform.a-1)<1e-6 && abs(tiltedTransform.d-1)<1e-6)
        // Near-horizontal faces used to lose the small tilt when Float asin
        // rounded the normal's z component to one, failing kernel orthogonality.
        for slope in [0.00001,0.0001,0.0003,0.001] {
            let points=[CADPoint3D(x:-1,y:-1,z:2-slope),CADPoint3D(x:1,y:-1,z:2-slope),CADPoint3D(x:1,y:1,z:2+slope),CADPoint3D(x:-1,y:1,z:2+slope)]
            let patch=ExtrusionMesh(triangles:[CADTriangle(a:points[0],b:points[1],c:points[2]),CADTriangle(a:points[0],b:points[2],c:points[3])],edges:[(points[0],points[1]),(points[1],points[2]),(points[2],points[3]),(points[3],points[0])],volume:0)
            camera.reset()
            let picked=camera.face(at:camera.project(SIMD3<Float>(0,0,2),in:size),in:size,mesh:patch)!
            func vector(_ p:CADPoint3D)->SIMD3<Double> { SIMD3(p.x,p.y,p.z) }
            let axes=[vector(picked.u),vector(picked.v),vector(picked.normal)]
            for axis in axes { precondition(abs(simd_length(axis)-1)<1e-6) }
            precondition(abs(simd_dot(axes[0],axes[1]))<1e-6)
            precondition(abs(simd_dot(axes[0],axes[2]))<1e-6)
            precondition(abs(simd_dot(axes[1],axes[2]))<1e-6)
        }
        print("Viewport projection and planar face picking tests passed")
    }
}
