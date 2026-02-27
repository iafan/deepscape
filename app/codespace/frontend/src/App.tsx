import { useEffect, useRef, useState, useCallback } from "react";
import type { GraphData, GraphState, GraphAPI } from "./types";
import { initGraph } from "./graph";
import { bindFind, unbindFind } from "./find";
import { ModeToggle } from "./components/ModeToggle";
import { InfoPanel } from "./components/InfoPanel";
import { Stats } from "./components/Stats";
import { ExcludedBadge } from "./components/ExcludedBadge";
import { RestorePanel } from "./components/RestorePanel";

interface Props {
  data: GraphData;
}

const initialState: GraphState = {
  mode: "all",
  selectedNode: null,
  excludedIds: [],
  usesNodes: [],
  usedByNodes: [],
  totalNodes: 0,
  totalEdges: 0,
};

export function App({ data }: Props) {
  const containerRef = useRef<HTMLDivElement>(null);
  const apiRef = useRef<GraphAPI | null>(null);
  const [state, setState] = useState<GraphState>(initialState);
  const [findModeIsActive, setFindModeIsActive] = useState(false);
  const [restorePanelOpen, setRestorePanelOpen] = useState(false);

  const onStateChange = useCallback((newState: GraphState) => {
    setState(newState);
  }, []);

  useEffect(() => {
    const container = containerRef.current;
    if (!container) return;

    const api = initGraph(container, data, { onStateChange });
    apiRef.current = api;
    bindFind(data.nodes, api, setFindModeIsActive);

    return () => {
      unbindFind();
      api.destroy();
      apiRef.current = null;
    };
  }, [data, onStateChange]);

  // Close restore panel when all nodes are restored
  useEffect(() => {
    if (state.excludedIds.length === 0) {
      setRestorePanelOpen(false);
    }
  }, [state.excludedIds.length]);

  const api = apiRef.current;

  return (
    <>
      <div id="graph-container" ref={containerRef} />

      <ModeToggle
        mode={state.mode}
        onSetMode={(m) => api?.setMode(m)}
      />

      <InfoPanel
        node={state.selectedNode}
        findModeIsActive={findModeIsActive}
        usesNodes={state.usesNodes}
        usedByNodes={state.usedByNodes}
        onSelectNode={(id) => api?.selectNode(id)}
        onExcludeNode={(id) => api?.excludeNode(id)}
        onExcludeKind={(kind) => api?.excludeKind(kind)}
        onDeselect={() => api?.deselect()}
      />

      <Stats
        totalNodes={state.totalNodes}
        totalEdges={state.totalEdges}
        hiddenCount={state.excludedIds.length}
      />

      <ExcludedBadge
        count={state.excludedIds.length}
        onClick={() => setRestorePanelOpen((v) => !v)}
      />

      {restorePanelOpen && (
        <RestorePanel
          excludedIds={state.excludedIds}
          nodes={data.nodes}
          onRestore={(id) => api?.restoreNode(id)}
        />
      )}
    </>
  );
}
