import type { NodeData, GraphAPI } from "./types";

declare global {
  interface Window {
    deepscapeFindProvider?: {
      find(query: string): { total: number; selected: number };
      findNext(): { total: number; selected: number };
      findPrev(): { total: number; selected: number };
      clear(): void;
    };
  }
}

let currentData: NodeData[] = [];
let currentApi: GraphAPI | null = null;
let onFindModeChange: ((active: boolean) => void) | null = null;
let matches: string[] = [];
let matchIndex = -1;

function searchNodes(query: string): string[] {
  const lower = query.toLowerCase();
  const result: string[] = [];

  for (const node of currentData) {
    // Search: id (class name) → properties (name, type) → methods (name, signature) → inherits
    if (node.id.toLowerCase().includes(lower)) {
      result.push(node.id);
      continue;
    }

    let found = false;
    for (const prop of node.properties) {
      if (
        prop.name.toLowerCase().includes(lower) ||
        prop.type.toLowerCase().includes(lower)
      ) {
        found = true;
        break;
      }
    }
    if (found) {
      result.push(node.id);
      continue;
    }

    for (const method of node.methods) {
      if (
        method.name.toLowerCase().includes(lower) ||
        method.signature.toLowerCase().includes(lower)
      ) {
        found = true;
        break;
      }
    }
    if (found) {
      result.push(node.id);
      continue;
    }

    for (const parent of node.inherits) {
      if (parent.toLowerCase().includes(lower)) {
        found = true;
        break;
      }
    }
    if (found) {
      result.push(node.id);
    }
  }

  return result;
}

window.deepscapeFindProvider = {
  find(query: string): { total: number; selected: number } {
    matches = searchNodes(query);
    if (matches.length === 0) {
      matchIndex = -1;
      currentApi?.clearFindHighlights();
      onFindModeChange?.(false);
      return { total: 0, selected: 0 };
    }
    matchIndex = 0;
    currentApi?.highlightFindMatches(matches, matches[0]);
    onFindModeChange?.(true);
    return { total: matches.length, selected: 0 };
  },

  findNext(): { total: number; selected: number } {
    if (matches.length === 0) return { total: 0, selected: 0 };
    matchIndex = (matchIndex + 1) % matches.length;
    currentApi?.highlightFindMatches(matches, matches[matchIndex]);
    return { total: matches.length, selected: matchIndex };
  },

  findPrev(): { total: number; selected: number } {
    if (matches.length === 0) return { total: 0, selected: 0 };
    matchIndex = (matchIndex - 1 + matches.length) % matches.length;
    currentApi?.highlightFindMatches(matches, matches[matchIndex]);
    return { total: matches.length, selected: matchIndex };
  },

  clear(): void {
    matches = [];
    matchIndex = -1;
    currentApi?.clearFindHighlights();
    onFindModeChange?.(false);
  },
};

export function bindFind(
  data: NodeData[],
  api: GraphAPI,
  onFindMode: (active: boolean) => void,
) {
  currentData = data;
  currentApi = api;
  onFindModeChange = onFindMode;
}

export function unbindFind() {
  currentData = [];
  currentApi = null;
  onFindModeChange = null;
  matches = [];
  matchIndex = -1;
}
