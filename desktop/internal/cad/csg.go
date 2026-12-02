package cad

import "math"

// CSGVertex is a polygon corner with its shading normal.
type CSGVertex struct {
	Pos    Vec3
	Normal Vec3
}

// CSGPlane is a directed plane: Normal·p = W, with Normal unit length.
type CSGPlane struct {
	Normal Vec3
	W      float64
}

const csgEpsilon = 1e-5

func planeFromPoints(a, b, c Vec3) CSGPlane {
	n := b.Sub(a).Cross(c.Sub(a)).Unit()
	return CSGPlane{Normal: n, W: n.Dot(a)}
}

// Flip reverses the plane's direction.
func (p CSGPlane) Flip() CSGPlane { return CSGPlane{Normal: p.Normal.Scale(-1), W: -p.W} }

// splitPolygon classifies poly against plane and appends it, or its two
// halves, to the right bucket.
func (p CSGPlane) splitPolygon(poly *CSGPoly, front, back, coplanarFront, coplanarBack *[]*CSGPoly) {
	const (
		COPLANAR = 0
		FRONT    = 1
		BACK     = 2
	)
	polyType := 0
	types := make([]int, len(poly.Verts))
	for i, v := range poly.Verts {
		t := p.Normal.Dot(v.Pos) - p.W
		typ := BACK
		if t >= -csgEpsilon {
			typ = FRONT
		}
		if t <= csgEpsilon && t >= -csgEpsilon {
			typ = COPLANAR
		}
		polyType |= typ
		types[i] = typ
	}
	switch polyType {
	case COPLANAR:
		if p.Normal.Dot(poly.Plane.Normal) > 0 {
			*coplanarFront = append(*coplanarFront, poly)
		} else {
			*coplanarBack = append(*coplanarBack, poly)
		}
	case FRONT:
		*front = append(*front, poly)
	case BACK:
		*back = append(*back, poly)
	default:
		var f, b []CSGVertex
		for i := range poly.Verts {
			j := (i + 1) % len(poly.Verts)
			ti, tj := types[i], types[j]
			vi, vj := poly.Verts[i], poly.Verts[j]
			if ti != BACK {
				f = append(f, vi)
			}
			if ti != FRONT {
				b = append(b, vi)
			}
			if (ti | tj) == (FRONT | BACK) {
				t := (p.W - p.Normal.Dot(vi.Pos)) / p.Normal.Dot(vj.Pos.Sub(vi.Pos))
				v := CSGVertex{Pos: vi.Pos.Add(vj.Pos.Sub(vi.Pos).Scale(t))}
				if ti == FRONT {
					if len(poly.Verts) > 0 {
						// Interpolate the normal proportionally.
						v.Normal = vi.Normal.Add(vj.Normal.Sub(vi.Normal).Scale(t)).Unit()
					}
				}
				f = append(f, v)
				b = append(b, v)
			}
		}
		if len(f) >= 3 {
			*front = append(*front, &CSGPoly{Verts: f, Plane: poly.Plane})
		}
		if len(b) >= 3 {
			*back = append(*back, &CSGPoly{Verts: b, Plane: poly.Plane})
		}
	}
}

// CSGPoly is a planar convex polygon.
type CSGPoly struct {
	Verts []CSGVertex
	Plane CSGPlane
}

func (p *CSGPoly) Flip() {
	for i, j := 0, len(p.Verts)-1; i < j; i, j = i+1, j-1 {
		p.Verts[i], p.Verts[j] = p.Verts[j], p.Verts[i]
	}
	for i := range p.Verts {
		p.Verts[i].Normal = p.Verts[i].Normal.Scale(-1)
	}
	p.Plane = p.Plane.Flip()
}

// CSGNode is a BSP tree node.
type CSGNode struct {
	Plane *CSGPlane
	Front *CSGNode
	Back  *CSGNode
	Polys []*CSGPoly
}

func NewCSGNode(polys []*CSGPoly) *CSGNode {
	n := &CSGNode{}
	if len(polys) > 0 {
		n.Build(polys)
	}
	return n
}

// Clone copies the tree, sharing the (immutable) polygons by pointer; the
// boolean below flips copies, never the caller's geometry.
func (n *CSGNode) Clone() *CSGNode {
	if n == nil {
		return nil
	}
	c := &CSGNode{Polys: n.Polys}
	if n.Plane != nil {
		p := *n.Plane
		c.Plane = &p
	}
	c.Front = n.Front.Clone()
	c.Back = n.Back.Clone()
	return c
}

