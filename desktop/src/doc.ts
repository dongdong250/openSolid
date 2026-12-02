import type { SketchView, Entity, Constraint, Snapshot } from "./mygo";

// Go returns pointer slices, so the generated client types elements as
// nullable. The kernel never emits nil elements; these helpers narrow them
// once, for the whole page.
export function entitiesOf(sk: SketchView | null | undefined): Entity[] {
  return (sk?.entities ?? []).filter((e): e is Entity => e != null);
}

export function constraintsOf(sk: SketchView | null | undefined): Constraint[] {
  return (sk?.constraints ?? []).filter((c): c is Constraint => c != null);
}

export function sketchOf(snap: Snapshot | null | undefined): SketchView | null {
  return snap?.sketch ?? null;
}
