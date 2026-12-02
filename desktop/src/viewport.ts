import * as THREE from "three";
import type { Snapshot, SketchView, Entity, Vec2, Vec3, EdgeRef } from "./mygo";
import { entitiesOf } from "./doc";

export type DisplayStyle = "shadedEdges" | "shaded" | "hlv" | "hidden" | "wire";

export interface PickResult {
  point: Vec3;
  normal: Vec3;
  bodyId: string;
  distance: number;
}

export interface CanvasEvent {
  x: number;
  y: number;
  sketch: Vec2 | null;
  button: number;
  shift: boolean;
  ctrl: boolean;
  alt: boolean;
  clientX: number;
  clientY: number;
}

export interface ViewportHost {
  onCanvasDown(ev: CanvasEvent): void;
  onCanvasMove(ev: CanvasEvent): void;
  onCanvasUp(ev: CanvasEvent): void;
  onPick(hit: PickResult | null): void;
  onCursor(p: Vec2 | null): void;
  onLabelSelect?(text: string): void;
}

interface LabelSpec {
  text: string;
  pos: THREE.Vector3;
  cls: string;
  id?: string;
}

const AXIS_COLORS = { x: "#c1442e", y: "#3f8f4a", z: "#3a63b0" };

export class Viewport {
  scene = new THREE.Scene();
  camera: THREE.PerspectiveCamera;
  renderer: THREE.WebGLRenderer;
  host: ViewportHost;

  target = new THREE.Vector3(0, 0, 0);
  distance = 340;
  az = -Math.PI / 4;
  el = Math.PI / 5.5;

  bodies = new THREE.Group();
  edges = new THREE.Group();
  sketchGroup = new THREE.Group();
  helpers = new THREE.Group();
  overlayGroup = new THREE.Group();
  highlight: THREE.Mesh;

  planes: THREE.Mesh[] = [];
  planeLabels: { key: string; name: string; mesh: THREE.Mesh }[] = [];
  selectedEdges: THREE.LineSegments;
  hoverEdge: THREE.LineSegments;

  style: DisplayStyle = "shadedEdges";
  snap: Snapshot | null = null;
  sketchPlane: THREE.Plane | null = null;
  sketchBasis: { origin: THREE.Vector3; x: THREE.Vector3; y: THREE.Vector3 } | null = null;
  grid: THREE.Group;

  private raycaster = new THREE.Raycaster();
  private pointer = new THREE.Vector2();
  private labels: LabelSpec[] = [];
  private labelEls: HTMLElement[] = [];
  private overlay: HTMLElement;
  private orbit = false;
  private pan = false;
  private lastX = 0;
  private lastY = 0;
  private moved = 0;
  private animating = false;
  private triadCanvas: HTMLCanvasElement | null = null;
  private needsRender = true;

  constructor(
    canvas: HTMLCanvasElement,
    overlay: HTMLElement,
    host: ViewportHost,
  ) {
    this.host = host;
    this.overlay = overlay;
    this.camera = new THREE.PerspectiveCamera(38, 1, 0.1, 20000);
    this.camera.up.set(0, 0, 1);
    this.renderer = new THREE.WebGLRenderer({ canvas, antialias: true, alpha: false });
    this.renderer.setPixelRatio(Math.min(window.devicePixelRatio, 2));
    this.renderer.shadowMap.enabled = false;

    this.scene.background = new THREE.Color("#dde4ea");
    this.scene.add(this.bodies, this.edges, this.sketchGroup, this.helpers, this.overlayGroup);

    const hemi = new THREE.HemisphereLight("#ffffff", "#7b838c", 2.1);
    this.scene.add(hemi);
    const key = new THREE.DirectionalLight("#ffffff", 1.9);
    key.position.set(-1, -1.3, 1.6).multiplyScalar(100);
    this.scene.add(key);
    const fill = new THREE.DirectionalLight("#dfe9f5", 0.9);
    fill.position.set(1.2, 0.9, 0.4).multiplyScalar(100);
    this.scene.add(fill);

    this.grid = this.buildGrid(400, 10);
    this.helpers.add(this.grid);
    this.grid.visible = false;

    this.highlight = new THREE.Mesh(
      new THREE.BufferGeometry(),
      new THREE.MeshBasicMaterial({ color: "#2b7cff", transparent: true, opacity: 0.35, side: THREE.DoubleSide, depthTest: false }),
    );
    this.highlight.renderOrder = 5;
    this.highlight.visible = false;
    this.scene.add(this.highlight);

    // Edge selection and hover, drawn over the shaded body as SolidWorks
    // shows picked edges.
    const edgeGeo = new THREE.BufferGeometry();
    this.selectedEdges = new THREE.LineSegments(
      edgeGeo,
      new THREE.LineBasicMaterial({ color: "#2b7cff", depthTest: false, transparent: true, opacity: 0.95 }),
    );
    this.selectedEdges.renderOrder = 8;
    this.selectedEdges.frustumCulled = false;
    this.scene.add(this.selectedEdges);
    const hoverGeo = new THREE.BufferGeometry();
    this.hoverEdge = new THREE.LineSegments(
      hoverGeo,
      new THREE.LineBasicMaterial({ color: "#ff8b1a", depthTest: false }),
    );
    this.hoverEdge.renderOrder = 9;
    this.hoverEdge.frustumCulled = false;
    this.scene.add(this.hoverEdge);

    this.buildPlanes();
    this.buildOrigin();
    this.attach(canvas);
    this.resize();
    this.frame();
    new ResizeObserver(() => this.resize()).observe(canvas.parentElement!);
    const loop = () => {
      requestAnimationFrame(loop);
      if (this.animating) this.step();
      if (this.animating || this.needsRender) {
        this.updateCamera();
        this.render();
        this.drawTriad();
        this.needsRender = false;
      }
    };
    requestAnimationFrame(loop);
  }

