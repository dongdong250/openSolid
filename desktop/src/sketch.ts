import * as THREE from "three";
import type { SketchView, Entity, Vec2, Constraint } from "./mygo";
import { entitiesOf } from "./doc";
import { Viewport } from "./viewport";

export type Tool =
  | "select" | "line" | "centerline" | "circle" | "arc" | "rect"
  | "slot" | "polygon" | "ellipse" | "spline" | "point" | "dimension";

export interface SketchHost {
  addEntity(kind: string, pts: Vec2[], extra?: { radius?: number; rx?: number; ry?: number; rotation?: number; construction?: boolean }): Promise<void>;
  addRectangle(a: Vec2, b: Vec2): Promise<void>;
  addSlot(a: Vec2, b: Vec2, width: number): Promise<void>;
  addPolygon(center: Vec2, radius: number, sides: number, inscribed: boolean): Promise<void>;
  addDimension(kind: string, refs: string[], a: { entity: string; point: number }, b: { entity: string; point: number }, value: number, dir: string, pos: Vec2): Promise<void>;
  dragPoint(entity: string, point: number, pos: Vec2): Promise<void>;
  askNumber(title: string, label: string, initial: number): Promise<number | null>;
}

const GRID = 1;

export class SketchController {
  tool: Tool = "select";
  selection: string[] = [];
  selectedPoints: { entity: string; point: number }[] = [];
  sides = 6;
  inscribed = true;
  slotWidth = 10;

  private vp: Viewport;
  private host: SketchHost;
  private pending: Vec2[] = [];
  private cursor: Vec2 | null = null;
  private preview: THREE.Group;
  private dragging: { entity: string; point: number } | null = null;
  private dragTimer: number | null = null;
  private dragPending: { entity: string; point: number; pos: Vec2 } | null = null;
  private snapHint = "";
  private lastClickAt = 0;
  private lastClick: Vec2 | null = null;

  constructor(vp: Viewport, host: SketchHost) {
    this.vp = vp;
    this.host = host;
    this.preview = new THREE.Group();
    vp.scene.add(this.preview);
  }

  setTool(tool: Tool) {
    this.tool = tool;
    this.pending = [];
    this.renderPreview();
  }

  clearPending() {
    this.pending = [];
    this.renderPreview();
  }

  setSketch(_: SketchView | null) {
    this.pending = [];
    this.selection = [];
    this.selectedPoints = [];
    this.renderPreview();
  }

  /** Snaps a pointer position to the grid, an existing point or a midpoint,
   *  the way SolidWorks' sketch cursor does. */
  private snap(sk: SketchView, p: Vec2): { p: Vec2; hint: string } {
    const zoom = 12 / Math.max(1, this.vp.distance / 40);
    const tol = Math.max(0.5, zoom);
    let best: { p: Vec2; hint: string; d: number } | null = null;
    for (const e of entitiesOf(sk)) {
      for (let i = 0; i < e.pts.length; i++) {
        const d = dist2(e.pts[i]!, p);
        if (d < tol * tol && (!best || d < best.d)) best = { p: e.pts[i]!, hint: "端点", d };
      }
      if ((e.kind === "line" || e.kind === "centerline") && e.pts.length >= 2) {
        const m = { x: (e.pts[0]!.x + e.pts[1]!.x) / 2, y: (e.pts[0]!.y + e.pts[1]!.y) / 2 };
        const d = dist2(m, p);
        if (d < tol * tol && (!best || d < best.d)) best = { p: m, hint: "中点", d };
      }
    }
    if (best) return { p: best.p, hint: best.hint };
    const g = { x: Math.round(p.x / GRID) * GRID, y: Math.round(p.y / GRID) * GRID };
    const dg = dist2(g, p);
    if (dg < 0.8 * 0.8) return { p: g, hint: "" };
    return { p: { x: round2(p.x), y: round2(p.y) }, hint: "" };
  }

  setCursor(p: Vec2 | null, sk: SketchView | null) {
    this.cursor = p;
    if (p && sk) {
      const s = this.snap(sk, p);
      this.cursor = s.p;
      this.snapHint = s.hint;
    } else {
      this.snapHint = "";
    }
    this.renderPreview(sk);
  }

