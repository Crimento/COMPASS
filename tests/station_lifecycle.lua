-- Run from the repository root: luajit tests/station_lifecycle.lua
local SCRIPT = "gamedata/scripts/compass_station.script"
local ITEM_LTX = "gamedata/configs/items/items/items_compass_station.ltx"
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

local function fixture(startup_lookup)
    local w = {
        server = {}, client = {}, hf = {}, items = {}, releases = {}, creates = 0, previews = 0,
        create_result = "ok", release_result = "ok", now = 86400, lookup = startup_lookup,
    }
    w.server[0], w.client[0] = server(0, "actor"), client(0, "actor")
    local stations = {}
    for i, site in ipairs(sites) do
        local id = SOURCE + i - 1
        local level, level_id, pos, lv, gv = unpack(site)
        stations[tostring(id)] = {
            id = id, level = level, label = level, level_label = level, level_id = level_id,
            pos = copy(pos), lvid = lv, gvid = gv, placed_at = 36000 + i,
            station_pos = { pos[1] + 1, pos[2], pos[3] }, station_lvid = lv, station_gvid = gv,
            calibration_started_at = 36000 + i,
        }
        w.server[id], w.hf[id] = server(id, PROP), { compass_registered = true }
    end
    w.client[SOURCE] = client(SOURCE, PROP)
    boot(w, { compass_data = { stations = stations } }, not startup_lookup)
    return w
end

local function snapshot(w)
    local data = {}
    w.events.save_state(data)
    return copy(data) -- serialize the whole payload, not references into the old module
end

local function expect_saved(w, expected)
    local ids = {}
    for _, station in pairs(snapshot(w).compass_data.stations) do ids[#ids + 1] = station.id end
    table.sort(ids)
    eq(table.concat(ids, ","), expected, "station IDs in next save")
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

local function add_extra_prop(w, online)
    w.server[EXTRA], w.hf[EXTRA] = server(EXTRA, PROP), { condition = 0.875 }
    w.client[EXTRA] = online and client(EXTRA, PROP) or nil
end

local function bind_extra_if_present(w)
    -- HF may have reported only a server ID. Don't resurrect a prop released on placement.
    if w.server[EXTRA] then
        w.client[EXTRA] = w.client[EXTRA] or client(EXTRA, PROP)
        w.api.station_bound(EXTRA)
    end
end

local function place_and_bind(w, already_online)
    add_extra_prop(w, already_online)
    w.events.hf_on_furniture_place(EXTRA)
    bind_extra_if_present(w)
end

local function expect_rejected(w)
    eq(#w.items, 1, "successful refunds")
    local item = w.items[1]
    eq(item:section_name(), KIT, "returned item section")
    eq(item.parent_id, 0, "returned item owner")
    eq(w.server[item.id], item, "returned item still in inventory")
    assert(#w.releases > 0, "no release attempted")
    for _, attempt in ipairs(w.releases) do
        eq(attempt.id, EXTRA, "release target")
        eq(attempt.refunds, 1, "successful refunds before release attempt")
    end
    eq(w.server[EXTRA], nil, "rejected server prop")
    eq(w.hf[EXTRA], nil, "HF record after successful rejection")
    expect_saved(w, SIX)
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
        w.lookup = mode
        if mode == "unavailable" then w.api.alife_object = nil end -- neither lookup is callable
        w.api.get_destination_options(SOURCE)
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
    w.events.actor_on_net_destroy()
    w.lookup = "warming"
    w.api.get_destination_options(SOURCE)
    expect_saved(w, SIX)

    w.lookup = nil
    w.server[102] = nil
    w.server[103] = server(103, "placeable_workbench")
    w.events.actor_on_first_update()
    w.api.get_destination_options(SOURCE)
    expect_saved(w, "101,104,105,106")
    assert(w.server[103], "pruning released someone else's prop")
end)

for _, case in ipairs({
    { "nil",   "station_bound",        true  },
    { "false", "station_first_update", false },
    { "throw", "activate_station",     false },
}) do
    local fault, retry, already_online = unpack(case)
    test("failed refund (" .. fault .. ") keeps prop and HF data; retry via " .. retry, function()
        local w = fixture()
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
        local w = fixture()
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
    local w = fixture()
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
    local w = fixture()
    add_extra_prop(w, true)
    w.api.station_bound(EXTRA)
    w.api.station_first_update(EXTRA)
    eq(w.creates, 0, "refund calls for a bind alone")
    eq(#w.releases, 0, "release attempts for a bind alone")
    expect_saved(w, SIX)
end)

test("duplicate HF place shares a refund; fresh HF spawn at the recycled ID gets a new one", function()
    local w = fixture()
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
    local w = fixture()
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

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
