import AppKit
import MetalKit
import simd
import Observation
import SwiftUI

enum ViewportDisplayStyle: String, CaseIterable, Identifiable {
    case shadedWithEdges = "带边线上色"
    case shaded = "上色"
    case hiddenLinesRemoved = "消除隐藏线"
    case hiddenLinesVisible = "隐藏线可见"
    case wireframe = "线框"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .shadedWithEdges: "cube.fill"
        case .shaded: "cube"
        case .hiddenLinesRemoved: "cube.transparent"
        case .hiddenLinesVisible: "cube.transparent.fill"
        case .wireframe: "square.3.layers.3d"
        }
    }
}

@MainActor
@Observable
final class ViewportCamera {
    private(set) var yaw: Float = -.pi / 4
    private(set) var elevation: Float = .pi / 6
    private(set) var zoom: CGFloat = 1
    private(set) var pan = CGPoint.zero
    private(set) var standardViewIndex = 0
    private var orbitPivot: SIMD3<Float>?
    private var orbitPivotScreen = CGPoint.zero

    /// A value input for the representable: changes to an observable reference alone
    /// can be skipped by SwiftUI when all stored view inputs compare unchanged.
    struct RenderState: Equatable {
        var yaw: Float
        var elevation: Float
        var zoom: CGFloat
        var pan: CGPoint
        var orbitPivot: SIMD3<Float>?
        var orbitPivotScreen: CGPoint
    }

    var renderState: RenderState {
        RenderState(yaw:yaw,elevation:elevation,zoom:zoom,pan:pan,
                    orbitPivot:orbitPivot,orbitPivotScreen:orbitPivotScreen)
    }

    func beginOrbit(at screen: CGPoint, in size: CGSize, pivotWorld: SIMD3<Float>? = nil) {
        let scale = max(Float(min(size.width,size.height) * 0.39 * zoom),1e-8)
        let relativeScreen: CGPoint
        let baseWorld: SIMD3<Float>
        if let currentPivot=orbitPivot {
            relativeScreen = CGPoint(x: screen.x - orbitPivotScreen.x, y: screen.y - orbitPivotScreen.y)
            baseWorld=currentPivot
        } else {
            relativeScreen = CGPoint(x: screen.x - size.width * 0.5 - pan.x, y: screen.y - size.height * 0.5 - pan.y)
            baseWorld = .zero
        }
        orbitPivotScreen = screen
        if let pivotWorld { orbitPivot = pivotWorld; return }
        let horizontal=Float(relativeScreen.x)/scale
        let vertical = -Float(relativeScreen.y)/scale
        let depth = -vertical*sin(elevation)
        let x = horizontal*cos(yaw)+depth*sin(yaw)
        let y = -horizontal*sin(yaw)+depth*cos(yaw)
        let z = vertical*cos(elevation)
        orbitPivot = baseWorld + SIMD3(x, y, z)
    }

    func beginOrbit(at screen: CGPoint, in size: CGSize, mesh: ExtrusionMesh?, snapTolerance: CGFloat = 9) {
        var closest: (distance: CGFloat, world: SIMD3<Float>, screen: CGPoint)?
        for edge in mesh?.edges ?? [] {
            let worldA=SIMD3(Float(edge.0.x),Float(edge.0.y),Float(edge.0.z))
            let worldB=SIMD3(Float(edge.1.x),Float(edge.1.y),Float(edge.1.z))
            let a=project(worldA,in:size),b=project(worldB,in:size)
            let dx=b.x-a.x,dy=b.y-a.y,squared=dx*dx+dy*dy
            guard squared > 1e-8 else { continue }
            let t=max(0,min(1,((screen.x-a.x)*dx+(screen.y-a.y)*dy)/squared))
            let nearest=CGPoint(x:a.x+t*dx,y:a.y+t*dy)
            let distance=hypot(screen.x-nearest.x,screen.y-nearest.y)
            if closest == nil || distance < closest!.distance {
                closest=(distance,worldA+(worldB-worldA)*Float(t),nearest)
            }
        }
        if let closest,closest.distance <= snapTolerance {
            beginOrbit(at:closest.screen,in:size,pivotWorld:closest.world)
        } else { beginOrbit(at:screen,in:size) }
    }

    func endOrbit() { }

