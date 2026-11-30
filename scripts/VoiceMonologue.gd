extends Node
# Internal-monologue dispatcher. Loads a tiered line pool from
# audio/voice/lines.json, plays MP3s through the BrainVoices bus (bypasses
# tinnitus duck since the lines are inside the player's head), and always
# emits the line text via GameState.log_message so subtitles work even
# before audio files are generated.
#
# Triggers (call from gameplay code):
#   trigger("door_open")   — a door began opening near the player
#   trigger("gun_fire")    — player fired a shot
#   trigger("hull_hit")    — player's bullet hit ship geometry
#   (unprompted lines fire from an internal timer)
#
# Tier is stubbed via set_tier() until the real sanity system lands.
# Suppression hook is in place for future stealth states (sneak/hide).

const LINES_JSON_PATH := "res://audio/voice/lines.json"
const VOICE_AUDIO_DIR := "res://audio/voice/"

const TIER_CLEAN := "clean"
const TIER_WORN := "worn"
const TIER_CRACKING := "cracking"
const TIER_BROKEN := "broken"

# Unprompted timer window (seconds). Picked uniformly each cycle.
const UNPROMPTED_MIN := 25.0
const UNPROMPTED_MAX := 60.0

# Probability a trigger event actually fires a line. Some events (gun_fire)
# fire often; we don't want a line every shot. Per-event throttle below.
const TRIGGER_CHANCE := {
	"door_open":      0.55,
	"gun_fire":       0.08,
	"hull_hit":       0.30,
	"unprompted":     1.0,
	"found_body":     1.0,
	"intruder_audio": 0.55,
	"low_health":     1.0,
	"breach":         1.0,
	"ash_interact":   1.0,
	"ai_speaks":      0.70,
	"repair_complete":0.80,
	# Damage / suffering reactions. These bypass suppression so the dude
	# can't stealth through a stab silently — bypass logic is in trigger().
	"pain_hit":       1.0,   # bullet / melee / explosion (sharp damage)
	"pain_burn":      0.45,  # fire / smoke damage (chokier, lower volume)
	"pain_critical":  1.0,   # hp dropped below critical band
	"o2_gasp":        1.0,   # O2 dipped below the alert threshold
	"o2_choke":       1.0,   # O2 in critical band — full panic
	"leak_started":   1.0,   # hull leak began in player's current room
}

# These triggers fire even while voice is _suppressed (hiding). You can't
# silently get stabbed.
const SUPPRESSION_BYPASS := {
	"pain_hit":      true,
	"pain_critical": true,
	"o2_choke":      true,
}

# Per-trigger cooldown so the same event spam can't double-fire.
const TRIGGER_COOLDOWN := 1.5

var _lines: Array = []                  # raw line entries
var _streams: Dictionary = {}           # id → AudioStream (pre-loaded)
var _used_ids: Dictionary = {}          # id → true (no repeats in session)
var _trigger_cooldown: Dictionary = {}  # event → seconds remaining
var _player: AudioStreamPlayer = null
var _tier: String = TIER_WORN
var _suppressed: bool = false
# Set permanently on death — no more sound ever, current line cut off.
# Distinct from _suppressed (hide state, recoverable).
var _silenced_permanent: bool = false
var _unprompted_timer: float = 0.0

func _ready() -> void:
	_player = AudioStreamPlayer.new()
	_player.bus = "BrainVoices"
	_player.volume_db = -14.0  # voice samples come out hot; pulled back further
	add_child(_player)
	_load_lines()
	_reset_unprompted_timer()

func _load_lines() -> void:
	if not FileAccess.file_exists(LINES_JSON_PATH):
		push_warning("VoiceMonologue: %s not found" % LINES_JSON_PATH)
		return
	var f := FileAccess.open(LINES_JSON_PATH, FileAccess.READ)
	var raw: String = f.get_as_text()
	var parsed = JSON.parse_string(raw)
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("VoiceMonologue: lines.json malformed")
		return
	_lines = parsed.get("lines", [])
	# Pre-load each MP3 directly from disk into AudioStreamMP3 — bypasses
	# Godot's resource importer so .import sidecars aren't required (we ship
	# the raw MP3s and they "just work" the first run).
	for entry in _lines:
		var stream := _load_mp3_raw(VOICE_AUDIO_DIR + entry["id"] + ".mp3")
		if stream != null:
			_streams[entry["id"]] = stream

