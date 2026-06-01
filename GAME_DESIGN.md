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

## Body accumulation

Corpses are not just narrative beats. ASH is the entry point, but the
system generalizes: every boarder kill leaves a body, and bodies are an
**accumulating environmental pressure**.

Each corpse on the ship contributes:
- A **body-sanity decay multiplier** when the player is nearby
- A **disease-vector roll** per shipboard time tick
- An attraction to **Infested** intruder archetypes

### Disposal options
Each option costs something. There is no clean way to get rid of a body.

- **Airlock vent** — cheap, fast, irreversible. Triggers an exterior
  light / aggro spike (the venting plume registers from outside).
  Loses any items / logs the body was carrying.
- **Incinerate** — power + fuel cost. Section unusable during burn.
  Smoke can bleed into adjacent rooms if seals fail.
- **Freeze / store** — limited slots, reversible. Power-dependent:
  freezer failure decomposes everything stored at once.
- **Leave** — free. Body-sanity hit + disease vector + attracts
  Infested.

### Corpse interaction forcing functions
The player cannot ignore corpses indefinitely. The dominant "step over
everything" strategy is locked out by tying real progress to interaction:

- Some doors and systems require **biometric data** from specific dead
  crew (palm scanners, retinal locks, voice samples).
- Some logs are stored on **personal devices** carried by the dead.
- Some intruder kills drop **only-good-on-them** items (a unique key
  card, a syringe of the specific antitoxin they reacted to).

Ignoring corpses means locking out part of the run.

## Sanity — two pressures, one presentation

The player sees a single sanity state, expressed through HUD distortion,
voice lines, and behavior (see below). Internally, sanity has **two
pressure sources** pulling against each other:

- **BODY_SANITY** — drops from proximity to corpses, decomposition,
  gore, the smell of dead crew. Reduced by disposing of bodies.
- **ISOLATION_SANITY** — drops over time when no living contact has
  been made. Reduced by contact events.

The combined score drives all effects. The player must infer which
pressure is dominant from context — am I surrounded by bodies, or have
I been alone for hours?

### Contact sources (isolation relief)
- **Radio chatter** — small relief
- **Visual contact** with another ship in the void — small relief
- **AI conversation** — small relief, but corrupts the AI (see below)
- **Docking with live healthy humans** — large relief, rare

Contact does NOT fully refill sanity. It grants a partial restore + a
**decaying window**: ~N "good jumps" of damped decay before the normal
rate resumes. Hide-forever is a losing strategy because contact is a
real resource the player must spend time and risk acquiring.

### Sanity tiers and effects

**80–100% (clean).** He's calm. No HUD lies. No voice. Maybe one
ambient line every 15+ minutes.

**50–80% (worn).** HUD readings occasionally drift by small amounts.
Voice: diegetic confusion triggered by actual ship sounds — "What was
that?" / "Hello?" / "Anyone?" Most lines never resolve. No reassurance.

**25–50% (cracking).** HUD lies become frequent. Voice: self-talk and
talks to ASH (especially if ASH is still dead). "Get a grip." / "Just
the ship." / "Did you see that? Yeah, me neither."

**0–25% (broken).** HUD actively misreports. Voice: hallucinated
dialogue with crew who aren't there, contradictions to what's on
screen, repetition. **Loss-of-control effects** kick in.

### Loss-of-control effects (low sanity)
Four rules:
1. **Telegraphed.** There is always a visible cue (input lag, stutter,
   brief screen shake) before the character acts without input.
2. **Never directly causes permadeath.** Actions have a delay window or
   "snap back" reset. Eternal Darkness model.
3. **Scales with severity.** Small at 25%, severe at 0%.
4. **80% benign / 20% malign.** Most loss-of-control moments are
   unsettling-but-harmless. The minority that could cost the player
   must be telegraphed loudest.

Examples:
- WASD input lag / brief direction inversion
- Character walks toward a point without input
- Gun fails to fire on click, then fires unprompted seconds later
- Character "interacts" with an empty console
- Brief view sway / camera tilt

### Voice lines — internal monologue
Bypasses the tinnitus duck (the voice is inside the player's head, not
in the room — see Audio).

- **Pool of ~20+ unique lines per tier minimum.** No repetition within
  a session. Repetition kills the effect faster than any other failure.
- **Diegetic > unprompted.** ~80% of lines trigger from actual game
  events: a sound, an opening door, finding a body, finishing a repair,
  the AI speaking. The other 20% are unprompted — those are the
  unsettling ones.
- **Resolve ambiguously.** Most lines never get answered. "What was
  that?" hangs. No reassurance.
- **Low-sanity lines lie or contradict reality.** "Oh, you're back
  [crew name]" — but no one is there. "I told you to stop opening that
  door" — but the door is closed. The voice becomes an unreliable
  narrator. This is the audio-side equivalent of the HUD lying.
- **Talks to ASH.** Especially when ASH is dead. Especially as sanity
  drops. Deepens the corpse mechanic for free.
- **Suppressed during stealth.** If a Stalker is hunting and the player
  is hiding, no muttering. Replace with rapid shallow breaths or held
  breath. The *absence* of muttering during a hide sequence is itself
  a horror beat.