    func orbit(by delta: CGPoint) {
        yaw -= Float(delta.x) * 0.008
        elevation = min(.pi / 2 - 0.035, max(0.035, elevation - Float(delta.y) * 0.008))
    }

    func pan(by delta: CGPoint) {
        pan.x += delta.x
        pan.y += delta.y
        if orbitPivot != nil { orbitPivotScreen.x += delta.x; orbitPivotScreen.y += delta.y }
    }

    func zoom(by factor: CGFloat) {
        zoom = min(12, max(0.12, zoom * factor))
    }

    func fit() {
        orbitPivot = nil
        orbitPivotScreen = .zero
        zoom = 1
        pan = .zero
    }

    func fit(mesh: ExtrusionMesh?, in size: CGSize) {
        guard let mesh, size.width > 0, size.height > 0 else {
            fit()
            return
        }

        orbitPivot = nil
        orbitPivotScreen = .zero
        zoom = 1
        pan = .zero
        let projected = mesh.edges.flatMap { edge in
            [edge.0, edge.1].map { point in
                project(SIMD3(Float(point.x), Float(point.y), Float(point.z)), in: size)
            }
        }
        guard let minX = projected.map(\.x).min(),
              let maxX = projected.map(\.x).max(),
              let minY = projected.map(\.y).min(),
              let maxY = projected.map(\.y).max() else { return }

        let boundsWidth = max(maxX - minX, 1)
        let boundsHeight = max(maxY - minY, 1)
        zoom = min(12, max(0.12, min(size.width * 0.72 / boundsWidth, size.height * 0.72 / boundsHeight)))
        pan = CGPoint(
            x: (size.width * 0.5 - (minX + maxX) * 0.5) * zoom,
            y: (size.height * 0.5 - (minY + maxY) * 0.5) * zoom
        )
    }

    func reset() {
        yaw = -.pi / 4
        elevation = .pi / 6
        standardViewIndex = 0
        fit()
    }

    func showNextStandardView() {
        standardViewIndex = (standardViewIndex + 1) % 4
        switch standardViewIndex {
        case 1: align(to: .front)
        case 2: align(to: .top)
        case 3: align(to: .right)
        default: reset()
        }
    }

    func align(to plane: ReferencePlane) {
        switch plane {
        case .top:
            standardViewIndex = 2
            yaw = 0
            elevation = .pi / 2 - 0.01
        case .front:
            standardViewIndex = 1
            yaw = 0
            elevation = 0.01
        case .right:
            standardViewIndex = 3
            yaw = .pi / 2
            elevation = 0.01
        }
        fit()
    }

    func sketchTransform(plane: ReferencePlane, support: SketchSupport?, in size: CGSize) -> CGAffineTransform {
        let origin: SIMD3<Float>
        let u: SIMD3<Float>
        let v: SIMD3<Float>
        if let support {
            origin=SIMD3(Float(support.origin.x),Float(support.origin.y),Float(support.origin.z))
            u=SIMD3(Float(support.u.x),Float(support.u.y),Float(support.u.z))
            v=SIMD3(Float(support.v.x),Float(support.v.y),Float(support.v.z))
        } else {
            origin = .zero
            switch plane {
            case .front: u=SIMD3(1,0,0); v=SIMD3(0,0,1)
            case .top: u=SIMD3(1,0,0); v=SIMD3(0,1,0)
            case .right: u=SIMD3(0,1,0); v=SIMD3(0,0,1)
            }
        }
        let o=project(origin,in:size),pu=project(origin+u,in:size),pv=project(origin+v,in:size)
        let scale=max(min(size.width,size.height)*0.39*zoom,1)
        let center=CGPoint(x:size.width/2+pan.x,y:size.height/2+pan.y)
        let a=(pu.x-o.x)/scale,b=(pu.y-o.y)/scale,c=(o.x-pv.x)/scale,d=(o.y-pv.y)/scale
        return CGAffineTransform(a:a,b:b,c:c,d:d,tx:o.x-a*center.x-c*center.y,ty:o.y-b*center.x-d*center.y)
    }

    func align(to support: SketchSupport) {
        fit()
        let n=support.normal
        yaw=Float(atan2(n.x,n.y))
        elevation=Float(asin(max(-1,min(1,n.z))))
    }

