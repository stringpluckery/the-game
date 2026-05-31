# GAME_DESIGN.md — DRIFT (working title)

The strategic vision. Read this before adding mechanics. Updated 2026-05-31.

## Elevator pitch

> You wake alone on a damaged hauler in deep space. There is one dead crew
> member in your medbay. You do not know how the others died. Your job is
> to keep the ship breathing long enough to find safe harbor — and to
> decide what to do about the body.

A **solo space-survival-horror roguelike** with FTL-derived ship-management
chassis but otherwise different shape. The ship is dying. The dark is full
of things you cannot name. You are alone — unless you choose not to be.

## How this differs from FTL (and the FTL-clone crowd)

|                        | FTL                                | DRIFT                                              |
|------------------------|------------------------------------|----------------------------------------------------|
| Crew                   | 3–8 interchangeable units          | **1 (you).** Other crew are rare, named, mortal.   |
| Threats                | Mostly other ships                 | **Mostly your own ship + intruders aboard it.**    |
| Combat                 | Centerpiece, every 1–3 min         | **Last resort.** Most threats can't be shot.       |
| Pace                   | Briskly tactical                   | **Slow burn.** Long stretches of dread + repair.   |
| Crew death             | Attrition — replace at next port   | **Catastrophic and permanent.**                    |
| Ship                   | Heals between encounters           | **Degrades permanently.** Damage is forever.       |
| Information            | HUD is honest                      | **HUD lies when your sanity drops.**               |
| Music / sound          | Cheerful chiptune                  | **Sound design IS the threat indicator.**          |
| Aesthetic              | Hand-drawn cartoony                | **Dim industrial gloom + cosmic flicker.**         |

## The five pillars

1. **The ship is dying.** Damage is permanent within a run. You are not
   winning by being strong — you are winning by limping toward harbor.
   Every system you keep running is a deliberate triage choice.

2. **The horror comes onto your ship.** External enemies exist but mostly
   as vectors that DEPOSIT something onto your hull. The cat-and-mouse is
   internal: a thing is in the cargo hold, the lights in engineering have
   gone out, comms keeps repeating a phrase that isn't English. Your job
   is keeping the interior YOURS.

3. **You are alone — but not necessarily.** You start as the only living
   person on board. There is one dead crew member in medbay. What happens
   to him depends on choices, tech, and what you encounter. Other
   survivors exist out there, rare and named, and any of them can die.

4. **Sound is the primary threat indicator.** You hear a thing before you
   see it. Distant clanks. The ship settling. Breathing on the wrong
   channel. Sensors are unreliable; ears are not (usually).

5. **The HUD lies.** Sanity is a real resource. As it drops, your readouts
   start to drift. Doors report "open" when they're not. Crew status flips.
   The compass spins. Players cannot blindly trust the screen at low
   sanity — which makes high sanity the most valuable resource of all.

## The Dead Man (central narrative hook)

When you wake, there is a corpse in medbay. He has a name — let's call him
**ASH** for now. He starts in one of these states (chosen at run start or
discovered as you wake):

- **Frozen** — vacuum-stable, safe to leave indefinitely
- **Recent** — body is fresh, will decay
- **Sealed** — in a closed med-pod, sustained

ASH is the most loaded object in the game. Things that can happen:

- **Revive (clean):** spend rare medbay resources + intact equipment +
  successful research. You gain a real second crew member with skills and
  voice and history. Massive boon.
- **Revive (cheap/desperate):** patch him together with whatever's at
  hand. Risk of him coming back wrong — slow, dim, hostile-curious.
- **Contaminate:** exposed to biological vector from a derelict / breach.
  Reanimates as something hungry. Now there is a thing on your ship that
  used to be a crew member.
- **Cosmic anomaly:** exposed to a non-physical contaminant. Reanimates
  as something that isn't ASH anymore at all. Possibly negotiable.
  Possibly worse.
- **Stay dead:** the safe choice. Loses the upside (he could have been a
  crew member) but removes one major risk vector.

ASH is the player's first major moral and tactical decision and the
emergent-story engine for the rest of the run.

## Core loop

1. **Wake** — title sequence / cold open establishes the run
2. **Stabilize** — assess ship damage, ration power, decide on ASH
3. **Plot a course** — pick the next waypoint (sensor reading, signal,
   distress beacon, anomaly, station). Each costs fuel + time.
4. **Travel** — time passes. Sounds happen. Sanity drains slightly.
   Random shipboard events (system failure, hallucination, comms ping).
5. **Encounter** — one substantial event at the destination. Salvage a
   derelict, evade a thing, decide whether to dock with a station, etc.
6. **Resolve** — pay the costs, claim the rewards.
7. **Return to step 3** until you reach harbor (win) or die (run ends).

Run length target: **1–3 hours**. Smaller event count than FTL but each
event has weight.

## Tone — mixed (all four)

Per direction: body horror + cosmic horror + industrial + psychological,
braided together. Each *encounter type* leans into one:

- **Derelicts** → industrial + body horror (the ship is broken, something
  inside might still be alive in the wrong way)