  onDown(ev: { sketch: Vec2 | null; shift: boolean; ctrl: boolean; x: number; y: number }, sk: SketchView | null, snap?: SketchView) {
    if (!sk || !ev.sketch) return;
    // Picking an existing point starts a drag, as SolidWorks lets you drag a
    // sketch point or an entity.
    const near = this.pickPoint(sk, ev.x, ev.y);
    if (near && this.tool === "select") {
      this.dragging = near;
      return;
    }
    if (this.tool === "select") {
      const e = this.pickEntity(sk, ev.x, ev.y);
      if (e) {
        if (ev.shift || ev.ctrl) {
          this.selection = this.selection.includes(e) ? this.selection.filter((id) => id !== e) : [...this.selection, e];
        } else {
          this.selection = [e];
        }
      } else if (!ev.shift && !ev.ctrl) {
        this.selection = [];
      }
      return;
    }
    const snapped = this.snap(sk, ev.sketch);
    this.click(sk, snapped.p, ev.shift);
  }

  onMove(ev: { sketch: Vec2 | null; x: number; y: number }, sk: SketchView | null) {
    if (!sk) return;
    if (this.dragging && ev.sketch) {
      const snapped = this.snap(sk, ev.sketch);
      this.dragPending = { ...this.dragging, pos: snapped.p };
      if (this.dragTimer === null) {
        this.dragTimer = window.setTimeout(() => this.flushDrag(), 30);
      }
      return;
    }
    this.setCursor(ev.sketch, sk);
  }

  onUp() {
    this.dragging = null;
    if (this.dragTimer !== null) {
      clearTimeout(this.dragTimer);
      this.dragTimer = null;
    }
    this.dragPending = null;
  }

  private async flushDrag() {
    this.dragTimer = null;
    const p = this.dragPending;
    if (!p) return;
    await this.host.dragPoint(p.entity, p.point, p.pos);
  }

  private click(sk: SketchView, p: Vec2, shift: boolean) {
    const now = Date.now();
    const dbl = now - this.lastClickAt < 320 && this.lastClick && dist2(this.lastClick, p) < 0.8;
    this.lastClickAt = now;
    this.lastClick = p;

    switch (this.tool) {
      case "line":
      case "centerline": {
        if (this.pending.length === 0) {
          this.pending = [p];
        } else {
          const a = this.pending[this.pending.length - 1]!;
          if (dist2(a, p) > 0.01) {
            const kind = this.tool === "line" ? "line" : "centerline";
            void this.host.addEntity(kind, [a, p]);
            this.pending = [p];
          }
        }
        break;
      }
      case "circle":
        if (this.pending.length === 0) this.pending = [p];
        else {
          const r = Math.hypot(p.x - this.pending[0]!.x, p.y - this.pending[0]!.y);
          if (r > 0.05) void this.host.addEntity("circle", [this.pending[0]!], { radius: r });
          this.pending = [];
        }
        break;
      case "arc":
        this.pending.push(p);
        if (this.pending.length === 3) {
          const [c, s, e] = this.pending as [Vec2, Vec2, Vec2];
          void this.host.addEntity("arc", [c, s, e]);
          this.pending = [];
        }
        break;
      case "rect":
        if (this.pending.length === 0) this.pending = [p];
        else {
          const a = this.pending[0]!;
          if (Math.abs(a.x - p.x) > 0.05 && Math.abs(a.y - p.y) > 0.05) void this.host.addRectangle(a, p);
          this.pending = [];
        }
        break;
      case "slot":
        if (this.pending.length < 2) {
          this.pending.push(p);
        } else {
          const [a, b] = this.pending as [Vec2, Vec2];
          const width = Math.max(0.5, 2 * segDist(p, a, b));
          this.slotWidth = round2(width);
          void this.host.addSlot(a, b, this.slotWidth);
          this.pending = [];
        }
        break;
      case "polygon":
        if (this.pending.length === 0) this.pending = [p];
        else {
          const c = this.pending[0]!;
          const r = Math.hypot(p.x - c.x, p.y - c.y);
          if (r > 0.05) void this.host.addPolygon(c, r, this.sides, this.inscribed);
          this.pending = [];
        }
        break;
      case "ellipse":
        if (this.pending.length === 0) this.pending = [p];
        else {
          const c = this.pending[0]!;
          const rx = Math.abs(p.x - c.x);
          const ry = Math.abs(p.y - c.y);
          if (rx > 0.05 && ry > 0.05) void this.host.addEntity("ellipse", [c], { rx, ry, rotation: 0 });
          this.pending = [];
        }
        break;
      case "spline":
        if (dbl && this.pending.length >= 2) {
          void this.host.addEntity("spline", this.pending);
          this.pending = [];
          break;
        }
        this.pending.push(p);
        break;
      case "point":
        void this.host.addEntity("point", [p]);
        break;
      case "dimension":
        void this.pickDimension(sk, p);
        break;
      default:
        break;
    }
    this.renderPreview(sk);
  }

