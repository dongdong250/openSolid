package cad

import (
	"fmt"
	"math"
)

// Sketch is a 2D profile on a support: entities and the constraints that
// relate them. Its points are the solver's variables.
type Sketch struct {
	ID          string        `json:"id"`
	Name        string        `json:"name"`
	Support     string        `json:"support"`
	Plane       Plane         `json:"plane"`
	Entities    []*Entity     `json:"entities"`
	Constraints []*Constraint `json:"constraints"`
}

// Entity returns an entity by id.
func (s *Sketch) Entity(id string) *Entity {
	for _, e := range s.Entities {
		if e.ID == id {
			return e
		}
	}
	return nil
}

// RemoveEntity deletes an entity and every constraint that references it.
func (s *Sketch) RemoveEntity(id string) bool {
	removed := false
	out := s.Entities[:0]
	for _, e := range s.Entities {
		if e.ID == id {
			removed = true
			continue
		}
		out = append(out, e)
	}
	s.Entities = out
	kept := s.Constraints[:0]
	for _, c := range s.Constraints {
		if c.A.Entity == id || c.B.Entity == id || contains(c.Refs, id) {
			continue
		}
		kept = append(kept, c)
	}
	s.Constraints = kept
	return removed
}

func contains(list []string, v string) bool {
	for _, s := range list {
		if s == v {
			return true
		}
	}
	return false
}

// ConstraintKind names a geometric relation or a driving dimension.
type ConstraintKind string

// Constraint kinds, matching SolidWorks' relation names.
const (
	Coincident    ConstraintKind = "coincident"
	Horizontal    ConstraintKind = "horizontal"
	Vertical      ConstraintKind = "vertical"
	Parallel      ConstraintKind = "parallel"
	Perpendicular ConstraintKind = "perpendicular"
	Tangent       ConstraintKind = "tangent"
	Concentric    ConstraintKind = "concentric"
	Equal         ConstraintKind = "equal"
	Midpoint      ConstraintKind = "midpoint"
	PointOnLine   ConstraintKind = "pointOnLine"
	PointOnCircle ConstraintKind = "pointOnCircle"
	Symmetric     ConstraintKind = "symmetric"
	Fixed         ConstraintKind = "fixed"
	Distance      ConstraintKind = "distance"
	Radius        ConstraintKind = "radius"
	Diameter      ConstraintKind = "diameter"
	AngleRel      ConstraintKind = "angle"
	EqualRadius   ConstraintKind = "equalRadius"
	Colinear      ConstraintKind = "collinear"
)

// PointRef names a point of an entity: 0 start (or centre), 1 end, 2 arc end.
type PointRef struct {
	Entity string `json:"entity"`
	Point  int    `json:"point"`
}

// Constraint relates points and entities. Driving constraints carry a value
// that the solver must satisfy; driven ("reference") dimensions only measure.
type Constraint struct {
	ID      string         `json:"id"`
	Kind    ConstraintKind `json:"kind"`
	A       PointRef       `json:"a"`
	B       PointRef       `json:"b"`
	Refs    []string       `json:"refs,omitempty"`
	Value   float64        `json:"value,omitempty"`
	Dir     string         `json:"dir,omitempty"`
	Driving bool           `json:"driving"`
	Pos     Vec2           `json:"pos,omitempty"`
}

// SolveOptions tunes the constraint solver.
type SolveOptions struct {
	// Drag moves one point to Target before solving, and holds it there.
	Drag   *PointRef
	Target Vec2
	// MaxIter caps the Levenberg–Marquardt iterations (default 60).
	MaxIter int
	// Tolerance is the residual norm the solve aims at (default 1e-8).
	Tolerance float64
}

// SolveResult reports how a solve ended.
type SolveResult struct {
	Solved      bool     `json:"solved"`
	Degrees     int      `json:"degrees"`
	DOF         int      `json:"dof"`
	Residual    float64  `json:"residual"`
	Iterations  int      `json:"iterations"`
	Message     string   `json:"message"`
	Conflicting []string `json:"conflicting,omitempty"`
}

type varKey struct {
	entity string
	point  int // -1 means radius
}

type solver struct {
	s      *Sketch
	keys   []varKey
	index  map[varKey]int // base variable index of each key
	n      int            // number of scalar variables
	frozen map[varKey]bool
}

