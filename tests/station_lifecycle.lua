-- Run from the repository root: luajit tests/station_lifecycle.lua
local SCRIPT = "gamedata/scripts/compass_station.script"
local ITEM_LTX = "gamedata/configs/items/items/items_compass_station.ltx"
local LIMIT_KEY = "compass_station/max_stations"
local BREAK_KEY = "compass_station/guiding_break_chance"
local CALIBRATION_KEY, HOUR = "compass_station/calibration_hours", 3600
local BROKEN_NEWS, STORM_NEWS = "st_compass_news_recall_broken", "st_compass_news_storm_reroute"
local PROP, KIT = "placeable_compass_station", "itm_compass_station"
local SOURCE, EXTRA = 101, 107
local CAPACITY, TRIP_COST, GAUSS_ROUND = 10000, 2500, 1250
local BATTERY = "batteries_exo"
local SIX = "101,102,103,104,105,106"

-- Level, level ID, arrival position, level vertex, game vertex. Only Cordon is online.
local sites = {
    { "l01_escape",      2, { -249.9, -24.8, -134.4 },  12462,  371 },
    { "k01_darkscape",   5, {  367.9,  22.0,  282.6 }, 803359, 1396 },
    { "l04_darkvalley",  6, {   37.9,   4.5,  -84.4 }, 209157, 1646 },
    { "l07_military",    9, { -249.0,  -6.4,  293.4 }, 117531, 2165 },
    { "l08_yantar",     10, {    7.8,  21.7,    0.4 },  92856, 2234 },
    { "l09_deadcity",   11, {   61.0,  15.6,   94.7 }, 214381, 2413 },
}

local function eq(actual, expected, what)
    if actual ~= expected then
        error(("%s: expected %s, got %s"):format(what, tostring(expected), tostring(actual)), 2)
    end
end

local function copy(value)
    if type(value) ~= "table" then return value end
    local out = {}
    for k, v in pairs(value) do out[k] = copy(v) end
    return out
end

local function server(id, section)
    return { id = id, section_name = function() return section end }
end

local function client(id, section)
    return {
        id = function() return id end,
        section = function() return section end,
        position = function() return { x = -249.9, y = -24.8, z = -134.4 } end,
        level_vertex_id = function() return 12462 end,
        game_vertex_id = function() return 371 end,
    }
end

local function failure(mode)
    if mode == "throw" then error("injected engine exception") end
    if mode == "false" then return false end
    assert(mode == "nil", "unexpected fault: " .. tostring(mode))
    return nil
end

