package cad

import (
	"bufio"
	"encoding/binary"
	"fmt"
	"io"
	"math"
	"sort"
)

// Tri is a triangle of a mesh, indexing Mesh.Verts.
type Tri [3]int

// Mesh is a triangle mesh: the display form of a body.
type Mesh struct {
	Verts []Vec3
	Tris  []Tri
}

func NewMesh() *Mesh { return &Mesh{} }

// Append adds another mesh, offsetting its indices.
func (m *Mesh) Append(o *Mesh) {
	if o == nil || len(o.Tris) == 0 {
		return
	}
	off := len(m.Verts)
	m.Verts = append(m.Verts, o.Verts...)
	for _, t := range o.Tris {
		m.Tris = append(m.Tris, Tri{t[0] + off, t[1] + off, t[2] + off})
	}
}

// Transform returns a copy of the mesh with every vertex transformed.
func (m *Mesh) Transform(mat Mat4) *Mesh {
	o := &Mesh{Verts: make([]Vec3, len(m.Verts)), Tris: make([]Tri, len(m.Tris))}
	for i, v := range m.Verts {
		o.Verts[i] = mat.Transform(v)
	}
	copy(o.Tris, m.Tris)
	return o
}

func (m *Mesh) Translate(d Vec3) *Mesh { return m.Transform(Translate4(d)) }

// SignedVolume returns the closed surface's volume, negative when the
// triangles face inward.
func (m *Mesh) SignedVolume() float64 {
	var v float64
	for _, t := range m.Tris {
		a, b, c := m.Verts[t[0]], m.Verts[t[1]], m.Verts[t[2]]
		v += a.Dot(b.Cross(c)) / 6
	}
	return v
}

// Orient flips every triangle when the surface faces inward, so that the
// kernel's booleans see a solid with outward normals.
func (m *Mesh) Orient() {
	if m.SignedVolume() >= 0 {
		return
	}
	for i := range m.Tris {
		m.Tris[i][1], m.Tris[i][2] = m.Tris[i][2], m.Tris[i][1]
	}
}

// Volume returns the volume, in mm³, of the closed surface.
func (m *Mesh) Volume() float64 {
	return math.Abs(m.SignedVolume())
}

// Area returns the total triangle area in mm².
func (m *Mesh) Area() float64 {
	var a float64
	for _, t := range m.Tris {
		p, q, r := m.Verts[t[0]], m.Verts[t[1]], m.Verts[t[2]]
		a += q.Sub(p).Cross(r.Sub(p)).Len() / 2
	}
	return a
}

// Center returns the average of the vertices, as the centre of mass of a
// uniform surface (good enough for centring views).
func (m *Mesh) Center() Vec3 {
	if len(m.Verts) == 0 {
		return Vec3{}
	}
	var c Vec3
	for _, v := range m.Verts {
		c = c.Add(v)
	}
	return c.Scale(1 / float64(len(m.Verts)))
}

// Bounds returns the axis-aligned box of the mesh.
func (m *Mesh) Bounds() (min, max Vec3) {
	if len(m.Verts) == 0 {
		return Vec3{}, Vec3{}
	}
	min, max = m.Verts[0], m.Verts[0]
	for _, v := range m.Verts[1:] {
		min.X, min.Y, min.Z = math.Min(min.X, v.X), math.Min(min.Y, v.Y), math.Min(min.Z, v.Z)
		max.X, max.Y, max.Z = math.Max(max.X, v.X), math.Max(max.Y, v.Y), math.Max(max.Z, v.Z)
	}
	return
}

// Diagnostics reports closedness and outward orientation of the mesh.
type Diagnostics struct {
	Triangles int     `json:"triangles"`
	Volume    float64 `json:"volume"`
	Area      float64 `json:"area"`
	OpenEdges int     `json:"openEdges"`
	Inverted  bool    `json:"inverted"`
}

// Diagnose reports the mesh's health: open edges mean the surface is not
// closed, which the kernel refuses to boolean against.
func (m *Mesh) Diagnose() Diagnostics {
	d := Diagnostics{Triangles: len(m.Tris), Area: m.Area()}
	var v float64
	for _, t := range m.Tris {
		a, b, c := m.Verts[t[0]], m.Verts[t[1]], m.Verts[t[2]]
		v += a.Dot(b.Cross(c)) / 6
	}
	d.Volume = math.Abs(v)
	d.Inverted = v < -1e-9
	if len(m.Tris) > 0 && len(m.edges()) > 0 {
		for _, e := range m.edges() {
			if !e.Shared {
				d.OpenEdges++
			}
		}
	}
	return d
}

// Edge is a unique undirected mesh edge with the faces that use it.
type Edge struct {
	A, B   int
	Faces  []int
	Shared bool
}

