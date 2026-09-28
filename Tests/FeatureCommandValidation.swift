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
        history.selectedNormalSketchID=rootID; history.selectedEntityID=profile.id
        history.selectedSolidFace=SketchSupport.reference(.front); history.selectedSolidFaceID=7
        history.clearNormalSelection()
        precondition(history.selectedNormalSketchID == nil && history.selectedEntityID == nil)
        precondition(history.selectedSolidFace == nil && history.selectedSolidFaceID == nil)
        history.setSketchVisible(rootID,false); precondition(!history.document.isSketchVisible(rootID))
        history.setSketchVisible(rootID,true); precondition(history.document.isSketchVisible(rootID))
        history.setBodyVisible(false); precondition(history.document.bodyVisible == false)
        history.setBodyVisible(true); precondition(history.document.bodyVisible != false)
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

        let sketchEdit = WorkspaceModel()
        sketchEdit.document = document
        sketchEdit.document.extrusion = ExtrusionFeature(sourceEntityID: profile.id, depth: 2)
        sketchEdit.enterSketchEditing(selecting: profile.id)
        sketchEdit.setSketchParameter(.width, value: 5)
        let editedVolume = try GeometryService.shared.buildExtrusion(document: sketchEdit.document)!.volume
        precondition(abs(editedVolume - 40) < 1e-6)
        let savedEdit = try JSONDecoder().decode(CADDocument.self, from: JSONEncoder().encode(sketchEdit.document))
        let reopenedVolume = try GeometryService.shared.buildExtrusion(document: savedEdit)!.volume
        precondition(abs(reopenedVolume - editedVolume) < 1e-6)
        sketchEdit.undo()
        let undoneVolume = try GeometryService.shared.buildExtrusion(document: sketchEdit.document)!.volume
        precondition(abs(undoneVolume - 32) < 1e-6)
        sketchEdit.redo()
        let redoneVolume = try GeometryService.shared.buildExtrusion(document: sketchEdit.document)!.volume
        precondition(abs(redoneVolume - 40) < 1e-6)
        sketchEdit.enterSketchEditing(selecting: profile.id)
        sketchEdit.startDimensionEdit()
        sketchEdit.sketchDimensionValue = 6
        sketchEdit.finishDimensionEdit()
        precondition(sketchEdit.document.entities[0].drivingWidth == 6)
        let drivenVolume = try GeometryService.shared.buildExtrusion(document: sketchEdit.document)!.volume
        precondition(abs(drivenVolume - 48) < 1e-6)
        sketchEdit.setSketchParameter(.width, value: 7)
        precondition(sketchEdit.document.entities[0].drivingWidth == 7)
        let updatedDrivenVolume = try GeometryService.shared.buildExtrusion(document: sketchEdit.document)!.volume
        precondition(abs(updatedDrivenVolume - 56) < 1e-6)
        sketchEdit.manageRelations()
        precondition(sketchEdit.isManagingRelations && sketchEdit.isEditingSketch)
        sketchEdit.finishSketch()
        precondition(!sketchEdit.isManagingRelations)
        print("Used sketch parameter edit rebuilt the body and survived undo/redo")

        let rotated = SketchEntity(tool: .rectangle, start: .zero,
            end: CGPoint(x: 0, y: 2.8284271247461903),
            rectangleCorners: [.zero, CGPoint(x: 1.4142135623730951, y: 1.4142135623730951),
                CGPoint(x: 0, y: 2.8284271247461903), CGPoint(x: -1.4142135623730951, y: 1.4142135623730951)])
        let dimensions = WorkspaceModel()
        dimensions.document.sketchPlane = .front
        dimensions.document.entities = [rotated]
        dimensions.enterSketchEditing(selecting: rotated.id)
        dimensions.startDimensionEdit()
        precondition(abs(dimensions.sketchDimensionValue - 2) < 1e-6)
        dimensions.sketchDimensionValue = 3
        dimensions.finishDimensionEdit()
        precondition(abs(SketchParameter.width.value(in: dimensions.document.entities[0]) - 3) < 1e-6)
        precondition(abs(SketchParameter.height.value(in: dimensions.document.entities[0]) - 2) < 1e-6)

        let smartLine=SketchEntity(tool:.line,start:.zero,end:CGPoint(x:2,y:1))
        let smartDimensions=WorkspaceModel()
        smartDimensions.document.sketchPlane = .front
        smartDimensions.document.entities=[smartLine]
        smartDimensions.enterSketchEditing()
        smartDimensions.startDimensionEdit()
        smartDimensions.handleDimensionClick(at:CGPoint(x:1,y:0.5),screenPoint:CGPoint(x:100,y:100),tolerance:0.05)
        smartDimensions.updateDimensionPlacement(CGPoint(x:1,y:2.5))
        precondition(smartDimensions.dimensionDraft?.kind == .horizontal)
        smartDimensions.handleDimensionClick(at:CGPoint(x:10,y:10),screenPoint:CGPoint(x:220,y:160),tolerance:0.05)
        precondition(smartDimensions.dimensionEditorActive)
        smartDimensions.sketchDimensionValue=4
        smartDimensions.finishDimensionEdit()
        precondition(smartDimensions.document.sketchDimensions?.count == 1)
        precondition(abs(abs(smartDimensions.document.entities[0].end.x-smartDimensions.document.entities[0].start.x)-4)<1e-6)
        precondition(smartDimensions.document.sketchDimensions?.first?.labelPosition != nil)
        smartDimensions.undo()
        precondition(smartDimensions.document.sketchDimensions == nil)
        smartDimensions.redo()
        precondition(smartDimensions.document.sketchDimensions?.count == 1)

        let baseDistanceLine=SketchEntity(tool:.line,start:CGPoint(x:0,y:0),end:CGPoint(x:4,y:0),relations:[.fixed])
        let movingDistanceLine=SketchEntity(tool:.line,start:CGPoint(x:0,y:2),end:CGPoint(x:4,y:2))
        let pairDimensions=WorkspaceModel()
        pairDimensions.document.sketchPlane = .front
        pairDimensions.document.entities=[baseDistanceLine,movingDistanceLine]
        pairDimensions.enterSketchEditing()
        pairDimensions.startDimensionEdit()
        pairDimensions.handleDimensionClick(at:CGPoint(x:2,y:0),screenPoint:CGPoint(x:80,y:80),tolerance:0.05)
        pairDimensions.handleDimensionClick(at:CGPoint(x:2,y:2),screenPoint:CGPoint(x:80,y:120),tolerance:0.05)
        precondition(pairDimensions.dimensionSelections.count == 2)
        pairDimensions.updateDimensionPlacement(CGPoint(x:2,y:3))
        precondition(pairDimensions.dimensionDraft?.kind == .distance)
        pairDimensions.handleDimensionClick(at:CGPoint(x:8,y:8),screenPoint:CGPoint(x:200,y:180),tolerance:0.05)
        precondition(pairDimensions.dimensionEditorActive)
        pairDimensions.sketchDimensionValue=3
        pairDimensions.finishDimensionEdit()
        precondition(pairDimensions.document.sketchDimensions?.count == 1)
        precondition(abs(abs(pairDimensions.document.entities[1].start.y)-3)<1e-6)

        let circleDimension=WorkspaceModel()
        let smartCircle=SketchEntity(tool:.circle,start:.zero,end:CGPoint(x:1,y:0))
        circleDimension.document.sketchPlane = .front
        circleDimension.document.entities=[smartCircle]
        circleDimension.enterSketchEditing(selecting:smartCircle.id)
        circleDimension.startDimensionEdit()
        circleDimension.sketchDimensionValue=2
        circleDimension.finishDimensionEdit()
        precondition(abs(circleDimension.document.entities[0].drivingSize!-2)<1e-8)

        let arcDimension=WorkspaceModel()
        let smartArc=SketchEntity(tool:.arc,start:.zero,end:CGPoint(x:1,y:0),arcSweepRadians:.pi/2)
        arcDimension.document.sketchPlane = .front
        arcDimension.document.entities=[smartArc]
        arcDimension.enterSketchEditing(selecting:smartArc.id)
        arcDimension.startDimensionEdit()
        arcDimension.sketchDimensionValue=1.5
        arcDimension.finishDimensionEdit()
        precondition(abs(arcDimension.document.entities[0].drivingSize!-1.5)<1e-8)
        print("Interactive smart dimensions passed: line placement, two-line distance, circle radius and arc radius")

        let firstLine = SketchEntity(tool: .line, start: .zero, end: CGPoint(x: 1, y: 0))
        let secondLine = SketchEntity(tool: .line, start: CGPoint(x: 0, y: 1), end: CGPoint(x: 2, y: 1))
        let relations = WorkspaceModel()
        relations.document.sketchPlane = .front
        relations.document.entities = [firstLine, secondLine]
        relations.enterSketchEditing(selecting: firstLine.id)
        relations.relationTargetID = secondLine.id
        relations.addSketchLink(.parallel)
        precondition(relations.document.sketchLinks?.count == 1)
        relations.undo()
        precondition(relations.document.sketchLinks == nil)
        relations.redo()
        precondition(relations.document.sketchLinks?.count == 1)
        relations.deleteSketchLink(relations.document.sketchLinks![0].id)
        precondition(relations.document.sketchLinks?.isEmpty == true)
        print("Rotated rectangle dimensions and relation add/delete/undo/redo passed")

        let relationMatrix=WorkspaceModel()
        let matrixPoint=SketchEntity(tool:.point,start:CGPoint(x:0,y:1),end:CGPoint(x:0,y:1))
        let matrixLine=SketchEntity(tool:.line,start:CGPoint(x:-2,y:0),end:CGPoint(x:2,y:0))
        relationMatrix.document.sketchPlane = .front
        relationMatrix.document.entities=[matrixPoint,matrixLine]
        relationMatrix.enterSketchEditing()
        relationMatrix.applyWorkspaceSelection(
            .sketchPoint(SketchPointReference(entityID:matrixPoint.id,position:.start)),
            additive:false
        )
        relationMatrix.applyWorkspaceSelection(.sketchEntity(matrixLine.id),additive:true)
        precondition(Set(relationMatrix.availableSelectedPairRelations.map(\.label)) == Set(["重合","中点"]))
        relationMatrix.addSketchLink(.pointOnLine)
        precondition(relationMatrix.document.sketchLinks?.first?.kind == .pointOnLine)

        let mixedRelations=WorkspaceModel()
        let mixedCircle=SketchEntity(tool:.circle,start:CGPoint(x:0,y:1),end:CGPoint(x:1,y:1))
        mixedRelations.document.sketchPlane = .front
        mixedRelations.document.entities=[matrixLine,mixedCircle]
        mixedRelations.enterSketchEditing()
        mixedRelations.applyWorkspaceSelection(.sketchEntity(matrixLine.id),additive:false)
        mixedRelations.applyWorkspaceSelection(.sketchEntity(mixedCircle.id),additive:true)
        precondition(mixedRelations.availableSelectedPairRelations.map(\.kind) == [.tangent])

        let offsetRelations=WorkspaceModel()
        let offsetCircle=SketchEntity(tool:.circle,start:.zero,end:CGPoint(x:1,y:0))
        offsetRelations.document.sketchPlane = .front
        offsetRelations.document.entities=[offsetCircle]
        offsetRelations.enterSketchEditing(selecting:offsetCircle.id)
        offsetRelations.sketchOffsetDistance=0.25
        offsetRelations.offsetSelectedSketchEntity()
        let offsetCopy=offsetRelations.document.entities.last!
        precondition(offsetCopy.id != offsetCircle.id)
        precondition(offsetRelations.document.sketchLinks?.contains(where:{$0.kind == .concentric}) == true)
        offsetRelations.applyWorkspaceSelection(.sketchEntity(offsetCircle.id),additive:false)
        offsetRelations.applyWorkspaceSelection(.sketchEntity(offsetCopy.id),additive:true)
        precondition(offsetRelations.selectedPairLinks.contains(where:{$0.kind == .concentric}))

        let inferredRelations=WorkspaceModel()
        var inferredCopy=offsetCircle
        inferredCopy.id=UUID()
        inferredCopy.end=CGPoint(x:2,y:0)
        inferredRelations.document.sketchPlane = .front
        inferredRelations.document.entities=[offsetCircle,inferredCopy]
        inferredRelations.enterSketchEditing()
        inferredRelations.applyWorkspaceSelection(.sketchEntity(offsetCircle.id),additive:false)
        inferredRelations.applyWorkspaceSelection(.sketchEntity(inferredCopy.id),additive:true)
        precondition(inferredRelations.selectedPairGeometricRelations.contains(where:{$0.contains("同心")}))

        let pointLineSnap=WorkspaceModel()
        let snapLine=SketchEntity(tool:.line,start:CGPoint(x:-2,y:0),end:CGPoint(x:2,y:0),relations:[.fixed])
        let snapPoint=SketchEntity(tool:.point,start:CGPoint(x:0,y:1),end:CGPoint(x:0,y:1))
        pointLineSnap.document.sketchPlane = .front
        pointLineSnap.document.entities=[snapLine,snapPoint]
        pointLineSnap.enterSketchEditing()
        pointLineSnap.previewSketchDrag(from:snapPoint.start,to:CGPoint(x:0,y:0.02),tolerance:0.05)
        pointLineSnap.finishSketchDrag()
        precondition(pointLineSnap.document.sketchLinks?.contains(where:{$0.kind == .pointOnLine}) == true)
        precondition(abs(pointLineSnap.document.entities.first(where:{$0.id == snapPoint.id})!.start.y)<1e-7)

        let pointPointSnap=WorkspaceModel()
        let fixedSnapPoint=SketchEntity(tool:.point,start:.zero,end:.zero,relations:[.fixed])
        let movingSnapPoint=SketchEntity(tool:.point,start:CGPoint(x:1,y:0),end:CGPoint(x:1,y:0))
        pointPointSnap.document.sketchPlane = .front
        pointPointSnap.document.entities=[fixedSnapPoint,movingSnapPoint]
        pointPointSnap.enterSketchEditing()
        pointPointSnap.previewSketchDrag(from:movingSnapPoint.start,to:CGPoint(x:0.02,y:0),tolerance:0.05)
        pointPointSnap.finishSketchDrag()
        precondition(pointPointSnap.document.sketchLinks?.contains(where:{$0.kind == .coincident}) == true)
        precondition(hypot(
            pointPointSnap.document.entities.first(where:{$0.id == movingSnapPoint.id})!.start.x,
            pointPointSnap.document.entities.first(where:{$0.id == movingSnapPoint.id})!.start.y
        )<1e-7)

        let reversePointLineSnap=WorkspaceModel()
        let fixedPoint=SketchEntity(tool:.point,start:CGPoint(x:0,y:0),end:CGPoint(x:0,y:0),relations:[.fixed])
        let bodyLine=SketchEntity(tool:.line,start:CGPoint(x:-2,y:0.2),end:CGPoint(x:2,y:0.2))
        reversePointLineSnap.document.sketchPlane = .front
        reversePointLineSnap.document.entities=[fixedPoint,bodyLine]
        reversePointLineSnap.enterSketchEditing()
        reversePointLineSnap.previewSketchDrag(from:CGPoint(x:0,y:0.2),to:CGPoint(x:0,y:0.02),tolerance:0.05)
        reversePointLineSnap.finishSketchDrag()
        precondition(reversePointLineSnap.document.sketchLinks?.contains(where:{$0.kind == .pointOnLine}) == true)
        let reverseLine=reversePointLineSnap.document.entities.first(where:{$0.id == bodyLine.id})!
        precondition(abs(reverseLine.start.y)<1e-7 && abs(reverseLine.end.y)<1e-7)

        let circleLineSnap=WorkspaceModel()
        let tangentLine=SketchEntity(tool:.line,start:CGPoint(x:-2,y:0),end:CGPoint(x:2,y:0),relations:[.fixed])
        let tangentCircle=SketchEntity(tool:.circle,start:CGPoint(x:0,y:1),end:CGPoint(x:0.8,y:1))
        circleLineSnap.document.sketchPlane = .front
        circleLineSnap.document.entities=[tangentLine,tangentCircle]
        circleLineSnap.enterSketchEditing()
        circleLineSnap.previewSketchDrag(from:tangentCircle.end,to:CGPoint(x:1,y:1),tolerance:0.05)
        circleLineSnap.finishSketchDrag()
        precondition(circleLineSnap.document.sketchLinks?.contains(where:{$0.kind == .tangent}) == true)
        let tangentResult=circleLineSnap.document.entities.first(where:{$0.id == tangentCircle.id})!
        precondition(abs(hypot(tangentResult.end.x-tangentResult.start.x,tangentResult.end.y-tangentResult.start.y)-1)<1e-7)

        let lineCircleSnap=WorkspaceModel()
        let fixedCircle=SketchEntity(tool:.circle,start:.zero,end:CGPoint(x:1,y:0),relations:[.fixed])
        let movingLine=SketchEntity(tool:.line,start:CGPoint(x:-2,y:0.8),end:CGPoint(x:2,y:0.8))
        lineCircleSnap.document.sketchPlane = .front
        lineCircleSnap.document.entities=[fixedCircle,movingLine]
        lineCircleSnap.enterSketchEditing()
        lineCircleSnap.previewSketchDrag(from:CGPoint(x:0,y:0.8),to:CGPoint(x:0,y:1.02),tolerance:0.05)
        lineCircleSnap.finishSketchDrag()
        precondition(lineCircleSnap.document.sketchLinks?.contains(where:{$0.kind == .tangent}) == true)
        let movedLine=lineCircleSnap.document.entities.first(where:{$0.id == movingLine.id})!
        precondition(abs(abs(movedLine.start.y)-1)<1e-7)
        print("Relation matrix, concentric offset recognition, point-line coincidence and bidirectional tangent drag passed")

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
