package cad

import (
	"math"
	"testing"
)

func box20(t *testing.T) *Mesh {
	t.Helper()
	m, err := ExtrudeSketch(sketchOnXY(rect(20, 20)...), ExtrudeOptions{Depth: 20})
	if err != nil {
		t.Fatal(err)
	}
	return m
}

// verticalEdge returns the box edge parallel to Z at the given x,y.
func verticalEdge(t *testing.T, m *Mesh, x, y float64) EdgeRef {
	t.Helper()
	for _, e := range m.StructuralEdges(20) {
		dir := e.Ref.Dir()
		if math.Abs(math.Abs(dir.Z)-1) > 1e-6 {
			continue
		}
		mid := e.Ref.Mid()
		if math.Abs(mid.X-x) < 1e-3 && math.Abs(mid.Y-y) < 1e-3 {
			if !e.Convex {
				t.Fatalf("edge at %v is not convex", mid)
			}
			return e.Ref
		}
	}
	t.Fatalf("no vertical edge at (%v,%v)", x, y)
	return EdgeRef{}
}

func TestBoxEdgesAreConvexAndClosed(t *testing.T) {
	m := box20(t)
	edges := m.StructuralEdges(20)
	if len(edges) != 12 {
		t.Fatalf("got %d structural edges, want 12", len(edges))
	}
	for _, e := range edges {
		if !e.Convex {
			t.Fatalf("box edge %v..%v reported concave", e.Ref.A, e.Ref.B)
		}
		if math.Abs(e.Ref.Length()-20) > 1e-6 {
			t.Fatalf("edge length %v, want 20", e.Ref.Length())
		}
	}
}

func TestChamferOneEdgeVolume(t *testing.T) {
	m := box20(t)
	ref := verticalEdge(t, m, 20, 20)
	se, ok := MatchEdge(m.StructuralEdges(20), ref, 0.5)
	if !ok {
		t.Fatalf("edge not matched")
	}
	cut := Subtract(m, ChamferCutter(se, 2))
	// Wedge cross-section d²/2 = 2 mm², swept 20 mm.
	want := 8000.0 - 0.5*2*2*20
	if got := cut.Volume(); math.Abs(got-want) > 2 {
		t.Fatalf("chamfered volume = %.3f, want ~%.3f", got, want)
	}
}

func TestFilletOneEdgeVolume(t *testing.T) {
	m := box20(t)
	ref := verticalEdge(t, m, 20, 20)
	se, _ := MatchEdge(m.StructuralEdges(20), ref, 0.5)
	cut := Subtract(m, FilletCutter(se, 2))
	// Square minus quarter circle: (r² − πr²/4) × 20.
	want := 8000.0 - (4-math.Pi)*20
	if got := cut.Volume(); math.Abs(got-want)/want > 0.02 {
		t.Fatalf("filleted volume = %.3f, want ~%.3f", got, want)
	}
}

func TestChamferFeatureRebuild(t *testing.T) {
	d := NewDocument()
	sk := &Sketch{ID: "sk1", Plane: PlaneXY(), Entities: rect(20, 20)}
	d.Sketches = append(d.Sketches, sk)
	d.Features = append(d.Features, &Feature{
		ID: "f1", Name: "拉伸1", Kind: FeatExtrude, SketchID: "sk1", Op: "boss", Depth: 20,
	})
	res := d.Rebuild()
	if len(res.Bodies) != 1 {
		t.Fatalf("bodies = %d", len(res.Bodies))
	}
	ref := verticalEdge(t, res.Bodies[0], 20, 20)
	d.Features = append(d.Features, &Feature{
		ID: "f2", Name: "倒角1", Kind: FeatChamfer, Op: "cut", Distance: 2,
		Edges: []EdgeRef{ref},
	})
	res = d.Rebuild()
	if res.Bodies[0].Volume() > 7999 || res.Bodies[0].Volume() < 7955 {
		t.Fatalf("chamfered rebuild volume = %.3f, want ~7960", res.Bodies[0].Volume())
	}
	if d.Features[1].Error != "" {
		t.Fatalf("chamfer feature error: %s", d.Features[1].Error)
	}
}

func TestFilletFeatureMissingEdgeFails(t *testing.T) {
	d := NewDocument()
	d.Sketches = append(d.Sketches, &Sketch{ID: "sk1", Plane: PlaneXY(), Entities: rect(20, 20)})
	d.Features = append(d.Features, &Feature{ID: "f1", Name: "拉伸1", Kind: FeatExtrude, SketchID: "sk1", Op: "boss", Depth: 20})
	d.Features = append(d.Features, &Feature{
		ID: "f2", Name: "圆角1", Kind: FeatFillet, Op: "cut", Radius: 2,
		Edges: []EdgeRef{{A: V3(500, 500, 0), B: V3(500, 500, 20)}},
	})
	res := d.Rebuild()
	if d.Features[1].Error == "" {
		t.Fatalf("missing edge should fail the feature")
	}
	if math.Abs(res.Bodies[0].Volume()-8000) > 1 {
		t.Fatalf("failed feature changed geometry: volume %.3f", res.Bodies[0].Volume())
	}
}

func TestCircularPatternRotatesCopies(t *testing.T) {
	box := BoxMesh(V3(10, 0, 0), V3(20, 10, 10))
	doc := NewDocument()
	doc.Features = append(doc.Features, &Feature{ID: "f1", Name: "拉伸1", Kind: FeatExtrude, Op: "boss",
		SketchID: "", Depth: 1})
	// Build the source effect directly, as the history would after a boss.
	res := &BuildResult{Effects: map[string]*Mesh{"f1": box}, Ops: map[string]string{"f1": "boss"}}
	doc.Features = append(doc.Features, &Feature{ID: "f2", Name: "圆周阵列1", Kind: FeatCircular, Op: "boss",
		SourceFeature: "f1", Count: 4, Angle: 360, Axis: "z"})
	// Rebuild only the pattern by running the whole document through a manual
	// body set first.
	res.Bodies = []*Mesh{box}
	out, err := doc.featureMesh(doc.Features[1], res)
	if err != nil {
		t.Fatal(err)
	}
	if got := out.Volume(); math.Abs(got-3000) > 5 {
		t.Fatalf("pattern copies volume = %.3f, want 3000", got)
	}
	p := RotateMesh(box, V3(0, 0, 1), math.Pi/2)
	if math.Abs(p.Volume()-box.Volume()) > 1e-6 {
		t.Fatalf("rotation changed volume: %v vs %v", p.Volume(), box.Volume())
	}
}

func TestPrismVolume(t *testing.T) {
	sec := []Vec3{V3(0, 0, 0), V3(10, 0, 0), V3(0, 10, 0)}
	m := PrismMesh(sec, V3(0, 0, 1), 5)
	if got := m.Volume(); math.Abs(got-250) > 1e-6 {
		t.Fatalf("prism volume = %v, want 250", got)
	}
}
