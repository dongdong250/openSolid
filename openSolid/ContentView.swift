import SwiftUI
import Observation
import UniformTypeIdentifiers
import AppKit

private enum CADTheme {
    static let chrome = Color(red: 0.18, green: 0.19, blue: 0.21)
    static let chromeRaised = Color(red: 0.23, green: 0.24, blue: 0.26)
    static let chromeSelected = Color(red: 0.31, green: 0.33, blue: 0.36)
    static let divider = Color.white.opacity(0.12)
    static let accent = Color(red: 0.20, green: 0.56, blue: 0.88)
    static let treeText = Color.primary.opacity(0.85)
    static let sidebarWidth: CGFloat = 244
    static let taskTabWidth: CGFloat = 29
    static let ribbonHeight: CGFloat = 111
    static let studyHeight: CGFloat = 232
}

private enum CommandTab: String, CaseIterable, Identifiable {
    case features = "特征"
    case sketch = "草图"
    case sketchInk = "草图笔迹"
    case surfaces = "曲面"
    case markup = "注释"
    case evaluate = "评估"
    case mbd = "MBD 尺寸"
    case lifecycle = "生命周期与协作"
    case addons = "附加模块"
    case sheetMetal = "钣金"
    case structureSystem = "结构系统"
    case weldments = "焊件"
    case moldTools = "模具工具"
    case meshModeling = "网格建模"
    case dataMigration = "数据迁移"
    case directEditing = "直接编辑"
    case renderTools = "渲染工具"
    case analysisPreparation = "分析准备"
    case commandPredictor = "命令预测器"

    var id: String { rawValue }
}

private enum ManagerTab: String, CaseIterable, Identifiable {
    case featureTree = "特征树"
    case property = "属性管理器"
    case configuration = "配置"
    case display = "显示"

    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .featureTree: "cube.transparent"
        case .property: "list.bullet.rectangle"
        case .configuration: "point.3.connected.trianglepath.dotted"
        case .display: "paintpalette"
        }
    }
}

private struct ToolbarAction: Identifiable {
    let symbol: String
    let title: String
    var id: String { symbol }
}

private struct TreeRow: Identifiable {
    let title: String
    let symbol: String
    var entityID: UUID? = nil
    var isSketchRoot = false
    var sketchID: UUID? = nil
    var featureStepID: UUID? = nil
    var id: String { title }
}

@MainActor
@Observable
private final class WorkspaceModel {
    var commandTab: CommandTab = .features
    var visibleCommandTabs: [CommandTab] = [.features, .sketch, .sketchInk, .surfaces, .markup, .evaluate, .mbd, .lifecycle, .addons]
    var managerTab: ManagerTab = .featureTree
    var isChoosingPlane = false
    var selectedPlane: ReferencePlane?
    var highlightedPlane: ReferencePlane?
    var isEditingSketch = false
    var isEditingHoleWizard = false
    var holeDraft: HoleFeature?
    var holePositionsTab = false
    var viewportSize = CGSize(width:1000,height:700)
    var isCreatingHole = false
    var isMotionStudy = false
    var isTaskPaneOpen = false
    var showOrigin = true
    var displayStyle: ViewportDisplayStyle = .shaded
    var selectedTreeItem = "原点"
    var featurePreviewStepID=UUID()
    var selectedNormalSketchID: UUID?
    var selectedSolidFace: SketchSupport?
    var selectedSolidFaceID:Int?
    var studyProgress = 0.0
    var sidebarWidth = CADTheme.sidebarWidth
    var studyHeight = CADTheme.studyHeight
    var camera = ViewportCamera()
    var document = CADDocument()
    var sketchTool: SketchTool = .select {
        didSet { if sketchTool != .select { sketchCornerMode=nil; cornerFirstEntityID=nil } }
    }
    var sketchTextContent = "草图文本"
    var sketchTextSize = 0.25
    var sketchLineMethod: SketchLineMethod = .segment
    var sketchForConstruction = false
    var sketchInfiniteLength = false
    var sketchArcMethod: SketchArcMethod = .center
    var sketchSlotMethod: SketchSlotMethod = .straight
    var sketchCircleMethod: SketchCircleMethod = .center
    var sketchRectangleMethod: SketchRectangleMethod = .corner
    var selectedEntityID: UUID?
    var relationTargetID: UUID?
    var relationFirstPoint: SketchPointReference.Position = .start
    var relationSecondPoint: SketchPointReference.Position = .start
    var sketchSelectionPoint = CGPoint.zero
    var isEditingDimension = false
    var sketchDimensionAxis: SketchDimensionAxis = .horizontal
    var sketchDimensionValue = 1.0
    var sketchOffsetDistance: Double = 0.2
    var sketchPolygonSideCount = 6
    var sketchPolygonCircleMode: SketchPolygonCircleMode = .inscribed
    var sketchPatternCount = 3
    var sketchPatternSpacing: Double = 0.5
    var sketchPatternAlongY = false
    var sketchCornerMode: String?
    var sketchCornerSize = 0.2
    var cornerFirstEntityID: UUID?
    var pendingSketchBeforeCreation: CADDocument?
    var pendingSketchUndoCount = 0
    var undoStack: [CADDocument] = []
    var redoStack: [CADDocument] = []
    var documentURL: URL?
    var notice: String?
    var isEditingExtrusion = false
    var isEditingRevolution = false
    var isEditingCutExtrusion = false
    var isEditingCutRevolution = false
    var isEditingLinearPattern = false
    var extrusionSourceID: UUID?
    var extrusionDepth = 1.0
    var extrusionParameters = ExtrusionParameters()
    var revolutionSourceID: UUID?
    var revolutionAxis: RevolutionAxis = .vertical
    var revolutionParameters = RevolutionParameters()
    var cutExtrusionSourceID: UUID?
    var cutExtrusionDepth = 1.0
    var cutExtrusionParameters = ExtrusionParameters(reversed:true,fromBaseEnd:true)
    var cutRevolutionSourceID: UUID?
    var cutRevolutionAxis: RevolutionAxis = .vertical
    var cutRevolutionParameters = RevolutionParameters()
    var patternInstanceCount = 3
    var showFeaturePreview = true
    var patternParameters = LinearPatternParameters()
    var patternSpacing = 5.0
    var patternAxis: LinearPatternAxis = .x

    init() {
        if let storedTabs = UserDefaults.standard.stringArray(forKey: "openSolid.visibleCommandTabs") {
            let restored = storedTabs.compactMap(CommandTab.init(rawValue:))
            if !restored.isEmpty { visibleCommandTabs = restored }
        }
        if let error = GeometryService.shared.availabilityError {
            notice = "几何内核不可用：\(error)"
        }
    }

    func startSketch() {
        if isEditingFeatureCommand { cancelCurrentTool() }
        pendingSketchBeforeCreation = document
        pendingSketchUndoCount = undoStack.count
        isCreatingHole = false
        commandTab = .sketch
        managerTab = .property
        sketchTool = .select
        sketchCornerMode = nil
        cornerFirstEntityID = nil
        selectedEntityID = nil
        isChoosingPlane = true
        isEditingSketch = false
        selectedPlane = nil
        highlightedPlane = nil
        if let face=selectedSolidFace,document.bodyVisible != false {
            select(.front,support:face)
            selectedSolidFace=nil
        } else { camera.reset() }
    }

    func startHoleWizard(editingExisting:Bool=false) {
        guard editingExisting || canStartHoleWizard else { return }
        guard let source=document.extrusion?.sourceEntityID ?? document.revolution?.sourceEntityID,
              let sketch=document.sketch(containing:source) else { return }
        cancelCurrentTool()
        showFeaturePreview=true
        if editingExisting, let hole=document.hole { holeDraft=hole }
        else {
            var support=sketch.support ?? SketchSupport.reference(sketch.plane)
            if let extrusion=document.extrusion {
                let parameters=extrusion.parameters ?? ExtrusionParameters()
                let distance=parameters.startOffset+(parameters.reversed ? -1 : 1)*(parameters.endCondition == .midplane ? extrusion.depth/2 : extrusion.depth)
                support.origin.x += support.normal.x*distance
                support.origin.y += support.normal.y*distance
                support.origin.z += support.normal.z*distance
            }
            holeDraft=HoleFeature(support:support,positions:[],reversed:!(document.extrusion?.parameters?.reversed ?? false))
        }
        isEditingHoleWizard=true
        holePositionsTab=false
        managerTab = .property
        commandTab = .features
        notice="设置孔类型与尺寸，然后切换到位置，在实体平面上单击放置孔。"
    }

    func placeHole(at screen:CGPoint,in size:CGSize) {
        guard isEditingHoleWizard,holePositionsTab,var hole=holeDraft,
              let support=camera.face(at:screen,in:size,mesh:try? GeometryService.shared.buildExtrusion(document:document)) else { notice="请在实体平面上放置孔。"; return }
        let transform=camera.sketchTransform(plane:.front,support:support,in:size)
        guard abs(transform.a*transform.d-transform.b*transform.c)>1e-5 else { return }
        let virtual=screen.applying(transform.inverted()),scale=max(min(size.width,size.height)*0.39*camera.zoom,1)
        let point=CGPoint(x:(virtual.x-size.width/2-camera.pan.x)/scale,y:(size.height/2+camera.pan.y-virtual.y)/scale)
        if !hole.positions.isEmpty {
            let samePlane=abs(support.normal.x*hole.support.normal.x+support.normal.y*hole.support.normal.y+support.normal.z*hole.support.normal.z)>1-1e-6 &&
                abs((support.origin.x-hole.support.origin.x)*hole.support.normal.x+(support.origin.y-hole.support.origin.y)*hole.support.normal.y+(support.origin.z-hole.support.origin.z)*hole.support.normal.z)<1e-5
            guard samePlane else { notice="同一孔特征的孔位置需位于同一平面。"; return }
            let world=CADPoint3D(x:support.origin.x+point.x*support.u.x+point.y*support.v.x,y:support.origin.y+point.x*support.u.y+point.y*support.v.y,z:support.origin.z+point.x*support.u.z+point.y*support.v.z)
            let local=hole.support.local(world)
            guard !hole.positions.contains(where: { hypot($0.x-local.x,$0.y-local.y)<1e-6 }) else { return }
            hole.positions.append(local)
        } else {
            hole.support=support; hole.positions=[point]
            if let mesh=try? GeometryService.shared.buildExtrusion(document:document), !mesh.triangles.isEmpty {
                let points=mesh.triangles.flatMap { [$0.a,$0.b,$0.c] }
                let center=CADPoint3D(x:((points.map(\.x).min() ?? 0)+(points.map(\.x).max() ?? 0))/2,y:((points.map(\.y).min() ?? 0)+(points.map(\.y).max() ?? 0))/2,z:((points.map(\.z).min() ?? 0)+(points.map(\.z).max() ?? 0))/2)
                hole.reversed=(center.x-support.origin.x)*support.normal.x+(center.y-support.origin.y)*support.normal.y+(center.z-support.origin.z)*support.normal.z < 0
            }
        }
        holeDraft=hole
    }

    func holePositionValue(_ index:Int,x:Bool) -> Double {
        guard let hole=holeDraft,hole.positions.indices.contains(index) else { return 0 }
        return Double(x ? hole.positions[index].x : hole.positions[index].y)
    }

    func setHolePosition(_ index:Int,x:Bool,value:Double) {
        guard holeDraft?.positions.indices.contains(index) == true else { return }
        if x { holeDraft?.positions[index].x=CGFloat(value) } else { holeDraft?.positions[index].y=CGFloat(value) }
    }

    func finishHoleWizard() {
        guard isEditingHoleWizard,let hole=holeDraft,hole.isValid else { notice="请设置有效尺寸并至少放置一个孔。"; return }
        var candidate=document; candidate.hole=hole
        do { guard try GeometryService.shared.buildExtrusion(document:candidate) != nil else { throw GeometryServiceError.invalidProfile } }
        catch { notice="孔向导未应用：\(error.localizedDescription)"; return }
        if candidate != document { recordDocumentEdit(); document=candidate }
        isEditingHoleWizard=false; holeDraft=nil; managerTab = .featureTree; selectedTreeItem="孔向导1"
        notice="已创建 \(hole.positions.count) 个\(hole.type.rawValue)。"
    }

    func select(_ plane: ReferencePlane, support: SketchSupport? = nil) {
        guard isChoosingPlane else { return }
        selectedPlane = plane
        highlightedPlane = plane
        isChoosingPlane = false
        isEditingSketch = true
        recordDocumentEdit()
        document.createSketch(on: plane, support: support)
        sketchTool = .select
        selectedTreeItem = plane.rawValue
        if let support { camera.align(to: support) } else { camera.align(to: plane) }
    }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var hasSelectedSketchEntity: Bool { isEditingSketch && selectedSketchEntity != nil }
    var canEditDimension: Bool {
        guard hasSelectedSketchEntity, let selectedSketchEntity, !(selectedSketchEntity.relations ?? []).contains(.fixed) else { return false }
        return selectedSketchEntity.tool != .select && selectedSketchEntity.tool != .slot && selectedSketchEntity.tool != .ellipse && selectedSketchEntity.tool != .arc && selectedSketchEntity.isInfinite != true && selectedSketchEntity.rectangleCorners == nil && selectedSketchEntity.polygonCircleMode == nil
    }
    var canMeasureSelection: Bool { selectedSketchEntity != nil || document.extrusion != nil || document.revolution != nil }
    var canShowMassProperties: Bool { document.extrusion != nil || document.revolution != nil }
    var canTrimSelectedSketchEntity: Bool {
        guard isEditingSketch else { return false }
        guard let entity = selectedSketchEntity, entity.tool == .line,
              entity.isInfinite != true, entity.drivingSize == nil, !(entity.relations ?? []).contains(.fixed) else { return false }
        return document.entities.contains { $0.id != entity.id && ($0.tool == .line || $0.tool == .rectangle) }
    }
    var extrudableSketchEntity: SketchEntity? {
        if let selectedEntityID,
           let selected = document.entities.first(where: { $0.id == selectedEntityID }),
           selected.isConstruction != true,
           selected.tool == .rectangle || selected.tool == .circle || selected.tool == .polygon { return selected }
        return document.entities.last(where: { $0.isConstruction != true && ($0.tool == .rectangle || $0.tool == .circle || $0.tool == .polygon) })
    }
    var canExtrude: Bool {
        guard let entity = extrudableSketchEntity, entity.rectangleCorners == nil else { return false }
        switch entity.tool {
        case .rectangle:
            return abs(entity.end.x - entity.start.x) > 0.005 && abs(entity.end.y - entity.start.y) > 0.005
        case .circle, .arc:
            return hypot(entity.end.x - entity.start.x, entity.end.y - entity.start.y) > 0.005
        case .ellipse:
            return false
        case .slot:
            return false
        case .polygon:
            if entity.polygonCircleMode != nil { return hypot(entity.end.x-entity.start.x,entity.end.y-entity.start.y) > 0.005 }
            return abs(entity.end.x - entity.start.x) > 0.005 && abs(entity.end.y - entity.start.y) > 0.005
        case .line, .point, .spline, .text, .select:
            return false
        }
    }
    var canRevolve: Bool {
        guard let entity = extrudableSketchEntity, entity.rectangleCorners == nil else { return false }
        return supportsRevolution(entity, around: .vertical) || supportsRevolution(entity, around: .horizontal)
    }
    var cuttableSketchEntity: SketchEntity? {
        let baseSourceID = document.extrusion?.sourceEntityID ?? document.revolution?.sourceEntityID
        if let selectedEntityID,
           selectedEntityID != baseSourceID,
           let selected = document.entities.first(where: { $0.id == selectedEntityID }),
           selected.isConstruction != true,
           selected.tool == .rectangle || selected.tool == .circle || selected.tool == .polygon { return selected }
        return document.entities.last(where: { $0.id != baseSourceID && $0.isConstruction != true && ($0.tool == .rectangle || $0.tool == .circle || $0.tool == .polygon) })
    }
    var activeSketchMatchesBase: Bool {
        guard let source = document.extrusion?.sourceEntityID, let sketch=document.sketch(containing:source) else { return false }
        return sketch.plane == document.sketchPlane && sketch.support == document.sketchSupport
    }
    var canCutExtrude: Bool {
        guard (document.extrusion != nil || document.revolution != nil), cuttableSketchEntity != nil, cuttableSketchEntity?.rectangleCorners == nil else { return false }
        return true
    }
    var canCutRevolve: Bool {
        guard (document.extrusion != nil || document.revolution != nil),
              let entity = cuttableSketchEntity, entity.rectangleCorners == nil else { return false }
        return supportsRevolution(entity, around: .vertical) || supportsRevolution(entity, around: .horizontal)
    }
    var canStartHoleWizard: Bool { (document.extrusion != nil || document.revolution != nil) && document.cutExtrusion == nil && document.cutRevolution == nil && document.hole == nil && document.linearPattern == nil }
    var canLinearPattern: Bool {
        document.extrusion != nil && document.cutExtrusion == nil && document.cutRevolution == nil && document.hole == nil && document.linearPattern == nil
    }
    var canFinishLinearPattern: Bool {
        patternInstanceCount >= 2 && patternInstanceCount <= 50 && patternSpacing.isFinite && patternSpacing > 0 && patternParameters.isValid(primaryAxis:patternAxis,primaryCount:patternInstanceCount)
    }
    var featureParametersValid:Bool {
        if isEditingHoleWizard { return holeDraft?.isValid == true }
        if isEditingLinearPattern { return canFinishLinearPattern }
        if isEditingExtrusion { return extrusionSourceID != nil && extrusionDepth.isFinite && extrusionDepth>0 && extrusionParameters.isValid }
        if isEditingCutExtrusion { return cutExtrusionSourceID != nil && cutExtrusionDepth.isFinite && cutExtrusionDepth>0 && cutExtrusionParameters.isValid }
        if isEditingRevolution { return revolutionSourceID != nil && revolutionParameters.isValid }
        if isEditingCutRevolution { return cutRevolutionSourceID != nil && cutRevolutionParameters.isValid }
        return true
    }
    var isEditingFeatureCommand: Bool {
        isEditingExtrusion || isEditingRevolution || isEditingCutExtrusion || isEditingCutRevolution || isEditingLinearPattern || isEditingHoleWizard
    }
    var visibleBodyMesh:ExtrusionMesh? { document.bodyVisible == false ? nil : extrusionMesh }
    var shouldShowSketchInViewport: Bool {
        isEditingSketch || (!isEditingFeatureCommand && document.extrusion == nil && document.revolution == nil && !document.entities.isEmpty)
    }
    var renderDocument: CADDocument {
        var snapshot = document
        if isEditingExtrusion, let extrusionSourceID {
            snapshot.setProfileFeature(extrusion:ExtrusionFeature(sourceEntityID: extrusionSourceID, depth: extrusionDepth, parameters:extrusionParameters),isCut:false,stepID:featurePreviewStepID)
        }
        if isEditingRevolution, let revolutionSourceID {
            snapshot.setProfileFeature(revolution:RevolutionFeature(sourceEntityID: revolutionSourceID, axis: revolutionAxis, parameters:revolutionParameters),isCut:false,stepID:featurePreviewStepID)
        }
        if isEditingCutExtrusion, let cutExtrusionSourceID {
            snapshot.setProfileFeature(extrusion:ExtrusionFeature(sourceEntityID: cutExtrusionSourceID, depth: cutExtrusionDepth, parameters:cutExtrusionParameters),isCut:true,stepID:featurePreviewStepID)
        }
        if isEditingCutRevolution, let cutRevolutionSourceID {
            snapshot.setProfileFeature(revolution:RevolutionFeature(sourceEntityID: cutRevolutionSourceID, axis: cutRevolutionAxis, parameters:cutRevolutionParameters),isCut:true,stepID:featurePreviewStepID)
        }
        if isEditingLinearPattern {
            snapshot.linearPattern = LinearPatternFeature(instanceCount: patternInstanceCount, spacing: patternSpacing, axis: patternAxis, parameters:patternParameters)
        }
        if isEditingHoleWizard,let holeDraft,holeDraft.isValid { snapshot.hole=holeDraft }
        return showFeaturePreview ? snapshot : document
    }
    var extrusionMesh: ExtrusionMesh? {
        do { return try GeometryService.shared.buildExtrusion(document: renderDocument) }
        catch {
            return try? GeometryService.shared.buildExtrusion(document:document)
        }
    }

    var featurePreviewError:String? {
        guard isEditingFeatureCommand,showFeaturePreview else { return nil }
        if isEditingHoleWizard && holeDraft?.positions.isEmpty == true { return nil }
        guard featureParametersValid else { return "请选择轮廓／位置并输入有效参数。" }
        do { _ = try GeometryService.shared.buildExtrusion(document:renderDocument); return nil }
        catch { return error.localizedDescription }
    }

    private func prepareFeatureSession() {
        featurePreviewStepID=UUID()
        isEditingExtrusion=false; isEditingRevolution=false; isEditingCutExtrusion=false
        isEditingCutRevolution=false; isEditingLinearPattern=false; isEditingHoleWizard=false
        holeDraft=nil; pendingSketchBeforeCreation=nil; showFeaturePreview=true; sketchCornerMode=nil
    }

    private var dragDocument: CADDocument?
    private var dragEntityID: UUID?
    private var dragHandle: SketchEditing.Handle = .body

    func previewSketchDrag(from start: CGPoint, to end: CGPoint, tolerance: CGFloat) {
        guard sketchTool == .select, isEditingSketch else { return }
        if dragDocument == nil {
            guard let id = SketchPicking.hit(start, entities: document.entities, tolerance: tolerance)?.entityID else { return }
            dragDocument = document
            dragEntityID = id
            if let entity = document.entities.first(where: { $0.id == id }) {
                dragHandle = SketchEditing.handle(at: start, entity: entity, tolerance: tolerance)
            }
            selectedEntityID = id
            selectedTreeItem = sketchEntityTreeTitle(id) ?? "草图"
        }
        guard let original = dragDocument?.entities.first(where: { $0.id == dragEntityID }),
              let index = document.entities.firstIndex(where: { $0.id == dragEntityID }) else { return }
        guard let snapshot = dragDocument else { return }
        var proposed = snapshot.entities
        proposed[index] = SketchEditing.drag(original, handle: dragHandle, from: start, to: end)
        if let solved = SketchRelationSolver.solve(original: snapshot.entities, proposed: proposed, links: snapshot.sketchLinks ?? [], drivingID: dragEntityID) {
            document.entities = solved
        } else { notice = "关系存在冲突，无法完成本次拖动。" }
    }

    func finishSketchDrag() {
        if let original = dragDocument, original != document {
            undoStack.append(original)
            redoStack.removeAll()
        }
        dragDocument = nil
        dragEntityID = nil
    }

    var selectedSketchEntity: SketchEntity? {
        document.entities.first { $0.id == selectedEntityID }
    }

    func addSketchLink(_ kind: SketchLink.Kind) {
        guard let id = selectedEntityID, let target = relationTargetID, id != target else { return }
        let link = SketchLink(kind: kind,
            first: SketchPointReference(entityID: id,position: relationFirstPoint),
            second: SketchPointReference(entityID: target,position: relationSecondPoint))
        var links = document.sketchLinks ?? []
        guard !links.contains(where: { $0.kind == kind && (($0.first == link.first && $0.second == link.second) || (kind.isSymmetric && $0.first == link.second && $0.second == link.first)) }) else { return }
        links.append(link)
        guard let solved = SketchRelationSolver.solve(original: document.entities,proposed: document.entities,links: links,drivingID: target) else {
            notice = "关系无效或与固定关系冲突。"
            return
        }
        recordDocumentEdit()
        document.entities = solved
        document.sketchLinks = links
    }

    func deleteSketchLink(_ id: UUID) {
        recordDocumentEdit()
        document.sketchLinks?.removeAll { $0.id == id }
    }

    @discardableResult
    private func commitSketchEntityEdit(at index: Int, entity: SketchEntity) -> Bool {
        var proposed = document.entities
        proposed[index] = entity
        guard let solved = SketchRelationSolver.solve(original: document.entities,proposed: proposed,links: document.sketchLinks ?? [],drivingID: entity.id) else {
            notice = "参数与已有关系冲突，未修改草图。"
            return false
        }
        guard solved != document.entities else { return true }
        recordDocumentEdit()
        document.entities = solved
        return true
    }

    func setSketchRelation(_ relation: SketchRelationKind, enabled: Bool) {
        guard let index = document.entities.firstIndex(where: { $0.id == selectedEntityID }) else { return }
        var entity = document.entities[index]
        guard relation == .fixed || entity.tool == .line || entity.tool == .circle || entity.tool == .point else { return }
        guard !enabled || relation == .fixed || !(entity.relations ?? []).contains(.fixed) else { return }
        var relations = entity.relations ?? []
        relations.removeAll { $0 == relation }
        if enabled {
            if entity.tool == .line {
                if relation == .horizontal { relations.removeAll { $0 == .vertical } }
                if relation == .vertical { relations.removeAll { $0 == .horizontal } }
            }
            relations.append(relation)
        }
        entity.relations = relations
        commitSketchEntityEdit(at: index,entity: SketchEditing.enforce(entity))
    }

