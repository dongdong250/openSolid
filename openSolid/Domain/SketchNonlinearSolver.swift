import Foundation
import CoreGraphics

/// Damped least-squares over coordinate groups already satisfying point relations.
/// Fixed groups are excluded from the unknowns; a failed solve never changes the document.
enum SketchNonlinearSolver {
    static func supports(_ kind: SketchLink.Kind, first: SketchEntity, second: SketchEntity) -> Bool {
        func round(_ entity: SketchEntity) -> Bool { entity.tool == .circle || entity.tool == .arc }
        return switch kind {
        case .pointOnCircle: second.tool == .circle && (first.tool == .point || first.tool == .line || first.tool == .circle || first.polygonCircleMode != nil)
        case .midpoint, .pointOnLine: second.tool == .line && (first.tool == .point || first.tool == .line || first.tool == .circle || first.polygonCircleMode != nil)
        case .parallel, .collinear, .perpendicular: first.tool == .line && second.tool == .line
        case .equal: (first.tool == .line && second.tool == .line) || (round(first) && round(second))
        case .concentric, .internalTangent: round(first) && round(second)
        case .tangent: (round(first) && round(second)) || (first.tool == .line && round(second)) || (round(first) && second.tool == .line)
        case .symmetry: (first.tool == .point || first.tool == .line || first.tool == .circle || first.polygonCircleMode != nil) && (second.tool == .point || second.tool == .line || second.tool == .circle || second.polygonCircleMode != nil)
        default: true
        }
    }

    static func supports(_ dimension: SketchDimensionConstraint, first: SketchEntity, second: SketchEntity) -> Bool {
        func validPoint(_ reference: SketchDimensionReference, entity: SketchEntity) -> Bool {
            guard let point = reference.point else { return false }
            switch entity.tool {
            case .line:
                return point == .start || point == .end
            case .point, .circle:
                return point == .start
            default:
                return false
            }
        }

        let firstPoint = validPoint(dimension.first, entity: first)
        let secondPoint = validPoint(dimension.second, entity: second)
        let firstLine = dimension.first.point == nil && first.tool == .line && first.isInfinite != true
        let secondLine = dimension.second.point == nil && second.tool == .line && second.isInfinite != true

        switch dimension.kind {
        case .horizontal, .vertical:
            return firstPoint && secondPoint
        case .distance:
            return (firstPoint && secondPoint) ||
                   (firstPoint && secondLine) ||
                   (firstLine && secondPoint) ||
                   (firstLine && secondLine)
        }
    }

