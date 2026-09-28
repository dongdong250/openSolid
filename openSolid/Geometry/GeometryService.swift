import Foundation
import CoreGraphics
import Darwin

private struct CGeometryMesh {
    var positions: UnsafeMutablePointer<Double>?
    var normals: UnsafeMutablePointer<Double>?
    var indices: UnsafeMutablePointer<UInt32>?
    var vertexCount: Int
    var indexCount: Int
    var edgePositions: UnsafeMutablePointer<Double>?
    var edgeVertexCount: Int
    var volume: Double
    var vertexPositions: UnsafeMutablePointer<Double>?
    var topologyVertexCount:Int
    var edgeIDs:UnsafeMutablePointer<UInt32>?
    var triangleFaceIDs: UnsafeMutablePointer<UInt32>?
}

private typealias BuildFeaturesFunction = @convention(c) (
    UnsafePointer<Double>?, Int, UnsafePointer<Double>?, Int, Int32, Double,
    UnsafeMutableRawPointer?, UnsafeMutablePointer<CChar>?, Int
) -> Int32
private typealias FreeMeshFunction = @convention(c) (UnsafeMutableRawPointer?) -> Void

enum GeometryServiceError: LocalizedError {
    case libraryUnavailable(String)
    case invalidProfile
    case kernelFailure(String)
    case malformedMesh

    var errorDescription: String? {
        switch self {
        case .libraryUnavailable(let detail): "OCCT 几何内核未加载：\(detail)"
        case .invalidProfile: "请选择有效的闭合矩形、圆形、多边形或槽口轮廓，并检查特征依赖与参数。"
        case .kernelFailure(let detail): detail.isEmpty ? "OCCT 几何计算失败。" : detail
        case .malformedMesh: "OCCT 返回的三角网格数据无效。"
        }
    }
}

/// Swift-facing geometry boundary. OCCT types and ownership remain inside the C++ dylib.
final class GeometryService {
    static let shared = GeometryService()

    private let libraryHandle: UnsafeMutableRawPointer?
    private let buildFeaturesFunction: BuildFeaturesFunction?
    private let freeMeshFunction: FreeMeshFunction?
    let availabilityError: String?
    private var cachedDocument: CADDocument?
    private var cachedMesh: ExtrusionMesh?

    private init() {
        let libraryURL = Bundle.main.privateFrameworksURL?.appendingPathComponent("libOpenSolidGeometry.dylib")
        if let libraryURL, let handle = dlopen(libraryURL.path, RTLD_NOW | RTLD_LOCAL) {
            libraryHandle = handle
            if let featureSymbol=dlsym(handle,"os_geometry_build_features"),let freeSymbol=dlsym(handle,"os_geometry_mesh_free") {
                buildFeaturesFunction=unsafeBitCast(featureSymbol,to:BuildFeaturesFunction.self)
                freeMeshFunction=unsafeBitCast(freeSymbol,to:FreeMeshFunction.self)
                availabilityError=nil
            } else {
                buildFeaturesFunction=nil
                freeMeshFunction=nil
                availabilityError=Self.loaderError("几何桥接缺少参数化特征接口，请使用最新安装包。")
            }
        } else {
            libraryHandle=nil
            buildFeaturesFunction=nil
            freeMeshFunction=nil
            availabilityError=Self.loaderError("找不到 OCCT 运行库。")
        }
    }

