-- [artillery part: tested on its own by the mock test]
-- artillery standing in the way: its machines cannot step aside, so the lanes are the gaps between them and beside the
-- outer ones. The crewmen not working their machine step into their machine's strip across the way (into_strip), so a
-- gap only has to hold the lane and the machines; when it is narrower, the walker's columns narrow to fit it, down to
-- one file. guns: the machines across the walker's way (from its line); lane: the width the walker's columns would
-- like; min_lane: one file of the walker; gun_r: radius of a machine. Returns origin (across), q, kl, kh, lane: lane
-- centres at origin + (k + 0.5) q for k = kl.. kh, lane the width they get; or nil and why.
local function gun_gaps(guns, lane, gun_r, min_lane, bare)
	table.sort(guns)
	local m = #guns
	if m == 0 then return nil, 'its machines cannot be read' end
	local need = lane + 2 * gun_r + 2 * GUN_MARGIN -- a lane between two machines
	local q = need
	if m >= 2 then
		q = (guns[m] - guns[1]) / (m - 1)
		for i = 2, m do
			local gap = guns[i] - guns[i - 1]
			if math.abs(gap - q) > GUN_GAP_SLACK * q then
				return nil, ('its machines stand unevenly (%.1f m apart, %.1f on average)'):format(gap, q)
			end
		end
		if q < need then
			local fit = q - 2 * gun_r - 2 * GUN_MARGIN
			if fit < min_lane then
				-- one file squeezed between the machines, without margins: the bare width of one walker model (the warp grinders
				-- went into the crews of a warp lightning cannon whose machines stood 10 m apart)
				local tight = q - 2 * gun_r
				if not bare or tight < bare then
					return nil, ('its machines stand %.1f m apart: too close even for a single file of %.1f m between them'):format(q, bare or min_lane)
				end
				fit = tight
			end
			lane = fit
		end
	end
	return guns[1], q, -1, m - 1, lane
end

-- where a crewman goes, a across and t along the walker's way, both from the middle of its own machine: at the
-- machine (inside its strip across the way) it works it and stays; beside it, it steps into the strip, and out of
-- the machine's ring along the way if it would stand on the machine
local function into_strip(a, t, gun_r, crew_r)
	local strip = math.max(0, gun_r - crew_r)
	if math.abs(a) <= strip then return a, t end
	local na = a < 0 and -strip or strip
	local ring = gun_r + crew_r
	if na * na + t * t < ring * ring then
		local dt = math.sqrt(ring * ring - na * na)
		t = t < 0 and -dt or dt
	end
	return na, t
end

-- where a crewman at a (across, from the origin of gun_gaps) goes: out of the lane it stands in, to its machine's side
local function out_of_gap(a, q, kl, kh, half)
	local k = math.max(kl, math.min(kh, math.floor(a / q)))
	local c = (k + 0.5) * q
	if math.abs(a - c) >= half then return a end
	return a < c and c - half or c + half
end
-- [artillery part: tested on its own by the mock test]

-- where a model of a standing unit goes with these lanes open (key: the model, for artillery crews)
local function place_of(lanes, x, z, key, key2)
	if not lanes.art then
		local px, pz = shifted(lanes, x, z)
		-- 085i: the layout of a closed-up block (FIRE.layout): the correction to the formula's place, grown with the steps (key2: the rider of a mount)
		local c = lanes.layout and ((key and lanes.layout[key]) or (key2 and lanes.layout[key2]))
		if c then
			local f = lanes.lay_f or 1
			px, pz = px + c[1] * f, pz + c[2] * f
		end
		return px, pz
	end
	local gun = key and lanes.gun_of[key]
	if gun then
		-- along the way: (az, -ax) is the walker's heading
		local ax, az = lanes[3], lanes[4]
		local a, t = (x - gun[1]) * ax + (z - gun[2]) * az, (x - gun[1]) * az - (z - gun[2]) * ax
		local na, nt = into_strip(a, t, lanes.gun_r, lanes.crew_r)
		return gun[1] + na * ax + nt * az, gun[2] + na * az - nt * ax
	end
	local a = (x - lanes[1]) * lanes[3] + (z - lanes[2]) * lanes[4]
	local d = out_of_gap(a, lanes.q, lanes.kl, lanes.kh, lanes[6] / 2 + lanes.crew_r) - a
	return x + d * lanes[3], z + d * lanes[4]
