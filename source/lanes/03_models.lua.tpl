-- the living models of a unit: count and list, or nil
local function models_of(entry)
	local count = mr.read_uint32(entry.pointer, 0xa4)
	local models = mr.read_pointer(entry.pointer, 0xa8)
	if count < 1 or count > 2000 or mr.is_null(models) then return nil end
	return count, models
end

local function plausible_radius(r)
	return r and r > 0.2 and r < 20 and r or nil
end

-- radius of the first model of a unit and of what carries it (the mount of a rider, the machine of a crewman: model
-- +0x2e0, run 11); returns the larger one (the lane must fit it) and the carrier's alone (nil if none). 0.6 when
-- unreadable. Read once per look (it is asked for many times per look)
local function model_radius(entry)
	if entry.radius_tick == state.ticks and entry.radius then return entry.radius, entry.radius_carried, entry.radius_unread end
	local ok, radius, carried = pcall(function()
		local count, models = models_of(entry)
		if not count then return nil end
		local model = mr.read_pointer(models, 0)
		local own = plausible_radius(get_float(model, 0xa0))
		local carrier = mr.read_pointer(model, 0x2e0)
		local other = (not mr.is_null(carrier)) and plausible_radius(get_float(carrier, 0xa0)) or nil
		return math.max(own or 0, other or 0), other
	end)
	local unread = not (ok and radius and radius > 0) -- (the 3rd value says the 0.6 is a stand-in, not read)
	if unread then radius, carried = 0.6, nil end
	entry.radius, entry.radius_carried, entry.radius_tick, entry.radius_unread = radius, carried, state.ticks, unread
	return radius, carried, unread
end
FIRE.model_radius = model_radius -- (collect_units, defined before it, reads the radius of a unit of another mod)

-- is a model near the unit's own middle? (run 30: right after the scenario's teleports models were still read at the
-- unit's old place, 40-150 m away: "fronts -32 m" and lanes opened far too late)
local function near_unit(entry, x, z)
	if not entry.x then return true end
	local reach = math.max(entry.half or 0, 10) + 30
	return (x - entry.x) ^ 2 + (z - entry.z) ^ 2 <= reach * reach
end