  setTriadCanvas(canvas: HTMLCanvasElement) {
    this.triadCanvas = canvas;
  }

  /** Asks for one more frame, for callers that change the scene directly. */
  invalidate() {
    this.needsRender = true;
  }

  private buildGrid(size: number, step: number): THREE.Group {
    const g = new THREE.Group();
    const minor: number[] = [];
    const major: number[] = [];
    for (let i = -size / 2; i <= size / 2; i += step) {
      const isMajor = Math.abs(i % (step * 5)) < 1e-6;
      const arr = isMajor ? major : minor;
      arr.push(-size / 2, i, 0, size / 2, i, 0);
      arr.push(i, -size / 2, 0, i, size / 2, 0);
    }
    const mk = (arr: number[], color: string, opacity: number) => {
      const geo = new THREE.BufferGeometry();
      geo.setAttribute("position", new THREE.Float32BufferAttribute(arr, 3));
      return new THREE.LineSegments(geo, new THREE.LineBasicMaterial({ color, transparent: true, opacity }));
    };
    g.add(mk(minor, "#9fb0bf", 0.35), mk(major, "#8aa0b3", 0.55));
    g.position.z = 0;
    return g;
  }

  private buildPlanes() {
    const defs = [
      { key: "Front", name: "前视基准面", normal: new THREE.Vector3(0, 0, 1) },
      { key: "Top", name: "上视基准面", normal: new THREE.Vector3(0, 1, 0) },
      { key: "Right", name: "右视基准面", normal: new THREE.Vector3(1, 0, 0) },
    ];
    for (const d of defs) {
      const geo = new THREE.PlaneGeometry(150, 150);
      const mat = new THREE.MeshBasicMaterial({
        color: "#7fa9d6", transparent: true, opacity: 0.075, side: THREE.DoubleSide, depthWrite: false,
      });
      const mesh = new THREE.Mesh(geo, mat);
      // PlaneGeometry faces +Z: rotate so its normal is d.normal.
      mesh.quaternion.setFromUnitVectors(new THREE.Vector3(0, 0, 1), d.normal);
      mesh.userData = { plane: d.key };
      this.scene.add(mesh);
      this.planes.push(mesh);
      // outline
      const edges = new THREE.LineSegments(
        new THREE.EdgesGeometry(geo),
        new THREE.LineBasicMaterial({ color: "#7fa9d6", transparent: true, opacity: 0.5 }),
      );
      edges.quaternion.copy(mesh.quaternion);
      this.scene.add(edges);
      this.planeLabels.push({ key: d.key, name: d.name, mesh });
    }
  }

