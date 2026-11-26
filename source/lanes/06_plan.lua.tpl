-- the lanes of standing artillery: the gaps between its machines (gun_gaps); nil and why when there are none
local function artillery_lanes(s, cx, cz, ax, az, lane, min_lane, bare)
	local guns, seen, gun_r, crew_r = {}, {}, 0, 0.5
	local gun_of, crew = {}, {} -- crewman -> where its machine stands
	local ml = model_list(s) -- (the model pointers, hex keys and carriers from the cache; the radii are read here)
	for index = 1, ml and ml.n or 0 do
		local model = ml.ptr[index]
		if model then
			crew_r = math.max(crew_r, math.min(1.0, plausible_radius(get_float(model, 0xa0)) or 0))
			local cr = FIRE.carrier_of(s, ml, index) -- a crewman's machine (run 11)
			if cr then
				local gun, key = cr[1], cr[2]
				local x, _, z = get_xyz(gun)
				if x and z and near_unit(s, x, z) then
					if not seen[key] then
						seen[key] = true
						guns[#guns + 1] = (x - cx) * ax + (z - cz) * az
						gun_r = math.max(gun_r, plausible_radius(get_float(gun, 0xa0)) or 1.5)
					end
					local mx, _, mz = get_xyz(model)
					gun_of[ml.key[index]] = { x, z }
					if mx and mz then crew[#crew + 1] = { mx, mz, x, z } end
				end
			end
		end
	end
	local origin, q, kl, kh, fit = gun_gaps(guns, lane, gun_r, min_lane, bare)
	if not origin then return nil, q end
	local lanes = { cx + ax * origin, cz + az * origin, ax, az, q - fit, fit, 0, 0, 0, 0 }
	lanes.art, lanes.q, lanes.kl, lanes.kh, lanes.crew_r, lanes.gun_r, lanes.gun_of = true, q, kl, kh, crew_r, gun_r, gun_of
	lanes.machines, lanes.wanted = #guns, lane
	-- the farthest a crewman goes (for the timing of the split)
	local far = 0.5
	for _, c in ipairs(crew) do
		local a, t = (c[1] - c[3]) * ax + (c[2] - c[4]) * az, (c[1] - c[3]) * az - (c[2] - c[4]) * ax
		local na, nt = into_strip(a, t, gun_r, crew_r)
		far = math.max(far, math.sqrt((na - a) ^ 2 + (nt - t) ^ 2))
	end
	lanes.shift = far
	return lanes
end

-- lanes per file for a walker that keeps its formation (085d): across = the sorted across-coordinates of its bodies (from cx, cz along
-- ax, az), files = the file count (an estimate), lane = the lane width. The file spacing comes from the bodies themselves ((amax -
-- amin) / (files - 1): the estimate of formation() drifted 0.3 m per file, 1.5 m over 5 files); every file's bodies must lie within
-- TUNE.VECTOR_CLUSTER of its place, and a standing file must fit between two lanes. Only the lanes that cross the standing unit are
-- planned (files beyond its front pass beside it): N lanes per side. Returns the lanes and a text, or nil and why.
function FIRE.vector_lanes(s, across, cx, cz, ax, az, files, lane, radius, keeps)
	local count = #across
	if files < 2 or count < 2 then return nil, 'fewer than 2 files' end
	local amin, amax = across[1], across[count]
	local spacing = (amax - amin) / (files - 1)
	local rs = model_radius(s)
	-- big walkers (radius >= BIG_RADIUS): the wider lane LANE_EXTRA_BIG, as far as a standing model still fits between two lanes
	if radius and radius >= TUNE.BIG_RADIUS then lane = math.max(lane, math.min(2 * radius + TUNE.LANE_EXTRA_BIG, spacing - 2 * rs - 0.2)) end
	local block = spacing - lane
	if block < 2 * rs + 0.2 - 0.01 then
		return nil, ('block test failed: files %.2f m apart (from its bodies) - lane %.2f m = %.2f m of the standing unit between lanes < %.2f m (a model of it needs)'):format(spacing, lane, block, 2 * rs + 0.2)
	end
	local sum, num = {}, {}
	for _, a in ipairs(across) do
		local i = math.floor((a - amin) / spacing + 0.5)
		sum[i], num[i] = (sum[i] or 0) + a, (num[i] or 0) + 1
	end
	for i = 0, files - 1 do
		if not num[i] then return nil, ('files do not line up: file %d of %d has no body'):format(i + 1, files) end
		local off = sum[i] / num[i] - (amin + i * spacing)
		if not keeps and math.abs(off) > TUNE.VECTOR_CLUSTER then -- (chariots / artillery: uneven machines are normal, no cluster test)
			return nil, ('files do not line up: file %d of %d lies %.2f m from its place (at most %.2f)'):format(i + 1, files, math.abs(off), TUNE.VECTOR_CLUSTER)
		end
	end
	-- the lanes at (k + 0.5) spacing from the origin, k = -N .. N-1: an even number of files is centred, an odd one moves the origin half a file
	local mid = (amin + amax) / 2
	local oa = files % 2 == 1 and mid - spacing / 2 or mid
	local lo, hi = nil, nil
	for _, p in pairs(near_places(s)) do
		local a = (p[1] - cx) * ax + (p[3] - cz) * az
		if not lo or a < lo then lo = a end
		if not hi or a > hi then hi = a end
	end
	local full = math.ceil(files / 2)
	local n, crossing = full, files
	if lo then
		n, crossing = 0, 0
		for i = 0, files - 1 do
			local c = amin + i * spacing
			if c + lane / 2 > lo - rs and c - lane / 2 < hi + rs then
				crossing = crossing + 1
				local k = math.floor((c - oa) / spacing + 1e-6)
				n = math.max(n, k >= 0 and k + 1 or -k)
			end
		end
		n = math.max(1, math.min(n, full))
	end
	local lanes = { cx + ax * oa, cz + az * oa, ax, az, block, lane, n, 0 }
	lanes.vector = true
	return lanes, ('spacing %.2f m from its bodies; %d of %d files cross the standing unit -> %d lanes per side (cap; all files would be %d)'):format(spacing, crossing, files, n, full)
end

-- one wide lane for the whole front of a walker that keeps its formation, centred on its bodies (across: their positions across its way, sorted, from the
-- line through cx, cz; lane: the width of one lane of it). 085h: also for the monstrous infantry / cavalry that is not narrowed (0.8 did this for all of them)
function FIRE.whole_front(s, across, lane, cx, cz, ax, az)
	local amin, amax = across[1], across[#across]
	local mid = (amin + amax) / 2
	local wide = math.min(LANE_WIDE_MAX, amax - amin + lane)
	local mx, mz = cx + ax * mid, cz + az * mid
	local lanes = FIRE.one_lane(mx, mz, ax, az, wide)
	lanes.vector = true
	lanes.whole_front = s.half and wide >= 2 * s.half -- (the whole standing unit has to step aside)
	return lanes, wide
end

-- the lanes standing unit s would open for walker w (nil and why: none)
local function plan_lanes(s, w)
	-- the lanes run along the walker's way: the places move across it
	local ax, az = -w.dz, w.dx
	w.formation = nil -- (the text of an earlier plan must not show up in this one's log)
	-- where the walker's line crosses the standing unit. The line goes through the MIDDLE OF THE WALKER'S MODELS
	-- (measure_walker, this look): run 19 showed unit:position() 2.8-5.8 m to the side of it while marching, so the
	-- walker met one lane with nearly all its models (per lane 0 / 22, 0 / 28, 0 / 29: "always the left lane")
	local bx, bz = w.x, w.z
	if w.cm_tick == state.ticks and w.cx then bx, bz = w.cx, w.cz end
	local al = (s.x - bx) * w.dx + (s.z - bz) * w.dz
	local cx, cz = bx + w.dx * al, bz + w.dz * al
	local radius, carried = model_radius(w)
	-- : a walker that is ordered narrow keeps its ONE lane for the whole pass (its formation is read as the game re-forms it: columns or lanes per file
	-- would come out of that)
	if w.narrow and not w.narrow.restoring and s.kind ~= 'art' then
		local nl = NARROW.plan(s, w, radius, nil, nil, cx, cz, ax, az)
		if nl then
			w.formation = ('walker ordered narrow (%.1f m): ONE lane of %.1f m, no columns'):format(nl.narrow.order_w, nl.narrow.lane)
			return nl, radius, carried
		end
	end
	-- chariots, war machines, monstrous infantry / cavalry and artillery (KIND, from the game's tables) keep their
	-- formation: one lane per file of their walking bodies (the machines, not the crews), or, when the files are too close
	-- for a standing file between them, one wide lane for the whole walker
	local kind = w.kind
	local keeps = kind == 'veh' or kind == 'art'
	local artillery = s.kind == 'art'
	-- ONE walking body however many models ride it (run 28: Ikit Claw and the Doomwheel, 25 models in one wheel, got
	-- two lanes and columns): it passes like a single model
	local single = w.men <= SINGLE_MAX_MEN
	local is_one_body = false
	-- only models that really ride their carrier count as one body (an unreadable model list is not one body); one_body
	-- does not read the bodies of foot units or of riders on their own mounts
	if not single and one_body(w) then single, is_one_body = true, true end
	if artillery and (keeps or kind == 'one' or single) then
		return nil, 'artillery cannot move its machines aside for a walker that keeps its formation (it walks round as in the game)'
	end
	if keeps and not single then
		local ok, bodies = pcall(function()
			local list, seen = {}, {}
			local ml = model_list(w) -- (the model pointers, hex keys and carriers from the cache)
			for index = 1, ml and ml.n or 0 do
				local model = ml.ptr[index]
				if model then
					local cr = FIRE.carrier_of(w, ml, index) -- riders / crews: their mount or machine walks
					local key = ml.key[index]
					if cr then model, key = cr[1], cr[2] end
					if (cr or not w.crewed) and not seen[key] then -- artillery: the machines only, not the crew
						local x, _, z = get_xyz(model)
						if x and z and near_unit(w, x, z) then
							seen[key] = true
							list[#list + 1] = { x - cx, 0, z - cz }
						end
					end
				end
			end
			return list
		end)
		if ok and #bodies >= 2 and #bodies <= 60 then
			local lane = math.max(LANE_MIN, math.min(LANE_MAX, 2 * radius + LANE_EXTRA))
			if w.crewed or w.machine then lane = math.max(lane, 2 * (carried or 1.5) + 2 * CREW_MARGIN) end
			local across = {}
			for _, b in ipairs(bodies) do across[#across + 1] = b[1] * ax + b[3] * az end
			table.sort(across)
			local amin, amax = across[1], across[#across]
			local files, ranks, spacing = nil, nil, nil
			if #bodies >= 4 then
				local fok, f, r, sp = pcall(formation, bodies, w.dx, w.dz, #bodies)
				if fok then files, ranks, spacing = f, r, sp end
			end
			if not files then -- 2-3 bodies (or not readable): files from the gaps across the way
				files = 1
				for k = 2, #across do
					if across[k] - across[k - 1] > math.max(1.0, radius) then files = files + 1 end
				end
				spacing = files > 1 and (amax - amin) / (files - 1) or 0
				ranks = math.ceil(#bodies / files)
			end
			-- lanes per file (085d: the spacing from the bodies, only the files that cross the standing unit, any number of files)
			local vlanes, vtext = FIRE.vector_lanes(s, across, cx, cz, ax, az, files, lane, radius, true)
			if vlanes then
				w.formation = ('%s walker of %d bodies: %d files x %d ranks, %.1f m apart (estimate) -> it keeps its formation, one lane per file; %s; no quick / half close for these lanes'):format(kind, #bodies, files, ranks, spacing, vtext)
				return vlanes, radius, carried
			end
			-- one wide lane for its whole front, centred on its bodies
			local lanes, wide = FIRE.whole_front(s, across, lane, cx, cz, ax, az)
			w.formation = ('%s walker of %d bodies: %d files %.1f m apart, too close for a standing file between them -> it keeps its formation, one lane of %.1f m for its whole front (%s)'):format(kind, #bodies, files, spacing or 0, wide, tostring(vtext))
			return lanes, radius, carried
		end
	end
	if kind == 'one' and not single then
		-- a unit of another mod without a vanilla caste: like a monster, ONE lane centred on its way, and the walker
		-- squeezes into one column (as many files as COLUMN_DEPTH times its ranks need)
		local ok, files, ranks, spacing = pcall(function() return formation(near_places(w), w.dx, w.dz, w.men) end)
		local lane
		if ok and files then
			local per = math.max(LANE_FILES, math.ceil(files / COLUMN_DEPTH))
			lane = (per - 1) * spacing + 2 * radius + LANE_EXTRA
			w.formation = ('walker of another mod, %d files x %d ranks, %.1f m apart -> one column %d files wide'):format(files, ranks, spacing, per)
		else
			lane = COLUMN_SHARE * 2 * w.half
			w.formation = 'walker of another mod, formation not readable -> one column 0.4 of its front'
		end
		lane = math.max(LANE_MIN, math.min(LANE_MAX, lane))
		local q = math.max(lane, 2 * w.half)
		local lanes = FIRE.one_lane(cx, cz, ax, az, lane)
		lanes.one_column, lanes.q, lanes.cox, lanes.coz = true, q, cx - ax * q / 2, cz - az * q / 2
		if ok and files then lanes.wf, lanes.wsp = files, spacing end -- (the walker's files and spacing: the squeeze log, guard mode)
		return lanes, radius, carried
	end
	if single then
		-- one lane, centred on the way: everything left of it steps half a lane to the left, the rest to the right
		local lane = math.max(LANE_MIN, math.min(LANE_MAX, 2 * radius + LANE_EXTRA))
		local lanes = FIRE.one_lane(cx, cz, ax, az, lane)
		if is_one_body then
			w.formation = ('one walking body carries its %d models -> one lane, no columns'):format(w.men)
			lanes.one_body = true
		end
		return lanes, radius, carried
	end
	-- the standing unit splits into blocks across the walker's way (3, or 5 / 7 for a very wide front); the middle
	-- block stays, the others step outwards: a lane opens between every two blocks, and the walker forms one column
	-- per lane (2 columns through 3 blocks). The middle of the walker always meets a block, never a lane.
	local front = 2 * s.half
	local n_front = front > WIDER_FRONT and 3 or (front > WIDE_FRONT and 2 or 1)
	local n, forced = n_front, true
	if state.cfg.lanes == '2' then n = 1 elseif state.cfg.lanes == '4' then n = 2 elseif state.cfg.lanes == '6' then n = 3 else forced = false end -- MCT
	-- the lane is as wide as the files a column needs: its unit's files shared among the lanes, so that no column
	-- gets deeper than COLUMN_DEPTH times the unit's ranks
	local ok, files, ranks, spacing = pcall(function()
		local places, bodies = FIRE.places(w)
		return formation(places, w.dx, w.dz, bodies and #places or w.men) -- (bodies: their count, not the unit's men)
	end)
	local big = radius >= TUNE.BIG_RADIUS -- (big bodies: wider lanes, LANE_EXTRA_BIG; run 52: -0.5 .. -1.4 m clearance for demigryphs)
	local extra = big and TUNE.LANE_EXTRA_BIG or LANE_EXTRA
	local function lane_for(nn)
		local ln, per = nil, nil
		if ok and files then
			per = math.max(LANE_FILES, math.ceil(files / (2 * nn * COLUMN_DEPTH)))
			ln = (per - 1) * spacing + 2 * radius + extra
		else
			ln = math.max(2 * radius * LANE_FILES + extra, COLUMN_SHARE * 2 * w.half / (2 * nn))
		end
		if w.crewed or w.machine then ln = math.max(ln, 2 * (carried or 1.5) + 2 * CREW_MARGIN) end
		return math.max(LANE_MIN, math.min(LANE_MAX, ln)), per
	end
	local lane, per = lane_for(n)
	if ok and files then
		w.formation = ('walker %d files x %d ranks, %.1f m apart -> columns %d files wide'):format(files, ranks, spacing, per)
	else
		w.formation = 'walker formation not readable -> lanes 0.4 of its front'
	end
	if artillery then
		local lanes, why = artillery_lanes(s, cx, cz, ax, az, lane, math.max(LANE_MIN, 2 * radius + LANE_EXTRA), 2 * radius + 0.2)
		if not lanes then return nil, why end
		if ok and files then lanes.wf, lanes.wsp = files, spacing end
		return lanes, radius, carried
	end
	-- equal blocks; but the outermost lanes must still lie inside the walker's front
	local function plan_for(nn, ln)
		local blk = math.max(BLOCK_MIN, math.min(front / (2 * nn + 1), w.half / (nn - 0.5) - ln))
		local pl = { cx, cz, ax, az, blk, ln, nn, 0 }
		if ok and files then pl.wf, pl.wsp = files, spacing end -- (kept on the lanes table: start_columns and guard mode read them)
		return pl
	end
	local plan = plan_for(n, lane)
	if ok and files and files >= 2 then
		-- 085d: can the files of this walker be squeezed into the lanes at all? The squeezed spacing against what a model needs (2 r + 0.2).
		-- Dense walkers (the standing file between two of their lanes would not fit: a cheap test) stay with the columns; the others are
		-- measured (run 52: demigryph files 4.6 m apart squeezed to 0.9 m, a model needs 2.4 m: they piled into the blocks)
		local real = 2 * radius + 0.2
		local pre = spacing - (2 * radius + LANE_EXTRA) >= 2 * model_radius(s) + 0.2 - 0.01
		local c_sp, why_not = nil, nil
		if big or pre then
			local gok, _, _, _, squeeze = pcall(FIRE.col_geometry, s, w, plan, radius, near_places(s))
			c_sp = gok and squeeze and squeeze * spacing or nil
		end
		if c_sp and c_sp < real - 1e-6 then
			if not pre then
				why_not = ('block test failed: files %.2f m apart (estimate) - lane %.2f m = %.2f m of the standing unit between lanes < %.2f m (a model of it needs)'):format(spacing, 2 * radius + LANE_EXTRA, spacing - (2 * radius + LANE_EXTRA), 2 * model_radius(s) + 0.2)
			elseif FIRE.guard_of(s) then
				why_not = 'guard mode: the lanes open inside the outline (no lanes per file)'
			else
				local across = {}
				for _, p in pairs(FIRE.places(w)) do across[#across + 1] = (p[1] - cx) * ax + (p[3] - cz) * az end
				table.sort(across)
				local vl, vtext = FIRE.vector_lanes(s, across, cx, cz, ax, az, files, math.max(LANE_MIN, math.min(LANE_MAX, 2 * radius + LANE_EXTRA)), radius)
				if vl then
					w.formation = ('%s walker of %d bodies: %d files x %d ranks, %.1f m apart (estimate) -> it keeps its formation, one lane per file; vector: squeezed %.2f m < needs %.2f m, block %.2f m >= %.2f m; %s; margin %.2f s; no quick / half close for these lanes'):format(
						kind, #across, files, ranks, spacing, c_sp, real, vl[5], 2 * model_radius(s) + 0.2, vtext, FIRE.open_margin(w))
					return vl, radius, carried
				end
				why_not = vtext
			end
			-- 085e A2: the player's walker is ordered NARROW instead (the game forms the deep column, ONE lane for it); the AI's keeps the columns
			if not forced then
				plan.narrow_tried = true
				local nl, nwhy = NARROW.plan(s, w, radius, files, spacing, cx, cz, ax, az)
				if nl then
					w.formation = ('%s walker %d files x %d ranks, %.1f m apart (estimate), squeezed %.2f m < needs %.2f m (%s) -> NARROWED: ordered %d files wide (%.1f m), the game forms the column; ONE lane of %.1f m, no columns'):format(
						kind, files, ranks, spacing, c_sp, real, why_not, nl.narrow.files, nl.narrow.order_w, nl.narrow.lane)
					return nl, radius, carried
				end
				if nwhy then why_not = why_not .. ' | narrowing: ' .. nwhy end
			end
			-- 085i: no whole-front lane for monstrous infantry / cavalry that is not narrowed (085h item 10): the columns squeeze instead (the standing unit stays in its outline)
			w.formation = w.formation .. ('; columns: %s (squeezed to %.2f m, a model needs %.2f m)'):format(why_not, c_sp, real)
			-- B (085d): more lanes per side when the squeezed files do not fit (only big bodies; infantry tolerates the squeeze; MCT forces its own count)
			if big and not forced and n < 3 then
				local best, clamp_seen = { n = n, c = c_sp, plan = plan, lane = lane, per = per, room = 'untested' }, false
				local cached = s.b_cache
				if cached and cached.w == w and cached.order_at == w.order_at and state.ticks - cached.tick < TUNE.B_CACHE_LOOKS and cached.base == n then
					-- : the n chosen in an earlier look of this order (only the plan itself is made again, no make_room per candidate)
					local ln, pr = lane_for(cached.n)
					best = { n = cached.n, c = cached.c, plan = cached.n == n and plan or plan_for(cached.n, ln), lane = cached.n == n and lane or ln, per = cached.n == n and per or pr, room = cached.room }
					clamp_seen = cached.clamp_seen
				else
					s.guard_now = FIRE.guard_of(s) -- (make_room reads it: the trial plans are made with the guard mode of this look)
					for nn = n + 1, 3 do
						local ln, pr = lane_for(nn)
						local pl = plan_for(nn, ln)
						local rok = pcall(make_room, s, w, pl, nil, true)
						local clamped = not rok or (pl.over or 0) > 0.05 -- (085i: it sticks out of the allowed share even closed up)
						local gok2, _, _, _, squeeze2 = pcall(FIRE.col_geometry, s, w, pl, radius, near_places(s))
						local c2 = gok2 and squeeze2 and squeeze2 * spacing or 0
						if clamped then clamp_seen = true end
						if not clamped and c2 >= TUNE.SQUEEZE_GAIN * best.c and c2 > best.c then best = { n = nn, c = c2, plan = pl, lane = ln, per = pr, room = 'ok' } end
						if c2 >= real then break end
					end
					s.b_cache = { w = w, order_at = w.order_at, tick = state.ticks, base = n, n = best.n, c = best.c, room = best.room, clamp_seen = clamp_seen }
				end
				if best.n ~= n then
					plan, lane, per = best.plan, best.lane, best.per
					if plan ~= nil then pcall(FIRE.layout, s, plan, near_places(s)) end -- (085i: the trial plans had no layout)
					w.formation = ('walker %d files x %d ranks, %.1f m apart -> columns %d files wide; columns: %s'):format(files, ranks, spacing, per, why_not)
					n = best.n
				end
				plan.n_note = ('n lanes per side: front %d, needed %d, room %s (squeezed spacing %.2f m of the %.2f m a model needs)'):format(n_front, n, best.n ~= n_front and best.room or (clamp_seen and 'clamped (no more lanes fit)' or 'ok (more lanes would not help)'), best.c, real)
			end
		end
	end
	if not plan.n_note then
		plan.n_note = ('n lanes per side: front %d, needed %d, room %s'):format(n_front, n, forced and 'forced by MCT' or 'ok')
	end
	-- 085e A2: a stander in guard mode (its lanes open inside its outline, room for one column at most): the player's walker is ordered narrow as well
	if ok and files and files > TUNE.NARROW_FILES and not forced and not plan.narrow_tried and FIRE.guard_of(s) then
		local nl, nwhy = NARROW.plan(s, w, radius, files, spacing, cx, cz, ax, az)
		if not nl and nwhy then -- 085k: the reason is logged (the run 59 path: real infantry reaches the narrowing only here)
			if w.formation then w.formation = w.formation .. ' | narrowing: ' .. nwhy else plan.n_note = (plan.n_note and plan.n_note .. ' | ' or '') .. 'narrowing: ' .. nwhy end
		end
		if nl then
			w.formation = ('walker %d files x %d ranks, %.1f m apart (estimate), %s is in guard mode -> NARROWED: ordered %d files wide (%.1f m), the game forms the column; ONE lane of %.1f m, no columns'):format(
			files, ranks, spacing, s.label, nl.narrow.files, nl.narrow.order_w, nl.narrow.lane)
			return nl, radius, carried
		end
	end
	return plan, radius, carried
end

-- when to split: seconds until the walker's front reaches the standing unit, and how long the split takes
function FIRE.timing_calc(s, w, lanes)
	local near = extent_near(s, w.x, w.z, w.dx, w.dz) -- nearest model of s along the walker's way
	local _, front = extent_near(w, w.x, w.z, w.dx, w.dz) -- the walker's front
	if not near or not front then return nil end
	local rs, rw = model_radius(s), model_radius(w)
	local gap = (near - rs) - (front + rw)
	-- the walker's speed from its own models (run 14: unit:position() moved 5.4 m/s for walking Ironsworn)
	local speed = ((w.csamples or 0) >= SPEED_SAMPLES and w.cmeasured and w.cmeasured > 0.3) and w.cmeasured
		or (((w.samples or 0) >= SPEED_SAMPLES and w.measured and w.measured > 0.3) and math.min(w.measured, w.speed) or w.speed)
	if state.ticks - (w.order_at or -1000) < TUNE.START_TICKS then speed = math.max(speed, w.speed) end
	local shift = farthest_shift(lanes)
	local wait, look = waits(s, WAIT_TICKS) * 0.1, math.max(state.dt, TICK_MS / 1000)
	local lag = look / steadiness(s) -- the delay of every step (the models cannot walk faster; a steady unit loses less time)
	-- the pace follows the walker: a running walker -> the models of s run to their lane places in one step; a walking one
	-- -> they walk, in steps under RUN_BEYOND, at the pace this unit showed at its last split (check_pace) times the
	-- game's walking speed. One look per step at least.
	local slow = FIRE.slow_of(s)
	local w_slow = w.unit:slow_speed()
	local running = yes(w.unit, 'is_moving_fast') or (type(w_slow) == 'number' and w_slow > 0.3 and speed > 1.3 * w_slow)
	local s_speed = slow * (s.pace or 1)
	local steps = math.max(1, math.ceil(shift / STEP_MAX - 1e-9))
	local step_time = (shift / steps) / s_speed + lag
	local t_split = wait + steps * step_time
	-- a running walker, or one that is already close (the standing unit had only just stopped; run 23: lanes opened
	-- 1-17 s after the walker was inside): everything in one step, at a run when it is further than RUN_BEYOND
	if (running or gap / speed < t_split + SPLIT_MARGIN) and steps > 1 then
		local fast = s.unit:fast_speed()
		if shift > RUN_BEYOND and type(fast) == 'number' and fast > 0.3 and fast < 40 then s_speed = fast end
		steps = 1
		step_time = shift / s_speed + lag
		t_split = wait + step_time
	end
	return gap / speed, t_split, gap, speed, s_speed, steps, step_time
end

-- (the same answer within one look for the same lanes / walker measurements: FIRE.quick.soon asks up to 3 times per candidate)
local function timing(s, w, lanes)
	local shift = farthest_shift(lanes)
	s.timing_memo = s.timing_memo or {}
	local m = s.timing_memo[w]
	if m and m.tick == state.ticks and m.lanes == lanes and m.shift == shift and m.pace == s.pace and m.cm == w.cmeasured and m.cs == w.csamples then
		local r = m.r
		return r[1], r[2], r[3], r[4], r[5], r[6], r[7]
	end
	local r = { FIRE.timing_calc(s, w, lanes) }
	s.timing_memo[w] = { tick = state.ticks, lanes = lanes, shift = shift, pace = s.pace, cm = w.cmeasured, cs = w.csamples, r = r }
	return r[1], r[2], r[3], r[4], r[5], r[6], r[7]
end

-- the MCT settings (when MCT is installed); in battle they are there when the fighting starts
-- : every COLLECT_EVERY looks the MCT option 'enabled' is read again; switched off in the battle -> the narrowed walkers get their orders back
function NARROW.mct_check()
	local ok, value = pcall(function()
		return get_mct():get_mod_by_key('military_drill'):get_option_by_key('military_drill_enabled'):get_finalized_setting()
	end)
	if ok and value == false and state.cfg.enabled then
		state.cfg.enabled = false
		log('settings: the mod was switched off in the Mod Configuration Tool during the battle: narrowed walkers get their orders back')
		pcall(NARROW.restore_all, 'the mod was switched off (MCT)')
		pcall(GHOST.refresh)
	end
end

local function read_settings()
	local cfg = state.cfg
	local ok, problem = pcall(function()
		local mct = get_mct and get_mct()
		local m = mct and mct:get_mod_by_key('military_drill')
		if not m then error('MCT not installed or the mod not registered', 0) end
		local function get(key)
			local o = m:get_option_by_key('military_drill_' .. key)
			if o then return o:get_finalized_setting() end
		end
		local v = get('enabled') if type(v) == 'boolean' then cfg.enabled = v end
		v = get('lanes') if v == 'auto' or v == '2' or v == '4' or v == '6' then cfg.lanes = v end
		v = get('expendable') if type(v) == 'boolean' then cfg.expendable = v end
		v = get('wavering') if type(v) == 'boolean' then cfg.wavering = v end
		v = get('fire_lanes') if type(v) == 'boolean' then cfg.fire = v end
		v = get('logging') if RELEASE.LEVELS[v] then cfg.logging = v end
	end)
	-- (release) from now on the MCT option decides; the lines that waited are written or dropped
	RELEASE.decide(RELEASE.LEVELS[cfg.logging] or 0)
	log(('settings%s: enabled %s (for every army), lanes %s, expendable units make way %s, wavering units make way %s, logging %s, clear the line of fire %s'):format(
		ok and ' (MCT)' or (' (defaults: ' .. tostring(problem) .. ')'), tostring(cfg.enabled),
		cfg.lanes, cfg.expendable and 'NO' or 'yes', cfg.wavering and 'NO' or 'yes (at half speed)', tostring(cfg.logging), cfg.fire and 'yes' or 'NO'))
end

-- the walker's speed measured from the middle of its models (once per look, only for walkers near a standing unit)
local function measure_walker(w)
	if w.cm_tick == state.ticks then return end
	local places = near_places(w)
	local n, sx, sz = 0, 0, 0
	for _, p in pairs(places) do n, sx, sz = n + 1, sx + p[1], sz + p[3] end
	if n == 0 then return end
	local cx, cz = sx / n, sz / n
	if w.cm_tick == state.ticks - 1 and w.cx and state.dt > 0 then
		local v = math.sqrt((cx - w.cx) ^ 2 + (cz - w.cz) ^ 2) / state.dt
		if v > 40 then
			w.cmeasured, w.csamples = nil, 0
		else
			w.cmeasured = w.cmeasured and (w.cmeasured * 0.5 + v * 0.5) or v
			w.csamples = (w.csamples or 0) + 1
		end
	elseif w.cm_tick ~= state.ticks - 1 then
		w.cmeasured, w.csamples = nil, 0
	end
	w.cx, w.cz, w.cm_tick = cx, cz, state.ticks
end

