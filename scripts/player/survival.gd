class_name Survival
extends RefCounted
## Survival needs: stamina, hydration and hunger, each 0..1.
##
## Hydration and hunger drain slowly (about 20 minutes from full to empty, a
## little faster while pedalling, slower in shelter). Stamina drains while
## pedalling and refills on foot or resting (faster in shelter). Any need at
## zero blocks pedalling until it is restored.

signal changed

## Seconds for a full bar of hydration or hunger to drain while idle.
const NEED_DRAIN_TIME := 1200.0
## Extra need drain while pedalling (fraction of the idle rate).
const PEDAL_NEED_DRAIN_BONUS := 0.5
## Need drain multiplier while inside a shelter zone.
const SHELTER_DRAIN_MULT := 0.5
## Stamina lost per second of pedalling (full bar lasts about 5 minutes).
const STAMINA_PEDAL_DRAIN := 0.0033
## Stamina regained per second while standing on foot.
const STAMINA_REST_REGEN := 0.11
## Stamina regained per second while walking on foot.
const STAMINA_WALK_REGEN := 0.06
## Shelter zones speed up stamina recovery by this factor.
const SHELTER_REGEN_MULT := 4.0
## Once stamina has hit zero, pedalling stays locked until it recovers to this.
const RECOVER_THRESHOLD := 0.2

var stamina: float = 1.0
var hydration: float = 1.0
var hunger: float = 1.0
var _exhausted: bool = false


## Advances all needs. `pedaling` is true while the rider is actually driving
## the pedals (only counts while stamina, hydration and hunger allow it).
func tick(delta: float, pedaling: bool, moving_on_foot: bool, sheltered: bool, resting: bool = false) -> void:
	var before := [stamina, hydration, hunger]
	var drain_mult := 1.0 + (PEDAL_NEED_DRAIN_BONUS if pedaling else 0.0)
	if sheltered:
		drain_mult *= SHELTER_DRAIN_MULT
	if not resting:
		hydration = maxf(0.0, hydration - delta * drain_mult / NEED_DRAIN_TIME)
		hunger = maxf(0.0, hunger - delta * drain_mult / NEED_DRAIN_TIME)
	if pedaling:
		stamina = maxf(0.0, stamina - delta * STAMINA_PEDAL_DRAIN)
		if stamina <= 0.0:
			_exhausted = true
	else:
		var rate := STAMINA_WALK_REGEN if moving_on_foot else STAMINA_REST_REGEN
		if sheltered:
			rate *= SHELTER_REGEN_MULT
		stamina = minf(1.0, stamina + delta * rate)
		if _exhausted and stamina >= RECOVER_THRESHOLD:
			_exhausted = false
	if not is_equal_approx(before[0], stamina) or not is_equal_approx(before[1], hydration) \
			or not is_equal_approx(before[2], hunger):
		changed.emit()


## True while the rider may pedal: stamina, hydration and hunger all above zero.
func can_pedal() -> bool:
	return not _exhausted and stamina > 0.0 and hydration > 0.0 and hunger > 0.0


## True when a need is completely empty (pedalling is blocked).
func is_blocked() -> bool:
	return not can_pedal()


## Applies a consumable item definition's hunger/hydration values.
func consume(def: Dictionary) -> void:
	hydration = clampf(hydration + float(def.get("hydration", 0.0)) / 100.0, 0.0, 1.0)
	hunger = clampf(hunger + float(def.get("hunger", 0.0)) / 100.0, 0.0, 1.0)
	changed.emit()


## Full stamina (used by "Rest until Sunrise").
func refill_stamina() -> void:
	stamina = 1.0
	_exhausted = false
	changed.emit()


## Restores a small amount of stamina, useful for tests / future items.
func restore_stamina(amount: float) -> void:
	stamina = clampf(stamina + amount, 0.0, 1.0)
	if _exhausted and stamina >= RECOVER_THRESHOLD:
		_exhausted = false
	changed.emit()