  private async pickDimension(sk: SketchView, p: Vec2) {
    let entityId = this.selection.length === 1 ? this.selection[0]! : "";
    if (!entityId) {
      const hit = this.pickEntity(sk, this.vp.project(this.vp.toWorld(sk, p)).x, this.vp.project(this.vp.toWorld(sk, p)).y, 10);
      if (hit) entityId = hit;
    }
    const entity = entitiesOf(sk).find((e) => e.id === entityId);
    if (!entity) return;
    if (this.selection.length === 2 && entity.kind === "line") {
      const other = entitiesOf(sk).find((e) => e.id === this.selection.find((id) => id !== entity.id));
      if (other && other.kind === "line") {
        const a1 = this.angleOf(entity);
        const a2 = this.angleOf(other);
        const value = round2(Math.abs(((a1 - a2 + 540) % 360) - 180));
        const v = await this.host.askNumber("角度尺寸", "两条直线的夹角（度）", value);
        if (v !== null) {
          await this.host.addDimension("angle", [entity.id, other.id], { entity: entity.id, point: 0 }, { entity: other.id, point: 0 }, v, "", p);
        }
        return;
      }
    }
    if (entity.kind === "line") {
      const len = Math.hypot(entity.pts[1]!.x - entity.pts[0]!.x, entity.pts[1]!.y - entity.pts[0]!.y);
      const v = await this.host.askNumber("线性尺寸", "长度", round2(len));
      if (v !== null) {
        await this.host.addDimension("distance", [], { entity: entity.id, point: 0 }, { entity: entity.id, point: 1 }, v, "aligned", p);
      }
      return;
    }
    if (entity.kind === "circle" || entity.kind === "arc") {
      const r = entity.kind === "circle" ? entity.radius ?? 0 : Math.hypot(entity.pts[1]!.x - entity.pts[0]!.x, entity.pts[1]!.y - entity.pts[0]!.y);
      const dia = round2(r * 2);
      const v = await this.host.askNumber("直径尺寸", "直径", dia);
      if (v !== null) {
        await this.host.addDimension(entity.kind === "circle" ? "diameter" : "radius", [entity.id], { entity: entity.id, point: 0 }, { entity: entity.id, point: 0 }, v, "", p);
      }
    }
  }

  private angleOf(e: Entity): number {
    return (Math.atan2(e.pts[1]!.y - e.pts[0]!.y, e.pts[1]!.x - e.pts[0]!.x) * 180) / Math.PI;
  }

  pickPoint(sk: SketchView, x: number, y: number): { entity: string; point: number } | null {
    let best: { entity: string; point: number; d: number } | null = null;
    for (const e of entitiesOf(sk)) {
      if (e.kind === "circle") {
        continue; // its centre is draggable through Select later
      }
      for (let i = 0; i < e.pts.length; i++) {
        const pr = this.vp.project(this.vp.toWorld(sk, e.pts[i]!));
        const d = Math.hypot(pr.x - x, pr.y - y);
        if (d < 7 && (!best || d < best.d)) best = { entity: e.id, point: i, d };
      }
    }
    return best ? { entity: best.entity, point: best.point } : null;
  }

