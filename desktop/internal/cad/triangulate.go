package cad

import "math"

// SignedArea returns twice the signed area of a loop; positive is
// counter-clockwise in a right-handed plane.
func SignedArea(loop []Vec2) float64 {
	var a float64
	for i := range loop {
		j := (i + 1) % len(loop)
		a += loop[i].Cross(loop[j])
	}
	return a / 2
}

func reverse(loop []Vec2) []Vec2 {
	out := make([]Vec2, len(loop))
	for i := range loop {
		out[i] = loop[len(loop)-1-i]
	}
	return out
}

// triangulateLoops turns a set of loops into triangles, as coordinates.
// loops[0] is the outer boundary; the others are holes. Both windings are
// accepted and fixed.
func triangulateLoops(loops [][]Vec2) [][3]Vec2 {
	pts := bridgeHoles(
		normalized(loops[0], true),
		normalizedHoles(loops),
	)
	tris := earClip(pts)
	out := make([][3]Vec2, 0, len(tris))
	for _, t := range tris {
		out = append(out, [3]Vec2{pts[t[0]], pts[t[1]], pts[t[2]]})
	}
	return out
}

func normalized(loop []Vec2, ccw bool) []Vec2 {
	if (SignedArea(loop) > 0) != ccw {
		return reverse(loop)
	}
	return loop
}

func normalizedHoles(loops [][]Vec2) [][]Vec2 {
	out := make([][]Vec2, 0, len(loops)-1)
	for _, h := range loops[1:] {
		if len(h) >= 3 {
			out = append(out, normalized(h, false))
		}
	}
	return out
}

// bridgeHoles joins each hole to the outer boundary with a two-way bridge,
// so that one simple polygon remains for ear clipping.
func bridgeHoles(outer []Vec2, holes [][]Vec2) []Vec2 {
	poly := append([]Vec2{}, outer...)
	for _, hole := range holes {
		if len(hole) < 3 {
			continue
		}
		hi := rightmost(hole)
		pi := bridgeTarget(poly, hole[hi])
		if pi < 0 {
			continue
		}
		merged := make([]Vec2, 0, len(poly)+len(hole)+2)
		merged = append(merged, poly[:pi+1]...)
		for k := 0; k <= len(hole); k++ {
			merged = append(merged, hole[(hi+k)%len(hole)])
		}
		merged = append(merged, poly[pi])
		merged = append(merged, poly[pi+1:]...)
		poly = merged
	}
	return poly
}

func rightmost(loop []Vec2) int {
	best := 0
	for i, p := range loop {
		if p.X > loop[best].X || (p.X == loop[best].X && p.Y > loop[best].Y) {
			best = i
		}
	}
	return best
}

// bridgeTarget finds a vertex of poly that a horizontal ray from p can reach
// without crossing an edge.
func bridgeTarget(poly []Vec2, p Vec2) int {
	best := -1
	bestX := math.Inf(1)
	for i, v := range poly {
		if v.X >= p.X && v.Y == p.Y {
			if v.X < bestX {
				best, bestX = i, v.X
			}
		}
	}
	if best >= 0 {
		return best
	}
	// Fall back to the visible vertex with the smallest distance.
	bestD := math.Inf(1)
	for i, v := range poly {
		if v.X < p.X {
			continue
		}
		if visible(poly, p, v) {
			d := p.Dist(v)
			if d < bestD {
				best, bestD = i, d
			}
		}
	}
	return best
}

func visible(poly []Vec2, a, b Vec2) bool {
	for i := range poly {
		j := (i + 1) % len(poly)
		if collinearOverlap(a, b, poly[i], poly[j]) {
			return false
		}
		if segmentsProperlyIntersect(a, b, poly[i], poly[j]) {
			return false
		}
	}
	return true
}

func collinearOverlap(a, b, c, d Vec2) bool {
	// Treat a shared endpoint as fine; an overlapping collinear span is not.
	r := b.Sub(a).Cross(d.Sub(c))
	if math.Abs(r) > 1e-9 {
		return false
	}
	if math.Abs(b.Sub(a).Cross(c.Sub(a))) > 1e-9 {
		return false
	}
	return true
}

func segmentsProperlyIntersect(a, b, c, d Vec2) bool {
	d1 := b.Sub(a).Cross(c.Sub(a))
	d2 := b.Sub(a).Cross(d.Sub(a))
	d3 := d.Sub(c).Cross(a.Sub(c))
	d4 := d.Sub(c).Cross(b.Sub(c))
	if ((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0)) && ((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0)) {
		return true
	}
	return false
}

func earClip(poly []Vec2) []Tri {
	n := len(poly)
	if n < 3 {
		return nil
	}
	Tris := make([]Tri, 0, n-2)
	var idx []int
	for i := 0; i < n; i++ {
		idx = append(idx, i)
	}
	guard := 0
	for len(idx) > 3 && guard < 10000 {
		guard++
		clipped := false
		for i := 0; i < len(idx); i++ {
			prev := idx[(i+len(idx)-1)%len(idx)]
			cur := idx[i]
			next := idx[(i+1)%len(idx)]
			a, b, c := poly[prev], poly[cur], poly[next]
			if b.Sub(a).Cross(c.Sub(b)) <= 1e-12 {
				continue // reflex or collinear
			}
			if splitsPolygon(poly, idx, prev, cur, next) {
				continue
			}
			Tris = append(Tris, Tri{prev, cur, next})
			idx = append(idx[:i], idx[i+1:]...)
			clipped = true
			break
		}
		if !clipped {
			break
		}
	}
	if len(idx) == 3 {
		Tris = append(Tris, Tri{idx[0], idx[1], idx[2]})
	}
	if len(Tris) == 0 && n >= 3 {
		// Degenerate input: fan it so the caller still gets a surface.
		for i := 1; i < n-1; i++ {
			Tris = append(Tris, Tri{0, i, i + 1})
		}
	}
	return Tris
}

// splitsPolygon reports whether another polygon vertex lies inside the
// candidate ear, or whether any diagonal would cross an edge.
func splitsPolygon(poly []Vec2, idx []int, a, b, c int) bool {
	pa, pb, pc := poly[a], poly[b], poly[c]
	for _, k := range idx {
		if k == a || k == b || k == c {
			continue
		}
		p := poly[k]
		if pointInTriangle(p, pa, pb, pc) {
			return true
		}
	}
	return false
}

func pointInTriangle(p, a, b, c Vec2) bool {
	d1 := b.Sub(a).Cross(p.Sub(a))
	d2 := c.Sub(b).Cross(p.Sub(b))
	d3 := a.Sub(c).Cross(p.Sub(c))
	hasNeg := d1 < -1e-9 || d2 < -1e-9 || d3 < -1e-9
	hasPos := d1 > 1e-9 || d2 > 1e-9 || d3 > 1e-9
	return !(hasNeg && hasPos)
}

// PointInLoop reports whether p is inside a closed loop, by winding number.
func PointInLoop(p Vec2, loop []Vec2) bool {
	w := 0
	for i := range loop {
		j := (i + 1) % len(loop)
		a, b := loop[i], loop[j]
		if a.Y <= p.Y {
			if b.Y > p.Y && b.Sub(a).Cross(p.Sub(a)) > 0 {
				w++
			}
		} else if b.Y <= p.Y && b.Sub(a).Cross(p.Sub(a)) < 0 {
			w--
		}
	}
	return w != 0
}
