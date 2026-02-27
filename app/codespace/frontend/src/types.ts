export type Mode = "all" | "uses" | "usedBy";

export interface NodeData {
  id: string;
  kind: string;
  file: string;
  line: number;
  loc: number;
  inherits: string[];
  properties: { name: string; type: string; line: number }[];
  methods: { name: string; signature: string; line: number }[];
}

export interface EdgeData {
  from: string;
  to: string;
  weight: number;
}

export interface GraphData {
  nodes: NodeData[];
  edges: EdgeData[];
}

export interface ConnectedNode {
  id: string;
  weight: number;
}

export interface GraphState {
  mode: Mode;
  selectedNode: NodeData | null;
  excludedIds: string[];
  usesNodes: ConnectedNode[];
  usedByNodes: ConnectedNode[];
  totalNodes: number;
  totalEdges: number;
}

export interface GraphAPI {
  selectNode(id: string): void;
  deselect(): void;
  excludeNode(id: string): void;
  excludeKind(kind: string): void;
  restoreNode(id: string): void;
  setMode(mode: Mode): void;
  highlightFindMatches(matchIds: string[], activeId: string | null): void;
  clearFindHighlights(): void;
  destroy(): void;
}

export interface GraphCallbacks {
  onStateChange(state: GraphState): void;
}

export const KIND_COLORS: Record<string, string> = {
  class: "#4a9eff",
  struct: "#4adb7a",
  protocol: "#f5a623",
  enum: "#b07aff",
};