end

-- the farthest a model of a standing unit has to go
local function farthest_shift(lanes)
	-- (085i: the models of the layout also walk back / forward a rank depth: the split takes as long as their way)
	return math.max(lanes.shift or (lanes[8] ~= 0 and lanes[6] / 2 or lanes[6] * lanes[7]), lanes.lay_move or 0)
end

-- the template of a unit: what a place of this unit looks like besides x / y / z (kept by cave 1), or nil and why
local function template(entry)
	local at = entry.at + E_TPL
	if mr.read_uint32(state.tbl, entry.at + E_SEQ) == 0 then return nil, 'the game has not handed out places in this unit yet' end
	for offset = 0x10, 0x1c, 4 do
		if mr.read_uint32(state.tbl, at + offset) ~= 0 then return nil, 'its places hang on an object' end
	end
	if not entry.tpl_bearing or turn(entry.tpl_bearing, entry.gb) > 1 then return nil, 'the unit was turned since its places were last handed out' end
	-- the words copied into the station record go as raw bytes (single precision would round big ones: see float_bytes)
	local words = mr.read(state.tbl, at + 0x20, 8)
	if #words ~= 8 then return nil, 'its place words cannot be read' end
	return { facing = words:byte(3) + words:byte(4) * 256, facing_bytes = byte_sub(words, 3, 4) .. '\0\0', d24 = mr.read_uint32(state.tbl, at + 0x24),
		d24_bytes = byte_sub(words, 5, 8), k2c = mr.read_uint32(state.tbl, at + 0x2c), c5c = mr.read_uint32(state.tbl, entry.at + E_C5C),
		c5c_bytes = mr.read(state.tbl, entry.at + E_C5C, 4), c63 = mr.read_uint32(state.tbl, entry.at + E_C63) % 256 }
end

local function battle_tick(model)
	local ok, tick = pcall(function()
		local a = mr.read_pointer(model, 0x58)
		if mr.is_null(a) then return nil end
		local b = mr.read_pointer(a, 0x440)
		if mr.is_null(b) then return nil end
		return mr.read_uint32(b, 0x98)
	end)
	return ok and tick or nil
end