    func setPolygonOptions(sides: Int? = nil, mode: SketchPolygonCircleMode? = nil) {
        if let sides { sketchPolygonSideCount = min(40,max(3,sides)) }
        if let mode { sketchPolygonCircleMode = mode }
        guard let index = document.entities.firstIndex(where: { $0.id == selectedEntityID && $0.tool == .polygon }),
              !(document.entities[index].relations ?? []).contains(.fixed) else { return }
        var entity = document.entities[index]
        if entity.polygonCircleMode == nil {
            let center = CGPoint(x: (entity.start.x+entity.end.x)/2,y: (entity.start.y+entity.end.y)/2)
            let radius = max(abs(entity.end.x-entity.start.x),abs(entity.end.y-entity.start.y))/2
            entity.start = center
            entity.end = CGPoint(x: center.x,y: center.y-radius)
            entity.polygonCircleMode = .circumscribed
        }
        if let sides { entity.polygonSideCount = min(40,max(3,sides)) }
        if let mode { entity.polygonCircleMode = mode }
        guard entity != document.entities[index] else { return }
        commitSketchEntityEdit(at: index,entity: entity)
    }

    func removeTangentAttachment() {
        guard let index = document.entities.firstIndex(where: { $0.id == selectedEntityID }), document.entities[index].tangentAttachment != nil else { return }
        recordDocumentEdit()
        document.entities[index].tangentAttachment = nil
    }

    func setDrivingSize(_ enabled: Bool) {
        guard let index = document.entities.firstIndex(where: { $0.id == selectedEntityID }),
              (document.entities[index].tool == .line && document.entities[index].isInfinite != true) || document.entities[index].tool == .circle else { return }
        var entity = document.entities[index]
        entity.drivingSize = enabled ? Double(hypot(entity.end.x-entity.start.x,entity.end.y-entity.start.y)) : nil
        commitSketchEntityEdit(at: index,entity: entity)
    }

    func setSketchParameter(_ parameter: SketchParameter, value: Double) {
        guard let index = document.entities.firstIndex(where: { $0.id == selectedEntityID }),
              var updated = parameter.applying(value, to: document.entities[index]),
              updated != document.entities[index] else { return }
        if updated.drivingSize != nil && ((updated.tool == .line && parameter == .length) || (updated.tool == .circle && parameter == .radius)) {
            updated.drivingSize = value
        }
        commitSketchEntityEdit(at: index,entity: updated)
    }

    func setSketchTextProperties(content: String? = nil, size: Double? = nil) {
        guard let index=document.entities.firstIndex(where:{$0.id==selectedEntityID && $0.tool == .text}) else {
            if let content { sketchTextContent=content }
            if let size { sketchTextSize=max(0.05,min(10,size)) }
            return
        }
        var entity=document.entities[index]
        if let content { entity.textContent=content }
        if let size { entity.textSize=max(0.05,min(10,size)) }
        guard entity != document.entities[index] else { return }
        recordDocumentEdit()
        document.entities[index]=entity
    }

    func setInfiniteLine(_ enabled: Bool) {
        sketchInfiniteLength = enabled
        guard let index = document.entities.firstIndex(where: { $0.id == selectedEntityID && $0.tool == .line }) else { return }
        var entity = document.entities[index]
        guard enabled || entity.isInfinite != true else {
            notice = "无限直线不能直接转换为有限线，请新建有限线或撤销转换。"
            return
        }
        entity.isInfinite = enabled
        if enabled { entity.drivingSize = nil }
        commitSketchEntityEdit(at: index,entity: entity)
    }

    func setConstruction(_ enabled: Bool) {
        guard let index = document.entities.firstIndex(where: { $0.id == selectedEntityID }) else { return }
        if enabled && [document.extrusion?.sourceEntityID, document.revolution?.sourceEntityID,
                       document.cutExtrusion?.sourceEntityID, document.cutRevolution?.sourceEntityID].contains(document.entities[index].id) {
            notice = "该轮廓已用于建模特征，请先删除引用它的特征。"
            return
        }
        recordDocumentEdit()
        document.entities[index].isConstruction = enabled
    }

    func addSketchEntity(_ entity: SketchEntity) {
        undoStack.append(document)
        redoStack.removeAll()
        document.entities.append(entity)
        selectedEntityID = entity.id
        selectedTreeItem = sketchEntityTreeTitle(entity.id) ?? "草图"
    }

    func applySketchCorner(at point: CGPoint, scale: CGFloat) {
        guard let mode=sketchCornerMode else { return }
        let cursor=CGPoint(x:point.x,y:point.y)
        let lineEntities = document.entities.filter { $0.tool == .line && $0.isInfinite != true && $0.isConstruction != true }
        let clickedID = SketchPicking.hit(cursor,entities:lineEntities,tolerance:14/max(scale,1))?.entityID
        let selectedPair = cornerFirstEntityID.flatMap { first in clickedID.map { (first,$0) } }
        var candidate: (Int,Int,CGPoint,CGFloat)?
        for i in document.entities.indices where document.entities[i].tool == .line && document.entities[i].isInfinite != true && document.entities[i].isConstruction != true {
            let a=document.entities[i]
            for j in document.entities.indices where j > i && document.entities[j].tool == .line && document.entities[j].isInfinite != true && document.entities[j].isConstruction != true {
                let b=document.entities[j]
                if let pair = selectedPair, pair.0 != pair.1,
                   !([a.id,b.id].contains(pair.0) && [a.id,b.id].contains(pair.1)) { continue }
                let r=CGPoint(x:a.end.x-a.start.x,y:a.end.y-a.start.y), s=CGPoint(x:b.end.x-b.start.x,y:b.end.y-b.start.y)
                let den=r.x*s.y-r.y*s.x
                guard abs(den)>1e-9 else { continue }
                let q=CGPoint(x:b.start.x-a.start.x,y:b.start.y-a.start.y)
                let t=(q.x*s.y-q.y*s.x)/den, u=(q.x*r.y-q.y*r.x)/den
                guard t >= -1e-7, t <= 1+1e-7, u >= -1e-7, u <= 1+1e-7 else { continue }
                let corner=CGPoint(x:a.start.x+t*r.x,y:a.start.y+t*r.y)
                let distance=hypot(corner.x-cursor.x,corner.y-cursor.y)
                if candidate == nil || distance < candidate!.3 { candidate=(i,j,corner,distance) }
            }
        }
        guard let (i,j,corner,distance)=candidate,
              distance <= 14/max(scale,1) || (selectedPair != nil && selectedPair!.0 != selectedPair!.1) else {
            if let clickedID { cornerFirstEntityID=clickedID; selectedEntityID=clickedID; notice="已选择第一条邻边，请选择第二条相交邻边。" }
            else { notice="请单击实线拐点，或依次选择两条相交实线。" }
            return
        }
        let first=document.entities[i], second=document.entities[j]
        guard let result=SketchCornerGeometry.create(first:first,second:second,corner:corner,size:CGFloat(sketchCornerSize),fillet:mode == "圆角") else { notice="圆角／倒角尺寸过大或邻边退化。"; return }
        var connector=result.2
        guard !(first.relations ?? []).contains(.fixed), !(second.relations ?? []).contains(.fixed),
              first.drivingSize == nil, second.drivingSize == nil,
              !(document.sketchLinks ?? []).contains(where: { $0.first.entityID == first.id || $0.second.entityID == first.id || $0.first.entityID == second.id || $0.second.entityID == second.id }) else {
            notice="邻边有固定、驱动尺寸或实体关系，请先解除后创建圆角／倒角。"; return
        }
        undoStack.append(document); redoStack.removeAll()
        cornerFirstEntityID=nil
        document.entities[i]=result.0; document.entities[j]=result.1
        connector.isConstruction=sketchForConstruction; document.entities.append(connector); selectedEntityID=connector.id; sketchCornerMode=nil
        notice="已创建草图\(mode)。"
    }

    func selectSketchEntity(at point: CGPoint, size: CGSize, scale: CGFloat, center: CGPoint) {
        let cursor = CGPoint(x: (point.x - center.x) / scale, y: (center.y - point.y) / scale)
        sketchSelectionPoint = cursor
        let hit = SketchPicking.hit(cursor, entities: document.entities, tolerance: 10 / scale)
        selectedEntityID = hit?.entityID
        selectedTreeItem = selectedEntityID.flatMap { sketchEntityTreeTitle($0) } ?? "草图"
    }

    func deleteSelectedEntity() {
        guard let selectedEntityID, document.entities.contains(where: { $0.id == selectedEntityID }) else { return }
        undoStack.append(document)
        redoStack.removeAll()
        for index in document.entities.indices where document.entities[index].tangentAttachment?.sourceEntityID == selectedEntityID { document.entities[index].tangentAttachment = nil }
        document.entities.removeAll { $0.id == selectedEntityID }
        document.sketchLinks?.removeAll { $0.first.entityID == selectedEntityID || $0.second.entityID == selectedEntityID }
        if document.extrusion?.sourceEntityID == selectedEntityID {
            document.extrusion = nil
            document.hole=nil
            document.linearPattern=nil
            document.cutExtrusion = nil
            document.cutRevolution = nil
        } else if document.revolution?.sourceEntityID == selectedEntityID {
            document.revolution = nil
            document.hole=nil
        } else if document.cutExtrusion?.sourceEntityID == selectedEntityID {
            document.cutExtrusion = nil
        } else if document.cutRevolution?.sourceEntityID == selectedEntityID {
            document.cutRevolution = nil
        }
        self.selectedEntityID = nil
        selectedTreeItem = "草图"
    }

    func trimSelectedSketchEntity() {
        guard isEditingSketch,
              let selectedID = selectedEntityID,
              let index = document.entities.firstIndex(where: { $0.id == selectedID }),
              document.entities[index].tool == .line else {
            notice = "修剪目前适用于与其他直线或矩形边相交的直线。"
            return
        }
        let selected = document.entities[index]
        guard selected.isInfinite != true, selected.drivingSize == nil, !(selected.relations ?? []).contains(.fixed) else {
            notice = "修剪前请先删除长度尺寸或固定关系。"
            return
        }
        let direction = CGPoint(x: selected.end.x - selected.start.x, y: selected.end.y - selected.start.y)
        let lengthSquared = direction.x * direction.x + direction.y * direction.y
        guard lengthSquared > 1e-12 else { return }
        let clickT = min(1, max(0, ((sketchSelectionPoint.x - selected.start.x) * direction.x + (sketchSelectionPoint.y - selected.start.y) * direction.y) / lengthSquared))
        var intersections: [(point: CGPoint, t: CGFloat)] = []
        for (otherIndex, entity) in document.entities.enumerated() where otherIndex != index {
            for segment in sketchSegments(for: entity) {
                guard let hit = segmentIntersection(selected.start, selected.end, segment.0, segment.1) else { continue }
                intersections.append((hit.point, hit.firstT))
            }
        }
        guard let intersection = intersections.min(by: { abs($0.t - clickT) < abs($1.t - clickT) }) else {
            notice = "所选直线没有与其他直线或矩形边相交。"
            return
        }
        var trimmed = selected
        if clickT < intersection.t { trimmed.start = intersection.point }
        else { trimmed.end = intersection.point }
        guard commitSketchEntityEdit(at: index,entity: trimmed) else { return }
        selectedEntityID = selected.id
        notice = "已修剪所选直线。"
    }

    func offsetSelectedSketchEntity() {
        guard isEditingSketch else { return }
        guard let entity = selectedSketchEntity else {
            notice = "请先选择要偏移的草图实体。"
            return
        }
        guard entity.rectangleCorners == nil else {
            notice = "旋转矩形与平行四边形的等距偏移正在补充。"
            return
        }
        let distance = CGFloat(max(0.01, sketchOffsetDistance))
        var copy = entity
        copy.id = UUID()
        copy.tangentAttachment = nil
        switch entity.tool {
        case .line:
            let dx = entity.end.x - entity.start.x
            let dy = entity.end.y - entity.start.y
            let length = hypot(dx, dy)
            guard length > 1e-8 else { return }
            var nx = -dy / length
            var ny = dx / length
            let midX = (entity.start.x + entity.end.x) * 0.5
            let midY = (entity.start.y + entity.end.y) * 0.5
            if midX * nx + midY * ny < 0 { nx = -nx; ny = -ny }
            let ox = nx * distance
            let oy = ny * distance
            copy.start = CGPoint(x: entity.start.x + ox, y: entity.start.y + oy)
            copy.end = CGPoint(x: entity.end.x + ox, y: entity.end.y + oy)
        case .polygon where entity.polygonCircleMode != nil:
            let radius = hypot(entity.end.x-entity.start.x,entity.end.y-entity.start.y)
            let increment = entity.polygonCircleMode == .inscribed ? distance : distance/cos(.pi/CGFloat(entity.polygonSideCount ?? 6))
            let factor = (radius+increment)/max(radius,1e-8)
            copy.end = CGPoint(x: entity.start.x+(entity.end.x-entity.start.x)*factor,y: entity.start.y+(entity.end.y-entity.start.y)*factor)
        case .rectangle, .polygon:
            copy.start = CGPoint(x: min(entity.start.x, entity.end.x) - distance, y: min(entity.start.y, entity.end.y) - distance)
            copy.end = CGPoint(x: max(entity.start.x, entity.end.x) + distance, y: max(entity.start.y, entity.end.y) + distance)
        case .slot:
            if let center=entity.slotArcCenter {
                let pathRadius=hypot(entity.start.x-center.x,entity.start.y-center.y)
                guard CGFloat(entity.slotWidth ?? 0)/2+distance < pathRadius else {
                    notice = "圆弧槽偏移量不能超过内侧圆弧半径。"
                    return
                }
            }
            copy.slotWidth = Double(CGFloat(entity.slotWidth ?? 0) + 2*distance)
        case .ellipse:
            notice = "椭圆的等距偏移需要椭圆曲线拟合，当前尚未实现。"
            return
        case .point:
            notice = "草图点没有可偏移的边界。"
            return
        case .spline, .text:
            notice = "当前草图实体不支持偏移。"
            return
        case .circle, .arc:
            let radius = hypot(entity.end.x - entity.start.x, entity.end.y - entity.start.y)
            let dx = entity.end.x - entity.start.x
            let dy = entity.end.y - entity.start.y
            let scale = (radius + distance) / max(radius, 1e-8)
            copy.end = CGPoint(x: entity.start.x + dx * scale, y: entity.start.y + dy * scale)
        case .select:
            return
        }
        if copy.drivingSize != nil {
            copy.drivingSize = Double(hypot(copy.end.x-copy.start.x,copy.end.y-copy.start.y))
        }
        recordDocumentEdit()
        document.entities.append(copy)
        selectedEntityID = copy.id
        selectedTreeItem = sketchEntityTreeTitle(copy.id) ?? "草图"
        notice = "已按 \(String(format: "%.2f", Double(distance))) 偏移实体。"
    }

    func mirrorSelectedSketchEntity(horizontal: Bool = false) {
        guard isEditingSketch else { return }
        guard let entity = selectedSketchEntity else {
            notice = "请先选择要镜像的草图实体。"
            return
        }
        var copy = entity
        copy.id = UUID()
        copy.tangentAttachment = nil
        if horizontal {
            copy.start.y = -entity.start.y
            copy.end.y = -entity.end.y
        } else {
            copy.start.x = -entity.start.x
            copy.end.x = -entity.end.x
        }
        if entity.tool == .arc { copy.arcSweepRadians = -Double(entity.arcSweep) }
        if entity.tool == .slot, let center=entity.slotArcCenter {
            copy.slotArcCenter = horizontal ? CGPoint(x:center.x,y:-center.y) : CGPoint(x:-center.x,y:center.y)
            copy.slotArcSweepRadians = -(entity.slotArcSweepRadians ?? 0)
        }
        copy.ellipseMinorEnd = entity.ellipseMinorEnd.map { horizontal ? CGPoint(x:$0.x,y:-$0.y) : CGPoint(x:-$0.x,y:$0.y) }
        copy.rectangleCorners = entity.rectangleCorners?.map {
            horizontal ? CGPoint(x: $0.x,y: -$0.y) : CGPoint(x: -$0.x,y: $0.y)
        }
        recordDocumentEdit()
        document.entities.append(copy)
        selectedEntityID = copy.id
        selectedTreeItem = sketchEntityTreeTitle(copy.id) ?? "草图"
        notice = horizontal ? "已围绕草图水平中心轴镜像。" : "已围绕草图竖直中心轴镜像。"
    }

    func patternSelectedSketchEntity() {
        guard isEditingSketch else { return }
        guard let entity = selectedSketchEntity else {
            notice = "请先选择要线性阵列的草图实体。"
            return
        }
        let count = min(10, max(2, sketchPatternCount))
        let spacing = CGFloat(max(0.01, sketchPatternSpacing))
        var copies: [SketchEntity] = []
        for instance in 1..<count {
            var copy = entity
            copy.id = UUID()
            copy.tangentAttachment = nil
            let offset = CGFloat(instance) * spacing
            if sketchPatternAlongY {
                copy.start.y += offset
                copy.end.y += offset
            } else {
                copy.start.x += offset
                copy.end.x += offset
            }
            if let center=entity.slotArcCenter { copy.slotArcCenter=CGPoint(x:center.x+(sketchPatternAlongY ? 0 : offset),y:center.y+(sketchPatternAlongY ? offset : 0)) }
            copy.rectangleCorners = entity.rectangleCorners?.map {
                CGPoint(x: $0.x+(sketchPatternAlongY ? 0 : offset),y: $0.y+(sketchPatternAlongY ? offset : 0))
            }
            if let minor=entity.ellipseMinorEnd { copy.ellipseMinorEnd=CGPoint(x:minor.x+(sketchPatternAlongY ? 0 : offset),y:minor.y+(sketchPatternAlongY ? offset : 0)) }
            copies.append(copy)
        }
        recordDocumentEdit()
        document.entities.append(contentsOf: copies)
        let lastCopyID = copies.last?.id ?? entity.id
        selectedEntityID = lastCopyID
        selectedTreeItem = sketchEntityTreeTitle(lastCopyID) ?? "草图"
        notice = "已沿 \(sketchPatternAlongY ? "Y" : "X") 方向阵列，共 \(count) 个实例。"
    }

    func measureSelection() {
        guard let entity = selectedSketchEntity else {
            showMassProperties()
            return
        }
        switch entity.tool {
        case .line:
            if entity.isInfinite == true { notice = "无限直线，角度：\(String(format: "%.3f", SketchParameter.angle.value(in: entity)))°"; return }
            notice = "直线长度：\(String(format: "%.3f", Double(hypot(entity.end.x - entity.start.x, entity.end.y - entity.start.y))))"
        case .rectangle:
            let width = SketchParameter.width.value(in: entity)
            let height = SketchParameter.height.value(in: entity)
            notice = "矩形：宽 \(String(format: "%.3f", Double(width))) × 高 \(String(format: "%.3f", Double(height)))"
        case .circle, .arc:
            let diameter = 2 * hypot(entity.end.x - entity.start.x, entity.end.y - entity.start.y)
            notice = "圆直径：\(String(format: "%.3f", Double(diameter)))"
        case .ellipse:
            notice = "椭圆：主轴半径 \(String(format:"%.3f",SketchParameter.radius.value(in:entity)))，次轴半径 \(String(format:"%.3f",SketchParameter.minorRadius.value(in:entity)))"
        case .slot:
            notice = "槽口：总长 \(String(format: "%.3f", SketchParameter.length.value(in: entity)))，宽 \(String(format: "%.3f", entity.slotWidth ?? 0))"
        case .polygon:
            let vertices = entity.polygonVertices
            let width = (vertices.map(\.x).max() ?? 0)-(vertices.map(\.x).min() ?? 0)
            let height = (vertices.map(\.y).max() ?? 0)-(vertices.map(\.y).min() ?? 0)
            notice = "\(entity.polygonSideCount ?? 5) 边形范围：宽 \(String(format: "%.3f", Double(width))) × 高 \(String(format: "%.3f", Double(height)))"
        case .point:
            notice = "草图点：X \(String(format: "%.3f", Double(entity.start.x)))，Y \(String(format: "%.3f", Double(entity.start.y)))"
        case .spline:
            let points=SketchSplineGeometry.sample(entity.splinePoints ?? [])
            let length=zip(points,points.dropFirst()).reduce(CGFloat.zero) { $0+hypot($1.0.x-$1.1.x,$1.0.y-$1.1.y) }
            notice = "样条曲线长度：\(String(format:"%.3f",Double(length)))"
        case .text:
            notice = "草图文本：\(entity.textContent ?? "")"
        case .select:
            notice = "请选择一个草图实体进行测量。"
        }
    }

    func startDimensionEdit() {
        guard canEditDimension, let entity = selectedSketchEntity else { return }
        sketchDimensionAxis = .horizontal
        switch entity.tool {
        case .line:
            sketchDimensionValue = Double(hypot(entity.end.x - entity.start.x, entity.end.y - entity.start.y))
        case .rectangle:
            sketchDimensionValue = Double(abs(entity.end.x - entity.start.x))
        case .circle, .arc:
            sketchDimensionValue = Double(hypot(entity.end.x - entity.start.x, entity.end.y - entity.start.y))
        case .ellipse:
            return
        case .point:
            return
        case .spline, .text:
            return
        case .slot:
            sketchDimensionValue = SketchParameter.length.value(in: entity)
        case .polygon:
            sketchDimensionValue = Double(abs(entity.end.x - entity.start.x))
        case .select:
            return
        }
        isEditingDimension = true
        managerTab = .property
        notice = "编辑所选草图实体的尺寸。"
    }

    func dimensionPreview(for entity: SketchEntity) -> SketchEntity {
        guard isEditingDimension, entity.id == selectedEntityID,
              sketchDimensionValue.isFinite, sketchDimensionValue > 0 else { return entity }
        var preview = entity
        let value = CGFloat(sketchDimensionValue)
        switch preview.tool {
        case .line:
            let dx = preview.end.x - preview.start.x
            let dy = preview.end.y - preview.start.y
            let length = hypot(dx, dy)
            guard length > 1e-8 else { return entity }
            preview.end = CGPoint(x: preview.start.x + dx * value / length, y: preview.start.y + dy * value / length)
        case .rectangle, .polygon:
            if sketchDimensionAxis == .horizontal {
                let direction: CGFloat = preview.end.x >= preview.start.x ? 1 : -1
                preview.end.x = preview.start.x + direction * value
            } else {
                let direction: CGFloat = preview.end.y >= preview.start.y ? 1 : -1
                preview.end.y = preview.start.y + direction * value
            }
        case .slot:
            if let updated = SketchParameter.length.applying(Double(value),to:preview) { preview=updated }
        case .ellipse:
            return entity
        case .point:
            return entity
        case .spline, .text:
            return entity
        case .circle, .arc:
            let dx = preview.end.x - preview.start.x
            let dy = preview.end.y - preview.start.y
            let radius = hypot(dx, dy)
            if radius > 1e-8 {
                preview.end = CGPoint(x: preview.start.x + dx * value / radius, y: preview.start.y + dy * value / radius)
            } else {
                preview.end = CGPoint(x: preview.start.x + value, y: preview.start.y)
            }
        case .select:
            return entity
        }
        return preview
    }

    func finishDimensionEdit() {
        guard isEditingDimension,
              sketchDimensionValue.isFinite,
              sketchDimensionValue > 0,
              let selectedEntityID,
              let index = document.entities.firstIndex(where: { $0.id == selectedEntityID }) else {
            notice = "尺寸必须是大于零的有限数值。"
            return
        }
        var entity = document.entities[index]
        let value = CGFloat(sketchDimensionValue)
        switch entity.tool {
        case .line:
            let dx = entity.end.x - entity.start.x
            let dy = entity.end.y - entity.start.y
            let currentLength = hypot(dx, dy)
            guard currentLength > 1e-8 else {
                notice = "零长度直线无法设置长度。"
                return
            }
            let scale = value / currentLength
            entity.end = CGPoint(x: entity.start.x + dx * scale, y: entity.start.y + dy * scale)
        case .rectangle, .polygon:
            if sketchDimensionAxis == .horizontal {
                let direction: CGFloat = entity.end.x >= entity.start.x ? 1 : -1
                entity.end.x = entity.start.x + direction * value
            } else {
                let direction: CGFloat = entity.end.y >= entity.start.y ? 1 : -1
                entity.end.y = entity.start.y + direction * value
            }
        case .slot, .ellipse:
            return
        case .point:
            return
        case .spline, .text:
            return
        case .circle, .arc:
            let dx = entity.end.x - entity.start.x
            let dy = entity.end.y - entity.start.y
            let currentRadius = hypot(dx, dy)
            if currentRadius > 1e-8 {
                let scale = value / currentRadius
                entity.end = CGPoint(x: entity.start.x + dx * scale, y: entity.start.y + dy * scale)
            } else {
                entity.end = CGPoint(x: entity.start.x + value, y: entity.start.y)
            }
        case .select:
            return
        }
        if entity.tool == .line || entity.tool == .circle { entity.drivingSize = sketchDimensionValue }
        guard commitSketchEntityEdit(at: index,entity: entity) else { return }
        isEditingDimension = false
        notice = "已更新草图尺寸：\(String(format: "%.3f", sketchDimensionValue))。"
    }

    func cancelDimensionEdit() {
        guard isEditingDimension else { return }
        isEditingDimension = false
        managerTab = .property
        commandTab = .sketch
    }

