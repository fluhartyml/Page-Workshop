# Page Workshop icon

Two pages side by side, like the iPhone Duo's two screens. Both pages are folded. The right page's blue bar runs down its side like the Duo's navigation dock. A plain white stylus with a neon glow. White background for light mode, black for dark. Original art, no SF Symbols, no borrowed art. Tinted slot left empty.

1. `swift make-art.swift <dir>` draws the art layers (transparent) and the white/black backgrounds.
2. `swift mac-bg.swift pw-art-B-light.png` makes the Mac rounded-square base and the clipped art.
3. Layerworks composites them: `Layerworks --command pw-B-light.json` (and dark, mac). Jobs are in `Layerworks-jobs/`. Each also saves a `.layerworks` project for hand edits.
4. `swift flatten.swift in.png out.png` removes alpha for the iOS slots.
