class_name NavDetour
extends NpcNav.PathJob

## A short walk round [NavObstacles] boxes, solved on a worker thread like any
## [NpcNav.PathJob] ([method NpcNav.request_detour]): grid A* at
## [constant CELL] m over a window round the two ends. A cell is open when it
## is on the baked navmesh (walls, kerbs, baked furniture: [MeshIndex]) and
## outside every padded box. The cell path is pulled tight into a few
## corners; [member NpcNav.PathJob.path] is empty when there is no way.
##
## Everything the run reads is copied in before it starts (the boxes) or never
## changes after it is built (the mesh index), so the main thread can carry on
## filing boxes meanwhile.

enum { PENDING, OK, NO_PATH, GOAL_BLOCKED }
const CELL := 0.25
## Window margin round the two ends, and the largest window side (m).
const MARGIN := 4.0
const MAX_SPAN := 30.0
## Open cells the search may close before it gives up (a closed-in goal).
const MAX_EXPAND := 3500
## A goal inside a pad moves to the nearest open cell this many cells off.
const GOAL_NUDGE := 4
## Started inside a pad (brushed a car): cells this close to the start count
## as open so the body can step out.
const ESCAPE := 0.7

var boxes := PackedFloat32Array()
var pad := NavObstacles.PAD
var index: MeshIndex = null
var status := PENDING
## The goal the path ends at (moved off a box when [member status] is OK but
## the asked one was covered).
var goal := Vector3.INF
var micros := 0
var expanded := 0

var _ox := 0.0
var _oz := 0.0
var _w := 0
var _h := 0
var _feet := 0.0
var _ylo := 0.0
var _yhi := 0.0
## Per cell: 0 not looked at, 1 open, 2 shut.
var _cls := PackedByteArray()
var _start := -1
var _escape := false


## Walkable cells of a baked navmesh: polygon ids by 2 m cell, and a point
## test against them. Built once per bake on a worker thread, read only after.
class MeshIndex extends RefCounted:
	const GRID := 2.0
	var _vx := PackedFloat32Array()
	var _vz := PackedFloat32Array()
	var _start := PackedInt32Array()
	var _verts := PackedInt32Array()
	var _ymin := PackedFloat32Array()
	var _ymax := PackedFloat32Array()
	var _grid: Dictionary = {}
	var polygons := 0
	var build_usec := 0

	func build(mesh: NavigationMesh) -> void:
		var t0 := Time.get_ticks_usec()
		var verts := mesh.get_vertices()
		_vx.resize(verts.size())
		_vz.resize(verts.size())
		var vy := PackedFloat32Array()
		vy.resize(verts.size())
		for i in verts.size():
			_vx[i] = verts[i].x
			_vz[i] = verts[i].z
			vy[i] = verts[i].y
		polygons = mesh.get_polygon_count()
		_ymin.resize(polygons)
		_ymax.resize(polygons)
		_start.resize(polygons + 1)
		for p in polygons:
			var poly := mesh.get_polygon(p)
			_start[p] = _verts.size()
			var x0 := INF
			var x1 := -INF
			var z0 := INF
			var z1 := -INF
			var y0 := INF
			var y1 := -INF
			for v: int in poly:
				_verts.append(v)
				x0 = minf(x0, _vx[v])
				x1 = maxf(x1, _vx[v])
				z0 = minf(z0, _vz[v])
				z1 = maxf(z1, _vz[v])
				y0 = minf(y0, vy[v])
				y1 = maxf(y1, vy[v])
			_ymin[p] = y0
			_ymax[p] = y1
			for cx in range(floori(x0 / GRID), floori(x1 / GRID) + 1):
				for cz in range(floori(z0 / GRID), floori(z1 / GRID) + 1):
					var key := Vector2i(cx, cz)
					var list: Variant = _grid.get(key)
					if list == null:
						list = []
						_grid[key] = list
					(list as Array).append(p)
		_start[polygons] = _verts.size()
		build_usec = Time.get_ticks_usec() - t0

	## (x, z) lies on a polygon whose height range meets [param ylo]-[param yhi].
	func on_mesh(x: float, z: float, ylo: float, yhi: float) -> bool:
		var list: Variant = _grid.get(Vector2i(floori(x / GRID), floori(z / GRID)))
		if list == null:
			return false
		for p: int in list:
			if _ymax[p] + 0.3 < ylo or _ymin[p] - 0.3 > yhi:
				continue
			var a := _start[p]
			var b := _start[p + 1]
			var sign := 0.0
			var inside := true
			var last := _verts[b - 1]
			for k in range(a, b):
				var v := _verts[k]
				var cross := (_vx[v] - _vx[last]) * (z - _vz[last]) - (_vz[v] - _vz[last]) * (x - _vx[last])
				if absf(cross) > 1e-5:
					if sign == 0.0:
						sign = signf(cross)
					elif signf(cross) != sign:
						inside = false
						break
				last = v
			if inside:
				return true
		return false