    func showMassProperties() {
        guard document.extrusion != nil || document.revolution != nil else {
            notice = "当前模型没有可计算质量属性的实体。"
            return
        }
        do {
            guard let mesh = try GeometryService.shared.buildExtrusion(document: document) else {
                throw GeometryServiceError.invalidProfile
            }
            notice = "实体体积：\(String(format: "%.3f", mesh.volume)) 模型单位³"
        } catch {
            notice = "质量属性计算失败：\(error.localizedDescription)"
        }
    }

    func sketchEntityTreeTitle(_ entityID: UUID) -> String? {
        guard let index = document.entities.firstIndex(where: { $0.id == entityID }) else { return nil }
        let entity = document.entities[index]
        let ordinal = document.entities[...index].filter { $0.tool == entity.tool }.count
        return "草图实体 · \(entity.tool.rawValue)\(ordinal)"
    }

    private func supportsRevolution(_ entity: SketchEntity, around axis: RevolutionAxis) -> Bool {
        switch entity.tool {
        case .rectangle, .polygon:
            let vertices = entity.tool == .polygon ? entity.polygonVertices : entity.rectangleVertices
            let coordinates = vertices.map { axis == .vertical ? $0.x : $0.y }
            let minimum = coordinates.min() ?? 0
            let maximum = coordinates.max() ?? 0
            return minimum > 0.005 || maximum < -0.005
        case .circle, .arc:
            let radius = hypot(entity.end.x - entity.start.x, entity.end.y - entity.start.y)
            let axisDistance = abs(axis == .vertical ? entity.start.x : entity.start.y)
            return radius > 0.005 && axisDistance > radius + 0.005
        case .line, .slot, .ellipse, .point, .spline, .text, .select:
            return false
        }
    }

    private func defaultRevolutionAxis(for entity: SketchEntity) -> RevolutionAxis {
        if supportsRevolution(entity, around: .vertical) { return .vertical }
        if supportsRevolution(entity, around: .horizontal) { return .horizontal }
        return .vertical
    }

    func activateSketch(_ id: UUID) { selectNormalSketch(id) }

    func selectNormalSketch(_ id:UUID,entityID:UUID?=nil) {
        document.activateSketch(id)
        selectedNormalSketchID=id; selectedEntityID=entityID; selectedSolidFace=nil; selectedSolidFaceID=nil
        selectedTreeItem="草图"
        if isEditingExtrusion { extrusionSourceID=extrudableSketchEntity?.id }
        if isEditingRevolution { revolutionSourceID=extrudableSketchEntity?.id; if let source=extrudableSketchEntity { revolutionAxis=defaultRevolutionAxis(for:source) } }
        if isEditingCutExtrusion { cutExtrusionSourceID=cuttableSketchEntity?.id; cutExtrusionParameters.fromBaseEnd=activeSketchMatchesBase && document.sketchSupport == nil }
        if isEditingCutRevolution { cutRevolutionSourceID=cuttableSketchEntity?.id; if let source=cuttableSketchEntity { cutRevolutionAxis=defaultRevolutionAxis(for:source) } }
    }

    func editProfileStep(_ id:UUID) {
        guard let step=document.additionalFeatures?.first(where:{$0.id == id}),let sketch=document.sketch(containing:step.sourceEntityID) else { return }
        document.activateSketch(sketch.id)
        selectedNormalSketchID=sketch.id; selectedEntityID=step.sourceEntityID
        beginProfileSelection(step.isCut ? (step.extrusion != nil ? 2:3) : (step.extrusion != nil ? 0:1))
        selectNormalSketch(sketch.id,entityID:step.sourceEntityID)
        if let e=step.extrusion {
            if step.isCut { cutExtrusionDepth=e.depth; cutExtrusionParameters=e.parameters ?? ExtrusionParameters(reversed:true) }
            else { extrusionDepth=e.depth; extrusionParameters=e.parameters ?? ExtrusionParameters() }
        }
        if let r=step.revolution {
            if step.isCut { cutRevolutionAxis=r.axis; cutRevolutionParameters=r.parameters ?? RevolutionParameters() }
            else { revolutionAxis=r.axis; revolutionParameters=r.parameters ?? RevolutionParameters() }
        }
    }

    func setSketchVisible(_ id:UUID,_ visible:Bool) {
        recordDocumentEdit(); document.setSketchVisible(id,visible)
        if !visible && selectedNormalSketchID == id { selectedNormalSketchID=nil; selectedEntityID=nil }
    }
    func setBodyVisible(_ visible:Bool) {
        recordDocumentEdit(); document.setBodyVisible(visible)
        if !visible { selectedSolidFace=nil; selectedSolidFaceID=nil }
    }

    private func beginProfileSelection(_ kind:Int) {
        prepareFeatureSession()
        isEditingSketch=false; isChoosingPlane=false
        isEditingExtrusion=kind == 0; isEditingRevolution=kind == 1
        isEditingCutExtrusion=kind == 2; isEditingCutRevolution=kind == 3
        extrusionSourceID=nil; revolutionSourceID=nil; cutExtrusionSourceID=nil; cutRevolutionSourceID=nil
        managerTab = .property; commandTab = .features
        notice="请选择普通视图或特征树中的草图轮廓。"
    }

    func enterSketchEditing(selecting entityID: UUID? = nil) {
        guard document.sketchPlane != nil else { return }
        selectedPlane = document.sketchPlane
        isChoosingPlane = false
        isEditingSketch = true
        managerTab = .property
        commandTab = .sketch
        selectedEntityID = entityID
        selectedTreeItem = entityID.flatMap { sketchEntityTreeTitle($0) } ?? "草图"
        if let support = document.sketchSupport { camera.align(to:support) }
        else if let plane = document.sketchPlane { camera.align(to: plane) }
    }

    func selectReferencePlaneFromTree(_ plane: ReferencePlane) {
        if isChoosingPlane {
            select(plane)
            return
        }
        highlightedPlane = plane
        selectedTreeItem = plane.rawValue
        camera.align(to: plane)
    }

    private func recordDocumentEdit() {
        undoStack.append(document)
        redoStack.removeAll()
    }

    private func sketchSegments(for entity: SketchEntity) -> [(CGPoint, CGPoint)] {
        switch entity.tool {
        case .line:
            return [(entity.start, entity.end)]
        case .rectangle:
            let vertices = entity.rectangleVertices
            return vertices.indices.map { (vertices[$0], vertices[($0+1)%vertices.count]) }
        case .polygon:
            let vertices = entity.polygonVertices
            return vertices.indices.map { (vertices[$0], vertices[($0 + 1) % vertices.count]) }
        case .circle, .arc, .slot, .ellipse, .point, .text, .select:
            return []
        case .spline:
            let points=SketchSplineGeometry.sample(entity.splinePoints ?? [])
            return zip(points,points.dropFirst()).map { ($0.0,$0.1) }
        }
    }

    private func segmentIntersection(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint) -> (point: CGPoint, firstT: CGFloat)? {
        let rx = b.x - a.x, ry = b.y - a.y
        let sx = d.x - c.x, sy = d.y - c.y
        let denominator = rx * sy - ry * sx
        guard abs(denominator) > 1e-8 else { return nil }
        let qpx = c.x - a.x, qpy = c.y - a.y
        let t = (qpx * sy - qpy * sx) / denominator
        let u = (qpx * ry - qpy * rx) / denominator
        guard t >= 0, t <= 1, u >= 0, u <= 1 else { return nil }
        return (CGPoint(x: a.x + t * rx, y: a.y + t * ry), t)
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(document)
        document = previous
        pendingSketchBeforeCreation=nil
        if isEditingSketch { if document.sketchPlane != nil { enterSketchEditing() } else { cancelCurrentTool() } }
        selectedEntityID = nil; selectedNormalSketchID=nil; selectedSolidFace=nil; selectedSolidFaceID=nil
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(document)
        document = next
        pendingSketchBeforeCreation=nil
        if isEditingSketch { enterSketchEditing() }
        selectedEntityID = nil; selectedNormalSketchID=nil; selectedSolidFace=nil; selectedSolidFaceID=nil
    }

    func startExtrusion(editingExisting: Bool = false) {
        if !editingExisting && !isEditingSketch && selectedNormalSketchID == nil { beginProfileSelection(0); return }
        if editingExisting, let id=document.extrusion?.sourceEntityID, let sketch=document.sketch(containing:id) { document.activateSketch(sketch.id) }
        let source: SketchEntity
        if editingExisting {
            guard let feature = document.extrusion,
                  let existing = document.entities.first(where: { $0.id == feature.sourceEntityID }) else { return }
            source = existing
        } else {
            guard canExtrude, let selected = extrudableSketchEntity else { beginProfileSelection(0); return }
            source = selected
        }
        prepareFeatureSession()
        extrusionSourceID = source.id
        extrusionDepth = document.extrusion?.depth ?? 1.0
        extrusionParameters=document.extrusion?.parameters ?? ExtrusionParameters()
        var preview = document
        preview.setProfileFeature(extrusion:ExtrusionFeature(sourceEntityID: source.id, depth: extrusionDepth, parameters:extrusionParameters),isCut:false)
        do {
            guard try GeometryService.shared.buildExtrusion(document: preview) != nil else {
                throw GeometryServiceError.invalidProfile
            }
        } catch {
            notice = "无法创建拉伸：\(error.localizedDescription)"
            extrusionSourceID = nil
            return
        }
        isChoosingPlane = false
        isEditingSketch = false
        isEditingDimension = false
        isEditingExtrusion = true
        managerTab = .property
        commandTab = .features
    }

    func startRevolution(editingExisting: Bool = false) {
        if !editingExisting && !isEditingSketch && selectedNormalSketchID == nil { beginProfileSelection(1); return }
        if editingExisting, let id=document.revolution?.sourceEntityID, let sketch=document.sketch(containing:id) { document.activateSketch(sketch.id) }
        let source: SketchEntity
        if editingExisting {
            guard let feature = document.revolution,
                  let existing = document.entities.first(where: { $0.id == feature.sourceEntityID }) else { return }
            source = existing
            revolutionAxis = feature.axis
        } else {
            guard canRevolve, let selected = extrudableSketchEntity else { beginProfileSelection(1); return }
            source = selected
            revolutionAxis = defaultRevolutionAxis(for: source)
        }
        prepareFeatureSession()
        revolutionParameters=document.revolution?.parameters ?? RevolutionParameters()
        revolutionSourceID = source.id
        isChoosingPlane = false
        isEditingSketch = false
        isEditingDimension = false
        isEditingExtrusion = false
        isEditingRevolution = true
        managerTab = .property
        commandTab = .features
    }

    func finishRevolution() {
        guard isEditingRevolution, let revolutionSourceID else { return }
        let feature = RevolutionFeature(sourceEntityID: revolutionSourceID, axis: revolutionAxis, parameters:revolutionParameters)
        var candidate = document
        candidate.setProfileFeature(revolution:feature,isCut:false)
        do {
            guard try GeometryService.shared.buildExtrusion(document: candidate) != nil else {
                throw GeometryServiceError.invalidProfile
            }
        } catch {
            notice = "旋转凸台未应用：\(error.localizedDescription)"
            return
        }
        if document != candidate {
            undoStack.append(document)
            redoStack.removeAll()
            document = candidate
        }
        isEditingRevolution = false
        self.revolutionSourceID = nil
        selectedNormalSketchID=nil; selectedEntityID=nil
        managerTab = .featureTree
        commandTab = .features
        selectedTreeItem = "旋转凸台1"
    }

    func startCutExtrusion(editingExisting: Bool = false) {
        if !editingExisting && !isEditingSketch && selectedNormalSketchID == nil { beginProfileSelection(2); return }
        if editingExisting, let id=document.cutExtrusion?.sourceEntityID, let sketch=document.sketch(containing:id) { document.activateSketch(sketch.id) }
        guard document.extrusion != nil || document.revolution != nil else { notice="请先创建实体。"; return }
        let source: SketchEntity
        if editingExisting {
            guard let feature = document.cutExtrusion,
                  let existing = document.entities.first(where: { $0.id == feature.sourceEntityID }) else { return }
            source = existing
            cutExtrusionDepth = feature.depth
        } else {
            guard canCutExtrude, let selected = cuttableSketchEntity else { beginProfileSelection(2); return }
            source = selected
            cutExtrusionDepth = min(document.extrusion?.depth ?? 1.0, 1.0)
        }
        prepareFeatureSession()
        cutExtrusionParameters=document.cutExtrusion?.parameters ?? ExtrusionParameters(reversed:true,fromBaseEnd:activeSketchMatchesBase && document.sketchSupport == nil)
        if document.cutExtrusion == nil && document.sketchSupport != nil { cutExtrusionParameters.reversed=true }
        cutExtrusionSourceID = source.id
        isEditingExtrusion = false
        isEditingRevolution = false
        isEditingCutRevolution = false
        isChoosingPlane = false
        isEditingSketch = false
        isEditingDimension = false
        isEditingCutExtrusion = true
        managerTab = .property
        commandTab = .features
    }

    func startCutRevolution(editingExisting: Bool = false) {
        if !editingExisting && !isEditingSketch && selectedNormalSketchID == nil { beginProfileSelection(3); return }
        if editingExisting, let id=document.cutRevolution?.sourceEntityID, let sketch=document.sketch(containing:id) { document.activateSketch(sketch.id) }
        guard document.extrusion != nil || document.revolution != nil else { notice="请先创建实体。"; return }
        let source: SketchEntity
        if editingExisting {
            guard let feature = document.cutRevolution,
                  let existing = document.entities.first(where: { $0.id == feature.sourceEntityID }) else { return }
            source = existing
            cutRevolutionAxis = feature.axis
        } else {
            guard canCutRevolve, let selected = cuttableSketchEntity else { beginProfileSelection(3); return }
            source = selected
            cutRevolutionAxis = defaultRevolutionAxis(for: source)
        }
        prepareFeatureSession()
        cutRevolutionParameters=document.cutRevolution?.parameters ?? RevolutionParameters()
        cutRevolutionSourceID = source.id
        isEditingExtrusion = false
        isEditingRevolution = false
        isEditingCutExtrusion = false
        isChoosingPlane = false
        isEditingSketch = false
        isEditingDimension = false
        isEditingCutRevolution = true
        managerTab = .property
        commandTab = .features
    }

    func startLinearPattern(editingExisting: Bool = false) {
        guard document.extrusion != nil || document.revolution != nil else { notice="请先创建实体。"; return }
        prepareFeatureSession()
        patternParameters=document.linearPattern?.parameters ?? LinearPatternParameters()
        if editingExisting {
            guard let pattern = document.linearPattern else { return }
            patternInstanceCount = pattern.instanceCount
            patternSpacing = pattern.spacing
            patternAxis = pattern.axis
        } else {
            guard canLinearPattern else { return }
            patternInstanceCount = 3
            patternSpacing = max(1.0, document.extrusion?.depth ?? 1.0)
            patternAxis = .x
        }
        var preview = document
        preview.linearPattern = LinearPatternFeature(instanceCount: patternInstanceCount, spacing: patternSpacing, axis: patternAxis, parameters:patternParameters)
        do {
            guard try GeometryService.shared.buildExtrusion(document: preview) != nil else {
                throw GeometryServiceError.invalidProfile
            }
        } catch {
            notice = "无法创建线性阵列：\(error.localizedDescription)"
            return
        }
        isEditingExtrusion = false
        isEditingRevolution = false
        isEditingCutExtrusion = false
        isEditingCutRevolution = false
        isChoosingPlane = false
        isEditingSketch = false
        isEditingDimension = false
        isEditingLinearPattern = true
        managerTab = .property
        commandTab = .features
    }

    func finishExtrusion() {
        guard isEditingExtrusion, let extrusionSourceID else { return }
        let feature = ExtrusionFeature(sourceEntityID: extrusionSourceID, depth: extrusionDepth, parameters:extrusionParameters)
        var candidate = document
        candidate.setProfileFeature(extrusion:feature,isCut:false)
        do {
            guard try GeometryService.shared.buildExtrusion(document: candidate) != nil else {
                throw GeometryServiceError.invalidProfile
            }
        } catch {
            notice = "拉伸未应用：\(error.localizedDescription)"
            return
        }
        if document != candidate {
            undoStack.append(document)
            redoStack.removeAll()
            document = candidate
        }
        isEditingExtrusion = false
        self.extrusionSourceID = nil
        selectedNormalSketchID=nil; selectedEntityID=nil
        managerTab = .featureTree
        commandTab = .features
        selectedTreeItem = "凸台-拉伸1"
    }

    func finishCutExtrusion() {
        guard isEditingCutExtrusion, let cutExtrusionSourceID else { return }
        let feature = ExtrusionFeature(sourceEntityID: cutExtrusionSourceID, depth: cutExtrusionDepth, parameters:cutExtrusionParameters)
        var candidate = document
        candidate.setProfileFeature(extrusion:feature,isCut:true)
        do {
            guard try GeometryService.shared.buildExtrusion(document: candidate) != nil else {
                throw GeometryServiceError.invalidProfile
            }
        } catch {
            notice = "拉伸切除未应用：\(error.localizedDescription)"
            return
        }
        if document != candidate {
            undoStack.append(document)
            redoStack.removeAll()
            document = candidate
        }
        isEditingCutExtrusion = false
        self.cutExtrusionSourceID = nil
        selectedNormalSketchID=nil; selectedEntityID=nil
        managerTab = .featureTree
        commandTab = .features
        selectedTreeItem = "拉伸切除1"
    }

    func finishCutRevolution() {
        guard isEditingCutRevolution, let cutRevolutionSourceID else { return }
        let feature = CutRevolutionFeature(sourceEntityID: cutRevolutionSourceID, axis: cutRevolutionAxis, parameters:cutRevolutionParameters)
        var candidate = document
        candidate.setProfileFeature(revolution:RevolutionFeature(sourceEntityID:feature.sourceEntityID,axis:feature.axis,parameters:feature.parameters),isCut:true)
        do {
            guard try GeometryService.shared.buildExtrusion(document: candidate) != nil else {
                throw GeometryServiceError.invalidProfile
            }
        } catch {
            notice = "旋转切除未应用：\(error.localizedDescription)"
            return
        }
        if document != candidate {
            undoStack.append(document)
            redoStack.removeAll()
            document = candidate
        }
        isEditingCutRevolution = false
        self.cutRevolutionSourceID = nil
        selectedNormalSketchID=nil; selectedEntityID=nil
        managerTab = .featureTree
        commandTab = .features
        selectedTreeItem = "旋转切除1"
    }

    func finishLinearPattern() {
        guard isEditingLinearPattern else { return }
        guard canFinishLinearPattern else {
            notice = "阵列间距必须是大于 0 的有限数值，实例数量需在 2 到 50 之间。"
            return
        }
        let feature = LinearPatternFeature(instanceCount: patternInstanceCount, spacing: patternSpacing, axis: patternAxis, parameters:patternParameters)
        var candidate = document
        candidate.linearPattern = feature
        do {
            guard try GeometryService.shared.buildExtrusion(document: candidate) != nil else {
                throw GeometryServiceError.invalidProfile
            }
        } catch {
            notice = "线性阵列未应用：\(error.localizedDescription)"
            return
        }
        if document.linearPattern != feature {
            undoStack.append(document)
            redoStack.removeAll()
            document.linearPattern = feature
        }
        isEditingLinearPattern = false
        managerTab = .featureTree
        commandTab = .features
        selectedTreeItem = "线性阵列1"
    }

    func finishSketch() {
        pendingSketchBeforeCreation=nil
        sketchCornerMode=nil
        cornerFirstEntityID=nil
        isCreatingHole = false
        isEditingDimension = false
        isChoosingPlane = false
        isEditingSketch = false
        sketchTool = .select
        selectedNormalSketchID=nil; selectedEntityID=nil; selectedSolidFace=nil; selectedSolidFaceID=nil
        managerTab = .featureTree
        commandTab = .features
        camera.reset()
    }

    func newDocument() {
        isEditingHoleWizard=false; holeDraft=nil
        pendingSketchBeforeCreation=nil
        document = CADDocument()
        selectedNormalSketchID=nil; selectedSolidFace=nil; selectedSolidFaceID=nil
        documentURL = nil
        isCreatingHole = false
        undoStack.removeAll()
        redoStack.removeAll()
        selectedEntityID = nil
        isEditingExtrusion = false
        isEditingRevolution = false
        extrusionSourceID = nil
        revolutionSourceID = nil
        isEditingCutExtrusion = false
        cutExtrusionSourceID = nil
        isEditingCutRevolution = false
        cutRevolutionSourceID = nil
        isEditingLinearPattern = false
        patternInstanceCount = 3
        patternSpacing = 5.0
        patternAxis = .x
        finishSketch()
        notice = "已新建零件"
    }

    func saveDocument() {
        if let documentURL {
            writeDocument(to: documentURL)
        } else {
            saveDocumentAs()
        }
    }

    func saveDocumentAs() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = documentURL?.lastPathComponent ?? "\(document.name).opensolid.json"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        writeDocument(to: url)
    }

    private func writeDocument(to url: URL) {
        do {
            document.formatVersion = 4
            document.name = url.deletingPathExtension().deletingPathExtension().lastPathComponent
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(document).write(to: url, options: .atomic)
            documentURL = url
            notice = "已保存：\(url.lastPathComponent)"
        } catch { notice = "保存失败：\(error.localizedDescription)" }
    }

    func openDocument() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let loaded = try JSONDecoder().decode(CADDocument.self, from: Data(contentsOf: url))
            guard (1...4).contains(loaded.formatVersion) else { throw DocumentError.unsupportedVersion }
            for sketch in loaded.sketches {
            guard let solved = SketchRelationSolver.solve(original: sketch.entities,proposed: sketch.entities,links: sketch.links ?? [],drivingID: nil),
                  zip(solved,sketch.entities).allSatisfy({ hypot($0.start.x-$1.start.x,$0.start.y-$1.start.y) < 1e-8 && hypot($0.end.x-$1.end.x,$0.end.y-$1.end.y) < 1e-8 && ($0.tool != .arc || abs($0.arcSweep-$1.arcSweep) < 1e-8) }) else {
                throw GeometryServiceError.invalidProfile
            }
            }
            guard (loaded.cutExtrusion == nil && loaded.cutRevolution == nil) || loaded.extrusion != nil else {
                throw GeometryServiceError.invalidProfile
            }
            guard !(loaded.cutExtrusion != nil && loaded.cutRevolution != nil) else { throw GeometryServiceError.invalidProfile }
            guard loaded.linearPattern == nil || (loaded.extrusion != nil && loaded.cutExtrusion == nil && loaded.cutRevolution == nil) else {
                throw GeometryServiceError.invalidProfile
            }
            guard !(loaded.extrusion != nil && loaded.revolution != nil) else { throw GeometryServiceError.invalidProfile }
            if loaded.extrusion != nil || loaded.revolution != nil {
                guard try GeometryService.shared.buildExtrusion(document: loaded) != nil else {
                    throw GeometryServiceError.invalidProfile
                }
            }
            pendingSketchBeforeCreation=nil
            isEditingHoleWizard=false; holeDraft=nil
            document = loaded
            documentURL = url
            undoStack.removeAll()
            redoStack.removeAll()
            selectedEntityID = nil
            isCreatingHole = false
            isChoosingPlane = false
            isEditingSketch = false
            isEditingDimension = false
            isEditingExtrusion = false
            isEditingRevolution = false
            isEditingCutExtrusion = false
            isEditingCutRevolution = false
            isEditingLinearPattern = false
            extrusionSourceID = nil
            revolutionSourceID = nil
            cutExtrusionSourceID = nil
            cutRevolutionSourceID = nil
            selectedPlane = nil
            highlightedPlane = nil
            commandTab = .features
            managerTab = .featureTree
            selectedTreeItem = loaded.cutExtrusion != nil ? "拉伸切除1" : (loaded.cutRevolution != nil ? "旋转切除1" : (loaded.extrusion != nil ? "凸台-拉伸1" : (loaded.revolution != nil ? "旋转凸台1" : (loaded.entities.isEmpty ? "原点" : "草图"))))
            if loaded.hole != nil { selectedTreeItem="孔向导1" }
            if loaded.linearPattern != nil { selectedTreeItem = "线性阵列1" }
            camera.reset()
            notice = "已打开：\(url.lastPathComponent)"
        } catch { notice = "打开失败：\(error.localizedDescription)" }
    }

    private enum DocumentError: Error { case unsupportedVersion }

    private func segmentDistance(_ point: CGPoint, _ start: CGPoint, _ end: CGPoint) -> CGFloat {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return hypot(point.x - start.x, point.y - start.y) }
        let t = min(1, max(0, ((point.x - start.x) * dx + (point.y - start.y) * dy) / lengthSquared))
        let projection = CGPoint(x: start.x + t * dx, y: start.y + t * dy)
        return hypot(point.x - projection.x, point.y - projection.y)
    }

    func cancelCurrentTool() {
        isEditingHoleWizard=false; holeDraft=nil
        if let previous=pendingSketchBeforeCreation {
            document=previous
            if undoStack.count > pendingSketchUndoCount { undoStack.removeSubrange(pendingSketchUndoCount...) }
            redoStack.removeAll()
            pendingSketchBeforeCreation=nil
        }
        sketchCornerMode=nil
        cornerFirstEntityID=nil
        isCreatingHole = false
        isEditingDimension = false
        isChoosingPlane = false
        isEditingSketch = false
        isEditingExtrusion = false
        isEditingRevolution = false
        isEditingCutExtrusion = false
        isEditingCutRevolution = false
        isEditingLinearPattern = false
        extrusionSourceID = nil
        revolutionSourceID = nil
        cutExtrusionSourceID = nil
        cutRevolutionSourceID = nil
        selectedPlane = nil
        highlightedPlane = nil
        managerTab = .featureTree
        commandTab = .features
        camera.reset()
    }

    func setCommandTabVisible(_ tab: CommandTab, visible: Bool) {
        if visible {
            guard !visibleCommandTabs.contains(tab) else { return }
            visibleCommandTabs.append(tab)
            visibleCommandTabs.sort { CommandTab.allCases.firstIndex(of: $0)! < CommandTab.allCases.firstIndex(of: $1)! }
        } else {
            guard visibleCommandTabs.count > 1 else { return }
            visibleCommandTabs.removeAll { $0 == tab }
            if commandTab == tab { commandTab = visibleCommandTabs[0] }
        }
        UserDefaults.standard.set(visibleCommandTabs.map(\.rawValue), forKey: "openSolid.visibleCommandTabs")
    }
}

