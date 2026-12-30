# Look tuning

For development. `ArcsiteReality.startFence(..., tuning: true)` shows a button in AR that opens the panel.
Every change shows at once on the fence in view. Works with a fence kit only.

- **Defaults are the look the app ships with.** With nothing changed, or without `tuning`, the fence is drawn exactly as
  if the panel did not exist.
- Only changed values are kept, on the device, for the next time. *Reset all* forgets them.
- *Copy* puts the changed values on the clipboard as JSON, to paste into a message:

```jsonc
{ "platform": "ios", "device": "iPhone18,4", "style": "wood-privacy", "color": "Natural",
  "changed": { "environmentLight": 1, "sun": true, "boardEdges": 0.4 } }   // {} when all is default
```

## Values

`-`: not on that platform. Ranges in brackets.

| Key | Shown as | iOS default | Android default |
|---|---|---|---|
| **Light** | | | |
| `environmentLight` | Environment light | 2 [-2, 4], `intensityExponent`: each step doubles | 1 [0, 4], times ARCore's sky light |
| `sun` | Sun | off | on |
| `sunStrength` | Sun strength | 3000 [0, 10000] | 1 [0, 4], times ARCore's main light |
| `sunFollowsCamera` | Sun direction from AR | - | on: ARCore's estimate. Off: the two below |
| `sunHeading` | Sun heading | 45° [0, 360], in the AR session's coordinates | the same |
| `sunHeight` | Sun height | 50° [5, 90] above the horizon | the same. Below about 25° the ground shadow is cut off 4 m from the fence |
| `sunWarmth` | Sun colour | 5500 K [2500, 9000] | - |
| `environmentTexturing` | Reflections from the camera | on, `environmentTexturing` | off, `acquireEnvironmentalHdrCubeMap` |
| `hdrEnvironment` | HDR reflections | on, `wantsHDREnvironmentTextures` | - |
| `lightEstimation` | Light estimation | on, `isLightEstimationEnabled` | - |
| **Shadow** | | | |
| `fenceShadow` | Shadow on the fence | on, seen with the sun only. Chain link wires cast none (before iOS 18: nearly solid) | on |
| `groundShadow` | Shadow on the ground | on, seen with the sun only | on |
| `groundShadowStrength` | Ground shadow strength | - | 0.45 [0, 1] |
| `ambientOcclusion` | Dark corners (SSAO) | - | 0 [0, 2] |
| **Material** | | | |
| `colorBrightness` | Colour brightness | 1 [0.4, 1.6] | the same |
| `metal` | Metal | 1 [0, 1.5], times the kit's; metal styles only | the same, after today's limit of 0.15; metal styles only |
| `roughness` | Roughness | 0 [-0.6, 0.6], added to the kit's | the same |
| `specular` | Specular | 0.5 [0, 1] | - (fence.mat has no parameter for `reflectance`) |
| `clearcoat` | Clear coat | 0 [0, 1] | - |
| **Detail**, a preview the app makes until the engine's kits have it | | | |
| `boardEdges` | Dark board edges | 0 [0, 1], not on chain link without slats | the same, not on metal |
| `boardEdgeWidth` | Edge width | 12 mm [2, 30] | the same |
| `woodGrain` | Wood grain | 0 [0, 1], wood styles only | the same |
| **Camera picture** | | | |
| `hdrRendering` | HDR rendering | on unless `ARView` starts with it off, `disableHDR` | - |
| `cameraGrain` | Camera grain | the same, `disableCameraGrain` | - |
| `motionBlur` | Motion blur | the same, `disableMotionBlur` | - |
