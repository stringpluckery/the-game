extends Node
# Data — ship has multiple DECKS. Hull exterior is shared; each deck has
# its own rooms + door layout + system mix.

const ROOM_SIZE := 5.0
const WALL_HEIGHT := 3.0
const WALL_THICKNESS := 0.3

# Per-room-system list of equipment offsets (from room center). These are
# the positions where a flamethrower hit can ignite a fire — consoles,
# machinery, beds — physical objects that would actually catch flame.
# Loot caches (lockers, crates, cabinets) are intentionally excluded;
# they're not power-bearing or fuel-rich. Y is ignored for proximity
# (top-down view); it's set to 0 by convention here.
const EQUIPMENT_OFFSETS := {
	"pilot":   [Vector3(0, 0, -1.6), Vector3(0, 0, 0.2)],
	"medbay":  [Vector3(0, 0, 1.6), Vector3(-1.6, 0, 1.6)],
	"weapons": [Vector3(0, 0, -1.6), Vector3(0.7, 0, -1.6)],
	"quarters":[Vector3(-0.7, 0, -1.5), Vector3(0.7, 0, -1.5)],
	"engines": [Vector3(0, 0, 0), Vector3(1.6, 0, -1.0), Vector3(-1.6, 0, -0.4)],
	"power":   [Vector3(0, 0, 0), Vector3(-1.6, 0, 0)],
	"oxygen":  [Vector3(0, 0, 1.5), Vector3(-1.5, 0, 0.6), Vector3(1.5, 0, 0.6)],
	"cargo":   [Vector3(0, 0, 0)],
}

# Hull silhouette (top-down). Single source of truth — Ship.gd's
# _build_hull_exterior reads this, and the shields popup uses the same
# polygon to draw the real ship in the readout. Units are meters in
# ship-local space (-Z = bow forward). PackedVector2Array constructors
# aren't allowed in const exprs in Godot 4, so this is a var.
var HULL_OUTLINE: PackedVector2Array = PackedVector2Array([
	Vector2(0.0,  -8.6),
	Vector2(1.4,  -8.0),
	Vector2(2.8,  -7.0),
	Vector2(4.2,  -5.4),
	Vector2(5.3,  -3.5),
	Vector2(5.5,  -1.0),
	Vector2(5.6,   1.4),
	Vector2(5.5,   3.5),
	Vector2(5.0,   4.7),
	Vector2(4.4,   6.6),
	Vector2(4.6,   8.4),
	Vector2(3.1,   9.1),
	Vector2(1.4,   8.0),
	Vector2(0.0,   8.3),
	Vector2(-1.4,  8.0),
	Vector2(-3.1,  9.1),
	Vector2(-4.6,  8.4),
	Vector2(-4.4,  6.6),
	Vector2(-5.0,  4.7),
	Vector2(-5.5,  3.5),
	Vector2(-5.6,  1.4),
	Vector2(-5.5, -1.0),
	Vector2(-5.3, -3.5),
	Vector2(-4.2, -5.4),
	Vector2(-2.8, -7.0),
	Vector2(-1.4, -8.0),
])

const DECKS := [
	{
		"id": "cmd",
		"name": "CMD DECK",
		"accent": Color(0.40, 0.85, 1.0),
		"rooms": [
			{
				"id": "bridge", "system": "pilot",
				"center": Vector3(-2.5, 0, -2.5),
				"accent": Color(1.00, 0.78, 0.42),
			},
			{
				"id": "medbay", "system": "medbay",
				"center": Vector3(2.5, 0, -2.5),
				"accent": Color(0.55, 0.95, 0.85),
			},
			{
				"id": "quarters", "system": "quarters",
				"center": Vector3(-2.5, 0, 2.5),
				"accent": Color(0.95, 0.62, 0.32),
			},
			{
				"id": "workshop", "system": "weapons",
				"center": Vector3(2.5, 0, 2.5),
				"accent": Color(0.78, 0.42, 0.18),
			},
		],
		"doors": [
			{ "pos": Vector3(0, 0, -2.5), "axis": "vert",
				"a": "bridge",   "b": "medbay" },
			{ "pos": Vector3(0, 0,  2.5), "axis": "vert",
				"a": "quarters", "b": "workshop" },
			{ "pos": Vector3(-2.5, 0, 0), "axis": "horz",
				"a": "bridge",   "b": "quarters" },
			{ "pos": Vector3( 2.5, 0, 0), "axis": "horz",
				"a": "medbay",   "b": "workshop" },
		],
	},
	{
		"id": "eng",
		"name": "ENG DECK",
		"accent": Color(1.0, 0.55, 0.20),
		"rooms": [
			{
				"id": "engineering", "system": "engines",
				"center": Vector3(-2.5, 0, -2.5),
				"accent": Color(1.00, 0.50, 0.20),
			},
			{
				"id": "reactor", "system": "power",
				"center": Vector3(2.5, 0, -2.5),
				"accent": Color(1.00, 0.40, 0.15),
			},
			{
				"id": "cargo", "system": "cargo",
				"center": Vector3(-2.5, 0, 2.5),
				"accent": Color(0.65, 0.62, 0.58),
			},
			{
				"id": "life_support", "system": "oxygen",
				"center": Vector3(2.5, 0, 2.5),
				"accent": Color(0.70, 0.95, 0.80),
			},
		],
		"doors": [
			{ "pos": Vector3(0, 0, -2.5), "axis": "vert",
				"a": "engineering", "b": "reactor" },
			{ "pos": Vector3(0, 0,  2.5), "axis": "vert",
				"a": "cargo",       "b": "life_support" },
			{ "pos": Vector3(-2.5, 0, 0), "axis": "horz",
				"a": "engineering", "b": "cargo" },
			{ "pos": Vector3( 2.5, 0, 0), "axis": "horz",
				"a": "reactor",     "b": "life_support" },
		],
	},
]

# Position of the lift pad — shared between decks. Player must stand on
# this tile (within LIFT_RADIUS) to switch decks. The lift sits in a central
# atrium where the four rooms' inner walls have been cut back by LIFT_ATRIUM_HALF.
const LIFT_POS := Vector3(0, 0, 0)
const LIFT_RADIUS := 1.2  # max distance from pad center to use the lift
const LIFT_ATRIUM_HALF := 1.2  # half-extent of the open atrium around the lift