- **Anomalies** → cosmic (the laws don't hold here; sensors useless)
- **Stations / convoys** → psychological (everyone seems fine but
  something is off, can you trust the captain you're talking to?)
- **Solo travel events** → industrial + psychological (the ship itself
  is the threat: failing seals, drifting power, your own paranoia)

## Mechanics

### Resources
- **Power** — already implemented. Central to survival. Most decisions
  reduce to "what do I keep on?"
- **Oxygen** — per-room; ties to power; breach drops it fast
- **Heat** — passive drain; engines + life support hold it
- **Fuel** — for each jump; running out = drifting forever
- **Medbay supplies** — drugs, sutures, sealant; used for healing self,
  treating crew, reviving ASH cleanly
- **Scrap / parts** — repair components for the ship itself
- **Sanity (you)** — capacity for stress; drops on stressful events,
  recovers on rest + safe stretches
- **Crew bonds** — invisible, tracked. Crew you've shared bad encounters
  with trust you more. Trust modifies their willingness to take risks.

### Solo character control
- Top-down 3D view (already built)
- Click-to-walk via the existing waypoint pathfinding
- Carry items in hand (1 large or 2 small)
- Interact with stations (consoles, doors, ASH's pod, the airlock)
- Sprint costs O2 faster; tip-toeing past a sleeping thing requires
  walking; bumping into objects in the dark makes noise

### Audio / sound design
- **Procedural drone bed** — low ambient hum, varies by ship state
- **Diegetic sounds** — footsteps (yours), door servos, system alarms,
  things bumping against the hull from outside
- **Comms** — radio chatter, distress signals, mysterious repeating
  phrases, voices that shouldn't be there
- **Threat audio** — different intruders have signature sounds you
  learn to recognize. You hear them coming.

### Encounter types
| Type           | Frequency  | Lean        | Reward (if survived)         |
|----------------|------------|-------------|------------------------------|
| Drifting hulk  | Common     | Industrial  | Scrap, fuel, sometimes parts |
| Distress call  | Uncommon   | Psychological | Maybe a survivor; maybe a trap |
| Cosmic anomaly | Rare       | Cosmic      | Tech, lore, sanity tax       |
| Station        | Rare       | Mixed       | Resupply, trade, maybe a job |
| Boarder attack | Triggered  | Body horror | Stop the threat — survive    |
| Derelict       | Common     | Industrial + Body | Salvage, rare equipment, risk of contamination |

### Intruders aboard
Different threat patterns:
- **Scavenger** — looking for parts, will flee if confronted
- **Hunter** — actively seeks crew, methodical
- **Stalker** — patient, picks off the weak/isolated
- **Infested** — slow, contagious; touching = infection chance
- **Anomaly** — defies physics; can't be killed by conventional means;
  must be locked away, lured into airlock, etc.

### Meta-progression (between runs)
Light, FTL-style:
- **Discoveries unlocked** — new starting equipment, new ASH starting
  states, new ship layouts (one per few runs)
- **Lore journal** — every encounter logs an entry; piece together what
  happened to your ship's crew, what's in deep space
- **Achievements that aren't just stats** — "Revive ASH successfully",
  "Survive without combat", "Lock an anomaly in the cargo bay"

## What we keep from the current build

- 3D top-down view ✓
- Procedural ship hull (CSGPolygon3D + textures + normal map) ✓
- Room system with doors + waypoint pathfinding ✓
- PowerManager + addons ✓
- Chaotic light flicker on power strain ✓
- Door HP with HSV LED fade ✓
- Crew HP + LED (just one crew now — you) ✓
- HUD bracket aesthetic (slim FTL-style strips) ✓
- Shield-on-impact arcs ✓
- The eerie palette ✓

## What we add (priority order)

1. **The Dead Man entity** in medbay — corpse Node3D, state machine,
   interaction prompts
2. **Audio system** — procedural drone + sound triggers per event
3. **Solo-character input refinements** — sprint, sneak, interact, carry
4. **Encounter system** — abstraction for spawning event nodes
5. **Sanity meter** — invisible state, drives HUD distortion at low values
6. **One real encounter type** — start with "drifting hulk" salvage
7. **Boarder intruder** — one threat that boards and stalks the ship
8. **Meta-progression journal** + run save state

## What we drop / de-emphasize

- Combat against other ships in real-time (or postpone it indefinitely)
- The "4 weapon slots that recharge" FTL convention — weapons are very
  rare, very deliberate (1 turret maybe?)
- Multiple shield levels — just "shields up or down"
- Beacon-to-beacon high-frequency map — fewer encounters, deeper

## Reference touchstones

- **Alien (1979)** — industrial gloom, cat-and-mouse
- **Iron Lung** — solo claustrophobic vessel
- **Subnautica** — survival in hostile environment
- **Dredge** — small craft with growing wrongness
- **Pacific Drive** — repair + journey + hostile traversal
- **The Thing** — paranoia about who's still themselves
- **Event Horizon** — cosmic deep-space dread
- **Hardspace: Shipbreaker** — salvage as gameplay
- **FTL** — only as inspiration for ship-system management chrome

## Anti-patterns (do not commit)

- Boss fights in real-time combat against enemy ships
- "Press X to revive ASH safely" with no risk
- Generic "infection meter goes up" without sensory cues
- Cheap jumpscares
- HUD that's always accurate even when it shouldn't be
- Procedural narrative that feels random — every encounter should feel
  authored, even if generated
