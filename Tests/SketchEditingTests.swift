import Foundation

@main
struct SketchEditingTests {
    static func main() throws {
        func near(_ a: CGPoint, _ b: CGPoint) { precondition(hypot(a.x-b.x, a.y-b.y) < 1e-8) }
        let centeredLine = SketchConstruction.line(from: CGPoint(x: 2,y: 3),to: CGPoint(x: 5,y: 7),method: .midpoint)
        near(centeredLine.start,CGPoint(x: -1,y: -1)); near(centeredLine.end,CGPoint(x: 5,y: 7))
        near(CGPoint(x: (centeredLine.start.x+centeredLine.end.x)/2,y: (centeredLine.start.y+centeredLine.end.y)/2),CGPoint(x: 2,y: 3))
        let centerline = SketchConstruction.line(from: .zero,to: CGPoint(x: 1,y: 2),method: .centerline)
        precondition(centerline.isConstruction == true)
        let viewport = CGRect(x: 0,y: 0,width: 100,height: 80)
        let clippedHorizontal = SketchConstruction.clippedLine(from: CGPoint(x: 20,y: 30),to: CGPoint(x: 25,y: 30),in: viewport)!
        near(clippedHorizontal.0,CGPoint(x: 0,y: 30)); near(clippedHorizontal.1,CGPoint(x: 100,y: 30))
        let clippedVertical = SketchConstruction.clippedLine(from: CGPoint(x: 40,y: 20),to: CGPoint(x: 40,y: 25),in: viewport)!
        near(clippedVertical.0,CGPoint(x: 40,y: 0)); near(clippedVertical.1,CGPoint(x: 40,y: 80))
        let clippedDiagonal = SketchConstruction.clippedLine(from: CGPoint(x: 10,y: 10),to: CGPoint(x: 20,y: 20),in: viewport)!
        near(clippedDiagonal.0,.zero); near(clippedDiagonal.1,CGPoint(x: 80,y: 80))
        precondition(SketchConstruction.clippedLine(from: CGPoint(x: 0,y: 90),to: CGPoint(x: 1,y: 90),in: viewport) == nil)
        precondition(SketchConstruction.clippedLine(from: .zero,to: .zero,in: viewport) == nil)
        var line = SketchEntity(tool: .line, start: CGPoint(x: 1, y: 2), end: CGPoint(x: 3, y: 4))
        let moved = SketchEditing.drag(line, handle: .body, from: .zero, to: CGPoint(x: 5, y: 6))
        near(moved.start, CGPoint(x: 6, y: 8)); near(moved.end, CGPoint(x: 8, y: 10))
        precondition(SketchEditing.handle(at: line.start, entity: line, tolerance: 0.01) == .start)
        precondition(SketchEditing.handle(at: line.end, entity: line, tolerance: 0.01) == .end)
        line.relations = [.horizontal]
        let horizontal = SketchEditing.enforce(line)
        precondition(horizontal.end.y == horizontal.start.y)
        let dragged = SketchEditing.drag(horizontal, handle: .end, from: horizontal.end, to: CGPoint(x: 6, y: 7))
        near(dragged.end, CGPoint(x: 6, y: 2)); near(dragged.start, horizontal.start)
        let draggedStart = SketchEditing.drag(horizontal, handle: .start, from: horizontal.start, to: CGPoint(x: 0, y: 9))
        near(draggedStart.start, CGPoint(x: 0, y: 2))
        line.relations = [.vertical]
        let vertical = SketchEditing.enforce(line)
        let vd = SketchEditing.drag(vertical, handle: .end, from: vertical.end, to: CGPoint(x: 7, y: 8))
        near(vd.end, CGPoint(x: 1, y: 8))
        line.relations = [.fixed]
        for handle in [SketchEditing.Handle.body, .start, .end, .radius] {
            precondition(SketchEditing.drag(line, handle: handle, from: .zero, to: CGPoint(x: 9, y: 8)) == line)
        }
        let circle = SketchEntity(tool: .circle, start: CGPoint(x: 2, y: 3), end: CGPoint(x: 4, y: 3))
        let resized = SketchEditing.drag(circle, handle: .radius, from: circle.end, to: CGPoint(x: 2, y: 6))
        near(resized.start, circle.start); precondition(hypot(resized.end.x-resized.start.x, resized.end.y-resized.start.y) == 3)
        let shifted = SketchEditing.drag(circle, handle: .start, from: circle.start, to: CGPoint(x: 5, y: 7))
        near(shifted.start, CGPoint(x: 5, y: 7)); near(shifted.end, CGPoint(x: 7, y: 7))
        let rectangle = SketchConstruction.rectangle(from: CGPoint(x: 2, y: 3), to: CGPoint(x: 4, y: 7), method: .center)
        near(rectangle.start, CGPoint(x: 0, y: -1)); near(rectangle.end, CGPoint(x: 4, y: 7))
        let rotated = SketchConstruction.rectangle(through: .zero, CGPoint(x: 2,y: 2), CGPoint(x: 1,y: 3), method: .threePointCorner)!
        let rv = rotated.rectangleVertices
        near(rv[2], CGPoint(x: 1,y: 3)); near(rv[3], CGPoint(x: -1,y: 1))
        let ux = rv[1].x-rv[0].x, uy = rv[1].y-rv[0].y
        let vx = rv[3].x-rv[0].x, vy = rv[3].y-rv[0].y
        precondition(abs(ux*vx+uy*vy) < 1e-8)
        let centered = SketchConstruction.rectangle(through: CGPoint(x: 5,y: 6), CGPoint(x: 7,y: 8), CGPoint(x: 6,y: 9), method: .threePointCenter)!
        let cv = centered.rectangleVertices
        near(CGPoint(x: (cv[0].x+cv[2].x)/2,y: (cv[0].y+cv[2].y)/2), CGPoint(x: 5,y: 6))
        let parallelogram = SketchConstruction.rectangle(through: .zero, CGPoint(x: 3,y: 0), CGPoint(x: 4,y: 2), method: .parallelogram)!
        near(parallelogram.rectangleVertices[3], CGPoint(x: 1,y: 2))
        precondition(SketchConstruction.rectangle(through: .zero, CGPoint(x: 1,y: 1), CGPoint(x: 2,y: 2), method: .threePointCorner) == nil)
        let reshaped = SketchEditing.drag(rotated, handle: .corner(2), from: rv[2], to: CGPoint(x: 2,y: 5))
        let reshapedVertices = reshaped.rectangleVertices
        near(reshapedVertices[0], rv[0]); near(reshapedVertices[2], CGPoint(x: 2,y: 5))
        let ru = CGPoint(x: reshapedVertices[1].x-reshapedVertices[0].x,y: reshapedVertices[1].y-reshapedVertices[0].y)
        let rvect = CGPoint(x: reshapedVertices[3].x-reshapedVertices[0].x,y: reshapedVertices[3].y-reshapedVertices[0].y)
        precondition(abs(ru.x*rvect.x+ru.y*rvect.y) < 1e-8)
        let wider = SketchParameter.width.applying(6, to: rotated)!
        precondition(abs(SketchParameter.width.value(in: wider)-6) < 1e-8)
        precondition(abs(SketchParameter.height.value(in: wider)-SketchParameter.height.value(in: rotated)) < 1e-8)
        let turned = SketchParameter.angle.applying(30, to: rotated)!
        precondition(abs(SketchParameter.angle.value(in: turned)-30) < 1e-8)
        near(turned.start, rotated.start)
        let relocated = SketchParameter.startX.applying(4, to: rotated)!
        for (old,new) in zip(rotated.rectangleVertices,relocated.rectangleVertices) { near(new,CGPoint(x: old.x+4,y: old.y)) }
        let translated = SketchEditing.drag(rotated, handle: .body, from: .zero, to: CGPoint(x: 9,y: 8))
        for (old,new) in zip(rv,translated.rectangleVertices) { near(new,CGPoint(x: old.x+9,y: old.y+8)) }
        precondition(SketchPicking.hit(rv[3], entities: [rotated], tolerance: 0.01)?.entityID == rotated.id)
        let restoredRectangle = try JSONDecoder().decode(SketchEntity.self, from: JSONEncoder().encode(rotated))
        precondition(restoredRectangle == rotated)
        var regular = SketchEntity(tool: .polygon,start: CGPoint(x: 2,y: 3),end: CGPoint(x: 3,y: 3),polygonSideCount: 6,polygonCircleMode: .circumscribed)
        let regularVertices = regular.polygonVertices
        precondition(regularVertices.count == 6)
        for vertex in regularVertices { precondition(abs(hypot(vertex.x-2,vertex.y-3)-1) < 1e-8) }
        regular.polygonCircleMode = .inscribed
        let inside = regular.polygonVertices
        for i in inside.indices {
            let a = inside[i], b = inside[(i+1)%inside.count]
            let mid = CGPoint(x: (a.x+b.x)/2,y: (a.y+b.y)/2)
            precondition(abs(hypot(mid.x-2,mid.y-3)-1) < 1e-8)
        }
        let polygonResized = SketchEditing.drag(regular,handle: .polygonVertex(2),from: inside[2],to: CGPoint(x: 3,y: 5))
        near(polygonResized.polygonVertices[2],CGPoint(x: 3,y: 5))
        near(polygonResized.start,regular.start)
        let polygonShifted = SketchEditing.drag(regular,handle: .start,from: regular.start,to: CGPoint(x: 8,y: 9))
        for (before,after) in zip(regular.polygonVertices,polygonShifted.polygonVertices) { near(after,CGPoint(x: before.x+6,y: before.y+6)) }
        let polygonDiameter = SketchParameter.diameter.applying(8,to: regular)!
        precondition(abs(SketchParameter.diameter.value(in: polygonDiameter)-8) < 1e-8)
        regular.polygonSideCount = 40
        precondition(regular.polygonVertices.count == 40)
        let restoredPolygon = try JSONDecoder().decode(SketchEntity.self,from: JSONEncoder().encode(regular))
        precondition(restoredPolygon == regular)
        let a = CGPoint(x: 4, y: 3), b = CGPoint(x: 2, y: 5), c = CGPoint(x: 0, y: 3)
        let perimeter = SketchConstruction.circle(through: a, b, c)!
        near(perimeter.start, CGPoint(x: 2, y: 3))
        for point in [a,b,c] { precondition(abs(hypot(point.x-perimeter.start.x, point.y-perimeter.start.y)-2) < 1e-8) }
        precondition(SketchConstruction.circle(through: .zero, CGPoint(x: 1,y: 1), CGPoint(x: 2,y: 2)) == nil)
        precondition(SketchConstruction.circle(through: a,a,b) == nil)
        let larger = SketchParameter.radius.applying(5, to: circle)!
        near(larger.end, CGPoint(x: 7, y: 3))
        let recentered = SketchParameter.startX.applying(8, to: circle)!
        near(recentered.start, CGPoint(x: 8, y: 3)); near(recentered.end, CGPoint(x: 10, y: 3))
        precondition(SketchParameter.radius.applying(-1, to: circle) == nil)
        precondition(SketchParameter.length.applying(.infinity, to: line) == nil)
        precondition(SketchParameter.startX.applying(9, to: line) == nil)
        precondition(SketchParameter.angle.applying(45, to: horizontal) == nil)
        // Legacy entities have no added metadata; optional fields must decode.
        let legacy = """
        {"id":"00000000-0000-0000-0000-000000000001","tool":"直线","start":[1,2],"end":[3,4]}
        """
        let old = try JSONDecoder().decode(SketchEntity.self, from: Data(legacy.utf8))
        precondition(old.relations == nil && old.isConstruction == nil)
        line.isConstruction = true
        let roundTrip = try JSONDecoder().decode(SketchEntity.self, from: JSONEncoder().encode(line))
        precondition(roundTrip == line)
        print("Sketch editing: drag handles, fixed/horizontal/vertical relations, construction metadata, three-point circles, center rectangles and legacy JSON checks passed")
    }
}