  private buildOrigin() {
    const len = 26;
    const axes: { dir: THREE.Vector3; color: string }[] = [
      { dir: new THREE.Vector3(1, 0, 0), color: AXIS_COLORS.x },
      { dir: new THREE.Vector3(0, 1, 0), color: AXIS_COLORS.y },
      { dir: new THREE.Vector3(0, 0, 1), color: AXIS_COLORS.z },
    ];
    for (const a of axes) {
      const pos: number[] = [0, 0, 0, a.dir.x * len, a.dir.y * len, a.dir.z * len];
      const geo = new THREE.BufferGeometry();
      geo.setAttribute("position", new THREE.Float32BufferAttribute(pos, 3));
      const line = new THREE.Line(geo, new THREE.LineBasicMaterial({ color: a.color, transparent: true, opacity: 0.85 }));
      this.helpers.add(line);
    }
    const origin = new THREE.Mesh(
      new THREE.SphereGeometry(1.1, 12, 10),
      new THREE.MeshBasicMaterial({ color: "#3a3f45" }),
    );
    this.helpers.add(origin);
  }

  private attach(canvas: HTMLCanvasElement) {
    canvas.addEventListener("contextmenu", (e) => e.preventDefault());
    canvas.addEventListener("pointerdown", (e) => {
      canvas.setPointerCapture(e.pointerId);
      this.lastX = e.clientX;
      this.lastY = e.clientY;
      this.moved = 0;
      const ev = this.canvasEvent(e);
      if (e.button === 1 || (e.button === 0 && e.altKey)) {
        this.orbit = !e.shiftKey;
        this.pan = e.shiftKey;
        this.animating = this.orbit || this.pan;
        return;
      }
      this.host.onCanvasDown(ev);
    });
    canvas.addEventListener("pointermove", (e) => {
      const ev = this.canvasEvent(e);
      if (this.orbit || this.pan) {
        const dx = e.clientX - this.lastX;
        const dy = e.clientY - this.lastY;
        this.lastX = e.clientX;
        this.lastY = e.clientY;
        this.moved += Math.abs(dx) + Math.abs(dy);
        if (this.orbit) {
          this.az -= dx * 0.008;
          this.el = clamp(this.el + dy * 0.008, -Math.PI / 2 + 0.05, Math.PI / 2 - 0.05);
        } else {
          const scale = this.distance * 0.0022;
          const right = new THREE.Vector3().crossVectors(new THREE.Vector3(0, 0, 1), this.camera.position.clone().sub(this.target)).normalize();
          const up = new THREE.Vector3().crossVectors(this.camera.position.clone().sub(this.target).normalize(), right).normalize();
          this.target.addScaledVector(right, -dx * scale).addScaledVector(up, -dy * scale);
        }
        this.needsRender = true;
        return;
      }
      this.host.onCanvasMove(ev);
    });
    canvas.addEventListener("pointerup", (e) => {
      if (this.orbit || this.pan) {
        this.orbit = false;
        this.pan = false;
        this.animating = false;
        this.needsRender = true;
        return;
      }
      this.host.onCanvasUp(this.canvasEvent(e));
    });
    canvas.addEventListener("pointerleave", () => this.host.onCursor(null));
    canvas.addEventListener(
      "wheel",
      (e) => {
        e.preventDefault();
        const amount = Math.exp(e.deltaY * 0.0012);
        this.distance = clamp(this.distance * amount, 4, 8000);
        this.needsRender = true;
      },
      { passive: false },
    );
  }

  private canvasEvent(e: PointerEvent): CanvasEvent {
    const rect = this.renderer.domElement.getBoundingClientRect();
    const x = e.clientX - rect.left;
    const y = e.clientY - rect.top;
    return {
      x, y,
      sketch: this.sketchPoint(x, y),
      button: e.button,
      shift: e.shiftKey,
      ctrl: e.ctrlKey || e.metaKey,
      alt: e.altKey,
      clientX: e.clientX,
      clientY: e.clientY,
    };
  }

  /** Projects the pointer onto the active sketch plane, when it faces the
   *  camera; otherwise the pointer is only useful in model space. */
  sketchPoint(x: number, y: number): Vec2 | null {
    if (!this.sketchPlane || !this.sketchBasis) return null;
    const ndc = new THREE.Vector2((x / this.renderer.domElement.clientWidth) * 2 - 1, -(y / this.renderer.domElement.clientHeight) * 2 + 1);
    this.raycaster.setFromCamera(ndc, this.camera);
    const hit = new THREE.Vector3();
    if (!this.raycaster.ray.intersectPlane(this.sketchPlane, hit)) return null;
    const d = hit.clone().sub(this.sketchBasis.origin);
    return { x: d.dot(this.sketchBasis.x), y: d.dot(this.sketchBasis.y) };
  }