    func buildExtrusion(document: CADDocument) throws -> ExtrusionMesh? {
        if document == cachedDocument { return cachedMesh }
        guard !(document.revolution != nil && document.extrusion != nil) else { throw GeometryServiceError.invalidProfile }
        let sourceID = document.revolution?.sourceEntityID ?? document.extrusion?.sourceEntityID
        if sourceID == nil && (document.hole != nil || document.cutExtrusion != nil || document.cutRevolution != nil || document.linearPattern != nil) { throw GeometryServiceError.invalidProfile }
        guard let sourceID, let sourceSketch = document.sketch(containing:sourceID), let entity = sourceSketch.entities.first(where: { $0.id == sourceID }) else { return nil }

        guard let freeMeshFunction else {
            throw GeometryServiceError.libraryUnavailable(availabilityError ?? "请先构建并打包 OCCT 几何内核。")
        }

        let baseParameters=try featureParameters(entity:entity,sketch:sourceSketch,extrusion:document.extrusion,revolution:document.revolution)
        var modifier:[Double]=[]
        var modifierKind:Int32=0
        let modifications=[document.cutExtrusion != nil,document.cutRevolution != nil,document.linearPattern != nil,document.hole != nil].filter { $0 }.count
        guard modifications<=1 else { throw GeometryServiceError.invalidProfile }
        if let cut=document.cutExtrusion {
            guard let sketch=document.sketch(containing:cut.sourceEntityID), let profile=sketch.entities.first(where: { $0.id == cut.sourceEntityID }) else { throw GeometryServiceError.invalidProfile }
            modifier=try featureParameters(entity:profile,sketch:sketch,extrusion:cut,revolution:nil,isCut:true)
            modifierKind=1
        } else if let cut=document.cutRevolution {
            guard let sketch=document.sketch(containing:cut.sourceEntityID), let profile=sketch.entities.first(where: { $0.id == cut.sourceEntityID }) else { throw GeometryServiceError.invalidProfile }
            modifier=try featureParameters(entity:profile,sketch:sketch,extrusion:nil,revolution:RevolutionFeature(sourceEntityID:cut.sourceEntityID,axis:cut.axis,parameters:cut.parameters),isCut:true)
            modifierKind=1
        } else if let pattern=document.linearPattern {
            let parameters=pattern.parameters ?? LinearPatternParameters()
            guard parameters.isValid(primaryAxis:pattern.axis,primaryCount:pattern.instanceCount) else { throw GeometryServiceError.kernelFailure("第二阵列方向必须不同，实例总数不能超过 250。") }
            modifier=[Double(pattern.axis.kernelValue),Double(pattern.instanceCount),pattern.spacing,parameters.reversed ? -1 : 1,Double(parameters.secondAxis.kernelValue),Double(parameters.secondDirection ? parameters.secondCount : 1),parameters.secondSpacing,parameters.secondReversed ? -1 : 1]
            modifierKind=2
        } else if let hole=document.hole {
            guard hole.isValid else { throw GeometryServiceError.kernelFailure("孔类型、尺寸或位置无效。") }
            for position in hole.positions {
                let profile=SketchEntity(tool:.circle,start:position,end:CGPoint(x:position.x+hole.diameter/2,y:position.y))
                let sketch=StoredSketch(id:UUID(),plane:.front,entities:[profile],links:nil,dimensions:nil,support:hole.support)
                let parameters=ExtrusionParameters(endCondition:hole.throughAll ? .throughAll : .blind,reversed:hole.reversed)
                modifier += try featureParameters(entity:profile,sketch:sketch,extrusion:ExtrusionFeature(sourceEntityID:profile.id,depth:hole.depth,parameters:parameters),revolution:nil,isCut:true)
                modifier += [hole.type == .simple ? 0 : (hole.type == .counterbore ? 1 : 2),hole.headDiameter,hole.headDepth,hole.countersinkAngle]
            }
            modifierKind=3
        }
        if let steps=document.additionalFeatures,!steps.isEmpty {
            var sequence:[Double]=[]
            if modifierKind != 0 { sequence += [Double(modifierKind),Double(modifier.count)]+modifier }
            for step in steps {
                guard let sketch=document.sketch(containing:step.sourceEntityID),let profile=sketch.entities.first(where:{$0.id == step.sourceEntityID}) else { throw GeometryServiceError.invalidProfile }
                let parameters=try featureParameters(entity:profile,sketch:sketch,extrusion:step.extrusion,revolution:step.revolution,isCut:step.isCut)
                sequence += [step.isCut ? 1 : 5,Double(parameters.count)]+parameters
            }
            modifier=sequence; modifierKind=4
        }
        guard let buildFeaturesFunction else { throw GeometryServiceError.libraryUnavailable("几何桥接缺少参数化特征接口，请使用最新安装包。") }

        var cMesh = CGeometryMesh(
            positions: nil, normals: nil, indices: nil, vertexCount: 0, indexCount: 0,
            edgePositions: nil, edgeVertexCount: 0, volume: 0, vertexPositions:nil, topologyVertexCount:0, edgeIDs:nil, triangleFaceIDs:nil
        )
        var errorBuffer = [CChar](repeating: 0, count: 512)
        let status=baseParameters.withUnsafeBufferPointer { baseBuffer in
            modifier.withUnsafeBufferPointer { modifierBuffer in
                withUnsafeMutablePointer(to:&cMesh) { meshPointer in
                    errorBuffer.withUnsafeMutableBufferPointer { errorPointer in
                        buildFeaturesFunction(baseBuffer.baseAddress,baseBuffer.count,modifierBuffer.baseAddress,modifierBuffer.count,modifierKind,0.01,UnsafeMutableRawPointer(meshPointer),errorPointer.baseAddress,errorPointer.count)
                    }
                }
            }
        }
        defer {
            withUnsafeMutablePointer(to: &cMesh) { meshPointer in
                freeMeshFunction(UnsafeMutableRawPointer(meshPointer))
            }
        }

        guard status == 0 else {
            let detail = errorBuffer.withUnsafeBufferPointer { buffer -> String in
                guard let base = buffer.baseAddress else { return "" }
                return String(cString: base)
            }
            throw GeometryServiceError.kernelFailure(detail)
        }
        guard
            cMesh.vertexCount > 0,
            cMesh.indexCount > 0,
            cMesh.indexCount.isMultiple(of: 3),
            let positions = cMesh.positions,
            let normals = cMesh.normals,
            let indices = cMesh.indices,
            let edgePositions = cMesh.edgePositions
        else { throw GeometryServiceError.malformedMesh }

        let coordinates = Array(UnsafeBufferPointer(start: positions, count: cMesh.vertexCount * 3))
        let normalCoordinates = Array(UnsafeBufferPointer(start:normals,count:cMesh.vertexCount*3))
        let triangleIndices = Array(UnsafeBufferPointer(start: indices, count: cMesh.indexCount))
        let edgeCoordinates = Array(UnsafeBufferPointer(start: edgePositions, count: cMesh.edgeVertexCount * 3))

        guard triangleIndices.allSatisfy({ Int($0) < cMesh.vertexCount }) else {
            throw GeometryServiceError.malformedMesh
        }

        let triangles = stride(from: 0, to: triangleIndices.count, by: 3).map { offset -> CADTriangle in
            func point(_ index: UInt32) -> CADPoint3D {
                let start = Int(index) * 3
                return CADPoint3D(x: coordinates[start], y: coordinates[start + 1], z: coordinates[start + 2])
            }
            let normalPoints=(0..<3).map { corner -> CADPoint3D in
                let i=Int(triangleIndices[offset+corner])*3
                return CADPoint3D(x:normalCoordinates[i],y:normalCoordinates[i+1],z:normalCoordinates[i+2])
            }
            return CADTriangle(a: point(triangleIndices[offset]), b: point(triangleIndices[offset + 1]), c: point(triangleIndices[offset + 2]),normals:normalPoints,faceID:cMesh.triangleFaceIDs.map { Int($0[offset/3]) })
        }
        let edges = stride(from: 0, to: edgeCoordinates.count - edgeCoordinates.count % 6, by: 6).map { offset in
            (
                CADPoint3D(x: edgeCoordinates[offset], y: edgeCoordinates[offset + 1], z: edgeCoordinates[offset + 2]),
                CADPoint3D(x: edgeCoordinates[offset + 3], y: edgeCoordinates[offset + 4], z: edgeCoordinates[offset + 5])
            )
        }
        let topologyVertices=(0..<cMesh.topologyVertexCount).compactMap { index -> CADPoint3D? in
            guard let values=cMesh.vertexPositions else { return nil }
            return CADPoint3D(x:values[index*3],y:values[index*3+1],z:values[index*3+2])
        }
        let edgeIDs=cMesh.edgeIDs.map { Array(UnsafeBufferPointer(start:$0,count:edges.count)) }
        let mesh = ExtrusionMesh(triangles: triangles, edges: edges, volume: cMesh.volume,topologyVertices:topologyVertices,edgeIDs:edgeIDs)
        cachedDocument = document
        cachedMesh = mesh
        return mesh
    }

