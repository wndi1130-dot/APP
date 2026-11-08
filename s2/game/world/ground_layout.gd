extends RefCounted
## One owner's last ground layout; placement decisions stay in GroundLook.

const GroundLook = preload("res://game/world/ground_look.gd")

var memory: GroundLook.Memory = GroundLook.Memory.new()
var searched: Array:
	get:
		return memory.searched
var widened: int:
	get:
		return memory.widened


func build(items: Array, blocked: Callable = Callable()) -> Array:
	return GroundLook.lay(items, blocked, memory)
