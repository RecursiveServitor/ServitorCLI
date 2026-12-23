// Same-origin worker: computes ELK layered positions off the main thread.
importScripts("/vendor/elkjs/elk.bundled.js");
const elk = new ELK();
self.onmessage = async ({ data: { id, graph } }) => {
  try {
    const result = await elk.layout(graph);
    self.postMessage({ id, nodes: result.children.map(({ id, x, y }) => ({ id, x, y })) });
  } catch (error) {
    self.postMessage({ id, error: String(error?.message ?? error) });
  }
};
