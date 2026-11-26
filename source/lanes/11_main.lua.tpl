local function update()
	local now = game_clock()
	if now and state.clock then
		state.dt = ((now - state.clock) % 4294967296) * 0.1
		if state.dt > 5 then state.dt = TICK_MS / 1000 end
	else
		state.dt = TICK_MS / 1000
	end
	state.clock = now
	state.game_seconds = (state.game_seconds or 0) + state.dt
	local jobs_left = false
	local t_look = diag.t()
	for _, entry in ipairs(state.units) do
		if not entry.gone then
			local ok, problem = pcall(look, entry)
			if not ok then retire(entry, 'not readable: ' .. tostring(problem)) end
		end
		if entry.shape_due then diag.run_check('shape', diag.shape_run, entry) end
if not RELEASE.on and not entry.gone and (entry.thin_from or entry.reform or (state.ticks + math.floor(entry.at / ENTRY)) % TUNE.K_EVERY == 0) then -- (085q B3 / B6 / B7, log only)
	if entry.reform then pcall(diag.reform_check, entry) end
	pcall(FIRE.K.step, entry)
end
		if entry.jobs_at then
			if mr.read_uint32(state.tbl, entry.at + E_PENDING) == 0 then
				entry.jobs_at = nil -- every job taken
			elseif state.ticks - entry.jobs_at > 15 then -- jobs nobody took within 3 s are dropped
				mr.write(state.tbl, entry.at + E_PENDING, mr.uint32(0))
				entry.jobs_at, entry.jobs_dropped = nil, true -- (its models may stand on an old place: the next gap rewrite sends everything)
			end
		end
		jobs_left = jobs_left or entry.jobs_at ~= nil
	end
	local fok, fproblem = pcall(FIRE.fast_stands)
	if not fok and not state.fast_said then state.fast_said = true; log('  the quick stand check failed (logged once): ' .. tostring(fproblem)) end
	-- the walkers of each alliance for this look, in the order of state.units (the unit-only part of FIRE.candidate's first test; until the
	-- next look a unit can only drop out of it - retire - and every user tests it again): FIRE.walkers
	state.walkers_by, state.walkers_at = {}, state.ticks
	for _, e in ipairs(state.units) do
		if not e.gone and e.walks and not e.stands and not e.ethereal and e.dx then
			local list = state.walkers_by[e.alliance]
			if not list then list = {}; state.walkers_by[e.alliance] = list end
			list[#list + 1] = e
		end
	end
	diag.add('look', t_look)
	if state.jobs_any and not jobs_left then
		mr.write(state.tbl, CN.JOBS_ANY, mr.uint32(0))
		state.jobs_any = false
	end
	-- each unit on its own (one error used to switch the mod off for the whole battle): a unit whose look fails closes its
	-- lanes and is left alone for 5 s; after 5 errors it is left out
	local t_serve = diag.t()
	for _, s in ipairs(state.units) do
		if not s.gone and state.ticks >= (s.resume_at or 0) then
			diag.sw_begin()
			local ok, problem = pcall(serve, s)
			diag.sw_end()
			if not ok then
				s.errors = (s.errors or 0) + 1
				log(('ERROR %s (%d so far): %s; its lanes close, it is left alone for 5 s'):format(s.label, s.errors, tostring(problem)))
				if s.lane > 0 or s.columns_of then
					local cok = pcall(close_lanes, s, 'an error in the script')
					if not cok or s.lane > 0 then pcall(force_closed, s) end
				end
				s.resume_at = state.ticks + REPORT_EVERY
				if s.errors >= 5 then pcall(retire, s, 'five errors in the script', true) end -- (085o: for good, never listed again)
			end
		end
	end
	diag.add('serve', t_serve)
	-- 085l: the pair ghost, one poll per look (also after force_closed, a serve error, MCT off); an error ends every pair
	local gok, gproblem = pcall(GHOST.PASS.step)
	if not gok then
		if not GHOST.PASS.said then GHOST.PASS.said = true; log('ERROR in the pair ghost (logged once): ' .. tostring(gproblem) .. '; its pairs end') end
		pcall(GHOST.PASS.drop_all, 'an error in the script')
	end
	for _, w in ipairs(state.units) do -- 085e: narrowed walkers (read-back, run state, hold, the ways back)
		if w.narrow and not w.gone then
			local nok, nproblem = pcall(NARROW.step, w)
			if not nok then pcall(NARROW.fail, w, nproblem) end
		end
		if w.nfg then
			if w.gone then w.nfg = nil else pcall(NARROW.sweep, w) end
		end
	end
	-- the lines of fire of the direct-fire guns (a unit that cannot be read must not stop the walkers' lanes)
	if state.fighting then
		local t_fire = diag.t()
		local fok, fproblem = pcall(FIRE.run)
		diag.add('fire', t_fire)
		if not fok then
			state.fire_errors = (state.fire_errors or 0) + 1
			if state.fire_errors <= 3 then log(('ERROR in the line of fire (%d so far): %s'):format(state.fire_errors, tostring(fproblem))) end
			if state.fire_errors >= 5 then state.cfg.fire = false; log('the line of fire is switched off for this battle (five errors)') end
		end
	end
	-- (not on the ticks of report() / collect_units(), multiples of 25 and 50)
	if state.ticks % 5 == 2 then diag.run_check('missed', diag.missed) end
	local walkers = 0
	for _, entry in ipairs(state.units) do
		if entry.columns_for then walkers = walkers + 1 end
	end
	if walkers ~= state.walkers then -- cave 4 looks at marching points only while a walker forms columns
		mr.write(state.tbl, CN.WALKERS, mr.uint32(walkers))
		state.walkers = walkers
	end
end

-- the finest step os.clock can show now (the game's Lua keeps 24 bits, so after 2.3 h of play the clock moves in 1 ms
-- steps, after 9 h in 4 ms steps; the times per look are rough)
local function clock_step(t)
	if state.single and t and t > 0 then
		local _, e = math.frexp(t)
		return ('%.2f ms (single precision: times per look under that are rough)'):format(2 ^ (e - 24) * 1000)
	end
	return 'fine'
end

-- (test build) a phase of the window in ms per look (the release build does not time)
function diag.per_look(name)
	return RELEASE.on and '-' or ('%.2f'):format((state.ph[name] or 0) * 1000 / REPORT_EVERY)
end

-- the phase that took most of this look (for the longest look of the window)
function diag.top(look)
	local best, name = 0, nil
	for k, v in pairs(look) do
		if k ~= 'serve' and k ~= 'plans' and k ~= 'sends' and k ~= 'columns' and v > best then best, name = v, k end -- (serve holds the sv_ sub-phases: the finer ones count; plans / sends / columns are also inside the line of fire and serve)
	end
	return name and ('%s %.1f ms'):format(name, best * 1000) or '-'
end

local function report()
	local delta = {}
	for _, offset in ipairs(COUNTERS) do
		local count = mr.read_uint32(state.tbl, offset)
		delta[offset] = (count - state.last[offset]) % 4294967296
		state.last[offset] = count
	end
	if not RELEASE.on then -- (the two big lines are never kept in the release build: not built there)
		local open = 0
		for _, entry in ipairs(state.units) do
			if entry.lane > 0 then open = open + 1 end
		end
		log(('%d units with open lanes | in 5 s: models sent at once %d | places handed out by the game %d, shifted %d, left alone (on an object) %d | 5 s tests %d, hurried %d | marching points while columns are on %d, pulled into lanes %d (%d of them into a lane on the minus side) | places from the layout table %d, no record for a model %d | script cost %.2f ms per look (every %d ms), longest %.1f ms | game clock %s'):format(
			open, delta[CN.JOBS_DONE], delta[CN.REACHED], delta[COUNT], delta[CN.HUNG], delta[CN.CHECKS], delta[CN.FORCED], delta[CN.CARROT_SEEN], delta[CN.CARROTS], delta[CN.CARROTS_NEG], delta[CN.PLACE_HIT], delta[CN.PLACE_MISS], state.cost * 1000 / REPORT_EVERY, TICK_MS, state.longest * 1000,
			(state.clock and state.report_clock) and ('%.1f game s in the last %d looks'):format(((state.clock - state.report_clock) % 4294967296) * 0.1, REPORT_EVERY) or 'not readable'))
	end
	pcall(GHOST.report)
	if not RELEASE.on then pcall(FIRE.census) end -- (085o: the unit list, when it changed)
	-- how the game keeps up: real seconds (os.clock is wall time on Windows, 1 ms steps) against game seconds, and the
	-- mod's own script time. A battle script cannot see the frame rate; the caves are not timed (they leave after one
	-- compare while there is nothing to do)
	local real_now = os.clock()
	if not RELEASE.on then
		local real = state.report_real and (real_now - state.report_real) or nil
		local game = (state.clock and state.report_clock) and ((state.clock - state.report_clock) % 4294967296) * 0.1 or nil
		local walkers, open = 0, 0
		for _, entry in ipairs(state.units) do
			if entry.columns_for then walkers = walkers + 1 end
			if entry.lane > 0 then open = open + 1 end
		end
		log(('PERF %s real s for %s game s (%s) | mod script %.1f ms in all = %s of the real time, %.2f ms per look (diagnostics %.1f ms in all), longest %.1f ms, looks over %d ms: %d | %d units listed, %d with open lanes, %d walkers forming columns, %d plans | closing sends put off %d | ms per look by phase: look %s, serve %s (cand %s, open %s, plans %s, sends %s, columns %s, near %s, inside %s, checks %s, widen %s, rest %s), the line of fire %s, diagnostics %s, log %s, collect / report %s; the longest look was in: %s | clock step %s | model reads of phase near, by caller (calls that found the models not yet read this look): passing() %d, GHOST.PASS.ends %d, the missed-walker scan %d'):format(
			real and ('%.2f'):format(real) or '?', game and ('%.1f'):format(game) or '?',
			(real and game and real > 0) and (('game speed %.0f %%'):format(100 * game / real) .. (game < 0.8 * real and ' - paused or the game cannot keep up' or '')) or 'speed unknown',
			state.cost * 1000, (real and real > 0) and ('%.2f %%'):format(100 * state.cost / real) or '?', state.cost * 1000 / REPORT_EVERY, (state.diag_cost or 0) * 1000, state.longest * 1000,
			SLOW_LOOK * 1000, state.slow_looks or 0, #state.units, open, walkers, state.plans or 0, state.deferred, diag.per_look('look'), diag.per_look('serve'),
			diag.per_look('sv_cand'), diag.per_look('sv_open'), diag.per_look('sv_plans'), diag.per_look('sv_sends'), diag.per_look('sv_columns'), diag.per_look('sv_near'),
			diag.per_look('sv_inside'), diag.per_look('sv_checks'), diag.per_look('sv_widen'), diag.per_look('sv_rest'), diag.per_look('fire'), diag.per_look('diag'), diag.per_look('log'), diag.per_look('collect'),
			state.longest_phase or '-', clock_step(real_now), state.nr_pass or 0, state.nr_ends or 0, state.nr_missed or 0))
	end
	state.report_real, state.slow_looks, state.plans, state.diag_cost, state.ph, state.deferred, state.longest_phase = real_now, 0, 0, 0, {}, 0, nil
state.nr_pass, state.nr_ends, state.nr_missed = 0, 0, 0
	state.cost, state.longest, state.report_clock = 0, 0, state.clock
end

-- the whole battle at the end: the same numbers in all
local function perf_summary()
	local p = state.perf
	if not p or not p.real0 then return end
	local real = os.clock() - p.real0
	log(('PERF BATTLE %.0f real s, %.0f game s with the mod on | mod script %.0f ms in all = %.2f %% of the real time, %.2f ms per look in %d looks, the longest %.1f ms (%.0f s after the fighting began), looks over %d ms: %d; the worst 5 s: %.2f ms per look; clock step %s'):format(
		real, state.game_seconds or 0, p.cost * 1000, real > 0 and 100 * p.cost / real or 0, p.looks > 0 and p.cost * 1000 / p.looks or 0, p.looks,
		p.longest * 1000, p.longest_at or 0, SLOW_LOOK * 1000, p.slow, p.worst * 1000, clock_step(os.clock())))
end

-- start -----------------------------------------------------------------------------------------------------------

local function guarded(name, action)
	return function()
		if state.dead then return end
		local ok, problem = pcall(action)
		if not ok then
			give_up(name .. ': ' .. tostring(problem))
			pcall(function() bm:remove_callback(TIMER) end)
		end
	end
end

-- where the current leadership lies in a Unit (state.lead_at); without it steadiness() stays x1 (wavering x0.5) and the
-- mod works as before
function LEAD.find()
	local function number(pattern, mark, name)
		local address, count = mr.find_pattern(pattern)
		if not address or count ~= 1 then error(('the %s code was found %s times, expected 1'):format(name, tostring(count)), 0) end
		local n = signed_word(mr.read_original(mr.add(address, mark), 0, 4))
		if n < 0x100 or n > 0xFFFF then error('the ' .. name .. ' code holds an odd number', 0) end
		return n
	end
	local block = number(LEAD.route, LEAD.route_at, 'is_routing')
	local waver = number(LEAD.waver, LEAD.waver_at, 'is_wavering')
	if waver ~= block + LEAD.state_in_block then error(('S 0x%x is not B 0x%x + 0x40'):format(waver, block), 0) end
	state.lead_at = block + LEAD.current_in_block
	return block
end

local function start()
	log('Military Drill --VERSION----BUILD_NOTE--, battle script loaded')
	mr = _G.memreader_plus
	if not mr then error('memreader Plus is not loaded', 0) end
	install()
	local lok, lead = pcall(LEAD.find)
	if lok then
		log(('leadership read at unit + 0x%x (morale block 0x%x); x1 = leadership %d'):format(state.lead_at, lead, LEAD.norm))
	else
		log('LEADERSHIP UNAVAILABLE (every unit counts as x1, wavering x0.5): ' .. tostring(lead))
	end
	log(('Lua numbers: %s precision'):format(state.single and 'SINGLE' or 'double'))
	log(('memreader Plus %s, table at %s; lanes are open %.2f s before the walker arrives, 3 blocks (2 lanes; 5 blocks from %.0f m front, 7 from %.0f m); walker columns %s'):format(tostring(mr.plus_version), hex(state.tbl), SPLIT_MARGIN, WIDE_FRONT, WIDER_FRONT, state.columns and 'ON' or 'OFF'))
	-- the units are listed already now (lanes closed, caves off): cave 1 notes what a place of each unit looks
	-- like when the game hands places out during deployment
	local early = pcall(collect_units)
	log(('listed before the fighting: %d units%s'):format(#state.units, early and '' or ' (not possible yet)'))
	bm:register_phase_change_callback('Deployed', guarded('deployed', function()
		read_settings()
		if not state.cfg.enabled then -- (MCT 'Enabled' off for this battle: nothing runs, the tick returns at once, the caves stay off)
			log('settings: the mod is switched off (MCT): nothing runs in this battle')
			return
		end
		collect_units()
		mr.write(state.tbl, GHOST.SKIPS, mr.uint32(0)) -- (the counter starts at 0 for this battle)
		GHOST.total = 0
		pcall(GHOST.refresh)
		mr.write(state.tbl, ENABLE, mr.uint32(1))
		state.fighting = true
		state.perf = { real0 = os.clock(), looks = 0, cost = 0, longest = 0, slow = 0, worst = 0 }
		state.report_real = state.perf.real0
		if not RELEASE.on then pcall(FIRE.battle_type) end -- (085q B5)
		log(('fighting starts, mod ON: %d units, %d of them not in the vanilla tables (other mods: kind from the script interface)'):format(#state.units, state.guessed or 0))
	end))
	bm:repeat_callback(guarded('tick', function()
		if not state.fighting then return end
		local started = os.clock()
		state.in_tick, state.sent_look, state.ph_look = true, 0, {} -- (the log lines of the look wait for its end; the sends of the look are counted)
		state.ticks = state.ticks + 1
		if state.ticks % COLLECT_EVERY == 0 then
			local t_collect = diag.t()
			collect_units()
			pcall(NARROW.mct_check)
			pcall(GHOST.refresh)
			diag.add('collect', t_collect)
		end
		state.report_clock = state.report_clock or state.clock
		update()
		local t_log = diag.t()
		RELEASE.flush() -- (the report below is written with the next look's lines: one file open per look)
		diag.add('log', t_log)
		local took = os.clock() - started
		state.cost = state.cost + took
		if took > state.longest then state.longest, state.longest_phase = took, diag.top(state.ph_look) end
		local p = state.perf
		p.looks, p.cost = p.looks + 1, p.cost + took
		if took > p.longest then p.longest, p.longest_at = took, state.game_seconds end
		if took > SLOW_LOOK then state.slow_looks, p.slow = (state.slow_looks or 0) + 1, p.slow + 1 end
		if state.ticks % REPORT_EVERY == 0 then
			p.worst = math.max(p.worst, state.cost / REPORT_EVERY)
			local t_report = diag.t()
			report()
			diag.add('collect', t_report) -- (in the next window: report() starts it)
		end
	end), TICK_MS, TIMER)
	bm:register_phase_change_callback('Complete', function()
		if state.dead then return end
		state.dead = true
		state.in_tick = false -- (the last lines are written at once, with whatever waits)
		pcall(perf_summary)
		pcall(diag.shape_summary)
		pcall(function() -- 085e: the totals; the narrowed walkers' state is only cleared (the battle is over: no orders)
			local n = mr.read_uint32(state.tbl, GHOST.SKIPS)
			GHOST.total = GHOST.total + n
			if GHOST.units and #GHOST.units > 0 then log(('GHOST: %s ghost pairs passed in all'):format(GHOST.text())) end
			pcall(GHOST.PASS.summary) -- (085l: the pair ghost's totals, when a pair was ever written)
			local st = NARROW.stats
			if st.narrowed > 0 or st.forgotten > 0 or st.gave_up > 0 then log(('NARROW: %d walkers narrowed, %d restored, %d forgotten (re-ordered), %d given up'):format(st.narrowed, st.restored, st.forgotten, st.gave_up)) end
			for _, e in ipairs(state.units) do e.narrow, e.nfg = nil, nil end
		end)
		pcall(switch_off)
		pcall(function() bm:remove_callback(TIMER) end)
		log(('battle complete, mod off; lanes were opened %d times'):format(state.opened))
		pcall(RELEASE.flush) -- (085p: the lines that still wait - release: level-1 lines held since the last look's flush - to the files)
	end)
end

local ok, problem = pcall(start)
if not ok then give_up(problem) end
