-- are the bodies of walker w inside standing unit s, whose models stand at places: one of them between the front of s and
-- CLEAR_MARGIN beyond its back rank, and within its width? Moving or not: one that stops inside keeps the lanes open.
-- (085l: count = true: every body is looked at, and how many overlap is returned as well - the pair ghost's log)
local function overlaps(s, w, places, margin, count)
	if w.gone or not w.dx or not places then return false end
	local ax, az = -w.dz, w.dx
	local front, back, smin, smax = nil, nil, nil, nil
	for _, q in pairs(places) do
		local t, a = q[1] * w.dx + q[3] * w.dz, q[1] * ax + q[3] * az
		if not front or t < front then front = t end
		if not back or t > back then back = t end
		if not smin or a < smin then smin = a end
		if not smax or a > smax then smax = a end
	end
	if not front then return false end
	local r, reach = model_radius(w), model_radius(s)
	margin = margin or (w.walks and CLEAR_MARGIN or 0) -- one that stopped holds them only while it really overlaps
	local n = 0
	for _, b in ipairs(bodies_of(w)) do
		local t, a = b[1] * w.dx + b[2] * w.dz, b[1] * ax + b[2] * az
		if t + r > front - reach and t - r < back + reach + margin and a + r > smin - reach and a - r < smax + reach then
			if not count then return true end
			n = n + 1
		end
	end
	if count then return n > 0, n end
	return false
end

-- is walker w still inside standing unit s (as s stood at the opening)?
local function still_inside(s, w)
	local m = s.in_memo and s.in_memo[w] -- (O7: once per look and walker; dropped where s.stood changes)
	if m and m[1] == state.ticks then return m[2] end
	local v = overlaps(s, w, s.stood)
	s.in_memo = s.in_memo or {}
	s.in_memo[w] = { state.ticks, v }
	return v
end

-- does the order of walker w end before the real front of standing unit s (the nearest model along its way, less the radius;
-- the walker's own front bodies and radius and 1 m counted)? Only asked when the order ends short of the middle of s.
function FIRE.stops_short(w, s)
	local ok, places = pcall(near_places, s)
	if not ok then return false end
	local front = nil
	for _, p in pairs(places) do
		local t = (p[1] - w.x) * w.dx + (p[3] - w.z) * w.dz
		if not front or t < front then front = t end
	end
	if not front then return false end
	local ahead = 0 -- how far its front bodies lie ahead of its middle
	local bok, bodies = pcall(bodies_of, w)
	for _, b in ipairs(bok and bodies or {}) do
		ahead = math.max(ahead, (b[1] - w.x) * w.dx + (b[2] - w.z) * w.dz)
	end
	local stops = w.way + ahead + (model_radius(w)) + 1 < front - (model_radius(s))
	if not RELEASE.on then -- (log, debug level only) once per walker / stander / order: what the decision rests on (run 50: a walker ordered to stop short opened lanes)
		w.stops_said = w.stops_said or {}
		local key = s.key .. ':' .. tostring(w.order_at)
		if not w.stops_said[key] then
			w.stops_said[key] = true
			local n, sx, sz = 0, 0, 0
			local nok, near = pcall(near_places, w)
			for _, p in pairs(nok and near or {}) do n, sx, sz = n + 1, sx + p[1], sz + p[3] end
			log(('  G2? %s, order of %s: way %.1f, stander front %.1f, walker front bodies %.1f ahead, radii %.2f / %.2f -> %s | position() %.1f / %.1f, ordered_position() %.1f / %.1f, models middle %s, heading %s'):format(
				s.label, w.label, w.way, front, ahead, model_radius(w), model_radius(s), stops and 'stops short: no lanes' or 'reaches it: lanes', w.x, w.z, w.gx or 0, w.gz or 0,
				n > 0 and ('%.1f / %.1f'):format(sx / n, sz / n) or 'unreadable', tostring(w.heading)))
		end
	end
	return stops
end

-- is walker w about to pass through standing unit s? Returns how far ahead of w the middle of s is, or nil (and 'leaving'
-- when it walks away from s)
local function passing(w, s)
	local rx, rz = s.x - w.x, s.z - w.z
	local along = rx * w.dx + rz * w.dz
	local across = math.abs(rx * w.dz - rz * w.dx)
	if across > s.half + w.half * 0.5 then return nil end -- walks past it
	if along < 0 then -- the middle of s lies behind the middle of w
		if s.lane > 0 and s.served and s.served[w] and s.opened_at and (w.order_at or -1000) <= s.opened_at then
			-- the lanes opened for this order: they stay while it crosses, and close when it is well past (as ever)
			if along < -(s.half + 5) then return nil end
		else
			-- walking away from s (it was never in front of it, or turned back): it counts only while its bodies still
			-- overlap s (as it stood at the opening, or as it stands now when it has no lanes: it may still get them)
			local ok, inside = false, false
			if s.lane > 0 then
				ok, inside = pcall(still_inside, s, w)
			elseif along >= -(s.half + 5) then -- (further behind than that it is not worth reading the models)
				if not RELEASE.on and (s.near_tick ~= state.ticks or w.near_tick ~= state.ticks) then -- (085q B8: which caller reads the models of phase 'near')
					if diag.in_missed then state.nr_missed = (state.nr_missed or 0) + 1 else state.nr_pass = (state.nr_pass or 0) + 1 end
				end
				ok, inside = pcall(function() return overlaps(s, w, near_places(s)) end)
			end
			if not (ok and inside) then return nil, 'leaving' end
		end
	end
	if along > w.way + s.half then return nil end -- the walker stops before it
	if along > s.half + w.speed * LOOK_SECONDS + 5 then return nil end -- still far away
	if along > w.way and FIRE.stops_short(w, s) then return nil end -- ... or its order ends before its real front
	return along
end

-- the current leadership of a unit (the int in its morale block), or nil when the block is not known / the number odd
function LEAD.of(entry)
	if not state.lead_at then return nil end
	local ok, n = pcall(function()
		local pointer = unit_pointer(entry.unit)
		return pointer and signed_word(mr.read(pointer, state.lead_at, 4))
	end)
	if ok and type(n) == 'number' and n >= -1000 and n <= 1000 then return n end -- (0 or less is the lowest steadiness; beyond 1000 either way is no leadership)
	return nil
end

-- how steady a unit is: its leadership / LEAD.norm, between x0.5 and x1.5 (x1 when the leadership is not known); a
-- wavering unit is x0.5 at most. A steadier unit reorganises faster (shorter waits, less lag per step) and, because the
-- split takes less time, later. Read at most once per look (cached by tick).
local function steadiness(entry)
	if entry.lead_tick ~= state.ticks then
		entry.lead_tick, entry.lead_now = state.ticks, LEAD.of(entry)
	end
	local f = entry.lead_now and math.max(0.5, math.min(1.5, entry.lead_now / LEAD.norm)) or 1.0
	if yes(entry.unit, 'is_wavering') then f = math.min(f, 0.5) end
	return f
end

-- (log) the leadership of a unit and what it counts as
function LEAD.note(entry)
	local f = steadiness(entry)
	return ('leadership %s (x%.2f)'):format(entry.lead_now and tostring(entry.lead_now) or 'unknown', f)
end

-- the random wait (battle ticks) before a model of this unit starts: shorter for a steadier unit
local function waits(entry, ticks)
	return math.max(0, math.floor(ticks / steadiness(entry) + 0.5))
end

-- [formation part: tested on its own by the mock test]
-- the walker's formation, from where its models stand: files across its way, ranks along it, spacing of the men.
-- With W, D the spread across / along and s the spacing, (W / s + 1) (D / s + 1) = men. Returns nil when unreadable.
local function formation(places, dx, dz, men)
	local alo, ahi, dlo, dhi, count = nil, nil, nil, nil, 0
	for _, p in pairs(places) do
		local a, d = p[1] * dz - p[3] * dx, p[1] * dx + p[3] * dz
		if not alo or a < alo then alo = a end
		if not ahi or a > ahi then ahi = a end
		if not dlo or d < dlo then dlo = d end
		if not dhi or d > dhi then dhi = d end
		count = count + 1
	end
	men = math.max(men or 0, count)
	if count < 4 then return nil end
	local W, D = ahi - alo, dhi - dlo
	if W < 0.5 then return nil end
	local b = W + D
	local spacing = (b + math.sqrt(b * b + 4 * (men - 1) * W * D)) / (2 * (men - 1))
	if not (spacing > 0.3 and spacing < 20) then return nil end
	local files = math.floor(W / spacing + 0.5) + 1
	local ranks = math.max(1, math.floor(men / files + 0.5))
	return files, ranks, spacing
end
-- [formation part: tested on its own by the mock test]

-- [merge part: tested on its own by the mock test]
-- a further walker while the lanes are open (several big units through one standing unit, also at an angle). Across =
-- along the lanes' axis, from the split point (where the two halves of the standing unit part). bodies: { { a, t0, t1 }
-- }: a body's across now and the stretch of its way (t0.. t1 m ahead) that lies in the standing unit; k: how far it
-- drifts across per metre of its way (0 when it walks along the lanes). Returns the span it sweeps, r (its radius)
-- added, or nil when there is no body.
local function sweep(bodies, k, r)
	local lo, hi = nil, nil
	for _, b in ipairs(bodies) do
		local a0, a1 = b[1] + b[2] * k, b[1] + b[3] * k
		if not lo or math.min(a0, a1) < lo then lo = math.min(a0, a1) end
		if not hi or math.max(a0, a1) > hi then hi = math.max(a0, a1) end
	end
	if not lo then return nil end
	return lo - r, hi + r
end

-- the gap -dl .. dr around the split point, grown to hold lo .. hi with margin to each side: nil and 'fits' when it
-- does already, nil and why when the lane would get wider than most; else the new dl, dr. The split point stays, so
-- no standing model changes its side while the first walker is still in the gap.
local function widen(dl, dr, lo, hi, margin, most)
	local nl, nr = math.max(dl, margin - lo), math.max(dr, hi + margin)
	if nl <= dl + 0.05 and nr <= dr + 0.05 then return nil, 'fits' end
	if nl + nr > most then return nil, ('it would need a lane of %.1f m (at most %.1f)'):format(nl + nr, most) end
	return nl, nr
end
-- [merge part: tested on its own by the mock test]

-- [room part: tested on its own by the mock test]
-- how much a standing unit has to close up so that it does not push into the units beside it.
-- own / others: lists of { t, a } (along the walker's way / across it, from the walker's line); need: how far its
-- outermost models would step out without closing up; reach: radius of its models + radius of the others.
-- Each unit may use half the gap to its neighbour, and on every side at most out_max (nil: no limit); guard (guard
-- mode): a narrow flank counts too. Returns G (0 .. -MAX_CLOSE_UP), the two gaps beside it (nil = none), the sides it was worked out for ({ free, edge }:
-- 085i, for the overshoot that is left after closing up) and the gaps in front of / behind it (nil = none, 085i: units that stand across its width).
local function room_of(own, others, need, reach, out_max, guard)
	local lo, hi, tlo, thi = nil, nil, nil, nil
	for _, p in ipairs(own) do
		if not lo or p[2] < lo then lo = p[2] end
		if not hi or p[2] > hi then hi = p[2] end
		if not tlo or p[1] < tlo then tlo = p[1] end
		if not thi or p[1] > thi then thi = p[1] end
	end
	if not lo then return 0, nil, nil, {} end
	local left, right = nil, nil
	for _, p in ipairs(others) do
		if p[1] >= tlo - 3 and p[1] <= thi + 3 then
			if p[2] > hi then
				local gap = p[2] - hi - reach
				if not right or gap < right then right = gap end
			elseif p[2] < lo then
				local gap = lo - p[2] - reach
				if not left or gap < left then left = gap end
			end
		end
	end
	local g, sides = 0, {}
	for _, side in ipairs({ { right, hi }, { left, -lo } }) do
		local gap, edge = side[1], side[2]
		if (gap or out_max) and edge and edge >= (guard and 0.05 or 1) then -- (guard mode: a narrow flank stays inside the outline too)
			local free = gap and math.max(0, gap / 2 - ROOM_MARGIN) or out_max
			if out_max then free = math.min(free, out_max) end
			if free < need then g = math.min(g, (free - need) / edge) end
			sides[#sides + 1] = { free, edge }
		end
	end
	-- 085i: the units in front of / behind it (across its width): the extra ranks of its blocks may use half that gap
	local front, back = nil, nil
	for _, p in ipairs(others) do
		if p[2] >= lo - reach and p[2] <= hi + reach then
			if p[1] > thi + 3 then
				local gap = p[1] - thi - reach
				if not back or gap < back then back = gap end
			elseif p[1] < tlo - 3 then
				local gap = tlo - p[1] - reach
				if not front or gap < front then front = gap end
			end
		end
	end
	return math.max(-MAX_CLOSE_UP, g), left, right, sides, front, back
end
-- [room part: tested on its own by the mock test]

-- 085i: the layout of the blocks of a standing unit that closes up (G < 0) to make room for the lanes. The formula of cave 1 / shifted() squeezes the
-- files of a block together (x (1 + G)); where that leaves two models closer than a model needs (2 r + 0.2) and closer than they stood, the block is laid
-- out anew inside its strip between the lanes: files of at least 2 r + 0.2 apart, filled left to right, front to back, so the block gets EXTRA RANKS
-- (deeper, not wider; nobody crosses a lane, the end blocks never grow beyond their outermost model). The ranks are packed down to 2 r + 0.2 inside the
-- outline first, then grow straight in front of / behind it (the same on both sides). Beyond the outline the unit goes by TUNE.OUT_SHARE of its depth at
-- most per side (less where a unit stands in front of / behind it: lanes.vfront / lanes.vback); a strong recommendation, not a hard limit - what does not fit is
-- logged. The ranks grow ALONG THE LANES (the walker's way); for a walker at an angle the outline is checked in the unit's own axes and logged.
-- lanes.layout[key] = { dx, dz }: the correction to the place cave 1's formula gives (full lanes); place_of adds it (times the step share). Sets lanes.lay_note,
-- lanes.lay_move (the farthest a model of the layout goes from where it stands), lanes.lay_beyond (m beyond the allowed depth) and lanes.lay_oblique (degrees,
-- when the walker's way is more than TUNE.LAY_OBLIQUE off the unit's depth axis). places: { key = { x, y, z } }.
function FIRE.layout(s, lanes, places)
	lanes.layout, lanes.lay_note, lanes.lay_move, lanes.lay_beyond, lanes.lay_oblique = nil, nil, nil, nil, nil
	if lanes.art or (lanes[9] or 0) > -0.005 or not places then return nil end
	local ox, oz, ax, az, P, L, N, bias, G, S0 = lanes[1], lanes[2], lanes[3], lanes[4], lanes[5], lanes[6], lanes[7], lanes[8], lanes[9], lanes[10] or 0
	local bx, bz = az, -ax -- along the lanes (the walker's way)
	local rs = model_radius(s)
	local pitch = 2 * rs + 0.2
	local blocks, total = {}, 0
	for key, p in pairs(places) do
		local dx, dz = p[1] - ox, p[3] - oz
		local a, v = dx * ax + dz * az, dx * bx + dz * bz
		local n = math.max(-N, math.min(N, math.floor(a / P + 0.5)))
		local blk = blocks[n]
		if not blk then blk = { n = n, list = {} } blocks[n] = blk end
		blk.list[#blk.list + 1] = { key = key, a = a, v = v, u = a + (n + bias) * L + G * (a - S0) }
		total = total + 1
	end
	-- the smallest distance between two models of a list (across ukey, along v) closer than `cell` (1e9: none)
	local function nearest(list, ukey, cell)
		local cells, best = {}, 1e9
		for _, m in ipairs(list) do
			local cu, cv = math.floor(m[ukey] / cell), math.floor(m.v / cell)
			for du = -1, 1 do
				local col = cells[cu + du]
				if col then
					for dv = -1, 1 do
						local o = col[cv + dv]
						if o then
							for _, q in ipairs(o) do
								local d = math.sqrt((m[ukey] - q[ukey]) ^ 2 + (m.v - q.v) ^ 2)
								if d < best then best = d end
							end
						end
					end
				end
			end
			cells[cu] = cells[cu] or {}
			cells[cu][cv] = cells[cu][cv] or {}
			cells[cu][cv][#cells[cu][cv] + 1] = m
		end
		return best
	end
	local layout, targets, listed, move, beyond, ranks_added, blocks_laid = {}, {}, 0, 0, 0, 0, 0
	local ordered = {}
	for n in pairs(blocks) do ordered[#ordered + 1] = n end
	table.sort(ordered)
	for _, n in ipairs(ordered) do
		local list = blocks[n].list
		table.sort(list, function(p, q) if p.v ~= q.v then return p.v < q.v end if p.u ~= q.u then return p.u < q.u end return p.key < q.key end)
		local m = #list
		local now, was = nearest(list, 'u', pitch), nearest(list, 'a', pitch)
		if m >= 2 and now < math.min(pitch, was) - 0.1 * pitch then
			local umin, umax, vmin, vmax = 1e9, -1e9, 1e9, -1e9
			for _, q in ipairs(list) do
				umin, umax = math.min(umin, q.u), math.max(umax, q.u)
				vmin, vmax = math.min(vmin, q.v), math.max(vmax, q.v)
			end
			-- the strip between the lanes (the images of the block's edges); the outer side of an end block is its outermost model
			local function image(e) return e + (n + bias) * L + G * (e - S0) end
			-- (an edge that is no lane edge near the block - the outer side of an end block, the far side of a one-lane half - is the outermost model; a real edge may be
			-- used up to half a pitch beyond the outermost model: the files stood half a spacing from it)
			local el, er = image((n - 0.5) * P) + rs + 0.05, image((n + 0.5) * P) - rs - 0.05
			local lo = (n > -N and umin - el <= 2 * pitch) and math.max(el, umin - pitch / 2) or umin
			local hi = (n < N and er - umax <= 2 * pitch) and math.min(er, umax + pitch / 2) or umax
			if hi < lo then lo = (lo + hi) / 2 hi = lo end
			local files = math.max(1, math.floor((hi - lo) / pitch + 1e-6) + 1)
			local rows = math.ceil(m / files)
			-- the ranks of the block now (distinct v) and their spacing
			local ranks0, last = 0, nil
			for _, q in ipairs(list) do
				if not last or q.v - last > 0.25 * pitch then ranks0 = ranks0 + 1 end
				last = q.v
			end
			local depth0, vc = vmax - vmin, (vmin + vmax) / 2
			local sp0 = ranks0 >= 2 and depth0 / (ranks0 - 1) or pitch
			local sp = rows >= 2 and math.min(sp0, math.max(pitch, depth0 / (rows - 1))) or 0
			local depth = (rows - 1) * sp
			local over = math.max(0, (depth - depth0) / 2) -- per side, in front of / behind the block
			local allowed = math.min(lanes.vfront or 1e9, lanes.vback or 1e9)
			if over > allowed + 0.05 then beyond = math.max(beyond, over - allowed) end
			ranks_added = ranks_added + math.max(0, rows - ranks0)
			blocks_laid = blocks_laid + 1
			local mid = (lo + hi) / 2
			local at = 1
			for r = 1, rows do
				local cnt = math.min(files, m - at + 1)
				local row = {}
				for i = 0, cnt - 1 do row[#row + 1] = list[at + i] end
				at = at + cnt
				table.sort(row, function(p, q) return p.u < q.u end)
				local v = rows >= 2 and (vc - depth / 2 + (r - 1) * sp) or vc
				for i, q in ipairs(row) do
					local u = mid - (cnt - 1) * pitch / 2 + (i - 1) * pitch
					local cdx, cdz = (u - q.u) * ax + (v - q.v) * bx, (u - q.u) * az + (v - q.v) * bz
					if cdx * cdx + cdz * cdz > 0.0025 then
						layout[q.key] = { cdx, cdz }
						listed = listed + 1
						-- where it ends up (the place cave 1's formula gives, and the correction), and how far that is from where it stands
						local p = places[q.key]
						local tx, tz = ox + q.u * ax + q.v * bx + cdx, oz + q.u * az + q.v * bz + cdz
						targets[q.key] = { tx, tz }
						move = math.max(move, math.sqrt((tx - p[1]) ^ 2 + (tz - p[3]) ^ 2))
					end
				end
			end
		end
	end
	if listed == 0 then return nil end
	lanes.layout, lanes.lay_move, lanes.lay_beyond = layout, move, beyond > 0.05 and beyond or nil
	local note = ('%d of %d models laid out in %d block(s): %d extra rank(s), the farthest goes %.1f m'):format(listed, total, blocks_laid, ranks_added, move)
	if s.gb then
		-- the outline in the unit's own axes (its bearing): where do the laid-out models end up?
		local fx, fz = math.sin(math.rad(s.gb)), math.cos(math.rad(s.gb))
		local ang = math.deg(math.acos(math.min(1, math.abs(bx * fx + bz * fz))))
		local umin, umax, dmin, dmax = 1e9, -1e9, 1e9, -1e9
		for _, p in pairs(places) do
			local u, d = p[1] * fz - p[3] * fx, p[1] * fx + p[3] * fz
			umin, umax, dmin, dmax = math.min(umin, u), math.max(umax, u), math.min(dmin, d), math.max(dmax, d)
		end
		local depth, width = dmax - dmin, math.max(umax - umin, 2 * (s.half or 0))
		local cu = (umin + umax) / 2
		local out_side, out_depth = 0, 0
		for _, tg in pairs(targets) do
			local u, d = tg[1] * fz - tg[2] * fx, tg[1] * fx + tg[2] * fz
			if math.abs(u - cu) > width / 2 + (lanes.share or TUNE.OUT_SHARE) * width + 0.3 then out_side = out_side + 1 end
			if d < dmin - (lanes.share or TUNE.OUT_SHARE) * depth - 0.3 or d > dmax + (lanes.share or TUNE.OUT_SHARE) * depth + 0.3 then out_depth = out_depth + 1 end
		end
		lanes.lay_oblique = ang > TUNE.LAY_OBLIQUE and ang or nil
		note = note .. ('; in the unit axes (depth %.1f m, width %.1f m, walker %.0f deg off its depth axis): %d beyond its sides, %d beyond its depth'):format(depth, width, ang, out_side, out_depth)
	end
	if lanes.lay_beyond then note = note .. ('; the extra ranks go %.1f m beyond the allowed share of its depth (nothing else fits)'):format(lanes.lay_beyond) end
	lanes.lay_note = note
	return note
end

-- room for the lanes of standing unit s: fills in lanes[9] (G) and lanes[10] (S0); returns a text for the log
local function make_room(s, w, lanes, own_places, no_layout)
	-- is standing unit o being crossed by walker w (not a neighbour of the lanes for it)?
	local function crossed_by(o, w)
		if (o.served and o.served[w]) or w.columns_for == o then return true end
		if o.lane > 0 then
			local ok, inside = pcall(still_inside, o, w)
			return ok and inside
		end
		return false
	end
	lanes.narrow_to = nil -- (a trial plan of the B loop must not leave its narrowing on a plan that is used)
	lanes.layout, lanes.lay_note, lanes.lay_move, lanes.lay_beyond, lanes.over = nil, nil, nil, nil, nil -- (085i: nor its layout of an earlier room)
	lanes[10] = lanes[8] ~= 0 and 50000 or 0
	lanes[9] = 0
	if lanes.art then return 'artillery: nobody steps out of its front' end
	local function project(places, list)
		for _, p in pairs(places) do
			local dx, dz = p[1] - lanes[1], p[3] - lanes[2]
			list[#list + 1] = { dx * w.dx + dz * w.dz, dx * lanes[3] + dz * lanes[4] - lanes[10] }
		end
	end
	local own, others, reach = {}, {}, model_radius(s)
	project(own_places or near_places(s), own)
	local wide, excl = 0, 0
	for _, o in ipairs(state.units) do
		-- (and not a standing unit the same walker passes through: it lies along its way, not beside - run 34: the 2nd unit
		-- of a row took the 1st one, already stepped aside, for a wall and closed up to 50 %)
		-- 085m (log only): the units dropped so (same tests, same order) but within reach are counted -> excl= on OPEN
		local cut = nil
		if o ~= s and o ~= w and not o.gone and not (o.walks and passing(o, s)) then
			cut = ((o.stands and w.walks and w.dx and passing(w, o)) or crossed_by(o, w)) and true or false
		end
		local near = cut ~= nil and o.x and s.x and math.sqrt((o.x - s.x) ^ 2 + (o.z - s.z) ^ 2) < s.half + (o.half or 0) + 25
		if cut and near then excl = excl + 1 end
		if cut == false and near then
			-- one unit that cannot be read must not spoil the whole check (run 18: "not readable" with neighbours)
			local ok, problem = pcall(function()
				project(near_places(o), others)
				wide = math.max(wide, (model_radius(o))) -- (only the first value: run 18, the second is nil for infantry)
			end)
			if not ok and not state.room_problem then
				state.room_problem = true
				log(('  (room check: %s not readable, left out: %s)'):format(o.label, tostring(problem)))
			end
		end
	end
	local need = lanes[8] ~= 0 and math.max(-lanes[8], 1 + lanes[8]) * lanes[6] or lanes[7] * lanes[6] -- (a grown lane: its wider side)
	-- 085i: every standing unit (a big walker's too) goes beyond its outline by TUNE.OUT_SHARE of its width per flank at most (guard mode: GUARD_OUT m if that is less),
	-- the rest comes from closing up (and the extra ranks of FIRE.layout)
	local out_max = TUNE.OUT_SHARE * 2 * (s.half or 0)
	if s.guard_now then out_max = math.min(out_max, TUNE.GUARD_OUT) end
	local g, left, right, sides, vfront, vback = room_of(own, others, need, reach + wide, out_max, s.guard_now)
	-- : TIERED share (not in guard mode): when nothing fits within the share, up to TUNE.OUT_SHARE_MAX per side (logged); beyond that it does not fit
	local share, beyond5 = TUNE.OUT_SHARE, nil
	if not s.guard_now and g <= -MAX_CLOSE_UP + 1e-6 then
		local stick5 = 0
		for _, sd in ipairs(sides) do stick5 = math.max(stick5, need + g * sd[2] - sd[1]) end
		if stick5 > 0.05 then
			local out2 = TUNE.OUT_SHARE_MAX * 2 * (s.half or 0)
			local g2, l2, r2, sides2, vf2, vb2 = room_of(own, others, need, reach + wide, out2, false)
			share, beyond5, out_max = TUNE.OUT_SHARE_MAX, stick5, out2
			g, left, right, sides, vfront, vback = g2, l2, r2, sides2, vf2, vb2
		end
	end
	local lo, hi, tlo, thi = nil, nil, nil, nil
	for _, p in ipairs(own) do
		if not lo or p[2] < lo then lo = p[2] end
		if not hi or p[2] > hi then hi = p[2] end
		if not tlo or p[1] < tlo then tlo = p[1] end
		if not thi or p[1] > thi then thi = p[1] end
	end
	lanes.excl, lanes.across = excl, (hi and lo) and (hi - lo) or nil -- (085m: log only)
	local floor_text = ''
	if s.guard_now and lo then
		-- guard mode: it cannot close up further than its models allow (a rank is spacing apart, a model is 2 r wide); what is
		-- still too much is taken out of the lanes themselves (FIRE.begin_lanes narrows them, or makes ONE lane of them)
		local fok, files, ranks, spacing = pcall(function() return formation(own_places or near_places(s), w.dx, w.dz, s.men) end)
		if fok and files then
			local floor = math.min(0, -(1 - (2 * model_radius(s) + 0.1) / spacing))
			if g < floor then g = floor end
			floor_text = (', its models close up to %.0f %% at most'):format((1 + floor) * 100)
		end
		local narrow, per = nil, need / lanes[6]
		for _, edge in ipairs({ hi, -lo }) do
			if edge >= 1 and need + g * edge > out_max + 0.05 then
				local to = (out_max - g * edge) / per
				narrow = narrow and math.min(narrow, to) or to
			end
		end
		lanes.narrow_to = narrow
	end
	lanes[9] = g
	-- 085i: what still sticks out of the allowed share after closing up (the plans that must not stick out test this: lanes.over); the room for extra ranks in front of / behind
	local over = 0
	for _, sd in ipairs(sides) do over = math.max(over, need + g * sd[2] - sd[1]) end
	lanes.share, lanes.beyond5 = share, beyond5
	local sout = 0 -- (085m: log only, the real step-out per side)
	for _, sd in ipairs(sides) do sout = math.max(sout, need + g * sd[2]) end
	lanes.sout = sout
	lanes.over = g <= -MAX_CLOSE_UP + 1e-6 and over or 0 -- (only a plan that closes up as far as it may and still sticks out does not fit; guard mode narrows its lanes instead)
	local depth = (thi and tlo) and (thi - tlo) or 0
	lanes.vdepth = depth -- (085m: log only)
	local function vroom(gap)
		local share = share * depth
		if s.guard_now then share = math.min(share, TUNE.GUARD_OUT) end
		return math.max(0, math.min(share, gap and (gap / 2 - ROOM_MARGIN) or share))
	end
	lanes.vfront, lanes.vback = vroom(vfront), vroom(vback)
	local lok, lerr = true, nil
	if not no_layout then lok, lerr = pcall(FIRE.layout, s, lanes, own_places or near_places(s)) end -- (a trial plan only needs `over`)
	if not lok then
		lanes.layout, lanes.lay_note, lanes.lay_move = nil, nil, nil
		if not state.layout_problem then state.layout_problem = true log(('  (layout of %s: %s)'):format(s.label, tostring(lerr))) end
	end
	local function gap(x) return x and ('%.1f m'):format(x) or 'free' end
	return ('beside it: %s / %s, %s; %s%s'):format(gap(left), gap(right), g < 0 and ('closes up to %.0f %% of its width'):format((1 + g) * 100) or 'room enough',
		s.guard_now and ('GUARD MODE: the lanes open inside its outline (out of it at most %.1f m per side)'):format(out_max) or ('out of its outline at most %.1f m per side'):format(out_max), floor_text .. (beyond5 and ('; beyond the 5 %% share by %.1f m (nothing else fits; up to %.0f %% per side)'):format(beyond5, TUNE.OUT_SHARE_MAX * 100) or '') .. (lanes.over > 0.05 and ('; still %.1f m too wide'):format(lanes.over) or '') .. (lanes.lay_note and ('; LAYOUT: ' .. lanes.lay_note) or ''))
		.. (' out s%.1f v%.1f'):format(lanes.over, lanes.lay_beyond or 0) .. (excl > 0 and (' excl=%d'):format(excl) or '')
end