    private static func loaderError(_ fallback: String) -> String {
        guard let message = dlerror() else { return fallback }
        return String(cString: message)
    }

    private func featureParameters(entity:SketchEntity,sketch:StoredSketch,extrusion:ExtrusionFeature?,revolution:RevolutionFeature?,isCut:Bool=false) throws -> [Double] {
        guard extrusion != nil || revolution != nil else { throw GeometryServiceError.invalidProfile }
        let e=extrusion?.parameters ?? ExtrusionParameters(reversed:isCut,fromBaseEnd:isCut && extrusion != nil && sketch.support == nil)
        let r=revolution?.parameters ?? RevolutionParameters()
        if let extrusion {
            guard extrusion.depth.isFinite,extrusion.depth>0,e.isValid, isCut || e.endCondition != .throughAll else { throw GeometryServiceError.kernelFailure("拉伸深度、第二方向或薄壁参数无效。") }
        }
        guard r.isValid else { throw GeometryServiceError.kernelFailure("旋转角度总和必须大于 0 且不超过 360°。") }
        let profile=try kernelProfile(for:entity)
        var p=[Double](repeating:0,count:33)
        p[0]=revolution == nil ? 0 : 1; p[1]=Double(sketch.plane.kernelValue); p[2]=Double(profile); p[3]=Double(entity.polygonSideCount ?? 5)
        p[4]=Double(entity.start.x); p[5]=Double(entity.start.y); p[6]=Double(entity.end.x); p[7]=Double(entity.end.y)
        p[8]=extrusion?.depth ?? 1; p[9]=e.secondDirection ? e.secondDepth : 0; p[10]=e.startOffset
        p[11]=(revolution == nil ? e.reversed : r.reversed) ? 1 : 0; p[12]=e.endCondition == .midplane ? 1 : 0
        p[13]=Double(revolution?.axis.kernelValue ?? 1); p[14]=r.angle; p[15]=r.secondDirection ? r.secondAngle : 0
        p[16]=e.thinWall ? e.wallThickness : 0; p[17]=e.thinWall && e.capEnds ? e.capThickness : 0; p[18]=e.endCondition == .throughAll ? 1 : 0; p[19]=e.fromBaseEnd ? 1 : 0
        if let support=sketch.support {
            p[20]=1
            p.replaceSubrange(21...32,with:[support.origin.x,support.origin.y,support.origin.z,support.u.x,support.u.y,support.u.z,support.v.x,support.v.y,support.v.z,support.normal.x,support.normal.y,support.normal.z])
        }
        if entity.tool == .slot {
            guard let width=entity.slotWidth, width.isFinite, width > 0,
                  hypot(entity.end.x-entity.start.x,entity.end.y-entity.start.y)>0.00001 else { throw GeometryServiceError.invalidProfile }
            p[3]=width
            p += [Double(entity.slotArcCenter?.x ?? 0),Double(entity.slotArcCenter?.y ?? 0),entity.slotArcSweepRadians ?? 0]
        }
        return p
    }

    private func kernelProfile(for entity: SketchEntity) throws -> Int32 {
        guard entity.isConstruction != true, entity.rectangleCorners == nil else { throw GeometryServiceError.invalidProfile }
        return switch entity.tool {
        case .rectangle: 0
        case .circle: 1
        case .polygon: entity.polygonCircleMode == .inscribed ? 4 : (entity.polygonCircleMode == .circumscribed ? 3 : 2)
        case .slot: 5
        case .line, .arc, .ellipse, .point, .spline, .text, .select: throw GeometryServiceError.invalidProfile
        }
    }
}

private extension ReferencePlane {
    var kernelValue: Int32 {
        switch self {
        case .front: 0
        case .top: 1
        case .right: 2
        }
    }
}

private extension RevolutionAxis {
    var kernelValue: Int32 {
        switch self {
        case .horizontal: 0
        case .vertical: 1
        }
    }
}

private extension LinearPatternAxis {
    var kernelValue: Int32 {
        switch self {
        case .x: 0
        case .y: 1
        case .z: 2
        }
    }
}
