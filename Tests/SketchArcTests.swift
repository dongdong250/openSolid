import Foundation

@main
struct SketchArcTests {
    static func main() throws {
        func near(_ a: CGPoint, _ b: CGPoint) -> Bool { hypot(a.x-b.x,a.y-b.y) < 1e-8 }
        let arc = SketchArcGeometry.create(.zero, CGPoint(x: 2,y: 0), CGPoint(x: 0,y: 3), method: .center)!
        precondition(near(arc.arcEndPoint,CGPoint(x: 0,y: 2)))
        precondition(abs(arc.arcSweep - .pi/2) < 1e-8)
        precondition(SketchPicking.hit(CGPoint(x: sqrt(2),y: sqrt(2)),entities: [arc],tolerance: 0.01)?.entityID == arc.id)
        precondition(SketchPicking.hit(CGPoint(x: -2,y: 0),entities: [arc],tolerance: 0.01) == nil)
        let major = SketchArcGeometry.create(CGPoint(x: 1,y: 0), CGPoint(x: 0,y: 1), CGPoint(x: -1,y: 0), method: .threePoint)!
        precondition(abs(major.arcSweep + 3 * .pi/2) < 1e-8)
        precondition(near(major.arcEndPoint,CGPoint(x: 0,y: 1)))
        precondition(SketchArcGeometry.create(.zero,CGPoint(x: 1,y: 0),CGPoint(x: 2,y: 0),method: .threePoint) == nil)
        let moved = SketchEditing.drag(arc,handle: .start,from: .zero,to: CGPoint(x: 3,y: 4))
        precondition(near(moved.start,CGPoint(x: 3,y: 4)))
        precondition(near(moved.arcEndPoint,CGPoint(x: 3,y: 6)))
        let expanded = SketchEditing.drag(arc,handle: .radius,from: arc.end,to: CGPoint(x: 4,y: 0))
        precondition(abs(expanded.arcRadius-4) < 1e-8 && expanded.arcSweep == arc.arcSweep)
        let swept = SketchEditing.drag(arc,handle: .arcEnd,from: arc.arcEndPoint,to: CGPoint(x: -2,y: 0))
        precondition(abs(swept.arcSweep - .pi) < 1e-8)
        let decoded = try JSONDecoder().decode(SketchEntity.self,from: JSONEncoder().encode(major))
        precondition(decoded == major)
        let line = SketchEntity(tool: .line,start: CGPoint(x: -2,y: 0),end: .zero)
        let tangent = SketchArcGeometry.tangent(from: line,atEnd: true,to: CGPoint(x: 2,y: 2))!
        precondition(near(tangent.start,CGPoint(x: 0,y: 2)))
        precondition(near(tangent.arcEndPoint,CGPoint(x: 2,y: 2)))
        precondition(SketchArcGeometry.tangent(from: line,atEnd: true,to: CGPoint(x: 2,y: 0)) == nil)
        let backward = SketchArcGeometry.tangent(from: line,atEnd: false,to: CGPoint(x: -4,y: -2))!
        precondition(near(backward.arcEndPoint,CGPoint(x: -4,y: -2)))
        let chain = SketchArcGeometry.tangent(from: tangent,atEnd: true,to: CGPoint(x: 4,y: 4))!
        let original = [line,tangent,chain]
        var proposal = original
        proposal[0].start.y += 3; proposal[0].end.y += 3
        let solved = SketchRelationSolver.solve(original: original,proposed: proposal,links: [],drivingID: line.id)!
        precondition(near(solved[1].end,CGPoint(x: 0,y: 3)))
        precondition(near(solved[1].arcEndPoint,CGPoint(x: 2,y: 5)))
        precondition(near(solved[2].arcEndPoint,CGPoint(x: 4,y: 7)))
        var pinned = original; pinned[1].relations = [.fixed]
        var pinnedProposal = pinned; pinnedProposal[0] = proposal[0]
        precondition(SketchRelationSolver.solve(original: pinned,proposed: pinnedProposal,links: [],drivingID: line.id) == nil)
        var dangling = original; dangling[1].tangentAttachment?.sourceEntityID = UUID()
        precondition(SketchRelationSolver.solve(original: dangling,proposed: dangling,links: [],drivingID: nil) == nil)
        var cycle = original; cycle[1].tangentAttachment?.sourceEntityID = chain.id
        precondition(SketchRelationSolver.solve(original: cycle,proposed: cycle,links: [],drivingID: nil) == nil)
        var targetProposal = original
        targetProposal[1] = SketchEditing.drag(tangent,handle: .arcEnd,from: tangent.arcEndPoint,to: CGPoint(x: 2,y: 4))
        let targetSolved = SketchRelationSolver.solve(original: original,proposed: targetProposal,links: [],drivingID: tangent.id)!
        precondition(near(targetSolved[1].end,line.end))
        precondition(abs(targetSolved[1].start.x-line.end.x) < 1e-8)
        var rotatedProposal = original
        rotatedProposal[0].start = CGPoint(x: 0,y: -2)
        let rotated = SketchRelationSolver.solve(original: original,proposed: rotatedProposal,links: [],drivingID: line.id)!
        precondition(near(rotated[1].end,line.end))
        precondition(abs(rotated[1].start.y-line.end.y) < 1e-8)
        var invalid = original; invalid[1].arcSweepRadians = Double.infinity
        precondition(SketchRelationSolver.solve(original: invalid,proposed: invalid,links: [],drivingID: nil) == nil)
        let roundtrip = try JSONDecoder().decode([SketchEntity].self,from: JSONEncoder().encode(solved))
        precondition(roundtrip == solved)
        precondition(SketchRelationSolver.solve(original: roundtrip,proposed: roundtrip,links: [],drivingID: nil) == roundtrip)
        print("Arc tests passed: center and three-point construction, major sweep, picking, dragging, degeneracy, tangent chains, source rotation, fixed conflicts, dependency validation and persistence")
    }
}
