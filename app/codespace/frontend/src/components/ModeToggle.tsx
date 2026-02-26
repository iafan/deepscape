import type { Mode } from "../types";

interface Props {
  mode: Mode;
  onSetMode: (mode: Mode) => void;
}

export function ModeToggle({ mode, onSetMode }: Props) {
  return (
    <div id="mode-toggle">
      <button
        className={mode === "all" ? "active" : ""}
        onClick={() => onSetMode("all")}
      >
        All
      </button>
      <button
        className={mode === "uses" ? "active" : ""}
        onClick={() => onSetMode("uses")}
      >
        Uses
      </button>
      <button
        className={mode === "usedBy" ? "active" : ""}
        onClick={() => onSetMode("usedBy")}
      >
        Used By
      </button>
    </div>
  );
}