func newSolver(s *Sketch) *solver {
	sol := &solver{s: s, index: map[varKey]int{}, frozen: map[varKey]bool{}}
	n := 0
	for _, e := range s.Entities {
		if e.Kind == EntityEllipse {
			continue // fixed parameters, no solver variables
		}
		for i := range e.Pts {
			k := varKey{e.ID, i}
			if _, ok := sol.index[k]; !ok {
				sol.index[k] = n
				n += 2
				sol.keys = append(sol.keys, k)
			}
		}
		if e.Kind == EntityCircle {
			k := varKey{e.ID, -1}
			if _, ok := sol.index[k]; !ok {
				sol.index[k] = n
				n++
				sol.keys = append(sol.keys, k)
			}
		}
	}
	sol.n = n
	return sol
}

// value reads a variable, writing point coordinates and radii.
func (sol *solver) get(k varKey, comp int) float64 {
	e := sol.s.Entity(k.entity)
	if e == nil || k.point < 0 || k.point >= len(e.Pts) {
		return 0
	}
	return []float64{e.Pts[k.point].X, e.Pts[k.point].Y}[comp]
}

func (sol *solver) set(k varKey, comp int, v float64) {
	e := sol.s.Entity(k.entity)
	if e == nil {
		return
	}
	if k.point < 0 {
		e.Radius = v
		return
	}
	if k.point >= len(e.Pts) {
		return
	}
	if comp == 0 {
		e.Pts[k.point].X = v
	} else {
		e.Pts[k.point].Y = v
	}
}

func (sol *solver) nvars() int {
	return sol.n
}

// flatIndex maps a key/component to a variable index.
func (sol *solver) flatIndex(k varKey, comp int) int {
	i, ok := sol.index[k]
	if !ok {
		return -1
	}
	if k.point < 0 {
		return i
	}
	return i + comp
}

func (sol *solver) readAll() []float64 {
	x := make([]float64, sol.nvars())
	for _, k := range sol.keys {
		i := sol.index[k]
		if k.point < 0 {
			x[i] = sol.s.Entity(k.entity).Radius
			continue
		}
		x[i] = sol.s.Entity(k.entity).Pts[k.point].X
		x[i+1] = sol.s.Entity(k.entity).Pts[k.point].Y
	}
	return x
}

func (sol *solver) writeAll(x []float64) {
	for _, k := range sol.keys {
		i := sol.index[k]
		if k.point < 0 {
			sol.s.Entity(k.entity).Radius = x[i]
			continue
		}
		e := sol.s.Entity(k.entity)
		e.Pts[k.point].X = x[i]
		e.Pts[k.point].Y = x[i+1]
	}
}

func (sol *solver) point(r PointRef) Vec2 {
	if e := sol.s.Entity(r.Entity); e != nil {
		if p, ok := e.PointAt(r.Point); ok {
			return p
		}
	}
	return Vec2{}
}

func (sol *solver) radiusOf(id string) float64 {
	if e := sol.s.Entity(id); e != nil {
		return e.RadiusAt()
	}
	return 0
}

func (sol *solver) center(id string) Vec2 {
	if e := sol.s.Entity(id); e != nil && len(e.Pts) > 0 {
		return e.Pts[0]
	}
	return Vec2{}
}

// dirOf returns an entity's direction, from its first to its last point.
func (sol *solver) dirOf(id string) Vec2 {
	e := sol.s.Entity(id)
	if e == nil || len(e.Pts) < 2 {
		return Vec2{}
	}
	if e.Kind == EntityArc {
		return e.Pts[2].Sub(e.Pts[0])
	}
	return e.Pts[len(e.Pts)-1].Sub(e.Pts[0])
}

