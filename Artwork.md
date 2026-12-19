# Photo Cube

The website and native app share the same [landscape sheet](docs/assets/photo-cube.jpg). The built-in image generation tool created the six square scenes in a 3 × 2 grid. From left to right, the first row shows alpenglow over a lake, a wave on volcanic sand, and misty pines. The second shows desert dunes, an aurora, and lavender fields. The app bundles a copy in its resources so the photos work offline.

# Obsidian surface

The built-in image generation tool created [the shared face texture](Sources/CubeTerm/Resources/Obsidian.png) from a reference photo of a green cube lamp and the prompt below. The application adds the changing light, terminal output and geometry in Core Animation.

## Generation prompt

Use case: stylized-concept
Asset type: Square, full-bleed photorealistic embossed material texture map for the face of a native 3D terminal cube.
Image 1 is the design and lighting reference. Make an original flat material inspired by the carved, glowing face of that lamp. Deliver a perfectly face-on, square orthographic scan of ONE surface, edge to edge. Only the material fills the image. No visible outer edges, no cube silhouette, no perspective, no scene or hands.
A mesmerizing alien bas-relief labyrinth carved into black obsidian and matte graphite. Monumental interlocking stepped angular ridges, channels, intricate milled terraces, subtle micro-striations, sharp bevels. Sweeping broad 45-degree diagonal interlocked bands and angular nested chevrons across the center interweave with right-angle stepped meanders and more delicate fine rectangular tracks at the periphery. Varied scale and a harmonious, designed composition. Entire surface exquisitely detailed. Beautiful tangible shadows and highlights. Mostly deep black with an intense rich emerald green light shining from INSIDE the translucent stone and recessed paths in a large concentrated pool just below the middle, gently fading to near black at top and corners. Diffuse luminous green bounce catches the edges of raised dark slabs. A few very bright jewels of light at the deepest seams. Premium cinematic macro photograph. Keep the surface dark, mysterious and dimensional. No letters, logos, glyphs, central icon, circuitry nodes, computer chips, HUD, wires, dots, bolts, frames or neon outlines. Square image.

## Application icon

The [Icon Composer document](Packaging/CubeTerm.icon) places the original artwork on an opaque graphite background. Xcode compiles both the app icon and the installer’s fallback icon from this document.

The built-in image generation tool made [the icon artwork](Packaging/CubeTerm.icon/Assets/CubeTerm.png) from a mid-turn render of the app and the following prompt.

Use case: stylized-concept
Asset type: final, premium macOS desktop app icon for CubeTerm, a terminal emulator on a glowing black cube. Square 1:1 transparent PNG. Image 1 is a reference for the luminous green stone material only. Replace all small details and interface text with a bold, distilled, iconic design.
One beautifully crafted, nearly black graphite rounded-square macOS icon tile, framed straight-on, with subtly domed squircle corners and a barely visible finely polished chamfer. Fill 87 percent of width and height with this tile, centered with equal TRANSPARENT padding. Inside this one graphite tile, set a single floating sculptural obsidian cube seen from just above in three-quarter perspective, broad left/front face and narrower right face. A large, immediately legible, chunky luminous ivory-mint terminal prompt glyph “>_” is embossed on the broad front face, optically centered, slightly softened chiseled ends. The glyph is the main focal point. No other writing. The cube is dimensional dark green-black glassy graphite, beautifully chamfered with a fine polished emerald rim, reflected luminous aqua-green highlights and layers of very subtle large-scale carved angular labyrinth relief on its top and right faces inspired by the reference. Vivid emerald light glows from inside, spilling into the base of the charcoal tile. Clean, high contrast, luxury tactile native macOS app icon. Balanced, bold silhouette readable at 32px. Avoid visual noise, hairline circuits, tiny text, extra symbols, stripes, terminal window chrome, buttons, logos, words, framing scenes or additional tiles. The area outside the single rounded tile is fully transparent.
