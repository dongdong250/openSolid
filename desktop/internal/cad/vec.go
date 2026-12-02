package cad

import "math"

// Vec2 is a point or vector in a sketch's plane, in millimetres.
type Vec2 struct {
	X float64 `json:"x"`
	Y float64 `json:"y"`
}

// Vec3 is a point or vector in model space, in millimetres.
type Vec3 struct {
	X float64 `json:"x"`
	Y float64 `json:"y"`
	Z float64 `json:"z"`
}

func V2(x, y float64) Vec2    { return Vec2{x, y} }
func V3(x, y, z float64) Vec3 { return Vec3{x, y, z} }

func (a Vec2) Add(b Vec2) Vec2      { return Vec2{a.X + b.X, a.Y + b.Y} }
func (a Vec2) Sub(b Vec2) Vec2      { return Vec2{a.X - b.X, a.Y - b.Y} }
func (a Vec2) Scale(s float64) Vec2 { return Vec2{a.X * s, a.Y * s} }
func (a Vec2) Dot(b Vec2) float64   { return a.X*b.X + a.Y*b.Y }
func (a Vec2) Cross(b Vec2) float64 { return a.X*b.Y - a.Y*b.X }
func (a Vec2) Len() float64         { return math.Hypot(a.X, a.Y) }
func (a Vec2) Dist(b Vec2) float64  { return a.Sub(b).Len() }

// Unit returns the vector scaled to length 1, or zero for a zero vector.
func (a Vec2) Unit() Vec2 {
	l := a.Len()
	if l < 1e-12 {
		return Vec2{}
	}
	return Vec2{a.X / l, a.Y / l}
}

// Perp returns the vector rotated 90° counter-clockwise.
func (a Vec2) Perp() Vec2 { return Vec2{-a.Y, a.X} }

// Rotate returns the vector rotated by rad around the origin.
func (a Vec2) Rotate(rad float64) Vec2 {
	c, s := math.Cos(rad), math.Sin(rad)
	return Vec2{a.X*c - a.Y*s, a.X*s + a.Y*c}
}

// Angle returns the direction of the vector in radians, 0 along +X.
func (a Vec2) Angle() float64 { return math.Atan2(a.Y, a.X) }

func (a Vec3) Add(b Vec3) Vec3      { return Vec3{a.X + b.X, a.Y + b.Y, a.Z + b.Z} }
func (a Vec3) Sub(b Vec3) Vec3      { return Vec3{a.X - b.X, a.Y - b.Y, a.Z - b.Z} }
func (a Vec3) Scale(s float64) Vec3 { return Vec3{a.X * s, a.Y * s, a.Z * s} }
func (a Vec3) Dot(b Vec3) float64   { return a.X*b.X + a.Y*b.Y + a.Z*b.Z }
func (a Vec3) Len() float64         { return math.Sqrt(a.Dot(a)) }
func (a Vec3) Dist(b Vec3) float64  { return a.Sub(b).Len() }

func (a Vec3) Cross(b Vec3) Vec3 {
	return Vec3{a.Y*b.Z - a.Z*b.Y, a.Z*b.X - a.X*b.Z, a.X*b.Y - a.Y*b.X}
}

func (a Vec3) Unit() Vec3 {
	l := a.Len()
	if l < 1e-12 {
		return Vec3{}
	}
	return Vec3{a.X / l, a.Y / l, a.Z / l}
}

// Plane is a sketch support: an origin and two orthonormal in-plane axes.
// Its normal is XDir × YDir.
type Plane struct {
	Origin Vec3 `json:"origin"`
	XDir   Vec3 `json:"xdir"`
	YDir   Vec3 `json:"ydir"`
}

func (p Plane) Normal() Vec3 { return p.XDir.Cross(p.YDir).Unit() }

// ToWorld maps a sketch point onto the plane in model space.
func (p Plane) ToWorld(v Vec2) Vec3 {
	return p.Origin.Add(p.XDir.Scale(v.X)).Add(p.YDir.Scale(v.Y))
}

// ToLocal maps a model point into the plane's sketch coordinates, dropping
// the distance along the normal.
func (p Plane) ToLocal(w Vec3) Vec2 {
	d := w.Sub(p.Origin)
	return Vec2{d.Dot(p.XDir), d.Dot(p.YDir)}
}

// PlaneXY, PlaneYZ and PlaneXZ are the three standard planes, named as
// SolidWorks names them (Front, Top and Right).
func PlaneXY() Plane { return Plane{V3(0, 0, 0), V3(1, 0, 0), V3(0, 1, 0)} }
func PlaneYZ() Plane { return Plane{V3(0, 0, 0), V3(0, 1, 0), V3(0, 0, 1)} }
func PlaneXZ() Plane { return Plane{V3(0, 0, 0), V3(0, 0, 1), V3(1, 0, 0)} }

// AxisAlignedPlane builds a support from a model point and an axis-aligned
// normal, as a planar face of an axis-aligned body gives.
func AxisAlignedPlane(origin Vec3, normal Vec3) Plane {
	n := normal.Unit()
	switch {
	case math.Abs(n.X) > 0.9:
		if n.X > 0 {
			return Plane{origin, V3(0, 1, 0), V3(0, 0, 1)}
		}
		return Plane{origin, V3(0, 0, 1), V3(0, 1, 0)}
	case math.Abs(n.Y) > 0.9:
		if n.Y > 0 {
			return Plane{origin, V3(0, 0, 1), V3(1, 0, 0)}
		}
		return Plane{origin, V3(1, 0, 0), V3(0, 0, 1)}
	default:
		if n.Z > 0 {
			return Plane{origin, V3(1, 0, 0), V3(0, 1, 0)}
		}
		return Plane{origin, V3(0, 1, 0), V3(1, 0, 0)}
	}
}

// Mat4 is a column-major 4×4 matrix, as the renderer's convention writes it.
type Mat4 struct {
	M [16]float64
}

func Identity4() Mat4 {
	return Mat4{M: [16]float64{1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1}}
}

// Translate4 returns a translation matrix.
func Translate4(d Vec3) Mat4 {
	m := Identity4()
	m.M[12], m.M[13], m.M[14] = d.X, d.Y, d.Z
	return m
}

// Transform returns the point transformed by m (w = 1, no projection).
func (m Mat4) Transform(p Vec3) Vec3 {
	return Vec3{
		m.M[0]*p.X + m.M[4]*p.Y + m.M[8]*p.Z + m.M[12],
		m.M[1]*p.X + m.M[5]*p.Y + m.M[9]*p.Z + m.M[13],
		m.M[2]*p.X + m.M[6]*p.Y + m.M[10]*p.Z + m.M[14],
	}
}