struct ContentView: View {
    @State private var model = WorkspaceModel()

    var body: some View {
        VStack(spacing: 0) {
            CommandRibbon(model: model)
            HStack(spacing: 0) {
                ManagerSidebar(model: model)
                SidebarResizeHandle(model: model)
                CADViewport(model: model)
                TaskPaneRail(model: model)
            }
            if model.isMotionStudy {
                MotionStudyPanel(model: model)
            }
            WorkspaceStatusBar(model: model)
        }
        .frame(minWidth: 900, minHeight: 600)
        .background(CADTheme.chrome)
        .preferredColorScheme(.light)
        .focusedSceneValue(\.openSolidMenuActions, CADMenuActions(
            newDocument: { model.newDocument() },
            openDocument: { model.openDocument() },
            saveDocument: { model.saveDocument() },
            saveDocumentAs: { model.saveDocumentAs() },
            undo: { model.undo() },
            redo: { model.redo() },
            deleteSelection: { model.deleteSelectedEntity() },
            startSketch: { model.startSketch() },
            startHoleWizard: { model.startHoleWizard() },
            finishSketch: { model.finishSketch() },
            extrude: { model.startExtrusion() },
            revolve: { model.startRevolution() },
            cutExtrude: { model.startCutExtrusion() },
            cutRevolve: { model.startCutRevolution() },
            linearPattern: { model.startLinearPattern() },
            zoomToFit: { model.camera.fit(mesh: model.extrusionMesh, in: CGSize(width: 960, height: 720)) },
            resetView: { model.camera.reset() },
            toggleMotionStudy: { model.isMotionStudy.toggle() },
            toggleOrigin: { model.showOrigin.toggle() },
            canUndo: model.canUndo,
            canRedo: model.canRedo,
            canDeleteSelection: model.selectedEntityID != nil,
            canStartSketch: !model.isChoosingPlane,
            canStartHoleWizard: model.canStartHoleWizard,
            canFinishSketch: model.isEditingSketch,
            canExtrude: !model.isChoosingPlane,
            canRevolve: !model.isChoosingPlane,
            canCutExtrude: !model.isChoosingPlane,
            canCutRevolve: !model.isChoosingPlane,
            canLinearPattern: model.canLinearPattern,
            isMotionStudyOpen: model.isMotionStudy
        ))
    }
}

private struct CommandRibbon: View {
    @Bindable var model: WorkspaceModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                HStack(spacing: 5) {
                    Image(systemName: "cube.transparent.fill")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(CADTheme.accent)
                    Text("openSolid")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                    Rectangle().fill(CADTheme.divider).frame(width: 1, height: 21).padding(.horizontal, 7)
                    ForEach([
                        ToolbarAction(symbol: "doc", title: "新建"),
                        ToolbarAction(symbol: "folder", title: "打开"),
                        ToolbarAction(symbol: "square.and.arrow.down", title: "保存"),
                        ToolbarAction(symbol: "arrow.uturn.backward", title: "撤销"),
                        ToolbarAction(symbol: "arrow.uturn.forward", title: "重做")
                    ]) { item in
                        Button {
                            switch item.title {
                            case "新建": model.newDocument()
                            case "打开": model.openDocument()
                            case "保存": model.saveDocument()
                            case "撤销": model.undo()
                            case "重做": model.redo()
                            default: break
                            }
                        } label: { Image(systemName: item.symbol).frame(width: 25, height: 25) }
                            .buttonStyle(ChromeIconButtonStyle())
                            .disabled((item.title == "撤销" && !model.canUndo) || (item.title == "重做" && !model.canRedo))
                            .help(item.title)
                    }
                }
                .padding(.leading, 12)
                Spacer(minLength: 8)
                Text(model.document.name)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
                Spacer(minLength: 8)
                HStack(spacing: 10) {
                    Image(systemName: "questionmark.circle")
                    Circle().fill(Color.pink).frame(width: 18, height: 18)
                        .overlay(Text("Z").font(.system(size: 9, weight: .bold)).foregroundStyle(.white))
                }
                .font(.system(size: 14))
                .foregroundStyle(.white.opacity(0.82))
                .padding(.trailing, 13)
            }
            .frame(height: 34)

            HStack(spacing: 0) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 0) {
                        switch model.commandTab {
                        case .features:
                            RibbonGroup(title: "基体特征") {
                            RibbonTool("拉伸凸台", icon: "square.3.layers.3d", prominent: true, disabled: model.isChoosingPlane, disabledReason: "先完成草图，并选择闭合的矩形、圆或多边形轮廓") {
                                model.startExtrusion()
                            }
                            RibbonTool("旋转凸台", icon: "arrow.triangle.2.circlepath", disabled: model.isChoosingPlane, disabledReason: "选择位于旋转轴一侧的闭合轮廓") {
                                model.startRevolution()
                            }
                                RibbonTool("扫描", icon: "point.topleft.down.to.point.bottomright.curvepath", disabled: true, disabledReason: "扫描特征尚未实现")
                                RibbonTool("边界凸台", icon:"square.dashed.inset.filled",disabled:true,disabledReason:"边界特征尚未实现")
                                RibbonTool("放样", icon: "square.stack.3d.up", disabled: true, disabledReason: "放样特征尚未实现")
                            }
                            RibbonGroup(title: "切除特征") {
                                RibbonTool("孔向导", icon: "circle.dashed.inset.filled", disabled: !model.canStartHoleWizard, disabledReason: "先创建一个拉伸实体") {
                                    model.startHoleWizard()
                                }
                                RibbonTool("拉伸切除", icon: "square.dashed", disabled: model.isChoosingPlane, disabledReason: "先创建实体，再选择与实体相交的闭合切除轮廓") {
                                    model.startCutExtrusion()
                                }
                                RibbonTool("旋转切除", icon: "rotate.3d", disabled: model.isChoosingPlane, disabledReason: "先创建实体，再选择位于旋转轴一侧并与实体相交的闭合轮廓") {
                                    model.startCutRevolution()
                                }
                                RibbonTool("扫描切除",icon:"point.topleft.down.to.point.bottomright.curvepath",disabled:true,disabledReason:"扫描切除尚未实现")
                                RibbonTool("放样切除",icon:"square.stack.3d.up",disabled:true,disabledReason:"放样切除尚未实现")
                                RibbonTool("圆角", icon: "point.3.connected.trianglepath.dotted", disabled: true, disabledReason: "圆角特征尚未实现")
                                RibbonTool("倒角", icon: "cube.transparent", disabled: true, disabledReason: "倒角特征尚未实现")
                            }
                            RibbonGroup(title: "阵列特征") {
                                RibbonTool("线性阵列", icon: "square.grid.3x3", disabled: !model.canLinearPattern, disabledReason: "需要未切除的拉伸凸台；已有阵列可从特征树中编辑") {
                                    model.startLinearPattern()
                                }
                            }
                            RibbonGroup(title:"形状特征") {
                                RibbonTool("筋",icon:"square.split.diagonal.2x2",disabled:true,disabledReason:"筋特征尚未实现")
                                RibbonTool("拔模",icon:"trapezoid.and.line.vertical",disabled:true,disabledReason:"拔模特征尚未实现")
                                RibbonTool("抽壳",icon:"cube.transparent",disabled:true,disabledReason:"抽壳特征尚未实现")
                                RibbonTool("镜像",icon:"arrow.left.and.right.righttriangle.left.righttriangle.right",disabled:true,disabledReason:"实体镜像尚未实现")
                            }
                            RibbonGroup(title: "参考几何") {
                                RibbonTool("基准面", icon: "square.on.cube", disabled: true, disabledReason: "偏置基准面尚未实现")
                                RibbonTool("基准轴", icon: "line.3.horizontal", disabled: true, disabledReason: "基准轴尚未实现")
                                RibbonTool("坐标系", icon: "scope", disabled: true, disabledReason: "参考坐标系尚未实现")
                            }
                            RibbonGroup(title: "草图") {
                                RibbonTool("创建草图", icon: "pencil.and.outline", prominent: true, disabled: model.isChoosingPlane || model.isEditingSketch) { model.startSketch() }
                            }
                            RibbonGroup(title: "模式") {
                                RibbonTool(model.isMotionStudy ? "关闭运动研究" : "运动研究", icon: "timeline.selection") {
                                    model.isMotionStudy.toggle()
                                }
                            }
                        case .sketch:
                            RibbonGroup(title: "草图") {
                                if model.isEditingSketch {
                                    RibbonTool("完成草图", icon: "checkmark", prominent: true) { model.finishSketch() }
                                } else {
                                    RibbonTool("新建草图", icon: "pencil.and.outline", prominent: true, disabled: model.isChoosingPlane) { model.startSketch() }
                                    if model.document.sketchPlane != nil {
                                        RibbonTool("编辑草图", icon: "pencil") { model.enterSketchEditing() }
                                    }
                                }
                                ForEach([SketchTool.line, .rectangle, .circle, .arc, .slot, .ellipse, .polygon, .point, .spline, .text]) { tool in
                                    HStack(spacing: 0) {
                                        RibbonTool(tool.rawValue, icon: tool.symbol, prominent: tool == model.sketchTool, disabled: !model.isEditingSketch) {
                                            model.sketchTool = tool
                                        }
                                        if SketchToolFlyout.supports(tool) {
                                            SketchToolFlyout(model:model,tool:tool)
                                        }
                                    }
                                    .background(model.sketchTool == tool ? CADTheme.chromeSelected : .clear, in: RoundedRectangle(cornerRadius: 3))
                                }
                                RibbonTool("选择", icon: "arrow.up.left", prominent: model.sketchTool == .select, disabled: !model.isEditingSketch) {
                                    model.sketchTool = .select
                                }
                                .background(model.sketchTool == .select ? CADTheme.chromeSelected : .clear, in: RoundedRectangle(cornerRadius: 3))
                            }
                            RibbonGroup(title: "关系") {
                                RibbonTool("智能尺寸", icon: "ruler", disabled: !model.canEditDimension) {
                                    model.startDimensionEdit()
                                }
                                RibbonTool("添加关系", icon: "link", disabled: true)
                            }
                            RibbonGroup(title: "修改") {
                                RibbonTool("圆角", icon: "point.3.connected.trianglepath.dotted", prominent: model.sketchCornerMode == "圆角", disabled: !model.isEditingSketch) {
                                    model.cornerFirstEntityID=nil; model.sketchCornerMode="圆角"; model.sketchTool = .select; model.notice="单击实线拐点或依次选择两条邻边创建圆角（尺寸 \(model.sketchCornerSize)）。"
                                }
                                RibbonTool("倒角", icon: "cube.transparent", prominent: model.sketchCornerMode == "倒角", disabled: !model.isEditingSketch) {
                                    model.cornerFirstEntityID=nil; model.sketchCornerMode="倒角"; model.sketchTool = .select; model.notice="单击实线拐点或依次选择两条邻边创建等距倒角（尺寸 \(model.sketchCornerSize)）。"
                                }
                                RibbonTool("修剪", icon: "scissors", disabled: !model.canTrimSelectedSketchEntity, disabledReason: "选择一条与其他直线或矩形边相交的直线") {
                                    model.trimSelectedSketchEntity()
                                }
                                RibbonTool("偏移", icon: "arrow.up.left.and.arrow.down.right", disabled: !model.hasSelectedSketchEntity, disabledReason: "在编辑草图时选择一个实体") {
                                    model.offsetSelectedSketchEntity()
                                }
                                RibbonTool("左右镜像", icon: "arrow.left.and.right", disabled: !model.hasSelectedSketchEntity, disabledReason: "在编辑草图时选择一个实体") {
                                    model.mirrorSelectedSketchEntity()
                                }
                                RibbonTool("上下镜像", icon: "arrow.up.and.down", disabled: !model.hasSelectedSketchEntity, disabledReason: "在编辑草图时选择一个实体") {
                                    model.mirrorSelectedSketchEntity(horizontal: true)
                                }
                                RibbonTool("线性阵列", icon: "square.grid.3x3", disabled: !model.hasSelectedSketchEntity, disabledReason: "在编辑草图时选择一个实体") {
                                    model.patternSelectedSketchEntity()
                                }
                            }
                        case .evaluate:
                            RibbonGroup(title: "测量") {
                                RibbonTool("测量", icon: "ruler", disabled: !model.canMeasureSelection, disabledReason: "选择草图实体或创建拉伸实体") {
                                    model.measureSelection()
                                }
                                RibbonTool("质量属性", icon: "scalemass", disabled: !model.canShowMassProperties, disabledReason: "先创建实体") {
                                    model.showMassProperties()
                                }
                                RibbonTool("剖面属性", icon: "square.split.2x2", disabled: true)
                            }
                            RibbonGroup(title: "检查") {
                                RibbonTool("几何分析", icon: "view.3d", disabled: true)
                                RibbonTool("拔模分析", icon: "triangle", disabled: true)
                            }
                        default:
                            RibbonGroup(title: model.commandTab.rawValue) {
                                RibbonTool("此工作区尚未实现", icon: "info.circle", disabled: true)
                            }
                        }
                    }
                    .padding(.horizontal, 5)
                }
            }
            .frame(height: 53)

            HStack(spacing: 0) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) {
                        ForEach(model.visibleCommandTabs) { tab in
                            Button {
                                if model.isChoosingPlane { model.cancelCurrentTool() }
                                model.commandTab = tab
                            } label: {
                                Text(tab.rawValue)
                                    .font(.system(size: 10.5, weight: model.commandTab == tab ? .semibold : .regular))
                                    .foregroundStyle(model.commandTab == tab ? .white : .white.opacity(0.76))
                                    .padding(.horizontal, 9)
                                    .frame(height: 24)
                                    .background(model.commandTab == tab ? CADTheme.chromeSelected : .clear)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                Menu {
                    ForEach(CommandTab.allCases) { tab in
                        Toggle(tab.rawValue, isOn: Binding(
                            get: { model.visibleCommandTabs.contains(tab) },
                            set: { model.setCommandTabVisible(tab, visible: $0) }
                        ))
                        .disabled(model.visibleCommandTabs.count == 1 && model.visibleCommandTabs.contains(tab))
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.86))
                        .frame(width: 34, height: 24)
                }
                .menuStyle(.borderlessButton)
                .help("自定义命令标签")
            }
            .background(CADTheme.chromeRaised)
            .frame(height: 24)
        }
        .foregroundStyle(.white)
        .background(CADTheme.chrome)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.black.opacity(0.35)).frame(height: 1) }
    }
}

private struct RibbonGroup<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 2) {
            HStack(alignment: .top, spacing: 3) { content }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Text(title)
                .font(.system(size: 9))
                .foregroundStyle(.white.opacity(0.68))
                .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 7)
        .padding(.top, 5)
        .padding(.bottom, 3)
        .frame(height: 53)
        .overlay(alignment: .trailing) { Rectangle().fill(CADTheme.divider).frame(width: 1).padding(.vertical, 3) }
    }
}

private struct RibbonTool: View {
    let title: String
    let icon: String
    var prominent = false
    var disabled = false
    var disabledReason: String?
    var action: () -> Void = {}

    init(_ title: String, icon: String, prominent: Bool = false, disabled: Bool = false, disabledReason: String? = nil, action: @escaping () -> Void = {}) {
        self.title = title
        self.icon = icon
        self.prominent = prominent
        self.disabled = disabled
        self.disabledReason = disabledReason
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: prominent ? 20 : 16, weight: .regular))
                    .frame(height: 23)
                Text(title)
                    .font(.system(size: 9))
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundStyle(disabled ? .white.opacity(0.30) : .white.opacity(0.91))
            .frame(minWidth: prominent ? 54 : 43, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(disabledReason ?? (disabled ? "此命令当前不可用" : title))
    }
}

private struct SketchToolFlyout: View {
    @Bindable var model: WorkspaceModel
    let tool: SketchTool

    static func supports(_ tool: SketchTool) -> Bool {
        [.line,.rectangle,.circle,.arc,.slot,.polygon].contains(tool)
    }

    private func methodRow(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action:action) {
            HStack {
                Text(title)
                Spacer()
                if selected { Image(systemName:"checkmark") }
            }
        }
    }

    @ViewBuilder private var menuItems: some View {
        switch tool {
        case .line:
            ForEach(SketchLineMethod.allCases) { method in
                methodRow(method.rawValue,selected:model.sketchLineMethod == method) {
                    model.sketchLineMethod=method; model.sketchTool = .line
                    if method == .centerline { model.sketchForConstruction=true }
                }
            }
        case .rectangle:
            ForEach(SketchRectangleMethod.allCases) { method in
                methodRow(method.rawValue,selected:model.sketchRectangleMethod == method) {
                    model.sketchRectangleMethod=method; model.sketchTool = .rectangle
                }
            }
        case .circle:
            ForEach(SketchCircleMethod.allCases) { method in
                methodRow(method.rawValue,selected:model.sketchCircleMethod == method) {
                    model.sketchCircleMethod=method; model.sketchTool = .circle
                }
            }
        case .arc:
            ForEach(SketchArcMethod.allCases) { method in
                methodRow(method.rawValue,selected:model.sketchArcMethod == method) {
                    model.sketchArcMethod=method; model.sketchTool = .arc
                }
            }
        case .slot:
            ForEach(SketchSlotMethod.allCases) { method in
                methodRow(method.rawValue,selected:model.sketchSlotMethod == method) {
                    model.sketchSlotMethod=method; model.sketchTool = .slot
                }
            }
        case .polygon:
            ForEach(SketchPolygonCircleMode.allCases) { method in
                methodRow(method.rawValue,selected:model.sketchPolygonCircleMode == method) {
                    model.sketchPolygonCircleMode=method; model.sketchTool = .polygon
                }
            }
        case .select, .ellipse, .point, .spline, .text:
            EmptyView()
        }
    }

    var body: some View {
        Menu { menuItems } label: {
            Image(systemName:"chevron.down")
                .font(.system(size:6,weight:.bold))
                .foregroundStyle(.white.opacity(0.78))
                .frame(width:11,height:19)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .buttonStyle(.plain)
        .disabled(!model.isEditingSketch)
        .help("选择\(tool.rawValue)画法")
    }
}

private struct ManagerSidebar: View {
    @Bindable var model: WorkspaceModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(ManagerTab.allCases) { tab in
                    Button {
                        model.managerTab = tab
                    } label: {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 15))
                            .foregroundStyle(model.managerTab == tab ? CADTheme.accent : .white.opacity(0.78))
                            .frame(maxWidth: .infinity)
                            .frame(height: 32)
                            .background(model.managerTab == tab ? CADTheme.chromeSelected.opacity(0.7) : .clear)
                    }
                    .buttonStyle(.plain)
                    .help(tab.rawValue)
                }
                Button {} label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.7))
                        .frame(width: 20)
                }.buttonStyle(.plain)
            }
            .background(CADTheme.chrome)

            if model.managerTab == .featureTree {
                FeatureTree(model: model)
            } else if model.managerTab == .property && (model.isChoosingPlane || model.isEditingSketch || model.isEditingExtrusion || model.isEditingRevolution || model.isEditingCutExtrusion || model.isEditingCutRevolution || model.isEditingLinearPattern || model.isEditingDimension) {
                PropertyManager(model: model)
            } else {
                ManagerPlaceholder(tab: model.managerTab)
            }
        }
        .frame(width: model.sidebarWidth, alignment: .topLeading)
        .clipped()
        .background(Color(red: 0.97, green: 0.975, blue: 0.985))
        .overlay(alignment: .trailing) { Rectangle().fill(Color.black.opacity(0.28)).frame(width: 1) }
    }
}

private struct SidebarResizeHandle: View {
    @Bindable var model: WorkspaceModel
    @State private var initialWidth: CGFloat?

    var body: some View {
        Rectangle()
            .fill(Color.black.opacity(0.14))
            .frame(width: 4)
            .overlay(Rectangle().fill(.white.opacity(0.35)).frame(width: 1))
            .contentShape(Rectangle().inset(by: -3))
            .gesture(
                // The handle moves while resizing; local coordinates feed that movement
                // back into the next drag sample. Window-independent coordinates stay stable.
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged { value in
                        if initialWidth == nil { initialWidth = model.sidebarWidth }
                        var transaction = Transaction()
                        transaction.disablesAnimations = true
                        withTransaction(transaction) {
                            model.sidebarWidth = min(420, max(180, (initialWidth ?? model.sidebarWidth) + value.translation.width))
                        }
                    }
                    .onEnded { _ in initialWidth = nil }
            )
            .help("拖动以调整管理器宽度")
    }
}

private struct FeatureTree: View {
    @Bindable var model: WorkspaceModel
    @State private var filter = ""

    private let treeRows: [TreeRow] = [
        TreeRow(title: "历史记录", symbol: "clock.arrow.circlepath"),
        TreeRow(title: "传感器", symbol: "sensor"),
        TreeRow(title: "注释", symbol: "text.bubble"),
        TreeRow(title: "材质 <未指定>", symbol: "circle.lefthalf.filled"),
        TreeRow(title: "前视基准面", symbol: "rectangle.portrait"),
        TreeRow(title: "上视基准面", symbol: "rectangle.portrait"),
        TreeRow(title: "右视基准面", symbol: "rectangle.portrait"),
        TreeRow(title: "原点", symbol: "point.topleft.down.to.point.bottomright.curvepath")
    ]

    private var visibleRows: [TreeRow] {
        var rows = treeRows
        for sketch in model.document.storedSketches ?? [] {
            rows.append(TreeRow(title:"草图 · \(sketch.support != nil ? "实体平面" : sketch.plane.rawValue) (\(sketch.entities.count) 个实体) · \(sketch.id.uuidString.prefix(4))",symbol:"pencil.and.outline",sketchID:sketch.id))
        }
        if model.document.sketchPlane != nil {
            rows.append(TreeRow(title: "草图 (\(model.document.entities.count) 个实体)", symbol: "pencil.and.outline", isSketchRoot: true))
            var ordinals: [String: Int] = [:]
            for entity in model.document.entities {
                let ordinal = (ordinals[entity.tool.rawValue] ?? 0) + 1
                ordinals[entity.tool.rawValue] = ordinal
                rows.append(TreeRow(
                    title: "草图实体 · \(entity.tool.rawValue)\(ordinal)",
                    symbol: entity.tool.symbol,
                    entityID: entity.id
                ))
            }
        }
        if model.document.extrusion != nil {
            rows.append(TreeRow(title: "凸台-拉伸1", symbol: "square.3.layers.3d"))
        }
        if model.document.revolution != nil {
            rows.append(TreeRow(title: "旋转凸台1", symbol: "arrow.triangle.2.circlepath"))
        }
        if model.document.cutExtrusion != nil {
            rows.append(TreeRow(title: "拉伸切除1", symbol: "square.dashed"))
        }
        if model.document.cutRevolution != nil {
            rows.append(TreeRow(title: "旋转切除1", symbol: "rotate.3d"))
        }
        if model.document.hole != nil { rows.append(TreeRow(title:"孔向导1",symbol:"circle.dashed.inset.filled")) }
        if model.document.linearPattern != nil {
            rows.append(TreeRow(title: "线性阵列1", symbol: "square.grid.3x3"))
        }
        for (index,step) in (model.document.additionalFeatures ?? []).enumerated() {
            rows.append(TreeRow(title:"追加\(step.isCut ? "切除" : "凸台")\(index+1) · \(step.extrusion != nil ? "拉伸" : "旋转")",symbol:step.isCut ? "square.dashed" : "square.3.layers.3d",featureStepID:step.id))
        }
        return rows.filter { filter.isEmpty || $0.title.localizedCaseInsensitiveContains(filter) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .font(.system(size: 13)).foregroundStyle(.secondary)
                TextField("筛选特征树", text: $filter)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11))
            }
            .padding(.horizontal, 7).frame(height: 27)
            .background(Color.white.opacity(0.62))
            .overlay(alignment: .bottom) { Rectangle().fill(Color.black.opacity(0.1)).frame(height: 1) }

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary)
                        Image(systemName: "shippingbox.fill").font(.system(size: 13)).foregroundStyle(Color.orange)
                        Text("零件1 (默认) <默认>_显示状态")
                            .font(.system(size: 10.5, weight: .medium)).lineLimit(1)
                    }
                    .padding(.horizontal, 7).frame(height: 25)
                    .background(model.selectedTreeItem == "零件1" ? CADTheme.accent.opacity(0.16) : .clear)
                    .contentShape(Rectangle())
                    .onTapGesture { model.selectedTreeItem = "零件1" }

                    ForEach(visibleRows) { row in
                        Button {
                            model.selectedTreeItem = row.title
                            if let plane = ReferencePlane(rawValue: row.title) { model.selectReferencePlaneFromTree(plane) }
                            if let stepID=row.featureStepID { model.editProfileStep(stepID) }
                            if let sketchID=row.sketchID { model.activateSketch(sketchID) }
                            if row.isSketchRoot, let id=model.document.sketches.last?.id { model.selectNormalSketch(id) }
                            if let entityID = row.entityID, let sketch=model.document.sketch(containing:entityID) { model.selectNormalSketch(sketch.id,entityID:entityID) }
                            if row.title == "凸台-拉伸1" { model.startExtrusion(editingExisting: true) }
                            if row.title == "旋转凸台1" { model.startRevolution(editingExisting: true) }
                            if row.title == "拉伸切除1" { model.startCutExtrusion(editingExisting: true) }
                            if row.title == "旋转切除1" { model.startCutRevolution(editingExisting: true) }
                            if row.title == "孔向导1" { model.startHoleWizard(editingExisting:true) }
                            if row.title == "线性阵列1" { model.startLinearPattern(editingExisting: true) }
                        } label: {
                            HStack(spacing: 6) {
                                Color.clear.frame(width: row.entityID == nil ? 9 : 21, height: 1)
                                Image(systemName: row.symbol)
                                    .font(.system(size: 12))
                                    .foregroundStyle(row.title.contains("基准面") ? Color.gray : Color.secondary)
                                    .frame(width: 15)
                                Text(row.title)
                                    .font(.system(size: 11))
                                    .foregroundStyle(row.title == model.selectedTreeItem ? CADTheme.accent : CADTheme.treeText)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 7)
                            .frame(height: 23)
                            .background(row.title == model.selectedTreeItem ? CADTheme.accent.opacity(0.15) : .clear)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                Text("模型").foregroundStyle(CADTheme.treeText).background(Color.white.opacity(0.5))
                Text("运动算例 1").foregroundStyle(.secondary)
                Spacer()
            }
            .font(.system(size: 10))
            .padding(.leading, 8)
            .frame(height: 24)
            .background(Color(red: 0.91, green: 0.92, blue: 0.94))
            .overlay(alignment: .top) { Rectangle().fill(Color.black.opacity(0.12)).frame(height: 1) }
        }
    }
}