-- 085e (D1): the model list of a unit with ONE bulk read of its models array (the pointers of all models, 8 bytes each). When the bytes equal the
-- cached ones (plain ==) and the number of men is the same, the cached model pointers and their hex keys are reused (and the carriers bodies_of found:
-- list.cr); only the places (get_xyz) are read again. The cache is read anew every TUNE.MODEL_REFRESH looks. Returns { n, ptr[i], key[i], cr[i] } or nil.
local function model_list(entry)
	if entry.mlist_tick == state.ticks then return entry.mlist end -- (once per look)
	entry.mlist_tick, entry.mlist = state.ticks, nil
	local count, models = models_of(entry)
	if not count then return nil end
	local parts, at, bytes = {}, 0, count * 8
	while at < bytes do
		local n = math.min(4096, bytes - at)
		parts[#parts + 1] = mr.read(models, at, n)
		at = at + n
	end
	local raw = table.concat(parts)
	local c = entry.mcache
	if not (c and c.raw == raw and c.men == entry.men and state.ticks - c.tick < TUNE.MODEL_REFRESH) then
		c = { raw = raw, men = entry.men, tick = state.ticks, n = count, ptr = {}, key = {}, cr = {} }
		for index = 1, count do
			local model = mr.read_pointer(models, (index - 1) * 8)
			if mr.is_null(model) then
				c.ptr[index], c.key[index] = false, false
			else
				c.ptr[index], c.key[index] = model, hex(model)
			end
		end
		entry.mcache = c
		state.mlist_misses = (state.mlist_misses or 0) + 1
	else
		state.mlist_hits = (state.mlist_hits or 0) + 1
	end
	entry.mlist = c
	return c
end

-- the carrier of model `index` of model list ml (a rider's mount, a crewman's machine: a body of this unit at model +0x2e0): { pointer, hex key }
-- or false; read once per cached list (list.cr)
function FIRE.carrier_of(entry, ml, index)
	local cr = ml.cr[index]
	if cr == nil then
		local carrier = mr.read_pointer(ml.ptr[index], 0x2e0)
		if not mr.is_null(carrier) and hex(mr.read_pointer(carrier, 0x2e8)) == entry.key then cr = { carrier, hex(carrier) } else cr = false end
		ml.cr[index] = cr
	end
	return cr
end

-- where the models of a unit stand now: { model = { x, y, z } } (models that cannot be read are left out)
local function model_places(entry)
	if entry.places_tick == state.ticks and entry.places then return entry.places end -- the models do not move within a look
	local places = {}
	local list = model_list(entry)
	if not list then return places end
	local prev = diag.sw('near') -- (test build: serve's time by sub-phase)
	for index = 1, list.n do
		local model = list.ptr[index]
		if model then
			local x, y, z = get_xyz(model)
			if x and y and z then places[list.key[index]] = { x, y, z } end
		end
	end
	diag.sw(prev)
	entry.places, entry.places_tick = places, state.ticks
	return places
end

-- the same without the models far from the unit's middle (near_unit): what every plan, timing and measurement uses (the
-- walker's middle, its speed and its formation were still taken from all its models)
local function near_places(entry)
	if entry.near_tick == state.ticks and entry.near then return entry.near end
	local near = {}
	for key, p in pairs(model_places(entry)) do
		if near_unit(entry, p[1], p[3]) then near[key] = p end
	end
	entry.near, entry.near_tick = near, state.ticks
	return near
end

-- (log) SHAPE CHECK, for the player report "troops line up in long lines and do not recover": 10 s after a standing unit's
-- lanes closed, and 10 s after a walker's columns went off and it stands still, the width and depth of its models are
-- compared with the shape they had before (the places noted at the opening / before the columns); a unit much deeper or
-- narrower is logged (once, and again 10 s later: still / recovered) with what tells bad places from models that lag
function diag.shape_of(entry, places)
	local a = math.rad(entry.gb or 0)
	local fx, fz = math.sin(a), math.cos(a)
	local alo, ahi, dlo, dhi, n = nil, nil, nil, nil, 0
	for _, p in pairs(places) do
		local across, along = p[1] * fz - p[3] * fx, p[1] * fx + p[3] * fz
		alo, ahi = math.min(alo or across, across), math.max(ahi or across, across)
		dlo, dhi = math.min(dlo or along, along), math.max(dhi or along, along)
		n = n + 1
	end
	if n == 0 then return nil end
	return ahi - alo, dhi - dlo, n
end

function diag.shape_arm(entry, kind, other, why, base)
	if (RELEASE.on and RELEASE.level < 2) or entry.shape_due or not base or entry.gone then return end
	local ok, w0, d0, n0 = pcall(diag.shape_of, entry, base)
	if not ok or not n0 or n0 < 6 then return end -- (a few models have no shape to speak of)
	entry.shape_due = { at = state.ticks + TUNE.SHAPE_AFTER, kind = kind, other = other, why = why, base = base, w0 = w0, d0 = d0, tries = 0,
		order_at = entry.order_at, gw = entry.gw or w0,
		seq = mr.read_uint32(state.tbl, entry.at + E_SEQ) }
end

-- (085q B3: for a walker the 'game place' of the text is the place it had before its columns, not the places the game hands out - hence 'pre-column place')
function diag.shape_run(entry)
	local due = entry.shape_due
	if not due or state.ticks < due.at then return end
	if entry.gone or entry.order_at ~= due.order_at then entry.shape_due = nil return end -- (a new order: it is meant to look different)
	if entry.moving or entry.busy or entry.lane > 0 or entry.columns_for or entry.columns_of then -- not at rest now (085q A4: nor in a fight): a little later, not for ever
		due.tries = due.tries + 1
		due.at = state.ticks + 25
		if due.tries > 4 then entry.shape_due = nil end
		return
	end
	local st = state.shape or { checked = 0, flagged = 0, recovered = 0, lines = 0 }
	state.shape = st
	local width, depth, n = diag.shape_of(entry, near_places(entry))
	if not n or n < 6 then entry.shape_due = nil return end
	local ow = math.min(due.gw, due.w0 + 1)
	local ed = math.max(due.d0, 2) * math.max(1, due.w0 / math.max(1, math.min(due.gw, due.w0))) -- (ordered narrower than it stood: deeper)
	local bad = depth > 1.8 * ed or width < 0.6 * ow
	local function text(head)
		local far = 0
		for key, p in pairs(near_places(entry)) do
			local b = due.base[key]
			if b and (p[1] - b[1]) ^ 2 + (p[3] - b[3]) ^ 2 > 4 then far = far + 1 end
		end
		local function field(offset) local ok, v = pcall(mr.read_float, state.tbl, entry.at + offset) return ok and v or 0 end
		return ('%s %s (%s of %s, %s): width %.1f of %.1f m, depth %.1f (expected %.1f), fields L %.1f G %.2f WQ %.1f pending %d jobs %d, places handed out by the game in the %d s: %d, models far from their %s: %d of %d'):format(
			head, entry.label, due.kind, due.other, due.why, width, ow, depth, ed, field(E_L), field(E_G), field(E_WQ), mr.read_uint32(state.tbl, entry.at + E_PENDING),
			mr.read_uint32(state.tbl, entry.at + E_NJOBS), TUNE.SHAPE_AFTER * TICK_MS / 1000, (mr.read_uint32(state.tbl, entry.at + E_SEQ) - due.seq) % 4294967296,
			due.kind == 'walker' and 'pre-column place' or 'game place', far, n)
	end
	local function say(line)
		if st.lines < TUNE.SHAPE_LINES then
			st.lines = st.lines + 1
			log(line)
		end
	end
	if not due.flagged then
		st.checked = st.checked + 1
		if bad then
			st.flagged = st.flagged + 1
			say(text('LONG LINES?'))
			due.flagged, due.at = true, state.ticks + TUNE.SHAPE_AFTER
			return
		end
	elseif bad then
		say(text('LONG LINES? still:'))
	else
		st.recovered = st.recovered + 1
		say(('LONG LINES? recovered: %s (%s of %s): width %.1f, depth %.1f'):format(entry.label, due.kind, due.other, width, depth))
	end
	entry.shape_due = nil
end

-- (085q B3, log only) a walker that stopped in its column shape: E_DIRTY was written once (look()); did the game's places (E_SEQ) advance within 2 s and
-- again at 10 s? No second write yet. 'REFORM <unit>: asked at t, E_SEQ a -> b, places handed out n, idle / held'
function diag.reform_check(entry)
	local r = entry.reform
	if not r or entry.gone then entry.reform = nil return end
	local st = state.reform_lines or 0
	if st > TUNE.REFORM_LINES then entry.reform = nil return end
	local age = state.ticks - r.at
	local after = nil
	if not r.said2 and age >= 10 then r.said2, after = true, 2 elseif not r.said10 and age >= 50 then r.said10, after = true, 10 end
	if not after then return end
	state.reform_lines = st + 1
	if st >= TUNE.REFORM_LINES then
		state.reform_lines = st + 1
		log('REFORM: no more lines this battle')
		entry.reform = nil
		return
	end
	local seq = mr.read_uint32(state.tbl, entry.at + E_SEQ)
	log(('REFORM %s: asked at %.1f s (columns of %s went off), %d s later E_SEQ %d -> %d, places handed out %d | %s%s'):format(
		entry.label, r.t, r.other, after, r.seq, seq, (seq - r.seq) % 4294967296,
		entry.moving and 'moving' or (entry.idle and 'idle' or 'not idle'), entry.held and ', held by the AI (the game says it is not idle)' or ''))
	if after == 10 then entry.reform = nil end
end

function diag.shape_summary()
	local st = state.shape or { checked = 0, flagged = 0, recovered = 0 }
	log(('SHAPE CHECK: %d checked, %d flagged, %d recovered'):format(st.checked, st.flagged, st.recovered))
end

-- the bodies of a unit that really walk: a rider's or crewman's carrier (mount, wheel, machine) instead of the model.
-- Returns { { x, z } } and how many models ride a carrier (once per look)
local function bodies_of(w)
	if w.bodies_tick == state.ticks and w.bodies then return w.bodies, w.riders end
	local list, seen, riders = {}, {}, 0
	local ml = model_list(w) -- (085e D1: the model pointers, hex keys and carriers come from the cache while the models array is unchanged)
	local n = ml and ml.n
	local prev = diag.sw('near')
	if n and n > 0 and w.kind == 'inf' then
		-- a foot unit whose first model has no carrier has none at all: its bodies are its models, already read for model_places (infantry
		-- were read twice every look, run 51's stutter)
		local first = ml.ptr[1]
		if first and ml.first_free == nil then ml.first_free = mr.is_null(mr.read_pointer(first, 0x2e0)) end
		if first and ml.first_free then
			for _, p in pairs(near_places(w)) do list[#list + 1] = { p[1], p[3] } end
			w.bodies, w.riders, w.bodies_tick = list, 0, state.ticks
			diag.sw(prev)
			return list, 0
		end
	end
	for index = 1, (n or 0) do
		local model = ml.ptr[index]
		if model then
			local cr = FIRE.carrier_of(w, ml, index)
			local body, key = model, ml.key[index]
			if cr then body, key, riders = cr[1], cr[2], riders + 1 end
			if not seen[key] then
				seen[key] = true
				local x, _, z = get_xyz(body)
				if x and z and near_unit(w, x, z) then list[#list + 1] = { x, z } end
			end
		end
	end
	w.bodies, w.riders, w.bodies_tick = list, riders, state.ticks
	diag.sw(prev)
	return list, riders
end

-- a unit that is ONE walking body: a single model, or one body its models ride (a Doomwheel, Ikit Claw)
local function one_body(e)
	if e.men <= SINGLE_MAX_MEN then return true end
	if e.kind == 'cav' and e.men > 4 then return false end -- one rider per mount: many bodies
	if e.kind == 'inf' and e.men > 4 then
		-- foot: many bodies, unless its models ride (2 reads: the first model's carrier)
		local ok, carried = pcall(function()
			local count, models = models_of(e)
			if not count then return false end
			return not mr.is_null(mr.read_pointer(mr.read_pointer(models, 0), 0x2e0))
		end)
		if not (ok and carried) then return false end
	end
	local ok, bodies, riders = pcall(bodies_of, e)
	return ok and riders > 0 and #bodies >= 1 and #bodies <= SINGLE_MAX_MEN
end

-- a walker of few big bodies: a chariot, war machine, monster, artillery, a single model, or one body many ride
local function big_walker(w)
	if w.kind == 'veh' or w.kind == 'art' then return true end
	if w.kind == 'mi' or w.kind == 'mc' then -- (a fast monstrous unit of many bodies forms columns like infantry: not merged into a wide lane)
		if w.big_at ~= state.ticks then -- (bodies_of once per look)
			local ok, bodies = pcall(bodies_of, w)
			w.big_at, w.big_few = state.ticks, not (ok and #bodies > 4)
		end
		return w.big_few
	end
	return one_body(w)
end

-- the places of a walker's walking bodies: monstrous infantry / cavalry and cavalry by their BODIES (riders and mounts would
-- count twice and the spacing came out about 1 / sqrt(2) too small), every other unit by its models
function FIRE.places(w)
	if w.kind == 'mi' or w.kind == 'mc' or w.kind == 'cav' then
		if w.fplaces_tick == state.ticks and w.fplaces then return w.fplaces, true end -- (085d: the list is read by several plans / tests of one look)
		local ok, bodies = pcall(bodies_of, w)
		if ok and #bodies >= 1 then
			local list = {}
			for i, b in ipairs(bodies) do list[i] = { b[1], 0, b[2] } end
			w.fplaces, w.fplaces_tick = list, state.ticks
			return list, true -- (true: bodies)
		end
	end
	return near_places(w)
end

-- the seconds before its front reaches the standing unit that the lanes are open for walker w (085d): a big body (radius
-- TUNE.BIG_RADIUS, model or mount) or a fast walker gets TUNE.BIG_MARGIN more (run 52: lane band at contact negative for every
-- big walker, demigryphs 7.5 m/s reached the blocks 1.6 - 4.0 s after the split began)
function FIRE.open_margin(w)
	local ok, r = pcall(model_radius, w)
	if (ok and r >= TUNE.BIG_RADIUS) or (w.speed or 0) > TUNE.BIG_SPEED then return SPLIT_MARGIN + TUNE.BIG_MARGIN end
	return SPLIT_MARGIN
end

-- guard mode (defend behaviour) of standing unit s, read once per look
function FIRE.guard_of(s)
	if s.guard_tick ~= state.ticks then
		local ok, g = pcall(function() return s.unit:is_behaviour_active('defend') end)
		s.guard_seen, s.guard_tick = ok and g == true, state.ticks
	end
	return s.guard_seen
end

-- the frame of the lanes into the table of s (origin, across, period, count, bias, split point S0: what begin_lanes, the half close and
-- the rewrite of the line of fire write)
function FIRE.write_frame(s, lanes)
	put_float(s.at + E_OX, lanes[1])
	put_float(s.at + E_OZ, lanes[2])
	put_float(s.at + E_AX, lanes[3])
	put_float(s.at + E_AZ, lanes[4])
	put_float(s.at + E_P, lanes[5])
	mr.write(state.tbl, s.at + E_N, mr.uint32(lanes[7]))
	put_float(s.at + E_BIAS, lanes[8])
	put_float(s.at + E_S0, lanes[10] or 0)
end

-- ONE lane of `width` centred on the point cx, cz (across: ax, az): origin 50000 m to the minus side, period 100000, bias -0.5
function FIRE.one_lane(cx, cz, ax, az, width)
	return { cx - ax * 50000, cz - az * 50000, ax, az, 100000, width, 1, -0.5 }
end

-- the walking speed of a unit (1.5 when the game gives none that is plausible)
function FIRE.slow_of(entry)
	local slow = entry.unit:slow_speed()
	if type(slow) ~= 'number' or slow < 0.3 or slow > 40 then slow = 1.5 end
	return slow
end

-- the walkers of standing unit s: the one its lanes opened for, those served and those that came near while they were open (with_widened:
-- the ones it widened for too) -> { [w] = true }
function FIRE.group_of(s, with_widened)
	local group = {}
	if s.walker_seen then group[s.walker_seen] = true end
	for w in pairs(s.served or {}) do group[w] = true end
	for w in pairs(s.near_walkers or {}) do group[w] = true end
	if with_widened then
		for w in pairs(s.widened_for or {}) do group[w] = true end
	end
	return group
end

-- the lane state of s back to closed (close_lanes and force_closed; s.fire is left to them)
function FIRE.reset_lanes(s)
	s.lane, s.lanes, s.stood, s.goal, s.closed_at, s.steps, s.step, s.closing = 0, nil, nil, nil, state.ticks, nil, nil, nil
	s.open_xz, s.marched, s.abort = nil, nil, nil -- (085q: A3 the place it opened at, the march-off; B4 the send watch)
	s.in_memo, s.pf_memo, s.narrow_memo = nil, nil, nil --
	s.walker_seen, s.widened_for, s.widen_said, s.served, s.parked, s.crew_moved, s.crew_post = nil, nil, nil, nil, nil, nil, nil
	s.opened_at, s.columns_wait, s.quick_gone, s.lanes_full, s.half_closed, s.half_off, s.cols_next, s.cols_done, s.guard_dropped = nil, nil, nil, nil, nil, nil, nil, nil, nil
end

-- smallest and largest coordinate of a unit's models near its middle along (bx, bz) from (ox, oz); nil when unreadable
local function extent_near(entry, ox, oz, bx, bz)
	local lo, hi = nil, nil
	for _, p in pairs(near_places(entry)) do
		local t = (p[1] - ox) * bx + (p[3] - oz) * bz
		if not lo or t < lo then lo = t end
		if not hi or t > hi then hi = t end
	end
	return lo, hi
end

-- how far the models are from where they stood when the lanes were opened (for the log only)
local function moved_since(entry)
	local ok, text = pcall(function()
		local now = model_places(entry)
		local seen, moved, farthest = 0, 0, 0
		for key, old in pairs(entry.stood or {}) do
			local new = now[key]
			if new then
				local d = math.sqrt((new[1] - old[1]) ^ 2 + (new[3] - old[3]) ^ 2)
				seen = seen + 1
				if d > 1 then moved = moved + 1 end
				if d > farthest then farthest = d end
			end
		end
		return ('%d of %d models stand more than 1 m from where they stood, the farthest %.1f m'):format(moved, seen, farthest)
	end)
	return ok and text or 'models not readable'
end

-- the same shift as cave 1 does: lanes = { ox, oz, ax, az, P, L, N, bias, G, S0 }
local function shifted(lanes, x, z)
	local s = (x - lanes[1]) * lanes[3] + (z - lanes[2]) * lanes[4]
	local n = math.max(-lanes[7], math.min(lanes[7], math.floor(s / lanes[5] + 0.5)))
	local d = (n + lanes[8]) * lanes[6] + (lanes[9] or 0) * (s - (lanes[10] or 0))
	return x + d * lanes[3], z + d * lanes[4]
end

