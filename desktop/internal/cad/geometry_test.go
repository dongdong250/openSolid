package cad

import (
	"bytes"
	"encoding/binary"
	"math"
	"testing"
)

func sketchOnXY(ents ...*Entity) *Sketch {
	return &Sketch{ID: "s1", Name: "草图1", Support: "Front", Plane: PlaneXY(), Entities: ents}
}

func line(a, b Vec2) *Entity {
	return &Entity{ID: "l1", Kind: EntityLine, Pts: []Vec2{a, b}}
}

func circle(c Vec2, r float64) *Entity {
	return &Entity{ID: "c1", Kind: EntityCircle, Pts: []Vec2{c}, Radius: r}
}

func rect(w, h float64) []*Entity {
	a := V2(0, 0)
	b := V2(w, 0)
	c := V2(w, h)
	d := V2(0, h)
	return []*Entity{
		{ID: "l1", Kind: EntityLine, Pts: []Vec2{a, b}},
		{ID: "l2", Kind: EntityLine, Pts: []Vec2{b, c}},
		{ID: "l3", Kind: EntityLine, Pts: []Vec2{c, d}},
		{ID: "l4", Kind: EntityLine, Pts: []Vec2{d, a}},
	}
}

func TestExtrudeBoxVolume(t *testing.T) {
	s := sketchOnXY(rect(40, 20)...)
	m, err := ExtrudeSketch(s, ExtrudeOptions{Depth: 10})
	if err != nil {
		t.Fatalf("extrude: %v", err)
	}
	if got, want := m.Volume(), 40.0*20*10; math.Abs(got-want) > 1 {
		t.Fatalf("volume = %.3f, want %.3f", got, want)
	}
	d := m.Diagnose()
	if d.OpenEdges != 0 {
		t.Fatalf("mesh has %d open edges", d.OpenEdges)
	}
	if d.Inverted {
		t.Fatalf("mesh is inverted")
	}
}

func TestExtrudeCircleVolume(t *testing.T) {
	s := sketchOnXY(circle(V2(0, 0), 10))
	m, err := ExtrudeSketch(s, ExtrudeOptions{Depth: 5})
	if err != nil {
		t.Fatal(err)
	}
	want := math.Pi * 100 * 5
	if got := m.Volume(); math.Abs(got-want)/want > 0.01 {
		t.Fatalf("volume = %.3f, want ~%.3f", got, want)
	}
}

func TestExtrudeMidplane(t *testing.T) {
	s := sketchOnXY(rect(10, 10)...)
	m, err := ExtrudeSketch(s, ExtrudeOptions{Depth: 4, Midplane: true})
	if err != nil {
		t.Fatal(err)
	}
	min, max := m.Bounds()
	if math.Abs(min.Z+2) > 1e-6 || math.Abs(max.Z-2) > 1e-6 {
		t.Fatalf("midplane bounds z = [%v %v], want [-2 2]", min.Z, max.Z)
	}
}

func TestExtrudeWithHoleRegion(t *testing.T) {
	ents := rect(40, 20)
	hole := circle(V2(20, 10), 5)
	hole.ID = "c2"
	s := sketchOnXY(append(ents, hole)...)
	m, err := ExtrudeSketch(s, ExtrudeOptions{Depth: 10})
	if err != nil {
		t.Fatal(err)
	}
	want := 40.0*20*10 - math.Pi*25*10
	if got := m.Volume(); math.Abs(got-want)/want > 0.02 {
		t.Fatalf("volume = %.3f, want ~%.3f", got, want)
	}
}

func TestSubtractHole(t *testing.T) {
	body, err := ExtrudeSketch(sketchOnXY(rect(40, 20)...), ExtrudeOptions{Depth: 10})
	if err != nil {
		t.Fatal(err)
	}
	cutter := CylinderMesh(V3(20, 10, -5), V3(0, 0, 1), 3, 20, 32)
	cut := Subtract(body, cutter)
	want := 40.0*20*10 - math.Pi*9*10
	if got := cut.Volume(); math.Abs(got-want)/want > 0.02 {
		t.Fatalf("cut volume = %.3f, want ~%.3f", got, want)
	}
	// Booleans leave T-junctions at split points, so edges need not all pair
	// up; the volume is what proves the cut.
	if d := cut.Diagnose(); d.Inverted {
		t.Fatalf("cut mesh is inverted")
	}
}

func TestUnionDisjoint(t *testing.T) {
	a := BoxMesh(V3(0, 0, 0), V3(10, 10, 10))
	b := BoxMesh(V3(20, 0, 0), V3(30, 10, 10))
	u := Union(a, b)
	if got, want := u.Volume(), 2000.0; math.Abs(got-want) > 1 {
		t.Fatalf("union volume = %.3f, want %.3f", got, want)
	}
}

func TestRevolveCylinder(t *testing.T) {
	// A rectangle from x=10..20, y=0..5 revolved about the Y axis is a tube.
	ents := []*Entity{
		{ID: "l1", Kind: EntityLine, Pts: []Vec2{V2(10, 0), V2(20, 0)}},
		{ID: "l2", Kind: EntityLine, Pts: []Vec2{V2(20, 0), V2(20, 5)}},
		{ID: "l3", Kind: EntityLine, Pts: []Vec2{V2(20, 5), V2(10, 5)}},
		{ID: "l4", Kind: EntityLine, Pts: []Vec2{V2(10, 5), V2(10, 0)}},
	}
	s := sketchOnXY(ents...)
	m, err := RevolveSketch(s, RevolveOptions{AngleDeg: 360, Axis: "y"})
	if err != nil {
		t.Fatal(err)
	}
	want := math.Pi * (400 - 100) * 5
	if got := m.Volume(); math.Abs(got-want)/want > 0.03 {
		t.Fatalf("revolve volume = %.3f, want ~%.3f", got, want)
	}
}

func TestContainmentNesting(t *testing.T) {
	outer := []Vec2{V2(0, 0), V2(40, 0), V2(40, 20), V2(0, 20)}
	inner := []Vec2{V2(10, 5), V2(10, 15), V2(30, 15), V2(30, 5)}
	sets := nestLoops([][]Vec2{outer, inner})
	if len(sets) != 1 {
		t.Fatalf("got %d regions, want 1", len(sets))
	}
	if len(sets[0].Holes) != 1 {
		t.Fatalf("got %d holes, want 1", len(sets[0].Holes))
	}
	if a := SignedArea(sets[0].Outer); a <= 0 {
		t.Fatalf("outer area not counter-clockwise: %v", a)
	}
	if a := SignedArea(sets[0].Holes[0]); a >= 0 {
		t.Fatalf("hole area not clockwise: %v", a)
	}
}

func TestSTLRoundTrip(t *testing.T) {
	m, err := ExtrudeSketch(sketchOnXY(rect(10, 10)...), ExtrudeOptions{Depth: 3})
	if err != nil {
		t.Fatal(err)
	}
	var buf bytes.Buffer
	if err := m.WriteSTL(&buf); err != nil {
		t.Fatal(err)
	}
	if buf.Len() != 84+len(m.Tris)*50 {
		t.Fatalf("STL length = %d, want %d", buf.Len(), 84+len(m.Tris)*50)
	}
	n := binary.LittleEndian.Uint32(buf.Bytes()[80:84])
	if int(n) != len(m.Tris) {
		t.Fatalf("STL count = %d, want %d", n, len(m.Tris))
	}
}