## Worker thread.
func run() -> void:
	var t0 := Time.get_ticks_usec()
	_solve()
	micros = Time.get_ticks_usec() - t0


func _solve() -> void:
	var lo := Vector2(minf(from.x, to.x), minf(from.z, to.z)) - Vector2.ONE * MARGIN
	var hi := Vector2(maxf(from.x, to.x), maxf(from.z, to.z)) + Vector2.ONE * MARGIN
	if hi.x - lo.x > MAX_SPAN or hi.y - lo.y > MAX_SPAN:
		status = NO_PATH
		return
	_ox = lo.x
	_oz = lo.y
	_w = ceili((hi.x - lo.x) / CELL)
	_h = ceili((hi.y - lo.y) / CELL)
	_feet = minf(from.y, to.y)
	_ylo = minf(from.y, to.y) - 0.6
	_yhi = maxf(from.y, to.y) + 0.6
	_cls.resize(_w * _h)
	_cls.fill(0)
	_start = _cell_at(from)
	var target := _cell_at(to)
	if _start < 0 or target < 0:
		status = NO_PATH
		return
	_escape = not _open(_start)
	goal = to
	if not _open(target):
		target = _nearest_open(target)
		if target < 0:
			status = GOAL_BLOCKED
			return
		goal = _center(target, to.y)
	var cells := _search(target)
	if cells.is_empty():
		status = NO_PATH
		return
	path = _pull(cells)
	status = OK


## Grid A* from [member _start] to [param target]; the cell ids start to goal.
func _search(target: int) -> PackedInt32Array:
	var n := _w * _h
	var g := PackedFloat32Array()
	g.resize(n)
	g.fill(INF)
	var parent := PackedInt32Array()
	parent.resize(n)
	parent.fill(-1)
	var closed := PackedByteArray()
	closed.resize(n)
	closed.fill(0)
	var heap_id := PackedInt32Array()
	var heap_f := PackedFloat32Array()
	var tx := target % _w
	var tz := target / _w
	g[_start] = 0.0
	_push(heap_id, heap_f, _start, _octile(_start % _w, _start / _w, tx, tz))
	while not heap_id.is_empty():
		var cur := _pop(heap_id, heap_f)
		if closed[cur] != 0:
			continue
		closed[cur] = 1
		expanded += 1
		if cur == target:
			var out := PackedInt32Array()
			var at := cur
			while at >= 0:
				out.append(at)
				at = parent[at]
			out.reverse()
			return out
		if expanded > MAX_EXPAND:
			break
		var cx := cur % _w
		var cz := cur / _w
		for dz in range(-1, 2):
			for dx in range(-1, 2):
				if dx == 0 and dz == 0:
					continue
				var nx := cx + dx
				var nz := cz + dz
				if nx < 0 or nz < 0 or nx >= _w or nz >= _h:
					continue
				var nb := nz * _w + nx
				if closed[nb] != 0 or not _passable(nb):
					continue
				var step := 1.0
				if dx != 0 and dz != 0:
					# No corner cutting past a shut cell.
					if not _passable(cz * _w + nx) or not _passable(nz * _w + cx):
						continue
					step = 1.41421356
				var cost := g[cur] + step
				if cost < g[nb]:
					g[nb] = cost
					parent[nb] = cur
					_push(heap_id, heap_f, nb, cost + _octile(nx, nz, tx, tz))
	return PackedInt32Array()


static func _octile(ax: int, az: int, bx: int, bz: int) -> float:
	var dx := absi(ax - bx)
	var dz := absi(az - bz)
	return float(maxi(dx, dz)) + 0.41421356 * float(mini(dx, dz))


static func _push(ids: PackedInt32Array, fs: PackedFloat32Array, id: int, f: float) -> void:
	ids.append(id)
	fs.append(f)
	var i := ids.size() - 1
	while i > 0:
		var up := (i - 1) >> 1
		if fs[up] <= fs[i]:
			break
		var t_id := ids[up]
		var t_f := fs[up]
		ids[up] = ids[i]
		fs[up] = fs[i]
		ids[i] = t_id
		fs[i] = t_f
		i = up