private struct FeatureSection<Content:View>: View {
    let title:String
    @ViewBuilder var content:Content
    @State private var expanded=true
    var body:some View {
        DisclosureGroup(isExpanded:$expanded) { content.padding(.top,6).padding(.bottom,8) } label: {
            Text(title).font(.system(size:11,weight:.semibold))
        }
        .padding(.horizontal,8).padding(.vertical,6)
        .overlay(alignment:.bottom) { Rectangle().fill(Color.black.opacity(0.12)).frame(height:1) }
    }
}

private struct FeatureNumberRow:View {
    let title:String
    @Binding var value:Double
    var step=0.1
    var body:some View {
        HStack(spacing:5) {
            Text(title).font(.system(size:10)).frame(maxWidth:.infinity,alignment:.leading)
            TextField(title,value:$value,format:.number.precision(.fractionLength(3)))
                .textFieldStyle(.roundedBorder).font(.system(size:11)).frame(minWidth:48,maxWidth:88)
            Stepper(title,value:$value,step:step).labelsHidden().fixedSize()
        }
    }
}

private struct ExtrusionFeaturePanel:View {
    @Bindable var model:WorkspaceModel
    var isCut=false
    private var parameters:Binding<ExtrusionParameters> { isCut ? $model.cutExtrusionParameters : $model.extrusionParameters }
    private var depth:Binding<Double> { isCut ? $model.cutExtrusionDepth : $model.extrusionDepth }
    private var source:Binding<UUID?> { isCut ? $model.cutExtrusionSourceID : $model.extrusionSourceID }
    var body:some View {
        VStack(alignment:.leading,spacing:0) {
            FeatureSection(title:"从") {
                VStack(alignment:.leading,spacing:7) {
                    if isCut && model.document.sketchSupport == nil {
                        Picker("起始位置",selection:parameters.fromBaseEnd) {
                            Text("草图平面").tag(false); Text("基体末端面").tag(true)
                        }.labelsHidden()
                    } else { Text(model.document.sketchSupport == nil ? "草图平面" : "实体支撑平面").font(.system(size:10)) }
                    FeatureNumberRow(title:"起始偏移",value:parameters.startOffset)
                }
            }
            FeatureSection(title:"方向 1") {
                VStack(alignment:.leading,spacing:7) {
                    Picker("终止条件",selection:parameters.endCondition) {
                        Text("给定深度").tag(FeatureEndCondition.blind)
                        if !isCut { Text("两侧对称").tag(FeatureEndCondition.midplane) }
                        if isCut { Text("完全贯穿").tag(FeatureEndCondition.throughAll) }
                    }.labelsHidden()
                    Toggle("反向",isOn:parameters.reversed).font(.system(size:10))
                    FeatureNumberRow(title:parameters.wrappedValue.endCondition == .midplane ? "总深度" : "深度",value:depth)
                        .disabled(parameters.wrappedValue.endCondition == .throughAll)
                    Text("尺寸与草图坐标使用相同单位。支持键盘直接输入。")
                        .font(.system(size:9)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }
            }
            FeatureSection(title:"方向 2") {
                VStack(alignment:.leading,spacing:7) {
                    Toggle("启用第二方向",isOn:parameters.secondDirection)
                        .disabled(parameters.wrappedValue.endCondition != .blind)
                    FeatureNumberRow(title:"反向深度",value:parameters.secondDepth)
                        .disabled(!parameters.wrappedValue.secondDirection)
                }.font(.system(size:10))
            }
            FeatureSection(title:"薄壁特征") {
                VStack(alignment:.leading,spacing:7) {
                    Toggle("启用薄壁",isOn:parameters.thinWall).font(.system(size:10))
                    Text("向轮廓内侧等距形成薄壁。")
                        .font(.system(size:9)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    FeatureNumberRow(title:"壁厚",value:parameters.wallThickness,step:0.01)
                        .disabled(!parameters.wrappedValue.thinWall)
                    if !isCut {
                        Toggle("封闭两端",isOn:parameters.capEnds).font(.system(size:10)).disabled(!parameters.wrappedValue.thinWall)
                        if parameters.wrappedValue.capEnds {
                            FeatureNumberRow(title:"端面厚度",value:parameters.capThickness,step:0.01).disabled(!parameters.wrappedValue.thinWall)
                        }
                    }
                }
            }
            FeatureSection(title:"所选轮廓") {
                Picker("轮廓",selection:source) {
                    Text("未选择").tag(Optional<UUID>.none)
                    ForEach(model.document.entities.filter { $0.isConstruction != true && $0.rectangleCorners == nil && [.rectangle,.circle,.polygon].contains($0.tool) && (!isCut || $0.id != model.document.extrusion?.sourceEntityID) }) { entity in
                        Text(model.sketchEntityTreeTitle(entity.id) ?? entity.tool.rawValue).tag(Optional(entity.id))
                    }
                }.labelsHidden().font(.system(size:10))
            }
        }
        .onChange(of:parameters.wrappedValue.endCondition) {
            if parameters.wrappedValue.endCondition != .blind { parameters.wrappedValue.secondDirection=false }
        }
    }
}

private struct RevolutionFeaturePanel:View {
    @Bindable var model:WorkspaceModel
    var isCut=false
    private var parameters:Binding<RevolutionParameters> { isCut ? $model.cutRevolutionParameters : $model.revolutionParameters }
    private var axis:Binding<RevolutionAxis> { isCut ? $model.cutRevolutionAxis : $model.revolutionAxis }
    private var source:Binding<UUID?> { isCut ? $model.cutRevolutionSourceID : $model.revolutionSourceID }
    var body:some View {
        VStack(alignment:.leading,spacing:0) {
            FeatureSection(title:"旋转轴") {
                Picker("旋转轴",selection:axis) {
                    ForEach(RevolutionAxis.allCases) { Text($0.rawValue).tag($0) }
                }.labelsHidden()
            }
            FeatureSection(title:"方向 1") {
                VStack(alignment:.leading,spacing:7) {
                    FeatureNumberRow(title:"角度（°）",value:parameters.angle,step:1)
                    Toggle("反向",isOn:parameters.reversed).font(.system(size:10))
                }
            }
            FeatureSection(title:"方向 2") {
                VStack(alignment:.leading,spacing:7) {
                    Toggle("启用第二方向",isOn:parameters.secondDirection).font(.system(size:10))
                    FeatureNumberRow(title:"反向角度（°）",value:parameters.secondAngle,step:1).disabled(!parameters.wrappedValue.secondDirection)
                    Text("两方向总角度不超过 360°；轮廓须位于轴的一侧。")
                        .font(.system(size:9)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }
            }
            FeatureSection(title:"所选轮廓") {
                Picker("轮廓",selection:source) {
                    Text("未选择").tag(Optional<UUID>.none)
                    ForEach(model.document.entities.filter { $0.isConstruction != true && $0.rectangleCorners == nil && [.rectangle,.circle,.polygon].contains($0.tool) && (!isCut || $0.id != model.document.extrusion?.sourceEntityID) }) { entity in
                        Text(model.sketchEntityTreeTitle(entity.id) ?? entity.tool.rawValue).tag(Optional(entity.id))
                    }
                }.labelsHidden()
            }
        }
    }
}

private struct HoleWizardPanel:View {
    @Bindable var model:WorkspaceModel
    private var hole:Binding<HoleFeature> {
        Binding(get:{ model.holeDraft ?? HoleFeature(support:.reference(.front),positions:[]) },set:{ model.holeDraft=$0 })
    }
    var body:some View {
        VStack(alignment:.leading,spacing:0) {
            Picker("孔向导",selection:$model.holePositionsTab) { Text("类型").tag(false); Text("位置").tag(true) }
                .pickerStyle(.segmented).labelsHidden().padding(8)
            if !model.holePositionsTab {
                FeatureSection(title:"孔类型") {
                    Picker("类型",selection:hole.type) { ForEach(HoleType.allCases) { Text($0.rawValue).tag($0) } }.labelsHidden()
                }
                FeatureSection(title:"孔规格") {
                    VStack(alignment:.leading,spacing:7) {
                        Text("自定义尺寸").font(.system(size:10,weight:.medium))
                        FeatureNumberRow(title:"孔径",value:hole.diameter,step:0.01)
                        if hole.wrappedValue.type != .simple {
                            FeatureNumberRow(title:"沉头直径",value:hole.headDiameter,step:0.01)
                            if hole.wrappedValue.type == .counterbore { FeatureNumberRow(title:"沉头深度",value:hole.headDepth,step:0.01) }
                            else { FeatureNumberRow(title:"锥角（°）",value:hole.countersinkAngle,step:1) }
                        }
                    }
                }
                FeatureSection(title:"终止条件") {
                    VStack(alignment:.leading,spacing:7) {
                        Picker("终止条件",selection:hole.throughAll) { Text("给定深度").tag(false); Text("完全贯穿").tag(true) }.labelsHidden()
                        FeatureNumberRow(title:"孔深",value:hole.depth).disabled(hole.wrappedValue.throughAll)
                        Toggle("反向钻孔",isOn:hole.reversed).font(.system(size:10))
                    }
                }
            } else {
                FeatureSection(title:"孔位置") {
                    VStack(alignment:.leading,spacing:7) {
                        Text("在实体平面上单击放置孔；同一特征可包含多个孔。")
                            .font(.system(size:10)).fixedSize(horizontal:false,vertical:true)
                        ForEach(hole.wrappedValue.positions.indices,id:\.self) { index in
                            VStack(spacing:5) {
                                HStack { Text("位置 \(index+1)").font(.system(size:10,weight:.medium)); Spacer()
                                    Button { model.holeDraft?.positions.remove(at:index) } label: { Image(systemName:"trash") }.buttonStyle(.plain)
                                }
                                FeatureNumberRow(title:"X",value:Binding(get:{ model.holePositionValue(index,x:true) },set:{ model.setHolePosition(index,x:true,value:$0) }))
                                FeatureNumberRow(title:"Y",value:Binding(get:{ model.holePositionValue(index,x:false) },set:{ model.setHolePosition(index,x:false,value:$0) }))
                            }.padding(.vertical,4)
                        }
                        if !hole.wrappedValue.positions.isEmpty {
                            Button("清除所有位置") { model.holeDraft?.positions=[] }
                        }
                    }
                }
            }
            Text("预览通过后，绿色勾确认生成孔；红色叉取消。")
                .font(.system(size:9)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true).padding(8)
        }
    }
}

private struct HolePositionCanvas:View {
    @Bindable var model:WorkspaceModel
    @State private var hover:CGPoint?
    var body:some View {
        GeometryReader { proxy in
            ZStack {
                Canvas { context,size in
                    if model.holePositionsTab,let hover,
                       let mesh=try? GeometryService.shared.buildExtrusion(document:model.document),
                       let support=model.camera.face(at:hover,in:size,mesh:mesh) {
                        for triangle in mesh.triangles where model.camera.isCoplanar(triangle,with:support) {
                            let points=[triangle.a,triangle.b,triangle.c].map { model.camera.project(SIMD3(Float($0.x),Float($0.y),Float($0.z)),in:size) }
                            var path=Path(); path.move(to:points[0]); path.addLine(to:points[1]); path.addLine(to:points[2]); path.closeSubpath()
                            context.fill(path,with:.color(.orange.opacity(0.15)))
                        }
                    }
                    if let hole=model.holeDraft {
                        let transform=model.camera.sketchTransform(plane:.front,support:hole.support,in:size)
                        let scale=min(size.width,size.height)*0.39*model.camera.zoom
                        let center=CGPoint(x:size.width/2+model.camera.pan.x,y:size.height/2+model.camera.pan.y)
                        context.concatenate(transform)
                        for position in hole.positions {
                            let p=CGPoint(x:center.x+position.x*scale,y:center.y-position.y*scale)
                            let radius=hole.diameter/2*scale
                            context.stroke(Path(ellipseIn:CGRect(x:p.x-radius,y:p.y-radius,width:radius*2,height:radius*2)),with:.color(.orange),lineWidth:1.5)
                            var cross=Path(); cross.move(to:CGPoint(x:p.x-5,y:p.y)); cross.addLine(to:CGPoint(x:p.x+5,y:p.y)); cross.move(to:CGPoint(x:p.x,y:p.y-5)); cross.addLine(to:CGPoint(x:p.x,y:p.y+5))
                            context.stroke(cross,with:.color(.orange),lineWidth:1.5)
                        }
                    }
                }.allowsHitTesting(false)
                SketchInputSurface(onHover:{ hover=$0 },onPreview:{ _,_ in },resolvePoint:{ $0 },onScroll:{ event in
                    model.camera.zoom(by:exp(event.scrollingDeltaY*0.003))
                },onMagnify:{ model.camera.zoom(by:1+$0) },onOrbitBegan:{ point,size in
                    model.camera.beginOrbit(at:point,in:size,mesh:model.extrusionMesh)
                },onOrbitDragged:{ delta,shift in
                    if shift { model.camera.pan(by:delta) } else { model.camera.orbit(by:delta) }
                },onOrbitEnded:{ model.camera.endOrbit() }) { _,point,size,_ in
                    model.placeHole(at:point,in:size)
                }
            }
        }
    }
}

private struct SketchCircleMethodButton: View {
    let method: SketchCircleMethod
    let selected: Bool
    let action: () -> Void

    private var tint: Color { selected ? CADTheme.accent : Color.secondary }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                ZStack {
                    Circle().stroke(tint, lineWidth: 1.5).frame(width: 25, height: 25)
                    if method == .center {
                        Path { path in
                            path.move(to: CGPoint(x: 14, y: 14))
                            path.addLine(to: CGPoint(x: 27, y: 14))
                        }.stroke(tint, lineWidth: 1)
                        Circle().fill(tint).frame(width: 4, height: 4).offset(x: -5, y: -5)
                        Circle().fill(tint).frame(width: 4, height: 4).offset(x: 7.5, y: -5)
                    } else {
                        Path { path in
                            path.move(to: CGPoint(x: 14, y: 2))
                            path.addLine(to: CGPoint(x: 3, y: 22))
                            path.addLine(to: CGPoint(x: 25, y: 22))
                            path.closeSubpath()
                        }.stroke(tint, lineWidth: 0.9)
                        Circle().fill(tint).frame(width: 4, height: 4).offset(y: -12)
                        Circle().fill(tint).frame(width: 4, height: 4).offset(x: -11, y: 8)
                        Circle().fill(tint).frame(width: 4, height: 4).offset(x: 11, y: 8)
                    }
                }
                .frame(width: 30, height: 28)
                Text(method == .center ? "圆心圆" : "周边圆")
                    .font(.system(size: 9))
                    .lineLimit(1)
            }
            .frame(width: 66, height: 48)
            .foregroundStyle(tint)
            .background(selected ? CADTheme.accent.opacity(0.10) : Color.white.opacity(0.55))
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(selected ? CADTheme.accent : Color.gray.opacity(0.35), lineWidth: selected ? 1.2 : 0.7))
        }
        .buttonStyle(.plain)
        .help(method.rawValue)
    }
}

private struct SketchRectangleMethodButton: View {
    let method: SketchRectangleMethod
    let selected: Bool
    let action: () -> Void

    private var tint: Color { selected ? CADTheme.accent : Color.secondary }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                ZStack {
                    Path { path in
                        switch method {
                        case .corner:
                            path.move(to: CGPoint(x: 6,y: 5)); path.addLine(to: CGPoint(x: 31,y: 5)); path.addLine(to: CGPoint(x: 31,y: 23)); path.addLine(to: CGPoint(x: 6,y: 23)); path.closeSubpath()
                        case .center:
                            path.move(to: CGPoint(x: 6,y: 5)); path.addLine(to: CGPoint(x: 31,y: 5)); path.addLine(to: CGPoint(x: 31,y: 23)); path.addLine(to: CGPoint(x: 6,y: 23)); path.closeSubpath()
                            path.move(to: CGPoint(x: 18.5,y: 2)); path.addLine(to: CGPoint(x: 18.5,y: 26))
                            path.move(to: CGPoint(x: 3,y: 14)); path.addLine(to: CGPoint(x: 34,y: 14))
                        case .threePointCorner:
                            path.move(to: CGPoint(x: 7,y: 8)); path.addLine(to: CGPoint(x: 30,y: 3)); path.addLine(to: CGPoint(x: 34,y: 20)); path.addLine(to: CGPoint(x: 11,y: 25)); path.closeSubpath()
                        case .threePointCenter:
                            path.move(to: CGPoint(x: 7,y: 8)); path.addLine(to: CGPoint(x: 30,y: 3)); path.addLine(to: CGPoint(x: 34,y: 20)); path.addLine(to: CGPoint(x: 11,y: 25)); path.closeSubpath()
                            path.move(to: CGPoint(x: 20,y: 14)); path.addLine(to: CGPoint(x: 19,y: 2))
                            path.move(to: CGPoint(x: 9,y: 14)); path.addLine(to: CGPoint(x: 32,y: 9))
                        case .parallelogram:
                            path.move(to: CGPoint(x: 8,y: 5)); path.addLine(to: CGPoint(x: 28,y: 5)); path.addLine(to: CGPoint(x: 34,y: 23)); path.addLine(to: CGPoint(x: 14,y: 23)); path.closeSubpath()
                        }
                    }
                    .stroke(tint, style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round, dash: method == .center || method == .threePointCenter ? [3,2] : []))
                    if method == .center || method == .threePointCenter {
                        Circle().fill(tint).frame(width: 3.5,height: 3.5)
                    }
                }
                .frame(width: 39,height: 29)
                Text(method.rawValue).font(.system(size: 8.5)).lineLimit(1).minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity).frame(height: 47)
            .foregroundStyle(tint)
            .padding(.horizontal, 2)
            .background(selected ? CADTheme.accent.opacity(0.10) : Color.white.opacity(0.55))
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(selected ? CADTheme.accent : Color.gray.opacity(0.35), lineWidth: selected ? 1.2 : 0.7))
        }
        .buttonStyle(.plain)
        .help(method.rawValue)
    }
}

private struct PropertyManager: View {
    @Bindable var model: WorkspaceModel

    private var title:String {
        if model.isEditingHoleWizard { return "孔向导" }
        if model.isEditingExtrusion { return "拉伸凸台" }
        if model.isEditingRevolution { return "旋转凸台" }
        if model.isEditingCutExtrusion { return "拉伸切除" }
        if model.isEditingCutRevolution { return "旋转切除" }
        if model.isEditingLinearPattern { return "线性阵列" }
        if model.isEditingDimension { return "智能尺寸" }
        if model.isChoosingPlane { return "创建草图" }
        return model.sketchTool == .select ? (model.selectedSketchEntity.map { "\($0.tool.rawValue)属性" } ?? "编辑草图") : "\(model.sketchTool.rawValue)属性"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
            }
            .lineLimit(1)
            .padding(.horizontal, 9).frame(height: 34)
            .overlay(alignment: .bottom) { Rectangle().fill(Color.black.opacity(0.13)).frame(height: 1) }

            HStack(spacing: 14) {
                Button {
                    if model.isEditingHoleWizard { model.finishHoleWizard() }
                    else if model.isEditingExtrusion { model.finishExtrusion() }
                    else if model.isEditingRevolution { model.finishRevolution() }
                    else if model.isEditingCutExtrusion { model.finishCutExtrusion() }
                    else if model.isEditingCutRevolution { model.finishCutRevolution() }
                    else if model.isEditingLinearPattern { model.finishLinearPattern() }
                    else if model.isEditingDimension { model.finishDimensionEdit() }
                    else if model.sketchTool != .select { model.sketchTool = .select }
                    else { model.finishSketch() }
                } label: {
                    Image(systemName: "checkmark").foregroundStyle(.green)
                }.help("完成")
                    .keyboardShortcut(.defaultAction)
                    .disabled(!model.featureParametersValid || model.isChoosingPlane || (model.isEditingDimension && (!model.sketchDimensionValue.isFinite || model.sketchDimensionValue <= 0)) || (model.isEditingLinearPattern && !model.canFinishLinearPattern))
                Button {
                    if model.isEditingDimension { model.cancelDimensionEdit() }
                    else if model.isEditingSketch && model.sketchTool != .select { model.sketchTool = .select }
                    else { model.cancelCurrentTool() }
                } label: {
                    Image(systemName: "xmark").foregroundStyle(.red)
                }.keyboardShortcut(.cancelAction).help("取消")
                if model.isEditingFeatureCommand {
                    Button { model.showFeaturePreview.toggle() } label: {
                        Image(systemName:model.showFeaturePreview ? "eye" : "eye.slash").foregroundStyle(.secondary)
                    }.help("显示／隐藏特征预览")
                }
                Spacer()

            }
            .font(.system(size: 15, weight: .bold))
            .buttonStyle(.plain)
            .padding(8)
            .overlay(alignment: .bottom) { Rectangle().fill(Color.black.opacity(0.12)).frame(height: 1) }

            GeometryReader { geometry in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Image(systemName: "info.circle.fill").font(.system(size: 12))
                Text("消息").font(.system(size: 10, weight: .semibold))
                Spacer()
                Image(systemName: "chevron.up").font(.system(size: 9))
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8).frame(height: 25)

