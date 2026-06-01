# The Game — Visual Style Guide

The reference for every visual addition. Read before adding rooms, props,
ships, or effects. The goal is a coherent vibe: a dim salvaged ship adrift
in deep space, occasional vibrant accents cutting through the dark.

References: *Alien* (1979) industrial decay; *Iron Lung* primitive-but-atmospheric
geometry; *Dead Space* / *Subnautica* layered hulls; *FTL* room convention;
*Hardspace: Shipbreaker* salvaged-ship aesthetic.

---

## 1. Visual budget

Every frame the camera sees has three layers competing for attention:

| Layer       | Brightness | Detail density | Purpose                       |
|-------------|------------|----------------|-------------------------------|
| Space       | Near-black | None           | Negative space, void          |
| Hull        | Dim        | Medium         | Ship silhouette, "lived-in"   |
| Interior    | Lit        | High           | Gameplay focal point          |
| Emissives   | Bright pops| Low surface area| Direction, life, alarms      |

**Default state = DIM.** Brightness is reserved for events (alarms, damage,
intruders). Reach for darkness first; let lights earn their visibility.

---

## 2. Palette

Linear color values. Each band is a range — pick within it for variation.

### Hull / structure (dark teal-gray family)
| Token        | Hex range            | Use                                    |
|--------------|----------------------|----------------------------------------|
| `space`      | #020306 – #060810    | World background, void                 |
| `hull_dark`  | #1c2226 – #2a323a    | Hull underside, shadowed plates        |
| `hull_base`  | #20282f – #34404a    | Main hull surface                      |
| `hull_mid`   | #3a444e – #4a5560    | Raised details, panel edges, equipment |
| `hull_high`  | #56646f – #70808c    | Top edges, polished trim, highlights   |

### Accent / emissive (warm-cool pairs)
| Token        | Hex range            | Use                                    |
|--------------|----------------------|----------------------------------------|
| `amber_warm` | #9c6022 – #c08436    | Bridge lights, status, warm displays   |
| `amber_hot`  | #d8a040 – #f0c060    | Engine glow inner, hot accents         |
| `cyan_cool`  | #2a8aa8 – #50a8c8    | Sensor screens, status, console glow   |
| `green_med`  | #50a890 – #80c4b0    | Medbay, vital monitors, biological     |
| `red_warn`   | #d02020 – #ff3838    | **RESERVED** — alarms, hull breach, low HP, intruder cue. **Never a passive accent.** |
| `green_nav`  | #20c850 – #50e870    | Starboard nav, all-clear, ready        |
| `green_sick` | #4a9050 – #6cc070    | **RESERVED** — cosmic wrongness: AI corruption, anomaly contamination, post-broken-tier HUD lies, dead-crew telemetry. Sickly, fluorescent-tinted. |

### Color reservation discipline (read this before adding ANY new accent)

The doc's horror requires that **red** and **green_sick** are *information*,
not decoration. Every time a passive (non-event) surface uses red, the
budget for "this is actually bad" erodes. Hard rules:

- **`red_warn` may only render when a threat-state is true.** A room
  accent, prop emissive, or HUD frame that is "always red" is forbidden.
  This includes weapons / workshop rooms — pick `amber_hot` or
  `rust_med` instead. The single allowed exception is **diegetic nav
  beacons** (port = red, starboard = green_nav).
- **`green_sick` may only render when sanity ≤ ~50% OR a cosmic
  encounter is active.** Players must read this color as "something is
  wrong with my perception or the world." If green_sick appears in
  baseline UI, players will not later perceive it as wrongness.
- **`green_nav` and `green_med` stay reassuring.** Don't tint them
  toward `green_sick` to indicate corruption — that's `green_sick`'s
  job.

### Salvage / weathering
| Token        | Hex range            | Use                                    |
|--------------|----------------------|----------------------------------------|
| `rust_dark`  | #5a3220 – #74422a    | Heavy rust, scorch shadows             |
| `rust_med`   | #8a4a28 – #a25a30    | Light rust, wear                       |
| `patch`      | #4a3e30 – #6a5040    | Mismatched repair plates               |
| `scorch`     | #1a1614 – #28201c    | Burns, damage                          |