    func isCoplanar(_ triangle: CADTriangle, with support: SketchSupport) -> Bool {
        [triangle.a,triangle.b,triangle.c].allSatisfy { p in
            abs((p.x-support.origin.x)*support.normal.x+(p.y-support.origin.y)*support.normal.y+(p.z-support.origin.z)*support.normal.z)<1e-6
        }
    }

    func faceID(at point:CGPoint,in size:CGSize,mesh:ExtrusionMesh?)->Int? {
        var closest:(Float,Int)?
        for triangle in mesh?.triangles ?? [] {
            guard let id=triangle.faceID else { continue }
            let world=[triangle.a,triangle.b,triangle.c].map { SIMD3<Float>(Float($0.x),Float($0.y),Float($0.z)) }
            let p=world.map { project($0,in:size) },a=p[0],b=p[1],c=p[2]
            let den=(b.y-c.y)*(a.x-c.x)+(c.x-b.x)*(a.y-c.y)
            guard abs(den)>1e-6 else { continue }
            let w0=((b.y-c.y)*(point.x-c.x)+(c.x-b.x)*(point.y-c.y))/den
            let w1=((c.y-a.y)*(point.x-c.x)+(a.x-c.x)*(point.y-c.y))/den
            guard w0>=(-1e-6),w1>=(-1e-6),w0+w1<=1+1e-6 else { continue }
            let z=depth(of:world[0]*Float(w0)+world[1]*Float(w1)+world[2]*Float(1-w0-w1))
            if closest == nil || z<closest!.0 { closest=(z,id) }
        }
        return closest?.1
    }

    /// Test a projected reference against the frontmost solid triangle.  The
    /// tolerance admits references lying on the face itself (including edges).
    func isVisible(_ world: SIMD3<Float>, at point: CGPoint, in size: CGSize, mesh: ExtrusionMesh?) -> Bool {
        guard let mesh else { return true }
        let referenceDepth=depth(of:world)
        for triangle in mesh.triangles {
            let vertices=[triangle.a,triangle.b,triangle.c].map { SIMD3<Float>(Float($0.x),Float($0.y),Float($0.z)) }
            let projected=vertices.map { project($0,in:size) }
            let a=projected[0],b=projected[1],c=projected[2]
            let denominator=(b.y-c.y)*(a.x-c.x)+(c.x-b.x)*(a.y-c.y)
            guard abs(denominator)>1e-6 else { continue }
            let w0=((b.y-c.y)*(point.x-c.x)+(c.x-b.x)*(point.y-c.y))/denominator
            let w1=((c.y-a.y)*(point.x-c.x)+(a.x-c.x)*(point.y-c.y))/denominator
            guard w0 >= -1e-6,w1 >= -1e-6,w0+w1 <= 1+1e-6 else { continue }
            let surface=vertices[0]*Float(w0)+vertices[1]*Float(w1)+vertices[2]*Float(1-w0-w1)
            if depth(of:surface)+0.001 < referenceDepth { return false }
        }
        return true
    }

