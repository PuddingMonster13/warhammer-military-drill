-- the line of fire ---------------------------------------------------------------------------------------------------
-- A direct-fire gun (cannon, bolt thrower, organ gun, ...: FIRE.guns, from the game's tables) that stands and has a target
-- shoots along the line gun -> target. A friendly unit that stands in that line opens ONE lane along it (the single-lane plan
-- of a walker), all at once, so the shot goes through the gap and the gun does not hold fire. Walkers come first. The Skaven
-- mod (its code cave and table, read only) overrides this for the gun / unit pairs it lets shoot through.
FIRE.lane = 4.0 -- m: width of the lane along the line of fire (tune later)
FIRE.front, FIRE.back = 3, 5 -- m: the line counts from 3 m in front of the gun to 5 m short of the target
FIRE.margin = 5 -- m: a target this much further than the gun's range still counts
FIRE.every = 2 -- looks between two checks (the cost is per gun and per unit near its line)
FIRE.turn = 10 -- degrees: a line that turns this much is planned anew
FIRE.replan_every = 10 -- looks between two plans of the same lane (085d: 5 -> 10, the gap is updated every 2 s)
FIRE.skv_every = 10 -- looks between two reads of the Skaven mod's table (it refreshes its lists every 2 s)
FIRE.asks = 150 -- looks with a loaded gun after which "no unit was ever returned" is said

-- the reading of the Skaven mod's table: its cave must be at its place in the game code and be its own (three parts)
function FIRE.skaven_refresh()
	local f, k = state.fire, FIRE.skv
	f.skv_at, f.skv_table = state.ticks, nil
	if f.skv_site == nil then -- its place in the game code is searched ONCE per battle
		local address, count = mr.find_pattern(k.site)
		if not address or count ~= 1 then
			f.skv_site = false
			log('FIRE: the place of the Skaven mod in the game code was found ' .. tostring(count) .. ' times: its override is not available')
		else
			f.skv_site = mr.add(address, k.site_off)
		end
	end
	if not f.skv_site then return end
	local info = mr.hook_info(f.skv_site)
	if not info or info.kind ~= 'cave' or not info.cave then return end -- nothing there, or something else: not active
	local sub = string.sub_lua or string.sub
	local length = #k.cave_a + 8 + #k.cave_b + 8 + #k.cave_c
	local bytes = mr.read(info.cave, 0, length)
	local b_from = #k.cave_a + 9
	local c_from = b_from + #k.cave_b + 8
	if #bytes ~= length or sub(bytes, 1, #k.cave_a) ~= k.cave_a or sub(bytes, b_from, b_from + #k.cave_b - 1) ~= k.cave_b or sub(bytes, c_from) ~= k.cave_c then return end
	local tbl = mr.read_pointer(info.cave, #k.cave_a)
	if mr.is_null(tbl) then return end
	local t = { enable = mr.read_uint32(tbl, k.off_enable) ~= 0, all = mr.read_uint32(tbl, k.off_all) ~= 0, shooters = {}, blockers = {} }
	for i = 0, k.max_shooters - 1 do
		local p = mr.read_pointer(tbl, k.off_shooters + 8 * i)
		if mr.is_null(p) then break end
		t.shooters[hex(p)] = true
	end
	for i = 0, k.max_blockers - 1 do
		local p = mr.read_pointer(tbl, k.off_blockers + 8 * i)
		if mr.is_null(p) then break end
		t.blockers[hex(p)] = true
	end
	f.skv_table = t
	if not f.skv_seen and t.enable then
		f.skv_seen = true
		log('FIRE: the Skaven mod is active: it decides for the guns and units it lists')
	end
end

-- does the Skaven mod let gun g shoot through unit s (then no lane is opened)?
function FIRE.skaven_covers(g, s)
	local t = state.fire.skv_table
	return t ~= nil and t.enable and t.shooters[g.key] == true and (t.all or t.blockers[s.key] == true)
end

-- the lines of fire: { g, t (entry of the target), gx, gz, dx, dz (unit direction), L } of every direct-fire gun that
-- stands still, is not limbered, has ammunition and a living enemy target within its range
function FIRE.lines()
	local f, lines = state.fire, {}
	for _, g in ipairs(state.units) do
		-- (stands still by the game's own idea: g.stands is false for a wavering or expendable gun under the MCT settings)
		if not g.gone and g.fire_gun and g.x and not g.moving and g.still_since and not g.busy and not yes(g.unit, 'is_limbered_artillery')
			and type(g.ammo) == 'number' and g.ammo > 0 then
			f.asked = f.asked + 1
			local ok, target = pcall(function() return g.unit:current_target() end)
			if ok and target ~= nil and not f.type_said then
				f.type_said = true
				log(('FIRE: current_target() of %s returned a %s (%s)'):format(g.label, type(target), tostring(target)))
			end
			local te = nil
			if ok and (type(target) == 'table' or type(target) == 'userdata') then
				local uok, uid = pcall(function() return target:unique_ui_id() end)
				if uok then
					for _, e in ipairs(state.units) do
						if not e.gone then
							if e.uid == nil then e.uid = e.unit:unique_ui_id() end
							if e.uid == uid then te = e break end
						end
					end
				end
			end
			if te and te ~= g and te.alliance ~= g.alliance and te.men >= 1 and te.x then
				f.got = true
				local rok, range = pcall(function() return g.unit:missile_range() end)
				local dx, dz = te.x - g.x, te.z - g.z
				local length = math.sqrt(dx * dx + dz * dz)
				if rok and type(range) == 'number' and range > 0 and length > FIRE.front + FIRE.back + 2 and length <= range + FIRE.margin then
					local ln = { g = g, t = te, gx = g.x, gz = g.z, dx = dx / length, dz = dz / length, L = length }
					FIRE.machines(ln)
					lines[#lines + 1] = ln
				end
			end
		end
	end
	if not f.got and not f.none_said and f.asked >= FIRE.asks then
		f.none_said = true
		log(('FIRE: current_target() returned no unit in %d looks of loaded guns so far: nothing to clear (so far)'):format(f.asked))
	end
	return lines
end

-- the machines of the battery that have a crew (models whose carrier, a machine of this unit, they work; loose crewmen and
-- machines without crew have no gap): ln.machines = { { off, x, z } } with off = across the line (a = (-dz, dx)) from the gun unit's
-- middle; ln.span = half the battery's width across the line. One gun, or machines not readable: one machine on the line.
function FIRE.machines(ln)
	local g, list, seen = ln.g, {}, {}
	-- (the places of the machines are read at most every FIRE.skv_every looks per gun unit: a standing battery does not move; only the
	-- offsets across the line are worked out on every look)
	if not g.mach_pos or state.ticks - g.mach_at >= FIRE.skv_every then
		local pos = {}
		pcall(function()
			local ml = model_list(g) -- (the model pointers and their carriers from the cache)
			for index = 1, ml and ml.n or 0 do
				if ml.ptr[index] then
					local cr = FIRE.carrier_of(g, ml, index)
					if cr and not seen[cr[2]] then
						seen[cr[2]] = true
						local x, _, z = get_xyz(cr[1])
						if x and z and near_unit(g, x, z) and #pos < 60 then pos[#pos + 1] = { x, z } end
					end
				end
			end
		end)
		g.mach_pos, g.mach_at = pos, state.ticks
	end
	for _, p in ipairs(g.mach_pos) do list[#list + 1] = { off = -(p[1] - ln.gx) * ln.dz + (p[2] - ln.gz) * ln.dx, x = p[1], z = p[2] } end
	if #list == 0 then list = { { off = 0, x = ln.gx, z = ln.gz } } end
	local lo, hi = list[1].off, list[1].off
	for _, m in ipairs(list) do lo, hi = math.min(lo, m.off), math.max(hi, m.off) end
	ln.machines, ln.span = list, (hi - lo) / 2
end

-- is the line `ln` within reach of a model at one of `places` of unit s (4 m lane + the radius of a model; extra: half the
-- battery's width, as the pre-filter for all its machines)?
function FIRE.crosses(s, ln, places, extra)
	local a0, a1 = FIRE.front, ln.L - FIRE.back
	local reach = FIRE.lane / 2 + (model_radius(s)) + (extra or 0)
	for _, p in pairs(places) do
		local rx, rz = p[1] - ln.gx, p[3] - ln.gz
		local a, c = rx * ln.dx + rz * ln.dz, rx * ln.dz - rz * ln.dx
		local clamped = math.max(a0, math.min(a1, a))
		if (a - clamped) ^ 2 + c ^ 2 <= reach * reach then return true end
	end
	return false
end

-- (cheap) can the line pass near the models of s at all?
function FIRE.near(s, ln)
	local rx, rz = s.x - ln.gx, s.z - ln.gz
	local a, c = rx * ln.dx + rz * ln.dz, rx * ln.dz - rz * ln.dx
	local clamped = math.max(FIRE.front, math.min(ln.L - FIRE.back, a))
	local reach = s.half + 25 + ln.span
	return (a - clamped) ^ 2 + c ^ 2 <= reach * reach
end

-- the machines whose line (from 3 m in front of the machine to 5 m short of the target, converging on the target's middle:
-- its offset at distance t along the line is off * (1 - t / L)) comes within a lane and a model's radius of a model of s.
-- Returns the crossings at s (across the line) of those, sorted, and of all machines (projected), and the distance of s along the line.
function FIRE.hit_list(s, ln, places, along)
	local a0, a1 = FIRE.front, ln.L - FIRE.back
	local reach = FIRE.lane / 2 + (model_radius(s))
	local hits, all = {}, {}
	for _, m in ipairs(ln.machines) do
		local c0, c1 = m.off * (1 - a0 / ln.L), m.off * (1 - a1 / ln.L)
		local ex, ec = a1 - a0, c1 - c0
		local len2 = ex * ex + ec * ec
		local cross = m.off * (1 - along / ln.L)
		all[#all + 1] = cross
		for _, p in pairs(places) do
			local rx, rz = p[1] - ln.gx, p[3] - ln.gz
			local a, c = rx * ln.dx + rz * ln.dz, rz * ln.dx - rx * ln.dz -- (c across the line the way m.off is: a = (-dz, dx))
			local t = len2 > 0 and math.max(0, math.min(1, ((a - a0) * ex + (c - c0) * ec) / len2)) or 0
			if (a - (a0 + t * ex)) ^ 2 + (c - (c0 + t * ec)) ^ 2 <= reach * reach then
				hits[#hits + 1] = cross
				break
			end
		end
	end
	table.sort(hits)
	return hits, all
end

-- the lanes for the crossings (across the line, sorted) of the machines that hit s; cx, cz: the point of the line at the
-- middle of s, ax, az: across. One crossing: a lane of FIRE.lane there. Several, evenly spaced (GUN_GAP_SLACK) with room for a
-- block between the gaps: one gap each, as the lanes per file of a walker (period q, blocks q - lane). Else ONE wide lane over
-- them all (not over the whole front of s: then nil and why). Returns lanes and { kind, count, q, mid, wide, why }.
function FIRE.shape(s, hits, places, cx, cz, ax, az)
	local m, L = #hits, FIRE.lane
	local function single(width, mid)
		return FIRE.one_lane(cx + ax * mid, cz + az * mid, ax, az, width) -- (= cx + ax * mid - ax * 50000: the same order of operations)
	end
	if m == 1 then return single(L, hits[1]), { kind = 'one', count = 1, q = 0, mid = hits[1], wide = L } end
	local q = (hits[m] - hits[1]) / (m - 1)
	local even = true
	for i = 2, m do
		if math.abs(hits[i] - hits[i - 1] - q) > GUN_GAP_SLACK * q then even = false end
	end
	local mid = (hits[1] + hits[m]) / 2
	if even and q - L >= math.max(BLOCK_MIN, 2 * (model_radius(s)) + 0.2) then
		local n = math.ceil(m / 2)
		local o = mid
		if m % 2 == 1 then -- one gap more than needed: on the side with fewer models beyond the outermost needed gap
			local below, above = 0, 0
			for _, p in pairs(places) do
				local a = (p[1] - cx) * ax + (p[3] - cz) * az
				if a < mid - (m - 1) / 2 * q - L / 2 then below = below + 1 end
				if a > mid + (m - 1) / 2 * q + L / 2 then above = above + 1 end
			end
			o = below <= above and mid - q / 2 or mid + q / 2
		end
		local lanes = { cx + ax * o, cz + az * o, ax, az, q - L, L, n, 0 }
		lanes.vector, lanes.guns = true, m
		return lanes, { kind = 'gaps', count = m, q = q, mid = mid, wide = L }
	end
	local wide = math.min(LANE_WIDE_MAX, hits[m] - hits[1] + L)
	if wide >= 2 * s.half then return nil, { why = 'it would take the whole front' } end
	return single(wide, mid), { kind = 'wide', count = m, q = q, mid = mid, wide = wide,
		why = even and ('the gaps of %.1f m leave no block of %.1f m between them'):format(q, math.max(BLOCK_MIN, 2 * (model_radius(s)) + 0.2)) or 'the guns stand unevenly' }
end

-- the plan for line `ln` through unit s, whose models stand at `places`: lanes and the information about them, or nil and why.
-- Made once, then once more with the models shifted by it: a machine whose line now hits a shifted block joins.
function FIRE.plan(s, ln, places)
	local ax, az = -ln.dz, ln.dx
	local along = (s.x - ln.gx) * ln.dx + (s.z - ln.gz) * ln.dz
	local cx, cz = ln.gx + ln.dx * along, ln.gz + ln.dz * along
	local hits, all = FIRE.hit_list(s, ln, places, along)
	if #hits == 0 then return nil, nil, 'no machine line hits it' end
	local lanes, info = FIRE.shape(s, hits, places, cx, cz, ax, az)
	if lanes and #ln.machines > #hits then
		local moved = {}
		for key, p in pairs(places) do
			local x, z = shifted(lanes, p[1], p[3])
			moved[key] = { x, p[2], z }
		end
		local more = FIRE.hit_list(s, ln, moved, along)
		if #more > #hits then
			hits = more
			lanes, info = FIRE.shape(s, hits, places, cx, cz, ax, az)
		end
	end
	if not lanes then return nil, nil, info.why end
	info.along, info.all = along, all
	info.point = { cx + ax * info.mid, cz + az * info.mid } -- where the middle of the gaps lies on the line at s
	info.dir = { ln.dx, ln.dz }
	return lanes, info
end

-- the walker-like stand-in make_room works the room beside s out for (the direction of the shot)
function FIRE.walker(ln)
	return { dx = ln.dx, dz = ln.dz, x = ln.gx, z = ln.gz, gone = true, walks = false, label = 'the line of fire' }
end

-- is a walker about to need unit s? Then no lane for the line of fire
function FIRE.walker_needs(s)
	-- (the walker list only when nobody is left out - a late walker may stand by fast_stands and still walk: not in the list)
	for _, w in ipairs((s.late and next(s.late)) and state.units or FIRE.walkers(s.alliance)) do
		-- (a late / quick-gone walker that still walks through s needs its lane as well)
		if FIRE.candidate(s, w) or (s.late and s.late[w] and w.walks and passing(w, s)) then return w end
	end
	return nil
end

-- the text about the lanes for the log
function FIRE.shape_text(info)
	if info.kind == 'gaps' then return ('%d gaps of %.1f m every %.1f m'):format(info.count, FIRE.lane, info.q) end
	if info.kind == 'wide' then return ('one wide lane of %.1f m (%s)'):format(info.wide, info.why) end
	return ('one lane of %.1f m'):format(FIRE.lane)
end

-- the lane for the line of fire: s.fire is set first, so that if anything fails on the way FIRE.fail knows the lane is ours
-- and closes it. Returns false when there is no lane to open (the reason is logged once per gun and unit).
function FIRE.open(s, ln)
	local f = state.fire
	local pok, places = pcall(near_places, s)
	if not pok then return false end
	local lanes, info, why = FIRE.plan(s, ln, places)
	local pair = ln.g.key .. s.key
	if not f.cross_said then f.cross_said = {} end
	if info and not f.cross_said[pair] then -- once per battery and unit: where each machine's line crosses it, if the game aims each gun at the target's middle (projected) or straight on (parallel)
		f.cross_said[pair] = true
		local projected, parallel = {}, {}
		for i, m in ipairs(ln.machines) do
			projected[i] = ('%.1f'):format(m.off * (1 - info.along / ln.L))
			parallel[i] = ('%.1f'):format(m.off)
		end
		log(('FIRE: %d machines of %s through %s, crossing it across the line at %s m projected on the target, %s m parallel to the line'):format(
			#ln.machines, ln.g.label, s.label, table.concat(projected, ' / '), table.concat(parallel, ' / ')))
	end
	if not lanes then
		if not f.said[pair .. 'plan'] then
			f.said[pair .. 'plan'] = true
			log(('FIRE: no lane in %s for the line of %s: %s'):format(s.label, ln.g.label, tostring(why)))
		end
		return false
	end
	s.fire = { g = ln.g, t = ln.t, plan = info, live = state.ticks, plan_at = state.ticks }
	local sent, tpl, room = FIRE.begin_lanes(s, FIRE.walker(ln), lanes, 1, 0)
	state.opened = state.opened + 1
	log(('FIRE OPEN %s clears the line of fire of %s at %s (%.0f m, lane %.1f m, crossing at %.0f m) | %s; %s; %s'):format(
		s.label, ln.g.label, ln.t.label, ln.L, FIRE.lane, info.along, FIRE.shape_text(info), room,
		sent > 0 and ('%d models sent at once'):format(sent) or (type(tpl) == 'table' and 'nobody had to move' or ('NOT sent at once: ' .. tostring(tpl)))))
	return true
end

-- all the fields of the new lanes, as begin_lanes writes them (the room beside s and the rescale for closing up included), and
-- the first step sent at once. gap (085d): only the gap moved - the models that must move for it are sent, nobody else (send_stations
-- with the lanes sent last as prev), and the game is not told to hand out all places (TUNE.FIRE_GAP_DIRTY). Returns the jobs sent and
-- the models looked at (0: all were sent)
function FIRE.rewrite(s, ln, lanes, gap)
	local prev = gap and not s.jobs_dropped and s.lanes or nil
	s.jobs_dropped = nil
	pcall(make_room, s, FIRE.walker(ln), lanes)
	if lanes.vector and (lanes[9] or 0) < 0 then lanes[5] = lanes[5] / (1 + lanes[9]) end
	s.lanes, s.lane = lanes, lanes[6]
	s.steps, s.step, s.step_time, s.shift = 1, 0, 0, farthest_shift(lanes)
	FIRE.write_frame(s, lanes)
	local jobs = next_step(s, true, prev)
	return type(jobs) == 'number' and jobs or 0, s.send_seen or 0
end

-- the text about what a rewrite sent
function FIRE.sent_text(jobs, seen)
	if seen > 0 then return ('%d of %d models moved'):format(jobs, seen) end
	return ('%d models sent'):format(jobs)
end

-- is an enemy unit near standing unit s? Its centre distance less both halves is within `reach` m, or (seconds given) it closes in on s fast
-- enough to reach it in that time at its measured speed (only with SPEED_SAMPLES measurements). Routing enemies do not count. Returns the enemy
function FIRE.enemy_near(s, reach, seconds)
	for _, e in ipairs(state.units) do
		if e ~= s and not e.gone and e.alliance ~= s.alliance and e.x and e.men >= 1 then
			local dx, dz = e.x - s.x, e.z - s.z
			local d = math.sqrt(dx * dx + dz * dz)
			local gap = d - s.half - (e.half or 0)
			local near = gap <= reach
			if not near and seconds and e.moving and (e.samples or 0) >= SPEED_SAMPLES and e.vx and d > 0.1 then
				local closing = -(dx * e.vx + dz * e.vz) / d -- (m/s towards s)
				near = closing > 0.5 and gap <= closing * seconds
			end
			if near and not yes(e.unit, 'is_routing') then return e end
		end
	end
	return nil
end

-- an enemy near s (15 m or 3 s) holds the lane for the line of fire back until every enemy is further than 20 m (s.enemy_hold: no flapping at the edge)
function FIRE.enemy_blocks(s)
	if s.enemy_hold then
		if FIRE.enemy_near(s, TUNE.FIRE_ENEMY_OPEN, nil) then return true end
		s.enemy_hold = nil
		return false
	end
	if FIRE.enemy_near(s, TUNE.FIRE_ENEMY_NEAR, TUNE.FIRE_ENEMY_SECONDS) then
		s.enemy_hold = true
		return true
	end
	return false
end

-- the lane is open: the line (of the gun it was opened for, else of another) still hits s as it stood. The gap follows the line: a plan
-- that moved more than TUNE.FIRE_GAP_DRIFT, whose gaps changed their distance by more than a quarter lane, or whose line turned is written
-- at once (no closing and opening again; only the models that must move are sent), at most every FIRE.replan_every looks. The models are
-- re-formed in full only when the guns aim at ANOTHER UNIT (the plan for it is made, and the lane written, only after the same new target
-- was kept TUNE.FIRE_DEBOUNCE looks - run 52: the cannon switched target 16 x in 2 min); the old plan holds meanwhile. An enemy near closes it.
function FIRE.keep(s, lines)
	local fire = s.fire
	if FIRE.enemy_blocks(s) then
		start_closing(s, 'an enemy is near', true) -- (false: sends are used up this look, the next one tries again)
		return
	end
	local same, other = nil, nil -- the line on the target unit of the plan (this gun first) / the line of the guns' other target
	for _, ln in ipairs(lines) do
		if ln.g.alliance == s.alliance and ln.g ~= s and FIRE.near(s, ln) and FIRE.crosses(s, ln, s.stood or {}, ln.span) and not FIRE.skaven_covers(ln.g, s) then
			if ln.t == fire.t then
				if not same or ln.g == fire.g then same = ln end
			elseif not other or ln.g == fire.g then
				other = ln
			end
		end
	end
	if same then
		fire.pending = nil
		-- the same gun on the same target, planned less than FIRE.replan_every looks ago: only the cheap tests above, the plan stays
		if same.g == fire.g and state.ticks - (fire.plan_at or -1000) < FIRE.replan_every then
			fire.live = state.ticks
			return
		end
		fire.plan_at = state.ticks
		local lanes, info = FIRE.plan(s, same, s.stood or {})
		if not lanes then return end
		fire.live = state.ticks
		local old = fire.plan
		local ax, az = -old.dir[2], old.dir[1]
		local drift = math.abs((info.point[1] - old.point[1]) * ax + (info.point[2] - old.point[2]) * az)
		local turned = math.deg(math.acos(math.min(1, math.abs(info.dir[1] * old.dir[1] + info.dir[2] * old.dir[2]))))
		local form_new = info.count ~= old.count or info.kind ~= old.kind -- (a changed hit count / kind counts only once it stays 2 x replan_every looks: no replan spam when it flickers)
		local shape = false
		if form_new then
			if not fire.form_new or fire.form_new[1] ~= info.count or fire.form_new[2] ~= info.kind then fire.form_new = { info.count, info.kind, state.ticks } end
			shape = state.ticks - fire.form_new[3] >= 2 * FIRE.replan_every
		else
			fire.form_new = nil
			shape = math.abs(info.q - old.q) > FIRE.lane / 4
		end
		local other_gun = same.g ~= fire.g -- (another gun of the same battery on the same target: the line is another one, the gap moves)
		if state.ticks - (fire.replan_at or -1000) >= FIRE.replan_every and (other_gun or drift > TUNE.FIRE_GAP_DRIFT or turned > FIRE.turn or shape) then -- (another gun obeys the rate limit too)
			local jobs, seen = FIRE.rewrite(s, same, lanes, not (form_new and shape))
			log(('FIRE REPLAN %s: gap updated, the line of %s at %s moved %.1f m, turned %.0f deg (crossing at %.0f m): %s | %s'):format(
				s.label, same.g.label, same.t.label, drift, turned, info.along, FIRE.shape_text(info), FIRE.sent_text(jobs, seen)))
			fire.g, fire.plan, fire.replan_at, fire.form_new = same.g, info, state.ticks, nil
		end
	elseif other then
		-- another target unit: the old plan and lane stay until the same new target has been kept for TUNE.FIRE_DEBOUNCE looks
		local pd = fire.pending
		if not pd or pd.t ~= other.t or state.ticks - pd.last > 3 * FIRE.every then
			pd = { t = other.t, g = other.g, since = state.ticks }
			fire.pending = pd
		end
		pd.last = state.ticks
		if state.ticks - pd.since < TUNE.FIRE_DEBOUNCE then
			fire.live = state.ticks
			return
		end
		fire.plan_at = state.ticks
		local lanes, info = FIRE.plan(s, other, s.stood or {})
		if not lanes then return end
		fire.live = state.ticks
		local old = fire.plan
		local drift = math.abs((info.point[1] - old.point[1]) * -old.dir[2] + (info.point[2] - old.point[2]) * old.dir[1])
		local turned = math.deg(math.acos(math.min(1, math.abs(info.dir[1] * old.dir[1] + info.dir[2] * old.dir[2]))))
		local jobs, seen = FIRE.rewrite(s, other, lanes, false)
		log(('FIRE REPLAN %s: new target %s for %s (kept %.1f s, was %s), the line moved %.1f m, turned %.0f deg (crossing at %.0f m): %s, re-formed | %s'):format(
			s.label, other.t.label, other.g.label, (state.ticks - pd.since) * TICK_MS / 1000, fire.t.label, drift, turned, info.along, FIRE.shape_text(info), FIRE.sent_text(jobs, seen)))
		fire.g, fire.t, fire.plan, fire.replan_at, fire.form_new, fire.pending = other.g, other.t, info, state.ticks, nil, nil
	end
end

-- an error in the lane of s for the line of fire: it closes (the walkers' lanes are never touched), and after 3 errors the unit
-- is left out of the line of fire
function FIRE.fail(s, problem)
	s.fire_errors = (s.fire_errors or 0) + 1
	log(('ERROR %s in the line of fire (%d so far): %s; its lane closes%s'):format(s.label, s.fire_errors, tostring(problem), s.fire_errors >= 3 and ', it is left out of the line of fire' or ''))
	if s.lane > 0 or s.fire then
		local cok = pcall(close_lanes, s, 'an error in the line of fire')
		if not cok or s.lane > 0 or s.fire then pcall(force_closed, s) end
	end
	if s.fire_errors >= 3 then s.fire_off = true end
end

-- one standing unit and the lines of fire: the nearest gun unit whose machines hit it makes the lanes (one battery per unit)
function FIRE.unit(s, lines)
	local f = state.fire
	if s.fire then
		if not s.closing then FIRE.keep(s, lines) end
	elseif s.lane == 0 and #lines > 0 and state.ticks - (s.closed_at or -1000) >= HOLD_TICKS and s.men > SINGLE_MAX_MEN then
		local blk = s.fire_block -- (a lane for the line of fire gave way to a walker: none opens before that walker has passed)
		if blk then
			if not blk.w.gone and state.ticks - blk.at <= TUNE.FIRE_BLOCK_TICKS and (FIRE.candidate(s, blk.w) or state.ticks - (blk.seen or blk.at) < HOLD_TICKS) then
				if FIRE.candidate(s, blk.w) then blk.seen = state.ticks end
				return
			end
			if not blk.w.gone and state.ticks - blk.at <= TUNE.FIRE_BLOCK_TICKS then -- : while the walker's models are still inside, none opens right behind it
				local iok, inside = pcall(function() return overlaps(s, blk.w, near_places(s)) end)
				if iok and inside then return end
			end
			s.fire_block = nil
		end
		-- the cheap test first (FIRE.near): only a unit that a line passes near has its models read (run 51: near_places of EVERY standing
		-- unit on every second look, 12 of 25 looks over 4 ms in windows with no sends and no plans)
		local near = {}
		for _, ln in ipairs(lines) do
			if ln.g.alliance == s.alliance and ln.g ~= s and FIRE.near(s, ln) then near[#near + 1] = ln end
		end
		if #near == 0 then return end
		if not TUNE.FIRE_KINDS[s.kind] then -- (085f: only infantry clears a line of fire, every army's; a cavalry unit does not make way for artillery)
			local pair = near[1].g.key .. s.key
			if not f.said[pair .. 'kind'] then
				f.said[pair .. 'kind'] = true
				log(('FIRE: %s is not infantry: no lane for the line of fire of %s'):format(s.label, near[1].g.label))
			end
			return
		end
		local ok, one = pcall(one_body, s) -- (a monster or a chariot has no models to step aside)
		if ok and one then return end
		local pok, places = pcall(near_places, s)
		if not pok then return end
		local cands = {}
		for _, ln in ipairs(near) do
			if FIRE.crosses(s, ln, places, ln.span) then
				cands[#cands + 1] = { ln = ln, d = (s.x - ln.gx) ^ 2 + (s.z - ln.gz) ^ 2 }
			end
		end
		if #cands > 0 and FIRE.enemy_blocks(s) then return end -- (an enemy is near, or was not yet 20 m away)
		table.sort(cands, function(a, b) return a.d < b.d end)
		local opened = false
		for _, c in ipairs(cands) do
			local ln = c.ln
			local pair = ln.g.key .. s.key
			if opened then
				if not f.said[pair .. 'also'] then
					f.said[pair .. 'also'] = true
					log(('FIRE: the line of %s also crosses %s, which has a lane for another battery'):format(ln.g.label, s.label))
				end
			elseif FIRE.skaven_covers(ln.g, s) then
				if not f.said[pair] then
					f.said[pair] = true
					log(('FIRE: the Skaven mod shoots through %s for %s: no lane'):format(s.label, ln.g.label))
				end
			elseif not select(2, pcall(FIRE.walker_needs, s)) then
				opened = FIRE.open(s, ln)
			end
		end
	end
end

-- one look at the lines of fire: the lines every FIRE.every looks, each unit once per FIRE.every looks, spread over them by its place in the
-- list (all units on one look made every second look the long one, run 51)
function FIRE.run()
	if not state.cfg.fire or not state.cfg.enabled then return end
	state.fire = state.fire or { asked = 0, said = {} }
	local f = state.fire
	if state.ticks % FIRE.every == 0 then
		local any = false -- is there a direct-fire gun in the battle at all?
		for _, g in ipairs(state.units) do
			if not g.gone then
				if g.fire_gun == nil then g.fire_gun = FIRE.guns[tostring(g.unit:type())] == true end
				if g.fire_gun then any = true end
			end
		end
		if not any then
			f.lines = nil
			return
		end
		if not f.skv_at or state.ticks - f.skv_at >= FIRE.skv_every then
			local ok, problem = pcall(FIRE.skaven_refresh)
			if not ok then
				f.skv_table = nil
				if not f.skv_failed then f.skv_failed = true; log('FIRE: reading the Skaven mod failed: ' .. tostring(problem)) end
			end
		end
		f.lines = FIRE.lines()
	end
	local lines = f.lines
	if not lines then return end
	for _, s in ipairs(state.units) do
		if not s.gone and (state.ticks + math.floor(s.at / ENTRY)) % FIRE.every == 0 and not s.fire_off and s.stands and not s.character and s.kind ~= 'art' and not s.busy and s.x and s.half then
			local ok, problem = pcall(FIRE.unit, s, lines) -- each unit on its own, as in update()
			if not ok then FIRE.fail(s, problem) end
		end
	end
end

-- (085d) units that have just stopped and that a friendly walker already comes for stand after TUNE.STILL_FAST: a second pass after all looks (it needs
-- the walkers' headings). Never when the unit's position jumped (watch) or its models jumped (jumped_at) within STILL_TICKS (runs 24 / 25 crashed on jobs
-- sent to a unit that had just been teleported), when it holds no valid template (nothing could be sent), or when it is not at its ordered place
-- (TUNE.SETTLED, the same test as look()'s) - those keep the 4 s.
-- 085q A1: and only while the walker's front is still OUTSIDE it: the gap between the nearest model of the stander and the walker's front body (as
-- timing's gap) is positive, or the middle of the stander lies farther ahead than half its front + the walker's front bodies ahead of its middle
-- (passing()'s `along` is middle to middle: run 60 'comes for it, 12.7 m ahead' / '-12.2 m ahead' with the front already overlapping). Else the 4 s.
-- 085q A2: not within TUNE.ORDER_QUIET s after its lanes closed because it was given another order (close_lanes: order_close_at).
function FIRE.front_outside(s, w, along)
	local ok, outside = pcall(function()
		local near = extent_near(s, w.x, w.z, w.dx, w.dz)
		local _, front = extent_near(w, w.x, w.z, w.dx, w.dz)
		if not near or not front then return false end
		return (near - model_radius(s)) - (front + model_radius(w)) > 0 or along > s.half + front
	end)
	return ok and outside
end

function FIRE.fast_stands()
	local need = math.ceil(TUNE.STILL_FAST * 1000 / TICK_MS - 1e-6)
	local quiet = math.ceil(TUNE.ORDER_QUIET * 1000 / TICK_MS - 1e-6)
	local cfg = state.cfg
	for _, e in ipairs(state.units) do
		if not e.gone and not e.stands and e.still_since and e.lane == 0 and not e.busy and e.x and e.gx and e.men >= MIN_MEN and e.alliance
			and state.ticks - e.still_since >= need and state.ticks - e.still_since < STILL_TICKS
			and not (e.watch_until and state.ticks <= e.watch_until)
			and not (e.jumped_at and (e.jumped_at >= e.still_since or state.ticks - e.jumped_at < STILL_TICKS))
			and not (e.character or e.ethereal or not cfg.enabled or (cfg.expendable and e.expendable))
			and not (e.order_close_at and state.ticks - e.order_close_at < quiet)
			and (e.x - e.gx) ^ 2 + (e.z - e.gz) ^ 2 < TUNE.SETTLED * TUNE.SETTLED then
			local tok, tpl = pcall(template, e)
			if tok and tpl and not (cfg.wavering and yes(e.unit, 'is_wavering')) then
				for _, w in ipairs(state.units) do
					local pok, along = pcall(FIRE.candidate, e, w)
					if pok and along and FIRE.front_outside(e, w, along) then
						e.fast_stand, e.stands, e.why_not = true, true, nil -- (why_not: the reason it did not stand yet is no longer true)
						log(('  %s stands after %.1f s (not %.1f): %s comes for it, %.1f m ahead'):format(e.label, (state.ticks - e.still_since) * TICK_MS / 1000, STILL_TICKS * TICK_MS / 1000, w.label, along))
						break
					end
				end
			end
		end
	end
end


-- 085q B4 (log only): WOULD ABORT. A stander with jobs out whose models do not go to the places they were sent to. The baseline is read at the look of the LATEST send
-- (send_stations: s.send_id / s.send_at / s.send_lanes; the places are place_of(that lanes, the base place), not s.stood): how far each model is from its sent place.
-- Two samples, the first TUNE.ABORT_MARGIN s after the step's time (s.step_time), the second TUNE.ABORT_SECOND s later, at any look. When in BOTH more than TUNE.ABORT_N models are
-- farther from their sent place than at the send (by TUNE.ABORT_FAR m), ONE line per send. Plain models only (a rider / crewman is keyed by its carrier in s.base and is
-- not looked at; crewed units are skipped). No abort in 085q.
function FIRE.abort_watch(s)
	local a = s.abort
	if s.crewed or not s.send_lanes or not s.base or not s.send_id then s.abort = nil return end
	if not a or a.id ~= s.send_id then -- the baseline: the jobs are not taken yet when this is the look of the send
		a = { id = s.send_id, at = s.send_at, d0 = {} }
		s.abort = a
		for key, p in pairs(model_places(s)) do
			local b = s.base[key]
			if b then
				local px, pz = place_of(s.send_lanes, b[1], b[3], key, nil)
				a.d0[key] = { px, pz, math.sqrt((p[1] - px) ^ 2 + (p[3] - pz) ^ 2) }
			end
		end
		return
	end
	if a.said or a.s2 then return end
	local age = (state.ticks - a.at) * TICK_MS / 1000
	local which = nil
	if not a.s1 then
		if age >= (s.step_time or 0) + TUNE.ABORT_MARGIN then which = 1 end
	elseif age >= a.s1.age + TUNE.ABORT_SECOND then
		which = 2
	end
	if not which then return end
	local now, far, n, farthest = model_places(s), {}, 0, 0
	for key, d in pairs(a.d0) do
		local p = now[key]
		if p then
			local dn = math.sqrt((p[1] - d[1]) ^ 2 + (p[3] - d[2]) ^ 2)
			if dn > d[3] + TUNE.ABORT_FAR then
				far[key], n = dn, n + 1
				if dn > farthest then farthest = dn end
			end
		end
	end
	local rec = { age = age, far = far, n = n, farthest = farthest }
	if which == 1 then a.s1 = rec return end
	a.s2 = rec
	if a.s1.n > TUNE.ABORT_N and n > TUNE.ABORT_N then
		local away = 0
		for key, dn in pairs(far) do
			if a.s1.far[key] and dn > a.s1.far[key] + 0.3 then away = away + 1 end
		end
		state.abort_lines = (state.abort_lines or 0) + 1
		if state.abort_lines <= TUNE.ABORT_LINES then
			a.said = true
			log(('WOULD ABORT %s: %d models, the farthest %.1f m from its sent place, moving away %d | step %s of %s, wavering %s, sent at once %s'):format(
				s.label, n, farthest, away, tostring(s.step), tostring(s.steps), yes(s.unit, 'is_wavering') and 'yes' or 'no', s.sent_jobs and 'yes' or 'no'))
		end
	end
end

-- 085q B6 / B7 (log only): the order probe for the player's units. K1 ORDER LOST: a unit that had an attack target / a move goal and now stands idle with
-- the target alive (not routing) / the goal far, and no different live target was read (a different one = a newer order). The deciding number is ORDER BACK: the same
-- target / goal again within TUNE.K_BACK s. A player Halt reads the same as a lost order (known limit, in the header line). B7 THIN LINE: the free read of
-- the ordered width fell under a third of the last look's (look() sets e.thin_from); the models are read once then. Every 5th look per unit (TUNE.K_EVERY).
-- army:is_player_controlled() is not verified in the game: pcall, cached per unit, a failure switches the probe off ('K1 OFF'). Nothing is ever re-issued.
FIRE.K = { off = false, said = false, lines = 0, thin_lines = 0 }

function FIRE.K.player(e)
	local K = FIRE.K
	if K.off then return false end
	if e.k_player ~= nil then return e.k_player end
	local ok, v = pcall(function() return e.army:is_player_controlled() end)
	if not ok then
		K.off = true
		log(('K1 OFF: army:is_player_controlled() failed (%s): no ORDER LOST / THIN LINE lines in this battle'):format(tostring(v)))
		return false
	end
	e.k_player = v == true
	if not K.said then
		K.said = true
		log(("K1 ORDER LOST probe on (log only, the player's units, every %dth look): army:is_player_controlled() works (first unit %s: %s). Known limit: a player Halt reads the same as a lost order; the deciding number is ORDER BACK to the same target / goal within %d s"):format(
			TUNE.K_EVERY, e.label, tostring(v), TUNE.K_BACK))
	end
	return e.k_player
end

-- one look of a unit (update(), debug build): the thin line trigger, then every K_EVERY-th look the order watch
function FIRE.K.step(e)
	if FIRE.K.off or e.gone then e.thin_from = nil return end
	if e.thin_from then
		local from = e.thin_from
		e.thin_from = nil
		if FIRE.K.player(e) then FIRE.K.thin(e, from) end
	end
	if (state.ticks + math.floor(e.at / ENTRY)) % TUNE.K_EVERY ~= 0 then return end
	if e.men and e.men >= 1 and FIRE.K.player(e) then FIRE.K.watch(e) end
end

function FIRE.K.thin(e, from)
	local K = FIRE.K
	K.thin_lines = K.thin_lines + 1
	if K.thin_lines > TUNE.THIN_LINES then return end
	local ok, width, depth, n = pcall(function() return diag.shape_of(e, near_places(e)) end)
	local cols = e.columns_for and 'on' or ((e.cols_off_last and state.ticks - e.cols_off_last < 150) and ('went off %.0f s ago (< 30 s)'):format((state.ticks - e.cols_off_last) * TICK_MS / 1000) or 'off')
	log(('THIN LINE %s: ordered width %.1f -> %.1f, models width %s depth %s (%d models) | columns %s | narrowed %s | in a pass %s'):format(
		e.label, from, e.gw, (ok and width) and ('%.1f'):format(width) or '?', (ok and depth) and ('%.1f'):format(depth) or '?', (ok and n) or 0, cols,
		e.narrow and 'yes' or 'no', (e.columns_for or (GHOST.PASS.pairs[e] and next(GHOST.PASS.pairs[e]))) and 'yes' or 'no'))
end

function FIRE.K.watch(e)
	local K = FIRE.K
	local k = e.k
	if not k then k = {} e.k = k end
	local unit = e.unit
	local tok, target = pcall(function() return unit:current_target() end)
	local uid = nil
	if tok and target then
		local uok, id = pcall(function() return target:unique_ui_id() end)
		if uok and id ~= nil then uid = id else target = nil end
	else
		target = nil
	end
	local gx, gz = e.gx, e.gz
	if e.narrow and e.narrow.orig then gx, gz = e.narrow.orig.x, e.narrow.orig.z end -- (the mod's own narrowed order is not the player's: nar.orig)
	if not (gx and gz and e.x) then return end
	local dist = math.sqrt((e.x - gx) ^ 2 + (e.z - gz) ^ 2)
	local stopped = not e.moving
	local lost = k.lost
	if lost then -- after a loss: it acts again (the same target / goal, or another order), or is still idle after TUNE.K_BACK s
		local age = (state.ticks - lost.at) * TICK_MS / 1000
		if e.moving or uid ~= nil then
			local same = (lost.what == 'attack' and uid == lost.uid) or (lost.what == 'move' and uid == nil and math.abs(gx - lost.gx) < 1 and math.abs(gz - lost.gz) < 1)
			log(('ORDER BACK %s after %.1f s: same %s %s'):format(e.label, age, lost.what == 'attack' and 'target' or 'goal', same and 'yes' or 'no (another order)'))
			k.lost = nil
		elseif age >= TUNE.K_BACK then
			log(('ORDER BACK %s: still idle after %d s (the %s is not taken up again)'):format(e.label, TUNE.K_BACK, lost.what == 'attack' and 'target' or 'goal'))
			k.lost = nil
		end
		if k.lost then return end
	end
	local what, short = nil, nil
	if k.att and stopped and e.idle and uid == nil then -- (a different live target read = a newer order: not a loss)
		local aok, alive = pcall(function() return k.att.unit:number_of_men_alive() > 0 and not k.att.unit:is_routing() end)
		if aok and alive then
			what = 'attack'
			local dok, d = pcall(function() local p = k.att.unit:position() return math.sqrt((p:get_x() - e.x) ^ 2 + (p:get_z() - e.z) ^ 2) end)
			short = dok and d or nil
		end
	elseif k.goal and stopped and e.idle and uid == nil and dist > TUNE.K_SHORT and math.abs(gx - k.goal[1]) < 1 and math.abs(gz - k.goal[2]) < 1 then
		what, short = 'move', dist
	end
	if what then
		K.lines = K.lines + 1
		local mok, melee = pcall(function() return unit:is_in_melee() end)
		local r = k.raw or {}
		if K.lines <= TUNE.K_LINES then
			log(('ORDER LOST %s: %s, after %.1f s, %s m short | melee %s | stander with lanes %s | walker in a pass %s | raw before -> after: goal (%.0f, %.0f, w %.0f) -> (%.0f, %.0f, w %.0f), target %s -> %s, idle %s -> %s'):format(
				e.label, what == 'attack' and ('attack ' .. tostring(k.att.uid)) or 'move', (state.ticks - (k.since or state.ticks)) * TICK_MS / 1000, short and ('%.0f'):format(short) or '?',
				(mok and melee == true) and 'yes' or 'no', e.lane > 0 and 'yes' or 'no', (e.columns_for or (GHOST.PASS.pairs[e] and next(GHOST.PASS.pairs[e]))) and 'yes' or 'no',
				r[1] or 0, r[2] or 0, r[3] or 0, e.gx, e.gz, e.gw or 0, tostring(r[4]), tostring(uid), tostring(r[5]), tostring(e.idle)))
		end
		-- (after the cap no LOST line is written: then no ORDER BACK / still-idle line either)
		if K.lines <= TUNE.K_LINES then k.lost = { at = state.ticks, what = what, uid = k.att and k.att.uid, gx = gx, gz = gz } end
		k.att, k.goal = nil, nil
		return
	end
	-- the snapshot of what it is doing now
	local raw = { e.gx, e.gz, e.gw, uid, e.idle }
	if uid ~= nil then
		if not (k.att and k.att.uid == uid) then k.since = state.ticks end
		k.att, k.goal, k.raw = { unit = target, uid = uid }, nil, raw
	elseif e.moving and dist > TUNE.K_SHORT then
		if not (k.goal and math.abs(gx - k.goal[1]) < 1 and math.abs(gz - k.goal[2]) < 1) then k.since = state.ticks end
		k.goal, k.att, k.raw = { gx, gz }, nil, raw
	elseif stopped and e.idle then
		k.att, k.goal = nil, nil
	end
end

-- 085q B5 (log only): the kind of battle. The campaign script of the BattleAI mod leaves 'bai_ctx' = battle_id|battle_type|siege|region|turn|difficulty in the script value
-- registry (core:svr_load_string; that mod reads it in the game: run 60's X lines); nobody else does: 'unknown' then. bm:is_from_campaign() as that mod calls it. Both under pcall.
function FIRE.battle_type()
	local ok, ctx = pcall(function() return core:svr_load_string('bai_ctx') end)
	local fok, from = pcall(function() return bm:is_from_campaign() end)
	if ok and type(ctx) == 'string' and #ctx > 0 then
		log(('BATTLE TYPE %s (battle_id|battle_type|siege|region|turn|difficulty from the BattleAI mod; is_from_campaign %s)'):format(ctx, fok and tostring(from) or 'unknown'))
	else
		log(('BATTLE TYPE unknown (no campaign battle record: the BattleAI mod is not loaded, or no campaign battle; is_from_campaign %s)'):format(fok and tostring(from) or 'unknown'))
	end
end
