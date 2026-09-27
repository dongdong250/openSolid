import Foundation

@main
struct SketchRelationTests {
    static func main() throws {
        func near(_ a: CGPoint,_ b: CGPoint) { if hypot(a.x-b.x,a.y-b.y) >= 1e-8 { fatalError("Expected \(b), got \(a)") } }
        let first = SketchEntity(tool: .line,start: CGPoint(x: 1,y: 1),end: CGPoint(x: 3,y: 1),relations: [.horizontal])
        let second = SketchEntity(tool: .line,start: first.end,end: CGPoint(x: 3,y: 4),relations: [.vertical])
        let circle = SketchEntity(tool: .circle,start: second.end,end: CGPoint(x: 4,y: 4))
        func point(_ entity: SketchEntity,_ position: SketchPointReference.Position) -> SketchPointReference { SketchPointReference(entityID: entity.id,position: position) }
        let join = SketchLink(kind: .coincident,first: point(first,.end),second: point(second,.start))
        let center = SketchLink(kind: .coincident,first: point(second,.end),second: point(circle,.start))
        let original = [first,second,circle]
        var proposed = original
        proposed[0] = SketchEditing.drag(first,handle: .end,from: first.end,to: CGPoint(x: 6,y: 3))
        let solved = SketchRelationSolver.solve(original: original,proposed: proposed,links: [join,center],drivingID: first.id)!
        near(solved[0].end,CGPoint(x: 6,y: 1)); near(solved[1].start,solved[0].end)
        near(solved[1].end,CGPoint(x: 6,y: 4)); near(solved[2].start,solved[1].end)
        near(solved[2].end,CGPoint(x: 7,y: 4))
        // Identical inputs must produce identical results across repeated frames.
        precondition(SketchRelationSolver.solve(original: original,proposed: proposed,links: [center,join],drivingID: first.id) == solved)
        let horizontal = SketchLink(kind: .horizontal,first: point(first,.start),second: point(circle,.start))
        let aligned = SketchRelationSolver.solve(original: original,proposed: original,links: [horizontal],drivingID: first.id)!
        near(aligned[2].start,CGPoint(x: 3,y: 1)); near(aligned[2].end,CGPoint(x: 4,y: 1))
        var locked = original
        locked[2].relations = [.fixed]
        var lockedProposal = locked; lockedProposal[0] = proposed[0]
        let stopped = SketchRelationSolver.solve(original: locked,proposed: lockedProposal,links: [join,center],drivingID: first.id)!
        near(stopped[0].end,first.end); precondition(stopped[2] == locked[2])
        // Conflicting fixed centers reject the relation rather than moving either.
        var other = circle; other.id = UUID(); other.start.x += 2; other.end.x += 2; other.relations = [.fixed]
        let fixedLink = SketchLink(kind: .coincident,first: point(locked[2],.start),second: point(other,.start))
        precondition(SketchRelationSolver.solve(original: [locked[2],other],proposed: [locked[2],other],links: [fixedLink],drivingID: other.id) == nil)
        var fixedProposal = original; fixedProposal[0].relations = [.horizontal,.fixed]
        let newlyFixed = SketchRelationSolver.solve(original: original,proposed: fixedProposal,links: [join],drivingID: first.id)!
        precondition(newlyFixed[0].relations == [.horizontal,.fixed])
        var freed = newlyFixed; freed[0].relations = [.horizontal]
        freed[0] = SketchEditing.drag(freed[0],handle: .body,from: .zero,to: CGPoint(x: 2,y: 2))
        let unlocked = SketchRelationSolver.solve(original: newlyFixed,proposed: freed,links: [join],drivingID: first.id)!
        near(unlocked[0].start,CGPoint(x: 3,y: 3))
        let invalid = SketchLink(kind: .coincident,first: point(first,.start),second: SketchPointReference(entityID: UUID(),position: .start))
        precondition(SketchRelationSolver.solve(original: original,proposed: original,links: [invalid],drivingID: nil) == nil)
        let invalidCenter = SketchLink(kind: .coincident,first: point(first,.start),second: point(circle,.end))
        precondition(SketchRelationSolver.solve(original: original,proposed: original,links: [invalidCenter],drivingID: nil) == nil)
        var reference = first; reference.relations = [.fixed]
        var follower = SketchEntity(tool: .line,start: CGPoint(x: 4,y: 2),end: CGPoint(x: 5,y: 4))
        let parallel = SketchLink(kind: .parallel,first: point(reference,.start),second: point(follower,.start))
        let perpendicular = SketchLink(kind: .perpendicular,first: point(reference,.start),second: point(follower,.start))
        let sameLength = SketchLink(kind: .equal,first: point(reference,.start),second: point(follower,.start))
        func relationSolve(_ links: [SketchLink]) -> [SketchEntity]? {
            SketchRelationSolver.solve(original: [reference,follower],proposed: [reference,follower],links: links,drivingID: reference.id)
        }
        let parallelResult = relationSolve([parallel,sameLength])!
        precondition(abs(parallelResult[1].end.y-parallelResult[1].start.y) < 1e-7)
        precondition(abs(hypot(parallelResult[1].end.x-parallelResult[1].start.x,parallelResult[1].end.y-parallelResult[1].start.y)-2) < 1e-7)
        precondition(parallelResult[0] == reference)
        let perpendicularResult = relationSolve([perpendicular])!
        precondition(abs(perpendicularResult[1].end.x-perpendicularResult[1].start.x) < 1e-7)
        precondition(relationSolve([parallel,perpendicular]) == nil)
        follower.relations = [.fixed]
        precondition(relationSolve([parallel]) == nil)
        var circleReference = circle; circleReference.relations = [.fixed]
        var circleFollower = circle; circleFollower.id = UUID(); circleFollower.start = CGPoint(x: 8,y: 3); circleFollower.end = CGPoint(x: 11,y: 3)
        let equalRadius = SketchLink(kind: .equal,first: point(circleReference,.start),second: point(circleFollower,.start))
        let circles = SketchRelationSolver.solve(original: [circleReference,circleFollower],proposed: [circleReference,circleFollower],links: [equalRadius],drivingID: circleReference.id)!
        precondition(abs(hypot(circles[1].end.x-circles[1].start.x,circles[1].end.y-circles[1].start.y)-1) < 1e-7)
        precondition(circles[0] == circleReference)
        let incompatible = SketchLink(kind: .parallel,first: point(first,.start),second: point(circle,.start))
        precondition(SketchRelationSolver.solve(original: original,proposed: original,links: [incompatible],drivingID: first.id) == nil)
        let tangentLine = SketchEntity(tool: .line,start: CGPoint(x: 1,y: 7),end: CGPoint(x: 5,y: 7),relations: [.horizontal])
        let tangent = SketchLink(kind: .tangent,first: point(tangentLine,.start),second: point(circleReference,.start))
        let tangentResult = SketchRelationSolver.solve(original: [tangentLine,circleReference],proposed: [tangentLine,circleReference],links: [tangent],drivingID: circleReference.id)!
        precondition(abs(abs(tangentResult[0].start.y-circleReference.start.y)-1) < 1e-7)
        precondition(tangentResult[1] == circleReference)
        let circleTangent = SketchLink(kind: .tangent,first: point(circleReference,.start),second: point(circleFollower,.start))
        let tangentCircles = SketchRelationSolver.solve(original: [circleReference,circleFollower],proposed: [circleReference,circleFollower],links: [circleTangent],drivingID: circleReference.id)!
        let r0 = hypot(tangentCircles[0].end.x-tangentCircles[0].start.x,tangentCircles[0].end.y-tangentCircles[0].start.y)
        let r1 = hypot(tangentCircles[1].end.x-tangentCircles[1].start.x,tangentCircles[1].end.y-tangentCircles[1].start.y)
        precondition(abs(hypot(tangentCircles[0].start.x-tangentCircles[1].start.x,tangentCircles[0].start.y-tangentCircles[1].start.y)-r0-r1) < 1e-7)
        let internalLink = SketchLink(kind: .internalTangent,first: point(circleReference,.start),second: point(circleFollower,.start))
        let inside = SketchRelationSolver.solve(original: [circleReference,circleFollower],proposed: [circleReference,circleFollower],links: [internalLink],drivingID: circleReference.id)!
        let innerDistance = hypot(inside[0].start.x-inside[1].start.x,inside[0].start.y-inside[1].start.y)
        let innerR0 = hypot(inside[0].end.x-inside[0].start.x,inside[0].end.y-inside[0].start.y)
        let innerR1 = hypot(inside[1].end.x-inside[1].start.x,inside[1].end.y-inside[1].start.y)
        precondition(abs(innerDistance-abs(innerR0-innerR1)) < 1e-7)
        let thirdCircle = SketchEntity(tool: .circle,start: follower.end,end: CGPoint(x: follower.end.x+2,y: follower.end.y))
        let followingLink = SketchLink(kind: .coincident,first: point(follower,.end),second: point(thirdCircle,.start))
        follower.relations = nil
        let following = SketchRelationSolver.solve(original: [reference,follower,thirdCircle],proposed: [reference,follower,thirdCircle],links: [parallel,followingLink],drivingID: reference.id)!
        near(following[1].end,following[2].start)
        precondition(abs(hypot(following[2].end.x-following[2].start.x,following[2].end.y-following[2].start.y)-2) < 1e-7)
        var freeReference = reference; freeReference.relations = nil
        let parallelBefore = SketchRelationSolver.solve(original: [freeReference,follower],proposed: [freeReference,follower],links: [parallel],drivingID: freeReference.id)!
        var parallelDrag = parallelBefore
        parallelDrag[0] = SketchEditing.drag(parallelBefore[0],handle: .end,from: parallelBefore[0].end,to: CGPoint(x: 4,y: 3))
        let parallelAfter = SketchRelationSolver.solve(original: parallelBefore,proposed: parallelDrag,links: [parallel],drivingID: freeReference.id)!
        let da = CGPoint(x: parallelAfter[0].end.x-parallelAfter[0].start.x,y: parallelAfter[0].end.y-parallelAfter[0].start.y)
        let db = CGPoint(x: parallelAfter[1].end.x-parallelAfter[1].start.x,y: parallelAfter[1].end.y-parallelAfter[1].start.y)
        precondition(abs((da.x*db.y-da.y*db.x)/(hypot(da.x,da.y)*hypot(db.x,db.y))) < 1e-7)
        var radiusBefore = circles; radiusBefore[0].relations = nil
        var radiusDrag = radiusBefore
        radiusDrag[0] = SketchEditing.drag(radiusBefore[0],handle: .radius,from: radiusBefore[0].end,to: CGPoint(x: radiusBefore[0].start.x+2,y: radiusBefore[0].start.y))
        let radiusAfter = SketchRelationSolver.solve(original: radiusBefore,proposed: radiusDrag,links: [equalRadius],drivingID: circleReference.id)!
        let ra = hypot(radiusAfter[0].end.x-radiusAfter[0].start.x,radiusAfter[0].end.y-radiusAfter[0].start.y)
        let rb = hypot(radiusAfter[1].end.x-radiusAfter[1].start.x,radiusAfter[1].end.y-radiusAfter[1].start.y)
        precondition(abs(ra-rb) < 1e-7 && abs(ra-2) < 0.001)
        let midpoint = SketchLink(kind: .midpoint,first: point(circle,.start),second: point(reference,.start))
        let midpointBefore = SketchRelationSolver.solve(original: [circle,reference],proposed: [circle,reference],links: [midpoint],drivingID: reference.id)!
        near(midpointBefore[0].start,CGPoint(x: 2,y: 1))
        precondition(abs(hypot(midpointBefore[0].end.x-midpointBefore[0].start.x,midpointBefore[0].end.y-midpointBefore[0].start.y)-1) < 1e-7)
        var midpointFree = midpointBefore; midpointFree[1].relations = nil
        var midpointDrag = midpointFree
        midpointDrag[1] = SketchEditing.drag(midpointFree[1],handle: .end,from: midpointFree[1].end,to: CGPoint(x: 7,y: 5))
        let midpointAfter = SketchRelationSolver.solve(original: midpointFree,proposed: midpointDrag,links: [midpoint],drivingID: reference.id)!
        near(midpointAfter[0].start,CGPoint(x: (midpointAfter[1].start.x+midpointAfter[1].end.x)/2,y: (midpointAfter[1].start.y+midpointAfter[1].end.y)/2))
        precondition(abs(hypot(midpointAfter[0].end.x-midpointAfter[0].start.x,midpointAfter[0].end.y-midpointAfter[0].start.y)-1) < 1e-7)
        let endpointLine = SketchEntity(tool: .line,start: CGPoint(x: 4,y: 3),end: CGPoint(x: 6,y: 8))
        let endMidpoint = SketchLink(kind: .midpoint,first: point(endpointLine,.end),second: point(reference,.start))
        let midpointEndpoint = SketchRelationSolver.solve(original: [endpointLine,reference],proposed: [endpointLine,reference],links: [endMidpoint],drivingID: reference.id)!
        near(midpointEndpoint[0].end,CGPoint(x: 2,y: 1))
        let onLine = SketchLink(kind: .pointOnLine,first: point(circle,.start),second: point(reference,.start))
        let linePoint = SketchRelationSolver.solve(original: [circle,reference],proposed: [circle,reference],links: [onLine],drivingID: reference.id)!
        precondition(abs(linePoint[0].start.y-1) < 1e-7)
        let onCircle = SketchLink(kind: .pointOnCircle,first: point(endpointLine,.end),second: point(circleReference,.start))
        let circlePoint = SketchRelationSolver.solve(original: [endpointLine,circleReference],proposed: [endpointLine,circleReference],links: [onCircle],drivingID: circleReference.id)!
        precondition(abs(hypot(circlePoint[0].end.x-circleReference.start.x,circlePoint[0].end.y-circleReference.start.y)-1) < 1e-7)
        precondition(circlePoint[1] == circleReference)
        var sizedLine = first; sizedLine.drivingSize = 2
        var lengthDrag = [sizedLine]
        lengthDrag[0] = SketchEditing.drag(sizedLine,handle: .end,from: sizedLine.end,to: CGPoint(x: 8,y: 4))
        let lengthLocked = SketchRelationSolver.solve(original: [sizedLine],proposed: lengthDrag,links: [],drivingID: sizedLine.id)!
        precondition(abs(hypot(lengthLocked[0].end.x-lengthLocked[0].start.x,lengthLocked[0].end.y-lengthLocked[0].start.y)-2) < 1e-8)
        precondition(abs(lengthLocked[0].end.y-lengthLocked[0].start.y) < 1e-8)
        var sizedCircle = circle; sizedCircle.drivingSize = 1
        var sizeDrag = [sizedCircle]
        sizeDrag[0] = SketchEditing.drag(sizedCircle,handle: .radius,from: sizedCircle.end,to: CGPoint(x: 6,y: 4))
        let radiusLocked = SketchRelationSolver.solve(original: [sizedCircle],proposed: sizeDrag,links: [],drivingID: sizedCircle.id)!
        precondition(abs(hypot(radiusLocked[0].end.x-radiusLocked[0].start.x,radiusLocked[0].end.y-radiusLocked[0].start.y)-1) < 1e-8)
        var conflictingSize = reference; conflictingSize.drivingSize = 7
        precondition(SketchRelationSolver.solve(original: [reference],proposed: [conflictingSize],links: [],drivingID: reference.id) == nil)
        var resizedDimension = sizedLine; resizedDimension.drivingSize = 4
        resizedDimension = SketchParameter.length.applying(4,to: resizedDimension)!
        let updatedDimension = SketchRelationSolver.solve(original: [sizedLine],proposed: [resizedDimension],links: [],drivingID: sizedLine.id)!
        precondition(abs(hypot(updatedDimension[0].end.x-updatedDimension[0].start.x,updatedDimension[0].end.y-updatedDimension[0].start.y)-4) < 1e-8)
        var removedDimension = sizedLine; removedDimension.drivingSize = nil
        removedDimension = SketchEditing.drag(removedDimension,handle: .end,from: removedDimension.end,to: CGPoint(x: 6,y: 1))
        let unrestricted = SketchRelationSolver.solve(original: [sizedLine],proposed: [removedDimension],links: [],drivingID: sizedLine.id)!
        near(unrestricted[0].end,CGPoint(x: 6,y: 1))
        var dimensionDocument = CADDocument(); dimensionDocument.entities = [sizedLine,sizedCircle]
        precondition(tryDecode(dimensionDocument) == dimensionDocument)
        precondition(SketchRelationSolver.solve(original: dimensionDocument.entities,proposed: dimensionDocument.entities,links: [],drivingID: nil) == dimensionDocument.entities)
        var invalidDimension = sizedLine; invalidDimension.drivingSize = -1
        precondition(SketchRelationSolver.solve(original: [invalidDimension],proposed: [invalidDimension],links: [],drivingID: nil) == nil)
        var document = CADDocument(); document.entities = solved; document.sketchLinks = [join,center]
        precondition(tryDecode(document) == document)
        precondition(SketchRelationSolver.solve(original: [],proposed: [],links: [],drivingID: nil) == [])
        print("Sketch relation tests passed: point chains, fixed anchors, parallel/perpendicular, equal length/radius, tangency, midpoints, points on lines/circles, driving dimensions, conflicts and persistence")
    }
    static func tryDecode(_ document: CADDocument) -> CADDocument {
        try! JSONDecoder().decode(CADDocument.self,from: JSONEncoder().encode(document))
    }
}