    func face(at point: CGPoint,in size: CGSize,mesh: ExtrusionMesh?) -> SketchSupport? {
        guard let mesh else { return nil }
        var nearest: (Float,SketchSupport)?
        var frontmost=Float.infinity
        for triangle in mesh.triangles {
            let world=[triangle.a,triangle.b,triangle.c].map { SIMD3(Float($0.x),Float($0.y),Float($0.z)) }
            let screen=world.map { project($0,in:size) }
            let a=screen[0],b=screen[1],c=screen[2]
            let den=(b.y-c.y)*(a.x-c.x)+(c.x-b.x)*(a.y-c.y)
            guard abs(den)>1e-6 else { continue }
            let w0=((b.y-c.y)*(point.x-c.x)+(c.x-b.x)*(point.y-c.y))/den
            let w1=((c.y-a.y)*(point.x-c.x)+(a.x-c.x)*(point.y-c.y))/den
            guard w0 >= -1e-6,w1 >= -1e-6,w0+w1 <= 1+1e-6 else { continue }
            let hit=world[0]*Float(w0)+world[1]*Float(w1)+world[2]*Float(1-w0-w1)
            let hitDepth=depth(of:hit)
            frontmost=min(frontmost,hitDepth)
            guard nearest == nil || hitDepth < nearest!.0 else { continue }
            let preciseWorld=[triangle.a,triangle.b,triangle.c].map { SIMD3<Double>($0.x,$0.y,$0.z) }
            let cross=simd_cross(preciseWorld[1]-preciseWorld[0],preciseWorld[2]-preciseWorld[0])
            guard simd_length(cross)>1e-8 else { continue }
            var n=simd_normalize(cross)
            if n.z < -1e-6 || (abs(n.z)<1e-6 && n.y < 0) { n = -n }
            let angle=atan2(n.x,n.y)
            // Build the frame in double precision with a cross product; Float
            // inverse trigonometry loses small tilts near a normal pole.
            let u=SIMD3<Double>(cos(angle),-sin(angle),0)
            let v=simd_normalize(simd_cross(u,n))
            func cad(_ p:SIMD3<Double>)->CADPoint3D { CADPoint3D(x:Double(p.x),y:Double(p.y),z:Double(p.z)) }
            // Choose the point on the support nearest the world origin so local
            // coordinates match an aligned camera without a viewport-size dependency.
            let origin=n*simd_dot(n,preciseWorld[0])
            let support=SketchSupport(origin:cad(origin),u:cad(u),v:cad(v),normal:cad(n))
            // A curved tessellation patch has no closed planar kernel-edge boundary.
            let boundary=mesh.edges.filter { edge in
                [edge.0,edge.1].allSatisfy { p in
                    abs((p.x-support.origin.x)*support.normal.x+(p.y-support.origin.y)*support.normal.y+(p.z-support.origin.z)*support.normal.z)<1e-6
                }
            }
            guard boundary.count >= 3 else { continue }
            nearest=(hitDepth,support)
        }
        guard let nearest, nearest.0 <= frontmost+1e-6 else { return nil }
        return nearest.1
    }

    func project(_ point: SIMD3<Float>, in size: CGSize) -> CGPoint {
        let cosYaw = cos(yaw)
        let sinYaw = sin(yaw)
        let relative = orbitPivot.map { point-SIMD3($0.x,$0.y,$0.z) } ?? point
        let horizontal = relative.x * cosYaw - relative.y * sinYaw
        let depth = relative.x * sinYaw + relative.y * cosYaw
        let vertical = -depth * sin(elevation) + relative.z * cos(elevation)
        let scale = min(size.width, size.height) * 0.39 * zoom
        if orbitPivot != nil {
            return CGPoint(x:orbitPivotScreen.x+CGFloat(horizontal)*scale,y:orbitPivotScreen.y-CGFloat(vertical)*scale)
        }
        return CGPoint(x:size.width*0.5+CGFloat(horizontal)*scale+pan.x,
                       y:size.height*0.5-CGFloat(vertical)*scale+pan.y)
    }

    private func depth(of point: SIMD3<Float>) -> Float {
        let depthAxis = point.x * sin(yaw) + point.y * cos(yaw)
        let viewDepth = depthAxis * cos(elevation) + point.z * sin(elevation)
        return min(0.98, max(0.02, 0.5 - viewDepth * 0.12))
    }

    func corners(of plane: ReferencePlane, in size: CGSize) -> [CGPoint] {
        worldCorners(of: plane).map { project($0 * 0.72, in: size) }
    }

    func labelPosition(for plane: ReferencePlane, in size: CGSize) -> CGPoint {
        project(labelPoint(of: plane) * 0.72, in: size)
    }

    fileprivate func lineVertices(in size: CGSize, choosingPlane: Bool, sketchPlane: ReferencePlane?, showOrigin: Bool) -> [GPUVertex] {
        var result: [GPUVertex] = []
        let blue = SIMD4<Float>(0.08, 0.30, 0.98, 0.98)
        let muted = SIMD4<Float>(0.30, 0.42, 0.60, 0.75)
        let planes: [ReferencePlane] = choosingPlane ? ReferencePlane.allCases : (sketchPlane.map { [$0] } ?? [])

        for plane in planes {
            let points = corners(of: plane, in: size)
            guard points.count == 4 else { continue }
            for index in 0..<4 {
                result.append(vertex(at: points[index], in: size, color: blue))
                result.append(vertex(at: points[(index + 1) % 4], in: size, color: blue))
            }
        }

        if showOrigin {
            let center = project(SIMD3<Float>(0, 0, 0), in: size)
            let axis = CGFloat(7) * zoom
            result.append(vertex(at: CGPoint(x: center.x - axis, y: center.y), in: size, color: muted))
            result.append(vertex(at: CGPoint(x: center.x + axis, y: center.y), in: size, color: muted))
            result.append(vertex(at: CGPoint(x: center.x, y: center.y - axis), in: size, color: muted))
            result.append(vertex(at: CGPoint(x: center.x, y: center.y + axis), in: size, color: muted))
        }
        return result
    }

