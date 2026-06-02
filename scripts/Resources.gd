extends Node
# Resources — autoload. Single source of truth for the player's stockpile
# of carriable resources (scrap, parts, fuel, medbay). Anything that
# consumes a resource (repair flows, future ASH revival, future jump cost)
# goes through consume(). Anything that grants one (loot caches, future
# encounter rewards) goes through add().
#
# Held items (1 large or 2 small) are NOT tracked here — that's per-crew
# state and lives on the Crew node when it ships.

signal changed(id: String, value: int, delta: int)
signal insufficient(id: String, needed: int, have: int)

var stockpile: Dictionary = {
	"scrap": 0,
	"parts": 0,
	"fuel": 0,
	"medbay": 0,
}

func add(id: String, n: int) -> void:
	if not stockpile.has(id) or n == 0: return
	stockpile[id] = int(stockpile[id]) + n
	changed.emit(id, stockpile[id], n)

func has(id: String, n: int) -> bool:
	if not stockpile.has(id): return false
	return int(stockpile[id]) >= n

func consume(id: String, n: int) -> bool:
	if n <= 0: return true
	if not has(id, n):
		insufficient.emit(id, n, int(stockpile.get(id, 0)))
		return false
	stockpile[id] = int(stockpile[id]) - n
	changed.emit(id, stockpile[id], -n)
	return true

func get_count(id: String) -> int:
	return int(stockpile.get(id, 0))