func (m *Mesh) edges() []Edge {
	type key struct{ a, b int }
	seen := map[key]int{}
	var out []Edge
	for fi, t := range m.Tris {
		for i := 0; i < 3; i++ {
			a, b := t[i], t[(i+1)%3]
			if a > b {
				a, b = b, a
			}
			k := key{a, b}
			if idx, ok := seen[k]; ok {
				out[idx].Faces = append(out[idx].Faces, fi)
				out[idx].Shared = true
				continue
			}
			seen[k] = len(out)
			out = append(out, Edge{A: a, B: b, Faces: []int{fi}})
		}
	}
	return out
}

// Edges returns the line segments worth drawing: those on the boundary of
// the surface and those where two faces meet at more than angleDeg.
func (m *Mesh) Edges(angleDeg float64) []Vec3 {
	edges := m.edges()
	normals := m.faceNormals()
	cosLimit := math.Cos(angleDeg * math.Pi / 180)
	out := make([]Vec3, 0, len(edges)*2)
	for _, e := range edges {
		if !e.Shared {
			out = append(out, m.Verts[e.A], m.Verts[e.B])
			continue
		}
		if len(e.Faces) >= 2 {
			n1, n2 := normals[e.Faces[0]], normals[e.Faces[1]]
			if n1.Dot(n2) < cosLimit {
				out = append(out, m.Verts[e.A], m.Verts[e.B])
			}
		}
	}
	return out
}

func (m *Mesh) faceNormals() []Vec3 {
	out := make([]Vec3, len(m.Tris))
	for i, t := range m.Tris {
		p, q, r := m.Verts[t[0]], m.Verts[t[1]], m.Verts[t[2]]
		out[i] = q.Sub(p).Cross(r.Sub(p)).Unit()
	}
	return out
}

// SmoothNormals returns per-vertex normals for indexed rendering.
func (m *Mesh) SmoothNormals() []Vec3 {
	out := make([]Vec3, len(m.Verts))
	for _, t := range m.Tris {
		p, q, r := m.Verts[t[0]], m.Verts[t[1]], m.Verts[t[2]]
		n := q.Sub(p).Cross(r.Sub(p)).Unit()
		out[t[0]] = out[t[0]].Add(n)
		out[t[1]] = out[t[1]].Add(n)
		out[t[2]] = out[t[2]].Add(n)
	}
	for i := range out {
		out[i] = out[i].Unit()
	}
	return out
}

// Weld merges vertices that lie within tolerance, so that booleans and
// unions produce a shared surface.
func (m *Mesh) Weld(tol float64) *Mesh {
	inv := 1 / tol
	key := func(v Vec3) [3]int64 {
		return [3]int64{int64(math.Round(v.X * inv)), int64(math.Round(v.Y * inv)), int64(math.Round(v.Z * inv))}
	}
	idx := map[[3]int64]int{}
	out := &Mesh{}
	for _, t := range m.Tris {
		var nt Tri
		for i := 0; i < 3; i++ {
			v := m.Verts[t[i]]
			k := key(v)
			if id, ok := idx[k]; ok {
				nt[i] = id
				continue
			}
			idx[k] = len(out.Verts)
			nt[i] = len(out.Verts)
			out.Verts = append(out.Verts, v)
		}
		if nt[0] == nt[1] || nt[1] == nt[2] || nt[0] == nt[2] {
			continue
		}
		out.Tris = append(out.Tris, nt)
	}
	return out
}

// WriteSTL writes the mesh as binary STL, which every 3D printer slicer and
// most CAD packages read.
func (m *Mesh) WriteSTL(w io.Writer) error {
	bw := bufio.NewWriter(w)
	header := make([]byte, 80)
	copy(header, "openSolid (Go, mygo) binary STL")
	bw.Write(header)
	count := make([]byte, 4)
	binary.LittleEndian.PutUint32(count, uint32(len(m.Tris)))
	bw.Write(count)
	for _, t := range m.Tris {
		p, q, r := m.Verts[t[0]], m.Verts[t[1]], m.Verts[t[2]]
		n := q.Sub(p).Cross(r.Sub(p)).Unit()
		var buf [50]byte
		vals := []float32{
			float32(n.X), float32(n.Y), float32(n.Z),
			float32(p.X), float32(p.Y), float32(p.Z),
			float32(q.X), float32(q.Y), float32(q.Z),
			float32(r.X), float32(r.Y), float32(r.Z),
		}
		for i, f := range vals {
			binary.LittleEndian.PutUint32(buf[i*4:], math.Float32bits(f))
		}
		buf[48], buf[49] = 0, 0
		bw.Write(buf[:])
	}
	if err := bw.Flush(); err != nil {
		return err
	}
	return nil
}

// Description is a one-line summary for the status bar.
func (m *Mesh) Description() string {
	d := m.Diagnose()
	return fmt.Sprintf("%d 个三角面 · %d 条开边 · 体积 %.2f mm³", d.Triangles, d.OpenEdges, d.Volume)
}

// SortByZ orders triangles for a stable render order, mostly for tests.
func (m *Mesh) SortByZ() {
	sort.SliceStable(m.Tris, func(i, j int) bool {
		return m.Verts[m.Tris[i][0]].Z < m.Verts[m.Tris[j][0]].Z
	})
}
