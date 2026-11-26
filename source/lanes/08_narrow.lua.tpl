-- 085e (A2 / B1): BIG WALKERS THAT REALLY PASS. A walker (of any army: the AI's too) whose files cannot be squeezed into the standing unit's lanes (columns would
-- pile them into the blocks, run 53) or that passes a stander in guard mode is re-ordered NARROW: the same goal, bearing and run state, a width of
-- TUNE.NARROW_FILES files. The game forms the deep column with its own collision-free ranks; the standing unit opens ONE lane for it (no cave 4 columns,
-- WALKERS is never raised for it). The call is create_unitcontroller(unit):goto_location_angle_width(v(x, z), bearing, width, run) (the scenario's
-- own); take_control / release_control are never called. When the walker is through (or the pass ends otherwise) the saved order comes back. A
-- different order (the player's) forgets the narrowing: nothing is restored over it. State: w.narrow = { standers = { [s] = true }, orig = { x, z, w, b },
-- sent_w, read_w, lane, files, run, hold, own = { x, z, w, b } (what the mod wrote, compared at the next look), fresh, ... }.

-- a plain move order only: no attack order, no fight, no enemy near the walker or its goal. Returns nil, or why not
function NARROW.plain(w, gx, gz) -- (gx, gz: another goal point to test than the walker's own: the extended goal of NARROW.plan)
	gx, gz = gx or w.gx, gz or w.gz
	if w.busy then return 'it fights or routs' end
	local ok, target = pcall(function() return w.unit:current_target() end)
	if ok and (type(target) == 'table' or type(target) == 'userdata') then return 'it has an enemy target (an attack order)' end
	if FIRE.enemy_near(w, TUNE.FIRE_ENEMY_NEAR, TUNE.FIRE_ENEMY_SECONDS) then return 'an enemy is near it' end
	for _, e in ipairs(state.units) do
		if not e.gone and e.alliance ~= w.alliance and e.x and e.men >= 1 and (e.x - gx) ^ 2 + (e.z - gz) ^ 2 <= (TUNE.FIRE_ENEMY_NEAR + (e.half or 0)) ^ 2 then return 'an enemy is near its goal' end
	end
	return nil
end

-- the run state, checked live (the 2043 rule of timing(): fast move, or a measured speed over 1.3 x the walking speed - only once it moved), or nil: unknown
function NARROW.live_run(w)
	if yes(w.unit, 'is_moving_fast') then return true end
	if w.moving and (w.samples or 0) >= 1 and w.measured then
		local slow = w.unit:slow_speed()
		if type(slow) == 'number' and slow > 0.3 then return w.measured > 1.3 * slow end
	end
	return nil
end

-- the lanes of standing unit s for the narrowed walker w (called by plan_lanes where the columns would not fit): ONE lane centred on its way, as wide as the
-- column the game forms (front + 2 x LANE_EXTRA_BIG), bounded by the room beside the standing unit (guard mode: GUARD_OUT + closing up). Frozen once the
-- walker is narrowed (formation() would read the walker while it re-forms). Returns the lanes, or nil and why (nil: nothing to say)
function NARROW.plan(s, w, radius, files, spacing, cx, cz, ax, az)
	if not TUNE.NARROW or type(create_unitcontroller) ~= 'function' or type(v) ~= 'function' then return nil, nil end
	local nar = w.narrow
	local function lanes_of(lane, order_w, nf, pass_m, sp)
		local pl = FIRE.one_lane(cx, cz, ax, az, lane)
		pl.narrow = { lane = lane, order_w = order_w, files = nf, pass_m = pass_m, spacing = sp }
		return pl
	end
	if nar and not nar.restoring then return lanes_of(nar.lane, nar.sent_w, nar.files, nar.pass_m, nar.spacing) end
	if w.narrowed_order == w.order_at then return nil, 'this order was narrowed already' end
	if w.nfg and w.nfg[s] and w.nfg[s].limit then return nil, 'too many orders of someone else in this pass: the normal columns until it ends' end
	if w.narrow_cool_until and state.game_seconds < w.narrow_cool_until then return nil, 'its narrowing was forgotten a moment ago (another order): the normal way for now' end
	if w.narrow_failed then return nil, 'the game did not take a narrowed order of it before' end
	if not (files and spacing and files > TUNE.NARROW_FILES) then return nil, 'its files are not known, or it has no more than ' .. TUNE.NARROW_FILES end
	-- a refusal from here on (the tests that read places / make room) is kept on s for TUNE.B_CACHE_LOOKS looks of the same order and narrowing
	-- state of w (NARROW.refuse); dropped when the lanes of s open and at their close (FIRE.reset_lanes)
	-- (kept per walker - two walkers planned for one unit do not overwrite each other - and for the guard state of s: a toggle drops it)
	local memo = s.narrow_memo and s.narrow_memo[w]
	if memo then
		if memo.order_at == w.order_at and memo.narrow == w.narrow and memo.guard == FIRE.guard_of(s) and state.ticks - memo.tick < TUNE.B_CACHE_LOOKS then return nil, memo.why end
		s.narrow_memo[w] = nil
	end
	local why = NARROW.plain(w)
	if why then return NARROW.refuse(s, w, why) end
	local places = FIRE.places(w)
	local nb = 0
	for _ in pairs(places) do nb = nb + 1 end
	if nb < 2 then return NARROW.refuse(s, w, 'its bodies are not readable') end
	-- 085f (F2): the ORIGINAL (wide) order must clear the standing unit (the unit's MIDDLE beyond its back rank + the wide depth / 2); the narrowed column need
	-- not fit before the goal: its order then goes on along the heading (an extended goal) and the width comes back at TUNE.CLOSE_PASSED_FRAC through
	local back = nil
	for _, p in pairs(near_places(s)) do
		local t = (p[1] - w.x) * w.dx + (p[3] - w.z) * w.dz
		if not back or t > back then back = t end
	end
	if not back then return NARROW.refuse(s, w, 'the standing unit is not readable') end
	local goal_t = (w.gx - w.x) * w.dx + (w.gz - w.z) * w.dz
	local wide_depth = (math.ceil(nb / files) - 1) * spacing + 2 * radius
	local wide_m = back + wide_depth / 2 + model_radius(s) + radius + TUNE.NARROW_GOAL
	if goal_t < wide_m then
		return NARROW.refuse(s, w, ('its order ends %.1f m ahead, its own %d files (%.1f m deep) need %.1f m to be through'):format(goal_t, files, wide_depth, wide_m))
	end
	s.guard_now = FIRE.guard_of(s) -- (make_room reads it)
	local nfs = {}
	-- 085j / 085k: a walker of a kind in NARROW_MIN_KINDS (cavalry, infantry) of more than NARROW_MIN_MODELS bodies is never narrowed below NARROW_MIN_FILES files (no 2, 3, 1); LANE_MAX does not apply, the room test decides
	local min_rule = FIRE.min_rule(w, nb)
	if min_rule then
		if files <= TUNE.NARROW_MIN_FILES then return NARROW.refuse(s, w, ('its %d files are not more than the %d files of the minimum files rule'):format(files, TUNE.NARROW_MIN_FILES)) end
		nfs[1] = TUNE.NARROW_MIN_FILES
	else
		for nf = TUNE.NARROW_FILES, TUNE.NARROW_FILES_MAX do
			if nf < files then nfs[#nfs + 1] = nf end
		end
		nfs[#nfs + 1] = 1
	end
	local failed = nil -- (the narrowest file count that did not fit the room: wider ones cannot)
	local first = nil -- (the first column that fits the room; it takes the extended goal when none clears the goal)
	for _, nf in ipairs(nfs) do
		-- 085g: the width SENT is nf x spacing + a pad (the game made one file of (nf - 1) x spacing, run 55)
		local order_w = nf == 1 and math.max(0, 2 * radius) or math.max(nf * spacing + TUNE.NARROW_WIDTH_PAD * spacing, 2 * radius) -- (one file: no pad, it would make two)
		local col_w = order_w + 2 * radius + TUNE.LANE_EXTRA_BIG -- 085h: the lane is planned from the width SENT (the game's read-back is never wider, run 56)
		if (col_w <= LANE_MAX or nf == 1 or min_rule) and not (failed and nf > failed) then
			local lane = math.max(LANE_MIN, min_rule and col_w or math.min(LANE_MAX, col_w)) -- (right for both meanings of the ordered width: between centres, or outer edges)
			local depth = (math.ceil(nb / nf) - 1) * spacing + 2 * radius
			local pass_m = back + depth / 2 + model_radius(s) + radius
			local pl = lanes_of(lane, order_w, nf, pass_m, spacing)
			local rok = pcall(make_room, s, w, pl, nil, true)
			local fits = rok and (pl.over or 0) <= 0.05 and not (pl.narrow_to and pl.narrow_to < lane - 0.05)
			if fits then
				pl[9], pl[10] = 0, 0 -- (the room is worked out fresh at the opening)
				if goal_t >= pass_m + TUNE.NARROW_GOAL then return pl end
				if not first then
					pl.narrow.extra = pass_m + TUNE.NARROW_GOAL - goal_t -- (m the narrowed order goes on beyond the goal)
					first = pl
				end
			else
				failed = failed or nf
			end
		end
	end
	if first then
		local extra = first.narrow.extra
		local why = NARROW.plain(w, w.gx + w.dx * extra, w.gz + w.dz * extra)
		if why then return NARROW.refuse(s, w, why) end
		for _, o in ipairs(state.units) do -- : the extended goal must not lead the column into another friendly unit
			if o ~= s and o ~= w and not o.gone and o.alliance == w.alliance and o.x and o.half then
				local ex, ez = o.x - w.gx, o.z - w.gz
				local u = math.max(0, math.min(extra, ex * w.dx + ez * w.dz))
				if (ex - w.dx * u) ^ 2 + (ez - w.dz * u) ^ 2 < (o.half + (w.half or 0)) ^ 2 then return NARROW.refuse(s, w, 'a friendly unit stands beyond its goal: ' .. o.label) end
			end
		end
		return first
	end
	if min_rule then return NARROW.refuse(s, w, ('a column of %d files (minimum files rule) does not fit the room beside the standing unit'):format(TUNE.NARROW_MIN_FILES)) end
	return NARROW.refuse(s, w, 'not even a column one file wide fits the room beside the standing unit')
end

-- NARROW.plan refuses w for s: the reason is kept (s.narrow_memo[w]) and returned; entries past their looks go here
-- (walkers that are gone do not pile up; the whole table is dropped at the opening and the close as before)
function NARROW.refuse(s, w, why)
	local memo = s.narrow_memo or {}
	for o, m in pairs(memo) do
		if state.ticks - m.tick >= TUNE.B_CACHE_LOOKS then memo[o] = nil end
	end
	memo[w] = { order_at = w.order_at, narrow = w.narrow, guard = FIRE.guard_of(s), tick = state.ticks, why = why }
	s.narrow_memo = memo
	return nil, why
end

-- 085h: a walker the narrow lane of s was opened for that is not narrowed any more (forgotten, the AI's own order, the game did not take it, restored): it drives wide into
-- the ONE narrow lane, which has to grow (widen_plan / try_widen)
function NARROW.stuck(s, w)
	return s.lanes ~= nil and s.lanes.narrow ~= nil and s.lane > 0 and s.walker_seen == w and s.served ~= nil and s.served[w] == true and (w.narrow == nil or w.narrow.restoring == true)
end

-- 085h: is walker w still in, or about to enter, one of the standing units its narrowing was for (those it still waits for and those it left)? From the CURRENT models of
-- the standing unit (not passed_frac / s.stood, run 56: 'through' one second after NARROWED): the rearmost body is not beyond the unit's back rank + radii + margin and
-- its bodies overlap the unit across the way. Returns whether, and the unit
function NARROW.inside(w)
	local nar = w.narrow
	if not nar or w.gone or not w.dx then return false end
	local bodies = bodies_of(w)
	if #bodies == 0 then return false end
	local r, ax, az = model_radius(w), -w.dz, w.dx
	local rear, lo, hi = nil, nil, nil
	for _, b in ipairs(bodies) do
		local t, a = b[1] * w.dx + b[2] * w.dz, b[1] * ax + b[2] * az
		if not rear or t < rear then rear = t end
		if not lo or a < lo then lo = a end
		if not hi or a > hi then hi = a end
	end
	local list = {}
	for s in pairs(nar.standers or {}) do list[#list + 1] = s end
	for s in pairs(nar.left or {}) do list[#list + 1] = s end
	for _, s in ipairs(list) do
		if not s.gone then
			local back, smin, smax = nil, nil, nil
			for _, p in pairs(near_places(s)) do
				local t, a = p[1] * w.dx + p[3] * w.dz, p[1] * ax + p[3] * az
				if not back or t > back then back = t end
				if not smin or a < smin then smin = a end
				if not smax or a > smax then smax = a end
			end
			local reach = model_radius(s)
			if back and rear - r <= back + reach + CLEAR_MARGIN and hi + r > smin - reach and lo - r < smax + reach then return true, s end
		end
	end
	return false
end

function NARROW.uc(w)
	if not w.uc then w.uc = create_unitcontroller(w.unit) end
	return w.uc
end

-- writes an order: the saved x / z / bearing with the width and run state given; what the mod wrote is noted for the next look (look -> NARROW.observe).
-- nowait: the game may show the same width as before (a re-send for more files): no "the game did not take it" check
function NARROW.send(w, nar, x, z, width, b, run, nowait)
	local uc = NARROW.uc(w)
	nar.before_w = w.gw
	nar.prev = { x = w.gx, z = w.gz }
	uc:goto_location_angle_width(v(x, z), b, width, run == true)
	nar.own = { x = x, z = z, w = width, sw = width, sx = x, sz = z, b = b } -- (x, z, w: the last values accepted; sw, sx, sz: what was sent)
	nar.fresh, nar.waited, nar.nowait = true, 0, nowait
	nar.settle_until = state.game_seconds + TUNE.NARROW_SETTLE
end

-- look() asks, for a walker with a narrowing, whether the order it reads now is the one the mod wrote. Returns whether it is the same order as at the
-- last look. 085g: while the game settles (TUNE.NARROW_SETTLE s after each order the mod wrote) its goal may drift within TUNE.NARROW_GOAL_SLACK of what was
-- sent or of the first read-back, and the width may be anything between the sent and the read one; later the goal is held to 0.5 m of the last accepted
-- one. A width between the sent and the read one is the mod's own at any time (a goal of the mod's and a narrow width are never foreign); the last
-- accepted values are followed. Foreign: another goal, another bearing (2 deg) or a width outside that range (the player's / the AI's own, usually the wide one)
function NARROW.observe(w, same)
	local nar = w.narrow
	local own = nar.own
	if not own then return same end
	local settling = state.game_seconds <= (nar.settle_until or -1)
	local tol = ((nar.ext and nar.fresh) or settling) and TUNE.NARROW_GOAL_SLACK or 0.5 -- (the game may move an extended goal a little)
	local function near_at(x, z) return x ~= nil and math.abs(w.gx - x) < tol and math.abs(w.gz - z) < tol end
	local turned = turn(w.gb, own.b)
	local near = (near_at(own.x, own.z) or near_at(own.sx, own.sz) or near_at(nar.rx, nar.rz)) and turned < 2
	if not near and nar.fresh and nar.prev and math.abs(w.gx - nar.prev.x) < 0.5 and math.abs(w.gz - nar.prev.z) < 0.5 and turned < 2 then
		near = true -- (085f: the game has not taken the order yet: it still shows the one before, as for the width below)
	end
	local lo, hi = math.min(own.w, own.sw), math.max(own.w, own.sw)
	if nar.read_w then lo, hi = math.min(lo, nar.read_w), math.max(hi, nar.read_w) end
	local width_ok = w.gw > lo - 0.5 and w.gw < hi + 0.5
	local function lost() -- the order is not the mod's: the values (for the FORGOTTEN line)
		local d = nil
		for _, p in ipairs({ { own.x, own.z }, { own.sx, own.sz }, { nar.rx, nar.rz } }) do
			if p[1] then
				local dd = math.sqrt((w.gx - p[1]) ^ 2 + (w.gz - p[2]) ^ 2)
				if not d or dd < d then d = dd end
			end
		end
		if nar.restoring then
			log(('  NARROW %s: the restored order is not tracked any more (nothing is forgotten, nothing is restored): goal %.1f m (slack %.1f), bearing %.1f deg, width %.1f (saved %.1f)'):format(w.label, d or 0, tol, turned, w.gw, own.sw))
			w.narrow = nil
			return
		end
		NARROW.forget(w, 'it was given another order', ('goal %.1f m (slack %.1f), bearing %.1f deg, width %.1f (own w %.1f, sent %.1f, read %.1f)'):format(d or 0, tol, turned, w.gw, own.w, own.sw, nar.read_w or 0))
	end
	if nar.fresh then
		if not near then
			lost()
			return same
		end
		if not nar.nowait and math.abs(w.gw - nar.before_w) < 0.5 and math.abs(own.w - nar.before_w) > 0.5 then -- the game has not taken it yet
			nar.waited = nar.waited + 1
			if nar.waited >= TUNE.NARROW_WAIT then
				NARROW.stats.gave_up = NARROW.stats.gave_up + 1
				if not nar.restoring then
					log(('NARROW GIVEN UP %s: the game did not take the order in %d looks'):format(w.label, nar.waited))
					w.narrow_failed = true -- (not again for this walker: a late order would be taken for its own)
					NARROW.restore(w, 'the game did not take the narrowed width')
					return true
				end
				w.narrow = nil
				return same
			end
			return true
		end
		nar.fresh, nar.nowait, own.w = false, nil, w.gw
		nar.rx, nar.rz = w.gx, w.gz -- (the first read-back goal: within the settling window it counts as the mod's too)
		if nar.ext then own.x, own.z = w.gx, w.gz end
		if nar.restoring then
			w.narrow = nil -- the saved order is back: nothing more to watch
		else
			nar.read_w, nar.read_new = w.gw, true
		end
		return true
	end
	if near and width_ok then
		own.x, own.z, own.w = w.gx, w.gz, w.gw -- (the drift is followed)
		return true
	end
	lost()
	return same
end

-- the walker has another order than the mod's: the narrowing is forgotten, nothing is restored
function NARROW.forget(w, why, detail)
	NARROW.stats.forgotten = NARROW.stats.forgotten + 1
	w.narrow_cool_until = state.game_seconds + TUNE.NARROW_COOLDOWN -- (the AI re-orders every few seconds: no narrowing again at once, no loop)
	log(('NARROW FORGOTTEN %s (%s): %s | the new order stays, nothing is restored; it is planned the normal way (columns) for %.0f s'):format(w.label, why, detail or '-', TUNE.NARROW_COOLDOWN))
	-- the forgets of this pass, per standing unit (w.nfg[s] = { n, limit, gone }): at TUNE.NARROW_FORGETS_MAX no narrowing for that unit until the pass ends (NARROW.sweep)
	w.nfg = w.nfg or {}
	for s in pairs(w.narrow.standers or {}) do
		local c = w.nfg[s] or { n = 0, gone = 0 }
		w.nfg[s] = c
		c.n = c.n + 1
		if c.n >= TUNE.NARROW_FORGETS_MAX and not c.limit then
			c.limit = true
			log(('NARROW LIMIT %s for %s: %d orders of someone else - normal columns until this pass ends'):format(w.label, s.label, c.n))
		end
	end
	w.narrow = nil
end

-- the saved order comes back (width, goal, bearing, and the run state seen last)
function NARROW.restore(w, why)
	local nar = w.narrow
	if not nar or nar.restoring then return end
	local o = nar.orig
	local ok, problem = pcall(NARROW.send, w, nar, o.x, o.z, o.w, o.b, nar.run)
	if not ok then
		log(('NARROW RESTORE FAILED %s: %s'):format(w.label, tostring(problem)))
		w.narrow = nil
		return
	end
	NARROW.stats.restored = NARROW.stats.restored + 1
	log(('RESTORED %s (width %.1f m, %s): %s'):format(w.label, o.w, nar.run and 'running' or 'walking', why))
	w.narrow = { restoring = true, own = nar.own, fresh = true, waited = 0, before_w = nar.before_w, prev = nar.prev, settle_until = nar.settle_until, standers = {} }
end

-- the forget counters of a walker end with the pass through their standing unit (not waiting for it any more for TUNE.NARROW_GONE looks, or through it)
function NARROW.sweep(w)
	for s, c in pairs(w.nfg) do
		local st = NARROW.pair(s, w)
		if st == 'through' then
			w.nfg[s] = nil
		elseif st == 'wait' then
			c.gone = 0
		else
			c.gone = c.gone + 1
			if c.gone >= TUNE.NARROW_GONE then w.nfg[s] = nil end
		end
	end
	if next(w.nfg) == nil then w.nfg = nil end
end

function NARROW.restore_all(why)
	for _, w in ipairs(state.units) do w.nfg = nil end
	for _, w in ipairs(state.units) do
		if w.narrow and not w.narrow.restoring then pcall(NARROW.restore, w, why) end
	end
end

-- an error in the narrowing of a walker: logged, its order comes back
function NARROW.fail(w, problem)
	log(('NARROW ERROR %s: %s; its order comes back'):format(w.label, tostring(problem)))
	w.narrow_failed = true -- (not again for this walker: no error loop)
	if w.narrow and not w.narrow.restoring then pcall(NARROW.restore, w, 'an error in the script') else w.narrow = nil end
end

-- the lane grows to hold the column the game really formed (read back): the standing unit's lanes widen from where they are; false (and the walker
-- gets its order back) when the room beside the standing unit does not allow it
function NARROW.widen(s, w, need)
	local lanes = s.lanes
	local cur = step_lanes(s, s.step or s.steps or 1)
	local new = {}
	for i, val in pairs(lanes) do new[i] = val end
	new[6], new[8] = need, -0.5
	new.narrow = { lane = need, order_w = lanes.narrow.order_w, files = lanes.narrow.files, pass_m = lanes.narrow.pass_m, spacing = lanes.narrow.spacing }
	new.from = { -cur[8] * cur[6], (1 + cur[8]) * cur[6], cur[9] or 0 }
	new.shift = math.max(0.5, need / 2 - new.from[1], need / 2 - new.from[2])
	s.guard_now = FIRE.guard_of(s) and not s.guard_dropped -- (085f: the guard limit dropped at the opening stays dropped)
	local rok = pcall(make_room, s, w, new, s.stood)
	if not rok then new[9], new[10] = 0, 50000 end
	if (new.over or 0) > 0.05 or (new.narrow_to and new.narrow_to < need - 0.05) then
		return false, ('a lane of %.1f m does not fit beside %s'):format(need, s.label)
	end
	local _, _, _, _, _, steps, step_time = timing(s, w, new)
	s.lanes, s.lane = new, need
	s.steps, s.step, s.step_time, s.shift = steps or 1, 0, step_time or 0, new.shift
	log(('NARROW WIDER %s: the lane grows to %.1f m for %s (the game formed the column %.1f m wide)'):format(s.label, need, w.label, need - 2 * model_radius(w) - TUNE.LANE_EXTRA_BIG))
	next_step(s)
	return true
end

-- would a lane of `need` m for walker w fit beside standing unit s that has not opened yet (the room beside it, guard mode included)?
function NARROW.fits(s, w, need)
	local ax, az = -w.dz, w.dx
	local bx, bz = w.x, w.z
	if w.cm_tick == state.ticks and w.cx then bx, bz = w.cx, w.cz end
	local al = (s.x - bx) * w.dx + (s.z - bz) * w.dz
	local cx, cz = bx + w.dx * al, bz + w.dz * al
	local pl = FIRE.one_lane(cx, cz, ax, az, need)
	s.guard_now = FIRE.guard_of(s) and not s.guard_dropped
	local rok = pcall(make_room, s, w, pl, nil, true)
	if not rok or (pl.over or 0) > 0.05 or (pl.narrow_to and pl.narrow_to < need - 0.05) then
		return false, ('a lane of %.1f m does not fit beside %s'):format(need, s.label)
	end
	return true
end

-- the game made the column wider than ordered (clamped): the lane follows it, as far as it fits: the widest of `need` and half way to it (<= 2 make_room per standing
-- unit, LANE_MAX at most). 085h: never gives up - what does not fit stays narrow ('NARROW TOO WIDE?'); a wide order into a one-lane gap would be the worst of all
function NARROW.fit(w, nar, need)
	local old, best, why_last, want = nar.lane, nar.lane, nil, need
	need = math.min(need, nar.lane > LANE_MAX and LANE_WIDE_MAX or LANE_MAX) -- (085j: a 4-file cavalry lane is wider than LANE_MAX and may grow up to LANE_WIDE_MAX)
	for s in pairs(nar.standers) do
		local tries = {}
		if need > old + 0.05 then tries[#tries + 1] = need end
		if need - old > 0.1 then tries[#tries + 1] = (old + need) / 2 end
		for _, try in ipairs(tries) do
			local ok, fits, why = nil, nil, nil
			if s.lane > 0 and s.lanes and s.lanes.narrow and not s.closing and s.served and s.served[w] then
				ok, fits, why = pcall(NARROW.widen, s, w, try)
			elseif s.lane == 0 and not s.gone then
				ok, fits, why = pcall(NARROW.fits, s, w, try)
			end
			if ok == nil then break end
			if ok and fits then
				best = math.max(best, try)
				why_last = nil
				break
			end
			why_last = ok and tostring(why) or tostring(fits)
		end
	end
	nar.lane = best
	if best < need - 0.05 then
		log(('NARROW TOO WIDE? %s: needs %.1f m, lane %.1f m - kept narrow%s'):format(w.label, want, best, why_last and (' (' .. why_last .. ')') or ''))
	end
	return true
end

-- the narrowing starts at the FIRST look that plans the pair (the walker re-forms while it approaches): s is the standing unit, lanes the narrow plan
-- (primary of open_for), t_contact / t_split its timing (seconds). B1: a running walker whose contact comes before the split is done (plus the opening
-- margin) is ordered to WALK; the hold ends when the split time is over, at the latest after TUNE.HOLD_MAX seconds of extra time compared with running
-- (or at once when the walker is seen running: the player / the game switched it), and the order is given again running
function NARROW.begin(s, w, lanes, t_contact, t_split)
	local nar = w.narrow
	if nar then
		if not nar.restoring and not nar.standers[s] then
			nar.standers[s] = true
			log(('  NARROW %s: the narrowed column goes through %s too'):format(w.label, s.label))
		end
		return
	end
	-- : a new order is not yet known to be a run or a walk (the measured speed lags, is_moving_fast follows the order): for START_TICKS after it the
	-- walker is narrowed only when it is seen RUNNING; later the 2043 rule decides (it walks if it does not run)
	if state.ticks - (w.order_at or -1000) < TUNE.START_TICKS and NARROW.live_run(w) ~= true then return false end
	local info = lanes.narrow
	local o = { x = w.gx, z = w.gz, w = w.gw, b = w.gb }
	local run = NARROW.live_run(w) == true
	nar = { standers = { [s] = true }, gone = {}, orig = o, run = run, sent_w = info.order_w, lane = info.lane, files = info.files, pass_m = info.pass_m, spacing = info.spacing, idle = 0 }
	-- 085f: the narrowed order may go on beyond the goal (info.extra m along the heading, F2); the restore gives the original goal back
	nar.ext = info.extra ~= nil
	nar.sx, nar.sz = o.x + (w.dx or 0) * (info.extra or 0), o.z + (w.dz or 0) * (info.extra or 0)
	local speed = math.max(w.speed or 0, 1.5)
	nar.expires = state.game_seconds + math.max(TUNE.NARROW_MIN_S, TUNE.NARROW_MAX * (info.pass_m or 0) / speed)
	local hold = false
	if run and t_contact and t_split and t_split > 0.3 and t_contact < t_split + FIRE.open_margin(w) then
		local slow, fast = w.unit:slow_speed(), w.unit:fast_speed()
		local cap = TUNE.HOLD_MAX * 3
		if type(slow) == 'number' and type(fast) == 'number' and slow > 0.3 and fast > slow then cap = TUNE.HOLD_MAX / (1 - slow / fast) end
		nar.hold, nar.hold_until = true, state.game_seconds + math.min(t_split, cap)
		hold = true
	end
	w.narrow, w.narrowed_order = nar, w.order_at
	local ok, problem = pcall(NARROW.send, w, nar, nar.sx, nar.sz, nar.sent_w, o.b, run and not hold)
	if not ok then
		w.narrow = nil
		error(problem, 0)
	end
	NARROW.stats.narrowed = NARROW.stats.narrowed + 1
	log(('NARROWED %s from %.1f to %.1f m for %s: %d files wide, lane %.1f m | %s%s'):format(w.label, o.w, nar.sent_w, s.label, info.files, info.lane,
		(info.extra and ('its goal moved %.1f m on along the heading (the wide order does not clear the unit with the column; the width comes back at %.0f %% through) | '):format(info.extra, TUNE.CLOSE_PASSED_FRAC * 100) or '') .. (run and 'it runs' or 'it walks'), hold and (' - held at a walk for at most %.1f s (contact in %.1f s, the split takes %.1f s)'):format(nar.hold_until - state.game_seconds, t_contact, t_split) or ''))
end

-- (log) the run state changed: said once per pass
function NARROW.note_run(w, nar, text)
	if nar.run_said then return end
	nar.run_said = true
	log(('  NARROW %s: %s (the run state is checked at every look; the order is given again with the latest)'):format(w.label, text))
end

-- what became of the pair (walker w, standing unit s): 'wait', 'through' (its rearmost body is past the back rank) or 'ended'
function NARROW.pair(s, w)
	if s.gone or w.gone then return 'ended' end
	if s.late and s.late[w] then return 'ended' end
	if s.lane > 0 and s.served and s.served[w] then
		local ok, frac = pcall(FIRE.passed_frac, s, w) -- (085f: through at CLOSE_PASSED_FRAC of its bodies, not the rearmost; 085h: all of them for a big walker)
		return (ok and frac >= FIRE.close_frac(w) - 1e-9) and 'through' or 'wait'
	end
	if s.stands and FIRE.candidate(s, w) then return 'wait' end
	return 'ended'
end

-- 085h: the walker's bodies across its way: the sorted positions, their extent (10 % of the bodies trimmed at each side: a lagging body is no extent) and the
-- places without those bodies (for formation())
function NARROW.across(w)
	local ax, az = -w.dz, w.dx
	local list = {}
	for _, p in pairs(FIRE.places(w)) do list[#list + 1] = { p[1] * ax + p[3] * az, p } end
	if #list < 2 then return nil end
	table.sort(list, function(a, b) return a[1] < b[1] end)
	local k = math.floor(0.1 * #list)
	if #list - k <= k + 1 then k = 0 end
	local across, kept = {}, {}
	for i, e in ipairs(list) do
		across[i] = e[1]
		if i > k and i <= #list - k then kept[#kept + 1] = e[2] end
	end
	return across, across[#across - k] - across[k + 1], kept
end

-- 085g / 085h: the files the walker really formed, and the across extent of the bodies (log only). The files from formation() on the bodies; the fallback clusters the
-- positions across the way with a gap from the body size and the expected file spacing (read width / files wanted), not from the old spacing (run 56).
-- Returns files, extent; nil when the bodies are not readable
function NARROW.measure(w, nar)
	local list, extent, kept = NARROW.across(w)
	if not list then return nil end
	local fok, f = pcall(formation, kept, w.dx, w.dz, #kept)
	if fok and f then return f, extent end
	local r = model_radius(w)
	local sp = (nar.read_w or nar.sent_w or 0) / math.max(1, nar.files - 1)
	local gap = math.min(2 * r, math.max(r + 0.3, TUNE.NARROW_FILE_GAP * sp))
	local cl = { { lo = list[1], hi = list[1], n = 1 } } -- (the files: bodies less than `gap` apart across the way)
	for i = 2, #list do
		local c = cl[#cl]
		if list[i] - list[i - 1] >= gap then
			cl[#cl + 1] = { lo = list[i], hi = list[i], n = 1 }
		else
			c.hi, c.n = list[i], c.n + 1
		end
	end
	-- (a lagging body beside the column is no file: edge clusters with fewer bodies than a quarter of a file are dropped; a column wider than wanted has its files counted as they are)
	local least = math.max(2, math.ceil(0.25 * #list / math.max(nar.files or 1, #cl)))
	local a, z = 1, #cl
	while a <= z and cl[a].n < least do a = a + 1 end
	while z >= a and cl[z].n < least do z = z - 1 end
	if a > z then return nil end
	return z - a + 1, extent
end

-- 085h: one sample of the across extent per look while the count waits (<= 8 kept); steady when the extent changed less than NARROW_STEADY_FRAC (+ 0.2 m) over the last
-- NARROW_STEADY_S seconds (the column has re-formed)
function NARROW.sample(w, nar, now)
	local _, extent = NARROW.across(w)
	if not extent then return end
	nar.hist = nar.hist or {}
	nar.hist[#nar.hist + 1] = { t = now, e = extent }
	if #nar.hist > 8 then table.remove(nar.hist, 1) end
end

function NARROW.steady(nar, now)
	local h, i0 = nar.hist or {}, nil
	for i, p in ipairs(h) do
		if p.t <= now - TUNE.NARROW_STEADY_S + 1e-6 then i0 = i end
	end
	if not i0 then return false end
	local lo, hi = h[i0].e, h[i0].e
	for i = i0, #h do
		lo, hi = math.min(lo, h[i].e), math.max(hi, h[i].e)
	end
	return hi - lo < TUNE.NARROW_STEADY_FRAC * hi + 0.2
end

-- 085g / 085h: TUNE.NARROW_COUNT_S after the game showed the order, once the column is steady: the files wanted against the files got. Fewer: the order is sent ONCE more,
-- one spacing wider - not for a big walker (a wider column after contact, run 56). Never gives up (the lane follows the READ width, NARROW.fit, and stays); never steady
-- within NARROW_COUNT_MAX: no count. Returns true
function NARROW.count(w, nar, now)
	local spacing = nar.spacing or 1
	if not NARROW.steady(nar, now) then
		if now >= nar.count_until then
			nar.counted, nar.count_at = true, nil
			log(('  NARROW NOT SETTLED %s: its bodies were still re-forming %.1f s after the game showed the order (across extent %.1f m): not counted'):format(w.label, TUNE.NARROW_COUNT_MAX, (nar.hist and #nar.hist > 0) and nar.hist[#nar.hist].e or 0))
		end
		return true
	end
	local files, extent = NARROW.measure(w, nar)
	if files and files > nar.files and now < nar.count_until then return true end -- (re-forming from wide to narrow passes through MORE files: the next look)
	nar.count_at = nil
	if not files then
		nar.counted = true
		return true
	end
	if files < nar.files and not nar.resent and model_radius(w) < TUNE.BIG_RADIUS then
		local w2 = nar.sent_w + spacing
		nar.resent = true
		log(('  NARROW FILES %s: wanted %d, got %d (sent %.1f m, read %.1f m) -> sent %.1f m'):format(w.label, nar.files, files, nar.sent_w, nar.read_w or 0, w2))
		nar.sent_w = w2
		NARROW.send(w, nar, nar.sx, nar.sz, w2, nar.orig.b, nar.run == true and not nar.hold, true)
		return true -- (observe shows the read-back, which starts the second count)
	end
	nar.counted = true
	log(('  NARROW WIDTH %s: sent %.1f m read %.1f m, files wanted %d got %d%s, across extent %.1f m (lane %.1f m)'):format(w.label, nar.sent_w, nar.read_w or 0, nar.files, files, files < nar.files and ' (kept)' or '', extent, nar.lane))
	return true
end

-- once per look and narrowed walker (after the standing units): read-back, run state, hold, the pairs, the ways back
function NARROW.step(w)
	local nar = w.narrow
	if not nar or nar.restoring then return end
	local now = state.game_seconds
	if nar.read_new then -- the game showed the order: its files are counted TUNE.NARROW_COUNT_S later, once the column is steady (it re-forms)
		nar.read_new = nil
		nar.hist = nil
		if not nar.counted and not nar.count_at then nar.count_at, nar.count_until = now + TUNE.NARROW_COUNT_S, now + TUNE.NARROW_COUNT_MAX end
		-- 085h: the lane follows the READ width (a column wider than ordered: the game clamped it), never the measured extent
		local need = (nar.read_w or 0) + 2 * model_radius(w) + TUNE.LANE_EXTRA_BIG
		if need > nar.lane + 0.05 then NARROW.fit(w, nar, need) end
	end
	if nar.count_at and not nar.fresh then
		NARROW.sample(w, nar, now)
		if now >= nar.count_at then NARROW.count(w, nar, now) end
	end
	if nar.fresh then
		-- (the order was written this look or the last: the unit's run state is read once the game has shown the order back)
	elseif nar.hold then
		local fast = yes(w.unit, 'is_moving_fast')
		if not fast then nar.hold_walked = true end -- (running is believed only after the walker was seen walking once: is_moving_fast may lag the order)
		if fast and nar.hold_walked then -- the player / the game switched it to run: the hold ends, nothing is given again
			nar.hold, nar.run = nil, true
			NARROW.note_run(w, nar, 'seen running during the walk hold: the hold ends')
		elseif now >= nar.hold_until then
			nar.hold, nar.run = nil, true
			NARROW.send(w, nar, nar.sx, nar.sz, math.max(nar.sent_w, nar.read_w or 0), nar.orig.b, true, true) -- (085g: never narrower than what was asked for; nowait: the game may read the narrow width again, )
			log(('  NARROW %s: the split is done, running again'):format(w.label))
		end
	else
		local live = NARROW.live_run(w)
		if live ~= nil and live ~= nar.run then
			nar.run = live
			NARROW.note_run(w, nar, live and 'it runs now' or 'it walks now')
		end
	end
	local remaining, ended, through_note = 0, nil, nil
	for s in pairs(nar.standers) do
		local st = NARROW.pair(s, w)
		if st == 'wait' then
			nar.gone[s] = 0
			remaining = remaining + 1
		elseif st == 'through' then
			nar.standers[s] = nil
			nar.left = nar.left or {}
			nar.left[s] = true
			ended = ended or 'through'
			-- 085h (run 56: 'through' one second after NARROWED): what the verdict rests on
			local pok, frac, _, total = pcall(FIRE.passed_frac, s, w)
			through_note = ('%s: %.0f %% of %d bodies beyond the back rank, its lanes stood %.1f s'):format(s.label, pok and frac * 100 or 0, pok and total or 0, s.opened_at and (state.ticks - s.opened_at) * TICK_MS / 1000 or 0)
		else
			nar.gone[s] = (nar.gone[s] or 0) + 1
			if nar.gone[s] >= TUNE.NARROW_GONE then
				nar.standers[s] = nil
				nar.left = nar.left or {}
				nar.left[s] = true
				ended = ended or 'ended'
			else
				remaining = remaining + 1
			end
		end
	end
	-- the wide order comes back for one of these reasons ...
	local why, at_goal = nil, false
	if remaining == 0 then
		why = ended == 'through' and ('%.0f %% of its bodies are past the last standing unit (%s)'):format(FIRE.close_frac(w) * 100, through_note or '-') or 'the pass ended (lanes closed, the standing unit moved, or the walker was left to the game)'
	elseif now >= nar.expires then
		why = 'time is up'
	else
		nar.idle = w.moving and 0 or nar.idle + 1
		if nar.idle >= TUNE.NARROW_IDLE then
			why = 'it stands (idle at its goal)'
			at_goal = (w.x - nar.orig.x) ^ 2 + (w.z - nar.orig.z) ^ 2 <= math.max(5, w.half or 0) ^ 2 -- (arrived: nothing to protect)
		end
	end
	if not why then
		nar.defer_at = nil
		return
	end
	-- ... but not while the walker is in, or about to enter, a standing unit it narrowed for (085h: a wide column into a one-lane gap is stuck), TUNE.NARROW_DEFER_MAX s at most
	if not at_goal then
		local iok, inside, which = pcall(NARROW.inside, w)
		if iok and inside and (not nar.defer_at or now - nar.defer_at < TUNE.NARROW_DEFER_MAX) then
			if not nar.defer_at then
				nar.defer_at = now
				log(('  NARROW %s: the wide order waits (%s) - it is still in / before %s; at most %.0f s'):format(w.label, why, which and which.label or '?', TUNE.NARROW_DEFER_MAX))
			end
			return
		end
		if nar.defer_at then why = why .. (' - after waiting %.1f s'):format(now - nar.defer_at) end
	end
	NARROW.restore(w, why)
end

-- the ghost list (cave 5): the Unit* of the ethereal units of this battle. Grow = the entries, then the count; shrink = the count first (the cave reads
-- at most `count` entries, never a 0 end). Refreshed at Deployed and every COLLECT_EVERY looks (summons, reinforcements); zeroed with switch_off
function GHOST.refresh()
	if GHOST.off or not TUNE.GHOST or not state.tbl then return end
	local list = {}
	if state.cfg.enabled then
		for _, e in ipairs(state.units) do
			if e.ethereal and not e.gone and e.pointer and #list < GHOST.MAX then list[#list + 1] = e end
		end
	end
	local old = GHOST.units or {}
	local same = #old == #list
	for i = 1, same and #list or 0 do
		if old[i] ~= list[i] then same = false end
	end
	if same then return end
	local function entries()
		for i, e in ipairs(list) do mr.write(state.tbl, GHOST.LIST + 8 * (i - 1), e.pointer) end
	end
	if #list >= #old then
		entries()
		mr.write(state.tbl, GHOST.COUNT, mr.uint32(#list))
	else
		mr.write(state.tbl, GHOST.COUNT, mr.uint32(#list))
		entries()
	end
	GHOST.units = list
	local names = {}
	for i, e in ipairs(list) do names[i] = e.label end
	log(('GHOST PASS: %d ethereal unit(s) go through friendly models: %s'):format(#list, #list > 0 and table.concat(names, ', ') or 'none'))
end

function GHOST.text()
	return GHOST.total >= 1000 and ('%.1f thousand'):format(GHOST.total / 1000) or tostring(GHOST.total)
end

-- every 5 s (report): the pairs the cave skipped since the last time, read and reset (085l: the pair list's skips too, once a pair was written)
function GHOST.report()
	if GHOST.units and #GHOST.units > 0 then
		local n = mr.read_uint32(state.tbl, GHOST.SKIPS)
		if n > 0 then
			mr.write(state.tbl, GHOST.SKIPS, mr.uint32(0))
			GHOST.total = GHOST.total + n
			log(('GHOST: +%d ghost pairs passed in 5 s (%s in all)'):format(n, GHOST.text()))
		end
	end
	local P = GHOST.PASS
	if P.ever and not state.dead then
		local n = mr.read_uint32(state.tbl, P.SKIPS)
		if n > 0 then
			mr.write(state.tbl, P.SKIPS, mr.uint32(0))
			P.total = P.total + n
			log(('GHOST: +%d pair skips in 5 s (%d in all; %d pairs now)'):format(n, P.total, #P.list))
		end
	end
end

-- 085l PAIR GHOST (the models of a walker and of the unit it walks through may overlap while it walks through). While a pass is
-- served (every `s.served[w] = true`) the pair (w, s) is written to cave 5's pair list: the game does not collide their models, so the walker is
-- never stuck, pushed into the blocks or stopped short; the lanes open as ever (the ghost is the safety net). Friendly pairs only (cave 5 tests the
-- alliance), AI armies too. One record per pair, fixed for its life: add = b, then a, then PAIRS raised; remove = a := 0, PAIRS lowered only over
-- empty top slots. A pair ends: at once when either unit is gone, the walker routs or the mod is switched off (MCT); PASS_GRACE after either fights
-- or after no body of the walker overlaps the standing unit any more (once it had overlapped it: the pair is written before contact; an unreadable
-- overlap is no answer: the pair stays, the caps decide); a walker that stopped inside after PASS_PARKED + PASS_GRACE; any pair after PASS_LEAK.
-- Closing lanes do not end it. Only a new served pass adds it again.

-- a served pass wants its pair (not for the line of fire, not for ethereal units - the ghost list has them - not in melee / routing)
function GHOST.PASS.want(s, w)
	if not TUNE.PASS_GHOST or GHOST.off or state.dead or not s or not w or s == w then return end
	if s.fire or w.ethereal or s.ethereal or w.busy or s.busy or w.gone or s.gone or not w.pointer or not s.pointer then return end
	local P = GHOST.PASS
	local by = P.pairs[w]
	if not by then
		by = {}
		P.pairs[w] = by
	end
	if by[s] then return end -- (a pair that still holds stays as it is)
	local p = { w = w, s = s, at = state.game_seconds or 0 }
	by[s] = p
	P.list[#P.list + 1] = p
end

-- the record of a pair is written: b, then a, then the count (the cave reads at most PAIRS records; a record with a = 0 never matches)
function GHOST.PASS.put(p)
	local P = GHOST.PASS
	local k = nil
	for i = 0, P.MAX - 1 do
		if not P.slot[i] then k = i break end
	end
	if not k then
		if not p.waited then p.waited, P.overflows = true, P.overflows + 1 end -- (counted once per pair; retried every look)
		return
	end
	local at = P.LIST + P.REC * k
	mr.write(state.tbl, at + 8, p.s.pointer)
	mr.write(state.tbl, at, p.w.pointer)
	P.slot[k], p.slot = p, k
	if k + 1 > P.count then
		P.count = k + 1
		mr.write(state.tbl, P.COUNT, mr.uint32(P.count))
	end
	P.ever, P.written = true, P.written + 1
	log(('GHOST PAIR + %s through %s (slot %d)'):format(p.w.label, p.s.label, k + 1))
end

-- the pair ends: its record is freed (a := 0) before the script forgets it; the count drops over empty top slots
function GHOST.PASS.finish(p, why)
	local P = GHOST.PASS
	if p.slot then
		if not state.dead then mr.write(state.tbl, P.LIST + P.REC * p.slot, '\0\0\0\0\0\0\0\0') end
		P.slot[p.slot] = nil
		local n = P.count
		while n > 0 and not P.slot[n - 1] do n = n - 1 end
		if n ~= P.count then
			P.count = n
			if not state.dead then mr.write(state.tbl, P.COUNT, mr.uint32(n)) end
		end
		log(('GHOST PAIR - %s / %s (%s, %.1f s)'):format(p.w.label, p.s.label, why, (state.game_seconds or 0) - p.at))
	end
	p.slot, p.ended = nil, true
	local by = P.pairs[p.w]
	if by and by[p.s] == p then by[p.s] = nil end
	if by and next(by) == nil then P.pairs[p.w] = nil end
end

-- why the pair ends now, or nil (one look; the clocks of the pair are kept in it)
function GHOST.PASS.ends(p, now)
	local w, s = p.w, p.s
	if w.gone or s.gone then return 'gone' end
	if not state.cfg.enabled then return 'the mod is switched off (MCT)' end
	if w.busy and yes(w.unit, 'is_routing') then return 'the walker routs' end
	if now - p.at >= TUNE.PASS_LEAK then return ('safety cap %.0f s'):format(TUNE.PASS_LEAK) end
	if w.busy or s.busy then
		p.busy_since = p.busy_since or now
		if now - p.busy_since >= TUNE.PASS_GRACE - 1e-6 then return 'in melee' end
	else
		p.busy_since = nil
	end
	-- (the standing unit marched off with the walker - no lanes and it no longer stands: neither 'clear' nor 'parked' would fire.
	-- only while the game says it moves - not standing alone is no march: wavering, expendable, one flicker of still, a jump)
	if s.lane == 0 and not s.stands and s.moving then
		p.off_since = p.off_since or now
		if now - p.off_since >= TUNE.PASS_GRACE - 1e-6 then return 'the standing unit moved off' end
	else
		p.off_since = nil
	end
	local ok, inside, n = false, nil, nil
	if w.dx then
		if not RELEASE.on and w.near_tick ~= state.ticks and w.bodies_tick ~= state.ticks then state.nr_ends = (state.nr_ends or 0) + 1 end -- (085q B8)
		ok, inside, n = pcall(function()
			local places = (s.stood and next(s.stood) ~= nil) and s.stood or near_places(s) -- (an empty s.stood - the opening could not read them - is no answer)
			if not places or next(places) == nil then error('no places', 0) end
			return overlaps(s, w, places, nil, true)
		end)
	end
	if not ok then -- (unknown: neither clear nor parked nor never arrived; the caps decide)
		p.clear_since, p.shut_since = nil, nil
		return nil
	end
	-- (the walker never met it and its lanes are closed: the slot and the overlap test are not held for PASS_LEAK.
	-- below the overlap test - only a read 'not inside' counts, an unreadable overlap is no answer)
	if not inside and not p.met and s.lane == 0 then
		p.shut_since = p.shut_since or now
		if now - p.shut_since >= TUNE.PASS_GRACE - 1e-6 then return 'never arrived' end
	else
		p.shut_since = nil
	end
	p.bodies = n or 0
	if inside then
		p.clear_since, p.met = nil, true
		if w.walks then
			p.stop_at = nil
		else
			p.stop_at = p.stop_at or now
			if now - p.stop_at >= TUNE.PASS_PARKED + TUNE.PASS_GRACE - 1e-6 then return ('parked %.0f s; overlap %d bodies'):format(TUNE.PASS_PARKED, p.bodies) end
		end
	elseif p.met then -- (through: it overlapped and is clear now. The pair is written at the opening, before the walker reaches the unit: not clear before it met it)
		p.stop_at = nil
		p.clear_since = p.clear_since or now
		if now - p.clear_since >= TUNE.PASS_GRACE - 1e-6 then return 'clear of it' end
	end
	return nil
end

-- ONE poll per look (update, after the serve loop, under its own pcall): the pairs that end are freed first, then the waiting ones are written
function GHOST.PASS.step()
	local P = GHOST.PASS
	if state.dead or not state.tbl or not P.list[1] then return end
	local now = state.game_seconds or 0
	local keep = {}
	for _, p in ipairs(P.list) do
		local why = GHOST.PASS.ends(p, now)
		if why then GHOST.PASS.finish(p, why) else keep[#keep + 1] = p end
	end
	P.list = keep
	for _, p in ipairs(keep) do
		if not p.slot then GHOST.PASS.put(p) end
	end
end

-- (retire) every pair of a unit that left the battle ends at once
function GHOST.PASS.drop_unit(entry)
	local P = GHOST.PASS
	local keep = {}
	for _, p in ipairs(P.list) do
		if p.w == entry or p.s == entry then GHOST.PASS.finish(p, 'gone') else keep[#keep + 1] = p end
	end
	P.list = keep
end

-- (085q A3) every pair with this standing unit ends at once: it marched off with its lanes open
function GHOST.PASS.drop_stander(s, why)
	local P = GHOST.PASS
	local keep = {}
	for _, p in ipairs(P.list) do
		if p.s == s then GHOST.PASS.finish(p, why) else keep[#keep + 1] = p end
	end
	P.list = keep
end

-- (an error in the step) every pair ends. : the count goes to 0 FIRST (every record is dead then: the cave reads none), then the
-- script forgets them without a write per record (a throwing finish() could leave records live). All slots are free after it: put() takes the lowest
-- free slot and writes it whole before the count covers it, so no stale record is ever read again.
function GHOST.PASS.drop_all(why)
	local P = GHOST.PASS
	if not state.dead and state.tbl then mr.write(state.tbl, P.COUNT, mr.uint32(0)) end
	local list = P.list
	P.list, P.pairs, P.slot, P.count = {}, {}, {}, 0
	local n = 0
	for _, p in ipairs(list) do
		if p.slot then n = n + 1 end
		p.slot, p.ended = nil, true
	end
	log(('GHOST PAIR - all %d pair(s), %d written (%s)'):format(#list, n, tostring(why)))
end

-- (battle complete) the totals
function GHOST.PASS.summary()
	local P = GHOST.PASS
	if not P.ever then return end
	P.total = P.total + mr.read_uint32(state.tbl, P.SKIPS)
	log(('GHOST: %d pair skips in all; %d pairs written, %d had to wait for a free slot (%d slots)'):format(P.total, P.written, P.overflows, P.MAX))
end