  /** Picks a model edge in screen space: every rendered edge segment is
   *  projected and the nearest one within tol pixels wins. Screen-space
   *  picking keeps the hit area constant at any zoom. */
  pickEdge(x: number, y: number, tol = 10): EdgeRef | null {
    if (!this.snap) return null;
    let best: { a: Vec3; b: Vec3; d: number } | null = null;
    for (const body of this.snap.bodies) {
      for (let i = 0; i + 5 < body.edges.length; i += 6) {
        const a = { x: body.edges[i]!, y: body.edges[i + 1]!, z: body.edges[i + 2]! };
        const b = { x: body.edges[i + 3]!, y: body.edges[i + 4]!, z: body.edges[i + 5]! };
        const pa = this.project(new THREE.Vector3(a.x, a.y, a.z));
        const pb = this.project(new THREE.Vector3(b.x, b.y, b.z));
        if (pa.behind && pb.behind) continue;
        const d = segDist2D({ x, y }, pa, pb);
        if (d < tol && (!best || d < best.d)) best = { a, b, d };
      }
    }
    return best ? { a: best.a, b: best.b } : null;
  }

  /** Draws the picked edges blue and the hovered one orange, over the body. */
  setEdgeOverlay(selected: EdgeRef[], hover: EdgeRef | null) {
    const build = (list: EdgeRef[]) => {
      const arr: number[] = [];
      for (const e of list) {
        arr.push(e.a.x, e.a.y, e.a.z, e.b.x, e.b.y, e.b.z);
      }
      const g = new THREE.BufferGeometry();
      g.setAttribute("position", new THREE.Float32BufferAttribute(arr, 3));
      return g;
    };
    this.selectedEdges.geometry.dispose();
    this.selectedEdges.geometry = build(selected);
    this.selectedEdges.visible = selected.length > 0;
    this.hoverEdge.geometry.dispose();
    this.hoverEdge.geometry = build(hover ? [hover] : []);
    this.hoverEdge.visible = !!hover;
    this.invalidate();
  }

  /** Ray-casts the current pointer against the bodies. */
  pick(x: number, y: number): PickResult | null {
    const ndc = new THREE.Vector2((x / this.renderer.domElement.clientWidth) * 2 - 1, -(y / this.renderer.domElement.clientHeight) * 2 + 1);
    this.raycaster.setFromCamera(ndc, this.camera);
    const hits = this.raycaster.intersectObjects(this.bodies.children, false);
    if (hits.length === 0) return null;
    const h = hits[0];
    if (!h || !h.face) return null;
    const n = h.face.normal.clone();
    n.transformDirection(h.object.matrixWorld);
    return {
      point: { x: h.point.x, y: h.point.y, z: h.point.z },
      normal: { x: n.x, y: n.y, z: n.z },
      bodyId: h.object.userData.bodyId ?? "",
      distance: h.distance,
    };
  }

  /** Highlights the triangle the pointer is over, as SolidWorks highlights a
   *  face before selecting it. */
  highlightFace(x: number, y: number) {
    const ndc = new THREE.Vector2((x / this.renderer.domElement.clientWidth) * 2 - 1, -(y / this.renderer.domElement.clientHeight) * 2 + 1);
    this.raycaster.setFromCamera(ndc, this.camera);
    const hits = this.raycaster.intersectObjects(this.bodies.children, false);
    if (hits.length === 0) {
      this.highlight.visible = false;
      this.needsRender = true;
      return;
    }
    const h = hits[0];
    if (!h) return;
    const geo = (h.object as THREE.Mesh).geometry as THREE.BufferGeometry;
    const pos = geo.getAttribute("position");
    if (!h.face || !pos) return;
    const idx = h.face;
    const arr = [idx.a, idx.b, idx.c].map((i) => [pos.getX(i), pos.getY(i), pos.getZ(i)]).flat();
    this.highlight.geometry.dispose();
    const g = new THREE.BufferGeometry();
    g.setAttribute("position", new THREE.Float32BufferAttribute(arr, 3));
    this.highlight.geometry = g;
    this.highlight.visible = true;
    this.needsRender = true;
  }

  setSnapshot(snap: Snapshot) {
    this.snap = snap;
    this.rebuildBodies(snap);
    this.rebuildSketch(snap);
    this.needsRender = true;
  }

