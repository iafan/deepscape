interface Props {
  totalNodes: number;
  totalEdges: number;
  hiddenCount: number;
}

export function Stats({ totalNodes, totalEdges, hiddenCount }: Props) {
  const text =
    hiddenCount > 0
      ? `${totalNodes} types (${hiddenCount} hidden) \u00b7 ${totalEdges} edges`
      : `${totalNodes} types \u00b7 ${totalEdges} edges`;

  return <div id="stats">{text}</div>;
}
