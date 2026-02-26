import type { NodeData } from "../types";
import { KIND_COLORS } from "../types";

interface Props {
  excludedIds: string[];
  nodes: NodeData[];
  onRestore: (id: string) => void;
}

export function RestorePanel({ excludedIds, nodes, onRestore }: Props) {
  if (excludedIds.length === 0) return null;

  const excluded = nodes
    .filter((n) => excludedIds.includes(n.id))
    .sort((a, b) => a.id.localeCompare(b.id));

  return (
    <div id="restore-panel">
      <div className="restore-header">Hidden types</div>
      <ul>
        {excluded.map((n) => {
          const color = KIND_COLORS[n.kind] || "#888";
          return (
            <li key={n.id}>
              <span className="restore-name">
                <span
                  className="restore-dot"
                  style={{ background: color }}
                />
                {n.id}
              </span>
              <button
                className="restore-btn"
                onClick={(e) => {
                  e.stopPropagation();
                  onRestore(n.id);
                }}
              >
                Restore
              </button>
            </li>
          );
        })}
      </ul>
    </div>
  );
}