            if let error=model.featurePreviewError {
                Text(error).font(.system(size:10)).foregroundStyle(.red)
                    .fixedSize(horizontal:false,vertical:true).padding(8)
                    .frame(maxWidth:.infinity,alignment:.leading).background(Color.red.opacity(0.07))
            }
            if model.isChoosingPlane {
                Text("选择基准面或实体的平面。曲面暂不支持建草图。")
                    .font(.system(size: 11))
                    .foregroundStyle(Color(red: 0.25, green: 0.28, blue: 0.32))
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.yellow.opacity(0.50))
                    .padding(.horizontal, 7)
            } else if model.isEditingHoleWizard {
                HoleWizardPanel(model:model)
            } else if model.isEditingExtrusion {
                ExtrusionFeaturePanel(model:model)
            } else if model.isEditingRevolution {
                RevolutionFeaturePanel(model:model)
            } else if model.isEditingCutExtrusion {
                ExtrusionFeaturePanel(model:model,isCut:true)
            } else if model.isEditingCutRevolution {
                RevolutionFeaturePanel(model:model,isCut:true)
            } else if model.isEditingLinearPattern {
                VStack(alignment: .leading, spacing: 10) {
                    Label("线性阵列预览", systemImage: "square.grid.3x3")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(CADTheme.accent)
                    Picker("阵列方向", selection: $model.patternAxis) {
                        ForEach(LinearPatternAxis.allCases) { axis in Text(axis.rawValue).tag(axis) }
                    }
                    .pickerStyle(.menu).labelsHidden()
                    Stepper("实例数量：\(model.patternInstanceCount)", value: $model.patternInstanceCount, in: 2...50)
                        .font(.system(size: 10))
                    HStack {
                        Text("实例间距").font(.system(size: 10))
                        Spacer()
                        TextField("间距", value: $model.patternSpacing, format: .number.precision(.fractionLength(2)))
                            .textFieldStyle(.roundedBorder).frame(width: 90)
                    }
                    Toggle("反向阵列",isOn:$model.patternParameters.reversed).font(.system(size:10))
                    FeatureSection(title:"方向 2") {
                        VStack(alignment:.leading,spacing:7) {
                            Toggle("启用第二方向",isOn:$model.patternParameters.secondDirection).font(.system(size:10))
                            Picker("第二方向",selection:$model.patternParameters.secondAxis) {
                                ForEach(LinearPatternAxis.allCases) { Text($0.rawValue).tag($0) }
                            }.disabled(!model.patternParameters.secondDirection)
                            Stepper("实例数量：\(model.patternParameters.secondCount)",value:$model.patternParameters.secondCount,in:2...50).font(.system(size:10)).disabled(!model.patternParameters.secondDirection)
                            FeatureNumberRow(title:"第二间距",value:$model.patternParameters.secondSpacing).disabled(!model.patternParameters.secondDirection)
                            Toggle("第二方向反向",isOn:$model.patternParameters.secondReversed).font(.system(size:10)).disabled(!model.patternParameters.secondDirection)
                        }
                    }
                    Text("沿全局轴复制整个实体，两方向不同，实例总数最多 250。")
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                }
                .padding(9)
            } else if model.isEditingDimension {
                VStack(alignment: .leading, spacing: 10) {
                    Label("草图尺寸", systemImage: "ruler")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(CADTheme.accent)
                    if let entity = model.document.entities.first(where: { $0.id == model.selectedEntityID }) {
                        Text("实体：\(entity.tool.rawValue)")
                            .font(.system(size: 10)).foregroundStyle(.secondary)
                        if entity.tool == .rectangle || entity.tool == .polygon {
                            Picker("尺寸方向", selection: $model.sketchDimensionAxis) {
                                ForEach(SketchDimensionAxis.allCases) { axis in Text(axis.rawValue).tag(axis) }
                            }
                            .pickerStyle(.segmented)
                        }
                        HStack {
                            Text(entity.tool == .circle ? "半径" : (entity.tool == .line ? "长度" : "尺寸"))
                                .font(.system(size: 10))
                            Spacer()
                            TextField("尺寸", value: $model.sketchDimensionValue, format: .number.precision(.fractionLength(2)))
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 92)
                        }
                        Text("尺寸单位与草图坐标一致。")
                            .font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                }
                .padding(9)
            } else {
                VStack(alignment: .leading, spacing: 9) {
                    Label(model.isCreatingHole ? "孔向导已激活" : "草图已激活", systemImage: model.isCreatingHole ? "circle.dashed.inset.filled" : "pencil.and.outline")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(CADTheme.accent)
                    Text("当前平面：\(model.document.sketchSupport != nil ? "实体平面" : (model.document.sketchPlane?.rawValue ?? "未指定"))")
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                    Text(model.isCreatingHole ? "拖动以放置孔中心和孔半径；完成草图后使用拉伸切除。" :
                         (model.sketchCornerMode.map { "单击实线拐点或依次选择两条相交有限实线应用\($0)，尺寸可在下方调整。" } ?? model.selectedSketchEntity.map { entity in
                             (entity.relations ?? []).contains(.fixed)
                                ? "所选\(entity.tool.rawValue)已固定；删除固定关系后，可拖动实体或控制点。"
                                : "正在编辑所选\(entity.tool.rawValue)。拖动实体或控制点可变换几何，关系和尺寸会同步求解。"
                         } ?? (model.sketchTool == .arc ? "按圆弧类型依次单击指定点；使用叉取消未完成的绘制。" :
                              ((model.sketchTool == .rectangle && model.sketchRectangleMethod.requiresThreePoints) || (model.sketchTool == .circle && model.sketchCircleMethod == .perimeter) ? "依次单击指定三个点；使用叉取消未完成的绘制。" : "在视口中拖动鼠标绘制所选几何。"))))
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if model.sketchCornerMode != nil {
                        Stepper("尺寸：\(model.sketchCornerSize, specifier: "%.2f")", value: $model.sketchCornerSize, in: 0.01...5, step: 0.01)
                            .font(.system(size: 10))
                    }
                    Label("当前工具：\(model.sketchTool.rawValue)", systemImage: model.sketchTool.symbol)
                        .font(.system(size: 10, weight: .medium)).foregroundStyle(CADTheme.accent)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 42, maximum: 64), spacing: 6)], spacing: 6) {
                        ForEach([SketchTool.line, .rectangle, .circle, .arc, .slot, .ellipse, .polygon, .point, .spline, .text]) { tool in
                            Button { model.sketchTool = tool } label: {
                                Image(systemName: tool.symbol)
                                    .font(.system(size: 13))
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 22)
                            }
                            .buttonStyle(.bordered)
                            .tint(model.sketchTool == tool ? CADTheme.accent : .gray)
                            .help(tool.rawValue)
                            .accessibilityLabel(tool.rawValue)
                        }
                    }
                    if model.sketchTool == .line {
                        Text("直线类型").font(.system(size: 11, weight: .semibold))
                        Picker("直线类型", selection: $model.sketchLineMethod) {
                            ForEach(SketchLineMethod.allCases) { Text($0.rawValue).tag($0) }
                        }.pickerStyle(.menu).labelsHidden().font(.system(size: 10))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(model.sketchLineMethod == .midpoint ? "先指定中点，拖动指定一个端点，另一端对称生成。" : "拖动指定起点与终点。")
                            .font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                    if model.selectedSketchEntity == nil && model.sketchTool != .select {
                        Toggle("作为构造线", isOn: $model.sketchForConstruction).font(.system(size: 10))
                    }
                    if model.sketchTool == .line || model.selectedSketchEntity?.tool == .line {
                        Toggle("无限长度", isOn: Binding(
                            get: { model.selectedSketchEntity?.tool == .line ? model.selectedSketchEntity?.isInfinite == true : model.sketchInfiniteLength },
                            set: { model.setInfiniteLine($0) })).font(.system(size: 10))
                            .disabled(model.selectedSketchEntity?.isInfinite == true)
                        Button("新建直线") {
                            model.selectedEntityID = nil
                            model.sketchTool = .line
                        }.font(.system(size: 10))
                    }
                    if model.sketchTool == .circle {
                        Text("圆类型").font(.system(size: 11, weight: .semibold))
                        HStack(alignment: .top, spacing: 6) {
                            ForEach(SketchCircleMethod.allCases) { method in
                                SketchCircleMethodButton(method: method, selected: model.sketchCircleMethod == method) {
                                    model.sketchCircleMethod = method
                                }
                            }
                        }.labelsHidden().font(.system(size: 10))
                    }
                    if model.sketchTool == .ellipse {
                        Text("依次单击椭圆中心、主轴端点和次轴位置。")
                            .font(.system(size:10)).foregroundStyle(.secondary)
                    }
                    if model.sketchTool == .spline {
                        Text("单击添加曲线经过点；双击结束样条。")
                            .font(.system(size:10)).foregroundStyle(.secondary)
                    }
                    if model.sketchTool == .text || model.selectedSketchEntity?.tool == .text {
                        TextField("文本内容",text:Binding(
                            get:{ model.selectedSketchEntity?.tool == .text ? (model.selectedSketchEntity?.textContent ?? "") : model.sketchTextContent },
                            set:{ model.setSketchTextProperties(content:$0) }
                        )).textFieldStyle(.roundedBorder).font(.system(size:10))
                        HStack {
                            Text("文字高度").font(.system(size:10)); Spacer()
                            Stepper(value:Binding(
                                get:{ model.selectedSketchEntity?.tool == .text ? model.selectedSketchEntity?.textSize ?? 0.25 : model.sketchTextSize },
                                set:{ model.setSketchTextProperties(size:$0) }
                            ),in:0.05...10,step:0.05) {
                                Text(String(format:"%.2f",model.selectedSketchEntity?.textSize ?? model.sketchTextSize)).font(.system(size:10)).monospacedDigit()
                            }.fixedSize()
                        }
                    }
                    if model.sketchTool == .slot {
                        Picker("槽口类型",selection:$model.sketchSlotMethod) {
                            ForEach(SketchSlotMethod.allCases) { Text($0.rawValue).tag($0) }
                        }.pickerStyle(.menu).labelsHidden().font(.system(size:10))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(model.sketchSlotMethod == .straight ? "依次指定两端圆心，再指定槽宽。" :
                             model.sketchSlotMethod == .centerpoint ? "依次指定槽中心、总长方向和槽宽。" :
                             model.sketchSlotMethod == .threePointArc ? "依次指定圆弧槽起点、终点、弧上点和槽宽。" :
                             "依次指定圆心、圆弧起点、终点和槽宽。")
                            .font(.system(size:10)).foregroundStyle(.secondary)
                    }
                    if model.sketchTool == .arc {
                        Picker("圆弧类型", selection: $model.sketchArcMethod) {
                            ForEach(SketchArcMethod.allCases) { Text($0.rawValue).tag($0) }
                        }.pickerStyle(.menu).font(.system(size: 10))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(model.sketchArcMethod == .center ? "依次单击圆心、起点和终点。" : (model.sketchArcMethod == .tangent ? "先单击直线或圆弧端点，再指定新圆弧终点。" : "依次单击起点、终点和圆弧上的第三点。"))
                            .font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                    if model.sketchTool == .rectangle {
                        Text("矩形类型").font(.system(size: 11, weight: .semibold))
                        LazyVGrid(columns: [GridItem(.flexible(),spacing:5),GridItem(.flexible(),spacing:5)], spacing:5) {
                            ForEach(SketchRectangleMethod.allCases) { method in
                                SketchRectangleMethodButton(method: method,selected: model.sketchRectangleMethod == method) {
                                    model.sketchRectangleMethod=method
                                }
                            }
                        }
                    }
                    if model.sketchTool == .polygon || model.selectedSketchEntity?.tool == .polygon {
                        HStack {
                            Text("多边形边数").font(.system(size: 10))
                            Spacer()
                            Stepper(value: Binding(
                                get: { model.selectedSketchEntity?.tool == .polygon ? (model.selectedSketchEntity?.polygonSideCount ?? 6) : model.sketchPolygonSideCount },
                                set: { model.setPolygonOptions(sides: $0) }), in: 3...40) {
                                Text("\(model.selectedSketchEntity?.tool == .polygon ? (model.selectedSketchEntity?.polygonSideCount ?? 6) : model.sketchPolygonSideCount)").font(.system(size: 10)).monospacedDigit()
                            }
                            .fixedSize()
                        }
                    }
                    if let entity = model.selectedSketchEntity {
                        Divider()
                        Text("已有关系").font(.system(size: 11, weight: .semibold))
                        if entity.tangentAttachment != nil {
                            HStack {
                                Text("端点相切").font(.system(size: 10))
                                Spacer()
                                Button("删除") { model.removeTangentAttachment() }.font(.system(size: 10))
                            }
                        }

                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(entity.relations ?? []) { relation in
                                HStack {
                                    Text(relation.rawValue)
                                    Spacer()
                                    Button { model.setSketchRelation(relation, enabled: false) } label: {
                                        Image(systemName: "xmark")
                                    }.buttonStyle(.plain).help("删除关系")
                                }
                            }
                            if let size = entity.drivingSize {
                                HStack {
                                    Text("\(entity.tool == .circle ? "半径" : "长度") = \(size, specifier: "%.4f")")
                                    Spacer()
                                    Button { model.setDrivingSize(false) } label: { Image(systemName: "xmark") }
                                        .buttonStyle(.plain).help("删除驱动尺寸")
                                }
                            }
                            ForEach((model.document.sketchLinks ?? []).filter { $0.first.entityID == entity.id || $0.second.entityID == entity.id }) { link in
                                HStack {
                                    Text(link.kind.isPointRelation ? "\(link.kind.rawValue) · \(link.first.position.rawValue) ↔ \(link.second.position.rawValue)" : link.kind.rawValue)
                                    Spacer()
                                    Button { model.deleteSketchLink(link.id) } label: { Image(systemName: "xmark") }
                                        .buttonStyle(.plain).help("删除关系")
                                }
                            }
                        }
                        .font(.system(size: 10))
                        .frame(maxWidth: .infinity, minHeight: 56, alignment: .topLeading)
                        .padding(6).background(Color.white.opacity(0.6))
                        Label((entity.relations ?? []).contains(.fixed) ? "完全定义" : "欠定义", systemImage: "info.circle")
                            .font(.system(size: 10)).foregroundStyle(.secondary)
                        Divider()
                        Text("添加关系").font(.system(size: 11, weight: .semibold))
                        ForEach(SketchRelationKind.allCases) { relation in
                    if relation == .fixed || entity.tool == .line || ((entity.tool == .circle || entity.tool == .point) && relation != .fixed) {
                                Button(relation.rawValue) { model.setSketchRelation(relation, enabled: true) }
                                    .font(.system(size: 10)).buttonStyle(.plain)
                                    .disabled((entity.relations ?? []).contains(relation) || (relation != .fixed && (entity.relations ?? []).contains(.fixed)))
                            }
                        }
                        if entity.tool == .line || entity.tool == .circle || entity.tool == .point || entity.polygonCircleMode != nil {
                            Picker("本实体点", selection: $model.relationFirstPoint) {
                                Text(entity.tool == .line ? "起点" : (entity.tool == .point ? "点" : "圆心")).tag(SketchPointReference.Position.start)
                                if entity.tool == .line { Text("终点").tag(SketchPointReference.Position.end) }
                            }
                            Picker("关联实体", selection: $model.relationTargetID) {
                                Text("选择实体").tag(nil as UUID?)
                                ForEach(model.document.entities.filter { $0.id != entity.id && ($0.tool == .line || $0.tool == .circle || $0.tool == .point || $0.polygonCircleMode != nil) }) { target in
                                    Text("\(target.tool.rawValue) · \(model.document.entities.firstIndex(where: { $0.id == target.id }).map { $0+1 } ?? 0)").tag(Optional(target.id))
                                }
                            }
                            if let target = model.document.entities.first(where: { $0.id == model.relationTargetID }) {
                                Picker("关联点", selection: $model.relationSecondPoint) {
                                    Text(target.tool == .line ? "起点" : (target.tool == .point ? "点" : "圆心")).tag(SketchPointReference.Position.start)
                                    if target.tool == .line { Text("终点").tag(SketchPointReference.Position.end) }
                                }
                                ForEach(SketchLink.Kind.allCases.filter { SketchNonlinearSolver.supports($0,first: entity,second: target) }) { kind in
                                    Button(kind.rawValue) { model.addSketchLink(kind) }
                                        .buttonStyle(.plain).font(.system(size: 10))
                                }
                            }
                        }
                        Divider()
                        Text("选项").font(.system(size: 11, weight: .semibold))
                        Toggle("作为构造线", isOn: Binding(
                            get: { model.selectedSketchEntity?.isConstruction == true },
                            set: { model.setConstruction($0) }))
                            .font(.system(size: 10))
                        Divider()
                        Text("参数").font(.system(size: 11, weight: .semibold))
                        if (entity.tool == .line && entity.isInfinite != true) || entity.tool == .circle {
                            Button(entity.drivingSize == nil ? "设为驱动尺寸" : "已设为驱动尺寸") { model.setDrivingSize(true) }
                                .font(.system(size: 10)).disabled(entity.drivingSize != nil)
                        }
                        ForEach((entity.isInfinite == true ? [SketchParameter.startX, .startY, .angle] : (entity.tool == .polygon && entity.polygonCircleMode == nil ? [SketchParameter.startX, .startY, .endX, .endY] : SketchParameter.fields(for: entity)))) { parameter in
                            HStack(spacing: 6) {
                                Text(parameter.rawValue).frame(width: 62, alignment: .leading)
                                TextField(parameter.rawValue, value: Binding(
                                    get: { model.selectedSketchEntity.map { parameter.value(in: $0) } ?? 0 },
                                    set: { model.setSketchParameter(parameter, value: $0) }), format: .number.precision(.fractionLength(0...6)))
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: max(50, geometry.size.width - 100))
                                    .disabled((entity.relations ?? []).contains(.fixed) || (parameter == .angle && ((entity.relations ?? []).contains(.horizontal) || (entity.relations ?? []).contains(.vertical))))
                            }.font(.system(size: 10))
                        }
                    }
                    if model.sketchTool == .polygon || model.selectedSketchEntity?.tool == .polygon {
                        Picker("定义圆", selection: Binding(
                            get: { model.selectedSketchEntity?.polygonCircleMode ?? model.sketchPolygonCircleMode },
                            set: { model.setPolygonOptions(mode: $0) })) {
                            ForEach(SketchPolygonCircleMode.allCases) { Text($0.rawValue).tag($0) }
                        }.pickerStyle(.radioGroup).font(.system(size: 10))
                        Button("新建多边形") {
                            model.selectedEntityID = nil
                            model.sketchTool = .polygon
                        }.font(.system(size: 10))
                    }
                    Text("草图实体：\(model.document.entities.count)")
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                    Divider()
                    HStack {
                        Text("偏移距离").font(.system(size: 10))
                        Spacer()
                        Stepper(value: $model.sketchOffsetDistance, in: 0.05...2.0, step: 0.05) {
                            Text(String(format: "%.2f", model.sketchOffsetDistance)).font(.system(size: 10)).monospacedDigit()
                        }
                        .fixedSize()
                    }
                    HStack {
                        Text("阵列数量").font(.system(size: 10))
                        Spacer()
                        Stepper(value: $model.sketchPatternCount, in: 2...10) {
                            Text("\(model.sketchPatternCount)").font(.system(size: 10)).monospacedDigit()
                        }
                        .fixedSize()
                    }
                    HStack {
                        Text("阵列方向").font(.system(size: 10))
                        Spacer()
                        Picker("阵列方向", selection: $model.sketchPatternAlongY) {
                            Text("X").tag(false)
                            Text("Y").tag(true)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 70)
                    }
                    HStack {
                        Text("阵列间距").font(.system(size: 10))
                        Spacer()
                        Stepper(value: $model.sketchPatternSpacing, in: 0.05...5.0, step: 0.05) {
                            Text(String(format: "%.2f", model.sketchPatternSpacing)).font(.system(size: 10)).monospacedDigit()
                        }
                        .fixedSize()
                    }
                    if model.selectedEntityID != nil {
                        Button("删除所选实体") { model.deleteSelectedEntity() }
                            .font(.system(size: 10))
                            .disabled(model.selectedEntityID == nil)
                    }
                }
                .padding(9)
            }
                }
                // A vertical ScrollView otherwise adopts its children's ideal width.
                // Reserve space for the scroller and propose a finite width to every section.
                .frame(width: max(0, geometry.size.width - 14), alignment: .leading)
                .padding(.trailing, 14)
            }
            }

        }
        .foregroundStyle(CADTheme.treeText)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: model.selectedEntityID) {
            model.relationFirstPoint = .start
            model.relationTargetID = nil
            model.relationSecondPoint = .start
        }
        .onChange(of: model.relationTargetID) { model.relationSecondPoint = .start }
    }
}

private struct ManagerPlaceholder: View {
    let tab: ManagerTab
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(tab.rawValue).font(.system(size: 12, weight: .semibold))
            Text("此面板将在后续阶段完善。")
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MetalKit 绘制视口与参考几何；SwiftUI 在其上承载命中区域、标签和工具栏。
private struct CADViewport: View {
    @Bindable var model: WorkspaceModel

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .top) {
                MetalViewportSurface(
                    camera: model.camera,
                    choosingPlane: model.isChoosingPlane && model.visibleBodyMesh == nil,
                    sketchPlane: model.document.sketchSupport != nil ? nil : (model.isChoosingPlane ? model.highlightedPlane : (model.isEditingSketch ? model.selectedPlane : (model.shouldShowSketchInViewport ? model.document.sketchPlane : nil))),
                    showOrigin: model.showOrigin,
                    extrusionMesh: model.document.bodyVisible == false ? nil : model.extrusionMesh,
                    displayStyle: model.displayStyle
                )
                .allowsHitTesting(false)
                if model.isEditingHoleWizard {
                    HolePositionCanvas(model:model)
                } else if model.isChoosingPlane {
                    PlaneSelectionCanvas(model: model)
                } else if model.isEditingSketch {
                    SketchCanvas(model: model)
                } else {
                    NormalSelectionCanvas(model:model)
                }
                if !model.isChoosingPlane, !model.isEditingSketch, model.shouldShowSketchInViewport, let plane = model.highlightedPlane {
                    Text(plane.rawValue)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.blue)
                        .shadow(color: .white.opacity(0.9), radius: 1)
                        .position(model.camera.labelPosition(for: plane, in: geometry.size))
                }
                ViewportToolbar(model: model, viewportSize: geometry.size)
                    .frame(maxWidth: .infinity, alignment: .top)
                    .padding(.top, 8)
                VStack {
                    Spacer()
                    HStack(alignment: .bottom) {
                        AxisTriad()
                        Spacer()
                        Text(model.isEditingSketch ? "正视" : "* 等轴测")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Color.black.opacity(0.7))
                    }
                    .padding(.horizontal, 12).padding(.bottom, 9)
                }
                .allowsHitTesting(false)
                if model.isChoosingPlane {
                    VStack {
                        Spacer()
                        Text("选择基准面或实体平面以开始绘制草图")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(.regularMaterial, in: Capsule())
                            .padding(.bottom, 48)
                    }
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .onAppear { model.viewportSize=geometry.size }
            .onChange(of:geometry.size) { model.viewportSize=geometry.size }
            .clipped()
            .contentShape(Rectangle())
        }
        .overlay(alignment: .topLeading) {
            if model.isEditingSketch {
                HStack(spacing: 5) {
                    Image(systemName: "pencil.and.outline")
                    Text("正在编辑草图")
                }
                .font(.system(size: 10, weight: .medium))
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(Color.white.opacity(0.8), in: Capsule())
                .padding(.top, 42).padding(.leading, 12)
                .allowsHitTesting(false)
            }
        }
    }
}

private struct NormalSelectionCanvas: View {
    @Bindable var model:WorkspaceModel
    @State private var hover:CGPoint?

