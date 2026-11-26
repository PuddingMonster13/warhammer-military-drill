-- installing ------------------------------------------------------------------------------------------------------

local function install()
	for _, name in ipairs(NEEDED) do
		if type(mr[name]) ~= 'function' then error('this memreader has no ' .. name, 0) end
	end
	if not mr.base then error('this memreader does not tell where the game is loaded', 0) end
	local address, count = mr.find_pattern(P_UID)
	if not address or count ~= 1 then error('unit id code found ' .. tostring(count) .. ' times', 0) end
	state.uid_offset = mr.read_uint32(mr.add(address, UID_OFF), 0)
	if type(state.uid_offset) ~= 'number' or state.uid_offset < 8 or state.uid_offset > 0x100000 then error('implausible unit id offset', 0) end
	if float_bytes(1) ~= '\0\0\128\63' or float_bytes(-2.5) ~= '\0\0\32\192' or float_bytes(0.1) ~= '\205\204\204\61'
		or float_bytes(-214.53) ~= '\174\135\86\195' or s32(-1) ~= '\255\255\255\255' or s32(-3) ~= '\253\255\255\255' then error('float conversion is wrong', 0) end
	state.single = (16777217 == 16777216) -- true when the game's Lua numbers are single precision (logged at the start)
	if u32(1065353216) ~= '\0\0\128\63' then error('byte conversion is wrong', 0) end
	if float_of('\0\0\128\63', 1) ~= 1 or float_of('\0\0\32\192', 1) ~= -2.5 or float_of('\174\135\86\195', 1) ~= float_of(float_bytes(-214.53), 1)
		or float_of('\0\0\0\0', 1) ~= 0 or float_of('\255\255\255\255', 1) ~= nil or float_of('\0\0\128\127', 1) ~= nil then error('float decoding is wrong', 0) end
	local set_station = find_site(mr, STATION_FN)
	for _, site in ipairs(SITES) do site.at = find_site(mr, site) end
	local carrot_ret = find_site(mr, CARROT_SITE)
	local found = 0
	for _, site in ipairs(SITES) do
		site.info = mr.hook_info(site.at)
		if site.info and site.name == 'walk_to' and (site.info.kind ~= 'cave' or not site.info.cave or mr.read(site.info.cave, #HEAD + 8, #site.tail) ~= site.tail) then
			site.skip = true -- another mod (e.g. the diagnostic probe) hooks "walk to": no columns, the rest works
			log('WALKER COLUMNS OFF: something else hooks the game\'s "walk to" (remove !units_diag_probe_debug.pack)')
		elseif site.info and site.name == 'ghost_pass' and (site.info.kind ~= 'cave' or not site.info.cave or mr.read(site.info.cave, #HEAD + 8, #site.tail) ~= site.tail) then
			site.skip, GHOST.off = true, true -- something else hooks the collision pass: no ghosts, the rest works
			-- (085l: our own cave of an older build - our head, our table - is told apart: the game must be restarted for the ghosts and the pair ghost)
			-- (only a known table that matches proves it ours; with no other cave hooked - state.tbl nil - the head alone could be anyone's)
			local own = site.info.kind == 'cave' and site.info.cave and mr.read(site.info.cave, 0, #HEAD) == HEAD
			if own and state.tbl then own = hex(mr.read_pointer(site.info.cave, #HEAD)) == hex(state.tbl) end
			if own and state.tbl then
				log('GHOST PASS OFF: the collision pass holds a Military Drill cave of an older build (no ghosts, no pair ghost): restart the game')
			elseif own then
				log('GHOST PASS OFF: something else hooks the collision pass, or an older Military Drill cave (no ghosts, no pair ghost): restart the game')
			else
				log('GHOST PASS OFF: something else hooks the game\'s collision pass')
			end
		elseif site.info then
			if site.info.kind ~= 'cave' or not site.info.cave then error('something else hooks ' .. site.name, 0) end
			if mr.read(site.info.cave, #HEAD + 8, #site.tail) ~= site.tail then error('a cave of another version is in place: restart the game', 0) end
			local tbl = mr.read_pointer(site.info.cave, #HEAD)
			if mr.is_null(tbl) or (state.tbl and hex(tbl) ~= hex(state.tbl)) then error('caves without a common table: restart the game', 0) end
			state.tbl = tbl
			found = found + 1
		end
	end
	if found > 0 then
		-- the list still names the units of the last battle: empty it before anything else
		mr.write(state.tbl, ENABLE, mr.uint32(0))
		mr.write(state.tbl, CN.WALKERS, mr.uint32(0))
		mr.write(state.tbl, CN.JOBS_ANY, mr.uint32(0))
		mr.write(state.tbl, GHOST.COUNT, mr.uint32(0))
		mr.write(state.tbl, GHOST.PASS.COUNT, mr.uint32(0)) -- (085l: the pair list)
		mr.write(state.tbl, LIST, string.rep('\0', TABLE_SIZE - LIST))
		log(found .. ' caves of an earlier battle of this session found, reusing them')
	else
		state.tbl = mr.game_alloc(TABLE_SIZE) -- zeroed = switched off; never freed, the caves stay for the game session
	end
	-- the game routine cave 3 calls, and the memory for the jobs (one block for the whole game session)
	mr.write(state.tbl, SET_STATION, set_station)
	state.pool = mr.read_pointer(state.tbl, POOL)
	if mr.is_null(state.pool) then
		state.pool = mr.game_alloc(POOL_SIZE)
		mr.write(state.tbl, POOL, state.pool)
	end
	state.pplace = mr.add(state.pool, MAX_UNITS * CAP * JOB) -- 085i: the place tables follow the jobs in the same block
	mr.write(state.tbl, CARROT_RET, carrot_ret)
	put_float(HALF, 0.5)
	for _, site in ipairs(SITES) do -- cave 5 jumps here for a skipped pair (the end of the pair handler of the collision pass)
		if site.name == 'ghost_pass' then mr.write(state.tbl, GHOST.TO, mr.add(site.at, GHOST.SKIP_OFF)) end
	end
	state.columns = true
	for _, site in ipairs(SITES) do
		if site.skip and site.name == 'walk_to' then state.columns = false end
		if not site.info and not site.skip then
			local ok, problem = pcall(mr.code_cave, site.at, HEAD .. raw8(state.tbl) .. site.tail)
			if not ok then error('memreader refused the cave ' .. site.name .. ': ' .. tostring(problem), 0) end
			log('cave installed: ' .. site.name)
		end
	end
	if mr.read_uint32(state.tbl, ENABLE) ~= 0 or not mr.is_null(mr.read_pointer(state.tbl, LIST)) then error('the table is not empty', 0) end
	for _, offset in ipairs(COUNTERS) do state.last[offset] = mr.read_uint32(state.tbl, offset) end
end

-- units -------------------------------------------------------------------------------------------------------------

local function unit_pointer(unit)
	local pointer = mr.read_pointer(mr.ud_topointer(unit), 8)
	if mr.is_null(pointer) or mr.read_uint32(pointer, state.uid_offset) ~= unit:unique_ui_id() then return nil end
	return pointer
end

local function yes(unit, method)
	local ok, value = pcall(function() return unit[method](unit) end)
	return ok and value == true
end

-- unit:has_attribute(key) of the battle interface (an error / no such method: false)
function FIRE.attr(unit, key)
	local ok, value = pcall(function() return unit:has_attribute(key) end)
	return ok and value == true
end

-- is the model of a unit of another mod as big as monstrous ones (FIRE.kind_radius, from the vanilla tables)? 'mi': the larger of man / carrier,
-- 'mc': the carrier's (the man's without one), as model_radius reads them; unreadable: not big (its 0.6 lies under both). Returns whether and the text
function FIRE.big_as(entry, kind)
	local ok, r, carried, unread = pcall(FIRE.model_radius, entry)
	if not (ok and r) or unread then return false, 'radius not readable', true end -- (the 3rd value = unreadable - model_radius's 0.6 stand-in -, collect_units asks again later)
	local size = kind == 'mc' and (carried or r) or r
	return size >= FIRE.kind_radius[kind], ('%s radius %.2f, %s from %.2f'):format(kind == 'mc' and 'mount' or 'model', size, kind, FIRE.kind_radius[kind])
end

-- a unit whose game object is no longer the one listed (gone from the battle), or that cannot be read any more: its
-- line stays (the list must not end early) but names no unit, so the caves pass it by; the script leaves it alone
-- (085o: the line is free for a new unit TUNE.SLOT_REST looks later; the key is remembered in state.keys - listed again, flaps, for_good: never again)
-- (085p: state.keys by address AND unique_ui_id - FIRE.key_of -: another unit at that address is a new key; state.addrs: the address's last drop-out)
function FIRE.key_of(key, uid)
	return key .. '/' .. tostring(uid)
end

local function retire(entry, why, for_good)
	if entry.gone then return end -- (085o: once only: the entry of a reused line points at the TOMB, whose Unit* is never written)
	entry.gone, entry.stands, entry.walks, entry.lane, entry.jobs_at, entry.narrow, entry.nfg = true, false, false, 0, nil, nil, nil
	entry.gone_at = state.ticks
	mr.write(state.tbl, entry.at + E_L, mr.uint32(0))
	mr.write(state.tbl, entry.at + CN.E_NPLACES, mr.uint32(0))
	mr.write(state.tbl, entry.at + E_PENDING, mr.uint32(0))
	mr.write(state.tbl, entry.at + E_WQ, mr.uint32(0))
	mr.write(state.tbl, entry.at, '\1\0\0\0\0\0\0\0')
	if entry.columns_for then entry.columns_for.columns_of, entry.columns_for.col_zone, entry.columns_for = nil, nil, nil end
	local w = entry.columns_of
	if w then
		mr.write(state.tbl, w.at + E_WQ, mr.uint32(0))
		w.columns_for, entry.columns_of, entry.col_zone = nil, nil, nil
	end
	if GHOST.PASS.list[1] then pcall(GHOST.PASS.drop_unit, entry) end -- (085l: its pairs end at once, a := 0)
	state.keys, state.addrs = state.keys or {}, state.addrs or {}
	local kk = FIRE.key_of(entry.key, entry.uid)
	local k = state.keys[kk] or {}
	state.keys[kk], k.gone_at, k.uid, k.never = k, state.ticks, entry.uid, k.never or for_good
	state.addrs[entry.key] = state.ticks
	log(('LEFT OUT %s %s: %s'):format(entry.label, (k.never or not TUNE.RELIST) and 'for good' or 'until it can be listed again', tostring(why))) -- (085p: was 'from now on', untrue once it can come back)
end

-- (085o) the line for a new unit: a fresh one while fewer than TUNE.LIST_CAP are used (as before 085o), else the lowest line given up
-- at least TUNE.SLOT_REST looks ago in the fighting (the clock stands before it while the caves may run). Returns the 0-based slot and
-- the entry that had it (nil for a fresh line), or nil when every line is taken
function FIRE.free_slot()
	if state.slots < TUNE.LIST_CAP then return state.slots, nil end
	if not state.fighting then return nil end
	for i, e in ipairs(state.units) do
		if e.gone and state.ticks - (e.gone_at or state.ticks) >= TUNE.SLOT_REST then return i - 1, e end
	end
	return nil
end

-- (085o) bytes +8 .. ENTRY of a line as a never-used one holds them after collect_units (A x 1, P BLOCK, the wait, the job and place
-- pointers of its slot, all else 0), in ONE write while its Unit* is 1: no cave ever sees a line half old, half new. Built from
-- small parts (float_bytes, u32, raw8: nothing above 2^24)
function FIRE.slot_body(entry)
	local function zeros(n) return string.rep('\0', n) end
	local body = zeros(E_AX - 8) .. float_bytes(1) .. zeros(E_P - E_AX - 4) .. float_bytes(BLOCK) .. zeros(E_WAIT - E_P - 4) .. u32(WAIT_TICKS)
		.. zeros(E_JOBS - E_WAIT - 4) .. raw8(entry.jobs) .. zeros(CN.E_PLACES - E_JOBS - 8) .. raw8(entry.places_at) .. zeros(ENTRY - CN.E_PLACES - 8)
	if #body ~= ENTRY - 8 then error(('the body of a line is %d bytes, not %d'):format(#body, ENTRY - 8), 0) end
	return body
end

-- (085o) a unit that had men and has had none for TUNE.SLOT_SPENT looks, with no lanes, no columns and no narrowing, gives its line up
-- (while units wait for one; the waiting unit is listed at a later collect, after the rest). Its key is 'spent': listed again only with men
function FIRE.evict_spent()
	for _, e in ipairs(state.units) do
		if not e.gone and e.had_men and e.zero_since and state.ticks - e.zero_since >= TUNE.SLOT_SPENT and e.lane == 0 and not e.columns_for and not e.columns_of and not e.narrow then
			retire(e, 'no men left, its line is free')
			state.keys[FIRE.key_of(e.key, e.uid)].spent = true
		end
	end
end

-- (085o) a key listed again: the log-once / plan caches keyed by key strings forget it (the line of fire's pairs, the G2? lines)
function FIRE.forget_key(key)
	local function has(text)
		if type(text) ~= 'string' then return false end
		for i = 1, #text - #key + 1 do
			if byte_sub(text, i, i + #key - 1) == key then return true end
		end
		return false
	end
	local function drop(cache)
		for k in pairs(cache or {}) do
			if has(k) then cache[k] = nil end
		end
	end
	local f = state.fire
	if f then
		drop(f.said)
		drop(f.cross_said)
	end
	for _, e in ipairs(state.units) do drop(e.stops_said) end
end

-- (085o, test build) the unit list in one line, when it changed since the last report
function FIRE.census()
	local live, free, spent = 0, 0, 0
	for _, e in ipairs(state.units) do
		if e.gone then free = free + 1 else live = live + 1 end
	end
	for _, k in pairs(state.keys or {}) do
		if k.spent then spent = spent + 1 end
	end
	state.peak = math.max(state.peak or 0, live)
	local text = ('UNITS %d listed, %d live, %d free, %d spent, peak %d of %d'):format(state.slots, live, free, spent, state.peak, TUNE.LIST_CAP)
	if text ~= state.census then
		state.census = text
		log(text)
	end
end

-- every unit of the battle whose game object is confirmed through its id gets a line in the table (lanes closed)
-- (085o: only the live lines block a key; a key that dropped out - state.keys - is listed again when TUNE.RELIST, unless spent with no
-- men, for good, or flapping; 085p: and only when it reads back. With every line taken a new unit waits: a LEFT OUT line when their number
-- changes, and spent units give theirs up)
local function collect_units()
	local known = {}
	state.keys = state.keys or {}
	local keys, waiting, first_wait = state.keys, 0, nil
	for _, entry in ipairs(state.units) do
		if not entry.gone then -- still the same game object? (a unit that left the battle may be freed)
			local ok, pointer = pcall(unit_pointer, entry.unit)
			if not ok or not pointer or hex(pointer) ~= entry.key then retire(entry, 'its game object is not the listed one any more') end
		end
		if not entry.gone then known[entry.key] = entry end
		-- (a unit of another mod whose radius was not readable when it was listed - script load, before deployment - gets its size
		-- part chosen again: inf / mi or cav / mc only, while it has no lanes and no columns. char / art never change here: character / crewed stay)
		if entry.kind_retry and not entry.gone and entry.lane == 0 and not entry.columns_for and not entry.narrow then
			local big, size, unread = FIRE.big_as(entry, entry.kind == 'cav' and 'mc' or 'mi')
			if not unread then
				entry.kind_retry = nil
				local kind = entry.kind == 'cav' and (big and 'mc' or 'cav') or (big and 'mi' or 'inf')
				if kind ~= entry.kind then
					entry.kind = kind
					log(('unit of another mod %s now kind %s (radius readable: %s)'):format(entry.label, kind, size))
				end
			end
		end
	end
	local alliances = bm.battle:alliances()
	for a = 1, alliances:count() do
		local armies = alliances:item(a):armies()
		for b = 1, armies:count() do
			local army = armies:item(b)
			local list = army:units()
			for index = 1, list:count() do
				local unit = list:item(index)
				local ok, pointer = pcall(unit_pointer, unit)
				local key = ok and pointer and hex(pointer)
				local k = key and keys[FIRE.key_of(key, unit:unique_ui_id())] -- (085p: the same unit only; another one at its address is new)
				local skip, slot, old = not key or known[key], nil, nil
				if not skip and k then -- (085o: a key that dropped out before)
					skip = not TUNE.RELIST or k.never
					if not skip then -- (085p: back only when it reads back - a number of men without an error -; left out with no men (spent): back only with men)
						local okn, men = pcall(function() return unit:number_of_men_alive() end)
						skip = not (okn and type(men) == 'number' and (men > 0 or not k.spent))
					end
				end
				if not skip then
					slot, old = FIRE.free_slot()
					if not slot then
						waiting, first_wait = waiting + 1, first_wait or ('A%d.%d.%d %s'):format(a, b, index, tostring(unit:type()))
					elseif k and state.ticks - k.gone_at <= TUNE.FLAP_LOOKS and (k.flaps or 0) >= TUNE.FLAP_MAX then
						k.never, slot = true, nil
						log(('LEFT OUT A%d.%d.%d %s for good: it dropped out and came back %d times within %.0f s'):format(a, b, index, tostring(unit:type()), k.flaps + 1, TUNE.FLAP_LOOKS * TICK_MS / 1000))
					end
				end
				if slot then
					if k then
						if state.ticks - k.gone_at <= TUNE.FLAP_LOOKS then k.flaps = (k.flaps or 0) + 1 end
						k.spent = nil
					end
					local entry = { key = key, unit = unit, pointer = pointer, alliance = a, army = army, shot_at = -1000, lane = 0, quiet = 0, closed_at = -100000,
						label = ('A%d.%d.%d %s'):format(a, b, index, tostring(unit:type())), at = LIST + ENTRY * slot, uid = unit:unique_ui_id(),
						jobs = mr.add(state.pool, slot * CAP * JOB), places_at = mr.add(state.pplace, slot * CN.PLACE_CAP * CN.PLACE_REC), machine = yes(unit, 'is_war_machine'),
						expendable = EXPENDABLE[tostring(unit:type())] == true or yes(unit, 'is_expendable') or FIRE.attr(unit, 'expendable'), kind = KIND[tostring(unit:type())], ethereal = FIRE.ethereal[tostring(unit:type())] == true }
					-- lords and heroes never make way (by type; a unit not in the game's tables: by the script's own idea)
					if entry.kind == nil then -- a unit of another mod (not in the vanilla tables): the game's own vanilla marks
						local ok, caste = pcall(function() return unit:unit_caste() end) -- (not in battle so far: kept for a later game version)
						caste = ok and type(caste) == 'string' and caste or nil
						local okc, class = pcall(function() return unit:unit_class() end)
						class = okc and type(class) == 'string' and class or nil
						-- (the battle_unit tests is_chariot / is_cavalry / is_infantry / is_war_beasts; monstrous by the model radius)
						local by, big, size, unread = nil, false, nil, nil
						-- (ONE model at listing - alive, or the initial count while that reads 0 before deployment - is 'one' unless char / art / veh first: char by
							-- is_commanding_unit / class com / caste, art by is_artillery / class art, veh by caste / is_chariot / class chariot)
						local okn, men = pcall(function() return unit:number_of_men_alive() end)
						if not (okn and type(men) == 'number' and men > 0) then
							okn, men = pcall(function() return unit:initial_number_of_men() end)
						end
						local one = okn and men == 1
						if yes(unit, 'is_commanding_unit') then entry.kind, by = 'char', 'is_commanding_unit()'
						elseif class == 'com' then entry.kind, by = 'char', 'unit_class() com'
						elseif yes(unit, 'is_artillery') then entry.kind, by = 'art', 'is_artillery()'
						elseif class and class:sub(1, 3) == 'art' then entry.kind, by = 'art', 'unit_class() art'
						elseif caste and CASTE_KIND[caste] and not (one and CASTE_KIND[caste] ~= 'char' and CASTE_KIND[caste] ~= 'veh') then entry.kind, by = CASTE_KIND[caste], 'unit_caste()'
						elseif yes(unit, 'is_chariot') then entry.kind, by = 'veh', 'is_chariot()'
						elseif class == 'chariot' then entry.kind, by = 'veh', 'unit_class() chariot'
						elseif one then entry.kind, by = 'one', 'one model'
						elseif yes(unit, 'is_cavalry') then
							big, size, unread = FIRE.big_as(entry, 'mc')
							entry.kind, by = big and 'mc' or 'cav', 'is_cavalry(), ' .. size
						elseif yes(unit, 'is_infantry') or yes(unit, 'is_war_beasts') then
							big, size, unread = FIRE.big_as(entry, 'mi')
							entry.kind, by = big and 'mi' or 'inf', (yes(unit, 'is_infantry') and 'is_infantry(), ' or 'is_war_beasts(), ') .. size
						else entry.kind, by = 'one', 'no clear mark' end -- no clear vanilla mark (monsters, anything unclear): one lane, the walker in one column
						entry.guessed, entry.kind_retry = true, unread or nil
						state.guessed = (state.guessed or 0) + 1
						log(('unit of another mod %s: kind %s (unit_class() %s, unit_caste() %s) - by %s'):format(entry.label, entry.kind, class or 'gives nothing', caste or 'gives nothing', by))
					end
					entry.character = entry.kind == 'char'
					-- a crew that walks on foot beside its machine: artillery only (is_war_machine is also true for chariot-like
					-- machines whose crew RIDE, e.g. a Doomwheel; those make way through their carrier like a chariot)
					entry.crewed = entry.kind == 'art'
					-- the numbers first (lanes closed), the unit last: the caves only find complete lines
					if old then -- (085o: a line given up: its whole body in one write while its Unit* is 1, then the unit; the old entry's stale paths go to the TOMB)
						old.at = CN.TOMB
						mr.write(state.tbl, entry.at + 8, FIRE.slot_body(entry))
						mr.write(state.tbl, entry.at, pointer)
						state.units[slot + 1] = entry
					else
						put_float(entry.at + E_OX, 0)
						put_float(entry.at + E_OZ, 0)
						put_float(entry.at + E_AX, 1)
						put_float(entry.at + E_AZ, 0)
						put_float(entry.at + E_P, BLOCK)
						mr.write(state.tbl, entry.at + E_L, mr.uint32(0))
						mr.write(state.tbl, entry.at + E_N, mr.uint32(0))
						mr.write(state.tbl, entry.at + E_DIRTY, mr.uint32(0))
						mr.write(state.tbl, entry.at + E_WAIT, mr.uint32(WAIT_TICKS))
						mr.write(state.tbl, entry.at + E_BIAS, mr.uint32(0))
						mr.write(state.tbl, entry.at + E_G, mr.uint32(0))
						mr.write(state.tbl, entry.at + E_S0, mr.uint32(0))
						mr.write(state.tbl, entry.at + E_PENDING, mr.uint32(0))
						mr.write(state.tbl, entry.at + E_NJOBS, mr.uint32(0))
						mr.write(state.tbl, entry.at + E_JOBS, entry.jobs)
						mr.write(state.tbl, entry.at + CN.E_NPLACES, mr.uint32(0))
						mr.write(state.tbl, entry.at + CN.E_PLACES, entry.places_at)
						mr.write(state.tbl, entry.at, pointer)
						state.slots = state.slots + 1
						state.units[#state.units + 1] = entry
					end
					known[entry.key] = entry
					local gone_at = k and k.gone_at or (state.addrs or {})[key] -- (085p: the address of a unit that dropped out: another unit now)
					if gone_at then
						pcall(FIRE.forget_key, key)
						log(('LISTED AGAIN %s%s (%s, %.1f s after it dropped out)'):format(entry.label, old and (' in the line of ' .. old.label) or '',
							k and 'the same unit' or 'another unit at its address', (state.ticks - gone_at) * TICK_MS / 1000))
					elseif old then
						log(('LISTED %s in the line of %s (free %.1f s)'):format(entry.label, old.label, (state.ticks - old.gone_at) * TICK_MS / 1000))
					end
				end
			end
		end
	end
	if waiting > 0 then -- (085o: while units wait; 085p: the line only when their number changed since the last collect - small logs)
		if waiting ~= state.waiting then
			log(('LEFT OUT: the unit list is full (%d lines): %d units wait, the first %s; they make no way and get no lanes until a line is free'):format(TUNE.LIST_CAP, waiting, first_wait))
		end
		FIRE.evict_spent()
	end
	state.waiting = waiting
end

local function turn(a, b) -- degrees between two bearings
	local d = math.abs(a - b) % 360
	return d > 180 and 360 - d or d
end

-- (log) diagnostics, each logs only (one table: the main chunk is near the 200 locals of the game's Lua)
local diag = {}

-- (test build) the time of a look by phase, for the PERF line: where the time goes (the release build does not time)
function diag.t()
	return (not RELEASE.on) and os.clock() or 0
end

function diag.add(name, t0)
	if RELEASE.on then return end
	local d = os.clock() - t0
	state.ph[name] = (state.ph[name] or 0) + d
	state.ph_look[name] = (state.ph_look[name] or 0) + d
end

-- (test build) the time INSIDE serve by sub-phase, exclusive: only one sub-phase runs at a time. diag.sw_begin() starts serve of one unit
-- ('rest'), diag.sw(name) switches to a sub-phase and returns the one it interrupted (switch back with diag.sw(that)); outside serve it does
-- nothing (returns nil). The times are in state.ph['sv_' .. name]
function diag.sw_begin()
	if RELEASE.on then return end
	state.sw_name, state.sw_at = 'rest', os.clock()
end

function diag.sw(name)
	local prev = state.sw_name
	if RELEASE.on or not prev then return nil end
	local now = os.clock()
	local key = 'sv_' .. prev
	local d = now - state.sw_at
	state.ph[key] = (state.ph[key] or 0) + d
	state.ph_look[key] = (state.ph_look[key] or 0) + d
	state.sw_name, state.sw_at = name or prev, now
	return prev
end

function diag.sw_end()
	if RELEASE.on or not state.sw_name then return end
	diag.sw(state.sw_name)
	state.sw_name = nil
end

-- one check under pcall: its time counts apart (PERF "diagnostics"), its first error is logged once (a check that fails
-- silently looks like a check that found nothing)
function diag.run_check(name, check, arg)
	if RELEASE.on and not ((name == 'missed' or name == 'shape') and RELEASE.level >= 2) then return end
	local started = os.clock()
	local ok, problem = pcall(check, arg)
	state.diag_cost = (state.diag_cost or 0) + (os.clock() - started)
	diag.add('diag', started)
	diag.failed = diag.failed or {}
	if not ok and not diag.failed[name] then
		diag.failed[name] = true
		log(('  the %s check failed (logged once, it goes on): %s'):format(name, tostring(problem)))
	end
end

-- how far the crewmen of artillery stand from their machines: a line when that changes; artillery that never made way
-- shows what the game does by itself
function diag.crew(entry)
	local count, list = mr.read_uint32(entry.pointer, 0xa4), mr.read_pointer(entry.pointer, 0xa8)
	if count < 1 or count > 2000 or mr.is_null(list) then return end
	local away, crewmen, loose, far, spots = 0, 0, 0, 0, {}
	for index = 0, count - 1 do
		local model = mr.read_pointer(list, index * 8)
		if not mr.is_null(model) then
			local machine = mr.read_pointer(model, 0x2e0)
			if mr.is_null(machine) then
				loose = loose + 1
			else
				local key = hex(machine)
				local m = spots[key]
				if not m then
					local mx, _, mz = get_xyz(machine)
					m = { mx, mz }
					spots[key] = m
				end
				local x, _, z = get_xyz(model)
				if x and z and m[1] and m[2] then
					crewmen = crewmen + 1
					local d = math.sqrt((x - m[1]) ^ 2 + (z - m[2]) ^ 2)
					if d > TUNE.CREW_AWAY then away = away + 1 end
					if d > far then far = d end
				end
			end
		end
	end
	if crewmen == 0 or away == entry.crew_away then return end
	entry.crew_away = away
	local when = function(t) return (state.ticks - t) * TICK_MS / 1000 end
	log(('CREW %s: %d of %d crewmen more than %.0f m from their machines, the farthest %.1f m (%d models without a machine: the machines themselves, or crewmen that lost theirs) | %s; %s; %s'):format(
		entry.label, away, crewmen, TUNE.CREW_AWAY, far, loose,
		entry.lane > 0 and 'its lanes are open' or (entry.closed_at > -100000 and ('its lanes closed %.1f s ago'):format(when(entry.closed_at)) or 'it never made way'),
		entry.jumped_at and ('its models jumped %.1f s ago'):format(when(entry.jumped_at)) or 'no teleport seen',
		entry.moving and 'the game says it moves' or 'it stands'))
end

-- what a unit is doing now
local function look(entry)
	local unit = entry.unit
	local ammo = unit:ammo_left()
	if type(ammo) == 'number' then
		if entry.ammo and ammo < entry.ammo then entry.shot_at = state.ticks end
		entry.ammo = ammo
	end
	entry.men = unit:number_of_men_alive()
	if type(entry.men) == 'number' then -- (085o: a unit that had men and has none for TUNE.SLOT_SPENT may give its line up)
		if entry.men >= 1 then entry.had_men, entry.zero_since = true, nil elseif not entry.zero_since then entry.zero_since = state.ticks end
	end
	entry.moving = unit:is_moving()
	entry.idle = unit:is_idle()
	local melee, routing = unit:is_in_melee(), unit:is_routing()
	local busy = melee or routing
	entry.busy = busy
	local was = entry.stands
	local ogx, ogz, ogw = entry.gx, entry.gz, entry.gw -- the order as it was at the last look
	local goal = unit:ordered_position()
	entry.gx, entry.gz, entry.gw, entry.gb = goal:get_x(), goal:get_z(), unit:ordered_width(), unit:ordered_bearing()
	local same_order = ogx and math.abs(entry.gx - ogx) < 0.5 and math.abs(entry.gz - ogz) < 0.5 and math.abs(entry.gw - ogw) < 0.5
	if entry.narrow then -- (085e: the order the mod wrote is the same order; a different one forgets the narrowing. An error here must not retire the unit)
		local nok, nsame = pcall(NARROW.observe, entry, same_order)
		if nok then same_order = nsame else pcall(NARROW.fail, entry, nsame) end
	end
	if not same_order then entry.order_at = state.ticks end
if not RELEASE.on and ogw and entry.gw < ogw / 3 and not entry.thin_from then entry.thin_from = ogw end -- (085q B7: the free read of the ordered width dropped under a third; FIRE.K.step reads the models once)
	-- the template (the last place the game handed out in this unit) belongs to the facing the unit had then
	local seq = mr.read_uint32(state.tbl, entry.at + E_SEQ)
	if seq ~= entry.seq then entry.seq, entry.tpl_bearing = seq, entry.gb end
	local still = not entry.moving and entry.idle
	local why = (not still) and (entry.moving and 'the game says it moves' or 'the game says it is not idle') or nil
	if entry.lane > 0 and entry.goal then
		-- its own models walk to their lane places now, which may count as "moving": while the lanes are open the unit stands
		-- for as long as the formation the player gave it (place and width) is the same (a unit the AI holds: its goal may
		-- move within TUNE.SETTLED, the AI re-issues its orders)
		local tol = entry.held and TUNE.SETTLED or 0.5
		still = math.abs(entry.gx - entry.goal[1]) < tol and math.abs(entry.gz - entry.goal[2]) < tol and math.abs(entry.gw - entry.goal[3]) < tol
		why = (not still) and 'it was given another order' or nil
		-- 085q A3: a unit the AI holds keeps its goal while it marches off (run 60 siege: 59 - 116 m with lanes open): its position is the test
		entry.marched = nil
		if still and entry.open_xz and entry.x then
			local d2 = (entry.x - entry.open_xz[1]) ^ 2 + (entry.z - entry.open_xz[2]) ^ 2
			if d2 > TUNE.MARCH_OFF * TUNE.MARCH_OFF then still, why, entry.marched = false, 'it marched off with lanes open', math.sqrt(d2) end
		end
	elseif not still and same_order and entry.x and (entry.x - entry.gx) ^ 2 + (entry.z - entry.gz) ^ 2 < TUNE.SETTLED * TUNE.SETTLED then
		-- the same order and at its place, only its models shuffle (the 2nd unit in a row did not make way for the Hell Pit
		-- Abomination; every late one had stood exactly STILL_TICKS: pushed by the unit before it making way?): it still
		-- stands
		still, why = true, nil
	end
	-- not moving but not idle either (AI-held allies never stood): it stands once it has not moved for TUNE.HELD_TICKS,
	-- staying within TUNE.HELD_DRIFT m of where it stopped (it counts as standing since it stopped; when it moves again it
	-- no longer stands and its lanes close) (the count starts again whenever the unit is idle, moves, or its order moves
	-- more than TUNE.SETTLED - a place noted earlier would let it stand at once; small re-orders of the AI do not count)
	if not still and not entry.moving and entry.x and not (entry.lane > 0 and entry.goal) then
		local h = entry.held_at
		if not h or (entry.x - h[1]) ^ 2 + (entry.z - h[2]) ^ 2 > TUNE.HELD_DRIFT * TUNE.HELD_DRIFT
			or (entry.gx - h[4]) ^ 2 + (entry.gz - h[5]) ^ 2 > TUNE.SETTLED * TUNE.SETTLED then
			entry.held_at = { entry.x, entry.z, state.ticks, entry.gx, entry.gz }
		elseif state.ticks - h[3] >= TUNE.HELD_TICKS then
			still, why, entry.held = true, nil, true
			entry.still_since = entry.still_since or h[3]
			if not entry.held_said then
				entry.held_said = true
				log(('  %s stands although the game says it is not idle (it has not moved for %.1f s; logged once)'):format(entry.label, (state.ticks - h[3]) * TICK_MS / 1000))
			end
		end
	elseif not (entry.lane > 0 and entry.goal) then
		entry.held_at = nil
		if still or entry.moving then entry.held = nil end
	end
	if busy then why = melee and 'in melee' or 'routing' end
	if still and not busy then entry.still_since = entry.still_since or state.ticks else entry.still_since = nil end
	-- (units that shoot make way too; being shot at never kept a unit from it. shot_at is still kept: the artillery
	-- close uses it)
	if not entry.still_since then entry.fast_stand = nil end
	-- (085d: fast_stand is set by FIRE.fast_stands after the looks: a unit that has just stopped and that a friendly walker already comes for stands after
	-- TUNE.STILL_FAST instead of STILL_TICKS; it is cleared whenever the count starts again)
	entry.stands = still and not busy and (state.ticks - entry.still_since >= STILL_TICKS or entry.fast_stand == true) and entry.men >= MIN_MEN
	-- the settings (MCT): who makes way at all
	local cfg = state.cfg
	-- by type: lords and heroes never make way, every other unit does, however few models it has left
	if entry.stands and (entry.character or entry.ethereal or not cfg.enabled or (cfg.expendable and entry.expendable) or (cfg.wavering and yes(unit, 'is_wavering'))) then
		entry.stands = false
		-- (once per unit, for the log: run 34's Gnoblars never made way for the Ironblaster, and nothing said why)
		why = entry.character and 'a lord or hero (they never make way)' or (entry.ethereal and 'it is ethereal (a ghost unit neither splits nor needs a lane)') or (not cfg.enabled and 'the mod is switched off (MCT)')
			or ((cfg.expendable and entry.expendable) and 'it is expendable (MCT: expendable units make no way)') or 'it is wavering (MCT: wavering units make no way)'
		if not entry.character and not entry.cfg_said then
			entry.cfg_said = true
			log(('  %s makes no way: %s'):format(entry.label, entry.ethereal and 'it is ethereal (a ghost unit neither splits nor needs a lane)' or not cfg.enabled and 'the mod is switched off (MCT)'
				or ((cfg.expendable and entry.expendable) and 'it is expendable, and the MCT setting says expendable units make no way'
				or 'it is wavering (MCT: wavering units make no way)')))
		end
	end
	-- a walker may have models in a fight (a few caught by enemies): it walks if it really moves (below); not one that stands by the SETTLED
	-- rule (a few metres from its order, same order): it stood AND walked, and two such units inside each other made way for each other (run 51)
	-- (unit:can_fly() read once per unit; is_currently_flying is asked only for one that can fly - unreadable: it may fly, asked as before)
	if entry.may_fly == nil then
		local fok, flies = pcall(function() return unit:can_fly() end)
		entry.may_fly = not (fok and flies == false)
	end
	entry.walks = entry.moving and not routing and entry.men >= 1 and entry.lane == 0 and not entry.stands and not (entry.may_fly and yes(unit, 'is_currently_flying'))
	if entry.columns_for and not entry.walks then -- it stopped or was ordered elsewhere: no columns
		mr.write(state.tbl, entry.at + E_WQ, mr.uint32(0))
		entry.cols_off_at, entry.cols_off_for, entry.cols_off_last = state.ticks, entry.columns_for.label, state.ticks -- (cols_off_last: 085q B7)
		entry.columns_for.cols_next = true -- (085d: serve gives a further walker its columns in these lanes, FIRE.columns_next)
		entry.columns_for.cols_done = entry.columns_for.cols_done or {} -- (this walker's columns are over, the next one is not it)
		entry.columns_for.cols_done[entry] = true
		entry.columns_for.columns_of, entry.columns_for.col_zone, entry.columns_for = nil, nil, nil
	end
	if entry.cols_off_at then -- its columns went off: when it stands still within 10 s, the game hands out its places at once
		if state.ticks - entry.cols_off_at > TUNE.COLS_DIRTY then
			entry.cols_off_at = nil
		elseif not entry.moving and not entry.columns_for then
			if not entry.crewed then mr.write(state.tbl, entry.at + E_DIRTY, mr.uint32(1)) end -- (artillery: its places are never handed out anew)
			if not RELEASE.on and not entry.crewed then entry.reform = { at = state.ticks, t = state.game_seconds or 0, seq = mr.read_uint32(state.tbl, entry.at + E_SEQ), other = entry.cols_off_for or '?' } end -- (085q B3)
			entry.cols_off_at = nil
			diag.shape_arm(entry, 'walker', entry.cols_off_for or '?', 'columns off', entry.shape_base)
		end
	end
	-- the places noted for this unit are good only while it keeps the same formation and the same men
	if entry.base and entry.lane == 0 and (not entry.stands or entry.men ~= entry.base_men or state.ticks - entry.closed_at > BASE_KEEP_TICKS) then entry.base = nil end
	local p = unit:position()
	local x, z = p:get_x(), p:get_z()
	if state.dt <= 0 and entry.x then
		x, z = entry.x, entry.z -- the game is paused: nothing to measure
	elseif entry.x and entry.moving then
		local vx, vz = (x - entry.x) / state.dt, (z - entry.z) / state.dt
		local v = math.sqrt(vx * vx + vz * vz)
		local fast = unit:fast_speed()
		local limit = 1.5 * math.max(2, (type(fast) == 'number' and fast > 0.3 and fast < 40) and fast or 6)
		if v > 40 then
			entry.measured, entry.samples, entry.vx, entry.vz = nil, 0, nil, nil -- a jump (a teleport), not walking
		elseif v > limit then
			-- faster than it can run: unit:position() jumped (run 33: ~2 m now and then; it turned a walker's heading
			-- 60 deg off its way, so the unit in front was seen only at contact): this sample is left out
		else
			entry.measured = entry.measured and (entry.measured * 0.5 + v * 0.5) or v
			entry.vx = entry.vx and (entry.vx * 0.5 + vx * 0.5) or vx
			entry.vz = entry.vz and (entry.vz * 0.5 + vz * 0.5) or vz
			entry.samples = (entry.samples or 0) + 1
		end
	else
		entry.measured, entry.samples, entry.vx, entry.vz = nil, 0, nil, nil
	end
	-- a teleport moves the MODELS; unit:position() alone also jumps now and then (run 33: ~2 m, run 34: Rat Ogres 7-9 m
	-- right after their lanes closed). Only a jump of its first model (the same one) restarts the stand count. (The
	-- model is read here, not with models_of: that is defined further down.)
	-- (cheap: the first model is read once a second as a baseline, spread over the units, and on every look for 2 s
	-- after unit:position() jumped, to see whether the models follow - build55 read it every look: 3x the calls)
	local jumped = entry.x and (x - entry.x) ^ 2 + (z - entry.z) ^ 2 > JUMP * JUMP
	if jumped then entry.watch_until, entry.watch_jump = state.ticks + TUNE.WATCH_TICKS, math.sqrt((x - entry.x) ^ 2 + (z - entry.z) ^ 2) end
	local watching = entry.watch_until and state.ticks <= entry.watch_until
	if watching or (state.ticks + math.floor(entry.at / ENTRY)) % TUNE.PROBE_EVERY == 0 then
		local probe, px, pz = nil, nil, nil
		pcall(function()
			local count, list = mr.read_uint32(entry.pointer, 0xa4), mr.read_pointer(entry.pointer, 0xa8)
			if count >= 1 and count <= 2000 and not mr.is_null(list) then
				local m = mr.read_pointer(list, 0)
				if not mr.is_null(m) then
					local mx, _, mz = get_xyz(m)
					probe, px, pz = hex(m), mx, mz
				end
			end
		end)
		local moved = px and pz and probe == entry.probe and entry.probe_x and (px - entry.probe_x) ^ 2 + (pz - entry.probe_z) ^ 2 > JUMP * JUMP
		if moved then entry.jumped_at = state.ticks end
		if moved and entry.lane == 0 then
			entry.still_since, entry.stands, entry.fast_stand = state.ticks, false, nil -- it jumped (a teleport): it has to stand STILL_TICKS from now
			why = ('its models jumped %.1f m'):format(math.sqrt((px - entry.probe_x) ^ 2 + (pz - entry.probe_z) ^ 2))
		end
		-- the baseline: not while it waits for its models to follow a jump (a move found later must still count)
		if moved or not watching or probe ~= entry.probe then
			entry.probe, entry.probe_x, entry.probe_z = probe, px, pz
			if moved then entry.watch_until = nil end
		end
	end
	if entry.watch_until and state.ticks == entry.watch_until and not entry.jitter_said then
		entry.jitter_said = true
		log(('  %s: its position jumped %.1f m but its models did not - not a teleport, it goes on standing (logged once)'):format(entry.label, entry.watch_jump or 0))
	end
	if not entry.stands and not why then
		if entry.still_since and state.ticks - entry.still_since < STILL_TICKS then
			why = ('it has stood only %.1f s of %.1f (%.1f when a friendly walker already comes for it)'):format((state.ticks - entry.still_since) * TICK_MS / 1000, STILL_TICKS * TICK_MS / 1000, TUNE.STILL_FAST)
				.. ((entry.jumped_at and entry.jumped_at >= entry.still_since) and ' (its models jumped then)' or '')
		else
			why = 'no men left'
		end
	end
	entry.why_not = (not entry.stands) and why or nil
	-- (for the log: why a unit that stood stops standing; run 32's late openings had no answer to that)
	if was and not entry.stands then
		log(('  NOT STANDING %s any more: %s'):format(entry.label, why or 'wavering, or the settings'))
	end
	entry.x, entry.z = x, z
	entry.half = entry.gw / 2
	if entry.crewed and (state.ticks + math.floor(entry.at / ENTRY)) % TUNE.CREW_EVERY == 0 then diag.run_check('crew', diag.crew, entry) end
	if entry.walks then
		local dx, dz = entry.gx - entry.x, entry.gz - entry.z
		local length = math.sqrt(dx * dx + dz * dz)
		local v = entry.vx and math.sqrt(entry.vx * entry.vx + entry.vz * entry.vz) or 0
		local measured = (entry.samples or 0) >= SPEED_SAMPLES and v > 0.5
		-- how many looks in a row it has moved off its order line (more than 30 deg) WITHOUT turning towards it: a
		-- chariot or a Doomwheel drives an arc onto its new order for several seconds (run 35: Ikit Claw near the
		-- clanrats, lanes opened across his arc, 30-40 deg off his way); one that comes closer to its order line's
		-- direction look by look is turning, not skirmishing
		local cos = (measured and length >= 2) and (dx * entry.vx + dz * entry.vz) / (length * v) or nil
		local turning = cos and entry.last_cos and entry.last_order == entry.order_at and cos > entry.last_cos + TUNE.TURN_COS
		if cos and cos < ORDER_COS and not turning then
			entry.off_order = (entry.off_order or 0) + 1
		elseif not (cos and cos < ORDER_COS) then
			entry.off_order = 0
		end
		entry.last_cos, entry.last_order = cos, entry.order_at
		-- arriving at its order: it was 2 m or more from it at the last look (same order) and is nearer now, or has been arriving
		-- on this order and does not move away (a run steps over the 2 m)
		local same = entry.prev_len_order == entry.order_at and entry.prev_len
		local arriving = length < 2 and same and length <= entry.prev_len and (entry.prev_len >= 2 or entry.arriving_order == entry.order_at)
		if arriving then entry.arriving_order = entry.order_at end
		entry.prev_len, entry.prev_len_order = length, entry.order_at
		if melee and not (measured and v >= MELEE_WALK) then
			entry.walks = false -- in a fight and not going anywhere (its models chase their enemies)
		elseif length >= 2 and (not measured or state.ticks - (entry.order_at or -1000) < TUNE.TURN_TICKS or entry.columns_for
			or state.ticks - (entry.crossing_at or -1000) <= 1 or (entry.off_order or 0) < TUNE.OFF_LOOKS) then
			entry.dx, entry.dz, entry.way, entry.heading = dx / length, dz / length, length, 'order'
		elseif arriving then
			entry.walks = false -- it arrives at its order: no lanes for the last metres (its heading would be its movement, without an end)
			-- (a charging unit whose order stays at itself is no arriving walker: it walks on its movement, as ever)
		elseif measured then
			-- skirmishing, a drawn path (its order is the end of the path), leaving a fight: the way it moves now
			entry.dx, entry.dz, entry.way, entry.heading = entry.vx / v, entry.vz / v, TUNE.MOVING_WAY, 'movement'
		else
			entry.walks = false
		end
		if entry.walks then
			local speed = unit:is_moving_fast() and unit:fast_speed() or unit:slow_speed()
			entry.speed = (type(speed) == 'number' and speed > 0.3 and speed < 40) and speed or 4
		end
	end
end