  pickEntity(sk: SketchView, x: number, y: number, tol = 6): string | null {
    let best: { id: string; d: number } | null = null;
    for (const e of entitiesOf(sk)) {
      if (e.kind === "point") {
        const pr = this.vp.project(this.vp.toWorld(sk, e.pts[0]!));
        const d = Math.hypot(pr.x - x, pr.y - y);
        if (d < tol + 2 && (!best || d < best.d)) best = { id: e.id, d };
        continue;
      }
      const pts = sampleEntity(e);
      for (let i = 0; i + 1 < pts.length; i++) {
        const a = this.vp.project(this.vp.toWorld(sk, pts[i]!));
        const b = this.vp.project(this.vp.toWorld(sk, pts[i + 1]!));
        const d = pointSegDist({ x, y }, a, b);
        if (d < tol && (!best || d < best.d)) best = { id: e.id, d };
      }
    }
    return best?.id ?? null;
  }

  private renderPreview(sk?: SketchView | null) {
    for (const c of [...this.preview.children]) {
      (c as THREE.Line).geometry?.dispose();
    }
    this.preview.clear();
    if (!sk) return;
    const addLine = (pts: Vec2[], color: string, dashed = false) => {
      if (pts.length < 2) return;
      const arr = pts.flatMap((p) => {
        const w = this.vp.toWorld(sk, p);
        return [w.x, w.y, w.z];
      });
      const geo = new THREE.BufferGeometry();
      geo.setAttribute("position", new THREE.Float32BufferAttribute(arr, 3));
      const mat = new THREE.LineDashedMaterial({ color, dashSize: 2, gapSize: 2, transparent: true, opacity: 0.9 });
      if (!dashed) mat.dashSize = 1e9;
      const line = new THREE.Line(geo, mat);
      line.computeLineDistances();
      this.preview.add(line);
    };
    if (this.cursor && this.pending.length > 0) {
      const last = this.pending[this.pending.length - 1]!;
      if (this.tool === "circle") {
        addLine([this.pending[0]!, this.cursor], "#2b7cff", true);
      } else if (this.tool === "rect") {
        const a = this.pending[0]!;
        addLine([a, { x: a.x, y: this.cursor.y }, this.cursor, { x: this.cursor.x, y: a.y }, a], "#2b7cff", true);
      } else if (this.tool === "slot" && this.pending.length === 1) {
        const a = this.pending[0]!;
        addLine([a, this.cursor], "#2b7cff", true);
      } else if (this.tool === "polygon") {
        const c = this.pending[0]!;
        const r = Math.hypot(this.cursor.x - c.x, this.cursor.y - c.y);
        const pts: Vec2[] = [];
        for (let i = 0; i <= this.sides; i++) {
          const ang = (i / this.sides) * Math.PI * 2;
          pts.push({ x: c.x + Math.cos(ang) * r, y: c.y + Math.sin(ang) * r });
        }
        addLine(pts, "#2b7cff", true);
      } else if (this.tool === "ellipse") {
        const c = this.pending[0]!;
        const rx = Math.abs(this.cursor.x - c.x), ry = Math.abs(this.cursor.y - c.y);
        const pts: Vec2[] = [];
        for (let i = 0; i <= 72; i++) {
          const a = (i / 72) * Math.PI * 2;
          pts.push({ x: c.x + Math.cos(a) * rx, y: c.y + Math.sin(a) * ry });
        }
        addLine(pts, "#2b7cff", true);
      } else {
        addLine([last, this.cursor], "#2b7cff", true);
      }
    }
    if (this.snapHint && this.cursor) {
      // a small cross marks the snapped point
      const p = this.cursor;
      const size = 2.2;
      addLine([{ x: p.x - size, y: p.y }, { x: p.x + size, y: p.y }], "#ff8b1a");
      addLine([{ x: p.x, y: p.y - size }, { x: p.x, y: p.y + size }], "#ff8b1a");
    }
    this.vp.invalidate();
  }

  snapLabel(): string {
    return this.snapHint;
  }
}

