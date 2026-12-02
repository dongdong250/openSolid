package cad

import (
	"fmt"
	"math"
)

// EntityKind names a sketch entity's geometry.
type EntityKind string

// Sketch entity kinds, as the command manager's sketch tab offers them.
const (
	EntityLine       EntityKind = "line"
	EntityCenterline EntityKind = "centerline"
	EntityCircle     EntityKind = "circle"
	EntityArc        EntityKind = "arc"
	EntityPoint      EntityKind = "point"
	EntityEllipse    EntityKind = "ellipse"
	EntitySpline     EntityKind = "spline"
)

// Entity is one sketch entity. Every entity is defined by its points so that
// the constraint solver only ever moves point coordinates; a circle's radius
// is its only extra variable.
type Entity struct {
	ID           string     `json:"id"`
	Kind         EntityKind `json:"kind"`
	Pts          []Vec2     `json:"pts"`
	Radius       float64    `json:"radius,omitempty"`
	Rx           float64    `json:"rx,omitempty"`
	Ry           float64    `json:"ry,omitempty"`
	Rotation     float64    `json:"rotation,omitempty"`
	Construction bool       `json:"construction,omitempty"`
}

func (e *Entity) Clone() *Entity {
	c := *e
	c.Pts = append([]Vec2{}, e.Pts...)
	return &c
}

// RadiusAt returns the radius of a circle or arc entity.
func (e *Entity) RadiusAt() float64 {
	switch e.Kind {
	case EntityCircle:
		return e.Radius
	case EntityArc:
		if len(e.Pts) >= 2 {
			return e.Pts[1].Dist(e.Pts[0])
		}
	}
	return 0
}

// ArcAngles returns the start and end angle of an arc, CCW from its first
// point to its last, in radians.
func (e *Entity) ArcAngles() (start, end float64) {
	if len(e.Pts) < 3 {
		return 0, 0
	}
	start = e.Pts[1].Sub(e.Pts[0]).Angle()
	end = e.Pts[2].Sub(e.Pts[0]).Angle()
	for end <= start {
		end += 2 * math.Pi
	}
	return
}

// PointAt returns a point of the entity by index: 0 is the start (or centre),
// 1 the end, 2 the arc's end, 2 the circle's centre.
func (e *Entity) PointAt(i int) (Vec2, bool) {
	if i >= 0 && i < len(e.Pts) {
		return e.Pts[i], true
	}
	return Vec2{}, false
}

// Polyline samples the entity for display and profile building.
func (e *Entity) Polyline() []Vec2 {
	switch e.Kind {
	case EntityLine, EntityCenterline:
		if len(e.Pts) < 2 {
			return nil
		}
		return []Vec2{e.Pts[0], e.Pts[1]}
	case EntityCircle:
		n := 64
		out := make([]Vec2, 0, n)
		for i := 0; i < n; i++ {
			a := float64(i) / float64(n) * 2 * math.Pi
			out = append(out, e.Pts[0].Add(V2(math.Cos(a), math.Sin(a)).Scale(e.Radius)))
		}
		return out
	case EntityArc:
		if len(e.Pts) < 3 {
			return nil
		}
		r := e.RadiusAt()
		start, end := e.ArcAngles()
		n := int(math.Max(8, math.Ceil((end-start)*r/1.5)))
		out := make([]Vec2, 0, n+1)
		for i := 0; i <= n; i++ {
			a := start + (end-start)*float64(i)/float64(n)
			out = append(out, e.Pts[0].Add(V2(math.Cos(a), math.Sin(a)).Scale(r)))
		}
		return out
	case EntityEllipse:
		n := 64
		out := make([]Vec2, 0, n)
		c, s := math.Cos(e.Rotation), math.Sin(e.Rotation)
		for i := 0; i < n; i++ {
			a := float64(i) / float64(n) * 2 * math.Pi
			p := V2(e.Rx*math.Cos(a), e.Ry*math.Sin(a))
			out = append(out, V2(p.X*c-p.Y*s, p.X*s+p.Y*c).Add(e.Pts[0]))
		}
		return out
	case EntitySpline:
		return sampleSpline(e.Pts)
	case EntityPoint:
		if len(e.Pts) > 0 {
			return []Vec2{e.Pts[0]}
		}
	}
	return nil
}