// Invert turns the solid inside out, which is how subtraction is expressed.
func (n *CSGNode) Invert() {
	for _, p := range n.Polys {
		p.Flip()
	}
	if n.Plane != nil {
		p := n.Plane.Flip()
		n.Plane = &p
	}
	if n.Front != nil {
		n.Front.Invert()
	}
	if n.Back != nil {
		n.Back.Invert()
	}
	n.Front, n.Back = n.Back, n.Front
}

// ClipPolygons removes the parts of polys inside this solid.
func (n *CSGNode) ClipPolygons(polys []*CSGPoly) []*CSGPoly {
	if n.Plane == nil {
		return polys
	}
	var front, back []*CSGPoly
	for _, p := range polys {
		n.Plane.splitPolygon(p, &front, &back, &front, &back)
	}
	if n.Front != nil {
		front = n.Front.ClipPolygons(front)
	}
	if n.Back != nil {
		back = n.Back.ClipPolygons(back)
	} else {
		back = nil
	}
	return append(front, back...)
}

// ClipTo removes the parts of this solid inside b.
func (n *CSGNode) ClipTo(b *CSGNode) {
	n.Polys = b.ClipPolygons(n.Polys)
	if n.Front != nil {
		n.Front.ClipTo(b)
	}
	if n.Back != nil {
		n.Back.ClipTo(b)
	}
}

// AllPolygons collects every polygon of the tree.
func (n *CSGNode) AllPolygons() []*CSGPoly {
	out := append([]*CSGPoly{}, n.Polys...)
	if n.Front != nil {
		out = append(out, n.Front.AllPolygons()...)
	}
	if n.Back != nil {
		out = append(out, n.Back.AllPolygons()...)
	}
	return out
}

// Build inserts polygons into the tree.
func (n *CSGNode) Build(polys []*CSGPoly) {
	if len(polys) == 0 {
		return
	}
	if n.Plane == nil {
		p := polys[0].Plane
		n.Plane = &p
	}
	var front, back []*CSGPoly
	for _, p := range polys {
		n.Plane.splitPolygon(p, &front, &back, &n.Polys, &n.Polys)
	}
	if len(front) > 0 {
		if n.Front == nil {
			n.Front = &CSGNode{}
		}
		n.Front.Build(front)
	}
	if len(back) > 0 {
		if n.Back == nil {
			n.Back = &CSGNode{}
		}
		n.Back.Build(back)
	}
}

func polysFromMesh(m *Mesh, mat Mat4) []*CSGPoly {
	out := make([]*CSGPoly, 0, len(m.Tris))
	for _, t := range m.Tris {
		a := mat.Transform(m.Verts[t[0]])
		b := mat.Transform(m.Verts[t[1]])
		c := mat.Transform(m.Verts[t[2]])
		n := b.Sub(a).Cross(c.Sub(a)).Unit()
		if n.Len() < 0.5 {
			continue
		}
		out = append(out, &CSGPoly{
			Verts: []CSGVertex{
				{Pos: a, Normal: n},
				{Pos: b, Normal: n},
				{Pos: c, Normal: n},
			},
			Plane: CSGPlane{Normal: n, W: n.Dot(a)},
		})
	}
	return out
}

func meshFromPolys(polys []*CSGPoly) *Mesh {
	m := &Mesh{}
	for _, p := range polys {
		verts := p.Verts
		if len(verts) < 3 {
			continue
		}
		base := len(m.Verts)
		for _, v := range verts {
			m.Verts = append(m.Verts, v.Pos)
		}
		for i := 1; i+1 < len(verts); i++ {
			m.Tris = append(m.Tris, Tri{base, base + i, base + i + 1})
		}
	}
	return m.Weld(1e-6)
}

func unionTrees(a, b *CSGNode) *CSGNode {
	a = a.Clone()
	b = b.Clone()
	a.ClipTo(b)
	b.ClipTo(a)
	b.Invert()
	b.ClipTo(a)
	b.Invert()
	a.Build(b.AllPolygons())
	return a
}