    fileprivate func triangleVertices(for mesh: ExtrusionMesh?, in size: CGSize) -> [GPUVertex] {
        guard let mesh else { return [] }
        return mesh.triangles.flatMap { triangle in
            let points=[triangle.a,triangle.b,triangle.c].map { SIMD3<Float>(Float($0.x),Float($0.y),Float($0.z)) }
            let normal=simd_cross(points[1]-points[0],points[2]-points[0])
            let n=simd_length(normal)>1e-8 ? simd_normalize(normal) : SIMD3<Float>(0,0,1)
            // A single material with diffuse illumination, independent of triangle order.
            let light=simd_normalize(SIMD3<Float>(-0.35,0.45,0.82))
            return points.enumerated().map { index,point in
                let supplied=triangle.normals?[index]
                let vn=supplied.map { SIMD3<Float>(Float($0.x),Float($0.y),Float($0.z)) } ?? n
                let shade:Float=0.52+0.48*max(0,simd_dot(vn,light))
                let color=SIMD4<Float>(0.68*shade,0.73*shade,0.80*shade,1)
                return vertex(at:project(point,in:size),in:size,color:color,depth:depth(of:point))
            }
        }
    }

    fileprivate func edgeVertices(for mesh: ExtrusionMesh?, in size: CGSize, dashed:Bool=false) -> [GPUVertex] {
        guard let mesh else { return [] }
        let color = dashed ? SIMD4<Float>(0.48,0.50,0.54,1) : SIMD4<Float>(0.13,0.20,0.29,1)
        // Curved faces have view-dependent silhouettes in addition to OCCT edges.
        struct SegmentKey: Hashable { let a: [Int64]; let b: [Int64] }
        func key(_ point:CADPoint3D)->[Int64] { [point.x,point.y,point.z].map { Int64(($0*1e8).rounded()) } }
        var segments:[SegmentKey:(CADPoint3D,CADPoint3D,Bool,Bool)]=[:]
        let direction=SIMD3<Float>(sin(yaw)*cos(elevation),cos(yaw)*cos(elevation),sin(elevation))
        for triangle in mesh.triangles {
            let points=[triangle.a,triangle.b,triangle.c]
            let vectors=points.map { SIMD3<Float>(Float($0.x),Float($0.y),Float($0.z)) }
            let front=simd_dot(simd_cross(vectors[1]-vectors[0],vectors[2]-vectors[0]),direction)>0
            for i in 0..<3 {
                let a=points[i],b=points[(i+1)%3],ka=key(a),kb=key(b)
                let id=ka.lexicographicallyPrecedes(kb) ? SegmentKey(a:ka,b:kb) : SegmentKey(a:kb,b:ka)
                if let prior=segments[id] { segments[id]=(prior.0,prior.1,prior.2 || front,prior.3 || !front) }
                else { segments[id]=(a,b,front,!front) }
            }
        }
        let silhouettes=segments.values.filter { $0.2 && $0.3 }.map { ($0.0,$0.1) }
        return (mesh.edges+silhouettes).flatMap { start, end -> [GPUVertex] in
            let a=SIMD3<Float>(Float(start.x),Float(start.y),Float(start.z)),b=SIMD3<Float>(Float(end.x),Float(end.y),Float(end.z))
            @MainActor func make(_ world:SIMD3<Float>)->GPUVertex { vertex(at:project(world,in:size),in:size,color:color,depth:depth(of:world)-0.0015) }
            guard dashed else { return [make(a),make(b)] }
            let pa=project(a,in:size),pb=project(b,in:size)
            let length=max(hypot(pb.x-pa.x,pb.y-pa.y),1)
            return stride(from:CGFloat(0),to:length,by:8).flatMap { offset -> [GPUVertex] in
                let t0=Float(offset/length),t1=Float(min(offset+4,length)/length)
                return [make(a+(b-a)*t0),make(a+(b-a)*t1)]
            }
        }
    }