-- leaves a job for every model of the unit: "your station is <place>"; cave 3 hands it to the game when the model
-- ticks. lanes = nil sends the models back to the places noted when the lanes were opened.
-- Returns how many jobs were left, or 0 and why.
-- prev (085d, a gap update of the lane for the line of fire): the lanes the models were sent to last; a model whose place moves less than
-- TUNE.FIRE_MOVE_MIN from there gets no job (not while jobs of the last send are still waiting: they are void now). s.send_seen: the models
-- looked at, jobs: the ones sent.
local function send_stations(s, lanes, wait, prev)
	local t_sent = diag.t()
	local prev_sw = diag.sw('sends')
	if prev and (s.jobs_at or not lanes or lanes.art) then prev = nil end
	s.send_seen = 0
	mr.write(state.tbl, s.at + E_PENDING, mr.uint32(0)) -- older jobs are void; nobody looks at the jobs while they are written
	mr.write(state.tbl, s.at + CN.E_NPLACES, mr.uint32(0)) -- 085i: nor at the table of places while it is written (and a send that returns early leaves none)
	local tpl, why = template(s)
	if not tpl then diag.sw(prev_sw) return 0, why end
	if s.marched then diag.sw(prev_sw) return 0, 'it marched off with lanes open: nobody is sent (the noted places are far behind)' end -- (085q A3)
	local ml = model_list(s) -- (O5: the model pointers, hex keys and carriers from the cache)
	if not ml then diag.sw(prev_sw) return 0, 'its models cannot be read' end
	if not s.base then
		if not lanes then diag.sw(prev_sw) return 0, 'no places noted' end
		s.base, s.base_men = {}, s.men
	end
	local jobs, tick = 0, nil
	local job_models = {}
	s.job_models = job_models
	s.via_mount = 0
	local given = {} -- one job per walking body: the riders of one carrier share it
	-- 085i: the table of places of cave 1 (models of the layout, with the place of this step); empty while it is written and when nothing is laid out
	local table_n, with_table = 0, lanes and lanes.layout and not lanes.art
	-- (O5: the parts of the station record that do not depend on the model, once per send; the kind word by the model's own word: 12 or not)
	local mid, tail = u32(0) .. string.rep('\0', 16) .. tpl.facing_bytes, u32(0) .. u32(0)
	local kinds = {}
	for _, own in ipairs({ 12, 0 }) do
		local kind = own
		if tpl.c63 ~= 0 then
			kind = nil -- the unit's own kind word, as it is
		elseif tpl.k2c == 5 then kind = 0x67
		elseif tpl.k2c == 6 then kind = 0x68
		elseif tpl.k2c == 7 then kind = 0x69
		elseif tpl.k2c == 8 then kind = 5
		elseif tpl.k2c == 9 then kind = 6
		end
		kinds[own] = (kind and u32(kind) or tpl.c5c_bytes) .. tpl.d24_bytes
	end
	for index = 1, ml.n do
		if jobs >= CAP then break end
		local model = ml.ptr[index]
		local key, rider, rkey = nil, nil, nil
		if model then
			-- a rider does not walk by itself (its tick skips the station code): its mount gets the job (run 11)
			local cached = ml.cr[index]
			local cr = not s.crewed and FIRE.carrier_of(s, ml, index)
			if cached ~= nil and not s.crewed then -- (a cached carrier is checked with ONE read of +0x2e0 - a rider that lost or
				-- changed its mount since the list was cached gets its entry filled again, as FIRE.carrier_of fills it; crews keep their own path)
				local now = mr.read_pointer(model, 0x2e0)
				local null = mr.is_null(now)
				if (cr and (null or hex(now) ~= cr[2])) or (not cr and not null) then
					if not null and hex(mr.read_pointer(now, 0x2e8)) == s.key then cr = { now, hex(now) } else cr = false end
					ml.cr[index] = cr
				end
			end
			rider, rkey = model, ml.key[index] -- (085i: the layout is keyed by the rider)
			key = rkey
			if cr then model, key = cr[1], cr[2] end
			if given[key] then
				key = nil
			else
				given[key] = true
				if cr then s.via_mount = s.via_mount + 1 end
			end
		end
		if key then
			local base = s.base[key]
			if not base and lanes then
				local x, y, z = get_xyz(model)
				-- (a model read far from the unit's middle, e.g. at its old place right after a teleport, gets no job:
				-- it would be sent to a place shifted from where it is not)
				if x and y and z and near_unit(s, x, z) then
					base = { x, y, z }
					s.base[key] = base
					if s.crewed then -- where it stands beside its machine (the machine may be pushed meanwhile)
						local machine = mr.read_pointer(model, 0x2e0)
						if not mr.is_null(machine) then
							local mx, _, mz = get_xyz(machine)
							if mx and mz then base.machine, base.dx, base.dz = machine, x - mx, z - mz end
						end
					end
				end
			end
			local x, z = base and base[1], base and base[3]
			if base and lanes then x, z = place_of(lanes, x, z, key, rkey) end
			-- 085i: a model of the layout is written to the unit's table of places (cave 1 hands it this place when the game hands out places); a rider's mount too
			if base and with_table and (lanes.layout[key] or (rkey and lanes.layout[rkey])) and table_n < CN.PLACE_CAP then
				local rec = float_bytes(x) .. float_bytes(z)
				mr.write(s.places_at, table_n * CN.PLACE_REC, model)
				mr.write(s.places_at, table_n * CN.PLACE_REC + 8, rec)
				table_n = table_n + 1
				if rider and key ~= rkey and table_n < CN.PLACE_CAP then
					mr.write(s.places_at, table_n * CN.PLACE_REC, rider)
					mr.write(s.places_at, table_n * CN.PLACE_REC + 8, rec)
					table_n = table_n + 1
				end
			end
			-- back at the closing a crewman goes to its place beside its machine, where that machine stands now, found through
			-- its own carrier now (the noted places are stale when a machine was pushed; a noted machine pointer may be stale
			-- too). No job when its machine is another
			-- one, is unreadable, or the place is not near the unit: the game's own places hold then
			if base and not lanes and s.crewed then
				local now = mr.read_pointer(model, 0x2e0)
				local mx, mz = nil, nil
				if base.machine and not mr.is_null(now) and hex(now) == hex(base.machine) then
					local _
					mx, _, mz = get_xyz(now)
				end
				if mx and mz and near_unit(s, mx + base.dx, mz + base.dz) then x, z = mx + base.dx, mz + base.dz else base = nil end
			end
			-- a crewman gets a job only when it must leave a lane, and is sent back only when it did; the others keep the game's
			-- own places
			if base and s.crewed then
				s.crew_moved = s.crew_moved or {}
				if lanes then
					if (x - base[1]) ^ 2 + (z - base[3]) ^ 2 < 0.09 then base = nil else s.crew_moved[key] = true end
				elseif not s.crew_moved[key] then
					base = nil
				end
			end
			if base and prev then
				s.send_seen = s.send_seen + 1
				local px, pz = place_of(prev, base[1], base[3], key, rkey)
				if (x - px) ^ 2 + (z - pz) ^ 2 < TUNE.FIRE_MOVE_MIN * TUNE.FIRE_MOVE_MIN then base = nil end
			end
			if base then
				tick = tick or battle_tick(model) or 0
				-- the kind of the order, as the game works it out (0x3279824)
				local kind_bytes = kinds[(mr.read_uint32(model, 0x318) == 12) and 12 or 0]
				local xb = float_bytes(x)
				if not base.yb then base.yb = float_bytes(base[2]) end -- (O5: the y of a noted place never changes)
				local record = xb .. base.yb .. float_bytes(z) .. mid .. kind_bytes .. u32((tick + math.random(0, wait)) % 4294967296) .. tail
				-- a record of another length would hand the game shifted words (runs 24-27): no job at all then
				if #record ~= JOB - JOB_RECORD then error(('station record of %d bytes'):format(#record), 0) end
				mr.write(s.jobs, jobs * JOB + JOB_RECORD, record)
				mr.write(s.jobs, jobs * JOB, model)
				jobs = jobs + 1
				if jobs <= 16 then job_models[jobs] = key end -- for the log: a crash dump names the model it was in
			end
		end
	end
	mr.write(state.tbl, s.at + CN.E_NPLACES, mr.uint32(table_n)) -- (085i: from now on cave 1 looks the models up)
	mr.write(state.tbl, s.at + E_NJOBS, mr.uint32(jobs))
	mr.write(state.tbl, s.at + E_PENDING, mr.uint32(jobs))
	if jobs > 0 and not state.jobs_any then -- cave 3 looks for jobs from now on (update switches it back)
		mr.write(state.tbl, CN.JOBS_ANY, mr.uint32(1))
		state.jobs_any = true
	end
	s.jobs_at = state.ticks
	if jobs > 0 then s.send_id, s.send_at, s.send_lanes = (s.send_id or 0) + 1, state.ticks, lanes end -- (085q B4: the latest send, for FIRE.abort_watch)
	state.sent_look = state.sent_look + jobs
	diag.add('sends', t_sent)
	diag.sw(prev_sw)
	return jobs, tpl
end

-- a look sends at most TUNE.SEND_MAX models: once that many went out, a WHOLE closing-type send (closing up, quick close, half close /
-- restore) waits for the next look (never half a send: send_stations voids the pending jobs; never an opening, a step or a widening)
-- (a send deferred 3 looks in a row is sent at the next one whatever the look has sent: s.defer_n)
function FIRE.busy_sending(s)
	if state.sent_look >= TUNE.SEND_MAX and (s.defer_n or 0) < 3 then
		s.defer_n = (s.defer_n or 0) + 1
		state.deferred = state.deferred + 1
		return true
	end
	s.defer_n = 0 -- (the send happens now)
	return false
end

