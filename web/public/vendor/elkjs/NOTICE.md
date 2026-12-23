# elkjs (vendored, unmodified)

- Package: `elkjs` 0.12.2 (npm, `lib/elk.bundled.js`, byte-for-byte unmodified)
- npm integrity: `sha512-YC42gyUwsOeKWB/EVTr1abEnNhDEoz+qeLshCBufNW0qrJPcxk+/s1lih4Sbke4BOgjficJGvJ2D9jL/QTC/ew==`
- Source: https://github.com/kieler/elkjs (JavaScript wrapper) and
  https://github.com/eclipse-elk/elk (Eclipse Layout Kernel, transpiled with GWT)
- Copyright: Kiel University and others.
- License: elkjs is offered under `EPL-2.0 OR GPL-3.0-or-later`. ServitorCLI redistributes it
  under the Eclipse Public License v2.0; the unmodified license text is in `LICENSE.md`.
  The Source Code form of the Program is available at the repositories above. Any
  modification must keep that license and make its source available.

It is served from the local Servitor web server (`/vendor/elkjs/elk.bundled.js`) and loaded only by
`/layout-worker.js`, so the canvas needs no network access. To update, replace both files
with the new release, update this notice, and re-run the canvas tests.
