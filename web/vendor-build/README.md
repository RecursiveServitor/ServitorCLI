# Offline canvas layout engines

The worker loads one same-origin browser bundle for the chosen engine. The Dagre bundle uses `@dagrejs/dagre` 3.1.5 (including its upstream embedded `@dagrejs/graphlib` 4.1.0). The d3-dag bundle uses `d3-dag` 2.0.0. The npm lockfile records exact transitive dependencies, registry tarball URLs, and integrity hashes. Both bundles are built with esbuild 0.25.12. ELK retains its existing upstream bundle and notice.

From `web/vendor-build`, run `npm ci --ignore-scripts` and `npm run build`. The generated files and license collections are committed under `web/public/vendor`. No npm installation or external network access is required by the running canvas.