// residuals evaluates every constraint. Driving dimensions become equations
// with their value; driven dimensions produce none.
func (sol *solver) residuals() []float64 {
	var out []float64
	add := func(v ...float64) { out = append(out, v...) }
	for _, c := range sol.s.Constraints {
		switch c.Kind {
		case Coincident:
			a, b := sol.point(c.A), sol.point(c.B)
			add(a.X-b.X, a.Y-b.Y)
		case Horizontal:
			p, q := sol.linePoints(c)
			add(p.Y - q.Y)
		case Vertical:
			p, q := sol.linePoints(c)
			add(p.X - q.X)
		case Parallel:
			d1, d2 := sol.dirOf(c.Refs[0]), sol.dirOf(c.Refs[1])
			add(d1.Unit().Cross(d2.Unit()))
		case Perpendicular:
			d1, d2 := sol.dirOf(c.Refs[0]), sol.dirOf(c.Refs[1])
			add(d1.Unit().Dot(d2.Unit()))
		case Colinear:
			d1, d2 := sol.dirOf(c.Refs[0]), sol.dirOf(c.Refs[1])
			add(d1.Unit().Cross(d2.Unit()))
			p := sol.point(PointRef{c.Refs[1], 0})
			q := sol.point(PointRef{c.Refs[0], 0})
			add(d1.Unit().Cross(p.Sub(q)))
		case Tangent:
			lineID, circID := c.Refs[0], c.Refs[1]
			if le0 := sol.s.Entity(lineID); le0 != nil && le0.Kind == EntityCircle {
				lineID, circID = circID, lineID
			}
			le := sol.s.Entity(lineID)
			if le == nil || len(le.Pts) < 2 {
				continue
			}
			a, b := le.Pts[0], le.Pts[1]
			dir := b.Sub(a).Unit()
			dist := math.Abs(dir.Cross(sol.center(circID).Sub(a)))
			add(dist - sol.radiusOf(circID))
		case Concentric:
			a, b := sol.center(c.Refs[0]), sol.center(c.Refs[1])
			add(a.X-b.X, a.Y-b.Y)
		case Equal, EqualRadius:
			e1, e2 := sol.s.Entity(c.Refs[0]), sol.s.Entity(c.Refs[1])
			if e1 == nil || e2 == nil {
				continue
			}
			if e1.Kind == EntityCircle || e1.Kind == EntityArc {
				add(e1.RadiusAt() - e2.RadiusAt())
			} else {
				add(sol.length(e1) - sol.length(e2))
			}
		case Midpoint:
			m := sol.point(c.A)
			e := sol.s.Entity(first(c.Refs))
			if e == nil || len(e.Pts) < 2 {
				continue
			}
			mid := e.Pts[0].Add(e.Pts[len(e.Pts)-1]).Scale(0.5)
			add(m.X-mid.X, m.Y-mid.Y)
		case PointOnLine:
			p := sol.point(c.A)
			e := sol.s.Entity(first(c.Refs))
			if e == nil || len(e.Pts) < 2 {
				continue
			}
			dir := e.Pts[1].Sub(e.Pts[0]).Unit()
			add(dir.Cross(p.Sub(e.Pts[0])))
		case PointOnCircle:
			p := sol.point(c.A)
			add(p.Dist(sol.center(first(c.Refs))) - sol.radiusOf(first(c.Refs)))
		case Symmetric:
			a, b := sol.point(c.A), sol.point(c.B)
			e := sol.s.Entity(first(c.Refs))
			if e == nil || len(e.Pts) < 2 {
				continue
			}
			axis := e.Pts[1].Sub(e.Pts[0]).Unit()
			mid := a.Add(b).Scale(0.5)
			add(axis.Cross(mid.Sub(e.Pts[0])), axis.Dot(b.Sub(a)))
		case Distance:
			if !c.Driving {
				continue
			}
			a, b := sol.point(c.A), sol.point(c.B)
			switch c.Dir {
			case "horizontal":
				add(math.Abs(a.X-b.X) - c.Value)
			case "vertical":
				add(math.Abs(a.Y-b.Y) - c.Value)
			default:
				add(a.Dist(b) - c.Value)
			}
		case Radius:
			if c.Driving {
				add(sol.radiusOf(first(c.Refs)) - c.Value)
			}
		case Diameter:
			if c.Driving {
				add(2*sol.radiusOf(first(c.Refs)) - c.Value)
			}
		case AngleRel:
			if c.Driving {
				d1, d2 := sol.dirOf(c.Refs[0]), sol.dirOf(c.Refs[1])
				ang := math.Atan2(d1.Cross(d2), d1.Dot(d2))
				add(math.Remainder(ang-math.Abs(c.Value)*math.Pi/180, 2*math.Pi))
			}
		}
	}
	return out
}

func first(list []string) string {
	if len(list) == 0 {
		return ""
	}
	return list[0]
}

func (sol *solver) length(e *Entity) float64 {
	if len(e.Pts) < 2 {
		return 0
	}
	return e.Pts[0].Dist(e.Pts[len(e.Pts)-1])
}

