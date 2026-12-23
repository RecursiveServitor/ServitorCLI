// Same-origin worker: computes node positions off the main thread with the engine named in the
// request. Each engine bundle is loaded on first use, so only the chosen engine is ever fetched.
// Input:  { id, engine, nodes: [{ id, width, height }], edges: [{ from, to, prerequisite }] }
//         (nodes sorted; edges unique, prerequisites first; only ranking relations).
// Output: { id, engine, implementation, nodes: [{ id, x, y }] } with top-left coordinates, or { id, engine, error }.
const gap = { node: 36, layer: 84, edge: 24 };

// Temporary ranking graph for engines that need (or do best with) an acyclic input. Edges are added in
// priority order (prerequisites first, as sorted by the caller); an edge that would close a cycle is
// reversed in this temporary graph only, so prerequisites keep their direction whenever possible.
function acyclicRanking(nodes, edges) {
  const out = new Map(nodes.map(({ id }) => [id, []]));
  const reaches = (from, to) => {
    const seen = new Set([from]), stack = [from];
    while (stack.length) {
      const key = stack.pop();
      if (key === to) return true;
      for (const next of out.get(key)) if (!seen.has(next)) (seen.add(next), stack.push(next));
    }
    return false;
  };
  const ranking = [];
  for (const { from, to, prerequisite } of edges) {
    if (from === to || !out.has(from) || !out.has(to)) continue;
    const [source, target] = reaches(to, from) ? [to, from] : [from, to];
    if (out.get(source).includes(target)) continue;
    out.get(source).push(target);
    ranking.push({ from: source, to: target, prerequisite });
  }
  return ranking;
}

const engines = {
  elk: {
    script: "/vendor/elkjs/elk.bundled.js",
    implementation: "elkjs",
    async layout({ nodes, edges }) {
      const result = await new ELK().layout({
        id: "root",
        layoutOptions: {
          "elk.algorithm": "layered",
          "elk.direction": "RIGHT",
          "elk.padding": "[top=0,left=0,bottom=0,right=0]",
          "elk.spacing.nodeNode": String(gap.node),
          "elk.layered.spacing.nodeNodeBetweenLayers": String(gap.layer),
          "elk.layered.spacing.edgeNodeBetweenLayers": String(gap.edge),
          // The temporary ranking graph already preserves prerequisite direction where possible.
          "elk.layered.cycleBreaking.strategy": "GREEDY",
          "elk.layered.considerModelOrder.strategy": "NODES_AND_EDGES",
          "elk.separateConnectedComponents": "true",
          "elk.spacing.componentComponent": "60",
          "elk.randomSeed": "1",
        },
        children: nodes.map(({ id, width, height }) => ({ id, width, height })),
        edges: acyclicRanking(nodes, edges).map(({ from, to, prerequisite }, i) => ({
          id: "e" + i, sources: [from], targets: [to],
          layoutOptions: { "elk.layered.priority.direction": prerequisite ? "10" : "1" },
        })),
      });
      return result.children.map(({ id, x, y }) => ({ id, x, y }));
    },
  },
  dagre: {
    script: "/vendor/dagre/dagre.bundle.js",
    implementation: "dagre",
    layout({ nodes, edges }) {
      const dagre = self.ServitorDagre;
      const graph = new dagre.graphlib.Graph();
      graph.setGraph({
        rankdir: "LR", nodesep: gap.node, ranksep: gap.layer, edgesep: gap.edge,
        marginx: 0, marginy: 0, ranker: "network-simplex",
      });
      graph.setDefaultEdgeLabel(() => ({}));
      for (const { id, width, height } of nodes) graph.setNode(id, { width, height });
      for (const { from, to, prerequisite } of acyclicRanking(nodes, edges))
        graph.setEdge(from, to, { minlen: 1, weight: prerequisite ? 4 : 1 });
      dagre.layout(graph);
      return nodes.map(({ id, width, height }) => {
        const { x, y } = graph.node(id);
        return { id, x: x - width / 2, y: y - height / 2 };
      });
    },
  },
  "d3-dag": {
    script: "/vendor/d3-dag/d3-dag.bundle.js",
    implementation: "d3-dag",
    layout({ nodes, edges }) {
      const { graph, sugiyama } = self.ServitorD3Dag;
      const dag = graph();
      const created = new Map(nodes.map((node) => [node.id, dag.node(node)]));
      for (const { from, to } of acyclicRanking(nodes, edges)) dag.link(created.get(from), created.get(to));
      // d3-dag lays out top to bottom: give it each card's height as its breadth and width as its depth,
      // then swap the axes so ranks run left to right.
      sugiyama().nodeSize(({ data }) => [data.height, data.width]).gap([gap.node, gap.layer])(dag);
      return nodes.map((node) => {
        const placed = created.get(node.id);
        return { id: node.id, x: placed.y - node.width / 2, y: placed.x - node.height / 2 };
      });
    },
  },
};
const loaded = new Set();

self.onmessage = async ({ data: { id, engine: name, nodes, edges } }) => {
  try {
    const engine = Object.hasOwn(engines, name) ? engines[name] : null;
    if (!engine) throw new Error("unknown layout engine " + name);
    if (!loaded.has(name)) {
      importScripts(engine.script);
      loaded.add(name);
    }
    const result = await engine.layout({ nodes, edges });
    self.postMessage({ id, engine: name, implementation: engine.implementation, nodes: result });
  } catch (error) {
    self.postMessage({ id, engine: name, error: String(error?.message ?? error) });
  }
};