  private rebuildBodies(snap: Snapshot) {
    for (const child of [...this.bodies.children, ...this.edges.children]) {
      const m = child as THREE.Mesh;
      m.geometry?.dispose();
    }
    this.bodies.clear();
    this.edges.clear();
    const mat = new THREE.MeshStandardMaterial({
      color: "#c2cdd6", metalness: 0.28, roughness: 0.52, flatShading: true, side: THREE.DoubleSide,
    });
    for (const b of snap.bodies) {
      const geo = new THREE.BufferGeometry();
      geo.setAttribute("position", new THREE.Float32BufferAttribute(b.positions, 3));
      geo.setAttribute("normal", new THREE.Float32BufferAttribute(b.normals, 3));
      geo.computeBoundingSphere();
      const mesh = new THREE.Mesh(geo, mat.clone());
      mesh.userData.bodyId = b.id;
      this.bodies.add(mesh);
      if (b.edges.length > 0) {
        const eg = new THREE.BufferGeometry();
        eg.setAttribute("position", new THREE.Float32BufferAttribute(b.edges, 3));
        const lines = new THREE.LineSegments(eg, new THREE.LineBasicMaterial({ color: "#3b444d", transparent: true, opacity: 0.9 }));
        lines.renderOrder = 2;
        this.edges.add(lines);
      }
    }
    this.applyStyle();
  }

  private rebuildSketch(snap: Snapshot) {
    for (const child of [...this.sketchGroup.children]) {
      (child as THREE.Line).geometry?.dispose();
    }
    this.sketchGroup.clear();
    const sketches: SketchView[] = [];
    if (snap.sketch) sketches.push(snap.sketch);
    // Other sketches stay visible as dim references, as SolidWorks shows
    // unconsumed sketches.
    for (const s of snap.sketches) {
      if (!snap.sketch || s.id !== snap.sketch.id) sketches.push(s);
    }
    for (const s of sketches) {
      const editing = snap.sketch?.id === s.id;
      for (const e of entitiesOf(s)) {
        const pts = this.entityPoints(s, e);
        if (pts.length < 2) continue;
        const arr = pts.flatMap((p) => {
          const w = this.toWorld(s, p);
          return [w.x, w.y, w.z];
        });
        const geo = new THREE.BufferGeometry();
        geo.setAttribute("position", new THREE.Float32BufferAttribute(arr, 3));
        const color = e.construction ? "#8b98a6" : editing ? "#1c2833" : "#7d8a96";
        const line = new THREE.Line(
          geo,
          new THREE.LineBasicMaterial({ color, transparent: !editing, opacity: editing ? 1 : 0.55, linewidth: 2 }),
        );
        line.userData = { entityId: e.id, sketchId: s.id };
        this.sketchGroup.add(line);
        if (editing) {
          const pg = new THREE.BufferGeometry();
          const parr = e.pts.flatMap((p) => {
            const w = this.toWorld(s, p);
            return [w.x, w.y, w.z];
          });
          pg.setAttribute("position", new THREE.Float32BufferAttribute(parr, 3));
          const points = new THREE.Points(pg, new THREE.PointsMaterial({ color: "#0d6ac2", size: 6, sizeAttenuation: false }));
          this.sketchGroup.add(points);
        }
      }
    }
  }

