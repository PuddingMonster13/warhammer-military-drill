-- the walker's lanes as cave 4 sees them: origin, a lane every q metres, lanes kl .. kh (centres at (k + 0.5) q)
local function column_frame(lanes)
	if lanes.one_column then return lanes.cox, lanes.coz, lanes.q, 0, 0 end
	return lanes[1], lanes[2], lanes.q or (lanes[5] * (1 + (lanes[9] or 0)) + lanes[6]), lanes.kl or -lanes[7], lanes.kh or (lanes[7] - 1)
end

-- the geometry of the walker's columns through lanes (also asked at planning time): the across span of the standing unit as it stands
-- with the lanes open (sl .. sh, the radii added), the outer strip, and the squeeze of the walker's files (its outermost files land
-- inside their lane). places: the standing unit's places. Returns sl, sh, strip, squeeze, or nil
function FIRE.col_geometry(s, w, lanes, radius, places)
	local ox, oz, q, kl, kh = column_frame(lanes)
	local sl, sh = nil, nil
	for key, p in pairs(places) do
		local x, z = place_of(lanes, p[1], p[3], key)
		local a = (x - ox) * lanes[3] + (z - oz) * lanes[4]
		if not sl or a < sl then sl = a end
		if not sh or a > sh then sh = a end
	end
	if not sl then return nil end
	local reach = model_radius(s) + radius + LANE_EXTRA
	sl, sh = sl - reach, sh + reach
	-- the walker's outermost files across (cut to what is pulled): a walker wider than the standing unit has files beyond the
	-- outermost strip, which cave 4 clamps into it with the same squeeze (run 51: demigryph files landed in the blocks) - so the
	-- squeeze is worked out from the farthest file of the outer strips: it must land inside its lane
	local strip = q
	local wl, wh = nil, nil
	local pok, wplaces = pcall(FIRE.places, w)
	for _, p in pairs(pok and wplaces or {}) do
		local a = (p[1] - ox) * lanes[3] + (p[3] - oz) * lanes[4]
		if not wl or a < wl then wl = a end
		if not wh or a > wh then wh = a end
	end
	if wl then strip = 2 * math.max(q / 2, math.min(wh, sh) - (kh + 0.5) * q, (kl + 0.5) * q - math.max(wl, sl)) end
	return sl, sh, strip, math.max(0, math.min(0.5, (lanes[6] - 2 * radius) / strip))
end

local stop_columns -- (defined below)