func subtractTrees(a, b *CSGNode) *CSGNode {
	a = a.Clone()
	b = b.Clone()
	a.Invert()
	a.ClipTo(b)
	b.ClipTo(a)
	b.Invert()
	b.ClipTo(a)
	b.Invert()
	a.Build(b.AllPolygons())
	a.Invert()
	return a
}

func intersectTrees(a, b *CSGNode) *CSGNode {
	a = a.Clone()
	b = b.Clone()
	a.Invert()
	b.ClipTo(a)
	b.Invert()
	a.ClipTo(b)
	b.ClipTo(a)
	a.Build(b.AllPolygons())
	a.Invert()
	return a
}

// Union returns the volume in either mesh.
func Union(a, b *Mesh) *Mesh {
	if len(a.Tris) == 0 {
		return b.Weld(1e-6)
	}
	if len(b.Tris) == 0 {
		return a.Weld(1e-6)
	}
	ta := NewCSGNode(polysFromMesh(a, Identity4()))
	tb := NewCSGNode(polysFromMesh(b, Identity4()))
	return meshFromPolys(unionTrees(ta, tb).AllPolygons())
}

// Subtract returns a minus b.
func Subtract(a, b *Mesh) *Mesh {
	ta := NewCSGNode(polysFromMesh(a, Identity4()))
	tb := NewCSGNode(polysFromMesh(b, Identity4()))
	res := subtractTrees(ta, tb).AllPolygons()
	out := meshFromPolys(res)
	if out.Volume() < 1e-9 {
		return &Mesh{}
	}
	return out
}

// Intersect returns the volume common to both meshes.
func Intersect(a, b *Mesh) *Mesh {
	ta := NewCSGNode(polysFromMesh(a, Identity4()))
	tb := NewCSGNode(polysFromMesh(b, Identity4()))
	out := meshFromPolys(intersectTrees(ta, tb).AllPolygons())
	if out.Volume() < 1e-9 {
		return &Mesh{}
	}
	return out
}

// BoxMesh builds an axis-aligned box from min to max.
func BoxMesh(min, max Vec3) *Mesh {
	x0, y0, z0 := min.X, min.Y, min.Z
	x1, y1, z1 := max.X, max.Y, max.Z
	p := []Vec3{
		{x0, y0, z0}, {x1, y0, z0}, {x1, y1, z0}, {x0, y1, z0},
		{x0, y0, z1}, {x1, y0, z1}, {x1, y1, z1}, {x0, y1, z1},
	}
	m := &Mesh{Verts: p}
	add := func(a, b, c int) { m.Tris = append(m.Tris, Tri{a, b, c}) }
	// bottom (-Z), top (+Z), and the four sides, all outward-facing.
	add(0, 2, 1)
	add(0, 3, 2)
	add(4, 5, 6)
	add(4, 6, 7)
	add(0, 1, 5)
	add(0, 5, 4)
	add(1, 2, 6)
	add(1, 6, 5)
	add(2, 3, 7)
	add(2, 7, 6)
	add(3, 0, 4)
	add(3, 4, 7)
	return m
}