  private entityPoints(s: SketchView, e: Entity): Vec2[] {
    const p = e.pts;
    switch (e.kind) {
      case "line":
      case "centerline":
        return p.length >= 2 ? [p[0]!, p[1]!] : [];
      case "circle": {
        const r = e.radius ?? 0;
        const out: Vec2[] = [];
        const n = 72;
        for (let i = 0; i <= n; i++) {
          const a = (i / n) * Math.PI * 2;
          out.push({ x: p[0]!.x + Math.cos(a) * r, y: p[0]!.y + Math.sin(a) * r });
        }
        return out;
      }
      case "arc": {
        if (p.length < 3) return [];
        const c = p[0]!;
        const r = Math.hypot(p[1]!.x - c.x, p[1]!.y - c.y);
        let a0 = Math.atan2(p[1]!.y - c.y, p[1]!.x - c.x);
        let a1 = Math.atan2(p[2]!.y - c.y, p[2]!.x - c.x);
        while (a1 <= a0) a1 += Math.PI * 2;
        const n = Math.max(10, Math.ceil((a1 - a0) * r / 1.5));
        const out: Vec2[] = [];
        for (let i = 0; i <= n; i++) {
          const a = a0 + ((a1 - a0) * i) / n;
          out.push({ x: c.x + Math.cos(a) * r, y: c.y + Math.sin(a) * r });
        }
        return out;
      }
      case "ellipse": {
        const rx = e.rx ?? 0, ry = e.ry ?? 0, rot = e.rotation ?? 0;
        const c = p[0]!;
        const out: Vec2[] = [];
        const n = 72;
        for (let i = 0; i <= n; i++) {
          const a = (i / n) * Math.PI * 2;
          const lx = Math.cos(a) * rx, ly = Math.sin(a) * ry;
          out.push({ x: c.x + lx * Math.cos(rot) - ly * Math.sin(rot), y: c.y + lx * Math.sin(rot) + ly * Math.cos(rot) });
        }
        return out;
      }
      case "spline": {
        if (p.length < 2) return [];
        if (p.length === 2) return [p[0]!, p[1]!];
        const out: Vec2[] = [];
        for (let i = 0; i + 3 < p.length; i++) {
          const [p0, p1, p2, p3] = [p[i]!, p[i + 1]!, p[i + 2]!, p[i + 3]!];
          for (let k = 0; k < 10; k++) {
            const t = k / 10, tt = t * t, ttt = tt * t;
            out.push({
              x: 0.5 * (2 * p1.x + (-p0.x + p2.x) * t + (2 * p0.x - 5 * p1.x + 4 * p2.x - p3.x) * tt + (-p0.x + 3 * p1.x - 3 * p2.x + p3.x) * ttt),
              y: 0.5 * (2 * p1.y + (-p0.y + p2.y) * t + (2 * p0.y - 5 * p1.y + 4 * p2.y - p3.y) * tt + (-p0.y + 3 * p1.y - 3 * p2.y + p3.y) * ttt),
            });
          }
        }
        out.push(p[p.length - 1]!);
        return out;
      }
      case "point":
        return [];
      default:
        return [];
    }
  }

  toWorld(s: SketchView, p: Vec2): THREE.Vector3 {
    return new THREE.Vector3(
      s.plane.origin.x + s.plane.xdir.x * p.x + s.plane.ydir.x * p.y,
      s.plane.origin.y + s.plane.xdir.y * p.x + s.plane.ydir.y * p.y,
      s.plane.origin.z + s.plane.xdir.z * p.x + s.plane.ydir.z * p.y,
    );
  }

  project(p: THREE.Vector3): { x: number; y: number; behind: boolean } {
    const v = p.clone().project(this.camera);
    const w = this.renderer.domElement.clientWidth;
    const h = this.renderer.domElement.clientHeight;
    return { x: (v.x * 0.5 + 0.5) * w, y: (-v.y * 0.5 + 0.5) * h, behind: v.z > 1 };
  }

  setSketchMode(sketch: SketchView | null) {
    if (!sketch) {
      this.sketchPlane = null;
      this.sketchBasis = null;
      this.grid.visible = false;
      this.grid.quaternion.identity();
      this.grid.position.set(0, 0, 0);
      return;
    }
    const o = sketch.plane.origin;
    const xb = sketch.plane.xdir;
    const yb = sketch.plane.ydir;
    this.sketchBasis = {
      origin: new THREE.Vector3(o.x, o.y, o.z),
      x: new THREE.Vector3(xb.x, xb.y, xb.z).normalize(),
      y: new THREE.Vector3(yb.x, yb.y, yb.z).normalize(),
    };
    const n = new THREE.Vector3().crossVectors(this.sketchBasis.x, this.sketchBasis.y).normalize();
    this.sketchPlane = new THREE.Plane().setFromNormalAndCoplanarPoint(n, this.sketchBasis.origin);
    const basis = new THREE.Matrix4().makeBasis(this.sketchBasis.x, this.sketchBasis.y, n);
    this.grid.quaternion.setFromRotationMatrix(basis);
    this.grid.position.copy(this.sketchBasis.origin);
    this.grid.visible = true;
    this.viewToPlane(n);
    this.needsRender = true;
  }