export function sampleEntity(e: Entity): Vec2[] {
  const p = e.pts;
  switch (e.kind) {
    case "line":
    case "centerline":
      return p.length >= 2 ? [p[0]!, p[1]!] : [];
    case "circle": {
      const r = e.radius ?? 0;
      const out: Vec2[] = [];
      for (let i = 0; i <= 48; i++) {
        const a = (i / 48) * Math.PI * 2;
        out.push({ x: p[0]!.x + Math.cos(a) * r, y: p[0]!.y + Math.sin(a) * r });
      }
      return out;
    }
    case "arc": {
      const c = p[0]!, r = Math.hypot(p[1]!.x - c.x, p[1]!.y - c.y);
      let a0 = Math.atan2(p[1]!.y - c.y, p[1]!.x - c.x);
      let a1 = Math.atan2(p[2]!.y - c.y, p[2]!.x - c.x);
      while (a1 <= a0) a1 += Math.PI * 2;
      const out: Vec2[] = [];
      for (let i = 0; i <= 32; i++) {
        const a = a0 + ((a1 - a0) * i) / 32;
        out.push({ x: c.x + Math.cos(a) * r, y: c.y + Math.sin(a) * r });
      }
      return out;
    }
    case "ellipse": {
      const out: Vec2[] = [];
      for (let i = 0; i <= 48; i++) {
        const a = (i / 48) * Math.PI * 2;
        out.push({ x: p[0]!.x + Math.cos(a) * (e.rx ?? 0), y: p[0]!.y + Math.sin(a) * (e.ry ?? 0) });
      }
      return out;
    }
    case "spline":
      return p;
    case "point":
      return p.length ? [p[0]!] : [];
    default:
      return [];
  }
}

/** Anchor in sketch coordinates where a dimension's label is drawn. */
export function dimensionAnchor(sk: SketchView, c: Constraint): Vec2 | null {
  const e = (id: string) => entitiesOf(sk).find((x) => x.id === id);
  if (c.kind === "diameter" || c.kind === "radius") {
    const target = e(c.refs?.[0] ?? "");
    if (!target) return null;
    const r = target.radius ?? (target.pts[1] ? Math.hypot(target.pts[1].x - target.pts[0]!.x, target.pts[1].y - target.pts[0]!.y) : 0);
    return { x: target.pts[0]!.x + r * 0.72, y: target.pts[0]!.y + r * 0.72 };
  }
  if (c.kind === "distance") {
    const a = e(c.a.entity), b = e(c.b.entity);
    if (!a || !b) return null;
    const pa = a.pts[c.a.point]!, pb = b.pts[c.b.point] ?? b.pts[0]!;
    return { x: (pa.x + pb.x) / 2, y: (pa.y + pb.y) / 2 };
  }
  if (c.kind === "angle") {
    const a = e(c.refs?.[0] ?? "");
    if (!a) return null;
    return a.pts[0] ?? null;
  }
  return null;
}

export function dimensionText(c: Constraint): string {
  const v = c.value ?? 0;
  if (c.kind === "diameter") return `⌀${round2(v)}`;
  if (c.kind === "radius") return `R${round2(v)}`;
  if (c.kind === "angle") return `${round2(v)}°`;
  return `${round2(v)}`;
}

function dist2(a: Vec2, b: Vec2) {
  return (a.x - b.x) ** 2 + (a.y - b.y) ** 2;
}

function pointSegDist(p: { x: number; y: number }, a: { x: number; y: number }, b: { x: number; y: number }) {
  const dx = b.x - a.x, dy = b.y - a.y;
  const len = dx * dx + dy * dy;
  if (len < 1e-9) return Math.hypot(p.x - a.x, p.y - a.y);
  let t = ((p.x - a.x) * dx + (p.y - a.y) * dy) / len;
  t = Math.max(0, Math.min(1, t));
  return Math.hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy));
}

export function segDist(p: Vec2, a: Vec2, b: Vec2) {
  const dx = b.x - a.x, dy = b.y - a.y;
  const len = dx * dx + dy * dy;
  if (len < 1e-9) return Math.hypot(p.x - a.x, p.y - a.y);
  const t = Math.max(0, Math.min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len));
  return Math.hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy));
}

export function round2(v: number) {
  return Math.round(v * 100) / 100;
}
