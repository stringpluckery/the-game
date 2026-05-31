# NEXT SESSION — pick up here

This file is the canonical handoff for resuming work on **DRIFT** (working
title) in a new Claude Code session. Read first.

## What this is

A solo space-survival-horror roguelike in the FTL lineage but explicitly
NOT an FTL clone. Repo: github.com/stringpluckery/the-game.

**Canonical references** (read these in order):
1. **`GAME_DESIGN.md`** — game design pitch, pillars, mechanics
2. **`STYLE_GUIDE.md`** — visual style + HUD rules
3. **`README.md`** — quick-start

## Current state (v1.2)

- Godot 4.6.3 project. Multi-deck 3D ship (CMD + ENG decks) with
  lift-based switching (`[T]` key or DECK button).
- Hull silhouette: smooth CSGPolygon3D with normal-mapped hex plating.
- Per-room lighting + chaotic flicker driven by PowerManager state.
- Shield is invisible until hit — particle arcs on impact.
- Custom procedural sprites + shaders. No external 3D assets in use.
- HUD: floating-bracket frames (VITALS top, CREW left, CONTROL bottom).
- Crew = 1 (you). Dead crew member "ASH" in medbay (entity not built yet).
- Quick menu on `[SPACE]` for system toggles + diagnostics test buttons.

## Where I left off

**v1.2 just landed.** Multi-deck ship is functional. Next priority items
from `GAME_DESIGN.md` § "What ships next":

1. **ASH entity** in medbay — corpse Node3D with state machine
2. **Audio system** — procedural drone + event triggers
3. **Solo character refinements** — sprint / sneak / interact / carry
4. **Encounter system** — abstraction for event nodes
5. **Sanity meter** — invisible state that distorts HUD at low values
6. **First real encounter:** drifting hulk salvage
7. **First intruder:** one boarder type that stalks the ship
8. **Meta-progression journal** + save state

Ask the user which to start on. **ASH entity** is highest leverage — it's
the centerpiece of the game's identity.

## How to run

### On the PC (Windows, primary dev box)

```pwsh
cd "D:\Claude Projects\The Game"
.\tools\Godot_v4.6.3-stable_win64.exe --path .
```

Press `▶ Play` in the editor. Or run directly:

```pwsh
.\tools\Godot_v4.6.3-stable_win64.exe --path . scenes/Main.tscn
```

### Smoke test (headless, catches parse errors)

```pwsh
.\tools\Godot_v4.6.3-stable_win64.exe --headless --path . --quit-after 60
```

### Screenshot mode (renders one clean frame to art/preview_raw.png)

```pwsh
.\tools\Godot_v4.6.3-stable_win64.exe --path . scenes/Main.tscn -- screenshot
```

### Mobile (Android)

See `SETUP_MOBILE.md` for one-time PC setup. After that:
- Open editor → Project → Export → Android → "Export Project"
- Or via CLI: `Godot.exe --path . --export-debug "Android" build/the-game-debug.apk`
- Side-load APK to phone

## Key code locations

- `scripts/Ship.gd` — procedural ship (decks, hull, lighting, doors)
- `scripts/Combat.gd` — scene controller, camera, input, crew movement
- `scripts/Data.gd` — DECKS array (rooms + doors per deck)
- `scripts/PowerManager.gd` — power generation/demand + chaos state
- `scripts/BottomPanel.gd` — HUD (VITALS, CREW, CONTROL strip, quick menu)
- `scripts/HudBracket.gd` — the floating-bracket frame primitive
- `scripts/PowerMeter.gd` — vertical audio-meter style power readout
- `scripts/HudHpBar.gd` — HSV-ramp HP bar widget
- `scenes/Combat.tscn` — main 3D scene
- `shaders/post.gdshader` — screen post-process (mostly off; damage events)
- `shaders/shield.gdshader` — (deprecated; shield is now particle-based)
- `art/generate_*.py` — procedural texture + sprite generators
- `art/processed/` — generated assets used by the game

## Tooling

- Godot 4.6.3 portable in `tools/` (NOT committed — see `.gitignore`)
- Python + PIL + numpy for procedural texture/normal-map generation
- `gh` CLI authenticated as `stringpluckery`

## Memory anchors

I (the agent) have written memory entries in
`C:\Users\cgmor\.claude\projects\D--Claude-Projects-The-Game\memory\`:
- `project_drift_direction.md` — the genre pivot
- `project_the_game.md` — base project info
- `project_v05_pivot.md` — 3D pivot decision
- `project_ship_building.md` — ship upgrade meta layer (future)
- `feedback_visuals_matter.md` — visual standards
- `reference_style_guide.md` — pointer to STYLE_GUIDE.md

The user's persistent preferences and design decisions are encoded there.