  /** Turns the camera to look at the sketch plane, as SolidWorks does when a
   *  sketch opens (正视于). The elevation stops just short of the pole:
   *  a camera looking straight along +Z with up = +Z has no defined roll,
   *  and its projection (and with it pointer-to-plane maths) breaks down. */
  viewToPlane(normal: THREE.Vector3) {
    const n = normal.clone().normalize();
    const sign = n.dot(new THREE.Vector3().subVectors(this.camera.position, this.target)) > 0 ? 1 : -1;
    const viewDir = n.clone().multiplyScalar(sign);
    const pole = Math.PI / 2 - 0.07;
    this.el = clamp(Math.asin(clamp(viewDir.z, -1, 1)), -pole, pole);
    const planar = new THREE.Vector2(viewDir.x, viewDir.y);
    this.az = planar.length() > 1e-6 ? Math.atan2(viewDir.y, viewDir.x) : this.az;
    this.target.set(0, 0, 0);
    this.needsRender = true;
  }

  setStandardView(name: "front" | "top" | "right" | "iso") {
    switch (name) {
      case "front":
        this.az = -Math.PI / 2; this.el = 0;
        break;
      case "top":
        this.az = -Math.PI / 2; this.el = Math.PI / 2 - 0.001;
        break;
      case "right":
        this.az = 0; this.el = 0;
        break;
      default:
        this.az = -Math.PI / 4; this.el = Math.PI / 5.5;
    }
    this.needsRender = true;
  }

  fit() {
    const box = new THREE.Box3();
    let any = false;
    for (const b of this.snap?.bodies ?? []) {
      if (!b.positions.length) continue;
      const geo = new THREE.BufferGeometry();
      geo.setAttribute("position", new THREE.Float32BufferAttribute(b.positions, 3));
      geo.computeBoundingBox();
      box.union(geo.boundingBox!);
      any = true;
    }
    if (!any) {
      box.set(new THREE.Vector3(-60, -60, 0), new THREE.Vector3(60, 60, 30));
    }
    const center = box.getCenter(new THREE.Vector3());
    const size = box.getSize(new THREE.Vector3());
    this.target.copy(center);
    this.distance = clamp(Math.max(size.length() * 2.2, 40), 30, 6000);
    this.needsRender = true;
  }

  setDisplayStyle(style: DisplayStyle) {
    this.style = style;
    this.applyStyle();
    this.needsRender = true;
  }

  private applyStyle() {
    for (const m of this.bodies.children) {
      const mesh = m as THREE.Mesh;
      const mat = mesh.material as THREE.MeshStandardMaterial;
      mesh.visible = this.style !== "wire";
      if (this.style === "hlv" || this.style === "hidden") {
        mat.color.set("#f3f5f7");
        mat.metalness = 0;
        mat.roughness = 0.9;
      } else {
        mat.color.set("#c2cdd6");
        mat.metalness = 0.28;
        mat.roughness = 0.52;
      }
    }
    this.edges.visible = this.style !== "shaded";
    for (const e of this.edges.children) {
      const line = e as THREE.LineSegments;
      const mat = line.material as THREE.LineBasicMaterial;
      mat.color.set(this.style === "wire" ? "#1f262c" : "#3b444d");
      mat.opacity = this.style === "hlv" || this.style === "hidden" ? 0.45 : 0.9;
    }
  }

  /** Replaces the DOM labels drawn over the viewport (plane names, dimension
   *  values) and positions them in this frame's projection. */
  setLabels(labels: LabelSpec[]) {
    this.labels = labels;
    while (this.labelEls.length < labels.length) {
      const el = document.createElement("div");
      el.className = "lbl";
      this.overlay.appendChild(el);
      this.labelEls.push(el);
    }
    for (let i = 0; i < this.labelEls.length; i++) {
      const el = this.labelEls[i]!;
      const spec = labels[i];
      if (!spec) {
        el.style.display = "none";
        continue;
      }
      el.textContent = spec.text;
      el.className = `lbl ${spec.cls}`;
      el.style.display = "";
    }
    this.needsRender = true;
  }

  private updateLabelPositions() {
    for (let i = 0; i < this.labels.length; i++) {
      const el = this.labelEls[i];
      const spec = this.labels[i];
      if (!el || !spec) continue;
      const p = this.project(spec.pos);
      if (p.behind) {
        el.style.display = "none";
        continue;
      }
      el.style.display = "";
      el.style.left = `${p.x}px`;
      el.style.top = `${p.y}px`;
    }
  }