func _load_mp3_raw(path: String) -> AudioStreamMP3:
	if not FileAccess.file_exists(path): return null
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null: return null
	var bytes := file.get_buffer(file.get_length())
	file.close()
	var stream := AudioStreamMP3.new()
	stream.data = bytes
	return stream

func _process(delta: float) -> void:
	if get_tree().paused: return
	if _silenced_permanent: return
	# Decay cooldowns regardless of suppression so they don't pile up.
	for ev in _trigger_cooldown.keys():
		_trigger_cooldown[ev] = max(0.0, _trigger_cooldown[ev] - delta)
	if _suppressed and _tier != TIER_BROKEN: return
	if _tier == TIER_CLEAN: return
	_unprompted_timer -= delta
	if _unprompted_timer <= 0.0:
		_try_play("unprompted")
		_reset_unprompted_timer()

func _reset_unprompted_timer() -> void:
	_unprompted_timer = randf_range(UNPROMPTED_MIN, UNPROMPTED_MAX)

# --- Public API ---

func set_tier(tier: String) -> void:
	_tier = tier

func get_tier() -> String:
	return _tier

func set_suppressed(s: bool) -> void:
	# Set true while the player is in a stealth/hide state — the dude holds
	# his breath instead of muttering and giving himself away. At TIER_BROKEN
	# the dude is too far gone to keep quiet, so suppression is ignored
	# (handled in trigger()).
	_suppressed = s

func silence_immediately() -> void:
	# Hard kill. Stops any in-flight line on the same frame and bars all
	# future triggers. Used by Combat.gd's _trigger_death so the voice
	# cuts off as the crew dies — no half-finished line trailing out.
	_silenced_permanent = true
	_suppressed = true
	if _player != null:
		_player.stop()

func trigger(event: String) -> void:
	if _silenced_permanent: return
	if get_tree().paused: return
	if _tier == TIER_CLEAN: return
	# Suppression (hiding from intruders) blocks most triggers. Severe
	# damage / O2-choke bypass it — you scream when something stabs you.
	# At TIER_BROKEN suppression is ignored entirely (too far gone to
	# stay quiet).
	if _suppressed and _tier != TIER_BROKEN and not SUPPRESSION_BYPASS.get(event, false):
		return
	# Probability gate so frequent events (gun_fire) don't fire every time.
	var chance: float = TRIGGER_CHANCE.get(event, 1.0)
	if randf() > chance: return
	# Per-event cooldown so even a "lucky" spam doesn't double-fire.
	if _trigger_cooldown.get(event, 0.0) > 0.0: return
	_try_play(event)
	_trigger_cooldown[event] = TRIGGER_COOLDOWN

# --- Internals ---

func _try_play(event: String) -> void:
	if _player != null and _player.playing:
		# Don't talk over himself — drop the trigger silently.
		return
	var candidates: Array = []
	for entry in _lines:
		if entry.get("tier") != _tier: continue
		if entry.get("trigger") != event: continue
		if _used_ids.has(entry["id"]): continue
		candidates.append(entry)
	if candidates.is_empty():
		# Pool exhausted for this (tier, event). Reset used set for this slice
		# so the player isn't permanently silent on a frequent trigger.
		var resettable := []
		for entry in _lines:
			if entry.get("tier") == _tier and entry.get("trigger") == event:
				_used_ids.erase(entry["id"])
				resettable.append(entry)
		if resettable.is_empty(): return
		candidates = resettable
	var pick: Dictionary = candidates[randi() % candidates.size()]
	_play_entry(pick)

func _play_entry(entry: Dictionary) -> void:
	_used_ids[entry["id"]] = true
	# Voice is audio-only by design — no subtitle emit. The dude saying
	# something you almost-but-not-quite-heard is the horror beat.
	var stream: AudioStream = _streams.get(entry["id"], null)
	if stream == null: return
	_player.stream = stream
	_player.play()