    private func worldCorners(of plane: ReferencePlane) -> [SIMD3<Float>] {
        switch plane {
        case .front:
            [SIMD3(-1, 0, -1), SIMD3(1, 0, -1), SIMD3(1, 0, 1), SIMD3(-1, 0, 1)]
        case .top:
            [SIMD3(-1, -1, 0), SIMD3(1, -1, 0), SIMD3(1, 1, 0), SIMD3(-1, 1, 0)]
        case .right:
            [SIMD3(0, -1, -1), SIMD3(0, 1, -1), SIMD3(0, 1, 1), SIMD3(0, -1, 1)]
        }
    }

    private func labelPoint(of plane: ReferencePlane) -> SIMD3<Float> {
        switch plane {
        case .front: SIMD3(-0.72, 0, -0.62)
        case .top: SIMD3(-0.72, -0.65, 0)
        case .right: SIMD3(0, 0.72, -0.62)
        }
    }
}

private struct GPUVertex {
    var position: SIMD3<Float>
    var color: SIMD4<Float>
}

private func vertex(at point: CGPoint, in size: CGSize, color: SIMD4<Float>, depth: Float = 0) -> GPUVertex {
    let width = max(size.width, 1)
    let height = max(size.height, 1)
    return GPUVertex(
        position: SIMD3(Float(point.x / width * 2 - 1), Float(1 - point.y / height * 2), depth),
        color: color
    )
}

@MainActor
protocol ViewportInputDelegate: AnyObject {
    func viewportDragBegan(at point: CGPoint, size: CGSize)
    func viewportDragEnded()
    func viewportDragged(_ delta: CGPoint, shiftHeld: Bool)
    func viewportScrolled(_ event: NSEvent)
    func viewportMagnified(_ amount: CGFloat)
}

final class CADMetalView: MTKView {
    weak var inputDelegate: ViewportInputDelegate?
    private var previousDragPoint: CGPoint?

    override var acceptsFirstResponder: Bool { true }

    override func otherMouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        previousDragPoint = convert(event.locationInWindow, from: nil)
        inputDelegate?.viewportDragBegan(at: CGPoint(x:previousDragPoint!.x,y:bounds.height-previousDragPoint!.y),size:bounds.size)
    }

    override func otherMouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let previousDragPoint {
            inputDelegate?.viewportDragged(
                CGPoint(x: point.x - previousDragPoint.x, y: point.y - previousDragPoint.y),
                shiftHeld: event.modifierFlags.contains(.shift)
            )
        }
        previousDragPoint = point
    }

    override func otherMouseUp(with event: NSEvent) {
        previousDragPoint = nil
        inputDelegate?.viewportDragEnded()
    }

    override func scrollWheel(with event: NSEvent) {
        inputDelegate?.viewportScrolled(event)
    }

    override func magnify(with event: NSEvent) {
        inputDelegate?.viewportMagnified(event.magnification)
    }
}

struct MetalCADViewport: NSViewRepresentable {
    @Bindable var camera: ViewportCamera
    var cameraState: ViewportCamera.RenderState
    var choosingPlane: Bool
    var sketchPlane: ReferencePlane?
    var showOrigin: Bool
    var extrusionMesh: ExtrusionMesh?
    var displayStyle: ViewportDisplayStyle = .shaded

    func makeCoordinator() -> Renderer {
        let renderer=Renderer(camera: camera, choosingPlane: choosingPlane, sketchPlane: sketchPlane, showOrigin: showOrigin, extrusionMesh: extrusionMesh)
        renderer.displayStyle=displayStyle
        return renderer
    }

    func makeNSView(context: Context) -> CADMetalView {
        let view = CADMetalView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        view.colorPixelFormat = .bgra8Unorm
        view.depthStencilPixelFormat = .depth32Float
        view.clearColor = MTLClearColor(red: 0.94, green: 0.945, blue: 0.95, alpha: 1)
        view.sampleCount = 1
        view.framebufferOnly = true
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.inputDelegate = context.coordinator
        view.delegate = context.coordinator
        context.coordinator.attach(to: view)
        return view
    }

