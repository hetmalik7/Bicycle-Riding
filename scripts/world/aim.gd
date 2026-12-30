class_name Aim
extends RefCounted
## Ray-vs-volume helpers for the on-foot crosshair aim tests. Structures and
## pickups have no physics bodies, so targets expose math bounding boxes or
## cylinders through `aim_test` and the player tests its eye-camera ray here.


## Distance along the ray to the first hit of `box` (in the ray's own space),
## 0 when the origin is already inside, or INF when it misses within `max_dist`.
static func ray_aabb(origin: Vector3, dir: Vector3, box: AABB, max_dist: float) -> float:
	var t_min := 0.0
	var t_max := max_dist
	for axis in 3:
		var o: float = origin[axis]
		var d: float = dir[axis]
		var lo: float = box.position[axis]
		var hi: float = lo + box.size[axis]
		if absf(d) < 1.0e-8:
			if o < lo or o > hi:
				return INF
			continue
		var t1 := (lo - o) / d
		var t2 := (hi - o) / d
		if t1 > t2:
			var tmp := t1
			t1 = t2
			t2 = tmp
		t_min = maxf(t_min, t1)
		t_max = minf(t_max, t2)
		if t_min > t_max:
			return INF
	return t_min


## Ray test against a box in `node`'s local space, returning the world-space
## distance to the first hit (handles the node's rotation and uniform scale).
static func ray_aabb_local(node: Node3D, origin: Vector3, dir: Vector3, box: AABB,
		max_dist: float) -> float:
	var inv := node.global_transform.affine_inverse()
	var local_origin := inv * origin
	var local_dir := inv.basis * dir
	var d_len := local_dir.length()
	if d_len < 1.0e-8:
		return INF
	local_dir /= d_len
	var hit := ray_aabb(local_origin, local_dir, box, max_dist * d_len)
	if is_inf(hit):
		return INF
	return hit / d_len


## Ray test against an upright cylinder (vertical axis through `center`,
## `radius`, half-height `half_height`), including its end caps. Returns the
## distance to the first hit, 0 when the origin is inside, or INF when missed.
static func ray_cylinder(origin: Vector3, dir: Vector3, center: Vector3, radius: float,
		half_height: float, max_dist: float) -> float:
	var rel := origin - center
	var radial_sq := rel.x * rel.x + rel.z * rel.z
	if radial_sq <= radius * radius and absf(rel.y) <= half_height:
		return 0.0
	var best := INF
	var a := dir.x * dir.x + dir.z * dir.z
	if a > 1.0e-8:
		var b := 2.0 * (rel.x * dir.x + rel.z * dir.z)
		var c := radial_sq - radius * radius
		var disc := b * b - 4.0 * a * c
		if disc >= 0.0:
			var sq := sqrt(disc)
			for t: float in [(-b - sq) / (2.0 * a), (-b + sq) / (2.0 * a)]:
				if t >= 0.0 and t <= max_dist:
					var y := rel.y + dir.y * t
					if absf(y) <= half_height:
						best = minf(best, t)
	if absf(dir.y) > 1.0e-8:
		for cap: float in [-half_height, half_height]:
			var t := (cap - rel.y) / dir.y
			if t >= 0.0 and t <= max_dist:
				var px := rel.x + dir.x * t
				var pz := rel.z + dir.z * t
				if px * px + pz * pz <= radius * radius:
					best = minf(best, t)
	return best
