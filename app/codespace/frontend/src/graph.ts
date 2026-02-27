import * as THREE from "three";
import { OrbitControls } from "three/addons/controls/OrbitControls.js";
import type {
  Mode,
  GraphData,
  GraphAPI,
  GraphCallbacks,
  EdgeData,
} from "./types";

// --- Internal types ---

interface SimNode {
  data: { id: string; kind: string; file: string; line: number; loc: number; inherits: string[]; properties: { name: string; type: string; line: number }[]; methods: { name: string; signature: string; line: number }[] };
  pos: THREE.Vector3;
  vel: THREE.Vector3;
  mesh: THREE.Mesh;
  label: THREE.Sprite;
  radius: number;
  color: THREE.Color;
}

function makeTextSprite(text: string): THREE.Sprite {
  const fontSize = 48;
  const font = `${fontSize}px -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif`;

  const canvas = document.createElement("canvas");
  const ctx = canvas.getContext("2d")!;

  ctx.font = font;
  const textWidth = Math.ceil(ctx.measureText(text).width);

  const padding = 12;
  canvas.width = textWidth + padding * 2;
  canvas.height = Math.ceil(fontSize * 1.4) + padding * 2;

  // Re-set after resize
  ctx.font = font;
  ctx.textAlign = "center";
  ctx.textBaseline = "middle";

  ctx.shadowColor = "rgba(0,0,0,0.9)";
  ctx.shadowBlur = 6;

  // Draw white text — tinted at runtime via material.color
  ctx.fillStyle = "#ffffff";
  ctx.fillText(text, canvas.width / 2, canvas.height / 2);

  const texture = new THREE.CanvasTexture(canvas);
  texture.minFilter = THREE.LinearFilter;

  const material = new THREE.SpriteMaterial({
    map: texture,
    transparent: true,
    depthWrite: false,
    color: 0xcccccc,
  });

  const sprite = new THREE.Sprite(material);
  const spriteHeight = 6;
  const aspect = canvas.width / canvas.height;
  sprite.scale.set(spriteHeight * aspect, spriteHeight, 1);

  return sprite;
}

const KIND_COLORS: Record<string, number> = {
  class: 0x4a9eff,
  struct: 0x4adb7a,
  protocol: 0xf5a623,
  enum: 0xb07aff,
};

// --- Main ---

