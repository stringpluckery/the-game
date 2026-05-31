# DRIFT (working title)

A solo space-survival-horror roguelike. You wake alone on a damaged
hauler in deep space. There's one dead crew member in your medbay. You
don't know how the others died.

Built in **Godot 4.6.3**.

## Read these first

| Doc                      | What it is                                          |
|--------------------------|-----------------------------------------------------|
| [`GAME_DESIGN.md`](GAME_DESIGN.md) | Game pitch, pillars, mechanics, references          |
| [`STYLE_GUIDE.md`](STYLE_GUIDE.md) | Visual style + HUD rules — read before any UI work  |
| [`NEXT_SESSION.md`](NEXT_SESSION.md) | Where we left off + how to continue                 |
| [`SETUP_MOBILE.md`](SETUP_MOBILE.md) | One-time Android export setup (PC steps)            |

## Run on PC

Place the portable Godot binary at `tools\Godot_v4.6.3-stable_win64.exe`
(see [godotengine.org/download](https://godotengine.org/download/), this
repo doesn't ship the binary), then:

```pwsh
.\tools\Godot_v4.6.3-stable_win64.exe --path .
```

Press the play button in the editor.

## Run on phone

Follow [`SETUP_MOBILE.md`](SETUP_MOBILE.md) once on the PC, then build
the APK from `Project → Export → Android` and install with `adb`.

## Architecture summary

- **3D top-down view**, orthographic camera, ship-bow toward top of screen.
- **Procedural ship**: `CSGPolygon3D` hull silhouette + normal-mapped
  hex-panel plating + per-room dynamic lights.
- **Multi-deck**: each deck is a `Node3D` subtree; lift pad at center
  switches which one is visible.
- **Power-driven chaos**: every interior light cracks/dies independently
  when the ship's power demand exceeds generation.
- **HUD**: floating-bracket frames (no solid panels), top VITALS strip +
  left CREW column + bottom CONTROL strip.

## Key scripts

```
scripts/
├── Ship.gd         — procedural ship (decks, hull, lights, doors, props)
├── Combat.gd       — scene controller, camera, input, crew movement
├── Data.gd         — DECKS array (per-deck rooms + doors)
├── PowerManager.gd — generation/demand + chaos level
├── BottomPanel.gd  — HUD strips + quick menu
├── HudBracket.gd   — floating-frame primitive
├── PowerMeter.gd   — vertical audio-meter
├── HudHpBar.gd     — HSV-ramp HP bar
└── ...
```

```
art/
├── generate_hull_texture.py    — albedo for hull plating
├── generate_hull_normal.py     — tangent normal map from height field
├── process_assets.py           — eerie palette recolor of Kenney sources
└── processed/                  — committed generated assets used by the game
```

```
shaders/
├── post.gdshader   — screen post-process (event-driven, mostly idle)
└── shield.gdshader — Fresnel shield (deprecated; particles replaced it)
```

## License

Internal project. CC0 / Kenney source assets used during processing are
not redistributed; only the processed derivatives ship in
`art/processed/`.