    func updateNSView(_ view: CADMetalView, context: Context) {
        context.coordinator.camera = camera
        context.coordinator.choosingPlane = choosingPlane
        context.coordinator.sketchPlane = sketchPlane
        context.coordinator.showOrigin = showOrigin
        context.coordinator.displayStyle = displayStyle
        context.coordinator.extrusionMesh = extrusionMesh
        view.setNeedsDisplay(view.bounds)
    }

    @MainActor
    final class Renderer: NSObject, MTKViewDelegate, ViewportInputDelegate {
        var camera: ViewportCamera
        var choosingPlane: Bool
        var sketchPlane: ReferencePlane?
        var showOrigin: Bool
        var extrusionMesh: ExtrusionMesh?
    var displayStyle: ViewportDisplayStyle = .shaded
        private weak var view: CADMetalView?
        private let device: MTLDevice?
        private let queue: MTLCommandQueue?
        private var pipeline: MTLRenderPipelineState?
        private var depthState: MTLDepthStencilState?
        private var hiddenDepthState: MTLDepthStencilState?
        private var wireDepthState: MTLDepthStencilState?
        private var depthOnlyPipeline: MTLRenderPipelineState?

        init(camera: ViewportCamera, choosingPlane: Bool, sketchPlane: ReferencePlane?, showOrigin: Bool, extrusionMesh: ExtrusionMesh?) {
            self.camera = camera
            self.choosingPlane = choosingPlane
            self.sketchPlane = sketchPlane
            self.showOrigin = showOrigin
            self.extrusionMesh = extrusionMesh
            device = MTLCreateSystemDefaultDevice()
            queue = device?.makeCommandQueue()
            super.init()
            makePipeline()
        }

        func attach(to view: CADMetalView) {
            self.view = view
            view.inputDelegate = self
            view.delegate = self
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
            view.setNeedsDisplay(view.bounds)
        }

        func draw(in view: MTKView) {
            guard
                let device,
                let queue,
                let pipeline,
                let pass = view.currentRenderPassDescriptor,
                let drawable = view.currentDrawable,
                let commandBuffer = queue.makeCommandBuffer(),
                let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass)
            else { return }

            let size = view.bounds.size
            var vertices = gradientVertices(in: size)
            let triangleStart = vertices.count
            vertices.append(contentsOf: camera.triangleVertices(for: extrusionMesh, in: size))
            let lineStart = vertices.count
            vertices.append(contentsOf: camera.lineVertices(in: size, choosingPlane: choosingPlane, sketchPlane: sketchPlane, showOrigin: showOrigin))
            let edgeStart=vertices.count
            if displayStyle != .shaded { vertices.append(contentsOf: camera.edgeVertices(for: extrusionMesh, in: size)) }
            let hiddenStart=vertices.count
            if displayStyle == .hiddenLinesVisible { vertices.append(contentsOf:camera.edgeVertices(for:extrusionMesh,in:size,dashed:true)) }
            guard let buffer = device.makeBuffer(bytes: vertices, length: MemoryLayout<GPUVertex>.stride * vertices.count) else {
                encoder.endEncoding()
                return
            }

            encoder.setRenderPipelineState(pipeline)
            if let depthState { encoder.setDepthStencilState(depthState) }
            encoder.setVertexBuffer(buffer, offset: 0, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: triangleStart)
            if displayStyle != .wireframe {
                if displayStyle == .hiddenLinesRemoved || displayStyle == .hiddenLinesVisible {
                    if let depthOnlyPipeline { encoder.setRenderPipelineState(depthOnlyPipeline) }
                }
                encoder.drawPrimitives(type: .triangle, vertexStart: triangleStart, vertexCount: lineStart - triangleStart)
                encoder.setRenderPipelineState(pipeline)
            }
            encoder.drawPrimitives(type:.line,vertexStart:lineStart,vertexCount:edgeStart-lineStart)
            if displayStyle == .wireframe { encoder.setDepthStencilState(wireDepthState) }
            encoder.drawPrimitives(type:.line,vertexStart:edgeStart,vertexCount:hiddenStart-edgeStart)
            if displayStyle == .hiddenLinesVisible {
                encoder.setDepthStencilState(hiddenDepthState)
                encoder.drawPrimitives(type:.line,vertexStart:hiddenStart,vertexCount:vertices.count-hiddenStart)
            }
            encoder.endEncoding()
            commandBuffer.present(drawable)
            commandBuffer.commit()
        }