    func boundary(_ entity:SketchEntity)->[CGPoint] {
        switch entity.tool {
        case .line: [entity.start,entity.end]
        case .rectangle: entity.rectangleVertices + [entity.rectangleVertices[0]]
        case .polygon: entity.polygonVertices + [entity.polygonVertices[0]]
        case .circle:
            (0...96).map { i in let a=CGFloat(i)*2 * .pi/96,r=hypot(entity.end.x-entity.start.x,entity.end.y-entity.start.y); return CGPoint(x:entity.start.x+r*cos(a),y:entity.start.y+r*sin(a)) }
        case .arc: entity.arcPoints
        case .ellipse: SketchEllipseGeometry.boundary(entity) + [SketchEllipseGeometry.boundary(entity)[0]]
        case .slot: SketchSlotGeometry.boundary(entity) + [SketchSlotGeometry.boundary(entity)[0]]
        case .spline: SketchSplineGeometry.sample(entity.splinePoints ?? [])
        default: [entity.start]
        }
    }
    func screen(_ point:CGPoint,sketch:StoredSketch,size:CGSize)->CGPoint {
        let support=sketch.support ?? SketchSupport.reference(sketch.plane)
        let o=support.origin,u=support.u,v=support.v
        return model.camera.project(SIMD3(Float(o.x+Double(point.x)*u.x+Double(point.y)*v.x),Float(o.y+Double(point.x)*u.y+Double(point.y)*v.y),Float(o.z+Double(point.x)*u.z+Double(point.y)*v.z)),in:size)
    }
    func distance(_ point:CGPoint,_ a:CGPoint,_ b:CGPoint)->CGFloat {
        let x=b.x-a.x,y=b.y-a.y
        let t=max(0,min(1,((point.x-a.x)*x+(point.y-a.y)*y)/max(x*x+y*y,1e-12)))
        return hypot(point.x-a.x-t*x,point.y-a.y-t*y)
    }
    func sketchHit(_ point:CGPoint,size:CGSize)->(UUID,UUID)? {
        var nearest:(CGFloat,UUID,UUID)?
        for sketch in model.document.sketches where model.document.isSketchVisible(sketch.id) {
            for entity in sketch.entities {
                let points=boundary(entity).map { screen($0,sketch:sketch,size:size) }
                let d=points.count == 1 ? hypot(point.x-points[0].x,point.y-points[0].y) : zip(points,points.dropFirst()).map { distance(point,$0.0,$0.1) }.min() ?? .infinity
                if d<8 && (nearest == nil || d<nearest!.0) { nearest=(d,sketch.id,entity.id) }
            }
        }
        return nearest.map { ($0.1,$0.2) }
    }
    func solidHover(_ point:CGPoint,size:CGSize)->(points:[CGPoint],isPoint:Bool)? {
        guard model.document.bodyVisible != false,let mesh=model.extrusionMesh else { return nil }
        @MainActor func project(_ p:CADPoint3D)->CGPoint { model.camera.project(SIMD3(Float(p.x),Float(p.y),Float(p.z)),in:size) }
        for vertex in mesh.topologyVertices ?? [] {
            let p=project(vertex)
            if hypot(p.x-point.x,p.y-point.y)<5 { return ([p],true) }
        }
        var nearest:(CGFloat,Int)?
        for (index,edge) in mesh.edges.enumerated() {
            let d=distance(point,project(edge.0),project(edge.1))
            if d<7 && (nearest == nil || d<nearest!.0) { nearest=(d,index) }
        }
        guard let nearest else { return nil }
        let indices=mesh.edgeIDs.map { ids in ids.indices.filter { ids[$0] == ids[nearest.1] } } ?? [nearest.1]
        return (indices.flatMap { [project(mesh.edges[$0].0),project(mesh.edges[$0].1)] },false)
    }
    var body:some View {
        GeometryReader { proxy in
            ZStack {
                Canvas { context,size in
                    if model.document.bodyVisible != false,let faceID=model.selectedSolidFaceID {
                        for triangle in model.extrusionMesh?.triangles ?? [] where triangle.faceID == faceID {
                            let points=[triangle.a,triangle.b,triangle.c].map { model.camera.project(SIMD3(Float($0.x),Float($0.y),Float($0.z)),in:size) }
                            var path=Path(); path.move(to:points[0]); path.addLines(Array(points.dropFirst())); path.closeSubpath()
                            context.fill(path,with:.color(.blue.opacity(0.25)))
                        }
                    }
                    let hit=hover.flatMap { sketchHit($0,size:size) }
                    for sketch in model.document.sketches where model.document.isSketchVisible(sketch.id) {
                        for entity in sketch.entities {
                            let points=boundary(entity).map { screen($0,sketch:sketch,size:size) }
                            let color:Color=hit?.1 == entity.id ? .orange : (model.selectedNormalSketchID == sketch.id ? .blue : Color(red:0.15,green:0.25,blue:0.38))
                            if points.count == 1 { context.fill(Path(ellipseIn:CGRect(x:points[0].x-3,y:points[0].y-3,width:6,height:6)),with:.color(color)) }
                            else { var path=Path(); path.addLines(points); context.stroke(path,with:.color(color),style:StrokeStyle(lineWidth:model.selectedNormalSketchID == sketch.id ? 2:1,dash:entity.isConstruction == true ? [5,4]:[])) }
                        }
                    }
                    if hit == nil,let hover,let edge=solidHover(hover,size:size) {
                        if edge.isPoint { let p=edge.points[0]; context.fill(Path(ellipseIn:CGRect(x:p.x-4,y:p.y-4,width:8,height:8)),with:.color(.orange)) }
                        else { var path=Path(); for i in stride(from:0,to:edge.points.count,by:2) { path.move(to:edge.points[i]); path.addLine(to:edge.points[i+1]) }; context.stroke(path,with:.color(.orange),lineWidth:2) }
                    }
                }.allowsHitTesting(false)
                SketchInputSurface(onHover:{ hover=$0 },onPreview:{ _,_ in },resolvePoint:{ $0 },onScroll:{ event in
                    if event.hasPreciseScrollingDeltas { model.camera.pan(by:CGPoint(x:event.scrollingDeltaX,y:event.scrollingDeltaY)) }
                    else { model.camera.zoom(by:exp(event.scrollingDeltaY*0.003)) }
                },onMagnify:{ model.camera.zoom(by:1+$0) },onOrbitBegan:{ point,size in model.camera.beginOrbit(at:point,in:size,mesh:model.document.bodyVisible == false ? nil : model.extrusionMesh) },onOrbitDragged:{ delta,shift in
                    if shift { model.camera.pan(by:delta) } else { model.camera.orbit(by:delta) }
                },onOrbitEnded:{ model.camera.endOrbit() }) { start,point,size,count in
                    guard hypot(point.x-start.x,point.y-start.y)<4 else { return }
                    if let hit=sketchHit(point,size:size) {
                        model.selectNormalSketch(hit.0,entityID:hit.1)
                        if count == 2 && !model.isEditingFeatureCommand { model.enterSketchEditing(selecting:hit.1) }
                    } else {
                        model.selectedNormalSketchID=nil; model.selectedEntityID=nil
                        model.selectedSolidFace=model.document.bodyVisible == false ? nil : model.camera.face(at:point,in:size,mesh:model.extrusionMesh)
                        model.selectedSolidFaceID=model.document.bodyVisible == false ? nil : model.camera.faceID(at:point,in:size,mesh:model.extrusionMesh)
                    }
                }
            }
        }
    }
}

private struct PlaneSelectionCanvas: View {
    @Bindable var model: WorkspaceModel
    @State private var hover: CGPoint?

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                if model.visibleBodyMesh == nil {
                    ForEach(ReferencePlane.allCases) { plane in
                        Text(plane.rawValue)
                            .font(.system(size:11,weight:.medium)).foregroundStyle(.blue)
                            .position(model.camera.labelPosition(for:plane,in:proxy.size))
                            .allowsHitTesting(false)
                    }
                }
                Canvas { context, size in
                    if let hover, let face=model.camera.face(at:hover,in:size,mesh:model.visibleBodyMesh) {
                        for triangle in model.visibleBodyMesh?.triangles ?? [] where model.camera.isCoplanar(triangle,with:face) {
                            var path=Path()
                            let points=[triangle.a,triangle.b,triangle.c].map { model.camera.project(SIMD3(Float($0.x),Float($0.y),Float($0.z)),in:size) }
                            path.move(to:points[0]); path.addLine(to:points[1]); path.addLine(to:points[2]); path.closeSubpath()
                            context.fill(path,with:.color(.orange.opacity(0.3)))
                        }
                    }
                }.allowsHitTesting(false)
                SketchInputSurface(onHover:{ hover=$0 },onPreview:{ _,_ in },resolvePoint:{ $0 },onScroll:{ event in
                    model.camera.zoom(by:exp(event.scrollingDeltaY*0.003))
                },onMagnify:{ model.camera.zoom(by:1+$0) },onOrbitBegan:{ point,size in
                    model.camera.beginOrbit(at:point,in:size,mesh:model.visibleBodyMesh)
                },onOrbitDragged:{ delta,shift in
                    if shift { model.camera.pan(by:delta) } else { model.camera.orbit(by:delta) }
                },onOrbitEnded:{ model.camera.endOrbit() }) { _,point,size,_ in
                    if let support=model.camera.face(at:point,in:size,mesh:model.visibleBodyMesh) {
                        model.select(.front,support:support)
                    } else if model.visibleBodyMesh == nil {
                        let planes=ReferencePlane.allCases.filter { plane in
                            let points=model.camera.corners(of:plane,in:size)
                            var path=Path(); path.move(to:points[0]); points.dropFirst().forEach { path.addLine(to:$0) }; path.closeSubpath()
                            return path.contains(point)
                        }
                        if let plane=planes.min(by:{ a,b in
                            let pa=model.camera.labelPosition(for:a,in:size),pb=model.camera.labelPosition(for:b,in:size)
                            return hypot(pa.x-point.x,pa.y-point.y)<hypot(pb.x-point.x,pb.y-point.y)
                        }) { model.select(plane) }
                    } else { model.notice="请选择实体平面；曲面不支持，基准面可从左侧选择。" }
                }
            }
        }
    }
}

private struct PlaneHitTarget: View {
    let points: [CGPoint]
    let size: CGSize
    let action: () -> Void

    private var path: Path {
        Path { p in
            guard let first = points.first else { return }
            p.move(to: first)
            for point in points.dropFirst() { p.addLine(to: point) }
            p.closeSubpath()
        }
    }

    var body: some View {
        Button(action: action) {
            path.fill(.clear)
                .frame(width: size.width, height: size.height)
            .contentShape(path)
        }
        .buttonStyle(.plain)
        .frame(width: size.width, height: size.height)
    }
}

private struct SketchCanvas: View {
    @Bindable var model: WorkspaceModel
    @State private var hoverPoint: CGPoint?
    @State private var constructionPoints: [CGPoint] = []
    @State private var tangentSource: SketchArcAttachment?
    @State private var previewStart: CGPoint?
    @State private var previewEnd: CGPoint?

    private var projectedEdges: [SketchEntity] {
        guard let mesh=model.extrusionMesh, let plane=model.document.sketchPlane else { return [] }
        func local(_ p: CADPoint3D) -> CGPoint {
            if let support=model.document.sketchSupport { return support.local(p) }
            switch plane { case .front: return CGPoint(x:p.x,y:p.z)
            case .top: return CGPoint(x:p.x,y:p.y)
            case .right: return CGPoint(x:p.y,y:p.z) }
        }
        return mesh.edges.map { SketchEntity(tool:.line,start:local($0.0),end:local($0.1),isConstruction:true) }
    }

    var body: some View {
        GeometryReader { proxy in
            let referenceEdges=projectedEdges
            let size = min(proxy.size.width, proxy.size.height) * 0.39 * model.camera.zoom
            let center = CGPoint(x: proxy.size.width * 0.5 + model.camera.pan.x, y: proxy.size.height * 0.5 + model.camera.pan.y)
            let transform=model.camera.sketchTransform(plane:model.document.sketchPlane ?? .front,support:model.document.sketchSupport,in:proxy.size)
            let canProject=abs(transform.a*transform.d-transform.b*transform.c)>1e-5
            let inverse=transform.inverted()
            ZStack {
                Canvas { context, canvasSize in
                    context.concatenate(transform)
                    var axes = Path()
                    axes.move(to: CGPoint(x: center.x - size, y: center.y))
                    axes.addLine(to: CGPoint(x: center.x + size, y: center.y))
                    axes.move(to: CGPoint(x: center.x, y: center.y - size))
                    axes.addLine(to: CGPoint(x: center.x, y: center.y + size))
                    context.stroke(axes, with: .color(.gray.opacity(0.52)), style: StrokeStyle(lineWidth: 0.7, dash: [3, 3]))
                    for storedEntity in model.document.entities {
                        let entity = model.dimensionPreview(for: storedEntity)
                        let start = CGPoint(x: center.x + entity.start.x * size, y: center.y - entity.start.y * size)
                        let end = CGPoint(x: center.x + entity.end.x * size, y: center.y - entity.end.y * size)
                        var path = Path()
                        switch entity.tool {
                        case .line:
                            if entity.isInfinite == true {
                                if let (a,b) = SketchConstruction.clippedLine(from: start,to: end,in: CGRect(origin: .zero,size: canvasSize)) {
                                    path.move(to: a); path.addLine(to: b)
                                }
                            } else { path.move(to: start); path.addLine(to: end) }
                        case .rectangle:
                            let vertices = entity.rectangleVertices.map { CGPoint(x: center.x+$0.x*size, y: center.y-$0.y*size) }
                            if let first = vertices.first {
                                path.move(to: first)
                                vertices.dropFirst().forEach { path.addLine(to: $0) }
                                path.closeSubpath()
                            }
                        case .ellipse:
                            let vertices=SketchEllipseGeometry.boundary(entity).map { CGPoint(x:center.x+$0.x*size,y:center.y-$0.y*size) }
                            if let first=vertices.first { path.move(to:first); for vertex in vertices.dropFirst() { path.addLine(to:vertex) }; path.closeSubpath() }
                        case .arc:
                            let points = entity.arcPoints.map { CGPoint(x: center.x+$0.x*size,y: center.y-$0.y*size) }
                            if let first = points.first {
                                path.move(to: first)
                                points.dropFirst().forEach { path.addLine(to: $0) }
                            }
                        case .slot:
                            let vertices = SketchSlotGeometry.boundary(entity).map { CGPoint(x:center.x+$0.x*size,y:center.y-$0.y*size) }
                            if let first=vertices.first { path.move(to:first); vertices.dropFirst().forEach { path.addLine(to:$0) }; path.closeSubpath() }
                        case .circle:
                            let radius = hypot(end.x - start.x, end.y - start.y)
                            path.addEllipse(in: CGRect(x: start.x - radius, y: start.y - radius, width: radius * 2, height: radius * 2))
                        case .point:
                            path.move(to: CGPoint(x:start.x-4,y:start.y)); path.addLine(to: CGPoint(x:start.x+4,y:start.y))
                            path.move(to: CGPoint(x:start.x,y:start.y-4)); path.addLine(to: CGPoint(x:start.x,y:start.y+4))
                        case .polygon:
                            let vertices: [CGPoint] = entity.polygonVertices.map { vertex in
                                CGPoint(x: center.x + vertex.x * size, y: center.y - vertex.y * size)
                            }
                            if let first = vertices.first {
                                path.move(to: first)
                                vertices.dropFirst().forEach { path.addLine(to: $0) }
                                path.closeSubpath()
                            }
                        case .spline:
                            let points = SketchSplineGeometry.sample(entity.splinePoints ?? [entity.start, entity.end])
                            if let first = points.first { path.move(to: CGPoint(x:center.x+first.x*size,y:center.y-first.y*size)); for point in points.dropFirst() { path.addLine(to:CGPoint(x:center.x+point.x*size,y:center.y-point.y*size)) } }
                        case .text:
                            let label = entity.textContent ?? "草图文本"
                            context.draw(Text(label).font(.system(size:max(8,CGFloat(entity.textSize ?? 0.25)*size))).foregroundStyle(entity.id == model.selectedEntityID ? .blue : .black), at:start)
                        case .select: continue
                        }
                        if entity.tool == .polygon && entity.polygonCircleMode != nil {
                            let radius = hypot(end.x-start.x,end.y-start.y)
                            context.stroke(Path(ellipseIn: CGRect(x: start.x-radius,y: start.y-radius,width: radius*2,height: radius*2)), with: .color(entity.id == model.selectedEntityID ? Color.blue.opacity(0.6) : Color.gray.opacity(0.6)), style: StrokeStyle(lineWidth: 0.7,dash: [5,3]))
                        }
                        if let dimension = entity.drivingSize {
                            context.draw(Text("\(entity.tool == .circle ? "R" : "L") \(dimension, specifier: "%.3f")")
                                .font(.system(size: 10)).foregroundStyle(.blue), at: CGPoint(x: end.x+14,y: end.y-14))
                        }
                        let cursor = hoverPoint.map { CGPoint(x: ($0.x - center.x) / max(size, 1), y: (center.y - $0.y) / max(size, 1)) }
                        let hovered = cursor.flatMap { SketchPicking.hit($0, entities: model.document.entities, tolerance: 10 / max(size, 1)) }?.entityID == entity.id
                        let color: Color = entity.id == model.selectedEntityID ? .blue : (hovered ? .orange : .black)
                    if entity.tool != .text { context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: entity.id == model.selectedEntityID ? 2.2 : 1.6, dash: entity.isConstruction == true ? [7, 4] : [])) }
                    }
                    if let start = previewStart, let end = previewEnd {
                        var preview = Path()
                        switch model.sketchTool {
                        case .rectangle:
                            let rectangle = SketchConstruction.rectangle(from: start, to: end, method: model.sketchRectangleMethod)
                            preview.addRect(CGRect(x: min(rectangle.start.x, rectangle.end.x), y: min(rectangle.start.y, rectangle.end.y), width: abs(rectangle.end.x-rectangle.start.x), height: abs(rectangle.end.y-rectangle.start.y)))
                        case .polygon:
                            let entity = SketchEntity(tool: .polygon,
                                start: CGPoint(x: (start.x-center.x)/max(size,1),y: (center.y-start.y)/max(size,1)),
                                end: CGPoint(x: (end.x-center.x)/max(size,1),y: (center.y-end.y)/max(size,1)),
                                polygonSideCount: model.sketchPolygonSideCount, polygonCircleMode: model.sketchPolygonCircleMode)
                            let vertices = entity.polygonVertices.map { CGPoint(x: center.x+$0.x*size,y: center.y-$0.y*size) }
                            if let first = vertices.first {
                                preview.move(to: first)
                                vertices.dropFirst().forEach { preview.addLine(to: $0) }
                                preview.closeSubpath()
                            }
                        case .arc, .slot, .ellipse, .spline, .text, .point: break
                        case .circle:
                            let radius = hypot(end.x-start.x, end.y-start.y)
                            preview.addEllipse(in: CGRect(x: start.x-radius, y: start.y-radius, width: radius*2, height: radius*2))
                        case .line:
                            let line = SketchConstruction.line(from: start,to: end,method: model.sketchLineMethod)
                            if model.sketchInfiniteLength,
                               let (a,b) = SketchConstruction.clippedLine(from: line.start,to: line.end,in: CGRect(origin: .zero,size: canvasSize)) {
                                preview.move(to: a); preview.addLine(to: b)
                            } else { preview.move(to: line.start); preview.addLine(to: line.end) }
                        default: preview.move(to: start); preview.addLine(to: end)
                        }
                        context.stroke(preview, with: .color(.blue), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    }
                    if model.sketchTool == .ellipse, constructionPoints.count == 2, let hoverPoint {
                        let point=CGPoint(x:(hoverPoint.x-center.x)/max(size,1),y:(center.y-hoverPoint.y)/max(size,1))
                        if let ellipse=SketchEllipseGeometry.create(center:constructionPoints[0],majorPoint:constructionPoints[1],minorPoint:point) {
                            let vertices=SketchEllipseGeometry.boundary(ellipse).map { CGPoint(x:center.x+$0.x*size,y:center.y-$0.y*size) }
                            var path=Path(); if let first=vertices.first { path.move(to:first); for vertex in vertices.dropFirst() { path.addLine(to:vertex) }; path.closeSubpath() }
                            context.stroke(path,with:.color(.blue),style:StrokeStyle(lineWidth:1.5,dash:[4,3]))
                        }
                    }
                    if model.sketchTool == .slot, let hoverPoint,
                       (constructionPoints.count == 2 && model.sketchSlotMethod.requiredPointCount == 3) ||
                       (constructionPoints.count == 3 && model.sketchSlotMethod.requiredPointCount == 4) {
                        let point=CGPoint(x:(hoverPoint.x-center.x)/max(size,1),y:(center.y-hoverPoint.y)/max(size,1))
                        let slot: SketchEntity?
                        switch model.sketchSlotMethod {
                        case .straight,.centerpoint:
                            slot=SketchSlotGeometry.create(constructionPoints[0],constructionPoints[1],widthPoint:point,method:model.sketchSlotMethod)
                        case .threePointArc:
                            slot=SketchSlotGeometry.createThreePointArc(constructionPoints[0],constructionPoints[1],through:constructionPoints[2],widthPoint:point)
                        case .centerpointArc:
                            slot=SketchSlotGeometry.createCenterpointArc(constructionPoints[0],start:constructionPoints[1],end:constructionPoints[2],widthPoint:point)
                        }
                        if let slot {
                            let vertices=SketchSlotGeometry.boundary(slot).map { CGPoint(x:center.x+$0.x*size,y:center.y-$0.y*size) }
                            var path=Path(); if let first=vertices.first { path.move(to:first); vertices.dropFirst().forEach { path.addLine(to:$0) }; path.closeSubpath() }
                            context.stroke(path,with:.color(.blue),style:StrokeStyle(lineWidth:1.5,dash:[4,3]))
                        }
                    }
                    if model.sketchTool == .spline, !constructionPoints.isEmpty, let hoverPoint {
                        let current=CGPoint(x:(hoverPoint.x-center.x)/max(size,1),y:(center.y-hoverPoint.y)/max(size,1))
                        let sampled=SketchSplineGeometry.sample(constructionPoints+[current])
                        var spline=Path()
                        if let first=sampled.first { spline.move(to:CGPoint(x:center.x+first.x*size,y:center.y-first.y*size)); for p in sampled.dropFirst() { spline.addLine(to:CGPoint(x:center.x+p.x*size,y:center.y-p.y*size)) } }
                        context.stroke(spline,with:.color(.blue),style:StrokeStyle(lineWidth:1.5,dash:[4,3]))
                    }
                    for point in constructionPoints {
                        let screen = CGPoint(x: center.x+point.x*size, y: center.y-point.y*size)
                        context.fill(Path(ellipseIn: CGRect(x: screen.x-3, y: screen.y-3, width: 6, height: 6)), with: .color(.blue))
                    }
                    if model.sketchTool == .arc, model.sketchArcMethod == .tangent,
                       constructionPoints.count == 1, let attachment = tangentSource, let hoverPoint,
                       let source = model.document.entities.first(where: { $0.id == attachment.sourceEntityID }),
                       let arc = SketchArcGeometry.tangent(from: source,atEnd: attachment.atEnd,
                            to: CGPoint(x: (hoverPoint.x-center.x)/max(size,1),y: (center.y-hoverPoint.y)/max(size,1))) {
                        var path = Path()
                        let points = arc.arcPoints.map { CGPoint(x: center.x+$0.x*size,y: center.y-$0.y*size) }
                        if let first = points.first { path.move(to: first); points.dropFirst().forEach { path.addLine(to: $0) } }
                        context.stroke(path,with: .color(.blue),style: StrokeStyle(lineWidth: 1.5,dash: [4,3]))
                    }
                    if constructionPoints.count == 2, let hoverPoint {
                        let local = CGPoint(x: (hoverPoint.x-center.x)/max(size, 1), y: (center.y-hoverPoint.y)/max(size, 1))
                        if model.sketchTool == .rectangle,
                           let rectangle = SketchConstruction.rectangle(through: constructionPoints[0], constructionPoints[1], local, method: model.sketchRectangleMethod) {
                            var path = Path()
                            let vertices = rectangle.rectangleVertices.map { CGPoint(x: center.x+$0.x*size,y: center.y-$0.y*size) }
                            path.move(to: vertices[0])
                            vertices.dropFirst().forEach { path.addLine(to: $0) }
                            path.closeSubpath()
                            context.stroke(path, with: .color(.blue), style: StrokeStyle(lineWidth: 1.5,dash: [4,3]))
                        }
                        if model.sketchTool == .arc, model.sketchArcMethod != .tangent,
                           let arc = SketchArcGeometry.create(constructionPoints[0], constructionPoints[1], local, method: model.sketchArcMethod) {
                            var path = Path()
                            let points = arc.arcPoints.map { CGPoint(x: center.x+$0.x*size,y: center.y-$0.y*size) }
                            if let first = points.first { path.move(to: first); points.dropFirst().forEach { path.addLine(to: $0) } }
                            context.stroke(path, with: .color(.blue), style: StrokeStyle(lineWidth: 1.5,dash: [4,3]))
                        }
                        if model.sketchTool == .circle, let circle = SketchConstruction.circle(through: constructionPoints[0], constructionPoints[1], local) {
                            let screen = CGPoint(x: center.x+circle.start.x*size, y: center.y-circle.start.y*size)
                            let radius = hypot(circle.end.x-circle.start.x, circle.end.y-circle.start.y)*size
                            context.stroke(Path(ellipseIn: CGRect(x: screen.x-radius, y: screen.y-radius, width: radius*2, height: radius*2)), with: .color(.blue), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                        }
                    }
                    if let hoverPoint {
                        let local = CGPoint(x: (hoverPoint.x-center.x)/max(size, 1), y: (center.y-hoverPoint.y)/max(size, 1))
                        if let hit=SketchPicking.hit(local,entities:referenceEdges,tolerance:10/max(size,1)),
                           let edge=referenceEdges.first(where: { $0.id == hit.entityID }) {
                            var path=Path(); path.move(to:CGPoint(x:center.x+edge.start.x*size,y:center.y-edge.start.y*size))
                            path.addLine(to:CGPoint(x:center.x+edge.end.x*size,y:center.y-edge.end.y*size))
                            context.stroke(path,with:.color(.orange),lineWidth:2.5)
                            let p=CGPoint(x:center.x+hit.point.x*size,y:center.y-hit.point.y*size)
                            context.stroke(Path(ellipseIn:CGRect(x:p.x-4,y:p.y-4,width:8,height:8)),with:.color(.orange),lineWidth:2)
                        }
                        if let hit = SketchPicking.hit(local, entities: model.document.entities, tolerance: 10/max(size, 1)) {
                            let point = CGPoint(x: center.x+hit.point.x*size, y: center.y-hit.point.y*size)
                            context.stroke(Path(ellipseIn: CGRect(x: point.x-4, y: point.y-4, width: 8, height: 8)), with: .color(hit.entityID != nil && hit.entityID == model.selectedEntityID ? .blue : .orange), lineWidth: 2)
                        }
                    }
                    _ = canvasSize
                }
                Path { path in
                    path.addEllipse(in: CGRect(x: center.x - 3, y: center.y - 3, width: 6, height: 6))
                }
                .fill(Color.blue)
                .transformEffect(transform)
                Text("\(model.document.sketchSupport != nil ? "实体平面" : (model.document.sketchPlane?.rawValue ?? "基准面")) · 草图")
                    .font(.system(size: 11)).foregroundStyle(.blue)
                    .position(CGPoint(x:center.x,y:center.y-size*0.62).applying(transform))
                SketchInputSurface(onHover: { hoverPoint = canProject ? $0?.applying(inverse) : nil }, onPreview: { rawStart, rawEnd in
                    guard canProject else { return }
                    let start=rawStart?.applying(inverse),end=rawEnd?.applying(inverse)
                    if model.sketchTool == .select {
                        if model.sketchCornerMode != nil { return }
                        previewStart = nil
                        previewEnd = nil
                        if let start, let end {
                            model.previewSketchDrag(
                                from: CGPoint(x: (start.x-center.x)/max(size, 1), y: (center.y-start.y)/max(size, 1)),
                                to: CGPoint(x: (end.x-center.x)/max(size, 1), y: (center.y-end.y)/max(size, 1)),
                                tolerance: 10/max(size, 1))
                        } else { model.finishSketchDrag() }
                    } else if model.sketchTool == .slot || model.sketchTool == .ellipse || model.sketchTool == .spline || model.sketchTool == .text || model.sketchTool == .point {
                        previewStart = nil; previewEnd = nil
                    } else {
                        previewStart = start
                        previewEnd = end
                    }
                }, resolvePoint: { rawPoint in
                    guard canProject else { return rawPoint }
                    let point=rawPoint.applying(inverse)
                    let local = CGPoint(x: (point.x-center.x)/max(size, 1), y: (center.y-point.y)/max(size, 1))
                    let snapped = model.sketchTool == .select ? local : (SketchPicking.hit(local, entities: model.document.entities + referenceEdges, tolerance: 10/max(size, 1))?.point ?? local)
                    return CGPoint(x: center.x+snapped.x*size, y: center.y-snapped.y*size).applying(transform)
                }, onScroll: { event in
                    if event.hasPreciseScrollingDeltas {
                        model.camera.pan(by: CGPoint(x:event.scrollingDeltaX,y:event.scrollingDeltaY))
                    } else {
                        model.camera.zoom(by: exp(event.scrollingDeltaY*0.003))
                    }
                }, onMagnify: { amount in
                    model.camera.zoom(by: 1+amount)
                }, onOrbitBegan: { point, canvasSize in
                    model.camera.beginOrbit(at:point,in:canvasSize,mesh:model.extrusionMesh)
                }, onOrbitDragged: { delta, shiftHeld in
                    if shiftHeld { model.camera.pan(by:delta) }
                    else { model.camera.orbit(by:delta) }
                }, onOrbitEnded: {
                    model.camera.endOrbit()
                }) { rawStart, rawEnd, canvasSize, clickCount in
                    guard model.isEditingSketch, canProject else { return }
                    let start=rawStart.applying(inverse),end=rawEnd.applying(inverse)
                    let safeSize = max(size, 1)
                    if model.sketchCornerMode != nil {
                        model.applySketchCorner(at:CGPoint(x:(end.x-center.x)/safeSize,y:(center.y-end.y)/safeSize),scale:safeSize)
                        return
                    }
                    if model.sketchTool == .select {
                        if hypot(end.x-start.x, end.y-start.y) > 3 {
                            model.previewSketchDrag(
                                from: CGPoint(x: (start.x-center.x)/safeSize, y: (center.y-start.y)/safeSize),
                                to: CGPoint(x: (end.x-center.x)/safeSize, y: (center.y-end.y)/safeSize), tolerance: 10/safeSize)
                        }
                        model.selectSketchEntity(at: end, size: canvasSize, scale: safeSize, center: center)
                        return
                    }
                    if model.sketchTool == .point {
                        let position=CGPoint(x:(end.x-center.x)/safeSize,y:(center.y-end.y)/safeSize)
                        model.addSketchEntity(SketchEntity(tool:.point,start:position,end:position,isConstruction:model.sketchForConstruction))
                        model.notice="已创建草图点。"
                        return
                    }
                    if model.sketchTool == .spline {
                        let point=CGPoint(x:(end.x-center.x)/safeSize,y:(center.y-end.y)/safeSize)
                        if constructionPoints.last.map({ hypot($0.x-point.x,$0.y-point.y)>1e-8 }) ?? true { constructionPoints.append(point) }
                        if clickCount > 1 {
                            if var entity=SketchSplineGeometry.create(constructionPoints) {
                                entity.isConstruction=model.sketchForConstruction; model.addSketchEntity(entity); model.notice="已创建样条曲线。"
                            } else { model.notice="样条曲线至少需要两个不同的点。" }
                            constructionPoints.removeAll()
                        } else { model.notice="样条曲线：已添加 (constructionPoints.count) 个控制点；双击结束。" }
                        return
                    }
                    if model.sketchTool == .text {
                        let point=CGPoint(x:(end.x-center.x)/safeSize,y:(center.y-end.y)/safeSize)
                        var entity=SketchEntity(tool:.text,start:point,end:point,textContent:model.sketchTextContent,textSize:model.sketchTextSize)
                        entity.isConstruction=model.sketchForConstruction; model.addSketchEntity(entity); model.notice="已放置草图文本。"
                        return
                    }
                    if model.sketchTool == .rectangle && model.sketchRectangleMethod.requiresThreePoints {
                        let point = CGPoint(x: (end.x-center.x)/safeSize, y: (center.y-end.y)/safeSize)
                        constructionPoints.append(point)
                        if constructionPoints.count == 3 {
                            if var entity = SketchConstruction.rectangle(through: constructionPoints[0], constructionPoints[1], constructionPoints[2], method: model.sketchRectangleMethod) {
                                if entity.tool == .line { entity.isInfinite = model.sketchInfiniteLength }
                    entity.isConstruction = model.sketchForConstruction
                                model.addSketchEntity(entity)
                                constructionPoints.removeAll()
                                model.notice = "已创建\(model.sketchRectangleMethod.rawValue)。"
                            } else {
                                constructionPoints.removeLast()
                                model.notice = "无法生成有效轮廓，请重新指定第三点。"
                            }
                        } else { model.notice = "\(model.sketchRectangleMethod.rawValue)：已指定 \(constructionPoints.count) 点。" }
                        return
                    }
                    if model.sketchTool == .ellipse {
                        constructionPoints.append(CGPoint(x:(end.x-center.x)/safeSize,y:(center.y-end.y)/safeSize))
                        if constructionPoints.count == 3 {
                            if var entity=SketchEllipseGeometry.create(center:constructionPoints[0],majorPoint:constructionPoints[1],minorPoint:constructionPoints[2]) {
                                entity.isConstruction=model.sketchForConstruction
                                model.addSketchEntity(entity); constructionPoints.removeAll(); model.notice="已创建椭圆。"
                            } else { constructionPoints.removeLast(); model.notice="椭圆主轴与次轴必须大于零。" }
                        } else { model.notice="椭圆：已指定 \(constructionPoints.count) 点。" }
                        return
                    }
                    if model.sketchTool == .slot {
                        constructionPoints.append(CGPoint(x:(end.x-center.x)/safeSize,y:(center.y-end.y)/safeSize))
                        if constructionPoints.count == model.sketchSlotMethod.requiredPointCount {
                            let entity: SketchEntity?
                            switch model.sketchSlotMethod {
                            case .straight,.centerpoint:
                                entity=SketchSlotGeometry.create(constructionPoints[0],constructionPoints[1],widthPoint:constructionPoints[2],method:model.sketchSlotMethod)
                            case .threePointArc:
                                entity=SketchSlotGeometry.createThreePointArc(constructionPoints[0],constructionPoints[1],through:constructionPoints[2],widthPoint:constructionPoints[3])
                            case .centerpointArc:
                                entity=SketchSlotGeometry.createCenterpointArc(constructionPoints[0],start:constructionPoints[1],end:constructionPoints[2],widthPoint:constructionPoints[3])
                            }
                            if var entity {
                                entity.isConstruction=model.sketchForConstruction
                                model.addSketchEntity(entity)
                                constructionPoints.removeAll()
                                model.notice="已创建\(model.sketchSlotMethod.rawValue)。"
                            } else { constructionPoints.removeLast(); model.notice="槽长和宽必须大于零，请重设槽宽。" }
                        } else { model.notice="\(model.sketchSlotMethod.rawValue)：已指定 \(constructionPoints.count) 点。" }
                        return
                    }
                    if model.sketchTool == .arc && model.sketchArcMethod == .tangent {
                        let point = CGPoint(x: (end.x-center.x)/safeSize,y: (center.y-end.y)/safeSize)
                        if constructionPoints.isEmpty {
                            let candidates = model.document.entities.flatMap { entity in
                                [false,true].compactMap { atEnd -> (SketchArcAttachment,CGPoint)? in
                                    guard let endpoint = SketchArcGeometry.endpoint(entity,atEnd: atEnd),
                                          hypot(endpoint.x-point.x,endpoint.y-point.y) <= 10/safeSize else { return nil }
                                    return (SketchArcAttachment(sourceEntityID: entity.id,atEnd: atEnd),endpoint)
                                }
                            }
                            if let nearest = candidates.min(by: { hypot($0.1.x-point.x,$0.1.y-point.y) < hypot($1.1.x-point.x,$1.1.y-point.y) }) {
                                tangentSource = nearest.0
                                constructionPoints = [nearest.1]
                                model.notice = "相切圆弧：指定终点。"
                            } else { model.notice = "请选择有限直线或圆弧的端点。" }
                        } else if let attachment = tangentSource,
                                  let source = model.document.entities.first(where: { $0.id == attachment.sourceEntityID }),
                                  var entity = SketchArcGeometry.tangent(from: source,atEnd: attachment.atEnd,to: point) {
                            entity.isConstruction = model.sketchForConstruction
                            model.addSketchEntity(entity)
                            constructionPoints.removeAll()
                            tangentSource = nil
                            model.notice = "已创建相切圆弧，保留端点相切关系。"
                        } else { model.notice = "无法生成圆弧，请指定偏离切线方向的终点。" }
                        return
                    }
                    if model.sketchTool == .arc {
                        constructionPoints.append(CGPoint(x: (end.x-center.x)/safeSize,y: (center.y-end.y)/safeSize))
                        if constructionPoints.count == 3 {
                            if var entity = SketchArcGeometry.create(constructionPoints[0],constructionPoints[1],constructionPoints[2],method: model.sketchArcMethod) {
                                entity.isConstruction = model.sketchForConstruction
                                model.addSketchEntity(entity)
                                constructionPoints.removeAll()
                                model.notice = "已创建圆弧。"
                            } else {
                                constructionPoints.removeLast()
                                model.notice = "无法生成圆弧，请重新指定第三点。"
                            }
                        } else { model.notice = "圆弧：已指定 \(constructionPoints.count) 点。" }
                        return
                    }
                    if model.sketchTool == .circle && model.sketchCircleMethod == .perimeter {
                        let point = CGPoint(x: (end.x-center.x)/safeSize, y: (center.y-end.y)/safeSize)
                        constructionPoints.append(point)
                        if constructionPoints.count == 3 {
                            if var entity = SketchConstruction.circle(through: constructionPoints[0], constructionPoints[1], constructionPoints[2]) {
                                if entity.tool == .line { entity.isInfinite = model.sketchInfiniteLength }
                    entity.isConstruction = model.sketchForConstruction
                                model.addSketchEntity(entity)
                                model.notice = "已创建周边圆。"
                                constructionPoints.removeAll()
                            } else {
                                constructionPoints.removeLast()
                                model.notice = "三点不能共线，请重新指定第三点。"
                            }
                        } else { model.notice = "周边圆：已指定 \(constructionPoints.count) 点，请单击指定下一点。" }
                        return
                    }
                    guard hypot(end.x - start.x, end.y - start.y) > 3 else { return }
                    var entity = SketchEntity(
                        tool: model.sketchTool,
                        start: CGPoint(x: (start.x - center.x) / safeSize, y: (center.y - start.y) / safeSize),
                        end: CGPoint(x: (end.x - center.x) / safeSize, y: (center.y - end.y) / safeSize)
                    )
                    if entity.tool == .line {
                        entity = SketchConstruction.line(from: entity.start,to: entity.end,method: model.sketchLineMethod)
                    }
                    if entity.tool == .rectangle {
                        entity = SketchConstruction.rectangle(from: entity.start, to: entity.end, method: model.sketchRectangleMethod)
                    }
                    if entity.tool == .polygon {
                        entity.polygonSideCount = model.sketchPolygonSideCount
                        entity.polygonCircleMode = model.sketchPolygonCircleMode
                    }
                    if entity.tool == .line { entity.isInfinite = model.sketchInfiniteLength }
                    entity.isConstruction = model.sketchForConstruction || (entity.tool == .line && model.sketchLineMethod == .centerline)
                    model.addSketchEntity(entity)
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
                .allowsHitTesting(model.isEditingSketch && !model.isEditingDimension)
                if model.isEditingDimension,
                   let entity = model.document.entities.first(where: { $0.id == model.selectedEntityID }) {
                    Text(String(format: "%.2f", model.sketchDimensionValue))
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(CADTheme.accent, in: Capsule())
                        .position(
                            x: center.x + entity.end.x * size,
                            y: center.y - entity.end.y * size - 16
                        )
                        .allowsHitTesting(false)
                }
            }
            .onChange(of: model.document.activeSketchID) { constructionPoints.removeAll(); previewStart=nil; previewEnd=nil; hoverPoint=nil; tangentSource=nil }
            .onChange(of: model.sketchTool) { constructionPoints.removeAll(); tangentSource = nil }
            .onChange(of: model.sketchSlotMethod) { constructionPoints.removeAll() }
            .onChange(of: model.sketchArcMethod) { constructionPoints.removeAll(); tangentSource = nil }
            .onChange(of: model.sketchCircleMethod) { constructionPoints.removeAll() }
            .onChange(of: model.sketchRectangleMethod) { constructionPoints.removeAll() }
            .onChange(of: model.isEditingSketch) { constructionPoints.removeAll() }
            .onDeleteCommand { model.deleteSelectedEntity() }
        }
    }
}

private struct SketchInputSurface: NSViewRepresentable {
    let onHover: (CGPoint?) -> Void
    let onPreview: (CGPoint?, CGPoint?) -> Void
    let resolvePoint: (CGPoint) -> CGPoint
    let onScroll: (NSEvent) -> Void
    let onMagnify: (CGFloat) -> Void
    let onOrbitBegan: (CGPoint, CGSize) -> Void
    let onOrbitDragged: (CGPoint, Bool) -> Void
    let onOrbitEnded: () -> Void
    let onDrag: (CGPoint, CGPoint, CGSize, Int) -> Void