-- A reload keeps the engine world (including HF records and actor inventory),
-- but gets a fresh script namespace, locals and callback registrations.
local function boot(w, data, ready)
    local sim = {}
    function sim:object(id)
        id = tonumber(id)
        if id ~= SOURCE and id ~= 0 then
            if w.lookup == "throw" then error("ALife object lookup failed") end
            if w.lookup == "warming" then return nil end
        end
        return w.server[id]
    end
    local function alife()
        if w.lookup ~= "unavailable" then return sim end
    end
    local function release(id)
        id = tonumber(id)
        w.releases[#w.releases + 1] = { id = id, refunds = #w.items }
        if w.on_release then w.on_release(id) end
        if w.release_result ~= "ok" then return failure(w.release_result) end
        if not w.server[id] then return false end
        w.server[id], w.client[id] = nil, nil
        return true
    end

    local events = {}
    local function clock() return w.now end -- session uptime, independent of the campaign
    local function campaign_ctime(elapsed)
        w.game_clock_reads = w.game_clock_reads + 1 -- count unsafe calls even if the script catches errors
        return { seconds = 10000 * 86400 + elapsed, -- fixed campaign epoch, not the current level's load time
            diffSec = function(self, origin) return self.seconds - origin.seconds end }
    end
    local env = setmetatable({
        db = { actor = w.client[0] },
        compass_station_fuel = {
            CAPACITY = CAPACITY, GAUSS_ROUND = GAUSS_ROUND,
            fuel_kind = function() return "military" end,
            take_charge = function(actor, space)
                w.takes[#w.takes + 1] = { actor = actor, space = space }
                local taken = math.min(w.fuel, space)
                w.fuel = w.fuel - taken
                return taken, "military"
            end,
        },
        ui_mcm = w.options and {
            get = function(key) return w.options[key] end,
            set = function(key, value) w.options[key] = value end,
        },
        game = { get_game_time = function() return campaign_ctime(w.game_sec) end },
        level = {
            present = function() return w.map ~= nil end,
            name = function() return w.map end,
            get_start_time = function() return campaign_ctime(0) end,
            object_by_id = function(id) return w.client[tonumber(id)] end,
        },
        alife = alife,
        alife_object = function(id) local s = alife(); return s and s:object(id) end,
        alife_create_item = function(section, parent)
            w.creates = w.creates + 1
            if w.create_result ~= "ok" then return failure(w.create_result) end
            local item = server(1000 + #w.items, section)
            item.parent_id = parent:id()
            w.items[#w.items + 1], w.server[item.id] = item, item
            return item
        end,
        alife_release = function(obj) return release(type(obj.id) == "function" and obj:id() or obj.id) end,
        alife_release_id = release,
        placeable_furniture = { func_place_item = function(kit)
            w.previews, w.preview_kit = w.previews + 1, kit
        end },
        hf_obj_manager = {
            get_data = function(id) return w.hf[id] end,
            update_data = function(id, fields)
                w.hf[id] = w.hf[id] or {}
                for k, v in pairs(fields) do w.hf[id][k] = v end
            end,
            delete_data = function(id) w.hf[id] = nil end,
        },
        RegisterScriptCallback = function(name, fn) events[name] = fn end,
        UnregisterScriptCallback = function(name, fn) if events[name] == fn then events[name] = nil end end,
        printf = function() end,
        os = setmetatable({ clock = clock, time = clock }, { __index = os }),
        time_global = function() return w.now * 1000 end,
    }, { __index = _G })
    -- Installed xtime has get_game_sec(), not game_sec().
    env.xtime = { get_game_sec = function() return env.game.get_game_time():diffSec(env.level.get_start_time()) end }
    if w.event ~= nil then
        env.xr_conditions = {}
        if w.event ~= "missing" then
            env.xr_conditions.surge_started = function(...)
                w.surge_checks = w.surge_checks + 1
                eq(select("#", ...), 0, "stock surge_started() arguments")
                if w.event == "throw" then error("storm state unavailable") end
                return w.event == "emission" or w.event == "psy-storm"
            end
        end
    end
    env._G = env
    if w.setup_fuel then w.setup_fuel(env) end
    setfenv(assert(loadfile(SCRIPT)), env)()
    env.on_game_start()
    w.api, w.events = env, events
    events.load_state(data)
    if ready then events.actor_on_first_update() end -- compass_on_actor_first_update
end

local function fixture(startup_lookup, station_count, options, event, charges, setup_fuel)
    local w = {
        event = event, surge_checks = 0, takes = {}, fuel = 0, setup_fuel = setup_fuel,
        map = sites[1][1], game_sec = 18 * HOUR, game_clock_reads = 0,
        server = {}, client = {}, hf = {}, items = {}, releases = {}, creates = 0, previews = 0,
        create_result = "ok", release_result = "ok", now = 86400, lookup = startup_lookup, options = options,
    }
    w.server[0], w.client[0] = server(0, "actor"), client(0, "actor")
    w.client[0].alive = function() return not w.dead end
    local stations = {}
    for i = 1, station_count or #sites do
        local id = SOURCE + i - 1
        local level, level_id, pos, lv, gv = unpack(sites[(i - 1) % #sites + 1])
        stations[tostring(id)] = {
            id = id, level = level, label = level, level_label = level, level_id = level_id,
            pos = copy(pos), lvid = lv, gvid = gv, placed_at = 36000 + i,
            station_pos = { pos[1] + 1, pos[2], pos[3] }, station_lvid = lv + 1, station_gvid = gv + 1,
            calibration_started_at = 36000 + i, calibration_start_game_sec = 36000 + i,
            charge_units = charges and charges[id],
        }
        w.server[id], w.hf[id] = server(id, PROP), { compass_registered = true }
    end
    if w.server[SOURCE] then w.client[SOURCE] = client(SOURCE, PROP) end
    boot(w, { compass_data = { stations = stations } }, not startup_lookup)
    return w
end

local function limited_fixture(limit, station_count, charges)
    return fixture(nil, station_count, { [LIMIT_KEY] = limit }, nil, charges)
end

local function snapshot(w)
    local data = {}
    w.events.save_state(data)
    return copy(data) -- serialize the whole payload, not references into the old module
end

local function saved_charge(w, id)
    return snapshot(w).compass_data.stations[tostring(id)].charge_units
end

local function expect_power(w, id, charge)
    local power = w.api.get_station_power(id)
    eq(type(power), "table", "power status for station " .. id)
    eq(power.charge, charge, "charge units at station " .. id)
    eq(power.capacity, CAPACITY, "station capacity")
    eq(power.trip_cost, TRIP_COST, "station trip cost")
    return power
end

local function station_ids(stations)
    local ids = {}
    for _, station in pairs(stations) do ids[#ids + 1] = station.id end
    table.sort(ids)
    return table.concat(ids, ",")
end

local function expect_saved(w, expected)
    eq(station_ids(snapshot(w).compass_data.stations), expected, "station IDs in next save")
end

local function kit_place_action(w)
    local section, action
    for line in io.lines(ITEM_LTX) do
        section = line:match("^%s*%[([^%]]+)%]") or section
        if section == KIT then
            action = line:match("^%s*use1_action_functor%s*=%s*([^%s;]+)") or action
        end
    end
    local name = action and action:match("^compass_station%.([%w_]+)$")
    return assert(name and w.api[name], KIT .. ": unresolved use1_action_functor: " .. tostring(action))
end

local function add_extra_prop(w, online, id)
    id = id or EXTRA
    w.server[id], w.hf[id] = server(id, PROP), { condition = 0.875 }
    w.client[id] = online and client(id, PROP) or nil
end

local function hf_place(w, id, online)
    add_extra_prop(w, online, id)
    w.events.hf_on_furniture_place(id)
end

local function bind_extra_if_present(w)
    -- HF may have reported only a server ID. Don't resurrect a prop released on placement.
    if w.server[EXTRA] then
        w.client[EXTRA] = w.client[EXTRA] or client(EXTRA, PROP)
        w.api.station_bound(EXTRA)
    end
end

local function place_and_bind(w, already_online)
    hf_place(w, EXTRA, already_online)
    bind_extra_if_present(w)
end

local function expect_rejected(w, id, saved_ids)
    id = id or EXTRA
    eq(#w.items, 1, "successful refunds")
    local item = w.items[1]
    eq(item:section_name(), KIT, "returned item section")
    eq(item.parent_id, 0, "returned item owner")
    eq(w.server[item.id], item, "returned item still in inventory")
    assert(#w.releases > 0, "no release attempted")
    for _, attempt in ipairs(w.releases) do
        eq(attempt.id, id, "release target")
        eq(attempt.refunds, 1, "successful refunds before release attempt")
    end
    eq(w.server[id], nil, "rejected server prop")
    eq(w.hf[id], nil, "HF record after successful rejection")
    expect_saved(w, saved_ids or SIX)
end

local passed, failed = 0, 0
local function test(name, fn)
    local ok, err = pcall(fn)
    if ok then
        passed = passed + 1
        print("ok   " .. name)
    else
        failed = failed + 1
        print("FAIL " .. name .. "\n     " .. tostring(err))
    end
end

local function expect_calibration(w, id, remaining)
    local status = w.api.get_station_calibration_status(id)
    eq(status.remaining, remaining, "calibration seconds remaining at " .. id)
    eq(status.ready, remaining == 0, "calibration ready at " .. id)
end

local function saved_start(w, id)
    return snapshot(w).compass_data.stations[tostring(id)].calibration_start_game_sec
end

test("18:00 Dead City placement calibrates offline in Limansk and survives the return binder", function()
    local w = fixture(nil, 0, { [CALIBRATION_KEY] = 4 })
    local function visit(map, hour)
        w.events.actor_on_net_destroy()
        w.client[SOURCE], w.client[EXTRA] = nil, nil
        w.map, w.game_sec, w.now = map, hour * HOUR, w.now + 5
        w.events.actor_on_first_update()
    end
    visit("l10_limansk", 12)
    hf_place(w, SOURCE, true) -- already calibrated when we use its selector at 21:00
    visit("l09_deadcity", 18)
    place_and_bind(w, true)
    expect_calibration(w, EXTRA, 4 * HOUR)

    visit("l10_limansk", 21)
    w.client[SOURCE] = client(SOURCE, PROP)
    w.api.station_bound(SOURCE)
    local row = assert(w.api.get_destination_options(SOURCE)[1], "missing offline Dead City destination")
    eq(row.id, EXTRA, "offline target")
    eq(row.calibration_remaining, HOUR, "21:00 selector countdown")
    eq(row.calibration_ready, false, "offline target still calibrating")
    eq(row.failure_chance, 25, "one uncalibrated endpoint")
    eq(row.success_chance, 75, "21:00 selector success odds")
    expect_calibration(w, EXTRA, HOUR)

    visit("l09_deadcity", 21)
    bind_extra_if_present(w)
    w.api.station_first_update(EXTRA)
    expect_calibration(w, EXTRA, HOUR)
    w.game_sec = 22 * HOUR
    expect_calibration(w, EXTRA, 0)
    eq(w.api.get_destination_options(EXTRA)[1].failure_chance, 10, "both endpoints calibrated at 22:00")
    eq(saved_start(w, EXTRA), 18 * HOUR, "deployment start survives rebind")
end)

test("sleep across midnight and reload with reset uptime preserve campaign progress", function()
    local w = fixture(nil, 0)
    w.game_sec, w.now = 23 * HOUR, 1200
    place_and_bind(w, true)
    w.game_sec = 26 * HOUR -- slept until 02:00, no device time elapsed
    local saved = snapshot(w)
    w.now = 2
    boot(w, saved, true)
    expect_calibration(w, EXTRA, HOUR)
    w.now = w.now + 2 * HOUR -- paused campaign; uptime alone must not finish calibration
    expect_calibration(w, EXTRA, HOUR)
    w.game_sec = 27 * HOUR
    expect_calibration(w, EXTRA, 0)
end)

test("changing calibration hours, including zero, uses the original placement", function()
    local w = fixture(nil, 0, { [CALIBRATION_KEY] = 0 })
    hf_place(w, EXTRA, true)
    expect_calibration(w, EXTRA, 0)
    w.game_sec = w.game_sec + 3 * HOUR
    w.options[CALIBRATION_KEY] = 6
    w.events.on_option_change()
    expect_calibration(w, EXTRA, 3 * HOUR)
    w.options[CALIBRATION_KEY] = 2
    w.events.on_option_change()
    expect_calibration(w, EXTRA, 0)
end)

test("a new placement at a recycled ID gets its own start before the client binds", function()
    local w = fixture(nil, 1)
    expect_calibration(w, SOURCE, 0)
    add_extra_prop(w, false, SOURCE)
    w.events.hf_on_furniture_spawn(SOURCE)
    w.events.hf_on_furniture_place(SOURCE)
    eq(saved_start(w, SOURCE), w.game_sec, "new server-only deployment start")
    expect_calibration(w, SOURCE, 4 * HOUR)
    w.game_sec = w.game_sec + HOUR
    w.client[SOURCE] = client(SOURCE, PROP)
    w.api.station_bound(SOURCE)
    expect_calibration(w, SOURCE, 3 * HOUR)
end)

test("a new placement saved before the clock is available doesn't inherit legacy calibration credit", function()
    local w = fixture(nil, 0)
    w.api.game.get_game_time = function() error("world clock not ready") end
    hf_place(w, EXTRA, false)
    local saved = snapshot(w)
    w.now, w.game_sec = 8, 0 -- a genuine campaign epoch, not a no-level sentinel
    boot(w, saved, true)
    expect_calibration(w, EXTRA, 4 * HOUR)
    eq(saved_start(w, EXTRA), 0, "fresh deployment anchored at the first valid campaign clock")
    w.game_sec = HOUR
    expect_calibration(w, EXTRA, 3 * HOUR)
end)

local function legacy_hf(start, remaining)
    return { compass_registered = true, compass_calibration_started_at = start,
        compass_calibration_ready_at = start + 4 * HOUR, compass_calibration_remaining = remaining,
        compass_calibration_ready = remaining == 0 }
end

test("first safe actor update credits legacy HF elapsed time, even for an offline station", function()
    local w = fixture("warming", 2, { [CALIBRATION_KEY] = 6 }, nil, { [102] = 6250 })
    assert(w.api.set_home_station(102))
    local saved = snapshot(w)
    for _, station in pairs(saved.compass_data.stations) do
        station.calibration_start_game_sec = nil
        w.hf[station.id] = legacy_hf(station.calibration_started_at, station.id == SOURCE and 0 or HOUR)
    end
    w.now = 2
    boot(w, saved, false)
    eq(w.game_clock_reads, 0, "campaign clock during on_game_start/load_state")
    w.api.station_bound(SOURCE)
    w.api.station_first_update(SOURCE)
    eq(w.game_clock_reads, 0, "campaign clock in pre-actor furniture binder")
    w.lookup, w.map = nil, nil
    w.events.actor_on_first_update()
    w.api.get_station_calibration_status(SOURCE)
    eq(w.game_clock_reads, 0, "campaign clock without a level")

    w.map, w.game_sec = sites[1][1], 20 * HOUR
    assert(w.events.actor_on_update, "missing retry for the unavailable campaign clock")()
    eq(w.events.actor_on_update, nil, "no ticking callback after the deployments have timestamps")
    w.game_sec = 21 * HOUR -- no save, selector or visit to 102 at migration time
    eq(saved_start(w, 102), 17 * HOUR, "offline: old 4h duration minus 1h remaining at first safe update")
    expect_calibration(w, 102, 2 * HOUR) -- 3h old progress + another hour, under the new 6h duration
    eq(saved_start(w, SOURCE), 16 * HOUR, "early binder preserved the ready/zero HF snapshot's 4h credit")
    expect_calibration(w, SOURCE, HOUR)
    eq(saved_charge(w, 102), 6250, "migration did not touch offline station fuel")
    eq(w.api.is_home_station(102), true, "migration preserved home")
end)

for _, case in ipairs({
    { "missing", function() return nil end },
    { "reused ID", function(start) return legacy_hf(start + 1, HOUR) end },
    { "unregistered", function(start)
        local hf = legacy_hf(start, HOUR)
        hf.compass_registered = false
        return hf
    end },
    { "impossible remaining time", function(start) return legacy_hf(start, 5 * HOUR) end },
}) do
    test("deployed legacy station is grandfathered for untrustworthy HF data: " .. case[1], function()
        local w = fixture(nil, 2, { [CALIBRATION_KEY] = 6 })
        local saved = snapshot(w)
        local station = saved.compass_data.stations["102"]
        station.calibration_start_game_sec = nil
        w.hf[102] = case[2](station.calibration_started_at)
        if not w.hf[102] then station.calibration_started_at = nil end -- oldest saves have only placed_at
        w.game_sec, w.now = 11 * HOUR, 2 -- legacy start looks like ~10:00 but was uptime, not campaign time
        boot(w, saved, true)
        expect_calibration(w, 102, 0)
        eq(saved_start(w, 102), w.game_sec - 6 * HOUR, "deployed legacy station credited the current duration")
    end)
end

test("the only station opens the selector and can be chosen as home", function()
    local w = fixture(nil, 1)
    local opens = 0
    w.api.compass_station_ui = { start_dialog = function(id)
        opens = opens + 1
        eq(id, SOURCE, "selector source")
        eq(#w.api.get_destination_options(id), 0, "no self destination")
        eq(w.api.is_home_station(id), false, "first station is not automatically home")
        eq(w.api.set_home_station(id), true, "select home from the empty selector")
    end }
    w.api.activate_station(SOURCE)
    eq(opens, 1, "selector opens")
    eq(w.api.is_home_station(SOURCE), true, "selected home")
end)

test("only registered stations can replace the current home", function()
    local w = fixture()
    eq(w.api.is_home_station(nil), false, "nil is not an unset home")
    eq(w.api.set_home_station(SOURCE), true, "select first home")
    eq(w.api.set_home_station("102"), true, "select a different, offline station")
    eq(w.api.is_home_station(SOURCE), false, "previous home")
    eq(w.api.set_home_station(102), true, "reselect same home")

    add_extra_prop(w, true) -- a real COMPASS prop, but not in the registry
    eq(w.api.set_home_station(EXTRA), false, "unregistered prop")
    eq(w.api.is_home_station(EXTRA), false, "unregistered prop is not home")
    eq(w.api.set_home_station(nil), false, "nil cannot select or clear home")
    eq(w.api.is_home_station("102"), true, "invalid selections preserve home")
    expect_saved(w, SIX)
end)

test("only a valid home destination is pinned; other rows keep their label order", function()
    local w = fixture()
    local original = w.api.get_destination_options(SOURCE)
    eq(#original, 5, "full destination list")
    for i, option in ipairs(original) do
        eq(option.is_home, false, "no initial home marker")
        assert(i == 1 or original[i - 1].label <= option.label, "destinations not alphabetical")
    end
    local last = original[#original]
    assert(w.api.set_home_station(tostring(last.id)))
    local pinned = w.api.get_destination_options(SOURCE)
    eq(#pinned, #original, "pinning does not add a duplicate")
    eq(pinned[1].label, last.label, "display tag is not part of the stored name")
    eq(pinned[1].id, last.id, "home moves from last to first")
    eq(pinned[1].is_home, true, "home marker")
    for i = 2, #pinned do
        eq(pinned[i].id, original[i - 1].id, "remaining destination order")
        eq(pinned[i].is_home, false, "non-home destination")
    end
    assert(w.api.set_home_station(SOURCE))
    local at_home = w.api.get_destination_options(SOURCE)
    eq(#at_home, #original, "source is not a destination")
    for i, option in ipairs(at_home) do
        eq(option.id, original[i].id, "ordinary order restored")
        eq(option.is_home, false, "old home not marked")
    end
end)

test("home round-trips; loading an old save into the same session unsets it", function()
    local w = fixture()
    local legacy = snapshot(w)
    eq(w.api.set_home_station(102), true, "select home before saving")
    local saved = snapshot(w)
    w.lookup = "warming"
    boot(w, saved, false)
    eq(w.api.is_home_station(102), true, "saved home before ALife is ready")
    w.lookup = nil
    w.events.actor_on_first_update()
    eq(w.api.is_home_station(102), true, "home after reload")
    w.events.load_state(legacy)
    eq(w.api.is_home_station(102), false, "old save does not inherit session home")
    expect_saved(w, SIX)
end)

test("a dangling saved home is not inherited by a later registration", function()
    local w = fixture()
    eq(w.api.set_home_station(SOURCE), true, "select home")
    local data = snapshot(w)
    data.compass_data.stations[tostring(SOURCE)] = nil
    boot(w, data, true)
    w.api.station_bound(SOURCE)
    eq(w.api.is_home_station(SOURCE), false, "re-registered ID is not home")
end)

test("pickup and HF release clear only the removed station's home selection", function()
    local w = fixture()
    eq(w.api.set_home_station(SOURCE), true, "select home for pickup")
    w.events.hf_on_before_furniture_release(102)
    eq(w.api.is_home_station(SOURCE), true, "unrelated release preserves home")
    assert(w.api.station_picked_up(SOURCE) ~= false, "home pickup was vetoed")
    eq(snapshot(w).compass_data.home_station_key, nil, "no saved home after pickup")
    eq(w.api.is_home_station(SOURCE), false, "picked-up home")

    eq(w.api.set_home_station(103), true, "select home for release")
    w.events.hf_on_before_furniture_release(103)
    eq(snapshot(w).compass_data.home_station_key, nil, "no saved home after HF release")
    eq(w.api.is_home_station(103), false, "released home")
end)

test("home APIs reject confirmed stale IDs without waiting for the selector", function()
    local w = fixture()
    eq(w.api.set_home_station(102), true, "select home")
    w.server[102] = server(102, "placeable_workbench")
    eq(w.api.is_home_station(102), false, "reused ID is not home")
    eq(snapshot(w).compass_data.home_station_key, nil, "no saved home at reused ID")
    w.server[103] = nil
    eq(w.api.set_home_station(103), false, "missing ID cannot become home")
end)

test("a fresh HF spawn at the same station ID does not inherit home", function()
    local w = fixture()
    eq(w.api.set_home_station(SOURCE), true, "select home")
    w.server[SOURCE], w.client[SOURCE], w.hf[SOURCE] = server(SOURCE, PROP), nil, {}
    w.events.hf_on_furniture_spawn(SOURCE)
    eq(w.api.set_home_station(SOURCE), false, "recycled prop is not registered yet")
    w.events.hf_on_furniture_place(SOURCE)
    eq(w.api.is_home_station(SOURCE), false, "new prop at recycled ID")
    eq(w.api.set_home_station(SOURCE), true, "newly placed station is selectable")
end)

test("pre-power saves and newly placed stations start empty; unregistered IDs have no power status", function()
    local w = fixture(nil, 2) -- neither saved record has a balance in either format
    expect_power(w, SOURCE, 0)
    expect_power(w, 102, 0) -- offline is still a registered receiver
    eq(w.api.get_station_power(nil), nil, "missing ID")
    add_extra_prop(w, true)
    eq(w.api.get_station_power(EXTRA), nil, "unregistered prop")
    w.fuel = CAPACITY
    eq(w.api.recharge_station(EXTRA), false, "unregistered top-up")
    eq(#w.takes, 0, "no inventory access for an unknown station")
    w.events.hf_on_furniture_place(EXTRA)
    w.api.station_bound(EXTRA)
    expect_power(w, EXTRA, 0)
    eq(saved_charge(w, EXTRA), 0, "new station's saved charge")
    eq(saved_charge(w, SOURCE), 0, "legacy station's saved charge")
    w.server[102] = server(102, "placeable_workbench")
    eq(w.api.get_station_power(102), nil, "confirmed reused ID is not a station")
end)

test("power status and saves expose only whole units within capacity even for a malformed balance", function()
    for _, case in ipairs({ { -1, 0 }, { CAPACITY + 1, CAPACITY }, { 2345.75, 2345 },
        { "bad", 0 }, { 0/0, 0 }, { math.huge, 0 } }) do
        local raw, expected = unpack(case)
        local w = fixture(nil, 1, nil, nil, { [SOURCE] = raw })
        expect_power(w, SOURCE, expected)
        eq(saved_charge(w, SOURCE), expected, "normalized saved charge for " .. tostring(raw))
    end
end)

test("legacy counts are bounded as whole rounds before conversion to units", function()
    local w = fixture(nil, 1)
    local function migrate(rounds)
        local old = snapshot(w)
        local source = old.compass_data.stations[tostring(SOURCE)]
        source.charge_units, source.charge_rounds = nil, rounds
        boot(w, old, true)
        return saved_charge(w, SOURCE)
    end
    for rounds = 0, 8 do eq(migrate(rounds), rounds * GAUSS_ROUND, "legacy round count " .. rounds) end
    for _, case in ipairs({ { -1, 0 }, { 9, CAPACITY }, { 2.5, 2 * GAUSS_ROUND }, { "bad", 0 } }) do
        eq(migrate(case[1]), case[2], "malformed legacy count " .. tostring(case[1]))
    end
end)

test("legacy Gauss rounds migrate once; mixed records keep their units, including zero", function()
    local w = fixture(nil, 3)
    local old = snapshot(w)
    local stations = old.compass_data.stations
    local source, empty, partial = stations[tostring(SOURCE)], stations["102"], stations["103"]
    source.charge_units, source.charge_rounds = nil, 5 -- precharged odd-round deployment
    empty.charge_units, empty.charge_rounds = 0, 8
    partial.charge_units, partial.charge_rounds = 3123, 7
    boot(w, old, true)

    local function check_balances()
        local saved = snapshot(w)
        for id, units in pairs({ [SOURCE] = 6250, [102] = 0, [103] = 3123 }) do
            expect_power(w, id, units)
            local station = saved.compass_data.stations[tostring(id)]
            eq(station.charge_units, units, "persisted migrated balance at " .. id)
            eq(station.charge_rounds, nil, "legacy field cleared at " .. id)
        end
        return saved
    end
    local migrated = check_balances()
    boot(w, migrated, true)
    w.api.station_bound(SOURCE)
    w.api.station_first_update(SOURCE)
    check_balances()
end)

test("top-up uses the actor and free space, and the charge belongs to the individual station", function()
    local w = fixture(nil, 2, nil, nil, { [102] = 8750 })
    w.fuel = 3750
    eq(w.api.recharge_station(SOURCE), true, "partial fill")
    eq(#w.takes, 1, "one take for one top-up")
    eq(w.takes[1].actor, w.api.db.actor, "inventory owner")
    eq(w.takes[1].space, CAPACITY, "empty station space")
    expect_power(w, SOURCE, 3750)
    w.api.station_bound(SOURCE)
    w.api.station_first_update(SOURCE)
    local saved = snapshot(w)
    eq(saved.compass_data.stations[tostring(SOURCE)].charge_units, 3750, "rebind and first update preserve charge")
    eq(saved.compass_data.stations["102"].charge_units, 8750, "other station's saved charge")
    boot(w, saved, true)
    expect_power(w, SOURCE, 3750)
    expect_power(w, 102, 8750)

    eq(w.api.recharge_station(SOURCE), false, "no charge taken")
    expect_power(w, SOURCE, 3750)
    w.fuel = 15000
    eq(w.api.recharge_station(SOURCE), true, "finish filling")
    eq(#w.takes, 3, "one helper call per non-full attempt")
    eq(w.takes[3].actor, w.api.db.actor, "current actor after reload")
    eq(w.takes[3].space, 6250, "only request remaining space")
    expect_power(w, SOURCE, CAPACITY)
    eq(w.api.recharge_station(SOURCE), false, "already full")
    eq(w.fuel, 8750, "surplus inventory untouched")
    expect_power(w, 102, 8750)
end)

local function recall_fixture(home, options, event, charges, setup_fuel)
    local w = fixture(nil, 2, options or { [BREAK_KEY] = 0, ["compass_station/failure_chance"] = 100 }, event, charges, setup_fuel)
    local api, actor = w.api, w.api.db.actor
    if home then assert(api.set_home_station(home)) end
    w.moves, w.timers, w.news, w.effects, w.sounds = {}, {}, {}, {}, {}
    w.weather = { [sites[1][1]] = "atmosfear", [sites[2][1]] = "atmosfear", labx8 = "indoor" }
    local ini = {
        line_exist = function(_, section, name) return section == "level_maps_single" and w.weather[name] ~= nil end,
        r_string_ex = function(_, name, key) return key == "weathers" and w.weather[name] end,
    }
    api.game_ini = function() return ini end
    api.xcombat = { is_indoor = function() return true end } -- a building on a surface map
    w.draws = 0
    api.math = setmetatable({ random = function(...)
        w.draws = w.draws + 1
        assert(w.random, "unexpected RNG draw")
        return w.random(...)
    end }, { __index = math })
    api.vector = function() return { set = function(_, x, y, z) return { x = x, y = y, z = z } end } end
    api.xpda = { send = function(_, msg) table.insert(w.news, msg) end }
    api.level.add_pp_effector = function(name) table.insert(w.effects, name) end
    api.sound_object = { s2d = 1 }
    api.xr_sound = { get_safe_sound_object = function(path)
        return { play_no_feedback = function() table.insert(w.sounds, path) end }
    end }
    actor.position = function() return { x = 1, y = 2, z = 3 } end
    actor.set_actor_position = function(_, pos) table.insert(w.moves, { kind = "local", pos = pos }) end
    api.ChangeLevel = function(pos, lv, gv, angle, anim)
        table.insert(w.moves, { kind = "remote", pos = pos, lv = lv, gv = gv, angle = angle, anim = anim })
    end
    api.CreateTimeEvent = function(_, _, delay, action) table.insert(w.timers, { delay = delay, action = action }) end
    return w
end

local function expect_no_trip(w)
    eq(#w.moves, 0, "no movement")
    eq(#w.timers, 0, "no delayed travel")
    eq(#w.effects, 0, "no visual effects")
    eq(#w.sounds, 0, "no activation sound")
    eq(snapshot(w).compass_data.pending_arrival_effect, nil, "no armed arrival effect")
    eq(w.api.COMPASS_STATE.last_teleport_clock, 0, "no cooldown spent")
end

local function expect_blocked_recall(w, message)
    -- Exercise the cue first: a second preflight must not be needed to catch a stale home.
    local breaks, checks = 0, w.surge_checks
    local function try_break() breaks = breaks + 1; return true end
    local function cue() return w.api.recall_home(try_break) end
    for _, call in ipairs({ cue, w.api.can_recall_home }) do
        local count = #w.news
        eq(call(), false, "ineligible recall")
        eq(#w.news, count + 1, "rejection notice")
        eq(w.news[#w.news], message, "rejection reason")
    end
    eq(w.surge_checks, checks, "ineligible recall did not consult the storm detector")
    eq(breaks, 0, "no break attempt on an ineligible recall")
    eq(w.draws, 0, "no RNG before eligibility")
    expect_no_trip(w)
end

local function expect_position(move, pos)
    for i, axis in ipairs({ "x", "y", "z" }) do
        eq(move.pos[axis], pos[i], "landing " .. axis)
    end
end

local function has_news(w, id)
    for _, msg in ipairs(w.news) do if msg == id then return true end end
    return false
end

local function expect_recall_move(w, kind, pos, failure_news)
    eq(#w.moves, 1, "one move at cue")
    eq(#w.timers, 0, "recall never schedules a move")
    eq(w.moves[1].kind, kind, "travel method")
    expect_position(w.moves[1], pos)
    eq(table.concat(w.effects), "teleport.ppe", "departure effect")
    eq(table.concat(w.sounds), failure_news and [[compass\teleport_fail]] or [[compass\teleport_success]], "activation sound")
    eq(has_news(w, BROKEN_NEWS), failure_news == BROKEN_NEWS, "guiding break notice")
    eq(has_news(w, STORM_NEWS), failure_news == STORM_NEWS, "storm reroute notice")
end

test("recall from a surface interior to local home moves at the cue and spends the travel cooldown", function()
    local w = recall_fixture(SOURCE, nil, false)
    w.options["compass_station/calibration_hours"] = 168
    w.events.on_option_change()
    eq(w.api.get_station_calibration_status(SOURCE).ready, false, "home still calibrating")
    eq(w.api.can_recall_home(), true, "click preflight")
    expect_no_trip(w)
    eq(#w.news, 0, "silent successful preflight")
    eq(w.api.recall_home(), true, "local cue")
    eq(w.draws, 0, "zero guiding risk does not roll the station's 100% risk")
    expect_recall_move(w, "local", sites[1][3])
    eq(snapshot(w).compass_data.pending_arrival_effect, nil, "no cross-level arrival on local recall")
    w.options[BREAK_KEY], w.event = 50, "emission"
    w.events.on_option_change()
    local checks = w.surge_checks
    eq(w.api.can_recall_home(), false, "cooldown prevents a second activation")
    eq(w.news[#w.news], "st_compass_news_local_actor_unavailable", "cooldown notice")
    eq(w.api.recall_home(), false, "cooldown also checked at cue")
    eq(w.surge_checks, checks, "cooldown rejects before storm detection")
    eq(w.draws, 0, "cooldown rejects before the break roll")
    expect_recall_move(w, "local", sites[1][3])
    w.now = w.now + 2
    eq(w.api.can_recall_home(), true, "available after the existing cooldown")
end)

test("cue re-resolves a newly designated offline home and arms its one-shot cross-level arrival", function()
    local w = recall_fixture(SOURCE)
    eq(w.api.can_recall_home(), true, "click with local home")
    assert(w.api.set_home_station(102))
    eq(w.client[102], nil, "remote prop is offline")
    w.lookup = "throw" -- inconclusive, not grounds for discarding the saved station
    local saved, change_level = nil, w.api.ChangeLevel
    w.api.ChangeLevel = function(...)
        saved = snapshot(w) -- the engine may save/leave the level inside this call
        return change_level(...)
    end
    eq(w.api.recall_home(), true, "remote cue")
    expect_recall_move(w, "remote", sites[2][3])
    eq(w.moves[1].lv, sites[2][4], "saved landing level vertex")
    eq(w.moves[1].gv, sites[2][5], "saved landing game vertex")
    eq(w.moves[1].anim, false, "no engine travel animation/delay")
    eq(saved.compass_data.home_station_key, "102", "unconfirmed lookup preserved home")
    eq(saved.compass_data.pending_arrival_effect.target, sites[2][1], "arrival armed before transition")
    w.events.load_state(saved)
    w.events.actor_on_first_update()
    w.events.actor_on_first_update()
    eq(table.concat(w.effects, ","), "teleport.ppe,fade_in.ppe", "arrival plays once")
    eq(#w.moves, 1, "load does not replay travel")
end)

test("a registered network with no designated home does not recall", function()
    expect_blocked_recall(recall_fixture(nil, nil, "emission"), "st_compass_news_recall_no_home")
end)

for _, case in ipairs({
    { "picked up", function(w) assert(w.api.station_picked_up(102) ~= false) end },
    { "missing from ALife", function(w) w.server[102] = nil end },
    { "reused by another prop", function(w) w.server[102] = server(102, "placeable_workbench") end },
}) do
    test("recall rejects a home " .. case[1] .. " after the click", function()
        local w = recall_fixture(102, { [BREAK_KEY] = 50 }, "emission")
        eq(w.api.can_recall_home(), true, "remote home initially ready")
        case[2](w)
        expect_blocked_recall(w, "st_compass_news_recall_no_home")
        eq(snapshot(w).compass_data.home_station_key, nil, "removed home is forgotten")
        expect_saved(w, "101")
    end)
end

for _, case in ipairs({
    { "underground start", "recall_underground", function(w) w.map = "labx8" end },
    { "unlisted source level", "local_actor_unavailable", function(w) w.map = "not_a_map" end },
    { "unreadable source level", "local_actor_unavailable", function(w) w.map = nil end },
    { "unavailable map data", "local_actor_unavailable", function(w) w.api.game_ini = nil end },
    { "dead actor", "local_actor_unavailable", function(w) w.dead = true end },
    { "missing actor", "local_actor_unavailable", function(w) w.api.db.actor = nil end },
    { "actor unloading", "local_actor_unavailable", function(w) w.events.actor_on_net_destroy(); w.lookup = "warming" end },
    { "missing ChangeLevel", "change_level_unavailable", function(w) w.api.ChangeLevel = nil end },
    { "missing local mover", "local_actor_unavailable", function(w)
        w.map, w.api.db.actor.set_actor_position = sites[2][1], nil
    end },
}) do
    test("recall rechecks eligibility at the cue: " .. case[1], function()
        local w = recall_fixture(102, { [BREAK_KEY] = 50 }, "psy-storm")
        eq(w.api.can_recall_home(), true, "eligible at click")
        case[3](w)
        expect_blocked_recall(w, "st_compass_news_" .. case[2])
        eq(snapshot(w).compass_data.home_station_key, "102", "ineligibility does not forget home")
    end)
end

test("a malformed saved landing or unknown target map blocks recall without pruning home", function()
    local w = recall_fixture(102, { [BREAK_KEY] = 50 }, "emission")
    local good = snapshot(w)
    for _, change in ipairs({ { "level", "not_a_map" }, { "pos", {} }, { "pos", 123 }, { "pos", { 0, 0/0, 1 } },
        { "lvid", 4294967295 }, { "gvid", 65535 }, { "gvid", "bad" } }) do
        local data = copy(good)
        data.compass_data.stations["102"][change[1]] = change[2]
        w.events.load_state(data)
        w.events.actor_on_first_update()
        expect_blocked_recall(w, "st_compass_news_destination_unavailable")
        eq(w.api.is_home_station(102), true, "bad endpoint is not evidence of stale identity")
    end
end)

test("recall reports engine travel failures at the cue and disarms failed arrival", function()
    local w = recall_fixture(SOURCE)
    w.api.db.actor.set_actor_position = function() error("move failed") end
    eq(w.api.recall_home(), false, "failed local move")
    eq(w.news[#w.news], "st_compass_news_local_failed", "local error notice")
    w.now = w.now + 2
    assert(w.api.set_home_station(102))
    w.api.ChangeLevel = function() error("transfer failed") end
    eq(w.api.recall_home(), false, "failed remote move")
    eq(w.news[#w.news], "st_compass_news_teleport_failed", "remote error notice")
    eq(snapshot(w).compass_data.pending_arrival_effect, nil, "failed transfer is not an arrival")
    eq(#w.timers, 0, "no deferred retry")
end)

-- The station landings in sites are deliberately rounded; a misroute on the
-- very same map must use the pool's coordinates, not the registered station's.
local failure_landings = { -- keyed by game vertex, not by index in the pool
    [371]  = { map = "l01_escape", lv = 12462, pos = { -249.9144, -24.8004, -134.4030 } },
    [1396] = { map = "k01_darkscape", lv = 803359, pos = { 367.8673, 22.0445, 282.6068 } },
    [1093] = { map = "k01_darkscape", lv = 654818, pos = { 238.2950, -3.7696, 561.0049 } },
    [3725] = { map = "l04u_labx18", lv = 1858, pos = { -7.7027, 18.0479, 1.0191 } },
}

local function set_chance_roll(w, fraction)
    local next_draw = w.draws + 1
    w.random = function(...)
        if w.draws == next_draw then
            eq(select("#", ...), 0, "percentage roll uses math.random()")
            return fraction
        end
        return math.random(...) -- only the chance draw is scripted, not the choice of landing
    end
end

for _, case in ipairs({
    { name = "just below the legacy 2% default", roll = 0.0199, breaks = 1 },
    { name = "at the legacy 2% default", roll = 0.02, breaks = 0 },
    { name = "below an explicit saved 37%", saved = 37, roll = 0.36, breaks = 1 },
}) do
    test("without MCM: cue roll " .. case.name, function()
        local w = recall_fixture(SOURCE)
        local saved = snapshot(w)
        saved.compass_data.config.guiding_break_chance = case.saved
        w.api.ui_mcm = nil
        w.events.load_state(saved)
        w.events.actor_on_first_update()
        w.events.on_option_change()
        if case.saved then
            eq(snapshot(w).compass_data.config.guiding_break_chance, case.saved, "rate preserved without MCM")
        end

        w.api.ChangeLevel = nil -- only the local Cordon failure landing is reachable
        eq(w.api.can_recall_home(), true, "eligible at click")
        eq(w.draws, 0, "no RNG at click")
        expect_no_trip(w)
        eq(#w.news, 0, "silent preflight")
        set_chance_roll(w, case.roll)
        local breaks = 0
        eq(w.api.recall_home(function()
            breaks = breaks + 1
            expect_no_trip(w)
            return true
        end), true, "travel at cue")
        eq(breaks, case.breaks, "device break calls")
        if case.breaks == 0 then eq(w.draws, 1, "success uses only the chance draw") end
        local broken = case.breaks == 1
        expect_recall_move(w, "local", broken and failure_landings[371].pos or sites[1][3], broken and BROKEN_NEWS)
        eq(snapshot(w).compass_data.pending_arrival_effect, nil, "local travel has no pending arrival")
        eq(w.api.is_home_station(SOURCE), true, "recall preserves home")
        eq(w.api.can_recall_home(), false, "travel spent the cooldown")
    end)
end

local function expect_interrupted(w)
    eq(table.concat(w.news, ","), "st_compass_news_recall_interrupted", "interruption, not a break or travel notice")
    expect_no_trip(w)
end

for _, mode in ipairs({ "false", "nil", "throw", "truthy", "missing" }) do
    test("a break without literal true interrupts: " .. mode, function()
        local w = recall_fixture(102, { [BREAK_KEY] = 100 })
        w.random = math.random
        local calls = 0
        local function try_break()
            calls = calls + 1
            if mode == "truthy" then return 1 end
            return failure(mode)
        end
        eq(w.api.recall_home(mode ~= "missing" and try_break or nil), false, "rejected break")
        eq(calls, mode == "missing" and 0 or 1, "confirmation calls")
        expect_interrupted(w)
        eq(w.api.is_home_station(102), true, "interruption preserves home")
    end)
end

local function allow_finite_search(w)
    w.random = function(...)
        assert(w.draws < 1000, "unbounded search for a viable landing")
        return math.random(...)
    end
end

-- A reachable home on a known surface map with no failure pool entry of its own.
local function home_in_pripyat(w)
    w.weather.l11_pripyat = "atmosfear"
    local saved = snapshot(w)
    saved.compass_data.stations["102"].level = "l11_pripyat"
    w.events.load_state(saved)
    w.events.actor_on_first_update()
end

for _, case in ipairs({
    { "no local mover, remote pool maps unknown", function(w)
        w.api.db.actor.set_actor_position, w.weather.k01_darkscape = nil, nil
    end },
    { "known pool maps all require unavailable ChangeLevel", function(w)
        w.map, w.api.ChangeLevel = "l11_pripyat", nil
    end },
}) do
    test("no viable failure landing: " .. case[1], function()
        local w = recall_fixture(102, { [BREAK_KEY] = 100 })
        home_in_pripyat(w)
        case[2](w)
        eq(w.api.can_recall_home(), true, "preflight needs only a viable home")
        eq(w.draws, 0, "preflight did not sample the pool")
        expect_no_trip(w)
        allow_finite_search(w)
        local calls = 0
        eq(w.api.recall_home(function() calls = calls + 1; return true end), false, "no break route")
        eq(calls, 0, "no attempt to destroy the device without a route")
        expect_interrupted(w)
        eq(w.api.is_home_station(102), true, "no viable landing does not forget home")
    end)
end

test("a live chance change at the cue commits the break before ChangeLevel can save", function()
    local w = recall_fixture(102, { [BREAK_KEY] = 0, ["compass_station/failure_chance"] = 0 })
    w.api.db.actor.set_actor_position = nil -- only the two Darkscape pool landings are viable
    eq(w.api.can_recall_home(), true, "click with break chance disabled")
    w.options[BREAK_KEY] = 37
    w.events.on_option_change()
    set_chance_roll(w, 0.369)

    local breaks, breaks_at_save, saved = 0, nil, nil
    local change_level = w.api.ChangeLevel
    w.api.ChangeLevel = function(...)
        breaks_at_save, saved = breaks, snapshot(w)
        return change_level(...)
    end
    eq(w.api.recall_home(function()
        breaks = breaks + 1
        expect_no_trip(w) -- includes the arrival latch and cooldown, not just the mover
        return true
    end), true, "rerouted at cue")
    eq(breaks_at_save, 1, "break already confirmed inside ChangeLevel")
    eq(breaks, 1, "one break for the trip")
    local move = assert(w.moves[1], "missing remote move")
    local landing = assert(failure_landings[move.gv], "not a pool game vertex")
    eq(landing.map, sites[2][1], "failure can land on the intended home's level")
    eq(move.lv, landing.lv, "pool level vertex")
    expect_recall_move(w, "remote", landing.pos, BROKEN_NEWS)
    eq(saved.compass_data.home_station_key, "102", "same saved home")
    eq(saved.compass_data.config.guiding_break_chance, 37, "live rate saved")
    assert(saved.compass_data.pending_arrival_effect, "arrival not armed at ChangeLevel")

    local draws = w.draws
    w.map, w.random = landing.map, nil
    w.events.load_state(saved)
    w.events.actor_on_first_update()
    w.events.actor_on_first_update()
    eq(breaks, 1, "arrival does not break again")
    eq(w.draws, draws, "arrival does not reroll")
    eq(#w.moves, 1, "arrival does not replay travel")
    eq(table.concat(w.effects, ","), "teleport.ppe,fade_in.ppe", "one-shot arrival after a break")
end)

local function expect_uniform_landings(w, trip)
    w.weather.l04u_labx18 = "indoor" -- underground is forbidden as an origin, not as a misroute
    -- Reproducible draws, no assumption about pool order or the picker's RNG signature.
    math.randomseed(1729)
    w.random = w.random or math.random
    local counts, samples = {}, 900
    for i = 1, samples do
        trip(i)
        local move = assert(w.moves[i], "missing misroute")
        local gv = move.gv or 371 -- a local move supplies only a position; Cordon has just one landing
        local landing = assert(failure_landings[gv], "outside the known failure landings")
        eq(move.kind, landing.map == w.map and "local" or "remote", "mover for drawn landing, not intended home")
        if move.kind == "remote" then eq(move.lv, landing.lv, "pool level vertex") end
        expect_position(move, landing.pos)
        counts[gv] = (counts[gv] or 0) + 1
        if move.kind == "remote" then
            w.map = landing.map
            w.events.actor_on_first_update()
            w.map = sites[1][1] -- start each independent trial back in Cordon
        end
        w.now = w.now + 2
    end
    for gv, landing in pairs(failure_landings) do
        -- Cordon, two Darkscape landings and X18: roughly 1/4 each, not 1/3 per map.
        local n = counts[gv] or 0
        assert(n > samples * 0.20 and n < samples * 0.30, ("%s gv %d: %d/%d picks"):format(landing.map, gv, n, samples))
    end
end

test("failure selection weights viable endpoints, including underground, not maps", function()
    local w = recall_fixture(102, { [BREAK_KEY] = 100 })
    local function confirm() return true end
    expect_uniform_landings(w, function() eq(w.api.recall_home(confirm), true, "viable break route") end)
end)

test("ordinary station travel keeps its own risk, delay and shared cooldown", function()
    local w = recall_fixture(102, { [BREAK_KEY] = 100, ["compass_station/failure_chance"] = 0 }, nil, { [SOURCE] = TRIP_COST })
    w.api.teleport_to_station(SOURCE, 102)
    eq(#w.moves, 0, "ordinary move deferred")
    eq(#w.timers, 1, "one ordinary travel event")
    eq(w.timers[1].delay, 0.35, "existing station delay")
    eq(w.api.can_recall_home(), false, "station travel is on cooldown")
    eq(w.timers[1].action(), true, "remove one-shot station timer")
    eq(#w.moves, 1, "ordinary move at timer")
    eq(w.moves[1].gv, sites[2][5], "ordinary station destination")
end)

test("ordinary station failure is still a delayed misalignment, not a guiding break", function()
    local w = recall_fixture(102, nil, nil, { [SOURCE] = TRIP_COST }) -- station risk 100%, guiding risk 0%
    w.random = math.random
    w.api.teleport_to_station(SOURCE, 102)
    eq(#w.moves, 0, "station failure is not dispatched at cue")
    eq(#w.timers, 1, "one delayed misroute")
    eq(w.timers[1].action(), true, "one-shot station event")
    eq(#w.moves, 1, "station move at timer")
    eq(table.concat(w.sounds), [[compass\teleport_fail]], "station failure sound")
    eq(has_news(w, "st_compass_news_signal_misalignment"), true, "station failure notice")
    eq(has_news(w, "st_compass_news_recall_broken"), false, "no device break notice")
end)

local function queue_station_trip(w, source, dest)
    local moves, timers = #w.moves, #w.timers
    w.api.teleport_to_station(source, dest)
    eq(#w.moves, moves, "confirmation defers station travel")
    eq(#w.timers, timers + 1, "one station timer")
    local timer = w.timers[timers + 1]
    eq(timer.delay, 0.35, "ordinary station delay")
    return timer.action
end

local function confirm_station_trip(w, dest)
    local moves = #w.moves
    local depart = queue_station_trip(w, SOURCE, dest)
    eq(depart(), true, "one-shot timer")
    eq(#w.moves, moves + 1, "one move at timer")
end

local function station_trip_fixture(source_units, target_units, setup_fuel)
    return recall_fixture(nil, {
        [BREAK_KEY] = 0, ["compass_station/failure_chance"] = 0, ["compass_station/calibration_hours"] = 0,
    }, false, { [SOURCE] = source_units, [102] = target_units }, setup_fuel)
end

local function real_fuel_fixture(has_battery_section, source_units)
    local function setup_fuel(env)
        if has_battery_section ~= nil then
            env.ini_sys = { section_exist = function(_, section)
                return section == "ammo_gauss" or (section == BATTERY and has_battery_section)
            end }
        end
        local fuel = setmetatable({}, { __index = env })
        setfenv(assert(loadfile("gamedata/scripts/compass_station_fuel.script")), fuel)()
        env.compass_station_fuel = fuel
    end
    local w = station_trip_fixture(source_units or 0, 0, setup_fuel)
    w.carried, w.scans = {}, 0
    function w.api.db.actor:iterate_inventory(visit)
        w.scans = w.scans + 1
        for _, id in ipairs(w.carried) do
            if w.client[id] then visit(self, w.client[id]) end
        end
    end
    return w
end

local function carry_fuel(w, section, amount)
    local actor, id = w.api.db.actor, 200 + #w.carried
    local item = client(id, section)
    function item:parent() return actor end
    if section == BATTERY then
        function item:condition() return amount end
        function item:set_condition(n) amount = n end
    else
        function item:ammo_get_count() return amount end
        function item:ammo_set_count(n) amount = n end
    end
    w.carried[#w.carried + 1], w.client[id], w.server[id] = id, item, server(id, section)
    return item
end

local function expect_four_departures(w)
    local scans = w.scans
    local receiver = snapshot(w).compass_data.stations[tostring(EXTRA)]
    expect_power(w, SOURCE, CAPACITY)
    expect_power(w, EXTRA, 0)
    for remaining = CAPACITY - TRIP_COST, 0, -TRIP_COST do
        confirm_station_trip(w, EXTRA)
        expect_position(w.moves[#w.moves], receiver.pos)
        expect_power(w, SOURCE, remaining)
        expect_power(w, EXTRA, 0)
        w.now = w.now + 2
    end
    eq(w.api.teleport_to_station(SOURCE, EXTRA), false, "fifth departure denied after cooldown")
    eq(#w.timers, 4, "no fifth timer")
    eq(#w.moves, 4, "no fifth move")
    expect_power(w, EXTRA, 0)
    eq(w.scans, scans, "no departure accessed inventory")
end

test("one loose eight-round Gauss box powers four departures, not five", function()
    local w = real_fuel_fixture(false)
    hf_place(w, EXTRA, true) -- local receiver; all four departures use the same source
    local box = carry_fuel(w, "ammo_gauss", 8)
    local reentrant
    w.on_release = function() reentrant = w.api.recharge_station(SOURCE) end
    eq(w.api.recharge_station(SOURCE), true, "fill from the loose box")
    eq(reentrant, false, "reject refuel during empty-box release")
    eq(box:ammo_get_count(), 0, "box exhausted")
    expect_four_departures(w)
    eq(w.scans, 1, "only the explicit top-up accessed inventory")
    eq(#w.releases, 1, "only one item released")
    eq(w.releases[1].id, box:id(), "released the empty box")
end)

test("one full military battery powers four departures to an empty receiver, not five", function()
    local w = real_fuel_fixture(true)
    hf_place(w, EXTRA, true)
    local battery = carry_fuel(w, BATTERY, 1)
    eq(w.api.recharge_station(SOURCE), true, "fill from the military battery")
    eq(battery:condition(), 0, "full battery exhausted")
    expect_four_departures(w)
end)

test("a partial military battery transfers its charge; topping off leaves the surplus on the next battery", function()
    local w = real_fuel_fixture(true)
    local first = carry_fuel(w, BATTERY, 0.3125)
    eq(w.api.recharge_station(SOURCE), true, "partial battery accepted")
    expect_power(w, SOURCE, 3125)
    eq(first:condition(), 0, "partial battery exhausted")
    local next_battery = carry_fuel(w, BATTERY, 0.75)
    eq(w.api.recharge_station(SOURCE), true, "take only the 6875 units that fit")
    expect_power(w, SOURCE, CAPACITY)
    eq(w.api.recharge_station(SOURCE), false, "full station refuses another top-up")
    eq(w.client[next_battery:id()], next_battery, "partly used battery still in inventory")
    eq(next_battery:condition(), 0.0625, "625 units left on the battery")
    expect_power(w, 102, 0)
end)

test("one unit of free space accepts military charge but cannot spend a Gauss round", function()
    local w = real_fuel_fixture(false, CAPACITY - 1)
    local box = carry_fuel(w, "ammo_gauss", 8)
    eq(w.api.recharge_station(SOURCE), false, "no room for a whole round")
    expect_power(w, SOURCE, CAPACITY - 1)
    eq(box:ammo_get_count(), 8, "no partial round spent")

    w = real_fuel_fixture(true, CAPACITY - 1)
    local battery = carry_fuel(w, BATTERY, 1)
    eq(w.api.recharge_station(SOURCE), true, "room for one battery unit")
    expect_power(w, SOURCE, CAPACITY)
    eq(math.floor(battery:condition() * CAPACITY + 0.5), CAPACITY - 1, "only one unit spent")
end)

for _, case in ipairs({
    { installed = true, kind = "military", min_refill = 1, news = "st_compass_news_no_military" },
    { installed = false, kind = "gauss", min_refill = GAUSS_ROUND, news = "st_compass_news_no_gauss" },
    { news = "st_compass_news_fuel_unavailable" }, -- no system INI
}) do
    test("no eligible fuel: " .. (case.kind or "config unavailable"), function()
        local w = real_fuel_fixture(case.installed, 3123)
        local box
        if case.kind ~= "gauss" then box = carry_fuel(w, "ammo_gauss", 8) end
        local fuel = w.api.compass_station_fuel
        eq(fuel.CAPACITY, CAPACITY, "fuel helper capacity")
        eq(fuel.GAUSS_ROUND, GAUSS_ROUND, "units per Gauss round")
        eq(fuel.fuel_kind(), case.kind, "configured fuel kind")
        local power = expect_power(w, SOURCE, 3123)
        eq(power.fuel, case.kind, "fuel selected by installed sections, not inventory")
        eq(power.min_refill, case.min_refill, "smallest refill in this mode")
        eq(w.api.recharge_station(SOURCE), false, "top-up refused")
        eq(w.news[#w.news], case.news, "mode-specific no-fuel notice")
        eq(saved_charge(w, SOURCE), 3123, "rejected refill did not change charge")
        if box then
            eq(w.client[box:id()], box, "no fallback to the carried Gauss box")
            eq(box:ammo_get_count(), 8, "Gauss rounds untouched")
        end
    end)
end

test("ChangeLevel can save the source debit; replaying the delayed departure does not spend or move twice", function()
    local w = station_trip_fixture(7501, 0)
    eq(w.api.set_home_station(102), true, "empty receiver can be Home")
    local saved, change_level = nil, w.api.ChangeLevel
    w.api.ChangeLevel = function(...)
        saved = snapshot(w)
        return change_level(...)
    end
    local depart = queue_station_trip(w, SOURCE, 102)
    w.api.station_first_update(SOURCE) -- a binder refresh is not a new deployment
    w.api.teleport_to_station(SOURCE, 102) -- still enough charge, but on cooldown
    eq(#w.timers, 1, "cooldown blocked a second confirmation")
    eq(saved_charge(w, SOURCE), 7501, "queuing and a cooldown rejection are free")
    eq(depart(), true, "one-shot departure")
    eq(#w.moves, 1, "one departure to empty Home")
    expect_position(w.moves[1], sites[2][3])
    eq(saved.compass_data.stations[tostring(SOURCE)].charge_units, 5001, "source already debited inside ChangeLevel")
    eq(saved.compass_data.stations["102"].charge_units, 0, "empty receiver is free")
    w.now = w.now + 2 -- cooldown expired and still enough charge for another real trip
    depart()
    eq(#w.moves, 1, "duplicate callback did not move again")
    eq(saved_charge(w, SOURCE), 5001, "exactly one debit")
end)

test("a local departure spends the last trip's charge of the selected source, not the charged receiver", function()
    local w = station_trip_fixture(6250, 8750)
    hf_place(w, EXTRA, true)
    w.fuel = TRIP_COST
    eq(w.api.recharge_station(EXTRA), true, "charge the second local station")
    local depart = queue_station_trip(w, EXTRA, SOURCE)
    depart()
    eq(#w.moves, 1, "one local move")
    eq(w.moves[1].kind, "local", "local mover")
    expect_position(w.moves[1], sites[1][3])
    eq(saved_charge(w, EXTRA), 0, "selected source depleted")
    eq(saved_charge(w, SOURCE), 6250, "local receiver untouched")
    eq(saved_charge(w, 102), 8750, "uninvolved station untouched")
end)

for _, case in ipairs({
    { "misalignment", false, 100, "st_compass_news_signal_misalignment" },
    { "storm reroute", "emission", 0, STORM_NEWS },
}) do
    test("a successful station " .. case[1] .. " costs only the source 2500 units", function()
        local w = recall_fixture(102, { ["compass_station/failure_chance"] = case[3] }, case[2], { [SOURCE] = 6250, [102] = 8750 })
        w.random = math.random
        confirm_station_trip(w, 102)
        eq(has_news(w, case[4]), true, "travel actually rerouted")
        eq(saved_charge(w, SOURCE), 3750, "rerouted departure cost")
        eq(saved_charge(w, 102), 8750, "intended receiver did not pay")
    end)
end

test("guiding recall to an empty or charged Home does not use station charge", function()
    for _, charge in ipairs({ 0, 8750 }) do
        local w = station_trip_fixture(6250, charge)
        eq(w.api.set_home_station(102), true, "assign Home regardless of charge")
        eq(w.api.can_recall_home(), true, "handheld preflight")
        eq(w.api.recall_home(), true, "handheld can land at Home")
        expect_recall_move(w, "remote", sites[2][3])
        eq(saved_charge(w, SOURCE), 6250, "local station did not pay for recall")
        eq(saved_charge(w, 102), charge, "Home did not pay for recall")
        eq(#w.takes, 0, "recall did not draw from inventory")
    end
end)

for _, case in ipairs({ { 0, 102 }, { GAUSS_ROUND, 102 }, { TRIP_COST - 1, 102 }, { 7500, EXTRA } }) do
    local charge, dest = unpack(case)
    test(("station travel denied without spending: %d source units, target %d"):format(charge, dest), function()
        local w = station_trip_fixture(charge, 8750)
        w.fuel = CAPACITY -- neither the actor nor the charged receiver can cover a shortfall
        w.api.teleport_to_station(SOURCE, dest)
        expect_no_trip(w)
        eq(saved_charge(w, SOURCE), charge, "denied source balance")
        eq(saved_charge(w, 102), 8750, "other station balance")
        eq(#w.takes, 0, "denied travel did not draw from inventory")
    end)
end

test("closing a station selector without confirming does not spend charge", function()
    local w = station_trip_fixture(5000, 0)
    local opens = 0
    w.api.compass_station_ui = { start_dialog = function(source)
        opens = opens + 1
        eq(w.api.get_destination_options(source)[1].id, 102, "empty destination is offered")
        -- Dismiss without choosing the row.
    end }
    w.api.activate_station(SOURCE)
    eq(opens, 1, "opened the selector")
    expect_no_trip(w)
    eq(saved_charge(w, SOURCE), 5000, "interaction without travel preserves charge")
end)

for _, case in ipairs({
    { "source is offline", function(w) w.client[SOURCE] = nil end },
    { "source client is another prop", function(w) w.client[SOURCE] = client(SOURCE, "placeable_workbench") end },
    { "actor is on a different map", function(w) w.map = sites[2][1] end },
    { "actor is dead", function(w) w.dead = true end },
    { "actor is missing", function(w) w.api.db.actor = nil end },
    { "actor is unloading", function(w) w.events.actor_on_net_destroy() end },
}) do
    test("no top-up when " .. case[1], function()
        local w = station_trip_fixture(5000, 6250)
        w.fuel = CAPACITY
        case[2](w)
        eq(w.api.recharge_station(SOURCE), false, "reject top-up")
        eq(#w.takes, 0, "no inventory call without a live local source and actor")
        eq(saved_charge(w, SOURCE), 5000, "no change to station balance")
    end)
    test("no departure when " .. case[1], function()
        local w = station_trip_fixture(5000, 6250)
        case[2](w)
        w.api.teleport_to_station(SOURCE, 102)
        eq(#w.timers, 0, "no scheduled departure")
        eq(#w.moves, 0, "no immediate departure")
        eq(saved_charge(w, SOURCE), 5000, "no charge spent")
    end)
end

for _, kind in ipairs({ "local", "cross-level" }) do
    for _, fault in ipairs({ "false", "throw" }) do
        test(kind .. " engine failure (" .. fault .. ") leaves the source charged", function()
            local w, dest, calls = station_trip_fixture(7501, 3750), 102, 0
            local recharged
            w.fuel = CAPACITY
            local function fail_move()
                calls = calls + 1
                recharged = w.api.recharge_station(SOURCE) -- cannot fill space from a provisional debit
                return failure(fault)
            end
            if kind == "local" then
                hf_place(w, EXTRA, true)
                dest, w.api.db.actor.set_actor_position = EXTRA, fail_move
            else
                w.api.ChangeLevel = fail_move
            end
            local depart = queue_station_trip(w, SOURCE, dest)
            depart()
            eq(calls, 1, "attempted the engine move")
            eq(recharged, false, "refill during movement was rejected")
            eq(w.fuel, CAPACITY, "unused fuel still in inventory")
            eq(saved_charge(w, SOURCE), 7501, "failed engine call was free")
            eq(snapshot(w).compass_data.pending_arrival_effect, nil, "no arrival after failed travel")
        end)
    end
end

local function expect_cancelled_departure(w, change)
    local depart = queue_station_trip(w, SOURCE, 102)
    change(w)
    depart() -- engine delivers a stale timer despite the change
    eq(#w.moves, 0, "stale action did not move the actor")
    eq(snapshot(w).compass_data.pending_arrival_effect, nil, "stale action did not arm arrival")
end

for _, case in ipairs({
    { "the source goes offline", function(w) w.client[SOURCE] = nil end },
    { "the actor changes level", function(w) w.map = sites[2][1] end },
    { "the actor dies", function(w) w.dead = true end },
    { "a save loads on the same map", function(w)
        w.events.load_state(snapshot(w))
        w.events.actor_on_first_update()
    end },
    { "the world unloads and becomes ready again", function(w)
        w.events.actor_on_net_destroy()
        w.events.actor_on_first_update()
    end },
}) do
    test("queued station trip is cancelled if " .. case[1], function()
        local w = station_trip_fixture(7500, 5000)
        expect_cancelled_departure(w, case[2])
        eq(saved_charge(w, SOURCE), 7500, "cancelled trip cost nothing")
        eq(saved_charge(w, 102), 5000, "destination unchanged")
    end)
end

test("a fresh prop at the queued source ID starts empty and cannot fund the old prop's trip", function()
    local w = station_trip_fixture(7500, 5000)
    expect_cancelled_departure(w, function()
        add_extra_prop(w, true, SOURCE)
        w.events.hf_on_furniture_spawn(SOURCE)
        w.events.hf_on_furniture_place(SOURCE)
        expect_power(w, SOURCE, 0)
        w.fuel = 6250 -- enough to depart; insufficient power must not be what cancels the old callback
        eq(w.api.recharge_station(SOURCE), true, "charge replacement")
    end)
    eq(saved_charge(w, SOURCE), 6250, "old action did not debit new prop")
    eq(saved_charge(w, 102), 5000, "old action did not debit receiver")
end)

-- The normal odds roll consumes random(); the pool picker may still draw indices.
local function landing_rng(...)
    assert(select("#", ...) > 0, "storm consumed a percentage roll")
    return math.random(...)
end

local function expect_settings(w, original)
    local config = snapshot(w).compass_data.config
    for key, value in pairs(original) do
        eq(w.options[key], value, "unchanged MCM " .. key)
        eq(config[key:match("[^/]+$")], value, "unchanged saved " .. key)
    end
end

local storm_options = {
    [BREAK_KEY] = 100, ["compass_station/failure_chance"] = 13,
    ["compass_station/calibration_hours"] = 168, ["compass_station/uncalibrated_both_failure_chance"] = 37,
}

test("an emission starting after selector build overrides station odds at confirmation", function()
    local w = recall_fixture(102, copy(storm_options), false, { [SOURCE] = TRIP_COST })
    local row = assert(w.api.get_destination_options(SOURCE)[1])
    eq(row.failure_chance, 37, "both stations still calibrating")
    eq(row.success_chance, 63, "clear selector odds")
    eq(w.draws, 0, "selector did not roll")
    w.event, w.random = "emission", landing_rng
    expect_uniform_landings(w, function(i)
        confirm_station_trip(w, row.id)
        eq(w.sounds[i], [[compass\teleport_fail]], "storm station sound")
        eq(w.news[i], STORM_NEWS, "storm station notice")
        if i == 1 then expect_settings(w, storm_options) end -- before arrival can resync options
        -- Each trial (including the post-storm trip) needs a charged source without a refill notice in the trace.
        w.api.COMPASS_STATE.stations[tostring(SOURCE)].charge_units = TRIP_COST
    end)
    eq(has_news(w, "st_compass_news_signal_misalignment"), false, "not an ordinary station failure")
    w.event = false
    set_chance_roll(w, 0.99)
    confirm_station_trip(w, row.id)
    expect_position(w.moves[#w.moves], sites[2][3])
    eq(w.sounds[#w.sounds], [[compass\teleport_success]], "ordinary travel resumes after the emission")
end)

for _, case in ipairs({
    { "local", 37, 371, "emission" }, { "remote", 100, 3725, "psy-storm" },
}) do
    local kind, chance, gv, event = unpack(case)
    test(event .. " starting after click reroutes the handheld at cue: " .. kind, function()
        local settings = copy(storm_options)
        settings[BREAK_KEY] = chance
        local w = recall_fixture(102, copy(settings), false)
        home_in_pripyat(w)
        w.weather.k01_darkscape = nil -- the intended home is reachable, but is not a pool landing
        if kind == "remote" then
            w.api.db.actor.set_actor_position, w.weather.l04u_labx18 = nil, "indoor" -- only X18 is viable
        end
        local checks = w.surge_checks
        eq(w.api.can_recall_home(), true, "clear preflight")
        eq(w.surge_checks, checks, "preflight did not consult storm state")
        expect_no_trip(w)
        w.event, w.random = event, landing_rng
        local calls = 0
        eq(w.api.recall_home(function() calls = calls + 1; return false end), true, "storm trip at cue")
        eq(calls, 0, "no attempt to break the device")
        expect_recall_move(w, kind, failure_landings[gv].pos, STORM_NEWS)
        if kind == "remote" then
            eq(w.moves[1].gv, gv, "X18 game vertex")
            eq(w.moves[1].lv, failure_landings[gv].lv, "X18 level vertex")
        end
        eq(w.api.is_home_station(102), true, "reroute preserves home")
        expect_settings(w, settings)
    end)
end

test("neither device falls back to its reachable destination when a storm has no landing", function()
    local w = recall_fixture(102, { [BREAK_KEY] = 0, ["compass_station/failure_chance"] = 0 }, "emission", { [SOURCE] = TRIP_COST })
    home_in_pripyat(w)
    w.api.db.actor.set_actor_position, w.weather.k01_darkscape = nil, nil
    allow_finite_search(w)
    eq(w.api.can_recall_home(), true, "Pripyat home itself is reachable")
    w.api.teleport_to_station(SOURCE, 102)
    local no_landing = "st_compass_news_storm_no_landing"
    eq(table.concat(w.news), no_landing, "station abort reason")
    expect_no_trip(w)
    local calls = 0
    eq(w.api.recall_home(function() calls = calls + 1; return true end), false, "handheld abort")
    eq(calls, 0, "no device break on abort")
    eq(#w.news, 2, "one notice per aborted activation")
    eq(w.news[2], no_landing, "handheld abort reason")
    expect_no_trip(w)
    eq(saved_charge(w, SOURCE), TRIP_COST, "no station departure to pay for")
end)

for _, case in ipairs({
    { "storm ends before use", "psy-storm", false },
    { "aggregate missing", "missing", "missing" },
    { "aggregate throws", "throw", "throw" },
}) do
    test("ordinary station and handheld odds: " .. case[1], function()
        local w = recall_fixture(102, copy(storm_options), case[2], { [SOURCE] = TRIP_COST })
        local row = assert(w.api.get_destination_options(SOURCE)[1])
        local risk = case[2] == "psy-storm" and 100 or 37
        eq(row.failure_chance, risk, "current selector failure percent")
        eq(row.success_chance, 100 - risk, "current selector success percent")
        expect_settings(w, storm_options)
        w.event = case[3] -- no selector refresh before confirming this row
        set_chance_roll(w, 0.99)
        confirm_station_trip(w, row.id)
        expect_position(w.moves[1], sites[2][3])
        eq(w.sounds[1], [[compass\teleport_success]], "ordinary station activation")
        eq(has_news(w, STORM_NEWS), false, "no storm at confirmation")
        eq(w.api.get_destination_options(SOURCE)[1].success_chance, 63, "ordinary calibration odds restored")

        w.map, w.now, w.event = sites[2][1], w.now + 2, case[2]
        w.events.actor_on_first_update()
        eq(w.api.can_recall_home(), true, "queue handheld")
        w.event = case[3] -- no second click before the cue
        local calls = 0
        eq(w.api.recall_home(function() calls = calls + 1; return false end), false, "ordinary 100% break veto")
        eq(calls, 1, "normal break callback at cue")
        eq(w.news[#w.news], "st_compass_news_recall_interrupted", "ordinary handheld notice")
        eq(#w.moves, 1, "no storm fallback after the veto")
    end)
end

for _, mode in ipairs({ "warming", "unavailable" }) do
    test("bind before first actor update preserves remote stations (" .. mode .. ")", function()
        local w = fixture(mode)
        w.api.station_bound(SOURCE)
        expect_saved(w, SIX)
        w.lookup = nil
        w.events.actor_on_first_update()
        eq(#w.api.get_destination_options(SOURCE), 5, "usable destinations once ready")
    end)
end

for _, mode in ipairs({ "throw", "unavailable" }) do
    test("selector preserves stations when ALife cannot be queried (" .. mode .. ")", function()
        local w = fixture()
        eq(w.api.set_home_station(102), true, "select remote home")
        w.lookup = mode
        if mode == "unavailable" then w.api.alife_object = nil end -- neither lookup is callable
        w.api.get_destination_options(SOURCE)
        eq(w.api.is_home_station(102), true, "unavailable lookup preserves home")
        expect_saved(w, SIX)
    end)
end

test("selector preserves server objects whose sections cannot be read", function()
    local w = fixture()
    w.server[102].section_name = function() error("section unavailable") end
    w.server[103].section_name = function() return nil end
    w.api.get_destination_options(SOURCE)
    expect_saved(w, SIX)
end)

test("transition preserves remote stations; ready selector prunes only missing or reused IDs", function()
    local w = fixture()
    eq(w.api.set_home_station(102), true, "select home before transition")
    w.api.station_destroyed(102) -- binder net_destroy, not an HF release
    w.events.actor_on_net_destroy()
    w.lookup = "warming"
    w.api.get_destination_options(SOURCE)
    eq(w.api.is_home_station(102), true, "net_destroy preserves home")
    expect_saved(w, SIX)

    w.lookup = nil
    w.server[102] = nil
    w.server[103] = server(103, "placeable_workbench")
    w.events.actor_on_first_update()
    w.api.get_destination_options(SOURCE)
    expect_saved(w, "101,104,105,106")
    eq(snapshot(w).compass_data.home_station_key, nil, "pruning forgets missing home")
    eq(w.api.is_home_station(102), false, "confirmed missing home")
    assert(w.server[103], "pruning released someone else's prop")
end)

for _, case in ipairs({
    { "nil",   "station_bound",        true  },
    { "false", "station_first_update", false },
    { "throw", "activate_station",     false },
}) do
    local fault, retry, already_online = unpack(case)
    test("failed refund (" .. fault .. ") keeps prop and HF data; retry via " .. retry, function()
        local w = limited_fixture(6)
        w.create_result = fault
        place_and_bind(w, already_online)
        assert(w.creates > 0, "no refund attempted for the seventh placement")
        eq(w.api.station_picked_up(EXTRA), false, "veto HF pickup while refund is pending")
        eq(#w.items, 0, "items created on failed refund")
        eq(#w.releases, 0, "release attempts without a refund")
        assert(w.server[EXTRA], "failed refund lost the prop")
        eq(w.hf[EXTRA] and w.hf[EXTRA].condition, 0.875, "HF condition after failed refund")

        w.now = w.now + 1
        w.create_result = "ok"
        w.api[retry](EXTRA)
        expect_rejected(w)
    end)
end

for _, fault in ipairs({ "false", "nil", "throw" }) do
    test("failed release (" .. fault .. ") retries across save/load without a second refund", function()
        local w = limited_fixture(6)
        w.release_result = fault -- applies to both release APIs, including fallback calls
        place_and_bind(w, true)
        assert(#w.releases > 0, "no release attempted for the seventh placement")
        eq(#w.items, 1, "refunds at failed release")
        eq(w.api.station_picked_up(EXTRA), false, "veto HF pickup of the already refunded prop")
        w.api.station_first_update(EXTRA)
        eq(w.creates, 1, "refund calls on repeated update")
        assert(w.server[EXTRA], "prop must still exist for the retry")

        boot(w, snapshot(w), true)
        w.now = w.now + 60
        w.api.station_bound(EXTRA) -- same prop, no new HF placement
        eq(w.creates, 1, "refund calls on rebind after save/load")
        w.now = w.now + 60
        w.release_result = "ok"
        w.api.activate_station(EXTRA)
        expect_rejected(w)
    end)
end

test("queued and late callbacks for a released ID do not refund again", function()
    local w = limited_fixture(6)
    place_and_bind(w, false)
    expect_rejected(w)
    eq(w.api.station_picked_up(EXTRA), false, "veto queued pickup after release")
    w.api.station_first_update(EXTRA)
    w.now = w.now + 60
    w.api.station_bound(EXTRA)
    eq(w.api.station_picked_up(EXTRA), false, "veto late duplicate pickup")
    w.api.activate_station(EXTRA)
    eq(w.creates, 1, "refund calls after successful release")
end)

test("binding a seventh prop without an HF placement does not mint a kit", function()
    local w = limited_fixture(6)
    add_extra_prop(w, true)
    w.api.station_bound(EXTRA)
    w.api.station_first_update(EXTRA)
    eq(w.creates, 0, "refund calls for a bind alone")
    eq(#w.releases, 0, "release attempts for a bind alone")
    expect_saved(w, SIX)
end)

test("duplicate HF place shares a refund; fresh HF spawn at the recycled ID gets a new one", function()
    local w = limited_fixture(6)
    w.release_result = "false"
    place_and_bind(w, true)
    eq(#w.items, 1, "first placement refund")
    w.events.hf_on_furniture_place(EXTRA) -- same, still-live prop
    eq(#w.items, 1, "refunds after duplicate placement callback")
    w.release_result = "ok"
    w.api.station_first_update(EXTRA)
    eq(w.server[EXTRA], nil, "first prop released before ID reuse")

    -- No intervening selector or time advance to forget the old ID.
    add_extra_prop(w, false)
    w.events.hf_on_furniture_spawn(EXTRA)
    eq(#w.items, 1, "spawn before placement is not itself a refund")
    w.events.hf_on_furniture_place(EXTRA)
    bind_extra_if_present(w)
    eq(#w.items, 2, "one refund per distinct placed prop")
    eq(w.items[2]:section_name(), KIT, "recycled prop's refund section")
    eq(w.items[2].parent_id, 0, "recycled prop's refund owner")
    eq(w.server[EXTRA], nil, "recycled over-limit prop released")
    expect_saved(w, SIX)
end)

test("kit Place at six, normal pickup, and reservation by a server-only sixth placement", function()
    local w = limited_fixture(6, 6, { [SOURCE] = 6250 })
    w.api.station_bound(SOURCE)
    eq(#w.api.get_destination_options(SOURCE), 5, "destinations at limit")
    local place = kit_place_action(w)
    place(client(199, KIT))
    eq(w.previews, 0, "HF previews at the limit")
    eq(w.creates, 0, "item creations from blocked Place")
    eq(#w.releases, 0, "releases from blocked Place")

    expect_power(w, SOURCE, 6250)
    assert(w.api.station_picked_up(SOURCE) ~= false, "normal HF pickup was vetoed")
    w.events.hf_on_before_furniture_release(SOURCE)
    expect_saved(w, "102,103,104,105,106")
    w.server[SOURCE], w.client[SOURCE] = nil, nil -- normal pickup is finished by HF
    local kit = client(200, KIT) -- the kit returned by HF
    place(kit)
    eq(w.previews, 1, "HF previews with one slot free")
    eq(w.preview_kit, kit, "kit delegated to HF")

    add_extra_prop(w, false)
    w.events.hf_on_furniture_spawn(EXTRA)
    w.events.hf_on_furniture_place(EXTRA)
    expect_saved(w, "102,103,104,105,106,107")
    place(client(201, KIT))
    eq(w.previews, 1, "HF previews while the sixth prop is still server-only")
    bind_extra_if_present(w)
    expect_saved(w, "102,103,104,105,106,107")
    expect_power(w, EXTRA, 0) -- the redeployed kit did not carry the old prop's charge
    eq(#w.api.get_destination_options(EXTRA), 5, "destinations from replacement station")
    eq(w.creates, 0, "limit refunds during normal pickup/placement")
    eq(#w.releases, 0, "limit releases during normal pickup/placement")
end)

local function expect_mcm_track(key, min, max, default)
    local mcm = setmetatable({}, { __index = _G })
    setfenv(assert(loadfile("gamedata/scripts/compass_station_mcm.script")), mcm)()
    local page = mcm.on_mcm_load()
    local track
    for _, row in ipairs(page.gr) do
        if row.id and page.id .. "/" .. row.id == key then track = row end
    end
    assert(track, "missing MCM option: " .. key)
    for field, value in pairs({ type = "track", val = 2, min = min, max = max, step = 1, def = default }) do
        eq(track[field], value, key .. "." .. field)
    end
end

test("MCM exposes the station limit as a numeric track with ten total slots by default", function()
    expect_mcm_track(LIMIT_KEY, 1, 50, 10)
end)

test("MCM exposes guiding break chance as a 0-100 percent slider defaulting to 2", function()
    expect_mcm_track(BREAK_KEY, 0, 100, 2)
end)

test("legacy save without MCM allows stations seven through ten and refunds the eleventh", function()
    local w = fixture()
    local legacy = snapshot(w)
    legacy.compass_data.config = { failure_chance = 10 } -- predates max_stations
    boot(w, legacy, true)
    local place, kit = kit_place_action(w), client(200, KIT)
    for id = EXTRA, 110 do
        place(kit)
        eq(w.previews, id - EXTRA + 1, "HF previews through station " .. id)
        hf_place(w, id)
    end
    local ten = SIX .. ",107,108,109,110"
    expect_saved(w, ten)
    local destinations = w.api.get_destination_options(SOURCE)
    eq(#destinations, 9, "destinations at ten stations")
    eq(SOURCE .. "," .. station_ids(destinations), ten, "every other station is selectable exactly once")
    place(kit)
    eq(w.previews, 4, "no preview for the eleventh station")
    eq(w.creates, 0, "no kit minted by a preview")

    hf_place(w, 111) -- HF placement can arrive without going through kit Place
    expect_rejected(w, 111, ten)
    w.events.hf_on_furniture_place(111)
    eq(w.creates, 1, "one refund even after a duplicate HF notification")
end)

test("live limit changes gate new placements without disrupting home or travel", function()
    local w, five = limited_fixture(10, 5, { [SOURCE] = TRIP_COST }), "101,102,103,104,105"
    local place, kit = kit_place_action(w), client(200, KIT)
    place(kit)
    eq(w.previews, 1, "preview before lowering")
    assert(w.api.set_home_station(105), "select remote home")
    w.options[LIMIT_KEY], w.options["compass_station/failure_chance"] = 2, 0
    w.events.on_option_change()

    local arrival_gvid
    w.api.vector = function() return { set = function(_, x, y, z) return { x = x, y = y, z = z } end } end
    w.api.ChangeLevel = function(pos, lvid, gvid) arrival_gvid = gvid end
    w.api.compass_station_ui = { start_dialog = function(source)
        eq(source, SOURCE, "existing station opens the selector")
        local options = w.api.get_destination_options(source)
        eq(#options, 4, "lower limit does not truncate existing destinations")
        eq(options[1].id, 105, "remote home remains pinned")
        w.api.teleport_to_station(source, options[1].id)
    end }
    w.api.station_bound(SOURCE)
    w.api.station_first_update(SOURCE)
    w.api.activate_station(SOURCE)
    eq(arrival_gvid, sites[5][5], "travel to remote home's game vertex")
    eq(w.api.is_home_station(105), true, "home after rebind and interaction")
    expect_saved(w, five)
    place(kit)
    eq(w.previews, 1, "no new preview after lowering")
    eq(w.creates, 0, "no refund for existing stations or blocked preview")
    eq(#w.releases, 0, "no release for existing stations or blocked preview")

    hf_place(w, 106) -- finish the preview opened under the old limit
    expect_rejected(w, 106, five)
    w.options[LIMIT_KEY] = "7"
    w.events.on_option_change()
    for id = EXTRA, EXTRA + 1 do
        place(kit)
        eq(w.previews, 2 + id - EXTRA, "preview immediately after raising")
        hf_place(w, id)
    end
    expect_saved(w, five .. ",107,108")
    eq(w.creates, 1, "no refund for the newly permitted placements")
    place(kit)
    eq(w.previews, 3, "raised limit counts all seven stations")
end)

for _, case in ipairs({ { 0, 1 }, { "99", 50 }, { "10.25", 10 }, { "not a number", 10 }, { 0/0, 10 } }) do
    local raw, limit = unpack(case)
    test(("MCM value %s gives %d total slots"):format(tostring(raw), limit), function()
        local w = limited_fixture(6, limit - 1)
        w.options[LIMIT_KEY] = raw
        w.events.on_option_change()
        local place, kit = kit_place_action(w), client(200, KIT)
        place(kit)
        eq(w.previews, 1, "preview one below the effective limit")
        hf_place(w, SOURCE + limit - 1)
        place(kit)
        eq(w.previews, 1, "no preview at the effective limit")
    end)
end

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
