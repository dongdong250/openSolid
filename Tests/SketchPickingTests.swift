import Foundation

@main
struct SketchPickingTests {
    static func main() {
        let line = SketchEntity(tool: .line, start: CGPoint(x: 1, y: 1), end: CGPoint(x: 3, y: 1))
        let rectangle = SketchEntity(tool: .rectangle, start: CGPoint(x: 4, y: 4), end: CGPoint(x: 6, y: 6))
        let circle = SketchEntity(tool: .circle, start: CGPoint(x: 8, y: 8), end: CGPoint(x: 9, y: 8))
        let polygon = SketchEntity(tool: .polygon, start: CGPoint(x: 10, y: 10), end: CGPoint(x: 12, y: 12), polygonSideCount: 5)
        let entities = [line, rectangle, circle, polygon]
        func check(_ cursor: CGPoint, _ expected: CGPoint, _ id: UUID?) {
            guard let hit = SketchPicking.hit(cursor, entities: entities, tolerance: 0.05) else { fatalError("Missing hit") }
            precondition(hypot(hit.point.x-expected.x, hit.point.y-expected.y) < 0.000001)
            precondition(hit.entityID == id)
        }
        check(CGPoint(x: 0.01, y: 0.02), .zero, nil)
        check(CGPoint(x: 1.02, y: 1.01), line.start, line.id)
        check(CGPoint(x: 2.01, y: 1.02), CGPoint(x: 2, y: 1), line.id)
        check(CGPoint(x: 2.4, y: 1.02), CGPoint(x: 2.4, y: 1), line.id)
        check(CGPoint(x: 6.01, y: 4.02), CGPoint(x: 6, y: 4), rectangle.id)
        precondition(SketchPicking.hit(CGPoint(x: 8.02,y: 8.01),entities:entities,tolerance:0.05)?.entityID != circle.id)
        let revealedCenter=SketchPicking.hit(
            CGPoint(x:8.02,y:8.01),
            entities:entities,
            tolerance:0.05,
            revealedCircleCenters:Set([circle.id])
        )
        precondition(revealedCenter?.entityID == circle.id)
        precondition(hypot((revealedCenter?.point.x ?? 0)-circle.start.x,(revealedCenter?.point.y ?? 0)-circle.start.y)<1e-8)
        check(CGPoint(x: 9.02, y: 8.01), circle.end, circle.id)
        check(polygon.polygonVertices[0], polygon.polygonVertices[0], polygon.id)
        precondition(SketchPicking.hit(CGPoint(x: 20, y: 20), entities: entities, tolerance: 0.05) == nil)
        precondition(SketchPicking.hit(CGPoint(x: 1.06, y: 1.06), entities: [line], tolerance: 0.05) == nil)
        let centeredCircle = SketchEntity(tool: .circle,start: .zero,end: CGPoint(x: 1,y: 0))
        precondition(SketchPicking.hit(.zero,entities:[centeredCircle],tolerance:0.05)?.entityID != centeredCircle.id)
        precondition(
            SketchPicking.hit(
                .zero,
                entities:[centeredCircle],
                tolerance:0.05,
                revealedCircleCenters:Set([centeredCircle.id])
            )?.entityID == centeredCircle.id
        )
        var infinite = line; infinite.isInfinite = true
        precondition(SketchPicking.hit(CGPoint(x: 9,y: 1),entities: [infinite],tolerance: 0.05)?.entityID == infinite.id)
        precondition(SketchPicking.hit(CGPoint(x: 9,y: 1),entities: [line],tolerance: 0.05) == nil)
        let infiniteDiagonal = SketchEntity(tool: .line,start: CGPoint(x: 1,y: 1),end: CGPoint(x: 2,y: 2),isInfinite: true)
        precondition(SketchPicking.hit(.zero,entities: [infiniteDiagonal],tolerance: 0.05)?.entityID == infiniteDiagonal.id)
        print("16 sketch picking checks passed, including hidden/revealed circle centers")
    }
}
