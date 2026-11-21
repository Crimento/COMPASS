-- Run from the repository root: luajit tests/station_lifecycle.lua
local SCRIPT = "gamedata/scripts/compass_station.script"
local ITEM_LTX = "gamedata/configs/items/items/items_compass_station.ltx"
local LIMIT_KEY = "compass_station/max_stations"
local PROP, KIT = "placeable_compass_station", "itm_compass_station"
local SOURCE, EXTRA = 101, 107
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
        if w.release_result ~= "ok" then return failure(w.release_result) end
        if not w.server[id] then return false end
        w.server[id], w.client[id] = nil, nil
        return true
    end

    local events = {}
    local function clock() return w.now end
    local env = setmetatable({
        db = { actor = w.client[0] },
        ui_mcm = w.options and { get = function(key) return w.options[key] end },
        level = {
            name = function() return sites[1][1] end,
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
        printf = function() end,
        os = setmetatable({ clock = clock, time = clock }, { __index = os }),
        time_global = function() return w.now * 1000 end,
    }, { __index = _G })
    env._G = env
    setfenv(assert(loadfile(SCRIPT)), env)()
    env.on_game_start()
    w.api, w.events = env, events
    events.load_state(data)
    if ready then events.actor_on_first_update() end -- compass_on_actor_first_update
end

local function fixture(startup_lookup, station_count, options)
    local w = {
        server = {}, client = {}, hf = {}, items = {}, releases = {}, creates = 0, previews = 0,
        create_result = "ok", release_result = "ok", now = 86400, lookup = startup_lookup, options = options,
    }
    w.server[0], w.client[0] = server(0, "actor"), client(0, "actor")
    local stations = {}
    for i = 1, station_count or #sites do
        local id = SOURCE + i - 1
        local level, level_id, pos, lv, gv = unpack(sites[(i - 1) % #sites + 1])
        stations[tostring(id)] = {
            id = id, level = level, label = level, level_label = level, level_id = level_id,
            pos = copy(pos), lvid = lv, gvid = gv, placed_at = 36000 + i,
            station_pos = { pos[1] + 1, pos[2], pos[3] }, station_lvid = lv, station_gvid = gv,
            calibration_started_at = 36000 + i,
        }
        w.server[id], w.hf[id] = server(id, PROP), { compass_registered = true }
    end
    if w.server[SOURCE] then w.client[SOURCE] = client(SOURCE, PROP) end
    boot(w, { compass_data = { stations = stations } }, not startup_lookup)
    return w
end

local function limited_fixture(limit, station_count)
    return fixture(nil, station_count, { [LIMIT_KEY] = limit })
end

local function snapshot(w)
    local data = {}
    w.events.save_state(data)
    return copy(data) -- serialize the whole payload, not references into the old module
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
    local w = limited_fixture(6)
    w.api.station_bound(SOURCE)
    eq(#w.api.get_destination_options(SOURCE), 5, "destinations at limit")
    local place, kit = kit_place_action(w), client(200, KIT)
    place(kit)
    eq(w.previews, 0, "HF previews at the limit")
    eq(w.creates, 0, "item creations from blocked Place")
    eq(#w.releases, 0, "releases from blocked Place")

    assert(w.api.station_picked_up(SOURCE) ~= false, "normal HF pickup was vetoed")
    w.events.hf_on_before_furniture_release(SOURCE)
    expect_saved(w, "102,103,104,105,106")
    w.server[SOURCE], w.client[SOURCE] = nil, nil -- normal pickup is finished by HF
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
    eq(#w.api.get_destination_options(EXTRA), 5, "destinations from replacement station")
    eq(w.creates, 0, "limit refunds during normal pickup/placement")
    eq(#w.releases, 0, "limit releases during normal pickup/placement")
end)

test("MCM exposes the station limit as a numeric track with ten total slots by default", function()
    local mcm = setmetatable({}, { __index = _G })
    setfenv(assert(loadfile("gamedata/scripts/compass_station_mcm.script")), mcm)()
    local page = mcm.on_mcm_load()
    local track
    for _, row in ipairs(page.gr) do
        if row.id and page.id .. "/" .. row.id == LIMIT_KEY then track = row end
    end
    assert(track, "missing MCM option: " .. LIMIT_KEY)
    for field, value in pairs({ type = "track", val = 2, min = 1, max = 50, step = 1, def = 10 }) do
        eq(track[field], value, LIMIT_KEY .. "." .. field)
    end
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
    local w, five = limited_fixture(10, 5), "101,102,103,104,105"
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
