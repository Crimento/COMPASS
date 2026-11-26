-- Run from the repository root: luajit tests/manual_placement.lua
local I, II = "recipe_compass_station", "recipe_compass_recall"
local CONTROL, GENERATORS = "l12u_control_monolith", "l13_generators"
local NOTE = "encyclopedia__notes_"
local sites = {
    [CONTROL]    = { I,  -12.3353, -31.6903,   23.4626,   1439, 4054 },
    [GENERATORS] = { II,  12.6292, -14.3203, -229.7476, 212507, 3585 },
}

local Vec = {}
Vec.__index = Vec
function Vec:set(x, y, z)
    self.x, self.y, self.z = x, y, z
    return self
end

local function boot(map, native_pickup)
    local w = { map = map, cb = {}, db = { actor = {} }, server = {}, result = { id = 1 },
        calls = {}, notes = {}, messages = {}, schedules = 0 }
    local sim = { object = function(_, id) return w.server[id] end }
    local env = setmetatable({
        db = w.db, printf = function() end,
        RegisterScriptCallback = function(name, fn) w.cb[name] = fn end,
        level = { name = function() return w.map end, object_by_id = function() return nil end },
        vector = function() return setmetatable({}, Vec) end,
        alife = function() return sim end, alife_object = function(id) return w.server[id] end,
        alife_create = function(...)
            w.calls[#w.calls + 1] = { n = select("#", ...), ... }
            if w.result == "throw" then error("injected ALife failure") end
            local se = w.result
            if type(se) == "table" and se.id ~= nil then w.server[se.id] = se end
            return se
        end,
        CreateTimeEvent = function(group, key, delay, fn, ...)
            w.schedules = w.schedules + 1
            w.timer = { group = group, key = key, delay = delay, fn = fn, n = select("#", ...), ... }
        end,
        RemoveTimeEvent = function(group, key)
            local t = w.timer
            if t and t.group == group and t.key == key then w.timer = nil end
        end,
        ui_pda_encyclopedia_tab = { is_unlocked_note = function(id) return w.notes[id] == true end },
        actor_menu = { set_msg = function(...) w.messages[#w.messages + 1] = {...} end },
    }, { __index = _G })
    -- callbacks_gameobject defines this bridge on builds with NPC pre-take support.
    if native_pickup then env.CAI_Stalker__OnBeforeOwnershipTake = function() end end
    env._G = env
    setfenv(assert(loadfile("gamedata/scripts/compass_manuals.script")), env)()
    env.on_game_start()
    return w
end

-- Check the recorded boundary call outside production's error handling. Count a trailing nil parent, too.
local function attempts(w, n)
    assert(#w.calls == n, ("%s: expected %d alife_create calls, got %d"):format(w.map, n, #w.calls))
    if n == 0 then return end
    local c, s = table.remove(w.calls), sites[w.map]
    assert(c.n == 4 and c[1] == s[1], "expected a four-argument world spawn for " .. s[1])
    local p = c[2]
    assert(getmetatable(p) == Vec and p.x == s[2] and p.y == s[3] and p.z == s[4], "wrong raw position for " .. s[1])
    assert(c[3] == s[5] and c[4] == s[6], "wrong level/game vertices for " .. s[1])
end
local function first_update(w, n)
    attempts(w, 0) -- a load or teardown must not get credit for a first-update spawn
    w.cb.actor_on_first_update()
    attempts(w, n)
end
local function revisit(w, map, n)
    w.cb.actor_on_net_destroy()
    w.map, w.db.actor = map, {}
    first_update(w, n)
end
local function saved(w, station, recall)
    local data = {}
    w.cb.save_state(data)
    local p = data.compass_manuals_placed
    assert(type(p) == "table", "missing compass_manuals_placed table")
    for section, flag in pairs(p) do
        assert((section == I or section == II) and type(flag) == "boolean", "expected boolean flags keyed by section")
    end
    assert((p[I] or false) == station and (p[II] or false) == recall,
        ("unexpected saved placements: I=%s II=%s"):format(tostring(p[I]), tostring(p[II])))
    return data
end

do
    local w = boot(CONTROL, true)
    local function npc_can_take(section, owner, previous)
        local item = { section = function() return section end, parent = function() return owner end }
        local flags = { ret_value = previous ~= false }
        w.cb.npc_on_item_before_pickup({}, item, flags)
        return flags.ret_value
    end
    for _, section in ipairs({ I, II }) do
        assert(not npc_can_take(section), "NPC took loose " .. section)
        assert(npc_can_take(section, {}), "interfered with an already owned book")
    end
    assert(npc_can_take("recipe_basic_4"), "blocked ordinary loot")
    assert(not npc_can_take("recipe_basic_4", nil, false), "overrode another mod's veto")
    assert(not w.cb.actor_on_item_before_pickup, "installed a player pickup veto")
    assert(not boot(CONTROL).cb.npc_on_item_before_pickup, "registered an unavailable native callback")
    saved(w, false, false) -- denying a pickup isn't a spawn or a reason to respawn
end

-- Discover II first on a legacy save that already learned both notes from debug copies.
do
    local w = boot("l13u_warlab") -- not the Generators site
    w.notes[NOTE .. I], w.notes[NOTE .. II] = true, true
    w.cb.load_state({})
    first_update(w, 0)
    w.result = { id = 65534 }
    revisit(w, GENERATORS, 1)
    saved(w, false, true)
    w.server[65534] = nil -- picked up/consumed; even a server lookup can no longer find it
    revisit(w, GENERATORS, 0)
    w.result = { id = 1 }
    revisit(w, CONTROL, 1)
    w.server[1] = nil
    revisit(w, CONTROL, 0)
    local full = saved(w, true, true)
    assert(w.schedules == 0, "successful placement should not need a retry")

    w = boot(CONTROL) -- fresh script locals and an empty world on reload
    w.cb.load_state(full)
    first_update(w, 0)
    revisit(w, GENERATORS, 0)
    w.cb.load_state({ compass_manuals_placed = { [I] = true } }) -- another save, same running script
    saved(w, true, false)
    attempts(w, 0)
    first_update(w, 1)
    saved(w, true, true)
    w.cb.load_state({})
    saved(w, false, false)
    attempts(w, 0)
end

local function failed(result)
    local w = boot(CONTROL)
    w.result = result
    first_update(w, 1)
    saved(w, false, false)
    assert(w.schedules == 1 and w.timer, "expected one retry after a failed placement")
    assert(type(w.timer.group) == "string" and w.timer.key == "retry" and type(w.timer.delay) == "number"
        and w.timer.delay > 0, "expected a named, delayed retry event")
    return w
end
for _, bad in ipairs({ false, "throw", 42, {}, { id = "42" }, { id = function() return 42 end },
        { id = -1 }, { id = 0 }, { id = 65535 }, { id = 65536 } }) do
    failed(bad)
end

-- A true result retires a normally dispatched time event.
local function tick(w)
    local t = w.timer
    if t and t.fn(unpack(t, 1, t.n)) and w.timer == t then w.timer = nil end
end
for _, scenario in ipairs({ "ready", "still failing", "changed map", "no actor", "destroy", "load" }) do
    local w = failed(nil)
    local retry = w.timer
    if scenario ~= "still failing" then w.result = { id = 42 } end
    if scenario == "changed map" then w.map = GENERATORS -- no teardown to cancel the stale event
    elseif scenario == "no actor" then w.db.actor = nil
    elseif scenario == "destroy" then w.cb.actor_on_net_destroy(); w.db.actor = {}
    elseif scenario == "load" then w.cb.load_state(saved(w, false, false)) end
    if scenario == "destroy" or scenario == "load" then
        assert(not w.timer, scenario .. " did not cancel the retry")
        -- Simulate a dispatcher that already copied the callback before cancellation, on the same map.
        assert(retry.fn(unpack(retry, 1, retry.n)) == true, "stale retry did not retire")
    end
    tick(w)
    attempts(w, (scenario == "ready" or scenario == "still failing") and 1 or 0)
    local placed = scenario == "ready"
    saved(w, placed, false)
    tick(w)
    attempts(w, 0)
    assert(not w.timer and w.schedules == 1, "retry did not terminate: " .. scenario)
    w.result = { id = 42 }
    revisit(w, CONTROL, placed and 0 or 1)
    saved(w, true, false)
end

do
    local w = boot(CONTROL)
    local cb = w.cb
    local function read(section, confirmed)
        w.notes[NOTE .. section] = false
        cb.actor_on_interaction("notes", nil, section)
        w.notes[NOTE .. section] = confirmed -- native reader learns the note before its window closes
    end
    local function close() cb.GUI_on_hide("UIRecipe", "item_recipe") end

    w.notes[NOTE .. I] = true
    cb.load_state({}); close()
    if cb.actor_on_item_take then cb.actor_on_item_take({ section = function() return I end }) end
    cb.actor_on_interaction("pickup", nil, I); close()
    read(II, true); close()
    assert(#w.messages == 0, "load, pickup or Volume II showed the station hint")

    read(I, false); close()
    w.notes[NOTE .. I] = true; close()
    read(I, true); w.db.actor = nil; close()
    w.db.actor = {}; close()
    assert(#w.messages == 0, "missing note or actor should discard the hint")

    read(I, true); cb.actor_on_net_destroy(); close()
    read(I, true); cb.load_state(saved(w, false, false)); close()
    assert(#w.messages == 0, "pending hint survived teardown or load")

    read(I, true)
    cb.GUI_on_hide("other", "item_recipe")
    cb.GUI_on_hide("UIRecipe", "other")
    assert(#w.messages == 0, "hint shown before the recipe viewer closed")
    close()
    local msg = w.messages[1]
    assert(#w.messages == 1 and msg[1] == 1 and msg[2] == "st_compass_manual_station_hint"
        and type(msg[3]) == "number" and msg[3] > 0, "missing or incorrect station hint")
    close()
    assert(#w.messages == 1, "repeated GUI hide replayed the hint")
    attempts(w, 0)
end

print("manual_placement: OK")