// CylinderMesh builds a closed cylinder along axis from base to base+dir*len.
func CylinderMesh(base Vec3, dir Vec3, radius, length float64, segments int) *Mesh {
	if segments < 8 {
		segments = 24
	}
	dir = dir.Unit()
	up := Vec3{0, 1, 0}
	if math.Abs(dir.Dot(up)) > 0.9 {
		up = Vec3{1, 0, 0}
	}
	u := up.Cross(dir).Unit()
	v := dir.Cross(u).Unit()
	m := &Mesh{}
	top := base.Add(dir.Scale(length))
	for i := 0; i < segments; i++ {
		a0 := float64(i) / float64(segments) * 2 * math.Pi
		a1 := float64(i+1) / float64(segments) * 2 * math.Pi
		p0 := base.Add(u.Scale(math.Cos(a0) * radius)).Add(v.Scale(math.Sin(a0) * radius))
		p1 := base.Add(u.Scale(math.Cos(a1) * radius)).Add(v.Scale(math.Sin(a1) * radius))
		q0 := top.Add(u.Scale(math.Cos(a0) * radius)).Add(v.Scale(math.Sin(a0) * radius))
		q1 := top.Add(u.Scale(math.Cos(a1) * radius)).Add(v.Scale(math.Sin(a1) * radius))
		b := len(m.Verts)
		m.Verts = append(m.Verts, p0, p1, q1, q0)
		m.Tris = append(m.Tris, Tri{b, b + 1, b + 2}, Tri{b, b + 2, b + 3})
	}
	// Use fan caps with centre vertices for a closed surface.
	cb := len(m.Verts)
	m.Verts = append(m.Verts, base, top)
	for i := 0; i < segments; i++ {
		a0 := float64(i) / float64(segments) * 2 * math.Pi
		a1 := float64(i+1) / float64(segments) * 2 * math.Pi
		p0 := base.Add(u.Scale(math.Cos(a0) * radius)).Add(v.Scale(math.Sin(a0) * radius))
		p1 := base.Add(u.Scale(math.Cos(a1) * radius)).Add(v.Scale(math.Sin(a1) * radius))
		q0 := top.Add(u.Scale(math.Cos(a0) * radius)).Add(v.Scale(math.Sin(a0) * radius))
		q1 := top.Add(u.Scale(math.Cos(a1) * radius)).Add(v.Scale(math.Sin(a1) * radius))
		i0, i1 := len(m.Verts), len(m.Verts)+1
		i2, i3 := len(m.Verts)+2, len(m.Verts)+3
		m.Verts = append(m.Verts, p0, p1, q0, q1)
		m.Tris = append(m.Tris,
			Tri{cb, i1, i0},                  // bottom cap
			Tri{cb + 1, i2, i3},              // top cap
			Tri{i0, i1, i2}, Tri{i0, i2, i3}, // side
		)
	}
	return m
}

// ConeMesh builds a truncated cone, as a countersink needs.
func ConeMesh(base Vec3, dir Vec3, r0, r1, length float64, segments int) *Mesh {
	if segments < 8 {
		segments = 24
	}
	dir = dir.Unit()
	up := Vec3{0, 1, 0}
	if math.Abs(dir.Dot(up)) > 0.9 {
		up = Vec3{1, 0, 0}
	}
	u := up.Cross(dir).Unit()
	v := dir.Cross(u).Unit()
	top := base.Add(dir.Scale(length))
	m := &Mesh{}
	for i := 0; i < segments; i++ {
		a0 := float64(i) / float64(segments) * 2 * math.Pi
		a1 := float64(i+1) / float64(segments) * 2 * math.Pi
		p0 := base.Add(u.Scale(math.Cos(a0) * r0)).Add(v.Scale(math.Sin(a0) * r0))
		p1 := base.Add(u.Scale(math.Cos(a1) * r0)).Add(v.Scale(math.Sin(a1) * r0))
		q0 := top.Add(u.Scale(math.Cos(a0) * r1)).Add(v.Scale(math.Sin(a0) * r1))
		q1 := top.Add(u.Scale(math.Cos(a1) * r1)).Add(v.Scale(math.Sin(a1) * r1))
		b := len(m.Verts)
		m.Verts = append(m.Verts, p0, p1, q0, q1)
		m.Tris = append(m.Tris, Tri{b, b + 1, b + 3}, Tri{b, b + 3, b + 2})
	}
	cBase, cTop := len(m.Verts), len(m.Verts)+1
	m.Verts = append(m.Verts, base, top)
	for i := 0; i < segments; i++ {
		a0 := float64(i) / float64(segments) * 2 * math.Pi
		a1 := float64(i+1) / float64(segments) * 2 * math.Pi
		p0 := base.Add(u.Scale(math.Cos(a0) * r0)).Add(v.Scale(math.Sin(a0) * r0))
		p1 := base.Add(u.Scale(math.Cos(a1) * r0)).Add(v.Scale(math.Sin(a1) * r0))
		q0 := top.Add(u.Scale(math.Cos(a0) * r1)).Add(v.Scale(math.Sin(a0) * r1))
		q1 := top.Add(u.Scale(math.Cos(a1) * r1)).Add(v.Scale(math.Sin(a1) * r1))
		i0, i1, i2, i3 := len(m.Verts), len(m.Verts)+1, len(m.Verts)+2, len(m.Verts)+3
		m.Verts = append(m.Verts, p0, p1, q0, q1)
		m.Tris = append(m.Tris, Tri{cBase, i1, i0}, Tri{cTop, i2, i3})
	}
	return m
}