export function initGraph(
  container: HTMLElement,
  data: GraphData,
  callbacks: GraphCallbacks
): GraphAPI {
  let destroyed = false;

  // Scene setup
  const scene = new THREE.Scene();
  scene.fog = new THREE.FogExp2(0x0a0a0f, 0.003);

  const camera = new THREE.PerspectiveCamera(
    60,
    container.clientWidth / container.clientHeight,
    0.1,
    2000
  );
  camera.position.set(0, 0, 150);

  const renderer = new THREE.WebGLRenderer({ antialias: true });
  renderer.setSize(container.clientWidth, container.clientHeight);
  renderer.setPixelRatio(window.devicePixelRatio);
  renderer.setClearColor(0x0a0a0f);
  container.appendChild(renderer.domElement);

  const controls = new OrbitControls(camera, renderer.domElement);
  controls.enableDamping = true;
  controls.dampingFactor = 0.08;
  controls.minDistance = 20;
  controls.maxDistance = 500;

  // Ambient light
  scene.add(new THREE.AmbientLight(0xffffff, 0.4));
  const dirLight = new THREE.DirectionalLight(0xffffff, 0.6);
  dirLight.position.set(50, 80, 100);
  scene.add(dirLight);

  // Build node lookup
  const nodeMap = new Map<string, SimNode>();
  const simNodes: SimNode[] = [];

  // Determine radius scale
  const maxLoc = Math.max(...data.nodes.map((n) => n.loc), 1);
  const minR = 0.8;
  const maxR = 5;

  for (const nd of data.nodes) {
    const r = minR + (maxR - minR) * (Math.cbrt(nd.loc) / Math.cbrt(maxLoc));
    const color = KIND_COLORS[nd.kind] ?? 0x888888;
    const geo = new THREE.SphereGeometry(r, 16, 12);
    const mat = new THREE.MeshStandardMaterial({
      color,
      emissive: color,
      emissiveIntensity: 0.15,
      roughness: 0.6,
      metalness: 0.1,
    });
    const mesh = new THREE.Mesh(geo, mat);

    // Random initial position on a sphere
    const phi = Math.random() * Math.PI * 2;
    const theta = Math.acos(2 * Math.random() - 1);
    const spread = 60 + Math.random() * 40;
    mesh.position.set(
      spread * Math.sin(theta) * Math.cos(phi),
      spread * Math.sin(theta) * Math.sin(phi),
      spread * Math.cos(theta)
    );

    scene.add(mesh);

    // Label
    const labelSprite = makeTextSprite(nd.id);
    labelSprite.position.set(0, r + 1.5, 0);
    mesh.add(labelSprite);

    const sn: SimNode = {
      data: nd,
      pos: mesh.position.clone(),
      vel: new THREE.Vector3(),
      mesh,
      label: labelSprite,
      radius: r,
      color: new THREE.Color(color),
    };
    simNodes.push(sn);
    nodeMap.set(nd.id, sn);
  }

  // Build edge index
  const edgeIndexByNode = new Map<string, EdgeData[]>();
  for (const e of data.edges) {
    if (!edgeIndexByNode.has(e.from)) edgeIndexByNode.set(e.from, []);
    if (!edgeIndexByNode.has(e.to)) edgeIndexByNode.set(e.to, []);
    edgeIndexByNode.get(e.from)!.push(e);
    edgeIndexByNode.get(e.to)!.push(e);
  }

  // Edge lines — we use a single BufferGeometry with pairs of vertices
  const edgePositions = new Float32Array(data.edges.length * 6);
  const edgeColors = new Float32Array(data.edges.length * 6);
  const edgeGeo = new THREE.BufferGeometry();
  edgeGeo.setAttribute("position", new THREE.BufferAttribute(edgePositions, 3));
  edgeGeo.setAttribute("color", new THREE.BufferAttribute(edgeColors, 3));
  const edgeMat = new THREE.LineBasicMaterial({
    vertexColors: true,
    transparent: true,
    opacity: 1,
    depthWrite: false,
  });
  const edgeMesh = new THREE.LineSegments(edgeGeo, edgeMat);
  scene.add(edgeMesh);

  // Edge color helpers
  const edgeBaseColor = new THREE.Color(0.5, 0.7, 1.0);
  const tmpColor = new THREE.Color();

  // Arrow pool for directed edge indicators
  const arrowGeo = new THREE.ConeGeometry(0.8, 2.4, 6);
  arrowGeo.rotateX(Math.PI / 2); // point along +Z by default
  const arrowPool: THREE.Mesh[] = [];
  const arrowMat = new THREE.MeshBasicMaterial({
    color: edgeBaseColor,
    transparent: true,
    depthWrite: false,
  });
  let activeArrows = 0;

  function getArrow(index: number): THREE.Mesh {
    if (index < arrowPool.length) return arrowPool[index];
    const mesh = new THREE.Mesh(arrowGeo, arrowMat.clone());
    mesh.visible = false;
    scene.add(mesh);
    arrowPool.push(mesh);
    return mesh;
  }

  const _arrowDir = new THREE.Vector3();
  const _arrowPos = new THREE.Vector3();

  // Camera animation
  let cameraTargetGoal: THREE.Vector3 | null = null;
  let cameraPositionGoal: THREE.Vector3 | null = null;
  let cameraTargetStart: THREE.Vector3 | null = null;
  let cameraPositionStart: THREE.Vector3 | null = null;
  let cameraAnimStart = 0;
  const CAMERA_ANIM_DURATION = 1200; // ms

  // Ease-in-out quadratic
  function easeInOut(t: number): number {
    return t < 0.5 ? 2 * t * t : 1 - (-2 * t + 2) ** 2 / 2;
  }
  const SIDEBAR_PX = 320;
  let viewOffsetCurrent = 0;
  let viewOffsetGoal = 0;

  // State
  let mode: Mode = "all";
  let selectedId: string | null = null;
  const excludedIds = new Set<string>();

  // --- State emission ---

  function emitState() {
    let usesNodes: { id: string; weight: number }[] = [];
    let usedByNodes: { id: string; weight: number }[] = [];
    if (selectedId) {
      usesNodes = data.edges
        .filter((e) => e.from === selectedId)
        .map((e) => ({ id: e.to, weight: e.weight }));
      usesNodes.sort((a, b) => b.weight - a.weight);

      usedByNodes = data.edges
        .filter((e) => e.to === selectedId)
        .map((e) => ({ id: e.from, weight: e.weight }));
      usedByNodes.sort((a, b) => b.weight - a.weight);
    }

    const sn = selectedId ? nodeMap.get(selectedId) : undefined;

    callbacks.onStateChange({
      mode,
      selectedNode: sn ? sn.data : null,
      excludedIds: Array.from(excludedIds),
      usesNodes,
      usedByNodes,
      totalNodes: data.nodes.length,
      totalEdges: data.edges.length,
    });
  }

  // BFS from a node, following edges that match the current mode direction.
  function bfsDistances(startId: string, maxDepth: number): Map<string, number> {
    const dist = new Map<string, number>();
    dist.set(startId, 0);
    let frontier = [startId];
    for (let depth = 1; depth <= maxDepth && frontier.length > 0; depth++) {
      const next: string[] = [];
      for (const nid of frontier) {
        const edges = edgeIndexByNode.get(nid);
        if (!edges) continue;
        for (const e of edges) {
          // In "uses" mode, only follow from → to.
          // In "usedBy" mode, only follow to → from.
          // In "all" mode, follow both directions.
          let neighbor: string | null = null;
          if (mode === "all") {
            neighbor = e.from === nid ? e.to : e.from;
          } else if (mode === "uses" && e.from === nid) {
            neighbor = e.to;
          } else if (mode === "usedBy" && e.to === nid) {
            neighbor = e.from;
          }
          if (neighbor && !dist.has(neighbor) && !excludedIds.has(neighbor)) {
            dist.set(neighbor, depth);
            next.push(neighbor);
          }
        }
      }
      frontier = next;
    }
    return dist;
  }

  const LEVEL_OPACITY = [1, 0.4, 0.15];
  const BASELINE_OPACITY = 0.05;

  function updateEdges() {
    const posAttr = edgeGeo.getAttribute("position") as THREE.BufferAttribute;
    const colAttr = edgeGeo.getAttribute("color") as THREE.BufferAttribute;

    // Compute node distances from selected node (up to 3 hops).
    const nodeDist = selectedId ? bfsDistances(selectedId, 3) : null;

    let arrowIdx = 0;

    for (let i = 0; i < data.edges.length; i++) {
      const edge = data.edges[i];
      const a = nodeMap.get(edge.from);
      const b = nodeMap.get(edge.to);
      if (!a || !b) continue;

      const idx = i * 6;
      const excluded =
        excludedIds.has(edge.from) || excludedIds.has(edge.to);

      // In directional modes with a selection, hide edges that don't
      // connect two reachable nodes (i.e. both endpoints must be in BFS).
      const modeHidden = nodeDist !== null && mode !== "all" && !excluded &&
        (nodeDist.get(edge.from) === undefined || nodeDist.get(edge.to) === undefined);

      const hidden = excluded || modeHidden;

      if (hidden) {
        // Collapse both vertices to origin so the line vanishes
        posAttr.array[idx] = 0;
        posAttr.array[idx + 1] = 0;
        posAttr.array[idx + 2] = 0;
        posAttr.array[idx + 3] = 0;
        posAttr.array[idx + 4] = 0;
        posAttr.array[idx + 5] = 0;
      } else {
        posAttr.array[idx] = a.pos.x;
        posAttr.array[idx + 1] = a.pos.y;
        posAttr.array[idx + 2] = a.pos.z;
        posAttr.array[idx + 3] = b.pos.x;
        posAttr.array[idx + 4] = b.pos.y;
        posAttr.array[idx + 5] = b.pos.z;
      }

      // Determine opacity based on distance from selected node.
      let opacity = BASELINE_OPACITY;
      let level = -1;
      if (nodeDist && !hidden) {
        const dFrom = nodeDist.get(edge.from);
        const dTo = nodeDist.get(edge.to);
        if (dFrom !== undefined && dTo !== undefined) {
          // In directional modes, the edge level is determined by the
          // upstream node — the one that was reached earlier in the BFS.
          // In "uses" mode the BFS follows from→to, so the source (from)
          // determines the level; in "usedBy" mode it follows to→from, so
          // the target (to) determines the level.  In "all" mode we keep
          // the original min-of-both-endpoints heuristic.
          if (mode === "uses") {
            level = dFrom;
          } else if (mode === "usedBy") {
            level = dTo;
          } else {
            level = Math.min(dFrom, dTo);
          }
          opacity = level < LEVEL_OPACITY.length ? LEVEL_OPACITY[level] : BASELINE_OPACITY;
        }
      }

      // In find mode, dim edges unless at least one endpoint is a match.
      if (findMatchIds.size > 0 && !hidden) {
        const fromMatch = findMatchIds.has(edge.from);
        const toMatch = findMatchIds.has(edge.to);
        if (!fromMatch && !toMatch) {
          opacity = BASELINE_OPACITY;
        }
      }

      // Simulate opacity by scaling color (background is near-black).
      tmpColor.copy(edgeBaseColor).multiplyScalar(opacity);
      colAttr.array[idx] = tmpColor.r;
      colAttr.array[idx + 1] = tmpColor.g;
      colAttr.array[idx + 2] = tmpColor.b;
      colAttr.array[idx + 3] = tmpColor.r;
      colAttr.array[idx + 4] = tmpColor.g;
      colAttr.array[idx + 5] = tmpColor.b;

      // Show arrows on primary (level 0) and secondary (level 1) edges.
      if (level >= 0 && level <= 1) {
        const arrow = getArrow(arrowIdx++);
        // Position at 75% along the edge (near the target).
        _arrowPos.lerpVectors(a.pos, b.pos, 0.75);
        arrow.position.copy(_arrowPos);
        // Orient cone to point from → to.
        _arrowDir.subVectors(b.pos, a.pos).normalize();
        arrow.quaternion.setFromUnitVectors(
          new THREE.Vector3(0, 0, 1),
          _arrowDir
        );
        (arrow.material as THREE.MeshBasicMaterial).opacity = opacity;
        arrow.visible = true;
      }
    }

    // Hide unused arrows from previous frame.
    for (let i = arrowIdx; i < activeArrows; i++) {
      arrowPool[i].visible = false;
    }
    activeArrows = arrowIdx;

    posAttr.needsUpdate = true;
    colAttr.needsUpdate = true;
  }

  // Selection glow — a slightly larger additive-blended sphere that pulses.
  const glowGeo = new THREE.SphereGeometry(1, 16, 12);
  const glowMat = new THREE.MeshBasicMaterial({
    color: 0xffffff,
    transparent: true,
    opacity: 0,
    blending: THREE.AdditiveBlending,
    depthWrite: false,
  });
  const glowMesh = new THREE.Mesh(glowGeo, glowMat);
  glowMesh.visible = false;
  scene.add(glowMesh);

  // Find highlighting state
  let findMatchIds = new Set<string>();
  let findActiveId: string | null = null;

  // Find glow — reuses the same approach as selection glow but with a distinct color.
  const findGlowGeo = new THREE.SphereGeometry(1, 16, 12);
  const findGlowMat = new THREE.MeshBasicMaterial({
    color: 0xfedf89,
    transparent: true,
    opacity: 0,
    blending: THREE.AdditiveBlending,
    depthWrite: false,
  });
  const findGlowMesh = new THREE.Mesh(findGlowGeo, findGlowMat);
  findGlowMesh.visible = false;
  scene.add(findGlowMesh);

  // Node/label opacity levels by BFS distance: 0=selected, 1=primary, 2=secondary, 3=tertiary.
  const NODE_OPACITY = [1, 0.5, 0.25, 0.15];
  const NODE_EMISSIVE = [0.5, 0.2, 0.1, 0.05];
  const LABEL_OPACITY = [1, 0.5, 0.25, 0.15];
  // Color saturation: 1 = full color, 0 = dark gray
  const NODE_COLOR_SAT = [1, 0.6, 0.3, 0.15];
  const NODE_BASELINE_OPACITY = 0.08;
  const NODE_BASELINE_EMISSIVE = 0.02;
  const LABEL_BASELINE_OPACITY = 0.08;
  const NODE_BASELINE_COLOR_SAT = 0.05;
  const darkGray = new THREE.Color(0x222222);
  const _nodeColor = new THREE.Color();

  function updateSelection() {
    const hasFindResults = findMatchIds.size > 0;
    const nodeDist = selectedId ? bfsDistances(selectedId, 3) : null;

    for (const sn of simNodes) {
      if (excludedIds.has(sn.data.id)) continue;

      const mat = sn.mesh.material as THREE.MeshStandardMaterial;
      const labelMat = sn.label.material as THREE.SpriteMaterial;

      if (hasFindResults) {
        // Find mode: matches at full opacity with emissive glow, non-matches dimmed
        const isMatch = findMatchIds.has(sn.data.id);
        const isActive = sn.data.id === findActiveId;
        if (isMatch) {
          mat.color.copy(sn.color);
          mat.emissive.copy(sn.color);
          mat.emissiveIntensity = isActive ? 0.5 : 0.3;
          mat.opacity = 1;
          mat.transparent = false;
          labelMat.color.setHex(isActive ? 0xffffff : 0xcccccc);
          labelMat.opacity = 1;
        } else {
          _nodeColor.copy(sn.color).lerp(darkGray, 1 - NODE_BASELINE_COLOR_SAT);
          mat.color.copy(_nodeColor);
          mat.emissive.copy(_nodeColor);
          mat.emissiveIntensity = NODE_BASELINE_EMISSIVE;
          mat.opacity = NODE_BASELINE_OPACITY;
          mat.transparent = true;
          labelMat.color.setHex(0xcccccc);
          labelMat.opacity = LABEL_BASELINE_OPACITY;
        }
      } else if (!nodeDist) {
        // No selection: normal state
        mat.color.copy(sn.color);
        mat.emissive.copy(sn.color);
        mat.emissiveIntensity = 0.15;
        mat.opacity = 1;
        mat.transparent = false;
        labelMat.color.setHex(0xcccccc);
        labelMat.opacity = 1;
      } else {
        const d = nodeDist.get(sn.data.id);
        if (d !== undefined && d < NODE_OPACITY.length) {
          _nodeColor.copy(sn.color).lerp(darkGray, 1 - NODE_COLOR_SAT[d]);
          mat.color.copy(_nodeColor);
          mat.emissive.copy(_nodeColor);
          mat.emissiveIntensity = NODE_EMISSIVE[d];
          mat.opacity = NODE_OPACITY[d];
          mat.transparent = NODE_OPACITY[d] < 1;
          labelMat.color.setHex(d === 0 ? 0xffffff : 0xcccccc);
          labelMat.opacity = LABEL_OPACITY[d];
        } else {
          _nodeColor.copy(sn.color).lerp(darkGray, 1 - NODE_BASELINE_COLOR_SAT);
          mat.color.copy(_nodeColor);
          mat.emissive.copy(_nodeColor);
          mat.emissiveIntensity = NODE_BASELINE_EMISSIVE;
          mat.opacity = NODE_BASELINE_OPACITY;
          mat.transparent = true;
          labelMat.color.setHex(0xcccccc);
          labelMat.opacity = LABEL_BASELINE_OPACITY;
        }
      }
    }

    // Attach selection glow to selected node (hidden during find mode).
    const selNode = selectedId ? nodeMap.get(selectedId) : null;
    if (selNode && !hasFindResults) {
      glowMesh.visible = true;
      glowMesh.scale.setScalar(selNode.radius * 1.6);
      glowMat.color.copy(selNode.color);
    } else {
      glowMesh.visible = false;
    }

    // Attach find glow to active find match.
    const findNode = findActiveId ? nodeMap.get(findActiveId) : null;
    if (findNode && hasFindResults) {
      findGlowMesh.visible = true;
      findGlowMesh.scale.setScalar(findNode.radius * 1.6);
    } else {
      findGlowMesh.visible = false;
    }

    updateEdges();
    emitState();
  }

  function selectNode(id: string) {
    if (excludedIds.has(id)) return;
    selectedId = id;
    updateSelection();

    // Smoothly fly camera to the selected node.
    const sn = nodeMap.get(id);
    if (sn) {
      cameraTargetStart = controls.target.clone();
      cameraTargetGoal = sn.pos.clone();
      const dir = new THREE.Vector3().subVectors(camera.position, controls.target).normalize();
      const flyDist = 150;
      cameraPositionStart = camera.position.clone();
      cameraPositionGoal = new THREE.Vector3().copy(sn.pos).addScaledVector(dir, flyDist);
      cameraAnimStart = performance.now();

      // Animate frustum offset so the node appears centered in the
      // visible area (left of the sidebar).
      viewOffsetGoal = SIDEBAR_PX / 2;
    }
  }

  function deselect() {
    selectedId = null;
    viewOffsetGoal = 0;
    updateSelection();
  }

  function excludeKind(kind: string) {
    for (const sn of simNodes) {
      if (sn.data.kind === kind && !excludedIds.has(sn.data.id)) {
        excludedIds.add(sn.data.id);
        sn.mesh.visible = false;
      }
    }
    if (selectedId && excludedIds.has(selectedId)) {
      selectedId = null;
    }
    updateSelection();
    updateEdges();
  }

  function excludeNode(id: string) {
    excludedIds.add(id);
    const sn = nodeMap.get(id);
    if (sn) {
      sn.mesh.visible = false;
    }
    if (selectedId === id) {
      selectedId = null;
    }
    updateSelection();
    updateEdges();
  }

  function restoreNode(id: string) {
    excludedIds.delete(id);
    const sn = nodeMap.get(id);
    if (sn) {
      sn.mesh.visible = true;
    }
    updateSelection();
  }

  function highlightFindMatches(matchIds: string[], activeId: string | null) {
    findMatchIds = new Set(matchIds);
    findActiveId = activeId;
    updateSelection();

    // Fly camera to active match node
    if (activeId) {
      const sn = nodeMap.get(activeId);
      if (sn) {
        cameraTargetStart = controls.target.clone();
        cameraTargetGoal = sn.pos.clone();
        const dir = new THREE.Vector3().subVectors(camera.position, controls.target).normalize();
        const flyDist = 150;
        cameraPositionStart = camera.position.clone();
        cameraPositionGoal = new THREE.Vector3().copy(sn.pos).addScaledVector(dir, flyDist);
        cameraAnimStart = performance.now();
      }
    }
  }

  function clearFindHighlights() {
    findMatchIds = new Set();
    findActiveId = null;
    updateSelection();
  }

  function setMode(m: Mode) {
    mode = m;
    updateSelection();
  }

  // Force simulation
  let simulating = true;
  let simTick = 0;
  const maxTicks = 600;

  function stepSimulation() {
    if (!simulating) return;
    simTick++;
    if (simTick > maxTicks) {
      simulating = false;
      return;
    }

    const alpha = 1 - simTick / maxTicks; // cooling
    const repulsionStrength = 800 * alpha;
    const attractionStrength = 0.005 * alpha;
    const centerStrength = 0.01 * alpha;
    const damping = 0.85;

    // Repulsion (Barnes-Hut would be better for large graphs, but N^2 is fine for <500 nodes)
    for (let i = 0; i < simNodes.length; i++) {
      const a = simNodes[i];
      if (excludedIds.has(a.data.id)) continue;
      for (let j = i + 1; j < simNodes.length; j++) {
        const b = simNodes[j];
        if (excludedIds.has(b.data.id)) continue;
        const dx = a.pos.x - b.pos.x;
        const dy = a.pos.y - b.pos.y;
        const dz = a.pos.z - b.pos.z;
        const distSq = dx * dx + dy * dy + dz * dz + 1;
        const dist = Math.sqrt(distSq);
        const force = repulsionStrength / distSq;
        const fx = (dx / dist) * force;
        const fy = (dy / dist) * force;
        const fz = (dz / dist) * force;
        a.vel.x += fx;
        a.vel.y += fy;
        a.vel.z += fz;
        b.vel.x -= fx;
        b.vel.y -= fy;
        b.vel.z -= fz;
      }
    }

    // Attraction along edges
    for (const edge of data.edges) {
      if (excludedIds.has(edge.from) || excludedIds.has(edge.to)) continue;
      const a = nodeMap.get(edge.from);
      const b = nodeMap.get(edge.to);
      if (!a || !b) continue;
      const dx = b.pos.x - a.pos.x;
      const dy = b.pos.y - a.pos.y;
      const dz = b.pos.z - a.pos.z;
      const dist = Math.sqrt(dx * dx + dy * dy + dz * dz) + 0.1;
      const force = attractionStrength * dist * Math.min(edge.weight, 5);
      const fx = (dx / dist) * force;
      const fy = (dy / dist) * force;
      const fz = (dz / dist) * force;
      a.vel.x += fx;
      a.vel.y += fy;
      a.vel.z += fz;
      b.vel.x -= fx;
      b.vel.y -= fy;
      b.vel.z -= fz;
    }

    // Centering
    for (const sn of simNodes) {
      if (excludedIds.has(sn.data.id)) continue;
      sn.vel.x -= sn.pos.x * centerStrength;
      sn.vel.y -= sn.pos.y * centerStrength;
      sn.vel.z -= sn.pos.z * centerStrength;
    }

    // Apply velocity
    for (const sn of simNodes) {
      if (excludedIds.has(sn.data.id)) continue;
      sn.vel.multiplyScalar(damping);
      // Clamp velocity
      const speed = sn.vel.length();
      if (speed > 5) sn.vel.multiplyScalar(5 / speed);
      sn.pos.add(sn.vel);
      sn.mesh.position.copy(sn.pos);
    }
  }

  // Raycasting for click interaction
  const raycaster = new THREE.Raycaster();
  raycaster.camera = camera; // Required for sprite raycasting
  const mouse = new THREE.Vector2();

  // Cancel camera animation on any user interaction.
  controls.addEventListener("start", () => {
    cameraTargetGoal = null;
    cameraPositionGoal = null;
    cameraTargetStart = null;
    cameraPositionStart = null;
  });

  let pointerDownId: string | null = null;

  renderer.domElement.addEventListener("pointerdown", (e) => {
    pointerDownId = null;
    mouse.x = (e.clientX / container.clientWidth) * 2 - 1;
    mouse.y = -(e.clientY / container.clientHeight) * 2 + 1;
    raycaster.setFromCamera(mouse, camera);

    const meshes = simNodes
      .filter((sn) => !excludedIds.has(sn.data.id))
      .map((sn) => sn.mesh);
    const intersects = raycaster.intersectObjects(meshes);

    if (intersects.length > 0) {
      const hit = intersects[0].object;
      const sn = simNodes.find((n) => n.mesh === hit || n.label === hit);
      if (sn) pointerDownId = sn.data.id;
    }
  });

  renderer.domElement.addEventListener("pointerup", (e) => {
    if (!pointerDownId) return;
    mouse.x = (e.clientX / container.clientWidth) * 2 - 1;
    mouse.y = -(e.clientY / container.clientHeight) * 2 + 1;
    raycaster.setFromCamera(mouse, camera);

    const meshes = simNodes
      .filter((sn) => !excludedIds.has(sn.data.id))
      .map((sn) => sn.mesh);
    const intersects = raycaster.intersectObjects(meshes);

    if (intersects.length > 0) {
      const hit = intersects[0].object;
      const sn = simNodes.find((n) => n.mesh === hit || n.label === hit);
      if (sn && sn.data.id === pointerDownId) {
        selectNode(sn.data.id);
      }
    }
    pointerDownId = null;
  });

  // Resize
  const onResize = () => {
    const w = container.clientWidth;
    const h = container.clientHeight;
    camera.aspect = w / h;
    if (viewOffsetCurrent > 0) {
      camera.setViewOffset(w, h, viewOffsetCurrent, 0, w, h);
    }
    camera.updateProjectionMatrix();
    renderer.setSize(w, h);
  };
  window.addEventListener("resize", onResize);

  // Render loop
  function animate() {
    if (destroyed) return;
    requestAnimationFrame(animate);
    stepSimulation();
    updateEdges();

    // Smoothly animate camera target and position with ease-in-out.
    if (cameraTargetGoal && cameraTargetStart) {
      const t = Math.min((performance.now() - cameraAnimStart) / CAMERA_ANIM_DURATION, 1);
      const e = easeInOut(t);
      controls.target.lerpVectors(cameraTargetStart, cameraTargetGoal, e);
      if (t >= 1) {
        cameraTargetGoal = null;
        cameraTargetStart = null;
      }
    }
    if (cameraPositionGoal && cameraPositionStart) {
      const t = Math.min((performance.now() - cameraAnimStart) / CAMERA_ANIM_DURATION, 1);
      const e = easeInOut(t);
      camera.position.lerpVectors(cameraPositionStart, cameraPositionGoal, e);
      if (t >= 1) {
        cameraPositionGoal = null;
        cameraPositionStart = null;
      }
    }

    // Smoothly animate frustum offset for sidebar
    if (Math.abs(viewOffsetCurrent - viewOffsetGoal) > 0.5) {
      viewOffsetCurrent += (viewOffsetGoal - viewOffsetCurrent) * 0.08;
      const w = container.clientWidth;
      const h = container.clientHeight;
      camera.setViewOffset(w, h, viewOffsetCurrent, 0, w, h);
    } else if (viewOffsetCurrent !== viewOffsetGoal) {
      viewOffsetCurrent = viewOffsetGoal;
      if (viewOffsetCurrent === 0) {
        camera.clearViewOffset();
      } else {
        const w = container.clientWidth;
        const h = container.clientHeight;
        camera.setViewOffset(w, h, viewOffsetCurrent, 0, w, h);
      }
    }

    // Pulse glow on selected node (opacity + scale in sync).
    if (glowMesh.visible && selectedId) {
      const selNode = nodeMap.get(selectedId);
      if (selNode) {
        glowMesh.position.copy(selNode.pos);
        const t = Math.sin(performance.now() * 0.003);
        glowMat.opacity = 0.15 + 0.1 * t;
        glowMesh.scale.setScalar(selNode.radius * (1.6 + 0.3 * t));
      }
    }

    // Pulse find glow on active find match.
    if (findGlowMesh.visible && findActiveId) {
      const fNode = nodeMap.get(findActiveId);
      if (fNode) {
        findGlowMesh.position.copy(fNode.pos);
        const t = Math.sin(performance.now() * 0.003);
        findGlowMat.opacity = 0.2 + 0.1 * t;
        findGlowMesh.scale.setScalar(fNode.radius * (1.6 + 0.3 * t));
      }
    }

    controls.update();
    renderer.render(scene, camera);
  }

  animate();

  // Emit initial state
  emitState();

  function destroy() {
    destroyed = true;
    window.removeEventListener("resize", onResize);
    controls.dispose();
    renderer.dispose();
    renderer.domElement.remove();
  }

  return {
    selectNode,
    deselect,
    excludeNode,
    excludeKind,
    restoreNode,
    setMode,
    highlightFindMatches,
    clearFindHighlights,
    destroy,
  };
}