// linePoints returns the two points a horizontal/vertical constraint applies
// to: explicit refs, or the endpoints of the entity named in Refs.
func (sol *solver) linePoints(c *Constraint) (Vec2, Vec2) {
	if c.A.Entity != "" || c.B.Entity != "" {
		return sol.point(c.A), sol.point(c.B)
	}
	e := sol.s.Entity(first(c.Refs))
	if e == nil || len(e.Pts) < 2 {
		return Vec2{}, Vec2{}
	}
	return e.Pts[0], e.Pts[len(e.Pts)-1]
}

// fixedVars lists the variables a solve must leave alone: Fixed constraints,
// and the point being dragged.
func (sol *solver) fixedVars(opts SolveOptions) {
	for _, c := range sol.s.Constraints {
		if c.Kind != Fixed {
			continue
		}
		if c.A.Entity != "" {
			e := sol.s.Entity(c.A.Entity)
			if e != nil {
				if e.Kind == EntityCircle && c.A.Point < 0 {
					sol.frozen[varKey{e.ID, -1}] = true
				} else {
					sol.frozen[varKey{e.ID, c.A.Point}] = true
				}
			}
		}
		for _, id := range c.Refs {
			if e := sol.s.Entity(id); e != nil {
				for i := range e.Pts {
					sol.frozen[varKey{e.ID, i}] = true
				}
			}
		}
		if c.B.Entity != "" {
			sol.frozen[varKey{c.B.Entity, c.B.Point}] = true
		}
	}
	if opts.Drag != nil {
		sol.frozen[varKey{opts.Drag.Entity, opts.Drag.Point}] = true
	}
}

// Solve moves the sketch's points until every driving constraint holds, by
// damped least squares (Levenberg–Marquardt) with a numerical Jacobian.
func Solve(s *Sketch, opts SolveOptions) SolveResult {
	if opts.MaxIter == 0 {
		opts.MaxIter = 60
	}
	if opts.Tolerance == 0 {
		opts.Tolerance = 1e-8
	}
	sol := newSolver(s)
	sol.fixedVars(opts)
	if opts.Drag != nil {
		if e := s.Entity(opts.Drag.Entity); e != nil && opts.Drag.Point < len(e.Pts) {
			e.Pts[opts.Drag.Point] = opts.Target
		}
	}

	// Free variables exclude the frozen ones.
	active := make([]int, 0, sol.nvars())
	for _, k := range sol.keys {
		i := sol.index[k]
		if k.point < 0 {
			if !sol.frozen[k] {
				active = append(active, i)
			}
			continue
		}
		if sol.frozen[k] {
			continue
		}
		active = append(active, i, i+1)
	}
	if len(active) == 0 {
		r := sol.residuals()
		return SolveResult{Solved: norm(r) < 1e-6, Residual: norm(r), Message: "没有可移动的几何"}
	}

	res := SolveResult{}
	r := sol.residuals()
	lambda := 1e-3
	for iter := 0; iter < opts.MaxIter; iter++ {
		res.Iterations = iter + 1
		cur := norm(r)
		res.Residual = cur
		if cur <= opts.Tolerance || len(r) == 0 {
			break
		}
		x := sol.readAll()
		jac := make([][]float64, len(r))
		for i := range jac {
			jac[i] = make([]float64, len(active))
		}
		const h = 1e-7
		for ai, vi := range active {
			old := x[vi]
			x[vi] = old + h
			sol.writeAll(x)
			rp := sol.residuals()
			x[vi] = old
			sol.writeAll(x)
			for ri := range r {
				if ri < len(rp) {
					jac[ri][ai] = (rp[ri] - r[ri]) / h
				}
			}
		}
		// Normal equations: (JᵀJ + λ diag) dx = -Jᵀr
		n := len(active)
		ata := make([][]float64, n)
		atb := make([]float64, n)
		for i := 0; i < n; i++ {
			ata[i] = make([]float64, n)
			for k := range r {
				atb[i] -= jac[k][i] * r[k]
			}
		}
		for i := 0; i < n; i++ {
			for j := i; j < n; j++ {
				var sum float64
				for k := range r {
					sum += jac[k][i] * jac[k][j]
				}
				ata[i][j], ata[j][i] = sum, sum
			}
			ata[i][i] += lambda * math.Max(ata[i][i], 1e-9)
		}
		dx, ok := solveDense(ata, atb)
		if !ok {
			break
		}
		x = sol.readAll()
		prev := append([]float64{}, x...)
		for ai, vi := range active {
			x[vi] += dx[ai]
		}
		sol.writeAll(x)
		r2 := sol.residuals()
		if norm(r2) < cur {
			r = r2
			lambda = math.Max(lambda*0.5, 1e-9)
		} else {
			sol.writeAll(prev)
			lambda *= 4
		}
		if lambda > 1e9 {
			break
		}
	}
	res.Residual = norm(r)
	res.Solved = res.Residual < 1e-5
	res.DOF = dof(s)
	res.Degrees = res.DOF
	switch {
	case !res.Solved:
		res.Message = "约束无法同时满足"
		for _, c := range s.Constraints {
			res.Conflicting = append(res.Conflicting, c.ID)
		}
	case res.DOF == 0:
		res.Message = "完全定义"
	case res.DOF > 0:
		res.Message = fmt.Sprintf("欠定义（%d 个自由度）", res.DOF)
	default:
		res.Message = "过定义"
	}
	return res
}