  private updateCamera() {
    const cp = Math.cos(this.el) * this.distance;
    this.camera.position.set(
      this.target.x + Math.cos(this.az) * cp,
      this.target.y + Math.sin(this.az) * cp,
      this.target.z + Math.sin(this.el) * this.distance,
    );
    // Straight-down views need an up vector that is not the view direction.
    if (Math.abs(this.el) > 1.45) {
      this.camera.up.set(0, Math.sign(this.el) || 1, 0);
    } else {
      this.camera.up.set(0, 0, 1);
    }
    this.camera.lookAt(this.target);
  }

  private step() {
    this.needsRender = true;
  }

  private frame() {
    this.needsRender = true;
    this.fit();
  }

  private resize() {
    const parent = this.renderer.domElement.parentElement;
    if (!parent) return;
    const w = parent.clientWidth, h = parent.clientHeight;
    if (w === 0 || h === 0) return;
    this.renderer.setSize(w, h, false);
    this.camera.aspect = w / h;
    this.camera.updateProjectionMatrix();
    this.needsRender = true;
  }

  private render() {
    this.drawPlaneLabels();
    this.updateLabelPositions();
    this.renderer.render(this.scene, this.camera);
  }

  /** Plane names follow the plane's top edge in the viewport. */
  private drawPlaneLabels() {
    const extra: LabelSpec[] = [];
    for (const p of this.planeLabels) {
      const pos = new THREE.Vector3(0, 62, 0).applyQuaternion(p.mesh.quaternion);
      extra.push({ text: p.name, pos, cls: "plane" });
    }
    if (extra.length) {
      // Blend with the caller's labels without rebuilding DOM: the caller's
      // labels come first, so append the plane labels after them.
      const merged = this.labels.concat(extra);
      this.ensureLabelCount(merged.length);
      for (let i = this.labels.length; i < merged.length; i++) {
        const el = this.labelEls[i]!;
        const spec = merged[i]!;
        el.textContent = spec.text;
        el.className = `lbl ${spec.cls}`;
        const pr = this.project(spec.pos);
        el.style.display = pr.behind ? "none" : "";
        el.style.left = `${pr.x}px`;
        el.style.top = `${pr.y}px`;
      }
      for (let i = merged.length; i < this.labelEls.length; i++) this.labelEls[i]!.style.display = "none";
    }
  }

  private ensureLabelCount(n: number) {
    while (this.labelEls.length < n) {
      const el = document.createElement("div");
      el.className = "lbl";
      this.overlay.appendChild(el);
      this.labelEls.push(el);
    }
  }

  private drawTriad() {
    if (!this.triadCanvas) return;
    const ctx = this.triadCanvas.getContext("2d");
    if (!ctx) return;
    const w = this.triadCanvas.width, h = this.triadCanvas.height;
    ctx.clearRect(0, 0, w, h);
    const cx = w / 2, cy = h / 2, len = 22;
    const right = new THREE.Vector3(1, 0, 0).applyQuaternion(this.camera.quaternion);
    const upv = new THREE.Vector3(0, 1, 0).applyQuaternion(this.camera.quaternion);
    const fwd = new THREE.Vector3(0, 0, 1).applyQuaternion(this.camera.quaternion);
    const axes: [string, THREE.Vector3, string][] = [
      ["X", right, AXIS_COLORS.x], ["Y", upv, AXIS_COLORS.y], ["Z", fwd, AXIS_COLORS.z],
    ];
    for (const [name, v, color] of axes) {
      ctx.strokeStyle = color;
      ctx.lineWidth = 2;
      ctx.beginPath();
      ctx.moveTo(cx, cy);
      ctx.lineTo(cx + v.x * len, cy - v.y * len);
      ctx.stroke();
      ctx.fillStyle = color;
      ctx.font = "9px Segoe UI, sans-serif";
      ctx.fillText(name, cx + v.x * (len + 4) - 3, cy - v.y * (len + 4) + 3);
    }
  }
}

function segDist2D(p: { x: number; y: number }, a: { x: number; y: number }, b: { x: number; y: number }) {
  const dx = b.x - a.x, dy = b.y - a.y;
  const len = dx * dx + dy * dy;
  if (len < 1e-9) return Math.hypot(p.x - a.x, p.y - a.y);
  let t = ((p.x - a.x) * dx + (p.y - a.y) * dy) / len;
  t = Math.max(0, Math.min(1, t));
  return Math.hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy));
}

export function clamp(v: number, lo: number, hi: number) {
  return v < lo ? lo : v > hi ? hi : v;
}