// sampleSpline interpolates a Catmull-Rom spline through the control points.
func sampleSpline(pts []Vec2) []Vec2 {
	if len(pts) < 2 {
		return pts
	}
	if len(pts) == 2 {
		return []Vec2{pts[0], pts[1]}
	}
	var out []Vec2
	for i := 0; i+3 < len(pts); i++ {
		p0, p1, p2, p3 := pts[i], pts[i+1], pts[i+2], pts[i+3]
		for t := 0.0; t < 1.0; t += 0.1 {
			tt := t * t
			ttt := tt * t
			out = append(out, Vec2{
				X: 0.5 * ((2 * p1.X) + (-p0.X+p2.X)*t + (2*p0.X-5*p1.X+4*p2.X-p3.X)*tt + (-p0.X+3*p1.X-3*p2.X+p3.X)*ttt),
				Y: 0.5 * ((2 * p1.Y) + (-p0.Y+p2.Y)*t + (2*p0.Y-5*p1.Y+4*p2.Y-p3.Y)*tt + (-p0.Y+3*p1.Y-3*p2.Y+p3.Y)*ttt),
			})
		}
	}
	out = append(out, pts[len(pts)-1])
	return out
}

// IsClosed reports whether the entity is a closed profile on its own.
func (e *Entity) IsClosed() bool {
	return e.Kind == EntityCircle || e.Kind == EntityEllipse
}

// Loops extracts closed regions from the sketch's non-construction entities.
// Loops are returned outer-first by area, each with its holes.
type LoopSet struct {
	Outer []Vec2
	Holes [][]Vec2
}

// Region computes the sketch's closed regions, dropping open chains.
func (s *Sketch) Region() ([]LoopSet, error) {
	var closed [][]Vec2
	var open [][]Vec2
	for _, e := range s.Entities {
		if e.Construction || e.Kind == EntityPoint {
			continue
		}
		pl := e.Polyline()
		if len(pl) < 2 {
			continue
		}
		if e.IsClosed() {
			if len(pl) >= 3 {
				closed = append(closed, pl)
			}
			continue
		}
		open = append(open, pl)
	}
	loops := append([][]Vec2{}, closed...)
	loops = append(loops, assembleLoops(open)...)
	if len(loops) == 0 {
		return nil, fmt.Errorf("草图中没有闭合轮廓")
	}
	return nestLoops(loops), nil
}

// assembleLoops joins open polylines end to end at shared endpoints.
func assembleLoops(chains [][]Vec2) [][]Vec2 {
	tol := 1e-4
	var loops [][]Vec2
	used := make([]bool, len(chains))
	for i := range chains {
		if used[i] {
			continue
		}
		used[i] = true
		loop := append([]Vec2{}, chains[i]...)
		if len(loop) < 2 {
			continue
		}
		closed := loop[0].Dist(loop[len(loop)-1]) < tol
		for !closed {
			last := loop[len(loop)-1]
			match := -1
			flip := false
			for j := range chains {
				if used[j] || len(chains[j]) < 2 {
					continue
				}
				c := chains[j]
				if last.Dist(c[0]) < tol {
					match, flip = j, false
					break
				}
				if last.Dist(c[len(c)-1]) < tol {
					match, flip = j, true
					break
				}
			}
			if match < 0 {
				break
			}
			used[match] = true
			c := chains[match]
			if flip {
				c = reverse(c)
			}
			loop = append(loop, c[1:]...)
			closed = loop[0].Dist(loop[len(loop)-1]) < tol
		}
		if closed && len(loop) >= 4 {
			loop = loop[:len(loop)-1]
			if math.Abs(SignedArea(loop)) > 1e-6 {
				loops = append(loops, loop)
			}
		}
	}
	return loops
}

// nestLoops classifies loops into outer boundaries and the holes they
// contain, by depth of containment.
func nestLoops(loops [][]Vec2) []LoopSet {
	type info struct {
		loop  []Vec2
		area  float64
		depth int
	}
	infos := make([]info, len(loops))
	for i, l := range loops {
		infos[i] = info{loop: l, area: math.Abs(SignedArea(l))}
	}
	for i := range infos {
		for j := range infos {
			if i == j || infos[j].area <= infos[i].area {
				continue
			}
			if PointInLoop(infos[i].loop[0], infos[j].loop) {
				infos[i].depth++
			}
		}
	}
	var out []LoopSet
	for i, in := range infos {
		if in.depth%2 != 0 {
			continue
		}
		set := LoopSet{Outer: normalized(in.loop, true)}
		for j, other := range infos {
			if i == j || other.depth != in.depth+1 {
				continue
			}
			if PointInLoop(other.loop[0], in.loop) {
				set.Holes = append(set.Holes, normalized(other.loop, false))
			}
		}
		out = append(out, set)
	}
	return out
}

// EntityIDs returns the sketch's entity ids, for stable selection.
func (s *Sketch) EntityIDs() []string {
	out := make([]string, 0, len(s.Entities))
	for _, e := range s.Entities {
		out = append(out, e.ID)
	}
	return out
}
