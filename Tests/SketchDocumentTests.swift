import Foundation

@main
struct SketchDocumentTests {
    static func main() throws {
        let first=SketchEntity(tool:.rectangle,start:.zero,end:CGPoint(x:2,y:1))
        var document=CADDocument()
        document.sketchPlane = .front
        document.entities=[first]
        document.extrusion=ExtrusionFeature(sourceEntityID:first.id,depth:1)
        let original=document.sketches[0].id
        document.createSketch(on:.top)
        let second=SketchEntity(tool:.circle,start:CGPoint(x:3,y:4),end:CGPoint(x:4,y:4))
        document.entities=[second]
        let secondID=document.activeSketchID!
        precondition(document.sketches.count == 2)
        precondition(document.sketch(containing:first.id)?.plane == .front)
        document.activateSketch(original)
        precondition(document.entities == [first])
        document.activateSketch(secondID)
        precondition(document.entities == [second])
        let restored=try JSONDecoder().decode(CADDocument.self,from:JSONEncoder().encode(document))
        precondition(restored == document)
        let legacy=try JSONDecoder().decode(CADDocument.self,from:Data("{\"formatVersion\":1,\"name\":\"旧零件\",\"sketchPlane\":\"前视基准面\",\"entities\":[]}".utf8))
        precondition(legacy.sketches.count == 1)
        let support=SketchSupport(origin:CADPoint3D(x:0,y:2,z:0),u:CADPoint3D(x:1,y:0,z:0),v:CADPoint3D(x:0,y:0,z:1),normal:CADPoint3D(x:0,y:1,z:0))
        precondition(support.local(CADPoint3D(x:3,y:2,z:4)) == CGPoint(x:3,y:4))
        document.createSketch(on:.front,support:support)
        let faceRestored=try JSONDecoder().decode(CADDocument.self,from:JSONEncoder().encode(document))
        precondition(faceRestored.sketchSupport == support && faceRestored.sketches.count == 3)

        let a=SketchEntity(tool:.line,start:.zero,end:CGPoint(x:3,y:0))
        for angle in [Double.pi/3,Double.pi/2,2*Double.pi/3] {
            let b=SketchEntity(tool:.line,start:.zero,end:CGPoint(x:3*cos(angle),y:3*sin(angle)))
            let result=SketchCornerGeometry.create(first:a,second:b,corner:.zero,size:0.2,fillet:true)!
            let arc=result.2
            precondition(abs(arc.arcRadius-0.2)<1e-8)
            precondition(hypot(result.0.start.x-arc.end.x,result.0.start.y-arc.end.y)<1e-8)
            precondition(hypot(result.1.start.x-arc.arcEndPoint.x,result.1.start.y-arc.arcEndPoint.y)<1e-8)
            let radial=CGPoint(x:arc.end.x-arc.start.x,y:arc.end.y-arc.start.y)
            precondition(abs(radial.x)<1e-8) // first neighbor is horizontal
            let reversed=SketchCornerGeometry.create(first:SketchEntity(tool:.line,start:a.end,end:a.start),second:SketchEntity(tool:.line,start:b.end,end:b.start),corner:.zero,size:0.2,fillet:true)!
            precondition(hypot(reversed.0.end.x-result.0.start.x,reversed.0.end.y-result.0.start.y)<1e-8)
        }
        precondition(SketchCornerGeometry.create(first:a,second:SketchEntity(tool:.line,start:.zero,end:CGPoint(x:0,y:3)),corner:.zero,size:4,fillet:true) == nil)
        print("Sketch document and corner geometry tests passed")
    }
}
