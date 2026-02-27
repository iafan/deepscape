import { type ReactNode } from "react";
import type { NodeData, ConnectedNode } from "../types";
import { KIND_COLORS } from "../types";
import { useSectionState } from "./sectionState";
import { ChevronDown, ChevronRight, X } from "lucide-react";

interface Props {
  node: NodeData | null;
  findModeIsActive: boolean;
  usesNodes: ConnectedNode[];
  usedByNodes: ConnectedNode[];
  onSelectNode: (id: string) => void;
  onExcludeNode: (id: string) => void;
  onExcludeKind: (kind: string) => void;
  onDeselect: () => void;
}

function Section({ id, title, count, children }: {
  id: string;
  title: string;
  count?: number;
  children: ReactNode;
}) {
  const [open, setOpen] = useSectionState(id);
  return (
    <div className="section">
      <h3 className="section-toggle" onClick={() => setOpen(!open)}>
        <span className="section-arrow">
          {open ? <ChevronDown size={14} /> : <ChevronRight size={14} />}
        </span>
        {title}
        {count !== undefined && <span className="type"> {count}</span>}
      </h3>
      {open && children}
    </div>
  );
}

export function InfoPanel({
  node,
  findModeIsActive,
  usesNodes,
  usedByNodes,
  onSelectNode,
  onExcludeNode,
  onExcludeKind,
  onDeselect,
}: Props) {
  const findClass = findModeIsActive ? " find-active" : "";

  if (!node) {
    return <div id="info-panel" className={findClass.trim()} />;
  }

  const color = KIND_COLORS[node.kind] || "#888";

  return (
    <div id="info-panel" className={"open" + findClass}>
      <div className="panel-sticky-header">
        <div className="panel-header">
          <h2>{node.id}</h2>
          <button className="close-btn" onClick={onDeselect}><X size={16} /></button>
        </div>
        <span
          className="kind-badge"
          style={{ background: `${color}30`, color }}
        >
          {node.kind}
        </span>
      </div>
      <div className="panel-body">
      <div className="meta">
        {node.file}:{node.line}
        <br />
        {node.loc} lines
      </div>

      <button
        className="remove-btn"
        onClick={() => onExcludeNode(node.id)}
      >
        Remove from scene
      </button>
      <button
        className="remove-btn"
        onClick={() => onExcludeKind(node.kind)}
      >
        Remove all '{node.kind}' types
      </button>

      {node.inherits.length > 0 && (
        <Section id="inherits" title="Inherits" count={node.inherits.length}>
          <ul>
            {node.inherits.map((inh) => (
              <li key={inh}>{inh}</li>
            ))}
          </ul>
        </Section>
      )}

      {node.properties.length > 0 && (
        <Section id="properties" title="Properties" count={node.properties.length}>
          <ul>
            {node.properties.map((p) => (
              <li key={`${p.name}-${p.line}`}>
                {p.name}
                {p.type && <span className="type">: {p.type}</span>}
              </li>
            ))}
          </ul>
        </Section>
      )}

      {node.methods.length > 0 && (
        <Section id="methods" title="Methods" count={node.methods.length}>
          <ul>
            {node.methods.map((m) => (
              <li key={`${m.name}-${m.line}`}>{m.signature}</li>
            ))}
          </ul>
        </Section>
      )}

      {usesNodes.length > 0 && (
        <Section id="uses" title="Uses" count={usesNodes.length}>
          <ul className="connected-list">
            {usesNodes.map((c) => (
              <li key={c.id} onClick={() => onSelectNode(c.id)}>
                {c.id} <span className="weight">&times;{c.weight}</span>
              </li>
            ))}
          </ul>
        </Section>
      )}

      {usedByNodes.length > 0 && (
        <Section id="usedBy" title="Used By" count={usedByNodes.length}>
          <ul className="connected-list">
            {usedByNodes.map((c) => (
              <li key={c.id} onClick={() => onSelectNode(c.id)}>
                {c.id} <span className="weight">&times;{c.weight}</span>
              </li>
            ))}
          </ul>
        </Section>
      )}
      </div>
    </div>
  );
}