---

## 3. Lighting principles

- **One reason per light.** Every light source must have a diegetic source:
  ceiling fixture (now invisible), console glow, engine combustion, nav
  beacon, sensor dish. Never add light "just to brighten a scene."
- **Room lights:** OmniLight3D at ceiling height, energy 3.0–4.5, omni_range
  6–8m, shadow_enabled = true. Color = the room's accent.
- **Hull exterior:** receives only ambient + spill from emissives. No direct
  hull-lighting lights. Slight `emission_energy_multiplier` (0.03–0.06) on
  hull materials so the silhouette reads against pure-black space.
- **Emissives are the eye-catchers.** Use sparingly. `emission_energy_multiplier`
  3–8 for things meant to draw the eye (reactor, beacon, console screens).
- **Ambient:** energy 0.15–0.25, color in `hull_dark` / `space` family.
- **Bloom:** moderate (`glow_strength` 1.2–1.5, `glow_bloom` 0.20–0.30).
  Emissives should have a soft halo, not a smear.
- **SSAO:** enabled, intensity ~1.4. Corners darker than centers.

---

## 4. Geometry — avoiding the "lego" look

The single biggest failure mode of procedural 3D is right-angle box stacking.
Every visible hull section must satisfy at least TWO of the following:

1. **Non-box silhouette** — angled / hexagonal / curved edges. Use
   `PrismMesh`, rotated boxes, or `CylinderMesh` viewed from above (circles).
2. **Surface texture overlay** — an albedo map with panel seams, bolts,
   scratches, gradients. Generated procedurally in `art/generate_*.py`.
3. **Multi-layer composition** — base plate (large) + raised detail (medium)
   + micro-detail (small). At least 3 distinct Y-heights per section.
4. **Asymmetric placement** — strict bilateral symmetry is sterile. Add
   1–3 features that break symmetry: a patched plate, a single extra
   antenna, a cargo crate on one side only.

### Mechanical motifs that read as "real ship"

| Motif                   | Implementation                                       |
|-------------------------|------------------------------------------------------|
| Hexagonal armor plates  | Texture pattern; or hand-built via PrismMesh         |
| Bolts / rivets          | Small flat cylinders, radius 0.04–0.08, scattered on seams |
| Pipes / conduits        | Thin horizontal cylinders rotated to lay flat        |
| Tanks / canisters       | Vertical cylinders (visible from above as circles)   |
| Diagonal struts         | Rotated boxes at 30°–45° on Y                        |
| Vents / grates          | Striped texture or fine box arrays                   |
| Sensor dishes           | Flat disks with central emissive eye                 |
| Antenna masts           | Thin tall poles with emissive blinking tip          |

### Required detail layers per scale

| Element scale | Layers required                                       |
|---------------|-------------------------------------------------------|
| > 6m (hull sections, big rooms) | Base + texture + 2+ micro-detail clusters |
| 2–6m (props, modules)           | Base + 1 raised detail + 1 emissive accent |
| < 2m (small props)              | Base + 1 emissive or texture detail        |

---

## 5. Materials

`StandardMaterial3D` parameters by surface type:

| Surface         | albedo       | roughness | metallic | emission                  |
|-----------------|--------------|-----------|----------|---------------------------|
| Hull plate      | `hull_base`  | 0.55–0.70 | 0.40–0.55| `hull_mid`, energy 0.03–0.06 |
| Hull trim       | `hull_mid`   | 0.50–0.60 | 0.50–0.60| `hull_high`, energy 0.05–0.10 |
| Console screen  | `space`      | 0.10–0.20 | 0.10     | accent color, energy 2.0–4.0 |
| Engine glow     | `space`      | 0.30      | 0.10     | amber, energy 5.0–9.0     |
| Reactor core    | `space`      | 0.20      | 0.10     | amber_hot, energy 4.0–7.0 |
| Nav beacon      | `space`      | 0.30      | 0.10     | red_warn / green_nav, energy 4.0–6.0 |
| Glass / window  | very low     | 0.15–0.25 | 0.10     | warm dim, energy 0.5–1.0  |
| Patched plate   | `patch`      | 0.70–0.85 | 0.15–0.25| none                      |
| Rust            | `rust_med`   | 0.85–0.95 | 0.05–0.10| none                      |