-- the walking unit forms columns (cave 4): its points are pulled into the lanes while they cross the standing unit.
-- A second value true: it forms them for another unit still (the caller may try again later)
local function start_columns(s, w, lanes, radius, gap)
	if lanes.narrow then return 'no columns (the walker was ordered narrow: the game forms its column)' end
	if lanes.vector then return 'no columns (the walker keeps its formation: one lane per file)' end
	if not state.columns or (lanes[8] ~= 0 and not lanes.one_column) then return 'no columns' .. (state.columns and ' (one lane: not needed)' or ' (cave 4 is off)') end
	local lo, hi = nil, nil
	local ok, places = true, s.stood
	if not places then ok, places = pcall(near_places, s) end
	for _, p in pairs(ok and places or {}) do
		local t = (p[1] - lanes[1]) * w.dx + (p[3] - lanes[2]) * w.dz
		if not lo or t < lo then lo = t end
		if not hi or t > hi then hi = t end
	end
	if not lo then return 'no columns (standing unit not readable)' end
	if w.columns_for and w.columns_for ~= s then
		-- its columns are for another unit (the other line of two): handed over once at most a quarter of its bodies are
		-- still inside that unit's zone, else it meets this unit in its full formation. Bodies that have not reached the
		-- zone yet do not count when this unit is the nearer one (it takes over from the farther line that opened first)
		-- but do when it is the farther one (it waits until the walker is through the nearer line)
		local o = w.columns_for
		local refusal = 'no columns (the walker forms them for another unit)'
		local zone = o.col_zone
		local bok, bodies = pcall(bodies_of, w)
		if not zone or not bok or #bodies == 0 then return refusal, true end
		local nearer = (s.x - zone[1]) * zone[3] + (s.z - zone[2]) * zone[4] < zone[5] - COLUMN_POST
		local r, inside = (model_radius(w)), 0
		for _, b in ipairs(bodies) do
			local t = (b[1] - zone[1]) * zone[3] + (b[2] - zone[2]) * zone[4]
			if t - r <= zone[5] and (t >= zone[6] - r or not nearer) then inside = inside + 1 end
		end
		if inside * 4 > #bodies then return refusal, true end
		stop_columns(o)
		if nearer and o.lane > 0 and not o.closing then o.columns_wait = { w = w, radius = zone[7] } end -- (the farther line takes them back behind this one)
		log(("  COLUMNS %s: %s hands the walker's columns over to %s (%d of %d of its bodies still in its zone)"):format(w.label, o.label, s.label, inside, #bodies))
	end
	-- across the way: only the walker's points in front of the standing unit (as it stands with its lanes open) are
	-- pulled; files that pass beside it keep their places
	local sl, sh, strip, squeeze = FIRE.col_geometry(s, w, lanes, radius, ok and places or {})
	if not sl then return 'no columns (standing unit not readable)' end
	local ox, oz, q, kl, kh = column_frame(lanes)
	local outer = (lanes[7] - 0.5) * q -- the centre of the outermost lane
	local step = math.max(q / 2, w.half - outer) -- the widest sideways step of a walker model into its lane
	-- the walker starts forming its columns together with the split (not earlier: run 14, the walker's formation changed
	-- before the standing unit split): from where its front is now
	local t0 = lo - math.max(COLUMN_LEAD, gap or (COLUMN_LEAD + w.speed * FIRE.open_margin(w) + step))
	local t1 = hi + COLUMN_POST
	put_float(w.at + EW.OX, ox)
	put_float(w.at + EW.OZ, oz)
	put_float(w.at + EW.AX, lanes[3])
	put_float(w.at + EW.AZ, lanes[4])
	put_float(w.at + EW.BX, w.dx)
	put_float(w.at + EW.BZ, w.dz)
	put_float(w.at + EW.T0, t0)
	put_float(w.at + EW.T1, t1)
	put_float(w.at + EW.C, squeeze)
	put_float(w.at + EW.LAG, COLUMN_LAG)
	put_float(w.at + EW.MIN, COLUMN_MIN_AHEAD)
	put_float(w.at + EW.SL, sl)
	put_float(w.at + EW.SH, sh)
	mr.write(state.tbl, w.at + EW.KL, s32(kl)) -- -N (small-number bytes: see float_bytes)
	mr.write(state.tbl, w.at + EW.KH, mr.uint32(kh))
	put_float(w.at + E_WQ, q) -- last: this switches the columns on
	if not state.walker_checked then
		state.walker_checked = true
		log(('  walker fields read back: origin %s / %s (wrote %.2f / %.2f), across %s / %s (wrote %.2f / %.2f), lanes k %d .. %d'):format(
			tostring(mr.read_float(state.tbl, w.at + EW.OX)), tostring(mr.read_float(state.tbl, w.at + EW.OZ)), lanes[1], lanes[2],
			tostring(mr.read_float(state.tbl, w.at + EW.AX)), tostring(mr.read_float(state.tbl, w.at + EW.AZ)), lanes[3], lanes[4],
			signed_word(mr.read(state.tbl, w.at + EW.KL, 4)), mr.read_uint32(state.tbl, w.at + EW.KH)))
	end
	w.columns_for, s.columns_of = s, w
	local sok, shape = pcall(near_places, w) -- the shape it had before the columns (the shape check)
	w.shape_base = sok and shape or nil
	s.col_zone = { lanes[1], lanes[2], w.dx, w.dz, t1, t0, radius } -- the zone it wrote (t along the walker's way from the origin)
	return ('columns: %d columns every %.1f m, files squeezed to %.0f %% of their strip (outer strip %.1f m%s), from %.1f m before to %.1f m behind the standing unit, %.1f .. %.1f m across (beside it: free)'):format(
		kh - kl + 1, q, squeeze * 100, strip, lanes.wsp and (', files %.1f m apart across -> %.1f m, a model needs %.1f m'):format(lanes.wsp, lanes.wsp * squeeze, 2 * radius) or '', lo - t0, t1 - hi, sl, sh)
end

function stop_columns(s)
	s.col_zone = nil
	local w = s.columns_of
	if w and w.columns_for == s and not w.gone then -- (085o: not a walker that dropped out: retire switched its columns off)
		mr.write(state.tbl, w.at + E_WQ, mr.uint32(0))
		w.cols_off_at, w.cols_off_for = state.ticks, s.label
		w.columns_for = nil
	end
	s.columns_of = nil
end

-- the lanes of s as far as step k of s.steps: lane width and closing up grow with the steps
local function step_lanes(s, k)
	local f = math.min(1, k / s.steps)
	local cur = {}
	for i, v in pairs(s.lanes) do cur[i] = v end
	local from = s.lanes.from
	if from then
		local dl = from[1] + (-s.lanes[8] * s.lanes[6] - from[1]) * f
		local dr = from[2] + ((1 + s.lanes[8]) * s.lanes[6] - from[2]) * f
		cur[6], cur[8], cur[9] = dl + dr, -dl / (dl + dr), from[3] + ((s.lanes[9] or 0) - from[3]) * f
	else
		cur[6], cur[9] = s.lanes[6] * f, (s.lanes[9] or 0) * f
	end
	cur.lay_f = f -- (085i: the layout's correction grows with the steps)
	return cur
end

-- the probe of the split's pace: before every further step, how far the models of s have come of what was planned. Its
-- next split is planned at the pace it showed; one that is behind finishes at a run now.
local function check_pace(s)
	if not s.stood or not s.shift or s.steps <= 1 or not s.sent_jobs then return end -- (not sent: nothing to measure)
	local planned = s.shift * s.step / s.steps -- where its farthest model should be by now
	if planned < 0.5 then return end
	local ok, now = pcall(model_places, s)
	if not ok then return end
	local farthest = 0
	for key, old in pairs(s.stood) do
		local new = now[key]
		if new then farthest = math.max(farthest, math.sqrt((new[1] - old[1]) ^ 2 + (new[3] - old[3]) ^ 2)) end
	end
	local ratio = math.max(0.2, math.min(1.5, farthest / planned))
	s.pace = math.max(0.5, math.min(1.5, (s.pace or 1) * (1 + ratio) / 2))
	if ratio < TUNE.PACE_BEHIND then
		log(('  HURRY %s: its models came %.1f of %.1f m by step %d of %d: the rest at once'):format(s.label, farthest, planned, s.step, s.steps))
		s.step = s.steps - 1 -- next_step makes the last one
	end
end

local function next_step(s, no_pace, prev)
	if not no_pace then pcall(check_pace, s) end
	s.step = s.step + 1
	local cur = step_lanes(s, s.step)
	put_float(s.at + E_G, cur[9] or 0)
	put_float(s.at + E_L, cur.art and 0 or cur[6]) -- artillery: its machines stay, the game's own places are left alone
	put_float(s.at + E_BIAS, cur[8])
	if not cur.art and not (prev and TUNE.FIRE_GAP_DIRTY == 0) then mr.write(state.tbl, s.at + E_DIRTY, mr.uint32(1)) end -- (a gap update: not, see TUNE.FIRE_GAP_DIRTY)
	s.step_at = state.game_seconds
	return send_stations(s, cur, 0, prev)
end

-- guard mode, and the room inside the outline is less than the planned lanes need: a walker of columns (lanes.wf files known) gets
-- ONE lane centred on its way, as wide as the free room, instead of narrower lanes whose columns keep their files and pile up (run 51:
-- two lanes of 1.8 - 2.9 m, every walker piled up). The room is worked out again for the one lane (make_room); the planned timing and
-- steps stay: the farthest model goes at most half the lanes' total, never more than the planned shift, so the split is not later than
-- planned. Works on `lanes` in place. Returns the room text, or nil and why when not even one file fits or the column would be
-- GUARD_DEPTH_MAX times as deep as the walker's ranks (the walker then goes round as in the game).
-- 085k: the minimum files rule: a walker of a kind in TUNE.NARROW_MIN_KINDS of more than TUNE.NARROW_MIN_MODELS bodies is never narrowed / squeezed into a column
-- under TUNE.NARROW_MIN_FILES files (nb: the bodies counted; w.men counts the bodies of cav / mc / inf too, stragglers outside near_unit included)
function FIRE.min_rule(w, nb)
	return TUNE.NARROW_MIN_KINDS[w.kind] == true and math.max(nb or 0, w.men or 0) > TUNE.NARROW_MIN_MODELS
end

function FIRE.guard_one_lane(s, w, lanes)
	local r = model_radius(w)
	local least = 2 * r + LANE_EXTRA
	local files, spacing = lanes.wf, lanes.wsp
	local two = lanes[8] == 0 -- (2n lanes now; else the walker already has one column's lane)
	local cx, cz = lanes[1], lanes[2] -- where the walker's line crosses the standing unit
	if not two then cx, cz = lanes.cox + lanes[3] * lanes.q / 2, lanes.coz + lanes[4] * lanes.q / 2 end
	local one = FIRE.one_lane(cx, cz, lanes[3], lanes[4], two and lanes[6] * lanes[7] * 2 or lanes[6])
	one.one_column, one.wf, one.wsp = true, files, spacing
	local ok, text = pcall(make_room, s, w, one) -- fresh, for one lane: it needs half its width on each side
	if not ok then return nil, 'room for one lane not readable' end -- (085e G2: it used to count as success and open lanes one file wide)
	local avail = math.min(one[6], one.narrow_to or one[6])
	if avail < least - 0.05 then return nil, ('needs %.1f m for one file, has %.1f m'):format(least, avail) end
	local per = math.floor((avail - least) / spacing + 1e-6) + 1
	if per < TUNE.NARROW_MIN_FILES and FIRE.min_rule(w, files) then -- 085k: the normal lanes instead of a column under 4 files
		return nil, ('guard mode: fewer than %d files fit (minimum files rule) -> normal lanes'):format(TUNE.NARROW_MIN_FILES)
	end
	local deep = math.ceil(files / per - 1e-9)
	if deep > TUNE.GUARD_DEPTH_MAX then
		return nil, ('needs %.1f m for a column of %d files, has %.1f m: %d files per column would make it %d times as deep as the walker, at most %.1f'):format(
			(files - 1) * spacing + least, files, avail, per, deep, TUNE.GUARD_DEPTH_MAX)
	end
	local width = math.min(avail, (files - 1) * spacing + least, LANE_MAX)
	one[6] = width
	one.q = math.max(width, 2 * w.half)
	one.cox, one.coz = cx - lanes[3] * one.q / 2, cz - lanes[4] * one.q / 2
	ok, text = pcall(make_room, s, w, one) -- once more with the lane it gets: closing up and the split point S0
	if not ok then one[9], one[10], text = 0, 50000, 'beside it: not readable (' .. tostring(text) .. ')' end
	w.formation = ('guard mode: walker %d files, %.1f m apart -> ONE column %d files wide (%d times its depth)'):format(files, spacing, math.min(files, per), deep)
	for k in pairs(lanes) do lanes[k] = nil end
	for k, v in pairs(one) do lanes[k] = v end
	return ('%s; GUARD MODE: ONE lane of %.1f m instead of %s (the room inside its outline)'):format(text, width, two and 'narrower lanes' or 'a wider one')
end

-- the lanes of s open: their numbers go into the table, the first step is sent (the common core of the lanes for a walker and
-- for the line of fire; a field of FIRE because the main chunk is near the 200 locals of the game's Lua). w only gives the
-- direction the room beside s is worked out for. Returns the jobs sent, the template (or why not) and the text about the room.
function FIRE.begin_lanes(s, w, lanes, steps, step_time)
	local lane = lanes[6]
	s.narrow_memo = nil -- (the kept narrowing refusal of NARROW.plan ends with the opening)
	s.guard_now = FIRE.guard_of(s) -- (guard mode: read once, at the opening; the per-look cached read)
	local t_room = diag.t()
	local prev_sw = diag.sw('plans')
	local room_ok, room = pcall(make_room, s, w, lanes) -- fresh: where the units beside it stand now
	diag.add('plans', t_room)
	diag.sw(prev_sw)
	if not room_ok then lanes[9], lanes[10], room = 0, lanes[8] ~= 0 and 50000 or 0, 'beside it: not readable (' .. tostring(room) .. ')' end
	-- 085f (F3): guard mode and no room inside the outline: the guard limit is dropped for this opening, the normal lanes open (the room afresh)
	local function unguard(why)
		s.guard_now, s.guard_dropped = false, why
		room_ok, room = pcall(make_room, s, w, lanes)
		if not room_ok then lanes[9], lanes[10], room = 0, lanes[8] ~= 0 and 50000 or 0, 'beside it: not readable (' .. tostring(room) .. ')' end
		room = ('GUARD MODE: no room inside the outline of %s for %s (%s) - normal lanes instead; %s'):format(s.label, w.label, why, tostring(room))
	end
	if room_ok and lanes.narrow and lanes.narrow_to and lanes.narrow_to < lanes[6] - 0.05 then
		local why = ('needs %.1f m for the narrowed column, has %.1f m'):format(lanes[6], lanes.narrow_to) -- (085e: the column is already as narrow as ordered)
		if not s.guard_now then return nil, why end
		unguard(why)
	end
	if room_ok and s.guard_now and lanes.wf and not w.gone and not lanes.vector and not lanes.art and lanes.narrow_to and lanes.narrow_to < lanes[6] - 0.05 then
		local text, why = FIRE.guard_one_lane(s, w, lanes)
		if text then
			room, lane = text, lanes[6]
		else
			unguard(why)
		end
	end
	if room_ok and lanes.narrow_to and not w.gone and not lanes.vector and not lanes.art and lanes.narrow_to < lanes[6] - 0.05 then
		-- guard mode and not enough room inside the outline: narrower lanes, never below one file of the walker
		local least = 2 * (model_radius(w)) + LANE_EXTRA
		local nl = math.max(lanes.narrow_to, least)
		if nl < lanes[6] - 0.05 then
			room = room .. ('; lanes narrowed from %.1f to %.1f m%s'):format(lanes[6], nl, nl > lanes.narrow_to + 0.05 and ' (one walker file at least)' or '')
			lanes[6], lane = nl, nl
		end
	end
	-- lanes per file (and lanes of their own) lie where the walker's files cross: closing up (G < 0) would draw them
	-- inwards, so the blocks get wider by as much (the period P (1 + G) + L stays)
	if lanes.vector and (lanes[9] or 0) < 0 then lanes[5] = lanes[5] / (1 + lanes[9]) end
	-- 085i: the layout once more for the lanes as they are now (narrowed, one lane, ...): the blocks that the closing up cramps get extra ranks
	local made_note = lanes.lay_note
	local lok, lerr = pcall(function() return FIRE.layout(s, lanes, near_places(s)) end)
	if not lok then lanes.layout, lanes.lay_note, lanes.lay_move = nil, nil, nil log(('  (layout of %s: %s)'):format(s.label, tostring(lerr))) end
	if lanes.lay_note then
		if lanes.lay_note ~= made_note then room = room .. '; LAYOUT (final lanes): ' .. lanes.lay_note end
		if lanes.lay_oblique then log(('LAYOUT OBLIQUE %s for %s: the walker comes %.0f deg off the depth axis of the standing unit (limit %d); the ranks grow along the lanes, the outline is checked in the unit axes'):format(s.label, w.label, lanes.lay_oblique, TUNE.LAY_OBLIQUE)) end
	end
	-- 085m (log only): the final plan goes beyond TUNE.OUT_SHARE_MAX at the sides / in depth, or the flank share (across extent, G3) would be smaller
	if room_ok and not lanes.art then
		local so = s.guard_now and 0 or (lanes.over or 0) -- (guard mode narrows its lanes instead)
		local vo = lanes.lay_beyond and (lanes.lay_beyond + math.min(lanes.vfront or 0, lanes.vback or 0) - TUNE.OUT_SHARE_MAX * (lanes.vdepth or 0)) or 0
		-- (flank: the angle as FIRE.layout works it out, also when it laid nothing out; the limit from the across extent against the real step-out)
		local fl, ang = nil, nil
		if s.gb and lanes[3] and lanes.across and not s.guard_now then
			local fx, fz = math.sin(math.rad(s.gb)), math.cos(math.rad(s.gb))
			ang = math.deg(math.acos(math.min(1, math.abs(lanes[4] * fx - lanes[3] * fz))))
			if ang > TUNE.LAY_OBLIQUE then fl = (lanes.share or TUNE.OUT_SHARE) * lanes.across end
		end
		if fl and (lanes.sout or 0) <= fl + 0.05 then fl = nil end
		if so > 0.05 or vo > 0.05 or fl then
			log(('WOULD REFUSE %s for %s: s %.1f v %.1f'):format(s.label, w.label, so, math.max(0, vo)) .. (fl and (' flank %.1f/%.1f'):format(fl, lanes.sout) or ''))
		end
	end
	s.goal = { s.gx, s.gz, s.gw }
	s.open_xz, s.marched = { s.x, s.z }, nil -- (085q A3: where it stood when the lanes opened: look() tests the march-off against it)
	FIRE.write_frame(s, lanes)
	s.lane, s.lanes, s.quiet, s.open_ticks, s.col_logged, s.widened_for, s.widen_said, s.served, s.closing, s.parked = lane, lanes, 0, 0, false, {}, {}, {}, nil, nil
	s.steps, s.step, s.step_time, s.shift = steps or 1, 0, step_time or 0, farthest_shift(lanes)
	s.opened_at, s.columns_wait, s.near_walkers, s.lanes_full, s.half_closed, s.half_off = state.ticks, nil, nil, nil, nil, nil
	local ok, stood = pcall(near_places, s)
	s.stood = ok and stood or {}
	s.in_memo, s.pf_memo = nil, nil -- (O7: the memos of still_inside / passed_frac hold for the stood places they were made with)
	mr.write(state.tbl, s.at + E_WAIT, mr.uint32(waits(s, WAIT_TICKS))) -- cave 1 uses it for the game's own handing out
	-- step 1 now (the game's own handing out of places uses the lanes as far as the current step); the next steps
	-- follow every step_time seconds (update)
	s.step = 1
	local first = step_lanes(s, 1)
	put_float(s.at + E_G, first[9] or 0)
	put_float(s.at + E_L, lanes.art and 0 or first[6]) -- this opens the lanes for the game's own handing out of places
	if not lanes.art then mr.write(state.tbl, s.at + E_DIRTY, mr.uint32(1)) end -- (artillery: its own places stay)
	s.step_at, s.crew_post = state.game_seconds, state.game_seconds
	local sent, tpl = send_stations(s, first, waits(s, WAIT_TICKS)) -- and this sends every model to its first step now
	s.sent_jobs = sent > 0
	return sent, tpl, room
end

local function open_lanes(s, w, lanes, radius, carried, t_contact, t_split, gap, speed, s_speed, steps, step_time)
	local ax, az, lane = lanes[3], lanes[4], lanes[6]
	local sent, tpl, room = FIRE.begin_lanes(s, w, lanes, steps, step_time)
	if not sent then -- (085f: a guard-mode refusal opens normal lanes in begin_lanes) no lanes for this walker; it is left out (as a late one) and goes round as in the game
		s.late = s.late or {}
		s.late[w] = { w.order_at, s.gx, s.gz, math.sqrt((w.x - s.x) ^ 2 + (w.z - s.z) ^ 2), w.gx, w.gz, 'nolanes' }
		log(('no lanes: %s could not open for %s (%s) - it walks round as in the game'):format(s.label, w.label, tostring(tpl)))
		return false
	end
	lane = lanes[6] -- (the real width: guard one-lane / narrowed)
	-- the walker may be given new places by the game while it passes (a regroup that undoes the columns). Cave 1 counts
	-- every place the game hands out in a listed unit (E_SEQ): noted now, compared later
	s.walker_seen, s.walker_seq, s.walker_new = w, mr.read_uint32(state.tbl, w.at + E_SEQ), 0
	local t_cols = diag.t()
	local prev_sw = diag.sw('columns')
	local columns, busy = start_columns(s, w, lanes, radius, gap) -- the walker forms its columns from now on
	diag.add('columns', t_cols)
	diag.sw(prev_sw)
	if busy then s.columns_wait = { w = w, radius = radius } end -- (serve tries again once it is through the other unit)
	if (lanes[8] == 0 or lanes.vector or lanes.one_column or lanes.one_body or lanes.narrow) and w.formation then columns = w.formation .. '; ' .. columns end
	columns = columns .. ('; split in %d steps of %.1f m, one every %.1f s; walker heading from its %s; %s'):format(s.steps, s.shift / s.steps, s.step_time, tostring(w.heading), LEAD.note(s))
	if lanes.vector and not lanes.whole_front and not lanes.art then
		-- : the room of the lanes per file, as n_note says it for columns (make_room closes the standing unit up, at most MAX_CLOSE_UP)
		local need, out_max, g = (lanes[7] or 0) * lanes[6], TUNE.OUT_SHARE * 2 * (s.half or 0), lanes[9] or 0
		if s.guard_now then out_max = math.min(out_max, TUNE.GUARD_OUT) end
		local over = need + g * (s.half or 0) - out_max -- (what still sticks out of the outline after closing up)
		columns = columns .. ('; room: need %.1f m per side vs %.1f m out + closing up %.0f %%%s'):format(need, out_max, -g * 100,
			(g <= -MAX_CLOSE_UP + 1e-6 and over > 0.05) and ('; room clamped by %.1f m'):format(over) or '')
	end
	if s.open_note then columns = columns .. '; ' .. s.open_note end
	if not RELEASE.on then -- (085q B1: a negative front gap at the opening - what the corridor test says; B5: the height of both)
		if gap and gap < 0 then columns = columns .. '; ' .. FIRE.neg_gap_note(s, w, gap) end
		columns = columns .. '; ' .. FIRE.y_text(s, w)
	end
	state.opened = state.opened + 1
	log(('OPEN  %s makes way for %s (%d models, radius %.2f%s): %s of %.1f m, across (%.2f, %.2f) | timing: fronts %.1f m apart, walker %.1f m/s -> contact in %.1f s; split takes %.1f s (models walk %.1f m/s) | standing unit: ordered bearing %.1f, front %.0f m wide, %d men, %s; %s%s | %s'):format(
		s.label, w.label, w.men, radius, carried and (', carried by a body of radius %.2f'):format(carried) or '',
		lanes.art and ('the gaps of its %d machines (the crews beside them step in to them): %d lanes every %.1f m, %s'):format(lanes.machines, lanes.kh - lanes.kl + 1, lanes.q,
			lanes[6] < lanes.wanted - 0.05 and ('the columns narrowed from %.1f m to lanes'):format(lanes.wanted) .. (lanes[6] < 2 * radius + LANE_EXTRA - 0.05 and ' (one file squeezed, no margins)' or '') or 'lanes')
			or (lanes[8] ~= 0 and 'ONE lane' or ('%d blocks of %.1f m, %d lanes'):format(2 * lanes[7] + 1, lanes[5], 2 * lanes[7])), lane, ax, az,
		gap or -1, speed or -1, t_contact or -1, t_split or -1, s_speed or -1, s.gb, s.half * 2, s.men, room,
		sent > 0 and ('%d models sent at once (facing word %d, kind source %d / %d / %d, extra %d)'):format(sent, tpl.facing, tpl.c63, tpl.c5c, tpl.k2c, tpl.d24)
			or (type(tpl) == 'table' and 'nobody had to move' or ('NOT sent at once: ' .. tostring(tpl) .. ' (the lanes open when the game next hands out places)')),
		(s.via_mount or 0) > 0 and (', %d of them through their mounts'):format(s.via_mount) or '', columns))
	log('  jobs for the models ' .. table.concat(s.job_models or {}, ' '))
	return true
end

local function close_lanes(s, why)
	local marched = s.marched -- (085q A3: it marched off with its lanes open, m: nobody is sent back, its pairs end)
	if marched then pcall(GHOST.PASS.drop_stander, s, 'the standing unit marched off') end
	if s.why_not == 'it was given another order' then s.order_close_at = state.ticks end -- (085q A2: FIRE.fast_stands waits TUNE.ORDER_QUIET s)
	local moved = RELEASE.quiet(2) and 'not measured (release)' or moved_since(s) -- (the CLOSE line is kept at level 2 only)
	local other, stood = (s.fire and s.fire.g.label) or (s.walker_seen and s.walker_seen.label) or '?', s.stood -- (for the shape check)
	mr.write(state.tbl, s.at + E_PENDING, mr.uint32(0)) -- jobs still waiting (a crew's repeated ones) are void
	mr.write(state.tbl, s.at + E_L, mr.uint32(0))
	mr.write(state.tbl, s.at + CN.E_NPLACES, mr.uint32(0)) -- 085i: the layout table is off
	-- artillery: the game's places are never handed out anew (after a teleport its crew walked away from the guns when the
	-- closing had the game hand them out again; build57 left them alone only when nobody had been moved, but the crews
	-- step in to their machines at nearly every opening)
	local touched = s.crew_moved and next(s.crew_moved) ~= nil
	if not s.crewed then mr.write(state.tbl, s.at + E_DIRTY, mr.uint32(1)) end
	stop_columns(s)
	local sent, problem = 0, nil
	-- back to the places noted at the opening; the moved crewmen of artillery beside their machines as they stand now,
	-- also when it closes because it SHOT (artillery fires while its lanes are open; without E_DIRTY its crewmen would
	-- stay on their lane places until the game's own 5 s test) - not after a new order, melee, routing
	local shot = s.crewed and touched and not s.moving and not s.busy and state.ticks - s.shot_at <= SHOT_TICKS
	if (s.stands or shot) and (touched or not s.crewed) and not marched then sent, problem = send_stations(s, nil, waits(s, CLOSE_WAIT_TICKS)) end
	if s.crewed and touched and not (s.stands or shot) then problem = 'it no longer stands: ' .. (s.why_not or '?') end
	-- a walker that parked inside s (its order ended there) gets its places handed out anew too, so that both units re-form (not
	-- one that fights, has a crew or lanes of its own)
	for w in pairs(s.parked or {}) do
		if not w.gone and not w.walks and not w.busy and not w.crewed and w.lane == 0 then
			mr.write(state.tbl, w.at + E_DIRTY, mr.uint32(1))
			log(('  %s parked inside %s: its places are handed out anew too, both units re-form'):format(w.label, s.label))
		end
	end
	local regroup = s.walker_seen and ('; the walker was given %d places by the game meanwhile'):format(s.walker_new or 0) or ''
	FIRE.reset_lanes(s)
	local closed = s.fire and 'FIRE CLOSE' or 'CLOSE'
	s.fire = nil
	diag.shape_arm(s, 'stander', other, why, stood)
	log(('%s %s (%s); open for %.1f s; %s%s; %s'):format(closed, s.label, why, (s.open_ticks or 0) * TICK_MS / 1000, moved, regroup,
		s.crewed and ((sent > 0 and (sent .. ' crewmen sent back beside their machines') or (touched and ('no crewman sent back' .. (type(problem) == 'string' and (' (' .. problem .. ')') or ''))
			or 'no crewman was moved')) .. ': the game\'s places are left alone') or (sent > 0 and (sent .. ' models sent back at once') or (marched and 'nobody sent back' or ('not sent back at once' .. (type(problem) == 'string' and (': ' .. problem) or ''))))))
end

-- the band across the lanes (x * ax + z * az) that walker w sweeps while it crosses the standing unit (places: its
-- models): its bodies as they are now, carried along their way through the unit's depth (lanes placed where the walkers
-- were when the lanes opened missed a walker drifting 2 deg over 20 m), its radius added. Returns lo, hi, or nil and
-- why
local function band_of(s, w, ax, az, places)
	local dx1, dz1 = az, -ax -- along the lanes
	local tmin, tmax = nil, nil
	for _, q in pairs(places) do
		local t = q[1] * dx1 + q[3] * dz1
		if not tmin or t < tmin then tmin = t end
		if not tmax or t > tmax then tmax = t end
	end
	if not tmin then return nil, 'the standing unit cannot be read' end
	if not w.dx then return nil, 'its way is not known' end
	local k = w.dx * ax + w.dz * az -- across the lanes per metre of its way
	local k1 = w.dx * dx1 + w.dz * dz1 -- along them
	if math.abs(k1) < 0.25 then return nil, 'it walks nearly square across the lanes' end
	local ok, bodies = pcall(bodies_of, w)
	if not ok or #bodies == 0 then return nil, 'its bodies cannot be read' end
	local reach = model_radius(s)
	local list = {}
	for _, b in ipairs(bodies) do
		local tb = b[1] * dx1 + b[2] * dz1
		local u0, u1 = (tmin - reach - tb) / k1, (tmax + reach - tb) / k1
		if u0 > u1 then u0, u1 = u1, u0 end
		if u1 > 0 then list[#list + 1] = { b[1] * ax + b[2] * az, math.max(0, u0), u1 } end
	end
	local lo, hi = sweep(list, k, model_radius(w) / math.abs(k1))
	if not lo then return nil, 'already through' end
	return lo, hi
end

-- lanes of their own for single-body walkers side by side (all walking along the lanes, within 15 deg), evenly spaced
-- and far enough apart for a standing block between them: like the lanes per file of one big walker. Each lane holds
-- the band its walker sweeps (band_of); walkers whose bands overlap (one behind the other) share a lane. Up to
-- TUNE.OWN_MAX lanes. Returns the new lanes, or nil (then the one wide lane stays)
local function own_lanes(s, lanes, walkers, places)
	local ax, az = lanes[3], lanes[4]
	local bands = {}
	for _, w in ipairs(walkers) do
		if not w.dx or math.abs(w.dx * ax + w.dz * az) > 0.26 then return nil end
		local ok, bodies = pcall(bodies_of, w)
		if not ok or #bodies ~= 1 then return nil end
		local lo, hi = band_of(s, w, ax, az, places)
		if not lo then return nil end
		bands[#bands + 1] = { lo, hi }
	end
	table.sort(bands, function(a, b) return a[1] < b[1] end)
	local files = {}
	for _, b in ipairs(bands) do
		local last = files[#files]
		if last and b[1] < last[2] + LANE_EXTRA then last[2] = math.max(last[2], b[2]) else files[#files + 1] = { b[1], b[2] } end
	end
	local n = #files
	if n < 2 or n > TUNE.OWN_MAX then return nil end
	local lane, centres = 0, {}
	for i, f in ipairs(files) do
		centres[i] = (f[1] + f[2]) / 2
		lane = math.max(lane, f[2] - f[1] + LANE_EXTRA)
	end
	if lane > LANE_MAX then return nil end
	lane = math.max(LANE_MIN, lane)
	local spacing = (centres[n] - centres[1]) / (n - 1)
	for i = 2, n do
		if math.abs(centres[i] - centres[i - 1] - spacing) > GUN_GAP_SLACK * spacing then return nil end
	end
	local block = spacing - lane
	if block < 2 * model_radius(s) + 0.2 then return nil end
	-- the middle of the lanes, on the line through the split point along the lanes
	local px, pz = lanes[1] + ax * 50000, lanes[2] + az * 50000
	local mid = (centres[1] + centres[n]) / 2 - (px * ax + pz * az)
	local ox, oz = px + ax * mid, pz + az * mid
	if n % 2 == 1 then ox, oz = ox - ax * spacing / 2, oz - az * spacing / 2 end
	local own = { ox, oz, ax, az, block, lane, math.ceil(n / 2), 0 }
	own.vector, own.walkers, own.files = true, #walkers, n
	return own
end

-- a further walker while lanes of their own are open: does it fit one of them? (they do not grow)
local function fits_own(s, lanes, w)
	if not big_walker(w) then return 'not a big walker', true end
	local lo, hi = band_of(s, w, lanes[3], lanes[4], s.stood or near_places(s))
	if not lo then return hi, false end
	local q = lanes[5] * (1 + (lanes[9] or 0)) + lanes[6]
	local a = lanes[1] * lanes[3] + lanes[2] * lanes[4]
	local k = math.max(-lanes[7], math.min(lanes[7] - 1, math.floor(((lo + hi) / 2 - a) / q)))
	local c = a + (k + 0.5) * q
	if lo >= c - lanes[6] / 2 - 0.05 and hi <= c + lanes[6] / 2 + 0.05 then
		s.served[w] = true
		GHOST.PASS.want(s, w) -- (085l: the pair ghost for this pass)
		return 'it fits one of the lanes of their own'
	end
	return 'it fits none of the lanes of their own (they stay as they are)'
end

-- how far the gap of these lanes (one lane around a split) has to reach to hold walker w as well, for the places of the
-- standing unit given (several big units through one standing unit, also at an angle). Only one lane around a split
-- grows (single bodies, one wide lane); lanes per file, infantry columns and artillery gaps stay. Returns nl, nr and {
-- k, radius, dl, dr } (for the log); or nil and why, plus true when that is final (not one lane, not a big walker, too
-- wide); 'fits' / 'beside' / 'through' are looked at again (the walker may turn).
local function widen_plan(s, lanes, w, places)
	-- 085h: a walker that was narrowed and is not (any more: forgotten, the AI's own order, the game did not take it) drives wide into the ONE narrow lane: the lane grows (0.8's safety net)
	local stuck = NARROW.stuck(s, w)
	if not stuck and not big_walker(w) then return nil, 'not a big walker: it goes through the lanes as they are', true end
	if lanes.narrow and not stuck then return nil, 'the lane is narrowed for another walker: it goes through the lanes as they are', true end
	if lanes.art or lanes.one_column or lanes[8] == 0 then return nil, 'its lanes are not one lane around a split', true end
	local ax, az = lanes[3], lanes[4]
	local px, pz = lanes[1] + ax * 50000, lanes[2] + az * 50000 -- the split point
	local radius = model_radius(w)
	-- the standing unit across the lanes (smin .. smax) and along them (tmin .. tmax)
	local dx1, dz1 = az, -ax -- along the lanes: the first walker's way
	local smin, smax, tmin, tmax = nil, nil, nil, nil
	for _, q in pairs(places) do
		local a, t = (q[1] - px) * ax + (q[3] - pz) * az, (q[1] - px) * dx1 + (q[3] - pz) * dz1
		if not smin or a < smin then smin = a end
		if not smax or a > smax then smax = a end
		if not tmin or t < tmin then tmin = t end
		if not tmax or t > tmax then tmax = t end
	end
	if not smin then return nil, 'the standing unit cannot be read' end
	local k = w.dx * ax + w.dz * az -- across the lanes per metre of its way
	local k1 = w.dx * dx1 + w.dz * dz1 -- along them per metre
	if math.abs(k1) < 0.25 then return nil, 'it walks nearly square across the lanes (no lane along them can hold it)' end
	local ok, bodies = pcall(bodies_of, w)
	if not ok or #bodies == 0 then return nil, 'its bodies cannot be read' end
	-- each body: the stretch u0 .. u1 of its way that lies within the depth of the standing unit (its models' reach
	-- added), and only what is still ahead of it
	local reach = model_radius(s)
	local list = {}
	for _, b in ipairs(bodies) do
		local tb = (b[1] - px) * dx1 + (b[2] - pz) * dz1
		local u0, u1 = (tmin - reach - tb) / k1, (tmax + reach - tb) / k1
		if u0 > u1 then u0, u1 = u1, u0 end
		if u1 > 0 then list[#list + 1] = { (b[1] - px) * ax + (b[2] - pz) * az, math.max(0, u0), u1 } end
	end
	-- at an angle its band is wider across the lanes: radius / cos
	local lo, hi = sweep(list, k, radius / math.abs(k1))
	if not lo then return nil, 'already through' end
	if lo > smax + reach or hi < smin - reach then return nil, 'it passes beside it' end
	local dl, dr = -lanes[8] * lanes[6], (1 + lanes[8]) * lanes[6]
	local nl, nr = widen(dl, dr, lo, hi, LANE_EXTRA / 2, stuck and 1e9 or LANE_WIDE_MAX)
	if nl and stuck and nl + nr > LANE_WIDE_MAX then -- : a stuck walker wider than the most gets the most
		local f = LANE_WIDE_MAX / (nl + nr)
		nl, nr = nl * f, nr * f
	end
	if not nl then
		if nr == 'fits' then return nil, 'it fits the open lane' end
		return nil, nr, true
	end
	return nl, nr, { k = k, radius = radius, dl = dl, dr = dr }
end

local function angle_of(k)
	return math.deg(math.asin(math.min(1, math.abs(k))))
end

-- a further walker w while the lanes of s are open: does it fit them? If not, the gap grows to hold it as well.
-- Returns nil while it is too early to grow, else why, and true when that is final.
local function try_widen(s, w)
	local lanes = s.lanes
	if not lanes then return 'no lanes open', true end
	if lanes.walkers then return fits_own(s, lanes, w) end
	local nl, nr, info = widen_plan(s, lanes, w, s.stood or near_places(s))
	if not nl then
		if nr == 'it fits the open lane' then s.served[w] = true GHOST.PASS.want(s, w) end
		if info == true and nr:sub(1, 13) == 'it would need' then log(('NO WIDER LANE %s for %s too: %s'):format(s.label, w.label, nr)) end
		return nr, info == true
	end
	local cur = step_lanes(s, s.step or s.steps or 1)
	local new = {}
	for i, v in pairs(lanes) do new[i] = v end
	new[6], new[8] = nl + nr, -nl / (nl + nr)
	new.from = { -cur[8] * cur[6], (1 + cur[8]) * cur[6], cur[9] or 0 }
	new.shift = math.max(0.5, nl - new.from[1], nr - new.from[2])
	local t_contact, t_split, _, _, _, steps, step_time = timing(s, w, new)
	-- the rule of open_for for a lane as wide as the whole front, here too (the guns' exclusion may drop for a look, a new
	-- order or a flicker of is_moving, and they must not widen a follower's lanes late)
	if s.half and new[6] >= 2 * s.half and t_contact and t_contact < TUNE.LATE_SHARE * t_split and not NARROW.stuck(s, w) then
		s.late = s.late or {}
		s.late[w] = { w.order_at, s.gx, s.gz, math.sqrt((w.x - s.x) ^ 2 + (w.z - s.z) ^ 2), w.gx, w.gz }
		-- (not final: s.late leaves it out for this order; a new order may bring it in time)
		return ('too late for a lane as wide as its whole front: contact in %.1f s, the split takes %.1f s'):format(t_contact, t_split), false
	end
	if t_contact and t_contact > t_split + FIRE.open_margin(w) + math.max(state.dt, TICK_MS / 1000) then return nil end -- not yet
	local room_ok, room = pcall(make_room, s, w, new, s.stood, true)
	if not room_ok then new[9], new[10] = 0, 50000 end
	-- 085i: the wider gap must not make the standing unit stick out of its outline (5 % per flank) even closed up as far as it may: then it stays as it is
	-- (a walker that is stuck in a narrowed lane still gets it: 085h's safety net)
	if room_ok and (new.over or 0) > 0.05 and not NARROW.stuck(s, w) then
		log(('NO WIDER LANE %s for %s too: a gap of %.1f m would stick out of its outline by %.1f m even closed up (10 %% per side at most)'):format(s.label, w.label, nl + nr, new.over))
		return ('the wider gap would stick out of the outline by %.1f m'):format(new.over), true
	end
	if room_ok then pcall(FIRE.layout, s, new, s.stood) end -- (accepted: now the layout of the wider gap)
	s.lanes, s.lane = new, new[6]
	s.steps, s.step, s.step_time, s.shift = steps or 1, 0, step_time or 0, new.shift
	s.served[w] = true
	GHOST.PASS.want(s, w)
	log(('WIDER %s for %s too (%d models, radius %.2f, walking %.0f deg across the lanes): the gap %.1f / %.1f m to the sides of the split -> %.1f / %.1f m, ONE lane of %.1f m | %s | split in %d steps, one every %.1f s'):format(
		s.label, w.label, w.men, info.radius, angle_of(info.k), info.dl, info.dr, nl, nr, nl + nr,
		room_ok and tostring(room) or ('beside it: not readable (' .. tostring(room) .. ')'), s.steps, s.step_time))
	next_step(s)
	return 'widened', true
end

-- a walker the lanes of s were opened or grown for that is still inside it (the ranks closed up too fast behind the
-- Doomwheels), or nil
local function crossing_walker(s, skip) -- (skip: 085f, the walkers through at CLOSE_PASSED_FRAC - their stragglers do not hold the lanes)
	s.parked = s.parked or {}
	-- a served walker that still walks and whose ORDER line still crosses s ahead of its back rank (its heading turned to
	-- its movement for a moment, passing() failed and the lanes closed before it came: 00:02:43)
	local function still_coming(w)
		if not w.walks or not w.gx or not s.stood then return false end
		local dx, dz = w.gx - w.x, w.gz - w.z
		local length = math.sqrt(dx * dx + dz * dz)
		if length < 2 then return false end
		dx, dz = dx / length, dz / length
		local front, back, lo, hi = nil, nil, nil, nil
		for _, q in pairs(s.stood) do
			local t, a = (q[1] - w.x) * dx + (q[3] - w.z) * dz, (q[1] - w.x) * -dz + (q[3] - w.z) * dx
			if not front or t < front then front = t end
			if not back or t > back then back = t end
			if not lo or a < lo then lo = a end
			if not hi or a > hi then hi = a end
		end
		local r = model_radius(w) + model_radius(s)
		-- (its order must reach the unit, its back rank still lie ahead, and the line run through its width)
		return back ~= nil and front < length and back + CLEAR_MARGIN > 0 and lo - r < 0 and hi + r > 0
	end
	for w in pairs(s.served or {}) do
		local ok, inside = false, nil
		if not (skip and skip[w]) then ok, inside = pcall(still_inside, s, w) end
		if ok and inside and w.walks then w.crossing_at = state.ticks end -- (parked below only when it really stopped: not while it moves, e.g. its files spreading out of columns)
		if ok and not inside then
			local cok, coming = pcall(still_coming, w)
			if cok and coming then return w end
		end
		if ok and inside then
			if w.walks then -- (not w.moving: that flickers while its models fight, and the lanes would stay open as long as it fights)
				s.parked[w] = nil
				return w
			end
			-- it stopped inside (a reserve parked in the line?): the lanes stay open PARKED_TICKS (5 s) at most
			s.parked[w] = s.parked[w] or state.ticks
			if state.ticks - s.parked[w] < PARKED_TICKS then return w end
		end
	end
	return nil
end

-- for the log: where a walker is when the lanes close
local function walker_note(s, w)
	local ok, text = pcall(function()
		local back, rear = nil, nil
		for _, q in pairs(s.stood or {}) do
			local t = q[1] * w.dx + q[3] * w.dz
			if not back or t > back then back = t end
		end
		local r = model_radius(w)
		for _, b in ipairs(bodies_of(w)) do
			local t = b[1] * w.dx + b[2] * w.dz - r
			if not rear or t < rear then rear = t end
		end
		return ('%s: its rear %.1f m beyond the back rank, %s'):format(w.label, rear - back, w.walks and 'walking' or 'not walking')
	end)
	return ok and text or (w.label .. ': not readable (' .. tostring(text) .. ')')
end

-- 085f (F1): the share of walker w's bodies beyond the back rank of s (as s stood at the opening) + the radii + CLEAR_MARGIN (the margin of still_inside), along
-- w's heading; and how many are not, and how many there are. 0 when it cannot be told
function FIRE.passed_frac(s, w)
	if w.gone or not w.dx or not s.stood then return 0, 0, 0 end
	local m = s.pf_memo and s.pf_memo[w] -- (O7: once per look and walker)
	if m and m[1] == state.ticks then return m[2], m[3], m[4] end
	local back = nil
	for _, q in pairs(s.stood) do
		local t = q[1] * w.dx + q[3] * w.dz
		if not back or t > back then back = t end
	end
	local bodies = bodies_of(w)
	if not back or #bodies == 0 then return 0, 0, 0 end
	local r, reach, behind = model_radius(w), model_radius(s), 0
	for _, b in ipairs(bodies) do
		if b[1] * w.dx + b[2] * w.dz - r <= back + reach + CLEAR_MARGIN then behind = behind + 1 end
	end
	s.pf_memo = s.pf_memo or {}
	s.pf_memo[w] = { state.ticks, (#bodies - behind) / #bodies, behind, #bodies }
	return (#bodies - behind) / #bodies, behind, #bodies
end

-- 085h (as 0.8): a big walker (radius >= BIG_RADIUS) holds the lanes open until ALL its bodies are beyond the back rank; the others at CLOSE_PASSED_FRAC
function FIRE.close_frac(w)
	return model_radius(w) >= TUNE.BIG_RADIUS and 1 or TUNE.CLOSE_PASSED_FRAC
end

-- the arithmetic of closing up: the lanes now, how far the farthest model goes, the steps (a quick close: one) and the time of one step
function FIRE.close_plan(s, quick)
	local cur = step_lanes(s, math.min(s.step or 1, s.steps or 1))
	local far = cur.art and 0 or (cur[8] ~= 0 and math.max(-cur[8] * cur[6], (1 + cur[8]) * cur[6]) or cur[6] * cur[7])
	local steps = quick and 1 or math.max(1, math.ceil(far / STEP_MAX - 1e-9)) -- (a quick close: all at once, the models run when it is further than RUN_BEYOND)
	local slow = FIRE.slow_of(s)
	return cur, far, steps, (far / steps) / (slow * (s.pace or 1)) + math.max(state.dt, TICK_MS / 1000) / steadiness(s)
end

-- closing up in steps: the models walk back STEP_MAX at a time at their walking pace; the last step sends them to the
-- places noted at the opening (close_lanes)
local function closing_step(s, now)
	if not now and FIRE.busy_sending(s) then return end -- (a whole step waits for the next look; its time stays due)
	local c = s.closing
	if c.group then -- 085f: a closing begun at CLOSE_PASSED_FRAC waits for walker models still inside, CLOSE_STRAGGLER_S in all, then the game's collision pushes them
		local inside, behind = false, 0
		for w in pairs(c.group) do
			if not w.gone then
				local ok, there = pcall(still_inside, s, w)
				if ok and there then
					inside = true
					local _, n = FIRE.passed_frac(s, w)
					behind = behind + n
				end
			end
		end
		if inside and (c.waited or 0) < TUNE.CLOSE_STRAGGLER_S then
			if c.waiting then c.waited = c.waited + state.game_seconds - c.wait_at end -- (the time of the waiting looks only, not of the steps between)
			c.waited, c.waiting, c.wait_at, c.wait_n = c.waited or 0, true, state.game_seconds, math.max(c.wait_n or 0, behind)
			return
		end
		c.waiting = nil
	end
	c.step = c.step + 1
	if c.step >= c.steps then
		if c.wait_n then
			log(('  CLOSE WAIT %s: %d walker models were still behind the back rank, the closing waited %.1f s for them'):format(s.label, c.wait_n, c.waited or 0))
		end
		local group = c.group
		for w in pairs(group or {}) do -- (a walker that stopped with models inside is re-formed with the unit, as for a parked one)
			if not w.gone and not w.walks then
				local ok, there = pcall(still_inside, s, w)
				if ok and there then
					s.parked = s.parked or {}
					s.parked[w] = s.parked[w] or state.ticks
				end
			end
		end
		close_lanes(s, c.why)
		if group then -- (they are through: not planned for again on this order, nor logged LATE; set after the close, which clears it)
			s.quick_gone = {}
			for w in pairs(group) do s.quick_gone[w] = w.order_at or -1 end
		end
		return
	end
	local f = 1 - c.step / c.steps
	local cur = {}
	for i, v in pairs(c.from) do cur[i] = v end
	cur[6], cur[9] = c.from[6] * f, (c.from[9] or 0) * f
	put_float(s.at + E_G, cur[9])
	put_float(s.at + E_L, cur.art and 0 or cur[6])
	put_float(s.at + E_BIAS, cur[8])
	if not cur.art then mr.write(state.tbl, s.at + E_DIRTY, mr.uint32(1)) end
	c.at = state.game_seconds
	send_stations(s, cur, 0)
end

local function start_closing(s, why, quick, group)
	if FIRE.busy_sending(s) then return false end -- (the next look: whatever made it close is still so then)
	local cur, far, steps, step_time = FIRE.close_plan(s, quick)
	s.closing = { steps = steps, step = 0, step_time = step_time, at = state.game_seconds, why = why, from = cur, group = group }
	if not RELEASE.on then -- (the CLOSING line is not kept in the release build)
		local notes = {}
		for w in pairs(s.served or {}) do notes[#notes + 1] = walker_note(s, w) end
		log(('CLOSING %s (%s): back in %d steps of %.1f m, %s | %s; %s'):format(s.label, why, steps, far / steps, quick and 'all at once' or ('one every %.1f s'):format(step_time),
			#notes > 0 and table.concat(notes, '; ') or 'no walker noted', LEAD.note(s)))
	end
	closing_step(s, true) -- (busy_sending was asked just above: not again, or a forced send would defer the first step)
	return true
end

-- once per opening, while the walker crosses: how well its models keep to the lanes (for the log only)
local function log_columns(s)
	local w, lanes = s.columns_of, s.lanes
	if not w or not lanes then return true end
	local ox, oz, q, kl, kh = column_frame(lanes)
	local inside, near, far = 0, 0, 0
	local per_lane, per_block = {}, {} -- run 18: "funnelling" = most models in ONE lane, or in the middle block
	local lo, hi = nil, nil
	for _, p in pairs(s.stood or {}) do
		local t = (p[1] - ox) * w.dx + (p[3] - oz) * w.dz
		if not lo or t < lo then lo = t end
		if not hi or t > hi then hi = t end
	end
	if not lo then return true end
	local total = 0
	for _, p in pairs(FIRE.places(w)) do
		total = total + 1
		local t = (p[1] - ox) * w.dx + (p[3] - oz) * w.dz
		if t >= lo and t <= hi then
			inside = inside + 1
			local sx = (p[1] - ox) * lanes[3] + (p[3] - oz) * lanes[4]
			local k = math.max(kl, math.min(kh, math.floor(sx / q)))
			if math.abs(sx - (k + 0.5) * q) <= lanes[6] / 2 then
				near = near + 1
				per_lane[k] = (per_lane[k] or 0) + 1
			else
				far = far + 1
				local j = math.max(kl, math.min(kh + 1, math.floor(sx / q + 0.5)))
				per_block[j] = (per_block[j] or 0) + 1
			end
		end
	end
	if inside * 3 < total then return false end -- not yet a third of the walker inside the standing unit
	-- where the middle of the walker is across the lanes, and how wide each lane is now (from where the standing models
	-- stand): run 18, the walker always took the LEFT lane
	local wsum, wn = 0, 0
	for _, p in pairs(FIRE.places(w)) do
		wsum, wn = wsum + (p[1] - ox) * lanes[3] + (p[3] - oz) * lanes[4], wn + 1
	end
	local lanes_mid = (kl + kh + 1) * q / 2 -- (the middle of the lanes' centres (k + 0.5) q, k = kl .. kh; for one lane (kl = kh = 0) q / 2: the origin is half a lane aside - the old text measured from the origin)
	-- the standing models reaching into each lane now (the narrowest gap read one straggler as a closed lane)
	local in_lane, deep = {}, 0
	local rs = model_radius(s)
	local band = (not RELEASE.on) and model_radius(w) >= 1.0 -- (log only: a big walker's lane band at contact, before any change of LANE_EXTRA)
	local band_in, band_minus, band_plus = 0, nil, nil
	for _, p in pairs(near_places(s)) do
		local t = (p[1] - ox) * w.dx + (p[3] - oz) * w.dz
		if t >= lo - 1 and t <= hi + 1 then
			deep = deep + 1
			local a = (p[1] - ox) * lanes[3] + (p[3] - oz) * lanes[4]
			local k = math.max(kl, math.min(kh, math.floor(a / q)))
			local d = a - (k + 0.5) * q
			if math.abs(d) < lanes[6] / 2 + rs then in_lane[k] = (in_lane[k] or 0) + 1 end
			if band then
				local clear = math.abs(d) - lanes[6] / 2 - rs -- (< 0: the body reaches into the band the walker's models need)
				if clear < 0 then band_in = band_in + 1 end
				if d < 0 then band_minus = math.min(band_minus or clear, clear) else band_plus = math.min(band_plus or clear, clear) end
			end
		end
	end
	local gaps = {}
	for k = kl, kh do gaps[#gaps + 1] = tostring(in_lane[k] or 0) end
	local lanes_text, blocks_text = {}, {}
	for k = kl, kh do lanes_text[#lanes_text + 1] = tostring(per_lane[k] or 0) end
	for j = kl, kh + 1 do blocks_text[#blocks_text + 1] = tostring(per_block[j] or 0) end
	log(('  COLUMNS %s in %s: %d of %d walker models inside the standing unit, %d of them in a lane, %d between lanes | per lane %s | in the blocks %s (the middle block is the middle number) | walker middle %.1f m across from the middle of the lanes | standing models reaching into the lanes now %s (of %d within its depth; lanes planned %.1f m) | across axis (%.2f, %.2f), walking (%.2f, %.2f)'):format(
		w.label, s.label, inside, total, near, far, table.concat(lanes_text, ' / '), table.concat(blocks_text, ' / '), wn > 0 and wsum / wn - lanes_mid or 0, table.concat(gaps, ' / '), deep, lanes[6], lanes[3], lanes[4], w.dx, w.dz))
	if band then
		log(('  lane band at contact: %s: %d standing models inside the band (lane %.1f m, walker radius %.2f), clearance %s / %s m on the minus / plus side of the lane centres'):format(
			w.label, band_in, lanes[6], model_radius(w), band_minus and ('%.2f'):format(band_minus) or 'none', band_plus and ('%.2f'):format(band_plus) or 'none'))
	end
	return true
end

-- the battle's own clock (0.1 s per tick), read from any model: speeds and times are measured in game seconds, so
-- a faster battle speed (or a pause) does not change them
local function game_clock()
	for _, entry in ipairs(state.units) do
		local count, models = nil, nil
		if not entry.gone then count, models = models_of(entry) end
		if count and count > 0 then
			local model = mr.read_pointer(models, 0)
			if not mr.is_null(model) then
				local tick = battle_tick(model)
				if tick then return tick end
			end
		end
	end
	return nil
end

-- (085q B5, log only) y of the standing unit and of the walker (unit:position():get_y(), pcall; '?' when it is not readable)
function FIRE.y_text(s, w)
	local function y_of(e)
		local ok, y = pcall(function() return e.unit:position():get_y() end)
		return (ok and type(y) == 'number') and ('%.1f'):format(y) or '?'
	end
	return ('y %s / %s m (standing / walker)'):format(y_of(s), y_of(w))
end

-- (085q B1, log only) the OPEN has a negative front gap (timing's gap, along the walker's way: the walker's front is 'inside' by that test): what FIRE.inside_depth
-- (the corridor test of the LATE rule) says, and where the walker's middle lies across / along the standing unit's own axes
function FIRE.neg_gap_note(s, w, gap)
	local dok, depth, front, near = pcall(FIRE.inside_depth, s, w)
	local fx, fz = math.sin(math.rad(s.gb or 0)), math.cos(math.rad(s.gb or 0))
	local rx, rz = w.x - s.x, w.z - s.z
	local what
	if not dok then
		what = 'failed: ' .. tostring(depth)
	elseif front and near then
		what = ('%.1f m (its front %.1f m, the nearest model in its corridor %.1f m)'):format(depth, front, near)
	else
		what = ('%.1f m (no body / no model in the corridor)'):format(depth)
	end
	return ('NEGATIVE GAP %.1f m: inside_depth %s, walker middle %.1f m across / %.1f m along of the middle of the standing unit (its front %.0f m wide)'):format(gap, what, rx * fz - rz * fx, rx * fx + rz * fz, (s.half or 0) * 2)
end

-- how deep the front bodies of walker w are inside standing unit s along w's way (m; 0 or less: not inside): the nearest model of s in the
-- corridor the walker's bodies sweep (their span across, both radii added) against the walker's front body. Not the gap of timing(): at an
-- angle, or beside a wide unit, its nearest model along the way may lie far to the side of the walker
function FIRE.inside_depth(s, w)
	local ax, az = -w.dz, w.dx
	local r, rs = model_radius(w), model_radius(s)
	local front, lo, hi = nil, nil, nil
	for _, b in ipairs(bodies_of(w)) do
		local t, a = b[1] * w.dx + b[2] * w.dz, b[1] * ax + b[2] * az
		if not front or t > front then front = t end
		if not lo or a < lo then lo = a end
		if not hi or a > hi then hi = a end
	end
	if not front then return 0 end
	local near = nil
	for _, p in pairs(near_places(s)) do
		local a = p[1] * ax + p[3] * az
		if a >= lo - r - rs and a <= hi + r + rs then
			local t = p[1] * w.dx + p[3] * w.dz
			if not near or t < near then near = t end
		end
	end
	if not near then return 0 end
	return (front + r) - (near - rs), front, near
end

-- the lanes of s for the walkers passing it (nearest first): each one's own plan and timing; the one that needs them
-- soonest opens them, and the other big walkers are taken into its lane at once (the lane grown for a second Doomwheel
-- came too late, and a walker that was not the nearest one got its lane late). Returns the walker it opened for, or
-- nil.
local function open_for(s, cands)
	-- ONE body does not make way: the walker goes round it as in the game
	if one_body(s) then
		s.no_lanes_why = 'one body does not make way, walkers go round it'
		if not s.single_said then
			s.single_said = true
			log(('NO LANES %s: one body (%d models) does not make way, walkers go round it'):format(s.label, s.men))
		end
		return nil
	end
	-- far from opening (its last plan left more than TUNE.PLAN_FAR s): it plans again only every TUNE.PLAN_EVERY looks,
	-- while its nearest walker and that walker's order stay the same (a new walker or a new order: at once)
	local first = cands[1] and cands[1].w
	if s.plan_wait and state.ticks < s.plan_wait and s.plan_first == first and first and s.plan_order == first.order_at then
		s.no_lanes_why = ('not yet: far from opening for %s, it plans again in %d looks'):format(first.label, s.plan_wait - state.ticks)
		return nil
	end
	s.plan_wait, s.plan_first, s.plan_order = nil, first, first and first.order_at
	local look = math.max(state.dt, TICK_MS / 1000)
	local said, here = s.no_lanes_said or {}, {}
	s.no_lanes_said = said
	s.no_lanes_why = nil
	local primary = nil
	for i, c in ipairs(cands) do
		if i > MAX_CANDIDATES then break end
		here[c.w] = true
		-- a walker that is not big can never join another's lane: it is planned for only when it is the nearest
		if i == 1 or big_walker(c.w) then
			pcall(measure_walker, c.w)
			state.plans = (state.plans or 0) + 1
			local t_plan = diag.t()
			local prev_sw = diag.sw('plans')
			local ok, lanes, radius, carried = pcall(plan_lanes, s, c.w)
			diag.add('plans', t_plan)
			diag.sw(prev_sw)
			if not ok then
				lanes, radius = nil, 'its plan failed: ' .. tostring(lanes)
			end
			if not lanes then
				s.no_lanes_why = tostring(radius)
				if not said[c.w] then -- once per walker while it comes
					said[c.w] = true
					log(('NO LANES %s for %s: %s'):format(s.label, c.w.label, tostring(radius)))
				end
			else
				lanes[9], lanes[10] = 0, lanes[8] ~= 0 and 50000 or 0 -- the room beside it is worked out fresh at the opening
				t_plan = diag.t()
				prev_sw = diag.sw('plans')
				local tok, t_contact, t_split, t_gap = pcall(timing, s, c.w, lanes)
				diag.add('plans', t_plan)
				diag.sw(prev_sw)
				local inside, inside_at = nil, nil
				if tok and t_gap and t_gap < -math.max(TUNE.LATE_INSIDE, (c.w.speed or 0) * look) then -- (cheap first; then the corridor of its bodies)
					local dok, depth, front, near = pcall(FIRE.inside_depth, s, c.w)
					if dok and depth > math.max(TUNE.LATE_INSIDE, (c.w.speed or 0) * look) then inside, inside_at = depth, ('its front %.1f m, the nearest model %.1f m along its way, radii %.2f / %.2f'):format(front, near, model_radius(c.w), model_radius(s)) end
					if not dok then
						-- 085q B2: a throw in the test (it fell through to an OPEN without a word): logged (also in the release build), the walker counts as late
						log(('LATE TEST FAILED %s for %s: %s (the timing gap %.1f m says it is inside: treated as LATE)'):format(s.label, c.w.label, tostring(depth), t_gap))
						inside, inside_at = -t_gap, ('the test failed, the timing gap %.1f m, radii %.2f / %.2f'):format(t_gap, model_radius(c.w), model_radius(s))
					end
				end
				if inside then
					-- its front is already inside s (the unit began to stand with it there, or it stopped inside): nothing can form columns
					-- now - left to the game, as a parked walker is (this candidate only; s.late keeps it out and says it once per pair)
					s.late = s.late or {}
					s.late[c.w] = { c.w.order_at, s.gx, s.gz, math.sqrt((c.w.x - s.x) ^ 2 + (c.w.z - s.z) ^ 2), c.w.gx, c.w.gz, 'inside' }
					s.no_lanes_why = ('LATE: %s is already %.1f m inside it'):format(c.w.label, inside)
					log(('LATE %s already %.1f m inside %s - left to the game | %s%s'):format(c.w.label, inside, s.label, inside_at, RELEASE.on and '' or ('; ' .. FIRE.y_text(s, c.w))))
				elseif tok and t_contact then -- (no timing: none of its models near its middle yet, e.g. just teleported)
					c.lanes, c.radius, c.carried = lanes, radius, carried
					c.t_contact, c.t_split = t_contact, t_split
					c.urgency = t_contact - t_split
					if not primary or c.urgency < primary.urgency then primary = c end
				else
					s.no_lanes_why = ('no timing for %s (%s)'):format(c.w.label, tok and 'none of its models near its middle' or tostring(t_contact))
				end
			end
		end
	end
	for w in pairs(said) do if not here[w] then said[w] = nil end end -- gone by: it may be told again next time
	if not primary then
		s.no_lanes_why = s.no_lanes_why or 'no walker it could plan for'
		return nil
	end
	local lanes = primary.lanes
	if lanes.narrow then -- 085e A2: the walker is ordered narrow now, at the first look that plans the pair (it re-forms while it approaches)
		local nok, nproblem = pcall(NARROW.begin, s, primary.w, lanes, primary.t_contact, primary.t_split)
		if nok and nproblem == false then
			s.no_lanes_why = 'narrowing waits for the run state of ' .. primary.w.label -- (no narrow lane opens for a walker that is not narrowed)
			return nil
		end
		if not nok then
			primary.w.narrowed_order = primary.w.order_at -- (not again on this order: the next plan is the columns)
			s.no_lanes_why = 'the narrowing failed: ' .. tostring(nproblem)
			log(('NARROW ERROR %s for %s: %s; the normal way from the next look'):format(primary.w.label, s.label, tostring(nproblem)))
			return nil
		end
	end
	local places = near_places(s)
	local merged, fitting = {}, {}
	for i, c in ipairs(cands) do
		if i > MAX_CANDIDATES then break end
		if c ~= primary and not lanes.narrow and not (s.late and s.late[c.w]) then -- (not one left out as already inside; a narrowed lane is not grown for others)
			local ok, nl, nr, info = pcall(widen_plan, s, lanes, c.w, places)
			if ok and nl then
				lanes[6], lanes[8] = nl + nr, -nl / (nl + nr)
				lanes.shift = math.max(nl, nr)
				merged[#merged + 1] = { w = c.w, info = info }
			elseif ok and nr == 'it fits the open lane' then
				fitting[#fitting + 1] = c.w
			end
		end
	end
	-- walkers SIDE BY SIDE (two Doomwheels -> one lane of 20 m, half the unit 17 m aside): a lane of its own for each, the
	-- standing block between them stays, the outer parts step one lane aside
	local holds = { primary.w } -- (the walkers it holds: the primary one, the merged ones, the fitting ones)
	for _, m in ipairs(merged) do holds[#holds + 1] = m.w end
	for _, w in ipairs(fitting) do holds[#holds + 1] = w end
	local own = #merged > 0 and lanes[8] ~= 0 and own_lanes(s, lanes, holds, places)
	if own then
		lanes = own
		primary.lanes = own
		primary.w.formation = ('%d walkers side by side -> a lane for each, %d lanes'):format(own.walkers, own.files)
	end
	-- when: as soon as any walker it holds needs it; the split is timed for the one that needs it most. A big walker
	-- needs more room ahead (run 30: "too late for the Hell Pit Abomination", radius 4.6 at 5.9 m/s)
	local t, worst, raw = nil, nil, nil
	for _, w in ipairs(holds) do
		local ok, a, b, c3, d, e5, f, g = pcall(timing, s, w, lanes)
		if ok and a then
			local extra = ((d and d > 0.3) and math.max(0, model_radius(w) - 1) / d or 0) + (FIRE.open_margin(w) - SPLIT_MARGIN) -- (085d: big / fast walkers open BIG_MARGIN earlier)
			local margin = a - b - extra
			if not worst or margin < worst then worst, t = margin, { a, b, c3, d, e5, f, g } end
			if not raw or a - b < raw[1] then raw = { a - b, a, b, w } end -- (the latest one, without the extra margin)
		end
	end
	if not t or worst > SPLIT_MARGIN + look then
		if t and worst > SPLIT_MARGIN + look + TUNE.PLAN_FAR then s.plan_wait = state.ticks + TUNE.PLAN_EVERY end
		s.no_lanes_why = t and ('not yet: %.1f s of margin left, it opens at %.2f s'):format(worst, SPLIT_MARGIN + look) or 'no timing for the walkers it holds'
		return nil
	end
	-- a walker whose lane takes the whole standing front, too close to split in time (warp lightning cannons 41 m wide ran
	-- into 34 m of stormvermin 2.4 s after the opening, the split took 6.4 s): no lanes, the game's own way. It is left
	-- out until it is past or gets a new order (serve), so a unit following it still gets lanes and it is not planned for
	-- on every look (the width after the merges counts too, as in try_widen) (only when the contact comes before
	-- TUNE.LATE_SHARE of the split - bloodcrushers 5.0 s into a split of 8.3 s were refused by the old rule and then pushed
	-- through as vanilla)
	if (lanes.whole_front or (not own and lanes[8] ~= 0 and s.half and lanes[6] >= 2 * s.half)) and raw[2] < TUNE.LATE_SHARE * raw[3] then
		s.late = s.late or {}
		local lw = raw[4]
		s.late[lw] = { lw.order_at, s.gx, s.gz, math.sqrt((lw.x - s.x) ^ 2 + (lw.z - s.z) ^ 2), lw.gx, lw.gz }
		s.no_lanes_why = ('too late for a lane as wide as its whole front: contact in %.1f s, the split takes %.1f s'):format(raw[2], raw[3])
		log(('NO LANES %s for %s: %s; left out while it passes'):format(s.label, raw[4].label, s.no_lanes_why))
		return nil
	end
	local seen = s.seen_since and s.seen_since[primary.w]
	s.open_note = ('walker seen %.1f s before, the standing unit standing for %.1f s; opening margin %.2f s%s'):format(
		seen and (state.ticks - seen) * TICK_MS / 1000 or -1, s.still_since and (state.ticks - s.still_since) * TICK_MS / 1000 or -1, FIRE.open_margin(primary.w),
		FIRE.open_margin(primary.w) > SPLIT_MARGIN and (' (%.2f + big %.2f: radius %.2f, speed %.1f m/s)'):format(SPLIT_MARGIN, TUNE.BIG_MARGIN, model_radius(primary.w), primary.w.speed or 0) or '')
	if lanes.n_note then s.open_note = s.open_note .. '; ' .. lanes.n_note end
	if not open_lanes(s, primary.w, lanes, primary.radius, primary.carried, t[1], t[2], t[3], t[4], t[5], t[6], t[7]) then return nil end -- (guard mode: no room)
	for _, w in ipairs(holds) do s.served[w] = true GHOST.PASS.want(s, w) end
	for _, m in ipairs(merged) do
		if own then
			log(('WIDER %s for %s too, at the opening (%d models, radius %.2f): a lane of its own, %d lanes of %.1f m with blocks of %.1f m between them'):format(
				s.label, m.w.label, m.w.men, m.info.radius, own.files, lanes[6], lanes[5]))
		else
			log(('WIDER %s for %s too, at the opening (%d models, radius %.2f, walking %.0f deg across the lanes): ONE lane of %.1f m, %.1f / %.1f m to the sides of the split'):format(
				s.label, m.w.label, m.w.men, m.info.radius, angle_of(m.info.k), lanes[6], -lanes[8] * lanes[6], (1 + lanes[8]) * lanes[6]))
		end
	end
	return primary.w
end

-- QUICK CLOSE behind ranged walkers: a missile unit or a gun that retreats through the line is covered at once. When every
-- walker the lanes of s were opened or grown for is a ranged one (unit:missile_range() > 0, not a lord or hero) and each has
-- its rearmost body past the back rank of s, and no other walker needs the lanes soon, s closes at once, in one step.
FIRE.quick = {} -- (a field of FIRE: the main chunk is near the 200 locals of the game's Lua)

function FIRE.quick.is(w)
	if w.quick_tick ~= state.ticks then -- (read at most once per look)
		w.quick, w.quick_tick = false, state.ticks
		if not w.character then
			local ok, range = pcall(function() return w.unit:missile_range() end)
			w.quick = ok and type(range) == 'number' and range > 0
		end
	end
	return w.quick
end

-- its rearmost body is past the back rank of s (as s stood at the opening) and the radii
function FIRE.quick.passed(s, w)
	return (FIRE.passed_frac(s, w)) >= 1 - 1e-9
end

-- does walker w2 (the middle of s `along` metres ahead of it) need the lanes soon: before s could close and open again? extra: seconds more (085f)
function FIRE.quick.soon(s, w2, along, extra)
	extra = extra or 0
	local look = math.max(state.dt, TICK_MS / 1000)
	-- by the timing of the opening for w2: it needs the lanes before s could close (shift / its walking pace) and open again
	local ok, t_contact, t_split = pcall(timing, s, w2, s.lanes)
	if ok and type(t_contact) == 'number' and type(t_split) == 'number' then
		local slow = FIRE.slow_of(s)
		return t_contact - t_split < (s.shift or 6) / (slow * (s.pace or 1)) + FIRE.open_margin(w2) + look + extra
	end
	local fast = s.unit:fast_speed()
	if type(fast) ~= 'number' or fast < 0.3 or fast > 40 then fast = 6 end
	return along / math.max(w2.speed or 0, 0.5) < 2 * ((s.shift or 6) / fast + look) + FIRE.open_margin(w2) + 1 + extra
end

-- a walker that went through on its order is not planned for again; this ends with a new order, or when it is well clear of s
function FIRE.quick.still_gone(s, w)
	if s.quick_gone[w] ~= (w.order_at or -1) or (w.x - s.x) ^ 2 + (w.z - s.z) ^ 2 > (s.half + (w.half or 0) + 10) ^ 2 then
		s.quick_gone[w] = nil
		return false
	end
	return true
end

-- the text for the log when s closes at once, else nil
function FIRE.quick.check(s, cands)
	local group, names = FIRE.group_of(s), {} -- (with the followers that came near while the lanes were open)
	for w in pairs(group) do
		if w.gone or not FIRE.quick.is(w) or not FIRE.quick.passed(s, w) then return nil end
		names[#names + 1] = w.label
	end
	if #names == 0 then return nil end
	for _, c in ipairs(cands) do
		if not group[c.w] and FIRE.quick.soon(s, c.w, c.along) then return nil end
	end
	table.sort(names)
	return ('quick: the ranged walker%s %s %s through'):format(#names > 1 and 's' or '', table.concat(names, ', '), #names > 1 and 'are' or 'is'), group
end

-- 085f (F1): the lanes may start closing because the walkers they were opened for are through at TUNE.CLOSE_PASSED_FRAC of their bodies. The group is
-- every walker the lanes opened / grew for or that came near; ready when each has passed_frac >= CLOSE_PASSED_FRAC and no other candidate needs the lanes
-- within the time the closing takes (the hold, the steps, the straggler wait) + CLOSE_FOLLOW_S (several units one after another through one unit: they
-- never meet half-closed lanes). Returns the group and the text for the log, or nil
function FIRE.through_ready(s, cands)
	if s.fire or not s.lanes or s.lanes.narrow or not s.stood then return nil end -- (a narrowed column keeps the rule of still_inside)
	local group = FIRE.group_of(s, true)
	local names, n = {}, 0
	local current = {}
	for _, c in ipairs(cands) do current[c.w] = true end
	for w in pairs(group) do
		if not w.gone and not current[w] then -- (one that is no candidate and not inside is no part of the group - a stale 'near once' or a walker re-ordered away)
			local ok, there = pcall(still_inside, s, w)
			if not (ok and there) and FIRE.passed_frac(s, w) < TUNE.CLOSE_PASSED_FRAC - 1e-9 then group[w] = nil end
		end
		if w.gone then
			group[w] = nil
		elseif group[w] then
			local frac = FIRE.passed_frac(s, w)
			if frac < FIRE.close_frac(w) - 1e-9 then return nil end
			n = n + 1
			names[#names + 1] = ('%.0f %% of %s'):format(frac * 100, w.label)
		end
	end
	if n == 0 then return nil end
	local _, _, steps, step_time = FIRE.close_plan(s)
	local extra = HOLD_TICKS * TICK_MS / 1000 + steps * step_time + TUNE.CLOSE_STRAGGLER_S + TUNE.CLOSE_FOLLOW_S
	for _, c in ipairs(cands) do
		if not group[c.w] and FIRE.quick.soon(s, c.w, c.along, extra) then return nil end
	end
	-- : a closing longer than the candidates' horizon (LOOK_SECONDS): a friendly walker further away than that, whose way crosses s, is expected too
	local slow = FIRE.slow_of(s)
	if extra + (s.shift or 6) / (slow * (s.pace or 1)) > LOOK_SECONDS then
		for _, w2 in ipairs(FIRE.walkers(s.alliance)) do
			if w2 ~= s and not w2.gone and not group[w2] and not current[w2] and w2.walks and not w2.stands and not w2.ethereal and w2.alliance == s.alliance and w2.dx and w2.x then
				local rx, rz = s.x - w2.x, s.z - w2.z
				local along, across = rx * w2.dx + rz * w2.dz, math.abs(rx * w2.dz - rz * w2.dx)
				if along > 0 and across <= s.half + w2.half * 0.5 and (along - s.half) / math.max(w2.speed or 0, 0.5) < extra + (s.shift or 6) / (slow * (s.pace or 1)) + FIRE.open_margin(w2) then return nil end
			end
		end
	end
	table.sort(names)
	return group, table.concat(names, ', ') .. ' through'
end

-- LANE-BY-LANE CLOSING (reduced form): ranged walkers (the quick group) through a plain 3-block plan (two lanes, no vector /
-- one-lane / whole-front / widened plan, not the line of fire). The bodies of each walker are assigned to a lane by cave 4's strips
-- (not by the lane width: bodies not yet in their column are outside the band). When every body in lane k is past the back rank of s
-- and the other lane is still in use, lane k closes alone: the table gets the one-lane frame (origin at the split between the blocks
-- that stay apart - 50000 a, P 100000, N 1, bias -1 / 0, S0 so that the G term stays), the models go to their new places in one
-- step. The original lanes wait in s.lanes_full: a further walker (or a widening) restores them at once.
FIRE.half = {}

-- the lanes (strips of cave 4) in which bodies of walker w have not passed the back rank of s yet: { [k] = true }, or nil
function FIRE.half.busy(s, w)
	local lanes = s.lanes
	local ox, oz, q, kl, kh = column_frame(lanes)
	local back = nil
	for _, p in pairs(s.stood or {}) do
		local t = p[1] * w.dx + p[3] * w.dz
		if not back or t > back then back = t end
	end
	local bodies = bodies_of(w)
	if not back or #bodies == 0 then return nil end
	local r, reach = model_radius(w), model_radius(s)
	local busy = {}
	for _, b in ipairs(bodies) do
		if b[1] * w.dx + b[2] * w.dz - r <= back + reach + CLEAR_MARGIN then
			local a = (b[1] - ox) * lanes[3] + (b[2] - oz) * lanes[4]
			busy[math.max(kl, math.min(kh, math.floor(a / q)))] = true -- (round(a / q - 0.5) = floor(a / q): the strip of cave 4)
		end
	end
	return busy
end

-- which lane (-1: the one on the minus side, 0: the other) closes alone now, and the walkers' names, or nil
function FIRE.half.check(s, cands)
	local lanes = s.lanes
	if s.half_closed or s.half_off or s.fire or not lanes or not s.steps or s.step < s.steps or lanes[8] ~= 0 or lanes[7] ~= 1 or lanes.from or lanes.vector or lanes.art
		or lanes.one_column or lanes.one_body or lanes.whole_front or s.columns_wait then return nil end
	local group, names, busy = FIRE.group_of(s), {}, {}
	for w in pairs(group) do
		if w.gone or not FIRE.quick.is(w) then return nil end
		local b = FIRE.half.busy(s, w)
		if not b then return nil end
		for k in pairs(b) do busy[k] = true end
		names[#names + 1] = w.label
	end
	if #names == 0 or busy[-1] == busy[0] then return nil end -- (both lanes in use: nothing yet; none: the quick close does it)
	for _, c in ipairs(cands) do
		if not group[c.w] and FIRE.quick.soon(s, c.w, c.along) then return nil end
	end
	table.sort(names)
	return busy[-1] and 0 or -1, table.concat(names, ', '), group
end

-- all the numbers of lanes into the table (as begin_lanes writes them) and every model to its place of this lanes at once
function FIRE.half.send(s, lanes)
	FIRE.write_frame(s, lanes)
	mr.write(state.tbl, s.at + E_DIRTY, mr.uint32(1))
	return send_stations(s, step_lanes(s, math.min(s.step or 1, s.steps or 1)), 0)
end

function FIRE.half.close(s, k, names, group)
	local lanes = s.lanes
	-- the split between the blocks that stay apart (across, from the origin): lane -1 closed -> the blocks -1 and 0 join, the split
	-- lies between 0 and 1 (+ P / 2); lane 0 closed -> between -1 and 0 (- P / 2)
	local split = (k == -1) and lanes[5] / 2 or -lanes[5] / 2
	local new = {}
	for i, v in pairs(lanes) do new[i] = v end
	new[1], new[2] = lanes[1] + lanes[3] * (split - 50000), lanes[2] + lanes[4] * (split - 50000)
	new[5], new[7] = 100000, 1
	new[8] = (k == -1) and 0 or -1 -- (the one-lane frame: left of the split n = 0, right n = 1, d = (n + bias) L)
	new[10] = (lanes[10] or 0) + 50000 - split
	s.lanes_full, s.lanes, s.half_closed, s.half_group = lanes, new, k, group
	local sent, why = FIRE.half.send(s, new)
	log(('HALF CLOSE %s: lane %d (%s side) closed behind %s, the other stays open | %s'):format(s.label, k, k == -1 and 'minus' or 'plus', names,
		sent > 0 and ('%d models sent at once'):format(sent) or ('not sent at once: ' .. tostring(why))))
end

-- back to the original lanes (a further walker comes, or the lanes are widened)
function FIRE.half.restore(s)
	if not s.half_closed or not s.lanes_full then return end -- (never deferred, like a widening)
	s.lanes, s.lanes_full, s.half_closed, s.half_off = s.lanes_full, nil, nil, true -- (not again on this opening)
	local sent, why = FIRE.half.send(s, s.lanes)
	log(('HALF CLOSE %s: both lanes open again | %s'):format(s.label, sent > 0 and ('%d models sent at once'):format(sent) or ('not sent at once: ' .. tostring(why))))
end

-- does walker w come for standing unit s (the ONE test serve picks its candidates by AND the lane for the line of fire asks: run 52's
-- OPEN / CLOSE 'a walker needs it' after 0.0 s was two tests that differed)? Returns how far ahead of w the middle of s is, or nil
function FIRE.candidate(s, w)
	if w == s or w.gone or not w.walks or w.stands or w.ethereal or w.alliance ~= s.alliance or not w.dx then return nil end
	if s.late and s.late[w] then return nil end
	if s.quick_gone and s.quick_gone[w] and FIRE.quick.still_gone(s, w) then return nil end
	return passing(w, s)
end

-- the units FIRE.candidate can pick for a standing unit of alliance a: this look's walker list (update()), or every unit outside a look
FIRE.no_walkers = {}
function FIRE.walkers(a)
	if state.walkers_at ~= state.ticks or not state.walkers_by then return state.units end
	return state.walkers_by[a] or FIRE.no_walkers
end

-- (085d, D-c) a further walker through the open lanes of s gets columns of its own once the columns of the first walker are over: they ended
-- (the first walker stopped or was ordered elsewhere: look() sets s.cols_next) or the first walker is through (no body inside s, s behind it: its
-- columns go off here). The columns start at the next look through s.columns_wait (serve's retry, 'COLUMNS LATE'). Not for lanes per file (vector),
-- not for the lane of the line of fire.
function FIRE.columns_next(s, cands)
	local lanes = s.lanes
	if not lanes or lanes.vector or s.fire or s.columns_wait or s.half_closed then return end
	local w1 = s.columns_of
	local nxt = nil
	s.cols_done = s.cols_done or {} -- (the walkers whose columns in these lanes are over: they are through, whatever passing() says while they leave)
	for _, c in ipairs(cands) do
		if c.w ~= w1 and not c.w.columns_for and c.w.walks and not s.cols_done[c.w] and (not nxt or c.along < nxt.along) then nxt = c end
	end
	if not nxt then return end
	if w1 and not s.cols_next and w1.walks and not w1.gone then
		local ok, inside = pcall(still_inside, s, w1)
		if ok and not inside and (s.x - w1.x) * w1.dx + (s.z - w1.z) * w1.dz < 0 then
			stop_columns(s)
			s.cols_done[w1] = true
			log(('  COLUMNS %s: the columns of %s are over (it is through), %s is next'):format(s.label, w1.label, nxt.w.label))
			s.cols_next = true
		end
	end
	if s.cols_next and not s.columns_of then
		s.cols_next = nil
		s.cols_done[nxt.w] = true
		s.columns_wait = { w = nxt.w, radius = model_radius(nxt.w) }
	end
end

