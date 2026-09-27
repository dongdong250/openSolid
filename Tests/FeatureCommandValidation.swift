@main
struct FeaturePreviewValidation {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        precondition(GeometryService.shared.availabilityError == nil,GeometryService.shared.availabilityError ?? "")
        let profile=SketchEntity(tool:.rectangle,start:CGPoint(x:-2,y:-2),end:CGPoint(x:2,y:2))
        var document=CADDocument(); document.sketchPlane = .front; document.entities=[profile]
        let model=WorkspaceModel(); model.document=document
        model.startExtrusion(); precondition(model.isEditingExtrusion && model.extrusionSourceID == nil)
        model.selectNormalSketch(model.document.sketches[0].id,entityID:profile.id)
        precondition(model.extrusionSourceID == profile.id)
        model.extrusionDepth=2; model.extrusionParameters.endCondition = .midplane
        model.finishExtrusion(); precondition(model.document.extrusion?.parameters?.endCondition == .midplane)
        let initial=try GeometryService.shared.buildExtrusion(document:model.document)!
        precondition(abs(initial.volume-32)<1e-6)
        model.undo(); precondition(model.document.extrusion == nil)
        model.redo(); precondition(model.document.extrusion != nil)
        model.startExtrusion(editingExisting:true); model.extrusionDepth=7; model.cancelCurrentTool()
        precondition(model.document.extrusion?.depth == 2)
        model.startHoleWizard(); precondition(model.isEditingHoleWizard)
        model.holeDraft?.support=SketchSupport(origin:CADPoint3D(x:0,y:1,z:0),u:CADPoint3D(x:1,y:0,z:0),v:CADPoint3D(x:0,y:0,z:1),normal:CADPoint3D(x:0,y:1,z:0))
        model.holeDraft?.positions=[CGPoint(x:-0.6,y:0),CGPoint(x:0.6,y:0)]
        model.holeDraft?.diameter=0.4
        model.finishHoleWizard(); precondition(model.document.hole?.positions.count == 2)
        let bored=try GeometryService.shared.buildExtrusion(document:model.document)!
        precondition(abs(bored.volume-(32-2*Double.pi*0.04*2))<1e-6)
        model.undo(); precondition(model.document.hole == nil)
        model.redo(); precondition(model.document.hole != nil)
        model.startHoleWizard(editingExisting:true); model.holeDraft?.diameter=0.6; model.cancelCurrentTool()
        precondition(model.document.hole?.diameter == 0.4)
        model.document.hole=nil
        model.startLinearPattern(); model.patternParameters.secondDirection=true; model.patternParameters.secondAxis = .z
        model.patternInstanceCount=3; model.patternSpacing=5; model.patternParameters.secondCount=2; model.patternParameters.secondSpacing=5
        model.finishLinearPattern()
        let patterned=try GeometryService.shared.buildExtrusion(document:model.document)!
        precondition(abs(patterned.volume-192)<1e-6)
        print("Feature command integration passed: create, edit, cancel, undo, redo, holes and two-direction pattern")