    func makeNSView(context: Context) -> SketchInputView {
        let view = SketchInputView()
        view.onDrag = onDrag
        view.onHover = onHover
        view.onPreview = onPreview
        view.resolvePoint = resolvePoint
        view.onScroll = onScroll
        view.onMagnify = onMagnify
        view.onOrbitBegan = onOrbitBegan
        view.onOrbitDragged = onOrbitDragged
        view.onOrbitEnded = onOrbitEnded
        view.setAccessibilityIdentifier("sketchInputSurface")
        return view
    }

    func updateNSView(_ nsView: SketchInputView, context: Context) {
        nsView.onDrag = onDrag
        nsView.onHover = onHover
        nsView.onPreview = onPreview
        nsView.resolvePoint = resolvePoint
        nsView.onScroll = onScroll
        nsView.onMagnify = onMagnify
        nsView.onOrbitBegan = onOrbitBegan
        nsView.onOrbitDragged = onOrbitDragged
        nsView.onOrbitEnded = onOrbitEnded
    }
}

private final class SketchInputView: NSView {
    var onDrag: ((CGPoint, CGPoint, CGSize, Int) -> Void)?
    var onHover: ((CGPoint?) -> Void)?
    var onPreview: ((CGPoint?, CGPoint?) -> Void)?
    var resolvePoint: ((CGPoint) -> CGPoint)?
    var onScroll: ((NSEvent) -> Void)?
    var onMagnify: ((CGFloat) -> Void)?
    var onOrbitBegan: ((CGPoint, CGSize) -> Void)?
    var onOrbitDragged: ((CGPoint, Bool) -> Void)?
    var onOrbitEnded: (() -> Void)?
    private var dragStart: CGPoint?
    private var middleDragPoint: CGPoint?
    private var tracking: NSTrackingArea?

    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }
    override func mouseMoved(with event: NSEvent) { onHover?(convert(event.locationInWindow, from: nil)) }
    override func mouseExited(with event: NSEvent) { onHover?(nil) }
    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        onHover?(point)
        onPreview?(dragStart, resolvePoint?(point) ?? point)
    }

    override func scrollWheel(with event: NSEvent) { onScroll?(event) }
    override func magnify(with event: NSEvent) { onMagnify?(event.magnification) }

    override func otherMouseDown(with event: NSEvent) {
        let point=convert(event.locationInWindow,from:nil)
        window?.makeFirstResponder(self)
        middleDragPoint=point
        onOrbitBegan?(point,bounds.size)
    }

    override func otherMouseDragged(with event: NSEvent) {
        let point=convert(event.locationInWindow,from:nil)
        if let previous=middleDragPoint {
            onOrbitDragged?(CGPoint(x:point.x-previous.x,y:point.y-previous.y),event.modifierFlags.contains(.shift))
        }
        middleDragPoint=point
    }

    override func otherMouseUp(with event: NSEvent) {
        middleDragPoint=nil
        onOrbitEnded?()
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        window?.makeFirstResponder(self)
        dragStart = resolvePoint?(point) ?? point
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            dragStart = nil
            onPreview?(nil, nil)
        }
        guard let start = dragStart else { return }
        let end = convert(event.locationInWindow, from: nil)
        onDrag?(start, resolvePoint?(end) ?? end, bounds.size, event.clickCount)
    }
}

private struct ViewportOrigin: View {
    var body: some View {
        Image(systemName: "arrow.up.left.and.arrow.down.right")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.blue)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct ViewportToolbar: View {
    @Bindable var model: WorkspaceModel
    let viewportSize: CGSize
    private let tools = ["magnifyingglass", "plus.magnifyingglass", "minus.magnifyingglass", "view.3d", "cube", "eye", "paintpalette"]

    var body: some View {
        HStack(spacing: 1) {
            Spacer()
            ForEach(tools.indices, id: \.self) { index in
                Button {
                    switch index {
                    case 0: model.camera.fit(mesh: model.extrusionMesh, in: viewportSize)
                    case 1: model.camera.zoom(by: 1.2)
                    case 2: model.camera.zoom(by: 1 / 1.2)
                    case 3: model.camera.reset()
                    case 4: model.camera.showNextStandardView()
                    case 5: model.showOrigin.toggle()
                    case 6: model.isTaskPaneOpen = true
                    default: break
                    }
                } label: {
                    Image(systemName: tools[index])
                        .font(.system(size: 13))
                        .foregroundStyle(Color.black.opacity(0.62))
                        .frame(width: 25, height: 23)
                }
                .buttonStyle(.plain)
                .help(["缩放至适合", "放大", "缩小", "等轴测", "切换标准视图", "显示／隐藏原点", "外观和场景"][index])
            }
            Menu {
                Picker("显示样式",selection:$model.displayStyle) {
                    ForEach(ViewportDisplayStyle.allCases) { style in
                        Label(style.rawValue,systemImage:style.symbol).tag(style)
                    }
                }
            } label: {
                Image(systemName:model.displayStyle.symbol).font(.system(size:13))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("显示样式："+model.displayStyle.rawValue)
            Spacer().frame(width: 8)
        }
        .frame(height: 27)
        .background(LinearGradient(colors: [.white.opacity(0.12), .white.opacity(0.42)], startPoint: .top, endPoint: .bottom))
    }
}

private struct AxisTriad: View {
    var body: some View {
        ZStack {
            Path { path in
                path.move(to: CGPoint(x: 18, y: 28)); path.addLine(to: CGPoint(x: 18, y: 5))
                path.move(to: CGPoint(x: 18, y: 28)); path.addLine(to: CGPoint(x: 37, y: 36))
                path.move(to: CGPoint(x: 18, y: 28)); path.addLine(to: CGPoint(x: 3, y: 38))
            }
            .stroke(style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
            .foregroundStyle(.primary.opacity(0.75))
            Circle().fill(.white).frame(width: 6, height: 6).position(x: 18, y: 28)
            Text("Y").font(.system(size: 8, weight: .bold)).foregroundStyle(.green).position(x: 18, y: 2)
            Text("X").font(.system(size: 8, weight: .bold)).foregroundStyle(.red).position(x: 41, y: 38)
            Text("Z").font(.system(size: 8, weight: .bold)).foregroundStyle(.blue).position(x: 1, y: 42)
        }
        .frame(width: 45, height: 48)
        .background(.white.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
    }
}

private struct TaskPaneRail: View {
    @Bindable var model: WorkspaceModel
    private let icons = ["globe.americas", "square.grid.2x2", "folder", "paintpalette", "cube.transparent", "bolt"]

    var body: some View {
        HStack(spacing: 0) {
            if model.isTaskPaneOpen {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("任务窗格").font(.system(size: 12, weight: .semibold))
                        Spacer()
                        Button { model.isTaskPaneOpen = false } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
                    }
                    Divider()
                    Text("此窗格用于访问设计资源、外观和文件。")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(10)
                .frame(width: 205)
                .background(Color(red: 0.95, green: 0.96, blue: 0.97))
            }
            VStack(spacing: 0) {
                ForEach(Array(icons.enumerated()), id: \.offset) { index, symbol in
                    Button {
                        model.isTaskPaneOpen.toggle()
                    } label: {
                        Image(systemName: symbol)
                            .font(.system(size: 14))
                            .foregroundStyle(model.isTaskPaneOpen && index == 0 ? CADTheme.accent : .white.opacity(0.82))
                            .frame(width: CADTheme.taskTabWidth, height: 28)
                    }
                    .buttonStyle(.plain)
                    .help(["资源", "设计库", "文件浏览器", "外观", "场景", "工具"][index])
                }
                Spacer()
            }
            .padding(.top, 2)
            .background(CADTheme.chrome)
        }
        .overlay(alignment: .leading) { Rectangle().fill(Color.black.opacity(0.22)).frame(width: 1) }
    }
}

private struct MotionStudyPanel: View {
    @Bindable var model: WorkspaceModel
    @State private var initialHeight: CGFloat?
    private let rulerValues = Array(0...20)

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 11) {
                Image(systemName: "play.fill").font(.system(size: 11))
                Image(systemName: "pause.fill").font(.system(size: 11))
                Image(systemName: "stop.fill").font(.system(size: 11))
                Divider().frame(height: 16)
                Image(systemName: "gearshape").font(.system(size: 13))
                Slider(value: $model.studyProgress, in: 0...20).frame(maxWidth: 140)
                Text("1x").font(.system(size: 10)).padding(.horizontal, 12).padding(.vertical, 3).background(.white.opacity(0.13), in: RoundedRectangle(cornerRadius: 3))
                Spacer()
                Button { model.isMotionStudy = false } label: { Image(systemName: "xmark") }.buttonStyle(.plain).help("关闭运动研究")
            }
            .foregroundStyle(.white.opacity(0.78))
            .padding(.horizontal, 10).frame(height: 27)
            .background(CADTheme.chrome)
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 5) { Image(systemName: "chevron.down"); Image(systemName: "shippingbox.fill"); Text("零件1") }
                        .font(.system(size: 10)).frame(height: 23).padding(.horizontal, 7)
                    HStack(spacing: 6) { Image(systemName: "sun.max"); Text("光源、相机与布景") }
                        .font(.system(size: 10)).padding(.leading, 28).frame(height: 22)
                    Spacer()
                }
                .foregroundStyle(.white.opacity(0.82))
                .frame(width: 210, alignment: .leading)
                .background(CADTheme.chromeRaised)
                ScrollView(.horizontal) {
                    GeometryReader { proxy in
                        ZStack(alignment: .topLeading) {
                            HStack(spacing: 0) {
                                ForEach(rulerValues, id: \.self) { value in
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("\(value) sec").font(.system(size: 9)).foregroundStyle(.white.opacity(0.85)).padding(.leading, 3)
                                        Rectangle().fill(.white.opacity(0.45)).frame(width: 1, height: 162)
                                    }
                                    .frame(width: max(44, proxy.size.width / 21), alignment: .leading)
                                }
                            }
                            Rectangle().fill(CADTheme.accent).frame(width: 1.5, height: proxy.size.height)
                                .offset(x: CGFloat(model.studyProgress / 20) * max(0, proxy.size.width - 2))
                        }
                    }
                }
                .background(CADTheme.chromeRaised.opacity(0.92))
            }
        }
        .frame(height: model.studyHeight)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.black.opacity(0.42))
                .frame(height: 4)
                .contentShape(Rectangle().inset(by: -3))
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if initialHeight == nil { initialHeight = model.studyHeight }
                            model.studyHeight = min(480, max(150, (initialHeight ?? model.studyHeight) - value.translation.height))
                        }
                        .onEnded { _ in initialHeight = nil }
                )
                .help("拖动以调整运动研究面板高度")
        }
    }
}

private struct WorkspaceStatusBar: View {
    @Bindable var model: WorkspaceModel
    var body: some View {
        HStack(spacing: 8) {
            Text(model.notice ?? (model.isEditingSketch ? "正在编辑草图" : "就绪"))
            Spacer()
            if model.isChoosingPlane { Text("选择基准面") }
            else if let plane = model.selectedPlane, model.isEditingSketch { Text(plane.rawValue) }
            else { Text("自定义") }
            Image(systemName: "chevron.up.chevron.down").font(.system(size: 8))
        }
        .font(.system(size: 10))
        .foregroundStyle(.white.opacity(0.82))
        .padding(.horizontal, 8)
        .frame(height: 21)
        .background(CADTheme.chromeRaised)
    }
}

private struct ChromeIconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13))
            .foregroundStyle(configuration.isPressed ? .white : .white.opacity(0.7))
            .background(configuration.isPressed ? CADTheme.chromeSelected : .clear, in: RoundedRectangle(cornerRadius: 3))
    }
}

#Preview {
    ContentView()
}
