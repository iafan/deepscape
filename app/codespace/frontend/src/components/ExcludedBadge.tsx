interface Props {
  count: number;
  onClick: () => void;
}

export function ExcludedBadge({ count, onClick }: Props) {
  if (count === 0) return null;

  return (
    <div id="excluded-badge" onClick={onClick}>
      {count} hidden
    </div>
  );
}