func norm(v []float64) float64 {
	var s float64
	for _, x := range v {
		s += x * x
	}
	return math.Sqrt(s)
}

// solveDense solves a small dense linear system by Gaussian elimination with
// partial pivoting.
func solveDense(a [][]float64, b []float64) ([]float64, bool) {
	n := len(b)
	m := make([][]float64, n)
	for i := range m {
		m[i] = append(append([]float64{}, a[i]...), b[i])
	}
	for col := 0; col < n; col++ {
		piv := col
		for r := col + 1; r < n; r++ {
			if math.Abs(m[r][col]) > math.Abs(m[piv][col]) {
				piv = r
			}
		}
		if math.Abs(m[piv][col]) < 1e-14 {
			return nil, false
		}
		m[col], m[piv] = m[piv], m[col]
		p := m[col][col]
		for c := col; c <= n; c++ {
			m[col][c] /= p
		}
		for r := 0; r < n; r++ {
			if r == col {
				continue
			}
			f := m[r][col]
			if f == 0 {
				continue
			}
			for c := col; c <= n; c++ {
				m[r][c] -= f * m[col][c]
			}
		}
	}
	out := make([]float64, n)
	for i := range out {
		out[i] = m[i][n]
	}
	return out, true
}

// dof counts the variables left free after the constraints, by the rank of
// the Jacobian at the current solution.
func dof(s *Sketch) int {
	sol := newSolver(s)
	sol.fixedVars(SolveOptions{})
	active := make([]int, 0, sol.nvars())
	for _, k := range sol.keys {
		i := sol.index[k]
		if k.point < 0 {
			if !sol.frozen[k] {
				active = append(active, i)
			}
			continue
		}
		if sol.frozen[k] {
			continue
		}
		active = append(active, i, i+1)
	}
	r := sol.residuals()
	if len(r) == 0 {
		return len(active)
	}
	x := sol.readAll()
	jac := make([][]float64, len(r))
	for i := range jac {
		jac[i] = make([]float64, len(active))
	}
	const h = 1e-6
	for ai, vi := range active {
		old := x[vi]
		x[vi] = old + h
		sol.writeAll(x)
		rp := sol.residuals()
		x[vi] = old
		sol.writeAll(x)
		for ri := range r {
			if ri < len(rp) {
				jac[ri][ai] = (rp[ri] - r[ri]) / h
			}
		}
	}
	rank := matrixRank(jac, 1e-6)
	return len(active) - rank
}

func matrixRank(a [][]float64, tol float64) int {
	if len(a) == 0 || len(a[0]) == 0 {
		return 0
	}
	m := make([][]float64, len(a))
	for i := range a {
		m[i] = append([]float64{}, a[i]...)
	}
	rows, cols := len(m), len(m[0])
	rank := 0
	for col := 0; col < cols && rank < rows; col++ {
		piv := -1
		best := tol
		for r := rank; r < rows; r++ {
			if v := math.Abs(m[r][col]); v > best {
				piv, best = r, v
			}
		}
		if piv < 0 {
			continue
		}
		m[rank], m[piv] = m[piv], m[rank]
		p := m[rank][col]
		for c := col; c < cols; c++ {
			m[rank][c] /= p
		}
		for r := 0; r < rows; r++ {
			if r == rank {
				continue
			}
			f := m[r][col]
			if math.Abs(f) < 1e-18 {
				continue
			}
			for c := col; c < cols; c++ {
				m[r][c] -= f * m[rank][c]
			}
		}
		rank++
	}
	return rank
}
