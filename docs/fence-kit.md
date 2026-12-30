# Fence kit

One fence style, colour and height as meshes, cut into the pieces AR repeats. The engine writes it, the app hands
its path to the plugin, the plugin assembles the fence from it. One file, little endian:

```
"AFK1"  u32 jsonLength  json (UTF-8, padded with spaces so the blob starts on a multiple of 4)  blob
```

```jsonc
{
  "version": 1,
  "styleId": "wood-privacy",        // the catalogue's id: material and style name it in the engine
  "material": "wood", "style": "privacy", "color": "Natural", "heightFt": 6,
  "sectionWidth": 2.4384,           // metres, post axis to post axis
  "height": 1.8288,                 // metres, the panel's nominal height
  "materials": [
    // Linear RGB. mask: null, "chain_link" or "lattice": a cut-out the plugin ships as a texture, read with uvs.
    { "name": "main", "baseColor": [0.58, 0.35, 0.15], "metallic": 0, "roughness": 0.9, "mask": null, "alphaCutoff": 0.5 }
  ],
  "panel": PIECE,                   // x from 0 to sectionWidth; repeats seamlessly; no posts
  "posts": { "line": PIECE, "end": PIECE, "corner": PIECE, "gate": PIECE },   // axis at x = 0, z = 0
  "gates": [
    // Closed, x from 0 (first gate post's axis) to width (second's); no posts.
    { "type": "single", "widthFt": 4, "width": 1.2192, "piece": PIECE }
  ]
}
```

`PIECE` is `{ "min": [x,y,z], "max": [x,y,z], "parts": [PART] }`, and one `PART` per material:

```jsonc
// Byte offsets into the blob. positions and normals: float32 x3; uvs: float32 x2 (v up; 0,0 without a mask);
// indices: uint32, triangles, counter-clockwise seen from outside.
{ "material": 0, "vertexCount": 96, "indexCount": 180, "positions": 0, "normals": 1152, "uvs": 2304, "indices": 3072 }
```

Coordinates: metres, right-handed, x along the run, y up with the ground at 0, z toward the fence's front. Pieces keep
their real place against the post axis: boards may stand in front of the posts, and panels may clear the ground.

The app has its engine write the file, from a request such as:

```jsonc
{
  "styleId": "wood-privacy", "material": "wood", "style": "privacy", "heightFt": 6,
  "color": { "name": "Natural", "swatch": "#C9A06B" },
  "gates": [ { "type": "single", "widthFt": 3 }, { "type": "single", "widthFt": 4 } ]
}
```

Dart: `ArcsiteReality.startFence(fence: choice, makeKit: makeKit)`; the plugin calls `makeKit` for the first kit before
AR opens. Each run in the result also has `"styleId"`, `"color"` and `"heightFt"`.

## Changing the style inside AR

```dart
ArcsiteReality.startFence(fence: choice, styles: styles, makeKit: (choice) async => path);
```

`startFence` then carries `"styles"`: `[{id, name, heightsFt, defaultHeightFt, colors: [{name, swatch, pictures}]}]`;
`pictures` are Flutter asset names, one per height. When the user confirms another style, colour or height, the plugin
calls back `makeKit {styleId, color, heightFt}` on the same channel and gets the new kit's path, or an error whose
message it shows. The whole fence changes; posts and gates stay. An empty `styles` hides the choice.
