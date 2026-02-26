import { useSyncExternalStore, useCallback } from "react";

// Default collapsed/expanded state per section ID.
const DEFAULTS: Record<string, boolean> = {
  inherits: false,
  properties: false,
  methods: false,
  uses: true,
  usedBy: true,
};

const state = new Map<string, boolean>();
const listeners = new Set<() => void>();

function getOpen(id: string): boolean {
  return state.get(id) ?? DEFAULTS[id] ?? true;
}

function setOpen(id: string, open: boolean) {
  state.set(id, open);
  for (const l of listeners) l();
}

export function useSectionState(id: string): [boolean, (open: boolean) => void] {
  const open = useSyncExternalStore(
    (cb) => { listeners.add(cb); return () => listeners.delete(cb); },
    () => getOpen(id),
  );
  const setter = useCallback((v: boolean) => setOpen(id, v), [id]);
  return [open, setter];
}