        func viewportDragBegan(at point: CGPoint, size: CGSize) {
            camera.beginOrbit(at:point,in:size,mesh:extrusionMesh)
        }

        func viewportDragEnded() { camera.endOrbit(); redraw() }

        func viewportDragged(_ delta: CGPoint, shiftHeld: Bool) {
            if shiftHeld { camera.pan(by: delta) }
            else { camera.orbit(by: delta) }
            redraw()
        }

        func viewportScrolled(_ event: NSEvent) {
            if event.hasPreciseScrollingDeltas {
                camera.pan(by: CGPoint(x: event.scrollingDeltaX, y: event.scrollingDeltaY))
            } else {
                camera.zoom(by: exp(event.scrollingDeltaY * 0.003))
            }
            redraw()
        }

        func viewportMagnified(_ amount: CGFloat) {
            camera.zoom(by: 1 + amount)
            redraw()
        }

        private func redraw() {
            view?.setNeedsDisplay(view?.bounds ?? .zero)
        }

        private func makePipeline() {
            guard let device, let library = device.makeDefaultLibrary() else {
                NSLog("openSolid could not load the default Metal shader library.")
                return
            }
            do {
                let descriptor = MTLRenderPipelineDescriptor()
                descriptor.vertexFunction = library.makeFunction(name: "viewport_vertex")
                descriptor.fragmentFunction = library.makeFunction(name: "viewport_fragment")
                descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
                descriptor.depthAttachmentPixelFormat = .depth32Float
                pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
                descriptor.colorAttachments[0].writeMask = []
                depthOnlyPipeline = try device.makeRenderPipelineState(descriptor: descriptor)
                let depthDescriptor = MTLDepthStencilDescriptor()
                depthDescriptor.depthCompareFunction = .lessEqual
                depthDescriptor.isDepthWriteEnabled = true
                depthState = device.makeDepthStencilState(descriptor: depthDescriptor)
                depthDescriptor.isDepthWriteEnabled=false
                depthDescriptor.depthCompareFunction = .greater
                hiddenDepthState=device.makeDepthStencilState(descriptor:depthDescriptor)
                depthDescriptor.depthCompareFunction = .always
                wireDepthState=device.makeDepthStencilState(descriptor:depthDescriptor)
            } catch {
                NSLog("openSolid Metal viewport pipeline failed: %@", error.localizedDescription)
            }
        }
    }
}

struct MetalViewportSurface: View {
    @Bindable var camera: ViewportCamera
    var choosingPlane: Bool
    var sketchPlane: ReferencePlane?
    var showOrigin: Bool
    var extrusionMesh: ExtrusionMesh?
    var displayStyle: ViewportDisplayStyle = .shaded

    var body: some View {
        let cameraState = camera.renderState
        Group {
            if MTLCreateSystemDefaultDevice() != nil {
                MetalCADViewport(
                    camera: camera,
                    cameraState: cameraState,
                    choosingPlane: choosingPlane,
                    sketchPlane: sketchPlane,
                    showOrigin: showOrigin,
                    extrusionMesh: extrusionMesh,
                    displayStyle: displayStyle
                )
            } else {
                ZStack {
                    LinearGradient(colors: [.gray.opacity(0.2), .white], startPoint: .top, endPoint: .bottom)
                    ContentUnavailableView("Metal 不可用", systemImage: "exclamationmark.triangle", description: Text("此 Mac 没有可用的 Metal 图形设备。"))
                }
            }
        }
    }
}

private func gradientVertices(in size: CGSize) -> [GPUVertex] {
    let top = SIMD4<Float>(0.80, 0.81, 0.82, 1)
    let bottom = SIMD4<Float>(1, 1, 1, 1)
    let topLeft = vertex(at: CGPoint(x: 0, y: 0), in: size, color: top, depth: 1)
    let topRight = vertex(at: CGPoint(x: size.width, y: 0), in: size, color: top, depth: 1)
    let bottomLeft = vertex(at: CGPoint(x: 0, y: size.height), in: size, color: bottom, depth: 1)
    let bottomRight = vertex(at: CGPoint(x: size.width, y: size.height), in: size, color: bottom, depth: 1)
    return [topLeft, topRight, bottomLeft, bottomLeft, topRight, bottomRight]
}
