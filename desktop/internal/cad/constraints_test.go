package cad

import (
	"math"
	"testing"
)

func dimsForRectangle() []*Constraint {
	return []*Constraint{
		{ID: "k1", Kind: Horizontal, Refs: []string{"l1"}},
		{ID: "k2", Kind: Vertical, Refs: []string{"l2"}},
		{ID: "k8", Kind: Horizontal, Refs: []string{"l3"}},
		{ID: "k9", Kind: Vertical, Refs: []string{"l4"}},
		{ID: "k3", Kind: Coincident, A: PointRef{"l1", 1}, B: PointRef{"l2", 0}},
		{ID: "k4", Kind: Coincident, A: PointRef{"l2", 1}, B: PointRef{"l3", 0}},
		{ID: "k5", Kind: Coincident, A: PointRef{"l3", 1}, B: PointRef{"l4", 0}},
		{ID: "k6", Kind: Coincident, A: PointRef{"l4", 1}, B: PointRef{"l1", 0}},
		{ID: "k7", Kind: Fixed, A: PointRef{"l1", 0}},
		{ID: "d1", Kind: Distance, A: PointRef{"l1", 0}, B: PointRef{"l2", 0}, Dir: "horizontal", Value: 50, Driving: true},
		{ID: "d2", Kind: Distance, A: PointRef{"l2", 0}, B: PointRef{"l2", 1}, Dir: "vertical", Value: 30, Driving: true},
	}
}

func TestSolverRectangleFullyDefined(t *testing.T) {
	s := sketchOnXY(rect(40, 20)...)
	s.Constraints = dimsForRectangle()
	res := Solve(s, SolveOptions{})
	if !res.Solved {
		t.Fatalf("not solved: residual %v (%s)", res.Residual, res.Message)
	}
	if res.DOF != 0 {
		t.Fatalf("dof = %d, want 0 (%s)", res.DOF, res.Message)
	}
	w := s.Entity("l1").Pts[0].Dist(s.Entity("l2").Pts[0])
	h := s.Entity("l2").Pts[0].Dist(s.Entity("l2").Pts[1])
	if math.Abs(w-50) > 1e-6 || math.Abs(h-30) > 1e-6 {
		t.Fatalf("size = %v x %v, want 50 x 30", w, h)
	}
}

func TestSolverDragKeepsShape(t *testing.T) {
	// A rectangle with only the corner and side relations is under-defined;
	// dragging a corner moves the geometry and the loop must stay closed.
	s := sketchOnXY(rect(40, 20)...)
	s.Constraints = []*Constraint{
		{ID: "k1", Kind: Horizontal, Refs: []string{"l1"}},
		{ID: "k2", Kind: Vertical, Refs: []string{"l2"}},
		{ID: "k8", Kind: Horizontal, Refs: []string{"l3"}},
		{ID: "k9", Kind: Vertical, Refs: []string{"l4"}},
		{ID: "k3", Kind: Coincident, A: PointRef{"l1", 1}, B: PointRef{"l2", 0}},
		{ID: "k4", Kind: Coincident, A: PointRef{"l2", 1}, B: PointRef{"l3", 0}},
		{ID: "k5", Kind: Coincident, A: PointRef{"l3", 1}, B: PointRef{"l4", 0}},
		{ID: "k6", Kind: Coincident, A: PointRef{"l4", 1}, B: PointRef{"l1", 0}},
	}
	drag := &PointRef{"l2", 1}
	res := Solve(s, SolveOptions{Drag: drag, Target: V2(120, 90)})
	if !res.Solved {
		t.Fatalf("drag solve failed: %s", res.Message)
	}
	if p := s.Entity("l2").Pts[1]; math.Abs(p.X-120) > 1e-6 || math.Abs(p.Y-90) > 1e-6 {
		t.Fatalf("dragged point at %v, want (120,90)", p)
	}
	for _, c := range s.Constraints {
		if c.Kind == Coincident {
			a := s.Entity(c.A.Entity).Pts[c.A.Point]
			b := s.Entity(c.B.Entity).Pts[c.B.Point]
			if a.Dist(b) > 1e-5 {
				t.Fatalf("%s corners apart: %v", c.ID, a.Dist(b))
			}
		}
	}
}

func TestSolverPerpendicularAndRadius(t *testing.T) {
	s := &Sketch{ID: "s", Plane: PlaneXY(), Entities: []*Entity{
		{ID: "a", Kind: EntityLine, Pts: []Vec2{V2(0, 0), V2(30, 10)}},
		{ID: "b", Kind: EntityLine, Pts: []Vec2{V2(0, 0), V2(5, 30)}},
		{ID: "c", Kind: EntityCircle, Pts: []Vec2{V2(50, 0)}, Radius: 4},
	}}
	s.Constraints = []*Constraint{
		{ID: "p", Kind: Perpendicular, Refs: []string{"a", "b"}, Driving: true},
		{ID: "r", Kind: Radius, Refs: []string{"c"}, Value: 12, Driving: true},
	}
	res := Solve(s, SolveOptions{})
	if !res.Solved {
		t.Fatalf("not solved: %v %s", res.Residual, res.Message)
	}
	da := s.Entity("a").Pts[1].Sub(s.Entity("a").Pts[0])
	db := s.Entity("b").Pts[1].Sub(s.Entity("b").Pts[0])
	if math.Abs(da.Unit().Dot(db.Unit())) > 1e-5 {
		t.Fatalf("lines not perpendicular: %v", da.Unit().Dot(db.Unit()))
	}
	if math.Abs(s.Entity("c").Radius-12) > 1e-9 {
		t.Fatalf("radius = %v, want 12", s.Entity("c").Radius)
	}
}

func TestSolverReportsUnderDefined(t *testing.T) {
	s := sketchOnXY(&Entity{ID: "l", Kind: EntityLine, Pts: []Vec2{V2(0, 0), V2(10, 0)}})
	s.Constraints = []*Constraint{{ID: "h", Kind: Horizontal, Refs: []string{"l"}}}
	res := Solve(s, SolveOptions{})
	if !res.Solved {
		t.Fatalf("horizontal line should solve: %s", res.Message)
	}
	if res.DOF != 3 {
		t.Fatalf("dof = %d, want 3 (4 vars - 1 equation)", res.DOF)
	}
}

func TestTangentLineCircle(t *testing.T) {
	s := &Sketch{ID: "s", Plane: PlaneXY(), Entities: []*Entity{
		{ID: "l", Kind: EntityLine, Pts: []Vec2{V2(-10, 20), V2(10, 20)}},
		{ID: "c", Kind: EntityCircle, Pts: []Vec2{V2(0, 0)}, Radius: 8},
	}}
	s.Constraints = []*Constraint{{ID: "t", Kind: Tangent, Refs: []string{"l", "c"}, Driving: true}}
	res := Solve(s, SolveOptions{})
	if !res.Solved {
		t.Fatalf("tangent failed: %s", res.Message)
	}
	p, q := s.Entity("l").Pts[0], s.Entity("l").Pts[1]
	dir := q.Sub(p).Unit()
	d := math.Abs(dir.Cross(s.Entity("c").Pts[0].Sub(p)))
	if math.Abs(d-s.Entity("c").Radius) > 1e-4 {
		t.Fatalf("distance %v != radius %v", d, s.Entity("c").Radius)
	}
}