        let history=WorkspaceModel()
        history.document=document
        history.selectNormalSketch(history.document.sketches[0].id,entityID:profile.id)
        history.startExtrusion(); history.extrusionDepth=2; history.finishExtrusion()
        let rootID=history.document.sketches[0].id
        precondition(!history.document.isSketchVisible(rootID))
        let addition=SketchEntity(tool:.rectangle,start:CGPoint(x:-1,y:-1),end:CGPoint(x:1,y:1))
        var support=SketchSupport.reference(.front); support.origin.y=2
        history.document.createSketch(on:.front,support:support); history.document.entities=[addition]
        let additionID=history.document.sketches.last!.id
        precondition(history.document.isSketchVisible(additionID))
        history.startExtrusion(); precondition(history.extrusionSourceID == nil)
        let normal=NormalSelectionCanvas(model:history),size=CGSize(width:1000,height:700)
        let edgePoint=normal.screen(CGPoint(x:0,y:-1),sketch:history.document.sketches.last!,size:size)
        precondition(normal.sketchHit(edgePoint,size:size)?.0 == additionID)
        history.selectNormalSketch(additionID,entityID:addition.id)
        history.extrusionDepth=1
        precondition(history.renderDocument == history.renderDocument,"Preview identity must remain stable between redraws")
        history.finishExtrusion()
        precondition(history.document.additionalFeatures?.count == 1)
        precondition(!history.document.isSketchVisible(additionID))
        precondition(normal.sketchHit(edgePoint,size:size) == nil)
        let additiveVolume=try GeometryService.shared.buildExtrusion(document:history.document)!.volume
        precondition(abs(additiveVolume-36)<1e-6)
        for x in [-0.5,0.5] {
            let cutter=SketchEntity(tool:.circle,start:CGPoint(x:x,y:0),end:CGPoint(x:x+0.15,y:0))
            support.origin.y=3
            history.document.createSketch(on:.front,support:support); history.document.entities=[cutter]
            history.selectedNormalSketchID=nil
            history.startCutExtrusion(); precondition(history.isEditingCutExtrusion && history.cutExtrusionSourceID == nil)
            history.selectNormalSketch(history.document.sketches.last!.id,entityID:cutter.id)
            history.cutExtrusionParameters=ExtrusionParameters(endCondition:.throughAll,reversed:true)
            history.finishCutExtrusion()
        }
        precondition(history.document.additionalFeatures?.count == 3)
        let finalVolume=try GeometryService.shared.buildExtrusion(document:history.document)!.volume
        precondition(abs(finalVolume-(36-2*Double.pi*0.15*0.15*3))<1e-6)
        history.undo(); precondition(history.document.additionalFeatures?.count == 2)
        history.redo(); precondition(history.document.additionalFeatures?.count == 3)
        let stepID=history.document.additionalFeatures![0].id
        history.editProfileStep(stepID); history.extrusionDepth=2; history.finishExtrusion()
        precondition(history.document.additionalFeatures?.count == 3 && history.document.additionalFeatures?[0].id == stepID)
        let rebuiltVolume=try GeometryService.shared.buildExtrusion(document:history.document)!.volume
        // The through-all tool starts 1e-5 beyond its support to avoid coincident faces.
        precondition(abs(rebuiltVolume-(40-2*Double.pi*0.15*0.15*3))<3e-6,"Unexpected rebuilt volume: \(rebuiltVolume), \(history.notice ?? "")")
        history.setSketchVisible(rootID,true); precondition(history.document.isSketchVisible(rootID))
        history.setSketchVisible(rootID,false); precondition(!history.document.isSketchVisible(rootID))
        history.undo(); precondition(history.document.isSketchVisible(rootID))
        history.setBodyVisible(false); precondition(history.document.bodyVisible == false)
        history.undo(); precondition(history.document.bodyVisible != false)
        let restored=try JSONDecoder().decode(CADDocument.self,from:JSONEncoder().encode(history.document))
        precondition(restored == history.document)
        let mesh=try GeometryService.shared.buildExtrusion(document:history.document)!
        precondition(mesh.triangles.allSatisfy { $0.faceID != nil })
        precondition(mesh.edgeIDs?.count == mesh.edges.count && !(mesh.topologyVertices ?? []).isEmpty)
        let vertex=mesh.topologyVertices![0],projected=history.camera.project(SIMD3(Float(vertex.x),Float(vertex.y),Float(vertex.z)),in:size)
        precondition(NormalSelectionCanvas(model:history).solidHover(projected,size:size)?.isPoint == true)
        let facePoint=history.camera.project(SIMD3<Float>(0,0,2),in:size)
        precondition(history.camera.faceID(at:facePoint,in:size,mesh:mesh) != nil)
        let direct=WorkspaceModel(); direct.document=document; direct.document.extrusion=ExtrusionFeature(sourceEntityID:profile.id,depth:2)
        direct.selectedSolidFace=support
        direct.startSketch(); precondition(direct.isEditingSketch && !direct.isChoosingPlane && direct.document.sketchSupport == support)
        print("Normal sketch selection, pending feature selection, additive/cut history, rebuild, visibility persistence and direct face sketch passed")

        try FileManager.default.createDirectory(atPath:"/tmp/opensolid-feature-panels",withIntermediateDirectories:true)
        for mode in ["extrusion","revolution","hole-type","hole-positions","pattern"] {
            for width in [180,244,420] {
                let m=WorkspaceModel(); m.document=document; m.sidebarWidth=CGFloat(width)
                m.isEditingExtrusion=mode == "extrusion"; m.extrusionSourceID=profile.id
                m.isEditingRevolution=mode == "revolution"; m.revolutionSourceID=profile.id
                m.isEditingLinearPattern=mode == "pattern"
                m.isEditingHoleWizard=mode.hasPrefix("hole")
                m.holeDraft=HoleFeature(support:.reference(.front),positions:[CGPoint(x:0.2,y:0.3),CGPoint(x:0.8,y:0.6)],type:.counterbore)
                m.holePositionsTab=mode == "hole-positions"
                m.showFeaturePreview=false
                let root=PropertyManager(model:m).frame(width:CGFloat(width),height:900).background(Color(red:0.88,green:0.89,blue:0.90)).environment(\.colorScheme,.light)
                let view=NSHostingView(rootView:root)
                view.frame=NSRect(x:0,y:0,width:width,height:900)
                let window=NSWindow(contentRect:NSRect(x:0,y:0,width:width,height:900),styleMask:.borderless,backing:.buffered,defer:false)
                window.appearance=NSAppearance(named:.aqua)
                window.contentView=view
                window.orderBack(nil)
                view.layoutSubtreeIfNeeded()
                RunLoop.main.run(until:Date().addingTimeInterval(0.15))
                window.displayIfNeeded()
                guard let rep=view.bitmapImageRepForCachingDisplay(in:view.bounds) else { fatalError("No bitmap") }
                view.cacheDisplay(in:view.bounds,to:rep)
                guard let png=rep.representation(using:.png,properties:[:]) else { fatalError("No PNG") }
                try png.write(to:URL(fileURLWithPath:"/tmp/opensolid-feature-panels/\(mode)-\(width).png"))
                window.orderOut(nil)
            }
        }
        print("Native feature panel previews rendered at 180, 244, 420 pt")
    }
}
