-- one standing unit, one look: its lanes open, grow, step, hold and close
local function serve(s)
	-- walkers too late for it stay left out until they are clear of it (further than when refused, + TUNE.LATE_CLEAR:
	-- past, or turned away), ordered elsewhere (their goal moved > SETTLED: the AI re-orders by a few metres all the time)
	-- while not overlapping it, or it stands elsewhere. Not on a flicker of w.walks, of passing() or of its own standing:
	-- run 43, the bloodcrushers' exclusion dropped while they were inside the ironsworn and the lanes opened round them
	-- (085c: one left out as already inside or by guard mode - late[7] 'inside' / 'nolanes' - also gets a fresh look on any new order: a new pass)
	for w, late in pairs(s.late or {}) do
		if w.gone or not (w.x and s.x and s.half and s.gx and w.gx and late[6]) then
			s.late[w] = nil
		else
			local dx, dz, near = w.x - s.x, w.z - s.z, s.half + (w.half or 0)
			local d2 = dx * dx + dz * dz
			local reordered = (w.gx - late[5]) ^ 2 + (w.gz - late[6]) ^ 2 > TUNE.SETTLED * TUNE.SETTLED
			if d2 > (math.max(near, late[4]) + TUNE.LATE_CLEAR) ^ 2 or (reordered and (d2 > near * near or late[7] == 'inside' or late[7] == 'nolanes'))
				or (s.gx - late[2]) ^ 2 + (s.gz - late[3]) ^ 2 > TUNE.SETTLED * TUNE.SETTLED then -- (its order: position() jitters)
				s.late[w] = nil
			end
		end
	end
	if s.lane > 0 and not s.stands then
		if not FIRE.busy_sending(s) then close_lanes(s, s.marched and ('it marched off with lanes open, %.0f m'):format(s.marched) or 'it no longer just stands') end
	elseif s.stands then
		local best, best_along = nil, nil
		local cands = {}
		diag.sw('cand') -- (test build: serve's time by sub-phase, see diag.sw)
		for _, w in ipairs(FIRE.walkers(s.alliance)) do
			local along = FIRE.candidate(s, w)
			if along then
				cands[#cands + 1] = { w = w, along = along }
				if not best_along or along < best_along then best, best_along = w, along end
			end
		end
		diag.sw('rest')
		s.seen_since = s.seen_since or {}
		local seen_now = {}
		for _, c in ipairs(cands) do
			seen_now[c.w] = true
			s.seen_since[c.w] = s.seen_since[c.w] or state.ticks
		end
		s.seen_last = s.seen_last or {}
		for w in pairs(seen_now) do s.seen_last[w] = state.ticks end
		for w in pairs(s.seen_since) do
			if not seen_now[w] and state.ticks - (s.seen_last[w] or 0) > TUNE.SEEN_KEEP then s.seen_since[w], s.seen_last[w] = nil, nil end
		end
		if s.lane > 0 and not s.fire then -- a walker near the open lanes goes through them too: the quick close waits for it
			diag.sw('checks')
			for _, c in ipairs(cands) do
				if FIRE.quick.soon(s, c.w, c.along) then
					s.near_walkers = s.near_walkers or {}
					s.near_walkers[c.w] = true
				end
			end
			diag.sw('rest')
		end
		s.through, s.through_text = nil, nil
		if s.lane > 0 and not s.fire and not s.closing then -- 085f (F1): the walkers are through at CLOSE_PASSED_FRAC: a few tangled models do not keep the lanes open
			diag.sw('inside')
			local tok, group, text = pcall(FIRE.through_ready, s, cands)
			diag.sw('rest')
			if tok then s.through, s.through_text = group, text end
		end
		if best and s.fire and s.lane > 0 then -- (the lane for the line of fire gives way at once; none opens again in s before that walker has passed)
			close_lanes(s, 'a walker needs it')
			s.fire_block = { w = best, at = state.ticks }
		end
		if best and s.lane == 0 then
			table.sort(cands, function(a, b) return a.along < b.along end)
			diag.sw('open')
			best = open_for(s, cands) -- nil: not yet, or no lanes
			diag.sw('rest')
		elseif best and s.closing then -- a walker comes while it closes up: open again, all at once
			local again, again_along = best, nil
			if s.closing.group then -- 085f: not for the walkers the closing began for (they are through; one that went back behind the unit counts as new), only for another that needs the lanes soon
				again = nil
				for _, c in ipairs(cands) do
					local pok, frac = true, 0
					if s.closing.group[c.w] then pok, frac = pcall(FIRE.passed_frac, s, c.w) end
					if (not s.closing.group[c.w] or (pok and frac < 0.5)) and (not again_along or c.along < again_along) and FIRE.quick.soon(s, c.w, c.along) then again, again_along = c.w, c.along end
				end
			end
			if again then
				log(('  %s opens again for %s while closing up'):format(s.label, again.label))
				if s.half_closed then pcall(FIRE.half.restore, s) end
				s.closing = nil
				s.step = s.steps - 1
				next_step(s, true) -- (its models are walking back: no pace to measure)
				s.served[again] = true -- (every walker that opened it again is served: a quick close waits for it too)
				GHOST.PASS.want(s, again)
			end
		end
		if s.half_closed then -- a follower (a walker nobody planned for) wants the lanes: both are open again
			for _, c in ipairs(cands) do
				if not (s.half_group and s.half_group[c.w]) and s.half_closed and FIRE.quick.soon(s, c.w, c.along) then pcall(FIRE.half.restore, s) end
			end
		end
		if s.lane > 0 and s.widened_for and not s.closing then -- further walkers while the lanes are open
			diag.sw('widen')
			for _, w in ipairs(FIRE.walkers(s.alliance)) do
				if w ~= s and (w ~= s.walker_seen or NARROW.stuck(s, w)) and w.walks and not w.stands and not w.ethereal and w.alliance == s.alliance and not s.widened_for[w] and not (s.late and s.late[w]) and passing(w, s) then
					if s.half_closed and not (s.half_group and s.half_group[w]) and FIRE.quick.soon(s, w, passing(w, s)) then pcall(FIRE.half.restore, s) end
					local ok, why, final = pcall(try_widen, s, w)
					if not ok then
						log(('  WIDER %s for %s failed: %s'):format(s.label, w.label, tostring(why)))
						s.widened_for[w] = true
					else
						if why and why ~= 'widened' and s.widen_said[w] ~= why then -- each answer once in the log
							s.widen_said[w] = why
							log(('  further walker %s through %s: %s'):format(w.label, s.label, why))
						end
						if final then s.widened_for[w] = true end
					end
				end
			end
			diag.sw('rest')
		end
		if s.lane > 0 and not s.closing and not s.fire then
			diag.sw('checks')
			local qok, why, group = pcall(FIRE.quick.check, s, cands)
			diag.sw('rest')
			if qok and why then
				if start_closing(s, why, true) then -- (false: sends are used up this look, the next one tries again)
					s.quick_gone = {} -- (they are through: not planned for again on this order; set after the close, which clears it)
					for w in pairs(group) do s.quick_gone[w] = w.order_at or -1 end
				end
			end
		end
		if s.lane > 0 and not s.closing and not s.fire and not s.half_closed then
			diag.sw('checks')
			local hok, k, names, group = pcall(FIRE.half.check, s, cands)
			diag.sw('rest')
			if hok and k and not FIRE.busy_sending(s) then
				local cok, problem = pcall(FIRE.half.close, s, k, names, group)
				if not cok then log(('  HALF CLOSE %s failed: %s'):format(s.label, tostring(problem))) end
			end
		end
		if s.lane > 0 and not s.closing and (s.columns_of or s.cols_next) and #cands > 0 then pcall(FIRE.columns_next, s, cands) end
		if s.lane > 0 and not s.closing and s.columns_wait and not s.columns_of and not s.half_closed then
			-- the walker formed its columns for another unit when these lanes opened: try again at every look (they pass
			-- on once it is through that unit)
			local cw = s.columns_wait
			if cw.w.gone then
				s.columns_wait = nil
			elseif cw.w.walks and passing(cw.w, s) then -- (a look where it does not walk or pass is skipped, not the end of the wait)
				local t_cols = diag.t()
				local prev = diag.sw('columns')
				local ok, text, busy = pcall(start_columns, s, cw.w, s.lanes, cw.radius, nil)
				diag.add('columns', t_cols)
				diag.sw(prev)
				if not ok then
					log(('  COLUMNS LATE %s for %s failed: %s'):format(s.label, cw.w.label, tostring(text)))
					s.columns_wait = nil
				elseif s.columns_of == cw.w then
					log(('  COLUMNS LATE %s for %s, %.1f s after the opening: %s'):format(s.label, cw.w.label, (s.open_ticks or 0) * TICK_MS / 1000, text))
					s.columns_wait = nil
				elseif not busy then
					s.columns_wait = nil
				end
			end
		end
		if s.lane > 0 and not s.closing and s.steps and s.step < s.steps and state.game_seconds - s.step_at >= s.step_time - 1e-6 then next_step(s) end
		if s.lane > 0 and s.closing and state.game_seconds - s.closing.at >= s.closing.step_time - 1e-6 then closing_step(s) end
		if s.lane > 0 and s.crewed and s.lanes and s.lanes.art and not s.closing and state.game_seconds - (s.crew_post or 0) >= TUNE.CREW_REPOST - 1e-6 then
			s.crew_post = state.game_seconds
			send_stations(s, step_lanes(s, s.step or s.steps or 1), 0)
		end
		if s.lane > 0 and s.walker_seen and not s.walker_seen.gone then -- (085o: not a walker that dropped out: its line may be another unit's)
			local seq = mr.read_uint32(state.tbl, s.walker_seen.at + E_SEQ)
			local new = (seq - s.walker_seq) % 4294967296
			if new > s.walker_new then
				log(('  REGROUP? %s was given %d new places by the game, %.1f s after the opening (%d in all so far)'):format(
					s.walker_seen.label, new - s.walker_new, (s.open_ticks or 0) * TICK_MS / 1000, new))
				s.walker_new = new
			end
		end
		if best then
			if s.through and s.through[best] then -- 085f: the candidate is one of the walkers that are through: the countdown runs
				s.quiet = s.quiet + 1
				if s.quiet >= HOLD_TICKS and not s.closing then start_closing(s, 'nobody is passing any more, ' .. s.through_text, nil, s.through) end
			else
				s.quiet = 0
			end
			s.open_ticks = (s.open_ticks or 0) + 1
			if s.lane > 0 and s.served and s.served[best] then -- (its heading stays its order while it crosses: look())
				diag.sw('inside')
				local ok, inside = pcall(still_inside, s, best)
				diag.sw('rest')
				if ok and inside then best.crossing_at = state.ticks end
			end
			if not RELEASE.on and not s.col_logged and s.columns_of then -- (a log line the release build does not keep)
				local t_cols = diag.t()
				local prev = diag.sw('columns')
				local ok, done = pcall(log_columns, s) -- only a log line: a failure must not switch the mod off
				diag.add('columns', t_cols)
				diag.sw(prev)
				s.col_logged = (not ok) or done
				if not ok then log('  COLUMNS line failed: ' .. tostring(done)) end
			end
			if not RELEASE.on and s.open_ticks == 15 then log(('  3 s after opening, %s: %s (the game says: moving %s, idle %s)'):format(s.label, moved_since(s), tostring(s.moving), tostring(s.idle))) end
		elseif s.lane > 0 then
			s.open_ticks = (s.open_ticks or 0) + 1
			diag.sw('inside')
			local crossing = not s.closing and crossing_walker(s, s.through)
			diag.sw('rest')
			if not s.closing and (crossing or (s.fire and state.ticks - s.fire.live <= TUNE.FIRE_GRACE)) then
				s.quiet = 0 -- a walker it opened for is still inside it
			else
				s.quiet = s.quiet + 1
				if s.quiet >= HOLD_TICKS and not s.closing then
					start_closing(s, s.fire and 'the line of fire is clear' or ('nobody is passing any more' .. (s.through and (', ' .. s.through_text) or '')), nil, s.through)
				end
			end
		end
		if s.lane > 0 and not RELEASE.on then pcall(FIRE.abort_watch, s) end -- (085q B4: log only)
	end
end

-- after an error in a unit: its lanes and columns shut, whatever state it was in (only the table is written)
local function force_closed(s)
	mr.write(state.tbl, s.at + E_PENDING, mr.uint32(0))
	mr.write(state.tbl, s.at + E_L, mr.uint32(0))
	-- (artillery: no E_DIRTY and no jobs here; moved crewmen stay on their lane places until the game's own 5 s test
	-- sends them back - this is the error path only)
	if not s.crewed then mr.write(state.tbl, s.at + E_DIRTY, mr.uint32(1)) end
	pcall(stop_columns, s)
	FIRE.reset_lanes(s)
	s.fire = nil
end

-- (log) a friendly walker whose middle is inside a unit that has no lanes open (run 36: an allied army was not passed
-- through, and the log said nothing about it):
-- once per pair and MISSED_KEEP looks, with the reason
function diag.missed()
	diag.run = (diag.run or 0) + 1
	diag.in_missed = true -- (085q B8: passing() counts its model reads for this scan apart)
	local ok, problem = pcall(diag.missed_scan)
	diag.in_missed = false
	if not ok then error(problem, 0) end
end

function diag.missed_scan()
	local logged, more = 0, 0
	if not RELEASE.on then -- (test build only: a unit that can_fly() called a non-flyer but that flies - look() never asks it - said once)
		for _, w in ipairs(state.units) do
			if w.may_fly == false and w.moving and not w.gone and not w.flyer_said and yes(w.unit, 'is_currently_flying') then
				w.flyer_said = true
				log(('  FLYER? %s: can_fly() said false but it flies'):format(w.label))
			end
		end
	end
	for _, w in ipairs(state.units) do
		if not w.gone and not w.ethereal and w.moving and w.x and w.men >= 1 and not w.busy and not (w.may_fly ~= false and yes(w.unit, 'is_currently_flying')) then -- (may_fly from look())
			for _, s in ipairs(state.units) do
				-- (not lords / heroes, not units in melee or routing; standing by the SETTLED rule counts)
				if s ~= w and not s.gone and not s.character and not s.ethereal and not s.busy and s.alliance == w.alliance and s.lane == 0 and (s.stands or not s.moving)
					and s.x and s.gb and s.half and (w.x - s.x) ^ 2 + (w.z - s.z) ^ 2 < (s.half + TUNE.MISSED_DEPTH) ^ 2 then
					if s.face_run ~= diag.run then s.face_run, s.fx, s.fz = diag.run, math.sin(math.rad(s.gb)), math.cos(math.rad(s.gb)) end
					local rx, rz = w.x - s.x, w.z - s.z
					local across, along = math.abs(rx * s.fz - rz * s.fx), math.abs(rx * s.fx + rz * s.fz)
					s.missed_said = s.missed_said or {}
					if across < s.half and along < TUNE.MISSED_DEPTH and state.ticks - (s.missed_said[w] or -100000) > TUNE.MISSED_KEEP then
						if logged >= TUNE.MISSED_LINES then
							more = more + 1
						else
							logged = logged + 1
							s.missed_said[w] = state.ticks
							local why
							if not s.stands then
								why = 'it does not stand: ' .. (s.why_not or '?')
							elseif not w.walks then
								why = 'the walker does not count as walking' .. (w.lane > 0 and ' (it makes way itself)' or '')
							elseif s.late and s.late[w] then
								why = 'left out: ' .. (s.late[w][7] == 'nolanes' and 'no lanes (no room)' or (s.late[w][7] == 'inside' and 'it was already inside when it began to stand')
									or 'too late for a lane as wide as its whole front')
							elseif select(2, passing(w, s)) == 'leaving' then
								why = "it walks away from it (its middle is past the standing unit's middle and it does not overlap it)"
							elseif not passing(w, s) then
								why = ('its way does not cross it as the mod sees it (heading from its %s, %.1f m to go, %.1f m across of %.1f)'):format(
									w.heading or '?', w.way or -1, math.abs((s.x - w.x) * w.dz - (s.z - w.z) * w.dx), s.half + w.half * 0.5)
							else
								why = 'it sees the walker' .. (s.plan_first == w and ' (its nearest walker)'
									or (big_walker(w) and ' (not its nearest walker; a big one)' or ' (not its nearest walker and not a big one: not planned for)'))
									.. ' but did not open: ' .. (s.no_lanes_why or 'no reason recorded')
							end
							log(('MISSED? %s is inside %s (%.1f m from its middle across, %.1f m along; it faces %.2f / %.2f) and no lanes are open: %s'):format(
								w.label, s.label, across, along, s.fx, s.fz, why) .. (RELEASE.on and '' or (' | ' .. FIRE.y_text(s, w))))
						end
					end
				end
			end
		end
	end
	if more > 0 then log(('MISSED? ... and %d more walkers inside units without lanes in this check'):format(more)) end
end

