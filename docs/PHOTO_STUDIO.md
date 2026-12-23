# Photo Studio

© 2026 Jayesh Bablani. All rights reserved.

Editing is not just for reels. Photo Studio is a HUD mode (menu bar →
Photo Studio) and voice-driven: *"photo edit karo"*, *"reel cover
banao"*, *"is photo jaisa grade lagao"*.

## What it does

- **Import** single or batch photos via file picker or drag-and-drop.
- **Reference learning:** give it a reference photo and it learns the
  grade as parameters — warmth, saturation, brightness, contrast, fade,
  grain estimate, aspect. Reference pixels are never copied; the style
  is saved by name and reused, same philosophy as the video edit engine.
- **Grade:** auto-enhance (CoreImage auto adjustments), colour match
  toward the reference, and sliders — exposure, contrast, saturation,
  temperature, tint, sharpness, noise reduction, vignette, grain,
  straighten, fade, background blur.
- **Background blur is real:** Vision person segmentation
  (`VNGeneratePersonSegmentationRequest`) keeps the person sharp over a
  blurred copy of the background. If no person is found, the photo is
  left unchanged and Jarvis says so.
- **Crop presets:** 9:16 (reel cover), 4:5, 1:1, 16:9, original —
  face-aware via Vision face rectangles (position only, no
  identification), with headroom bias and centre fallback.
- **Reel covers:** title/subtitle text burned in at export, font size as
  a fraction of width so preview matches export, five positions, colour,
  background box, and preview-only safe-zone guides (top bar, bottom
  caption zone, right rail).
- **Before/after** wipe slider, face-box overlay.
- **Presets & batch:** named presets (adjustments + crop + reference
  style) saved locally, batch-apply, per-photo batch colour-match, batch
  export. Rating a result feeds the learning core and adjusts defaults.
- **Export** JPEG/PNG/HEIC copies with unique timestamped names.
  Originals are never overwritten — there is an explicit guard.
- **Open in** Photos, Preview, or detected external editors (Pixelmator
  Pro, Affinity, Photoshop, Lightroom, GIMP if installed — detected, not
  assumed).

## Honest limits

- No generative inpainting or object removal. Jarvis does not claim it.
- Colour match is statistical (global colour parameters), not a pixel
  clone of the reference look; fade/grain are estimates.
- Person segmentation can halo on busy edges.
- HEIC export depends on the Mac's encoder; no silent format fallback.
- Preview renders on the main actor per slider change, so very large
  photos may feel heavy; debounce is a known follow-up.
- Compile/runtime unverified until the first build on Jay's Mac.
