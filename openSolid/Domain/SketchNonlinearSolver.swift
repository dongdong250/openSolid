import Foundation
import CoreGraphics

/// Damped least-squares over coordinate groups already satisfying point relations.
/// Fixed groups are excluded from the unknowns; a failed solve never changes the document.
enum SketchNonlinearSolver {
    static func supports(_ kind: SketchLink.Kind, first: SketchEntity, second: SketchEntity) -> Bool {
        switch kind {
        case .pointOnCircle: second.tool == .circle && (first.tool == .point || first.tool == .line || first.tool == .circle || first.polygonCircleMode != nil)
        case .midpoint, .pointOnLine: second.tool == .line && (first.tool == .point || first.tool == .line || first.tool == .circle || first.polygonCircleMode != nil)
        case .parallel, .perpendicular: first.tool == .line && second.tool == .line
        case .equal: (first.tool == .line && second.tool == .line) || (first.tool == .circle && second.tool == .circle)
        case .concentric, .internalTangent: first.tool == .circle && second.tool == .circle
        case .tangent: (first.tool == .circle && second.tool == .circle) || (first.tool == .line && second.tool == .circle) || (first.tool == .circle && second.tool == .line)
        default: true
        }
    }

    static func solve(entities: [SketchEntity], groups: [[Int]], links: [SketchLink], drivingID: UUID?) -> [SketchEntity]? {
        let coordinates = entities.flatMap { [Double($0.start.x),Double($0.start.y),Double($0.end.x),Double($0.end.y)] }
        let circleAxisAnchors = entities.indices.flatMap { index -> [(Int, Int)] in
            guard entities[index].tool == .circle else { return [] }
            var axes: [(Int,Int)] = []
            if (entities[index].relations ?? []).contains(.vertical) { axes.append((index,0)) }
            if (entities[index].relations ?? []).contains(.horizontal) { axes.append((index,1)) }
            return axes
        }
        let nonlinear = links.filter { !$0.kind.isPointRelation }
        var pairs: [(SketchLink.Kind,Int,Int,Double)] = []
        func direction(_ values: [Double], _ index: Int) -> Double { atan2(values[index*4+3]-values[index*4+1],values[index*4+2]-values[index*4]) }
        for link in nonlinear {
            guard let a = entities.firstIndex(where: { $0.id == link.first.entityID }),
                  let b = entities.firstIndex(where: { $0.id == link.second.entityID }),
                  a != b, supports(link.kind,first: entities[a],second: entities[b]) else { return nil }
            let angle = direction(coordinates,b)-direction(coordinates,a)
            let offset = link.kind == .perpendicular ? Double.pi/2 : 0
            let target = offset+((angle-offset)/Double.pi).rounded()*Double.pi
            if link.kind == .midpoint || link.kind == .pointOnLine || link.kind == .pointOnCircle {
                pairs.append((link.kind,a,b,link.first.position == .end ? 2 : 0))
            } else if link.kind == .tangent && entities[a].tool != entities[b].tool {
                let line = entities[a].tool == .line ? a : b
                let circle = entities[a].tool == .circle ? a : b
                let dx = coordinates[line*4+2]-coordinates[line*4], dy = coordinates[line*4+3]-coordinates[line*4+1]
                let side = dx*(coordinates[circle*4+1]-coordinates[line*4+1])-dy*(coordinates[circle*4]-coordinates[line*4])
                pairs.append((link.kind,a,b,side < 0 ? -1 : 1))
            } else { pairs.append((link.kind,a,b,target)) }
        }
        let dimensions = entities.indices.filter { entities[$0].drivingSize != nil }
        guard dimensions.allSatisfy({ index in
            let value = entities[index].drivingSize!
            return value.isFinite && value > 1e-8 && ((entities[index].tool == .line && entities[index].isInfinite != true) || entities[index].tool == .circle)
        }) else { return nil }
        var active = Set(pairs.flatMap { [$0.1,$0.2] }).union(dimensions)
        var changed = true
        while changed {
            changed = false
            for group in groups where group.contains(where: { active.contains($0/4) }) {
                for slot in group where !active.contains(slot/4) { active.insert(slot/4); changed = true }
            }
        }
        let radiusEntities = Set(pairs.filter { $0.0 == .equal || $0.0 == .tangent || $0.0 == .internalTangent }.flatMap { [$0.1,$0.2] })
        let preservedRadii = active.filter { index in
            (entities[index].tool == .circle || entities[index].polygonCircleMode != nil) && !radiusEntities.contains(index) && entities[index].drivingSize == nil
        }.sorted()
        let free = groups.filter { group in
            group.contains { active.contains($0/4) } && !group.contains { (entities[$0/4].relations ?? []).contains(.fixed) }
        }
        var variables = free.map { coordinates[$0[0]] }
        let target = variables
        let weights = free.map { group in group.contains { entities[$0/4].id == drivingID } ? 1e-3 : 1e-5 }
        func expand(_ input: [Double]) -> [Double] {
            var values = coordinates
            for (index,group) in free.enumerated() { for slot in group { values[slot] = input[index] } }
            return values
        }
        func hardResidual(_ input: [Double]) -> [Double] {
            let values = expand(input)
            var output: [Double] = []
            for (entity,axis) in circleAxisAnchors { output.append(values[entity*4+axis]) }
            for (kind,a,b,angle) in pairs {
                let ax = values[a*4+2]-values[a*4], ay = values[a*4+3]-values[a*4+1]
                let bx = values[b*4+2]-values[b*4], by = values[b*4+3]-values[b*4+1]
                let al = hypot(ax,ay), bl = hypot(bx,by)
                guard (al > 1e-9 || entities[a].tool == .point), bl > 1e-9 else { return [1e20] }
                if kind == .midpoint {
                    let slot = a*4+Int(angle)
                    output.append(values[slot]-(values[b*4]+values[b*4+2])/2)
                    output.append(values[slot+1]-(values[b*4+1]+values[b*4+3])/2)
                } else if kind == .pointOnLine {
                    let slot = a*4+Int(angle)
                    let px = values[slot]-values[b*4], py = values[slot+1]-values[b*4+1]
                    output.append((bx*py-by*px)/bl)
                } else if kind == .pointOnCircle {
                    let slot = a*4+Int(angle)
                    output.append(hypot(values[slot]-values[b*4],values[slot+1]-values[b*4+1])-bl)
                } else if kind == .tangent || kind == .internalTangent {
                    if entities[a].tool == .circle && entities[b].tool == .circle {
                        let distance = hypot(values[a*4]-values[b*4],values[a*4+1]-values[b*4+1])
                        output.append(distance-(kind == .internalTangent ? abs(al-bl) : al+bl))
                    } else {
                        let line = entities[a].tool == .line ? a : b
                        let circle = entities[a].tool == .circle ? a : b
                        let dx = values[line*4+2]-values[line*4], dy = values[line*4+3]-values[line*4+1]
                        let distance = (dx*(values[circle*4+1]-values[line*4+1])-dy*(values[circle*4]-values[line*4]))/hypot(dx,dy)
                        let radius = circle == a ? al : bl
                        output.append(distance-angle*radius)
                    }
                } else if kind == .equal { output.append(al-bl) }
                else {
                    let delta = direction(values,b)-direction(values,a)-angle
                    output.append(atan2(sin(delta),cos(delta)))
                }
            }
            for index in dimensions {
                output.append(1000*(hypot(values[index*4+2]-values[index*4],values[index*4+3]-values[index*4+1])-entities[index].drivingSize!))
            }
            for index in preservedRadii {
                output.append(values[index*4+2]-values[index*4]-(coordinates[index*4+2]-coordinates[index*4]))
                output.append(values[index*4+3]-values[index*4+1]-(coordinates[index*4+3]-coordinates[index*4+1]))
            }
            return output
        }
        func residual(_ input: [Double]) -> [Double] {
            hardResidual(input)+input.indices.map { (input[$0]-target[$0])*weights[$0] }
        }
        func cost(_ residual: [Double]) -> Double { residual.reduce(0) { $0+$1*$1 } }
        var damping = 1e-6
        for _ in 0..<80 {
            let hard = hardResidual(variables)
            if variables.isEmpty {
                guard hard.allSatisfy({ abs($0) < 1e-8 }) else { return nil }
                break
            }
            let base = residual(variables)
            if cost(base) < 1e-20 { break }
            let dimension = variables.count
            var columns: [[Double]] = []
            for column in 0..<dimension {
                let step = 1e-6*max(1,abs(variables[column]))
                var upper = variables, lower = variables
                upper[column] += step; lower[column] -= step
                let up = residual(upper), down = residual(lower)
                guard up.count == base.count, down.count == base.count else { return nil }
                columns.append(zip(up,down).map { ($0-$1)/(2*step) })
            }
            var matrix = Array(repeating: Array(repeating: 0.0,count: dimension),count: dimension)
            var rhs = Array(repeating: 0.0,count: dimension)
            for row in 0..<dimension {
                rhs[row] = -zip(columns[row],base).reduce(0) { $0+$1.0*$1.1 }
                for col in 0..<dimension {
                    matrix[row][col] = zip(columns[row],columns[col]).reduce(0) { $0+$1.0*$1.1 }
                }
                matrix[row][row] += damping
            }
            guard let delta = solveLinear(matrix,rhs) else { return nil }
            let candidate = zip(variables,delta).map(+)
            if candidate.allSatisfy(\.isFinite), cost(residual(candidate)) < cost(base) {
                variables = candidate
                if delta.allSatisfy({ abs($0) < 1e-10 }) && hardResidual(variables).allSatisfy({ abs($0) < 1e-8 }) { break }
                damping = max(1e-12,damping/4)
            } else { damping = min(1e12,damping*10) }
        }
        guard hardResidual(variables).allSatisfy({ abs($0) < 1e-7 }) else { return nil }
        let values = expand(variables)
        for (kind,a,b,_) in pairs where kind == .internalTangent {
            let r0 = hypot(values[a*4+2]-values[a*4],values[a*4+3]-values[a*4+1])
            let r1 = hypot(values[b*4+2]-values[b*4],values[b*4+3]-values[b*4+1])
            guard abs(r0-r1) > 1e-8 else { return nil }
        }
        var result = entities
        for index in result.indices {
            result[index].start = CGPoint(x: values[index*4],y: values[index*4+1])
            result[index].end = CGPoint(x: values[index*4+2],y: values[index*4+3])
            if (result[index].tool == .line || result[index].tool == .circle) && hypot(result[index].end.x-result[index].start.x,result[index].end.y-result[index].start.y) < 1e-8 { return nil }
        }
        return result
    }

    private static func solveLinear(_ matrix: [[Double]], _ vector: [Double]) -> [Double]? {
        var a = matrix, b = vector
        let count = b.count
        for column in 0..<count {
            guard let pivot = (column..<count).max(by: { abs(a[$0][column]) < abs(a[$1][column]) }), abs(a[pivot][column]) > 1e-20 else { return nil }
            if pivot != column { a.swapAt(pivot,column); b.swapAt(pivot,column) }
            let diagonal = a[column][column]
            for index in column..<count { a[column][index] /= diagonal }
            b[column] /= diagonal
            for row in 0..<count where row != column {
                let factor = a[row][column]
                for index in column..<count { a[row][index] -= factor*a[column][index] }
                b[row] -= factor*b[column]
            }
        }
        return b
    }
}