## AI corruption

The ship's AI provides isolation-sanity relief at a small rate per
interaction — talking to it counts as contact. Each use increases a
**hidden corruption value**.

- **Gradual**, not event-based. There is no single moment when "the AI
  turned bad."
- **Player cannot directly confirm.** No "AI status: corrupted"
  readout.
- **Irreversible within a run.** Once corruption begins, it only
  worsens.
- At sufficient corruption, the AI **lies**: wrong door reports, false
  threat warnings, misdirected resource info. No visible indicator. The
  player must infer corruption from behavior over time.

The convenient contact source is the one most likely to deceive you.
Real cost to over-reliance.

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
  reduce to "what do I keep on?" See **Exterior lights tradeoff** below.
- **Oxygen** — per-room; ties to power; breach drops it fast
- **Heat** — passive drain; engines + life support hold it
- **Fuel** — for each jump; running out = drifting forever
- **Medbay supplies** — drugs, sutures, sealant; used for healing self,
  treating crew, reviving ASH cleanly
- **Scrap / parts** — repair components for the ship itself
- **Sanity (you)** — see the dedicated **Sanity** section above for the
  two-pressure model, tiered effects, voice lines, and
  loss-of-control rules.
- **Crew bonds** — invisible, tracked. Crew you've shared bad encounters
  with trust you more. Trust modifies their willingness to take risks.

### Exterior lights — aggro tradeoff
Power routed to exterior / running lights makes the ship more visible to
external threats. Higher external draw = higher chance an external
encounter "notices" the ship during travel.

Going dark reduces aggro but costs interior visibility (your top-down
view of the ship dims) and may force tradeoffs against other systems
sharing the same generation budget. This is the central
power-management lever during the **Travel** phase: visibility vs.
concealment threaded through a single dial.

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
| Station        | Rare       | Mixed       | Resupply, trade — but sanity outcome is variable (see below) |
| Boarder attack | Triggered  | Body horror | Stop the threat — survive    |
| Derelict       | Common     | Industrial + Body | Salvage, rare equipment, risk of contamination |

### Docking — sanity tiers
On dock, the station rolls one of three states. The player cannot
pre-scan. Each rewrites the encounter's value:

- **NO_HUMANS** — empty station. Time-based small sanity hit during
  the dock procedure (the *absence* is the hit).
- **DEAD_HUMANS** — corpses present. Worse hit — body sanity stacks
  on top of the empty-station baseline.
- **LIVE_HEALTHY** — large isolation restoration. Rare. The single
  biggest sanity event in the game outside narrative beats.

Docking is therefore a real gamble, not just resupply. Players will
weigh "I need parts" against "I might be docking with a tomb."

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

1. **The Dead Man entity** in medbay — corpse, state machine,
   interaction prompts (entry point to the corpse system)
2. **Body accumulation + disposal systems** — airlock/incinerate/freeze/leave
   with their respective costs, biometric/log forcing functions
3. **Sanity — both pressures** — body + isolation pressure tracking,
   contact-source decay window, tiered effects table
4. **Voice line system** — tiered pool, diegetic triggers, stealth
   suppression, ASH conversations
5. **Audio: ambient + threat cues** — procedural drone bed, footsteps,
   per-intruder signature sounds (audio mix chain already built)
6. **AI conversation + corruption** — small contact relief that lies
   silently over time
7. **HUD-lies framework** — readouts that drift / contradict reality
   at low sanity tiers (works alongside loss-of-control input effects)
8. **Solo-character refinements** — sprint, sneak, interact, carry
   (1 large / 2 small)
9. **Encounter system** — abstraction for spawning event nodes
10. **First real encounter** — "drifting hulk" salvage
11. **First boarder intruder** — start with a Stalker archetype
12. **Docking encounter** — with the NO_HUMANS / DEAD_HUMANS / LIVE_HEALTHY tier roll
13. **Meta-progression journal** + run save state

## First-run experience (deliberate teaching)

Permadeath roguelike + invisible sanity + lying HUD + AI corruption
the player cannot directly confirm = a confused first 20 minutes if
unmanaged. The first run needs deliberate scaffolding so players have
a baseline of honest behavior to detect drift against.

Rule: **two systems are loud and obvious before the lies start.**

- **Power is honest.** PowerManager doesn't lie about itself. Players
  learn to triage generation vs. demand in the opening minutes.
- **ASH's state is observable.** Frozen / Recent / Sealed are visible
  on first inspection. The first major decision is taken under
  visible information.

Lying systems are sequenced in:
- HUD does not begin lying until sanity drops below the 50% tier.
- AI corruption does not start producing deceptive output until the
  player has talked to it several times.
- Voice lines start at the 50–80% tier with simple diegetic confusion
  ("What was that?") before escalating.

By the time deception begins, the player has spent enough time with
honest behavior to detect drift.

The first run is allowed to be lost. The **lore journal** still logs
what happened during the run, so even a confused first attempt yields
meta-progression value. Failure-as-tutorial.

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