---

## 6. Atmosphere

WorldEnvironment defaults (Combat.tscn):

- `background_mode = SKY`, sky color `space`
- `ambient_light_color` ≈ `space.lerp(hull_dark, 0.5)`, energy 0.15–0.25
- `tonemap_mode = FILMIC`
- `glow_enabled = true`, intensity 0.7, strength 1.25, bloom 0.25,
  blend_mode = SOFTLIGHT
- `fog_enabled = true`, `volumetric_fog_enabled = true`,
  density 0.02–0.03, color in `space` / `hull_dark` family
- `ssao_enabled = true`, intensity 1.4
- `adjustments_enabled = true`, saturation 1.15, contrast 1.08

Never increase ambient to "see better" — increase emissives instead.
Never disable fog "because it looks dim" — the dim is the point.

---

## 7. Camera

- **Combat / ship view:** orthographic, straight down. `size = 22`,
  `near = 0.5`, `far = 60`.
- Camera "up" vector = `-Z` (world) so ship bow = top of screen.
- No idle drift in strict top-down (read as a deliberate blueprint view).
- Future modes (boarding action, captain's chair) — separate cameras,
  different rules.

---

## 8. How to add new content

### A new room
1. Pick a system identity (pilot / weapons / medbay / etc.) and an accent
   color from §2.
2. Add room data to `Data.ROOMS`: id, system, center, accent.
3. Build runs through `Ship._build_rooms_and_lights` + `Ship._build_props`.
4. In `_build_props`, add a `match` branch:
   - 1 large prop (console, bunk, reactor, workbench) — meets §4 detail
     requirements.
   - 1+ emissive accent (screen, LED row, status panel) using the room's
     accent color.
   - 1 optional asymmetric detail (crate, debris, personal item).

### A new ship hull
1. Define rooms as above.
2. Extend `Ship._build_hull_exterior` with the silhouette specific to this
   ship — different bow shape, engine count, etc.
3. Use the §2 hull palette. Vary trim and weathering for character.
4. Add at least one asymmetric feature.

### A new prop / equipment
1. Scale: typical 0.5–1.5m on any axis.
2. Mesh: NOT a single box. Compose: base (cylinder/box) + detail layer
   (panel / stripe) + emissive accent (LED / screen).
3. Material follows §5.

### A new emissive effect (alarm, damage, intruder)
1. Color from §2 accent palette only — never invent new hues.
2. Energy: punchy (4.0+) but pulsed / animated, not constant.
3. Tied to a diegetic source (siren mounted on a wall, sparks from a
   damaged panel, biological glow from an intruder).

---

## 9. Anti-patterns (do not commit)

- Single primitive `BoxMesh` as a final visible element with no
  surface treatment.
- Increasing ambient or sun_fill above the §3 caps to "see better."
- Adding lights without a diegetic source.
- Using `Color.WHITE` for emissives — always pick from the accent palette.
- Inventing new accent hues — extend the palette in §2 instead.
- Persistent post-process effects (grain, scanlines) — events only.
- Strict bilateral symmetry on any hull section larger than 4m.
- Pure black-and-white contrast — always tinted by `hull_dark` or `space`.

---

## 10. HUD

The HUD reads as a sci-fi command-bridge overlay — floating frames with thin
glowing brackets, not solid panels with backgrounds. No global chrome.

### Visual rules

- **No solid panel backgrounds.** Every HUD frame is transparent except
  for an optional faint inner tint (alpha ≤ 0.06) for legibility.
- **Frames defined by their corners + edges**, not filled rectangles.
  Each frame draws four short angular brackets at the corners (~16-22px
  long) and thin horizontal lines along the top + bottom inner margin.
- **Accent color per frame** — drawn from §2 palette. Color carries
  meaning: cyan = sensors/info, amber = weapons/warm systems,
  red = warning, green = life/crew, magenta = special.
- **Title strip:** small colored band along the top inside the frame
  containing the title text (e.g. "VESSEL", "ARMS", "CREW"). Black
  text on accent-colored background, 10–12pt monospace-feel font.
- **Border line weight:** 1.2–1.6px. Sharp.
- **Bracket length:** 18–22px each leg.
- **Text within frames:** uppercase, font 10–13pt. Subdued white-cyan
  for body, accent-colored for emphasis. No long sentences.
- **Subordinate values:** show as small bars or segmented LEDs in the
  same accent color. Bars are 4–8px tall, thin and clean.
- **Spacing:** items inside frames separated by 3–6px vertically. No
  fat padding.

### Frame catalog

| Frame      | Position            | Size       | Accent  | Contents                                                        |
|------------|---------------------|------------|---------|-----------------------------------------------------------------|
| VESSEL     | top-left            | 300×100    | cyan    | Hull HP bar; shields segment readout; scrap & fuel counts       |
| SENSORS    | top-right           | 240×100    | red     | Threat count; boarding alarm; hull breach indicator             |
| CREW       | left side, mid      | 220×280    | green   | Per-crew row: name, HP bar (HSV ramp), current room, role icon  |
| ARMS       | right side, mid     | 220×320    | amber   | Per-weapon row: name, charge bar, power cost, fire hotkey       |
| CONTROLS   | bottom full-width   | 1280×100   | mixed   | SYSTEMS (lights toggles), POWER meter, CMD hints                |
| QUICK MENU | center, modal/pause | 460×460    | cyan    | Defense / life-support / diagnostics buttons, footer hint       |

### Per-frame contents (planned)

**VESSEL** (cyan)
- Large hull HP bar (HSV ramp green→red as HP drops)
- Shield meter (segmented, current/max)
- Compact stats row: `SCRAP 42  FUEL 8  REACTOR 6/10`

**SENSORS** (red)
- Threat readout: "CONTACTS: 0" or "HOSTILE +1"
- Boarding alarm row (blank when none; flashes red when intruder aboard)
- Hull breach indicator (room count + total atmosphere %)

**CREW** (green) — first new panel built this iteration
- Title strip "CREW"
- One row per crew member containing:
  - Initial-in-circle (matches crew accent on backpack LED)
  - Name (3-4 chars, uppercase)
  - HP bar with same HSV ramp as backpack LED + door LEDs
  - Tiny "in: ROOM" label
- Empty slots show "—  EMPTY" placeholder
- Future: status icons (suffocating, on fire, in melee)

**ARMS** (amber)
- Up to 4 weapon slots
- Each slot:
  - Name (e.g. "BURST LASER", "ION CANNON", "SCATTER MISSILE")
  - Horizontal charge bar (fills as the weapon recharges)
  - Power cost (small `⚡N` indicator on the right)
  - Hotkey (1, 2, 3, 4)
  - Click or hotkey to enter targeting mode
- Greys out when offline (no power, weapons room unmanned)

**CONTROLS** (existing bottom strip — restyled)
- Existing SYSTEMS / POWER / CMD sections wrapped in HudBracket
- Eventually grows to include sensors toggle, manual aim hotkey, etc.

**QUICK MENU** (centered, accessed via SPACE)
- Existing toggles + diagnostics
- Future: SAVE / LOAD, settings, ship upgrade access

### Implementation primitive

`scripts/HudBracket.gd` — a `MarginContainer` subclass with custom `_draw()`
that paints brackets + edges + title strip in `accent_color`. Children are
laid out by MarginContainer as normal. Used for every HUD frame so
they share one source of styling truth.

### Interaction rules

- **Hover:** brackets pulse brighter (+15% value) for ~0.15s.
- **Click:** if frame contains an actionable element (weapon slot, crew
  row), brackets flash full-bright then back.
- **Critical state:** when the system this frame represents is in trouble
  (low hull, depowered weapons, hurt crew), the bracket color shifts
  toward red and pulses.

---

## 11. Sanity-driven visual states

The HUD lies and the dude cracks. The whole screen must shift with sanity
so HUD distortion reads as *internal collapse*, not a UI bug. Visual
states layer on top of normal rendering via post-process, vignette, and
HUD modulation — nothing in the world geometry itself changes.

| Tier         | Saturation | Vignette | Chromatic aberration | HUD jitter             | green_sick presence |
|--------------|-----------|---------|----------------------|------------------------|--------------------|
| 80–100% clean| 1.00      | mild    | none                 | none                   | none               |
| 50–80% worn  | 0.95      | mild+   | 0.5px on edges       | sub-pixel digit flicker| none               |
| 25–50% crack | 0.85      | tight   | 1.5px on edges       | digits cycle occasionally; HUD frame edges shimmer | rare flashes — corner of vision only |
| 0–25% broken | 0.70      | heavy   | 3.0px on edges + occasional 1-frame full-screen tear | digits actively wrong; readouts contradict each other | persistent at edges; AI / corrupted readouts tint sick |

### Two-pressure tint
Sanity is two pressures — render accordingly. Layered tints applied as
gentle color-grade adjustments (saturation already drops per tier above):

- **Body sanity dropping** (corpses nearby, decomposition): warm reds
  bleed into the shadow ramp. Cinema-grade `rust_dark`/`rust_med`
  underbed in dark areas.
- **Isolation sanity dropping** (long time alone): cool blues drain
  warmth from non-essential lights. Fog density creeps up. The world
  feels farther away.

### HUD-lies baseline twitch
Even at 100% sanity, give HUD readouts a subtle pre-baseline twitch
(sub-pixel font shimmer, occasional comma drift). Players adapt to it.
Later "lies" then amplify a baseline players trust, instead of starting
from a perfect-clean state where any drift reads as a glitch.

### Lights flicker tied to sanity (not just power)
Power-strain flicker stays. Add a *second* flicker source driven by
sanity tier — at cracking+ tiers, room lights flicker MORE OFTEN than
power alone would warrant. The player will blame the ship; it's the
perception. This is the audio-tinnitus's visual sibling.

---

## 12. Voice / subtitle treatment

Voice lines are *the* atmosphere channel (see `GAME_DESIGN.md` §Sanity).
They must read distinctly from system logs.

### Subtitle bracket (bottom-center)

| Property              | Value                                  |
|-----------------------|----------------------------------------|
| Position              | Bottom-center, ~10–14% above bottom HUD strip |
| Width                 | ~60% of screen, centered, single line breaks to wrap |
| Font                  | Same monospace family, **italic**      |
| Size                  | 18–22pt (significantly larger than 12pt system log) |
| Color                 | Warm cream `#f0e8c8` (#f0e8c8 ≈ rgb(240,232,200)) — distinct from amber accents |
| Backdrop              | Subtle translucent black (alpha 0.15) with 1px top/bottom amber-warm rule lines — matches bracket aesthetic |
| Animation             | Fade-in 0.18s, hold (line length × 0.4s + 4s min), fade-out 1.2s |
| Polyphony             | Never overlapping. New triggers drop while one is on screen. |

### Subtitle escalation by sanity tier
The subtitle itself can drift with sanity:

- **clean / worn**: clean italic, warm cream
- **cracking**: occasional letter-spacing variance (1-2px jitter on first
  word), italic angle slightly steeper
- **broken**: text occasionally renders with a 1–2px chromatic split
  (red ghost left, cyan ghost right) — *the typed thought itself is
  unstable*. Use sparingly (~10% of broken lines) so it stays unsettling
  rather than gimmicky.

### Anti-patterns
- Voice subtitles in the system-log column. Visually equates a "Hello?"
  whisper with "Hull hit (47 total)" — kills the horror.
- Permanent backdrop boxes around subtitles. The dim, half-readable
  quality is part of the dread.
- Subtitles that linger forever or stack — voice lines should land,
  hang, fade. One thought at a time.

---

## 13. Inspirations to revisit

When stuck, look at:

- **Alien (1979) Nostromo corridors** — for industrial-utilitarian detail
- **Iron Lung (2022)** — for atmospheric primitive geometry
- **Subnautica** — for "you're in a tiny vessel in a vast dark"
- **FTL** — for room composition and stat readability
- **Hardspace: Shipbreaker** — for salvaged-ship texturing & layered hulls
- **Dead Space: USG Ishimura** — for "ship is a character" detailing
