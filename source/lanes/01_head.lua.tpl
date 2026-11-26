-- Military Drill --VERSION-- (--PACK--), --BUILD_KIND--.
-- A STANDING unit (not moving, not in melee, not routing) that a friendly MOVING unit is about to
-- walk through opens lanes along the way of that unit: its models are sent to places shifted sideways in blocks
-- (three caves in the game's "keep your places" code, see lanes.py); the walking unit squeezes into columns that
-- go through the lanes (cave 4, in the game's "walk to"); when it has passed, the places go back and the unit closes
-- up. When the split starts depends on both units: it is timed so that the lanes are open (and the columns formed)
-- about SPLIT_MARGIN seconds before the walker's front reaches the standing unit. For every army, the AI's too.
-- Needs memreader Plus. If anything does not match this game build, the mod does nothing.
-- Test build: it writes units_lanes_log.txt in the game folder.

local MOD = 'units_lanes'
local LOG_FILE = 'units_lanes_log.txt'
local TIMER = MOD .. '_tick'
local TICK_MS = 200
local COLLECT_EVERY = 50 -- ticks (10 s): look for new units
local REPORT_EVERY = 25 -- ticks (5 s)
local SLOW_LOOK = 0.004 -- s: a look this long takes a quarter of a frame at 60 fps (counted in the PERF lines)
local SHOT_TICKS = 25 -- a unit that used ammunition in the last 5 s counts as shooting
-- tuning
local SPLIT_MARGIN = 0.75 -- the lanes are open this many seconds before the walker's front reaches the standing unit (wanted: 0.25 .. 1.5)
local LOOK_SECONDS = 15.0 -- walkers further away than this (at their speed) are not looked at closely
local WAIT_TICKS = 4 -- opening: a model starts after a random wait of at most this many battle ticks (0.1 s each; the game's own is 15), divided by the unit's steadiness
local CLOSE_WAIT_TICKS = 5 -- the same for closing up
local LANE_FILES = 2 -- a lane of a walker of many models is at least this many files wide
local COLUMN_SHARE = 0.4 -- when the walker's formation cannot be read: all lanes together are this share of its front
local COLUMN_DEPTH = 2.5 -- a column of the walker is at most this many times as deep as the walker's own ranks: its
-- lane is as many files wide as that needs (a wide, shallow unit gets wide lanes, a deep, narrow one narrow lanes)
local RUN_BEYOND = 2.0 -- the game runs a model to a place further away than about this (0x3070e38): then it moves at fast_speed
local HOLD_TICKS = 8 -- lanes stay this long after the last moment a unit was passing (1.6 s)
local BLOCK = 4.0 -- metres of the standing unit between two lanes
local LANE_EXTRA = 0.5 -- lane width = 2 x radius of the walker's model + this
local LANE_MIN, LANE_MAX = 1.4, 15.0
local CREW_MARGIN = 1.5 -- a war machine's lane: its own width + this on each side for the crew
local WIDE_FRONT, WIDER_FRONT = 45.0, 80.0 -- a standing unit splits into 3 blocks (2 lanes), 5 blocks (4 lanes) from this
-- front width, 7 blocks (6 lanes) from the second one; the middle block always stays where it is
local BLOCK_MIN = 2.0
local COLUMN_LAG = 0.8 -- a marching point pulled d metres sideways comes 0.8 |d| nearer: outer files slow down and fall in
local COLUMN_MIN_AHEAD = 1.0 -- behind the inner ones (run 16: they pushed through the blocks instead)
-- vanilla units with the attribute 'expendable' (from the game's tables when the pack is built)
local EXPENDABLE = --EXPENDABLE--
-- walkers of the kinds in KIND keep their formation (see plan_lanes)
local LANE_WIDE_MAX = 40.0 -- one lane for a whole walker front (big bodies too close for lanes per file)
-- kinds of units from the game's tables (built into the pack): 'char', 'art', 'veh', 'mi', 'mc', 'inf', 'cav', 'mon'
local KIND = --KINDS--
local PARKED_TICKS = 25 -- a walker that stopped inside a standing unit holds its lanes open this long at most (5 s after it stopped)
local MAX_CANDIDATES = 10 -- walkers planned for at once per standing unit (the nearest)
local CLEAR_MARGIN = 1.5 -- m: a walker has left a standing unit when its rearmost body is this far beyond the unit's back rank
local STEP_MAX = 1.8 -- the lanes open in steps of at most this many metres (under RUN_BEYOND: the models walk, run 14
-- showed wolf riders running 5 m sideways at 9 m/s looking chaotic)
local ROOM_MARGIN = 0.3 -- metres kept free between a unit's models and half the gap to the unit beside it
local MAX_CLOSE_UP = 0.5 -- a standing unit closes up to at most this share of its width (G >= -0.5)
local SPEED_SAMPLES = 3 -- the measured speed of a walker counts after this many measurements (the first ones after a
-- teleport or a start are wrong: run 13 measured 5.7 m/s for walking Ironsworn and 15.7 m/s for a bolt thrower)
local MIN_MEN = 1 -- every unit makes way by its TYPE, not by its number of models; see makes_way()
local SINGLE_MAX_MEN = 1 -- a walker with this many models or fewer (a monster, a lord) gets ONE lane, centred on its way
-- who walks: also a unit with a few models caught in a fight, skirmishers and units on a drawn path
local ORDER_COS = 0.87 -- moving within 30 degrees of its order: the walker goes the order's straight line; otherwise
-- (skirmishing, a drawn path, leaving a fight) the way it is moving now
local MELEE_WALK = 1.5 -- a unit with models in melee walks only when it really moves this fast (m/s, measured)
-- artillery standing in the way: its machines stay, the lanes are the gaps between them
local GUN_GAP_SLACK = 0.25 -- the gaps between its machines may differ by this share of their mean
local GUN_MARGIN = 0.2
-- the pace of the split
local STILL_TICKS = 20 -- a unit makes way only after standing still this long (4 s). Runs 24 / 25 crashed when jobs
-- went to Mournfang mounts 2 s after the scenario had TELEPORTED the unit (run 25: the dump's model was the first job's
-- model); jobs 3-5 s after a teleport (runs 22 / 23) were fine. A teleport is no "moving" for the game, so a jump of
-- the unit's position starts the count again (JUMP metres between two looks)
local JUMP = 5.0 -- (1.0 until build52: run 33 showed unit:position() of STANDING units jumping 1.6 - 2.4 m now and then,
-- which restarted their count every few seconds - late or no openings; a teleport of the scenario moves 10 m and more)
-- (in one table: the main chunk of the game's Lua may hold 200 locals at most, and is near that)
local TUNE = {
	OUT_SHARE = 0.05, -- 085i: a standing unit goes beyond its outline by at most this share of its width per flank and of its depth in front / behind (guard mode: at most GUARD_OUT m); the rest comes from closing up and from extra ranks (FIRE.layout)
	OUT_SHARE_MAX = 0.10, -- : when nothing fits within OUT_SHARE (not in guard mode), up to this share per flank / in depth, logged as 'beyond the 5 % share'
	LAY_OBLIQUE = 30, -- degrees: a walker whose way is more than this far from the standing unit's depth axis is logged (the blocks grow along the lanes, the outline is checked in the unit's axes)
	SEND_MAX = 250, -- models sent per look at most: once that many went out, a whole closing-type send (closing up, quick / half close) waits for the next look
	GUARD_OUT = 1.0, -- m: a unit in guard mode steps out of its outline by at most this much per side
	GUARD_DEPTH_MAX = 3 * COLUMN_DEPTH, -- guard mode: ONE lane for a walker's columns only when the column is at most this many times as deep as the walker's own ranks
	SETTLED = 5.0, -- m: a unit this near its ordered place, with the same order, stands even while its models shuffle
	TURN_TICKS = 10, -- for 2 s after a new order a walker is turning: its way is the order's line, not its movement
	-- (run 34: walkers given new orders next to a unit were seen only at contact, "heading from its movement")
	OFF_LOOKS = 5, -- a walker's heading comes from its movement only after it moved off its order line this many looks
	-- in a row (one sample was enough, e.g. while it squeezed into columns: late openings 00:04:16)
	START_TICKS = 25, -- for 5 s after a new order the walker's speed counts at least as its nominal one (it accelerates;
	-- the measured one lags behind)
	SEEN_KEEP = 5, -- (log) a walker out of the candidates this many looks is "seen" anew
	OWN_MAX = 10, -- walkers side by side that get a lane each (own_lanes)
	MOVING_WAY = 10000, -- how far a walker without a usable order line is taken to go on
	CREW_REPOST = 1.0, -- s: while the lanes of artillery are open its moved crewmen get their jobs again this often (the
	-- game's own places are not shifted for artillery, so its 5 s test would send them back into the lanes)
	PACE_BEHIND = 0.7, -- models that came less than this share of the planned way by a step finish at a run at once
	PLAN_FAR = 3.0, -- s: a standing unit whose last plan left more margin than this plans again only every (kept at 3.0 in 085c: 1.5 opened accelerating walkers late)
	PLAN_EVERY = 3, -- this many looks (while its nearest walker and that one's order stay the same)
	LATE_SHARE = 0.5, -- a walker whose lane takes the whole standing front gets none when its contact comes before this
	-- share of the split (refuse only when hopeless - run-42 guns 2.4 / 6.4 s refused, bloodcrushers 5.0 / 8.3 s open)
	LATE_CLEAR = 10.0, -- m: a walker refused as too late stays left out until it is this far clear of the unit (run 43)
	LATE_INSIDE = 2.0, -- m: a walker whose front is already this far inside a standing unit when it would open the lanes is left to the game (run 51:
	-- the first of two ranged walkers made way for the second after it had stopped inside it, "fronts -11.5 m apart"); at least its speed x one look
	TURN_COS = 0.01, -- a walker whose cos to its order line grows by more than this per look is turning onto it
	PROBE_EVERY = 5, -- looks: a unit's first model is read this often as a baseline for teleports (see look)
	WATCH_TICKS = 10, -- looks: after unit:position() jumped, its first model is read on each look this long
	CREW_EVERY = 25, -- (log) looks: how far the crewmen of artillery stand from their machines is looked at this often
	CREW_AWAY = 8.0, -- (log) m: a crewman this far from its machine counts as away from it
	MISSED_DEPTH = 6.0, -- (log) m: a walker whose middle is this near a standing unit's middle line is inside it
	MISSED_KEEP = 150, -- (log) looks: the same walker inside the same unit is logged again after this long
	MISSED_LINES = 10, -- (log) MISSED lines at most per check (then "N more")
	COLS_DIRTY = 50, -- looks: a walker whose columns went off and that stands still within this long gets its places handed out at once
	SHAPE_AFTER = 50, -- (log) looks: the shape of a unit is checked this long after its lanes closed / its columns went off (and again)
	SHAPE_LINES = 30, -- (log) LONG LINES? lines at most per battle
	HELD_TICKS = 20, -- a unit that does not move but is not idle either (the AI holds it) stands after this many looks
	HELD_DRIFT = 5.0, -- m: ... while its position stays this near where it stopped (unit:position() jitters 2-9 m)
	-- 085d (bundle 1): big walkers
	BIG_RADIUS = 1.0, -- m: a walker whose model (or mount) is this big opens earlier and gets wider lanes (run 52: the blocks were not out when demigryphs arrived)
	BIG_SPEED = 5.0, -- m/s: a walker this fast opens earlier too
	BIG_MARGIN = 1.0, -- s: ... by this much more than SPLIT_MARGIN
	LANE_EXTRA_BIG = 1.5, -- m: lane width of a big walker's columns = 2 x radius + this (instead of LANE_EXTRA); lanes per file (vector) get it as far as a standing model fits between two lanes
	B_CACHE_LOOKS = 5, -- looks: the lane count n of the B loop is kept for this many looks per (standing unit, walker, order) - it costs a make_room per candidate
	VECTOR_CLUSTER = 0.3, -- m: lanes per file only when every file's bodies lie within this of the file's place (spacing from the bodies)
	SQUEEZE_GAIN = 1.25, -- more lanes per side (auto) only when the squeezed spacing of a big walker's files grows by this factor
	-- 085d (bundle 2): the lane for the line of fire
	FIRE_GRACE = 7, -- looks: a lane for the line of fire stays this long after the gun last had a target to shoot at, + HOLD_TICKS (1.6 s) = about 3 s in all
	FIRE_DEBOUNCE = 10, -- looks (2 s): the guns' new target UNIT counts (full re-forming) only after the same new target was kept this long; the old plan stays meanwhile
	FIRE_GAP_DRIFT = 0.5, -- m: the gap is updated (only the models that must move are sent) when the line moved across by more than this; every FIRE.replan_every looks at most
	FIRE_MOVE_MIN = 0.3, -- m: a gap update sends no model whose place moves less than this
	FIRE_GAP_DIRTY = 0, -- 1: a gap update also makes the game hand out ALL places at once (E_DIRTY; the visible regroup). 0 (default): it does not - the models that must move get jobs,
	-- the game's own 5 s test hands the (nearly equal) places to the others (cave 2 only brings that test forward)
	FIRE_ENEMY_NEAR = 15.0, -- m: an enemy unit this near the standing unit (centre distance less both halves) closes its lane for the line of fire ...
	FIRE_ENEMY_SECONDS = 3.0, -- s: ... or one that reaches it within this many seconds at its measured speed (only with SPEED_SAMPLES measurements)
	FIRE_ENEMY_OPEN = 20.0, -- m: ... and no lane for the line of fire opens again before every enemy is further than this (hysteresis)
	STILL_FAST = 1.0, -- s: a unit that has just stopped stands after this long (not STILL_TICKS) when a friendly walker's way already reaches it (never near a teleport / jump)
	ORDER_QUIET = 10.0, -- s: 085q A2: no quick stand (STILL_FAST) for a unit whose lanes closed because it was given another order this recently (the 4 s rule still applies)
	ABORT_MARGIN = 1.5, -- s: 085q B4 (log only): the first sample of WOULD ABORT is taken this long after the split step's time (s.step_time) from the latest send ...
ABORT_SECOND = 2.0, -- s: ... the second this much later
ABORT_FAR = 1.0, -- m: a model counts as 'farther from its sent place' when it is this much farther than at the send
ABORT_N = 5, -- models: both samples must show more than this many
ABORT_LINES = 30, -- WOULD ABORT lines at most per battle
K_EVERY = 5, -- looks: 085q B6 (log only): the order probe of a player's unit runs this often
K_SHORT = 10.0, -- m: a goal this far from a stopped unit counts as an order it did not finish (and a unit moving towards a goal farther than that is remembered)
K_BACK = 10, -- s: ORDER BACK: the same target / goal again within this long, else 'still idle'
K_LINES = 60, -- ORDER LOST lines at most per battle
REFORM_LINES = 40, -- REFORM lines at most per battle (then one 'no more lines' line)
	THIN_LINES = 30, -- THIN LINE lines at most per battle
MARCH_OFF = 15.0, -- m: 085q A3: a standing unit whose position is this far from where its lanes opened (goal unchanged: a held unit) has marched off: its lanes close without sending anyone back
	FIRE_BLOCK_TICKS = 100, -- looks: after a lane for the line of fire gave way to a walker, none opens in that unit until the walker has passed, 20 s at most
	-- 085e: ghosts (cave 5), narrowed big walkers (A2 / B1), the model cache (D1)
	GHOST = true, -- ethereal units go through friendly models (cave 5); false: the ghost list stays empty
	NARROW = true, -- a walker (of any army, the AI's too) that cannot squeeze into lanes is ordered narrow (the game forms the deep column) and gets ONE lane
	NARROW_FILES = 2, -- files wide the walker is ordered at most (fewer when the room beside the standing unit is short)
	NARROW_GOAL = 2.0, -- m: its order must end this far beyond the standing unit's back rank + the depth of the narrowed column
	NARROW_MAX = 2.0, -- the narrowed order is restored after this many times the expected pass time ...
	NARROW_MIN_S = 10.0, -- ... but not before this many seconds
	NARROW_GONE = 3, -- looks: a (walker, standing unit) pair that has ended for this long ends the narrowing for that unit
	NARROW_IDLE = 5, -- looks: a narrowed walker that does not move for this long is restored
	NARROW_FORGETS_MAX = 2, -- forgets (another order) of a walker in the same pass through one standing unit; then no narrowing for that unit until the pass ends
	NARROW_COOLDOWN = 3.0, -- s: after a narrowing was forgotten (another order) the walker is not narrowed again for this long (the AI's orders do not make a loop)
	NARROW_WAIT = 3, -- looks: the game has to show the narrowed order within this many looks
	-- 085f: closing at 90 % (F1), the narrowed column's extended goal (F2), the line of fire only for infantry (F4)
	CLOSE_PASSED_FRAC = 0.9, -- a served walker with this share of its bodies beyond the standing unit's back rank no longer holds the lanes open (a few tangled models do not)
	CLOSE_STRAGGLER_S = 3.0, -- s: a closing step waits for walker models still inside the unit this long in all, then the unit closes anyway
	CLOSE_FOLLOW_S = 1.0, -- s: a following walker is "soon" this much earlier than the closing arithmetic says (several units one after another through one unit)
	NARROW_GOAL_SLACK = 3.0, -- m: the game may move the extended goal of a narrowed order by this much; the read-back within it is still the mod's own order
	NARROW_FILES_MAX = 3, -- files wide the narrowed walker is ordered at most when two files do not fit the room / the goal
	-- 085g: the mod's own order is not forgotten while the game settles; the width asked for makes the files, which are counted
	NARROW_SETTLE = 2.0, -- s: after each order the mod wrote, the read-back may drift (goal within NARROW_GOAL_SLACK, width between the sent and the read one)
	NARROW_WIDTH_PAD = 0.5, -- x spacing: the sent width is files x spacing + this (the game made ONE file of (files - 1) x spacing, run 55)
	NARROW_COUNT_S = 1.0, -- s: the walker's files are counted this long after the game showed the order (the column re-forms)
	NARROW_COUNT_MAX = 4.0, -- s: a column that is still wider than ordered (not re-formed) is looked at again for this long, then taken as it is
	NARROW_FILE_GAP = 0.6, -- x spacing: bodies this far apart across the way are different files (085h: the gap is min(2 r, max(r + 0.3, this x the expected file spacing)))
	-- 085h: big walkers are never stuck: the restore of the wide order waits while the walker is in / before the standing unit, the files are counted once the column is steady
	NARROW_DEFER_MAX = 5.0, -- s: a restore of the wide order waits at most this long while the walker is still in / before the standing unit (085j: was 20)
	NARROW_MIN_FILES = 4, -- 085j / 085k: a walker of a kind in NARROW_MIN_KINDS with more than NARROW_MIN_MODELS bodies is narrowed to exactly this many files, never below (the room test decides, not LANE_MAX)
	NARROW_MIN_MODELS = 20, -- 085j / 085k: see NARROW_MIN_FILES
	NARROW_MIN_KINDS = { cav = true, mc = true, inf = true }, -- 085k: infantry too (run 59: 120 halberdiers narrowed to ONE file through a guard-mode stander)
	NARROW_STEADY_S = 1.0, -- s: the across extent of the walker's bodies must have changed less than NARROW_STEADY_FRAC over this long before its files are counted
	NARROW_STEADY_FRAC = 0.10, -- share (and 0.2 m noise): see NARROW_STEADY_S
	FIRE_KINDS = { inf = true, mi = true }, -- only units of these kinds step aside for a line of fire (F4: no lane for artillery through cavalry)
	HOLD_MAX = 1.5, -- s: a running walker is held at a walk (while the standing unit splits) for this much extra time at most, compared with running
	MODEL_REFRESH = 50, -- looks: the cached model pointers / carriers of a unit are read anew this often even when its model list did not change
	-- 085l: pair ghost (cave 5's pair list): a walker in a served pass and the unit it walks through do not collide (their models may overlap)
	PASS_GHOST = true, -- false: no pair is ever written (the ethereal units' ghost list is TUNE.GHOST)
	PASS_GRACE = 1.0, -- s: a pair ends this long after no body of the walker overlaps the standing unit any more, or after either of them is in melee
	PASS_PARKED = 5.0, -- s: a walker that stopped inside the standing unit keeps its pair this long (+ PASS_GRACE), then the game's own collision takes over
	PASS_LEAK = 120.0, -- s: a pair ends after this long whatever happens (safety cap)
	-- 085o: the unit list: the line of a unit that dropped out is given to a new unit; units with no men left give theirs up
	LIST_CAP = --LIST_CAP--, -- lines of the unit list used at most (lanes.py: MAX_UNITS; a test build may lower it with --list-cap N to try the reuse in an ordinary battle)
	SLOT_REST = 25, -- looks (5 s, the game running) between a line going free and its reuse: a cave that found the line has long returned
	SLOT_SPENT = 150, -- looks (30 s): a unit that had men and has had none this long gives its line up while units wait for one
	RELIST = true, -- a unit that dropped out (unreadable, another game object) is listed again once it is valid again; false: left out for good, as before 085o
	FLAP_MAX = 3, -- a unit listed again more than this many times, each within FLAP_LOOKS of dropping out, is left out for good
	FLAP_LOOKS = 150, -- looks (30 s)
}
-- units of other mods (not in the vanilla tables): the vanilla castes as the game tells them. Run 25: the battle
-- interface has NO unit_caste(), only unit_class() (com, inf_mel, cav_shk, art_fld, chariot,...), which does not tell
-- monstrous units from others. So: lords / heroes, artillery and chariots by the vanilla marks, everything else kind
-- 'one': one lane, the walker in one column
local CASTE_KIND = { lord = 'char', hero = 'char', chariot = 'veh', warmachine = 'veh', monstrous_infantry = 'mi',
	monstrous_cavalry = 'mc', melee_infantry = 'inf', missile_infantry = 'inf', war_beast = 'inf', melee_cavalry = 'cav',
	missile_cavalry = 'cav', monster = 'mon' }
local BASE_KEEP_TICKS = 75 -- re-opening within 15 s of closing uses the places noted at the first opening
local COLUMN_POST = 1.0 -- the walker keeps its columns until its points are this far behind the standing unit
local COLUMN_LEAD = 2.0 -- and starts them this far + SPLIT_MARGIN seconds of its way + its widest sideways step before
-- the standing unit (its models are steered by points about 5 m ahead: they turn about 45 degrees into the lanes)

-- generated by lanes.py (do not edit by hand) -----------------------------------------------------------------------
-- the cave sites and the game's station routine, found by byte pattern (sites.py)
local SITES = {
--SITES--
}
local STATION_FN = --STATION_FN--
local HEAD = '--HEAD--'
local TABLE_SIZE = --TABLE_SIZE--
local ENABLE, COUNT, LIST, ENTRY, MAX_UNITS = --ENABLE--, --COUNT--, --LIST--, --ENTRY--, --MAX_UNITS--
-- (counters and the walker's column fields in tables: the main chunk may hold 200 locals at most, build49 had more)
local CN = { REACHED = --REACHED--, HUNG = --HUNG--, CHECKS = --CHECKS--, FORCED = --FORCED--, JOBS_DONE = --JOBS_DONE-- }
-- 085o: never more lines than the table holds; TOMB = the line after the last one (the list's end when it is full: its Unit* stays 0), the .at of a unit whose line was reused
TUNE.LIST_CAP = math.min(TUNE.LIST_CAP, MAX_UNITS)
CN.TOMB = LIST + ENTRY * MAX_UNITS
local SET_STATION, POOL = --SET_STATION--, --POOL--
-- 085i: the per-model place table of a unit (cave 1): pool pointer, hit / miss counters, the entry fields, record size, records at most
CN.PLACE_HIT, CN.PLACE_MISS, CN.E_PLACES, CN.E_NPLACES, CN.PLACE_REC, CN.PLACE_CAP = --PLACE_HIT--, --PLACE_MISS--, --E_PLACES--, --E_NPLACES--, --PLACE_REC--, --PLACE_CAP--
local E_OX, E_OZ, E_AX, E_AZ, E_P, E_L, E_N, E_DIRTY, E_WAIT, E_BIAS = --E_OX--, --E_OZ--, --E_AX--, --E_AZ--, --E_P--, --E_L--, --E_N--, --E_DIRTY--, --E_WAIT--, --E_BIAS--
local E_TPL, E_C5C, E_C63, E_SEQ, E_PENDING, E_JOBS, E_NJOBS = --E_TPL--, --E_C5C--, --E_C63--, --E_SEQ--, --E_PENDING--, --E_JOBS--, --E_NJOBS--
local JOB, JOB_RECORD, CAP, POOL_SIZE = --JOB--, --JOB_RECORD--, --CAP--, --POOL_SIZE--
local CARROT_RET, HALF = --CARROT_RET--, --HALF--
CN.CARROTS, CN.CARROT_SEEN, CN.CARROTS_NEG = --CARROTS--, --CARROT_SEEN--, --CARROTS_NEG--
local E_WQ = --E_WQ--
local EW = { OX = --E_WOX--, OZ = --E_WOZ--, AX = --E_WAX--, AZ = --E_WAZ--, BX = --E_WBX--, BZ = --E_WBZ--, T0 = --E_WT0--, T1 = --E_WT1--,
	C = --E_WC--, KL = --E_WKL--, KH = --E_WKH--, SL = --E_WSL--, SH = --E_WSH--, LAG = --E_WLAG--, MIN = --E_WMIN-- }
local E_G, E_S0 = --E_G--, --E_S0--
CN.WALKERS, CN.JOBS_ANY = --WALKERS--, --JOBS_ANY--
local GHOST = { COUNT = --GHOSTS--, SKIPS = --GHOST_SKIPS--, TO = --GHOST_TO--, LIST = --GHOST_LIST--, MAX = --GHOST_MAX--, SKIP_OFF = --GHOST_SKIP_OFF--, total = 0 } -- (cave 5, functions below)
-- 085l: the pair list of cave 5 (records of Unit* a = walker, Unit* b = the unit it walks through); pairs[w][s] = the pair, list = the pairs in the order added, slot[k] = the pair in record k (0-based)
GHOST.PASS = { COUNT = --PAIRS--, SKIPS = --PAIR_SKIPS--, LIST = --PAIR_LIST--, MAX = --PAIR_MAX--, REC = --PAIR_REC--, pairs = {}, list = {}, slot = {}, count = 0, total = 0, written = 0, overflows = 0, ever = false }
local NARROW = { stats = { narrowed = 0, restored = 0, forgotten = 0, gave_up = 0 } } -- (085e: big walkers ordered narrow, functions below)
local CARROT_SITE = --CARROT_SITE--
local P_UID = '--P_UID--'
-- leadership (steadiness of a unit): x1 at LEAD.norm (the median base leadership of the vanilla units, from the game's tables); the
-- morale block of the Unit object is found from the code of is_routing (B) and is_wavering (S = B + 0x40); the current
-- leadership is the int at Unit* + B + 0x48 (run 48)
local LEAD = { norm = --LEAD_NORM--, route = '--LEAD_ROUTE--', route_at = --LEAD_ROUTE_AT--, waver = '--LEAD_WAVER--', waver_at = --LEAD_WAVER_AT--,
	state_in_block = 0x40, current_in_block = 0x48 }
local UID_OFF = --UID_OFF--
-- the line of fire (clearing it for the direct-fire guns, from the game's tables) and the Skaven mod's cave, which overrides it
local FIRE = { guns = --FIRE_GUNS--, ethereal = --ETHEREAL--, -- (ethereal: ghosts, unit keys from the game's tables: no lanes for them, none for their walk)
	kind_radius = --KIND_RADIUS--, -- (a unit of another mod that says is_infantry / is_war_beasts is 'mi', is_cavalry 'mc', from this model radius on: the best split of the vanilla units, unitkinds.py)
	skv = { site = '--SKV_SITE--', site_off = --SKV_SITE_OFF--, cave_a = '--SKV_CAVE_A--', cave_b = '--SKV_CAVE_B--', cave_c = '--SKV_CAVE_C--', off_enable = --SKV_OFF_ENABLE--, off_all = --SKV_OFF_ALL--,
		off_shooters = --SKV_OFF_SHOOTERS--, off_blockers = --SKV_OFF_BLOCKERS--, max_shooters = --SKV_MAX_SHOOTERS--, max_blockers = --SKV_MAX_BLOCKERS-- } }
-- end of generated part -------------------------------------------------------------------------------------------

--FIND_SITE--

local NEEDED = { 'find_pattern', 'hook_info', 'code_cave', 'game_alloc', 'alloc', 'read', 'read_original', 'write', 'read_pointer', 'read_uint32', 'read_float', 'ud_topointer', 'add', 'is_null', 'tostring', 'uint32' }
local COUNTERS = { COUNT, CN.REACHED, CN.HUNG, CN.CHECKS, CN.FORCED, CN.JOBS_DONE, CN.CARROTS, CN.CARROT_SEEN, CN.CARROTS_NEG, CN.PLACE_HIT, CN.PLACE_MISS }

local mr = nil
local state = { dead = false, tbl = nil, pool = nil, uid_offset = nil, buffer = nil, started = false, units = {}, slots = 0, ticks = 0, cfg = { enabled = true, lanes = 'auto', expendable = false, wavering = true, fire = true, logging = 'off' }, clock = nil, dt = TICK_MS / 1000, fighting = false, last = {}, opened = 0, cost = 0, longest = 0, ph = {}, ph_look = {}, sent_look = 0, deferred = 0, logbuf = {} }

-- the release build writes no file of its own: the MCT option "Logging" (level 0 off, the default / 1 problems / 2
-- basic) sends lines to the game's own mod log (lua_mod_log.txt). Problems: the start, switched off and why, script
-- errors, units left out. Basic: also the settings, every opening / closing / refusal / miss as one short line, and the
-- battle's cost at the end. The full log is the test build (lanes.py build without --release). Lines before the
-- settings are read wait in a short buffer.
local RELEASE = { on = --RELEASE--, level = 0, decided = false, buffer = {},
	keep = { { 'Military Drill', 1 }, { 'MOD OFF', 1 }, { 'ERROR', 1 }, { 'LEFT OUT', 1 }, { 'WALKER COLUMNS OFF', 1 }, { 'LEADERSHIP UNAVAILABLE', 1 },
		{ 'memreader Plus', 2 }, { 'settings', 2 }, { 'fighting starts', 2 }, { 'OPEN', 2, true }, { 'FIRE', 2, true },
		{ 'CLOSE ', 2, true }, { 'NO LANES', 2, true }, { 'WIDER', 2, true }, { 'MISSED?', 2, true }, { 'LONG LINES?', 2 }, { 'SHAPE CHECK', 2 },
		{ 'NARROW', 2, true }, { 'RESTORED', 2, true }, { 'GHOST', 2 }, { 'LATE TEST FAILED', 1 } },
	LEVELS = { off = 0, problems = 1, basic = 2 } }

-- (085n) the battle keeper: every battle's log is also kept in one of 20 ring files <stem>NN.txt in the game folder (the
-- index file holds the last slot used). Test build: the whole units_lanes_log.txt of the battle; release (MCT Logging not
-- Off): the lines sent to the game's mod log. The names hold no "log" (the shared collector archives every *log*.txt).
-- Its functions are below log()
RELEASE.ring = { stem = RELEASE.on and 'military_drill_battle_' or 'units_lanes_battle_', index = RELEASE.on and 'military_drill_battles.txt' or 'units_lanes_battles.txt',
	slots = 20, name = nil, off = false, buf = {} }

-- (test build) the buffered lines to the file; (release, 085n) the mod log lines of the look to the battle's ring file
function RELEASE.flush()
	if RELEASE.on then
		local buf = RELEASE.ring.buf
		if #buf > 0 then
			RELEASE.ring.buf = {}
			RELEASE.ring_put(table.concat(buf))
		end
		return
	end
	local lines = state.logbuf
	if #lines == 0 then return end
	state.logbuf = {}
	local file = io.open(LOG_FILE, state.started and 'a' or 'w')
	state.started = true
	local text = table.concat(lines)
	if file then
		file:write(text)
		file:close()
	end
	RELEASE.ring_put(text) -- (085n: the same text to the battle's ring file)
end

-- (release) one line to the game's mod log; 085n: and to the battle's ring file, in one go at the end of the look (outside
-- a look at once; hold: the caller flushes)
function RELEASE.write(message, hold)
	pcall(function() ModLog('[Military Drill] ' .. message) end)
	local ring = RELEASE.ring
	if ring.off then return end
	ring.buf[#ring.buf + 1] = '[Military Drill] ' .. tostring(message) .. '\n'
	if not hold and not state.in_tick then RELEASE.flush() end
end

-- (release) a line cut before its first ' | ' (the details of the test build's log); bytes only, no string.find
function RELEASE.cut(message)
	for i = 1, #message - 2 do
		if message:byte(i) == 32 and message:byte(i + 1) == 124 and message:byte(i + 2) == 32 then return (string.sub_lua or string.sub)(message, 1, i - 1) end
	end
	return message
end

-- (release) the logging level is known: the lines that waited are written or dropped
function RELEASE.decide(level)
	RELEASE.decided, RELEASE.level = true, level
	for _, line in ipairs(RELEASE.buffer) do
		if line[2] <= level then RELEASE.write(line[1], true) end
	end
	RELEASE.buffer = {}
	if not state.in_tick then RELEASE.flush() end -- (085n: the lines that waited, to the ring file in one go)
end

-- (release) true when a line of this level would be dropped (logging below it): work done only to build such a line can be skipped.
-- Lines that no RELEASE.keep prefix keeps are dropped at every level: guard them with `not RELEASE.on` instead
function RELEASE.quiet(level)
	return RELEASE.on and RELEASE.decided and RELEASE.level < level
end

local function log(message)
	if RELEASE.on then
		if RELEASE.decided and RELEASE.level == 0 then return end
		message = tostring(message)
		for _, k in ipairs(RELEASE.keep) do
			if (string.sub_lua or string.sub)(message, 1, #k[1]) == k[1] then
				if k[3] then message = RELEASE.cut(message) end
				-- (switched off before the fighting: the MCT option is read on the spot, or the line would be lost)
				if not RELEASE.decided and k[1] == 'MOD OFF' then
					local ok, v = pcall(function() return get_mct():get_mod_by_key('military_drill'):get_option_by_key('military_drill_logging'):get_finalized_setting() end)
					RELEASE.decide(ok and RELEASE.LEVELS[v] or 0)
				end
				if not RELEASE.decided then
					if #RELEASE.buffer < 50 then RELEASE.buffer[#RELEASE.buffer + 1] = { message, k[2] } end
				elseif k[2] <= RELEASE.level then
					RELEASE.write(message)
				end
				return
			end
		end
		return
	end
	-- (test build) the lines of one look are written in one go at its end (opening and closing the file for every line took a
	-- share of the stutter spikes, run 51); outside a look at once
	state.logbuf[#state.logbuf + 1] = os.date('%H:%M:%S') .. ' ' .. tostring(message) .. '\n'
	if not state.in_tick then RELEASE.flush() end
end

-- (085n) the slot of a new battle: the index file's last slot + 1 (1 .. 20; missing / unreadable / garbage counts as 0)
-- (085p: the 2nd value is true when the index file opened but did not parse: the BATTLE line says so)
function RELEASE.ring_slot()
	local ring, last, unreadable = RELEASE.ring, 0, false
	local file = io.open(ring.index, 'r')
	if file then
		local ok, text = pcall(file.read, file, '*a')
		file:close()
		last = ok and type(text) == 'string' and tonumber(text) or nil
		if last == nil or last ~= last then last, unreadable = 0, true end -- (no number; NaN)
	end
	last = math.floor(math.max(0, math.min(ring.slots, last)))
	return last % ring.slots + 1, unreadable
end

-- (085n) text to this battle's ring file; the first call takes the next slot (index file) and starts the file ('w') with
-- the BATTLE line. Any io failure: the keeper is off for this battle and one line says so (the mod's own work goes on)
function RELEASE.ring_put(text)
	local ring = RELEASE.ring
	if ring.off then return end
	local ok, problem = pcall(function()
		local mode = 'a'
		if not ring.name then
			local slot, unreadable = RELEASE.ring_slot()
			local file = assert(io.open(ring.index, 'w'))
			file:write(('%d'):format(slot))
			file:close()
			ring.name = ('%s%02d.txt'):format(ring.stem, slot)
			text = ('BATTLE %s slot %02d%s\n'):format(os.date('%Y-%m-%d %H:%M:%S'), slot, unreadable and ' (index unreadable)' or '') .. text
			mode = 'w'
		end
		local file = assert(io.open(ring.name, mode))
		local wrote, problem = file:write(text) -- (085p: write returns nil on failure - a full disk - instead of throwing: closed first, then the assert)
		file:close()
		assert(wrote, problem)
	end)
	if ok then return end
	ring.off, ring.buf = true, {}
	log('Military Drill battle keeper OFF for this battle (no more battle files): ' .. tostring(problem))
end

-- CA's string.sub (and so s:sub) counts UTF-8 characters, not bytes: bytes >= 0x80 made the raw words short, the
-- station record slid by 5-6 bytes and its clock word became the model's state (runs 24-27 crashed at 0x32611ec)
local byte_sub = string.sub_lua or string.sub

-- the 4 bytes of a float, built from SMALL numbers only. Run 22: the game's Lua keeps numbers in single precision,
-- so whole numbers above 2^24 are rounded (4294967295 = -1 became 4294967296 -> bytes 0 0 0 0: cave 4 got lanes
-- k 0 .. 0 and sent every point to one lane). Words read from the game are copied as raw bytes for the same reason.
-- NaN / infinity by their text: the game's Lua compares NaN wrongly, so a range test alone does not catch it. Only
-- string.byte: run 31 (build49) used string.find(t, 'nan', 1, true) here, and in the game's Lua that broke the
-- whole Lua state at load (0 units listed, the timer manager failing, every later battle script not loaded; the
-- loadfast mod's notes describe the same). Never use find / match / gsub / lower / upper in these scripts.
local function not_a_number(x)
	local t = tostring(x)
	for i = 1, #t do
		local c = t:byte(i)
		-- digits, signs, the point and the exponent mark only ('nan', 'inf', '-nan(ind)', '1.#INF' have other signs)
		if not ((c >= 48 and c <= 57) or c == 43 or c == 45 or c == 46 or c == 69 or c == 101) then return true end
	end
	return false
end

local function float_bytes(x)
	if type(x) ~= 'number' or not_a_number(x) or not (x > -1000000 and x < 1000000) then error('not a usable number: ' .. tostring(x), 0) end
	if x == 0 then return '\0\0\0\0' end
	local sign = 0
	if x < 0 then sign, x = 1, -x end
	local m, e = math.frexp(x)
	local exponent = e + 126
	local fraction = math.floor((m * 2 - 1) * 8388608 + 0.5)
	if fraction == 8388608 then fraction, exponent = 0, exponent + 1 end
	if exponent < 1 or exponent > 254 or fraction % 1 ~= 0 or fraction < 0 or fraction > 8388607 then error('not a usable number: ' .. tostring(x), 0) end
	return string.char(fraction % 256, math.floor(fraction / 256) % 256, math.floor(fraction / 65536) + (exponent % 2) * 128, math.floor(exponent / 2) + sign * 128)
end

-- the 4 bytes of a small negative whole number (two's complement), built from small numbers only
local function s32(n)
	local m = -n - 1
	return string.char(255 - m % 256, 255 - math.floor(m / 256) % 256, 255 - math.floor(m / 65536) % 256, 255 - math.floor(m / 16777216) % 256)
end

local u32
local function put_float(offset, value)
	mr.write(state.tbl, offset, float_bytes(value))
end

-- a signed 32-bit word from its 4 raw bytes (a number read whole would be rounded in single precision: -1 showed as 0)
local function signed_word(raw)
	if type(raw) ~= 'string' or #raw ~= 4 then return 0 end
	local b1, b2, b3, b4 = raw:byte(1, 4)
	if b4 < 128 then return b1 + b2 * 256 + b3 * 65536 + b4 * 16777216 end
	return -((255 - b1) + (255 - b2) * 256 + (255 - b3) * 65536 + (255 - b4) * 16777216) - 1
end

-- the 4 bytes of a 32-bit number, lowest first
function u32(n)
	return string.char(n % 256, math.floor(n / 256) % 256, math.floor(n / 65536) % 256, math.floor(n / 16777216) % 256)
end

-- a float of the game from its 4 raw bytes at raw[i], or nil when it is not an ordinary number (NaN / infinity: the
-- game's Lua compares NaN wrongly) or out of range. Decoded here from small numbers only (exact in single precision;
-- read_uint32 would round 0xFFFFFFFF to 2^32): one memreader call per float, or one for x / y / z (the cost spikes were
-- the model reads, 8 calls per model)
local function float_of(raw, i)
	if type(raw) ~= 'string' or #raw < i + 3 then return nil end
	local b1, b2, b3, b4 = raw:byte(i, i + 3)
	local e = (b4 % 128) * 2 + math.floor(b3 / 128)
	if e == 255 then return nil end
	local m = (b3 % 128) * 65536 + b2 * 256 + b1
	local v = (e == 0) and m * 2 ^ -149 or (m + 8388608) * 2 ^ (e - 150)
	if b4 >= 128 then v = -v end
	if not (v > -100000 and v < 100000) then return nil end
	return v
end

local function get_float(pointer, offset)
	return float_of(mr.read(pointer, offset, 4), 1)
end

-- where a model stands: x, y, z (each nil when unreadable), with ONE memreader call
local function get_xyz(model)
	local raw = mr.read(model, 0x88, 12)
	return float_of(raw, 1), float_of(raw, 5), float_of(raw, 9)
end

-- close every lane and switch the caves off: the game is then exactly as without the mod
local function switch_off()
	if not state.tbl then return end
	mr.write(state.tbl, ENABLE, mr.uint32(0))
	mr.write(state.tbl, CN.WALKERS, mr.uint32(0))
	mr.write(state.tbl, CN.JOBS_ANY, mr.uint32(0))
	mr.write(state.tbl, GHOST.COUNT, mr.uint32(0)) -- (the ghost list: count first; the units in it stay as they are)
	mr.write(state.tbl, GHOST.PASS.COUNT, mr.uint32(0)) -- (085l: the pair list the same way)
	for slot = 0, MAX_UNITS - 1 do
		mr.write(state.tbl, LIST + ENTRY * slot + E_L, mr.uint32(0))
		mr.write(state.tbl, LIST + ENTRY * slot + E_PENDING, mr.uint32(0))
		mr.write(state.tbl, LIST + ENTRY * slot + E_WQ, mr.uint32(0))
	end
end

local function give_up(reason)
	state.dead = true
	pcall(NARROW.restore_all, 'the mod is off') -- (085e: narrowed walkers get their own orders back)
	pcall(switch_off)
	state.in_tick = false -- (the line is written at once)
	log('MOD OFF: ' .. tostring(reason))
end

local function raw8(pointer)
	state.buffer = state.buffer or mr.alloc(16)
	mr.write(state.buffer, 0, pointer)
	return mr.read(state.buffer, 0, 8)
end

local function hex(pointer)
	return mr.tostring(pointer)
end