    static func solve(
        entities: [SketchEntity],
        groups: [[Int]],
        links: [SketchLink],
        dimensions: [SketchDimensionConstraint] = [],
        drivingID: UUID?
    ) -> [SketchEntity]? {
        let coordinates = entities.flatMap { [Double($0.start.x),Double($0.start.y),Double($0.end.x),Double($0.end.y)] }
        let circleAxisAnchors = entities.indices.flatMap { index -> [(Int, Int)] in
            guard entities[index].tool == .circle || entities[index].tool == .arc else { return [] }
            var axes: [(Int,Int)] = []
            if (entities[index].relations ?? []).contains(.vertical) { axes.append((index,0)) }
            if (entities[index].relations ?? []).contains(.horizontal) { axes.append((index,1)) }
            return axes
        }
        let nonlinear = links.filter { !$0.kind.isPointRelation }
        var pairs: [(SketchLink.Kind,Int,Int,Double)] = []
        // Store symmetry constraints separately since they need the axis entity
        var symmetryConstraints: [(Int, Int, Int)] = [] // (entityA, entityB, axisEntity)
        func direction(_ values: [Double], _ index: Int) -> Double { atan2(values[index*4+3]-values[index*4+1],values[index*4+2]-values[index*4]) }
        for link in nonlinear {
            guard let a = entities.firstIndex(where: { $0.id == link.first.entityID }),
                  let b = entities.firstIndex(where: { $0.id == link.second.entityID }),
                  a != b, supports(link.kind,first: entities[a],second: entities[b]) else { return nil }
            if link.kind == .symmetry {
                guard let axisID = link.axisEntityID,
                      let axisIdx = entities.firstIndex(where: { $0.id == axisID }),
                      entities[axisIdx].tool == .line else { return nil }
                symmetryConstraints.append((a, b, axisIdx))
                continue
            }
            let angle = direction(coordinates,b)-direction(coordinates,a)
            let offset = link.kind == .perpendicular ? Double.pi/2 : 0
            let target = offset+((angle-offset)/Double.pi).rounded()*Double.pi
            if link.kind == .midpoint || link.kind == .pointOnLine || link.kind == .pointOnCircle {
                pairs.append((link.kind,a,b,link.first.position == .end ? 2 : 0))
            } else if link.kind == .tangent && entities[a].tool != entities[b].tool {
                let line = entities[a].tool == .line ? a : b
                let circle = entities[a].tool == .line ? b : a
                let dx = coordinates[line*4+2]-coordinates[line*4], dy = coordinates[line*4+3]-coordinates[line*4+1]
                let side = dx*(coordinates[circle*4+1]-coordinates[line*4+1])-dy*(coordinates[circle*4]-coordinates[line*4])
                pairs.append((link.kind,a,b,side < 0 ? -1 : 1))
            } else { pairs.append((link.kind,a,b,target)) }
        }
        var dimensionPairs: [(SketchDimensionConstraint, Int, Int)] = []
        for dimension in dimensions {
            guard dimension.value.isFinite, dimension.value > 1e-8,
                  let a = entities.firstIndex(where: { $0.id == dimension.first.entityID }),
                  let b = entities.firstIndex(where: { $0.id == dimension.second.entityID }),
                  supports(dimension, first: entities[a], second: entities[b]) else { return nil }
            dimensionPairs.append((dimension, a, b))
        }
        let singleDimensions = entities.indices.filter { entities[$0].drivingSize != nil }
        guard singleDimensions.allSatisfy({ index in
            let value = entities[index].drivingSize!
            return value.isFinite && value > 1e-8 && ((entities[index].tool == .line && entities[index].isInfinite != true) || entities[index].tool == .circle || entities[index].tool == .arc)
        }) else { return nil }
        var active = Set(pairs.flatMap { [$0.1,$0.2] })
            .union(singleDimensions)
            .union(dimensionPairs.flatMap { [$0.1,$0.2] })
            .union(symmetryConstraints.flatMap { [$0.0,$0.1,$0.2] })
        var changed = true
        while changed {
            changed = false
            for group in groups where group.contains(where: { active.contains($0/4) }) {
                for slot in group where !active.contains(slot/4) { active.insert(slot/4); changed = true }
            }
        }
        let radiusEntities = Set(pairs.filter { $0.0 == .equal || $0.0 == .tangent || $0.0 == .internalTangent }.flatMap { [$0.1,$0.2] })
        let preservedRadii = active.filter { index in
            (entities[index].tool == .circle || entities[index].tool == .arc || entities[index].polygonCircleMode != nil) && !radiusEntities.contains(index) && entities[index].drivingSize == nil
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
            func point(_ reference: SketchDimensionReference, entity index: Int) -> (Double, Double)? {
                guard let position = reference.point else { return nil }
                let offset = position == .start ? 0 : 2
                return (values[index*4+offset], values[index*4+offset+1])
            }
            func line(_ reference: SketchDimensionReference, entity index: Int) -> (Double, Double, Double, Double)? {
                guard reference.point == nil, entities[index].tool == .line else { return nil }
                return (values[index*4], values[index*4+1], values[index*4+2], values[index*4+3])
            }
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
                    let aRound = entities[a].tool == .circle || entities[a].tool == .arc
                    let bRound = entities[b].tool == .circle || entities[b].tool == .arc
                    if aRound && bRound {
                        let distance = hypot(values[a*4]-values[b*4],values[a*4+1]-values[b*4+1])
                        output.append(distance-(kind == .internalTangent ? abs(al-bl) : al+bl))
                    } else {
                        let line = entities[a].tool == .line ? a : b
                        let circle = entities[a].tool == .line ? b : a
                        let dx = values[line*4+2]-values[line*4], dy = values[line*4+3]-values[line*4+1]
                        let distance = (dx*(values[circle*4+1]-values[line*4+1])-dy*(values[circle*4]-values[line*4]))/hypot(dx,dy)
                        let radius = circle == a ? al : bl
                        output.append(distance-angle*radius)
                    }
                } else if kind == .equal { output.append(al-bl) }
                else if kind == .collinear {
                    let delta = direction(values,b)-direction(values,a)-angle
                    output.append(atan2(sin(delta),cos(delta)))
                    let offsetX = values[a*4]-values[b*4]
                    let offsetY = values[a*4+1]-values[b*4+1]
                    output.append((bx*offsetY-by*offsetX)/bl)
                }
                else {
                    let delta = direction(values,b)-direction(values,a)-angle
                    output.append(atan2(sin(delta),cos(delta)))
                }
            }
            for (a,b,axis) in symmetryConstraints {
                // Symmetry about a line: midpoint lies on axis, and connecting line is perpendicular to axis
                let midX = (values[a*4]+values[b*4])/2
                let midY = (values[a*4+1]+values[b*4+1])/2
                let axLen = hypot(values[axis*4+2]-values[axis*4], values[axis*4+3]-values[axis*4+1])
                guard axLen > 1e-9 else { return [1e20] }
                // Midpoint on axis line: cross product of (mid - axisStart) and axis direction = 0
                let axisDX = values[axis*4+2]-values[axis*4], axisDY = values[axis*4+3]-values[axis*4+1]
                let midOffX = midX - values[axis*4], midOffY = midY - values[axis*4+1]
                output.append((axisDX*midOffY - axisDY*midOffX) / axLen)
                // Connecting line perpendicular to axis: dot product of direction difference = 0
                let connDX = values[b*4]-values[a*4], connDY = values[b*4+1]-values[a*4+1]
                let connLen = hypot(connDX, connDY)
                guard connLen > 1e-9 else { return [1e20] }
                output.append((axisDX*connDX + axisDY*connDY) / (axLen * connLen))
            }
            for (dimension, a, b) in dimensionPairs {
                let target = dimension.value
                if let p = point(dimension.first, entity: a),
                   let q = point(dimension.second, entity: b) {
                    switch dimension.kind {
                    case .distance:
                        output.append(1000*(hypot(p.0-q.0,p.1-q.1)-target))
                    case .horizontal:
                        output.append(1000*(sqrt((p.0-q.0)*(p.0-q.0)+1e-18)-target))
                    case .vertical:
                        output.append(1000*(sqrt((p.1-q.1)*(p.1-q.1)+1e-18)-target))
                    }
                    continue
                }

                if let p = point(dimension.first, entity: a),
                   let l = line(dimension.second, entity: b) {
                    let dx=l.2-l.0,dy=l.3-l.1,length=hypot(dx,dy)
                    guard length > 1e-9 else { return [1e20] }
                    let cross=dx*(p.1-l.1)-dy*(p.0-l.0)
                    output.append(1000*(sqrt(cross*cross+1e-18)/length-target))
                    continue
                }
                if let l = line(dimension.first, entity: a),
                   let p = point(dimension.second, entity: b) {
                    let dx=l.2-l.0,dy=l.3-l.1,length=hypot(dx,dy)
                    guard length > 1e-9 else { return [1e20] }
                    let cross=dx*(p.1-l.1)-dy*(p.0-l.0)
                    output.append(1000*(sqrt(cross*cross+1e-18)/length-target))
                    continue
                }
                if let firstLine = line(dimension.first, entity: a),
                   let secondLine = line(dimension.second, entity: b) {
                    let adx=firstLine.2-firstLine.0,ady=firstLine.3-firstLine.1
                    let bdx=secondLine.2-secondLine.0,bdy=secondLine.3-secondLine.1
                    let al=hypot(adx,ady),bl=hypot(bdx,bdy)
                    guard al > 1e-9, bl > 1e-9 else { return [1e20] }
                    output.append(1000*(adx*bdy-ady*bdx)/(al*bl))
                    let cross=bdx*(firstLine.1-secondLine.1)-bdy*(firstLine.0-secondLine.0)
                    output.append(1000*(sqrt(cross*cross+1e-18)/bl-target))
                    continue
                }
                return [1e20]
            }
            for index in singleDimensions {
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
            if result[index].tool == .point { result[index].end = result[index].start }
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