static func _pop(ids: PackedInt32Array, fs: PackedFloat32Array) -> int:
	var top := ids[0]
	var last := ids.size() - 1
	ids[0] = ids[last]
	fs[0] = fs[last]
	ids.resize(last)
	fs.resize(last)
	var i := 0
	while true:
		var l := i * 2 + 1
		if l >= last:
			break
		var m := l
		if l + 1 < last and fs[l + 1] < fs[l]:
			m = l + 1
		if fs[i] <= fs[m]:
			break
		var t_id := ids[m]
		var t_f := fs[m]
		ids[m] = ids[i]
		fs[m] = fs[i]
		ids[i] = t_id
		fs[i] = t_f
		i = m
	return top


func _cell_at(p: Vector3) -> int:
	var x := floori((p.x - _ox) / CELL)
	var z := floori((p.z - _oz) / CELL)
	if x < 0 or z < 0 or x >= _w or z >= _h:
		return -1
	return z * _w + x


func _center(cell: int, y: float) -> Vector3:
	return Vector3(_ox + (float(cell % _w) + 0.5) * CELL, y, _oz + (float(cell / _w) + 0.5) * CELL)


## Open: on the mesh and off every padded box.
func _open(cell: int) -> bool:
	var c := _cls[cell]
	if c == 0:
		var x := _ox + (float(cell % _w) + 0.5) * CELL
		var z := _oz + (float(cell / _w) + 0.5) * CELL
		var free := not _in_box(x, z)
		if free and index != null and not index.on_mesh(x, z, _ylo, _yhi):
			free = false
		c = 1 if free else 2
		_cls[cell] = c
	return c == 1


## (x, z) is inside a padded box that reaches the walker band.
func _in_box(x: float, z: float) -> bool:
	var i := 0
	while i < boxes.size():
		if boxes[i + 8] < _feet + NavObstacles.HIGH and boxes[i + 9] > _feet + NavObstacles.LOW:
			var dx := x - boxes[i]
			var dz := z - boxes[i + 1]
			if absf(dx * boxes[i + 2] + dz * boxes[i + 3]) <= boxes[i + 6] + pad \
					and absf(dx * boxes[i + 4] + dz * boxes[i + 5]) <= boxes[i + 7] + pad:
				return true
		i += NavObstacles.STRIDE
	return false


func _passable(cell: int) -> bool:
	if _open(cell):
		return true
	if not _escape:
		return false
	var dx := float(cell % _w - _start % _w) * CELL
	var dz := float(cell / _w - _start / _w) * CELL
	return dx * dx + dz * dz <= ESCAPE * ESCAPE


func _nearest_open(cell: int) -> int:
	var cx := cell % _w
	var cz := cell / _w
	var best := -1
	var best_d := INF
	for dz in range(-GOAL_NUDGE, GOAL_NUDGE + 1):
		for dx in range(-GOAL_NUDGE, GOAL_NUDGE + 1):
			var nx := cx + dx
			var nz := cz + dz
			if nx < 0 or nz < 0 or nx >= _w or nz >= _h:
				continue
			var d := float(dx * dx + dz * dz)
			if d < best_d and _open(nz * _w + nx):
				best_d = d
				best = nz * _w + nx
	return best


## Line of sight, sampled every 0.1 m: each sample on a passable cell and,
## where the cell is open, itself off every padded box (a cell is open by its
## centre, and a pulled line can pass its corner).
func _clear(a: Vector3, b: Vector3) -> bool:
	var span := Vector2(b.x - a.x, b.z - a.z).length()
	var steps := maxi(1, ceili(span / 0.1))
	for s in range(1, steps + 1):
		var t := float(s) / float(steps)
		var p := a.lerp(b, t)
		var cell := _cell_at(p)
		if cell < 0 or not _passable(cell):
			return false
		if _open(cell) and _in_box(p.x, p.z):
			return false
	return true


## The cell path as a few corners: from each anchor, the farthest cell still
## in plain sight. Ends on [member goal].
func _pull(cells: PackedInt32Array) -> PackedVector3Array:
	var out := PackedVector3Array()
	var anchor := from
	var total := maxf(Vector2(goal.x - from.x, goal.z - from.z).length(), 0.01)
	var i := 0
	var last := cells.size() - 1
	while i < last:
		var j := i + 1
		while j < last and _clear(anchor, _center(cells[j + 1], anchor.y)):
			j += 1
		if j == last:
			break
		var p := _center(cells[j], 0.0)
		var frac := clampf(Vector2(p.x - from.x, p.z - from.z).length() / total, 0.0, 1.0)
		p.y = lerpf(from.y, goal.y, frac)
		out.append(p)
		anchor = p
		i = j
	out.append(goal)
	return out
