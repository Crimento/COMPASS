-- Run from the repository root: luajit tests/guiding_gesture.lua
local ITEM, HUD = "itm_guiding_compass", "compass_guiding_gesture_hud"
local HANDS, PROP = "compass_guiding_gesture_hands", "compass_guiding_gesture_prop"
local MODEL = [[dynamics\artefacts\af_compass.ogf]]
local BACKPACK = [[dynamics\weapons\wpn_eat\backpack\wpn_backpack_act_hud_stalker.ogf]]
local motions = { "anm_show", "anm_activate", "anm_hide" }
local states = { running = "running", success = "success", fail = "fail" }
local unexpected = {}
local function spy(name)
    return function() unexpected[#unexpected + 1] = name end
end
local consume, travel, interrupt = spy("consume item"), spy("travel"), spy("interrupt HUD")

local function compass(owner, id)
    return { owner = owner, sec = ITEM, id = function() return id end,
        section = function(self) return self.sec end, parent = function(self) return self.owner end }
end

-- The engine's stop-at-end update, not LAM2's action exit, frees the native HUD visual.
local function finish_native(w)
    w.native_busy, w.native_visual = false, nil
end

local function boot(with_lam, setup)
    local w = { queue = {}, cb = {}, trace = "", open = true, allowed = true, alive = true,
        home = true, preflights = 0, recalls = 0, ms = { anm_show = 320, anm_activate = 850, anm_hide = 410 } }
    local actor = { id = function() return 0 end, alive = function() return w.alive end,
        eat = consume, set_actor_position = travel }
    w.item, w.spare = compass(actor, 42), compass(actor, 41)
    w.online = { [w.item:id()] = w.item, [w.spare:id()] = w.spare }
    local env = setmetatable({
        db = { actor = actor }, printf = function() end, RegisterScriptCallback = function(k, fn) w.cb[k] = fn end,
        level = { object_by_id = function(id) return w.online[id] end },
        game = { translate_string = function(key) return "translated:" .. key end,
            hud_motion_allowed = function() return w.allowed and not w.native_busy end,
            get_motion_length = function(sec, anm, speed)
                if sec == HANDS and anm == w.missing_hands then return 0 end
                return (sec == HUD or sec == HANDS) and speed == 1 and w.ms[anm] or 0
            end,
            play_hud_motion = spy("out-of-queue HUD play"), stop_hud_motion = interrupt },
        hide_hud_inventory = function()
            local was_open = w.open
            w.open = false
            return was_open
        end,
        alife_release = consume, alife_release_id = consume, ChangeLevel = travel,
        compass_station = { teleport_to_station = travel,
            can_recall_home = function() w.preflights = w.preflights + 1; return w.home end,
            recall_home = function(try_break_device)
                w.recalls, w.saved_break = w.recalls + 1, try_break_device
                return w.home -- Normal/blocked routes don't invoke the callback.
            end },
    }, { __index = _G })
    if with_lam then
        w.tag_checks = {}
        env.lam2 = {
            states = states, is_running = function() return #w.queue > 0 end,
            get_action_with_tag = function(tag)
                w.tag_checks[tag] = true
                for _, a in ipairs(w.queue) do if a.tag == tag then return a end end
            end,
            add_action = function(a) table.insert(w.queue, a) end, stop_all_actions = interrupt,
            get_template_action_play_animation = function()
                return { hands = 2, speed = 1, duration = 0,
                    enter = function(a)
                        if a.on_init then a:on_init() end
                        -- A section without item_visual retains a still-live native model.
                        if a.sec == HUD then w.native_visual = MODEL end
                        w.native_busy, a.played_visual = true, w.native_visual
                        a.played_sec, a.played_prop = a.sec, w.props and w.props[PROP]
                        w.trace = w.trace .. "enter " .. a.anm .. "; "
                        a.duration = env.game.get_motion_length(a.sec, a.anm, a.speed) / 1000
                        if a.on_enter then a:on_enter() end
                    end,
                    execute = function(a, elapsed)
                        w.trace = w.trace .. "tick; "
                        return (a.on_execute and a:on_execute(elapsed)) or (elapsed > a.duration and states.success or states.running)
                    end,
                    exit = function(a)
                        w.trace = w.trace .. "exit " .. a.anm
                        if a.on_exit then a:on_exit() end
                    end }
            end,
        }
    end
    env._G = env
    if setup then setup(w, env, actor) end
    setfenv(assert(loadfile("gamedata/scripts/compass_guiding.script")), env)()
    env.on_game_start()
    w.api = env
    return w
end

local function with_attachments(w, env, actor)
    w.props, w.reads, w.anchor, w.adds = { backpack_prop = {} }, {}, 21, 0
    w.grip = { x = 0.012, y = -0.063, z = 0.007 } -- Deliberately not the shipped fit.
    local function reader(values)
        return function(_, sec, key)
            local value = values[sec .. "/" .. key]
            if value then w.reads[key] = true end
            return value
        end
    end
    env.ini_sys = { r_string_ex = reader{ [HUD .. "/item_visual"] = MODEL, ["actor_hud/ancor_0"] = "lead_gun" },
        r_float_ex = reader{ [HANDS .. "/compass_prop_scale"] = 0.35 } }
    env.script_attachment_type = { Hud = 0 }
    env.vector = function() return { set = function(v, x, y, z) v.x, v.y, v.z = x, y, z; return v end } end
    function env.ini_sys:line_exist(sec, key) return sec == HANDS and key == "compass_grip_offset" and w.grip ~= nil end
    function env.ini_sys:r_vector(sec, key)
        assert(self:line_exist(sec, key), "read missing grip setting")
        return env.vector():set(w.grip.x, w.grip.y, w.grip.z)
    end
    function actor:bone_id(name, hud)
        if name ~= "lead_gun" or hud ~= true then return 65535 end
        w.reads.hud_bone = true
        return w.anchor
    end
    function actor:get_attachment(name) return w.props[name] end
    function actor:add_attachment(name, model)
        w.adds = w.adds + 1
        if name ~= PROP then unexpected[#unexpected + 1] = "added " .. name end
        if w.fail_add then return nil end
        local p = { model = model,
            set_type = function(self, t) self.kind = t end,
            set_parent_bone = function(self, bone) self.bone = bone end,
            set_position = function(self, v) self.px, self.py, self.pz = v.x, v.y, v.z end,
            set_scale = function(self, x, y, z)
                if type(x) == "table" then x, y, z = x.x, x.y, x.z
                elseif y == nil and z == nil then y, z = x, x end
                self.sx, self.sy, self.sz = x, y, z
            end }
        if w.no_scale_api then p.set_scale = nil end
        if w.no_position_api then p.set_position = nil end
        w.props[name] = p
        return p
    end
    function actor:remove_attachment(key)
        for name, p in pairs(w.props) do
            if key == name or key == p then
                if name ~= PROP then unexpected[#unexpected + 1] = "removed " .. name end
                w.props[name] = nil
                return
            end
        end
    end
end

local function enqueue(w)
    local n, adds = #w.queue, w.adds
    w.open = true
    w.api.raise(w.item)
    assert(not w.open and #w.queue == n + 3, "expected inventory close and three appended phases")
    local tag = assert(w.queue[n + 1].tag, "untagged gesture")
    for i, name in ipairs(motions) do
        local a = w.queue[n + i]
        if not w.props then assert(a.sec == HUD, "wrong fallback section for " .. name) end
        assert(a.tag == tag and a.anm == name and a.hands == 2 and a.speed == 1,
            "incorrect queued action for " .. name)
    end
    assert(w.trace == "", "native motion ran while queueing: " .. w.trace)
    assert(w.adds == adds, "prop attachment attempted before phase enter")
end

local function check_play(w, a, section)
    assert(a.played_sec == section, a.anm .. " played " .. tostring(a.played_sec) .. " instead of " .. section)
    assert(a.played_visual == (section == HUD and MODEL or nil), a.anm .. " carried over " .. tostring(a.played_visual))
    local p = w.props and w.props[PROP]
    assert(a.played_prop == p and (p ~= nil) == (section == HANDS), a.anm .. " did not render exactly one Compass")
    if p then
        assert(w.reads.item_visual and w.reads.ancor_0 and w.reads.hud_bone and w.reads.compass_prop_scale,
            "prop setup bypassed the configured model, HUD anchor or scale")
        assert(p.model == MODEL and p.kind == w.api.script_attachment_type.Hud and p.bone == 21, "wrong prop model, type or parent bone")
        assert(p.sx == 0.35 and p.sy == 0.35 and p.sz == 0.35, "prop was not uniformly scaled to 0.35")
        if w.grip and not w.no_position_api then
            assert(p.px == w.grip.x and p.py == w.grip.y and p.pz == w.grip.z, "prop did not use the configured bone-local offset in metres")
        else
            assert(p.px == nil, "expected the previous scaled grip at the bone origin")
        end
    end
end

-- Keep the head visible to tag lookup through exit, as for a running action.
local function step(w, expected_motion, section)
    local a = assert(w.queue[1], "missing queued phase")
    local name, before = a.anm, w.props and w.props[PROP]
    a:enter()
    local result = a:execute(0.01)
    if expected_motion then
        check_play(w, a, section or HUD)
        assert(result == states.running and a:execute(2) == states.success, name .. " lost its native duration")
        finish_native(w)
    else
        assert(result == states.success or result == states.fail, name .. " did not retire when skipped")
    end
    if a.exit then a:exit() end -- LAM2's set_current_action does not exit a skipped template.
    local want = expected_motion and ("enter %s; tick; tick; exit %s"):format(expected_motion, expected_motion) or ""
    -- A zero-duration action may still delegate execute, but never native enter or exit.
    assert(w.trace == want or (not expected_motion and w.trace == "tick; "), name .. ": unexpected native calls: " .. w.trace)
    assert(not w.props or w.props[PROP] == before, name .. " left the wrong prop after exit")
    w.trace = ""
    table.remove(w.queue, 1)
end

for _, why in ipairs({ "no LAM2", "wrong section", "foreign owner", "dead actor", "no actor", "closed inventory", "foreign HUD" }) do
    local w = boot(why ~= "no LAM2")
    if why == "no LAM2" then assert(not w.api.raise_label(w.item) and w.open, "gesture offered or inventory closed without LAM2")
    elseif why == "wrong section" then w.item.sec = "af_compass"
    elseif why == "foreign owner" then w.item.owner = { id = function() return 7 end }
    elseif why == "dead actor" then w.alive = false
    elseif why == "no actor" then w.api.db.actor = nil
    elseif why == "closed inventory" then w.open = false
    elseif why == "foreign HUD" then
        w.allowed = false
        assert(not w.api.raise_label(w.item), "inventory offered to interrupt an unrelated HUD motion")
    end
    local was_open = w.open
    w.api.raise(w.item)
    assert(#w.queue == 0 and w.trace == "", why .. " started a gesture")
    assert(w.open == was_open, why .. " changed inventory visibility")
end

do
    local w = boot(true)
    w.home = false
    assert(w.api.raise_label(w.item) and w.preflights == 0, "querying the menu ran a recall preflight")
    w.api.raise(w.item)
    assert(w.open and #w.queue == 0 and w.preflights == 1 and w.recalls == 0, "rejected recall closed the bag or queued work")
end

do
    local w = boot(true, with_attachments)
    w.open = false
    w.api.hide_hud_inventory = function() error("wheel recall touched the backpack") end
    w.home = false
    assert(w.api.recall_from_wheel(w.spare) == false and #w.queue == 0, "wheel bypassed home preflight")
    w.home = true
    assert(w.api.recall_from_wheel(w.spare) == true and #w.queue == 3 and w.recalls == 0, "wheel did not queue the gesture")
    assert(w.api.recall_from_wheel(w.item) == false and #w.queue == 3, "duplicate wheel gesture")
    w.item.owner = nil -- keep only the exact device selected from the wheel
    for _, name in ipairs(motions) do step(w, name, HANDS) end
    assert(w.recalls == 1 and w.preflights == 2, "wheel did not use the ordinary cue and click checks")
    assert(w.api.recall_from_wheel(w.item) == false, "wheel queued a foreign device")
    w.api.lam2 = nil
    assert(w.api.recall_from_wheel(w.spare) == false, "wheel bypassed the animation dependency")
end

do
    local w = boot(true)
    assert(w.api.raise_label(w.item) == "translated:st_compass_guiding_raise", "wrong inventory label")
    assert(w.open and #w.queue == 0, "querying the label performed the action")
    local backpack = { tag = "backpack" }
    w.queue[1], w.allowed = backpack, false
    enqueue(w)
    w.open = true -- a second real click, not a rejection merely because the menu is closed
    w.api.raise(w.item)
    assert(#w.queue == 4 and w.queue[1] == backpack and w.trace == "", "interrupted backpack or queued duplicate")
    assert(w.tag_checks[w.queue[2].tag], "gesture tag was not checked against LAM2")
    table.remove(w.queue, 1) -- backpack finishes; hands are now free
    w.allowed = true
    for _, name in ipairs(motions) do step(w, name) end
    enqueue(w) -- same item, same visit, no reset callback
    for _, name in ipairs(motions) do step(w, name) end
    assert(#w.queue == 0, "completed gesture left queued work")
    assert(w.preflights == 2 and w.recalls == 2, "expected one recall for each completed fallback gesture, none for the duplicate click")
end

for _, previous in ipairs({ BACKPACK, "wheel wrist" }) do
    local w = boot(true, with_attachments)
    w.native_busy, w.native_visual = true, previous
    if previous == BACKPACK then
        w.queue[1] = { tag = "backpack_open", name = "backpack_close" }
        enqueue(w)
        table.remove(w.queue, 1) -- LAM2 finished close; the engine is still rendering its bag.
    else
        w.open, w.allowed = false, false -- QAW has closed, but its wrist preview still owns the hands.
        local lam = w.api.lam2
        local add = lam.add_action
        lam.add_action = function(a)
            w.allowed = true -- Wearable Devices yields here; native cleanup can take another tick.
            add(a)
        end
        assert(not lam.is_running() and not w.api.game.hud_motion_allowed())
        assert(w.api.recall_from_wheel(w.item) and w.allowed, "busy wheel wrist prevented the LAM2 handoff")
        assert(not w.api.recall_from_wheel(w.spare) and #w.queue == 3, "duplicate gesture during wrist handoff")
    end
    local draw = w.queue[1]
    draw:enter()
    assert(not draw.played_sec and w.adds == 0, "Compass started before the previous visual cleared")
    assert(not draw.anm and not draw.exit, "waiting action claimed a native motion or input state")
    assert(draw:execute(0.1) == states.running and w.native_visual == previous and w.adds == 0, "interrupted previous motion")
    finish_native(w)
    assert(draw:execute(0.25) == states.running, "did not start draw when the hands became free")
    check_play(w, draw, HANDS)
    assert(draw:execute(0.40) == states.running and draw:execute(0.58) == states.success, "handoff wait shortened the draw")
    draw:exit()
    finish_native(w)
    table.remove(w.queue, 1)
    w.trace = ""
    step(w, "anm_activate", HANDS)
    step(w, "anm_hide", HANDS)
    assert(#w.queue == 0 and w.recalls == 1, "handoff did not complete exactly one gesture")
end

for _, why in ipairs({ "timeout", "load_state", "dropped" }) do
    local w = boot(true, with_attachments)
    enqueue(w)
    local draw = table.remove(w.queue, 1)
    w.native_busy, w.native_visual = true, BACKPACK
    draw:enter()
    if why == "load_state" then w.cb.load_state({}) elseif why == "dropped" then w.item.owner = nil end
    if why == "timeout" then assert(draw:execute(1.99) == states.running, "ended the two-second HUD wait early") end
    assert(draw:execute(why == "timeout" and 2 or 0.1) == states.fail, why .. " did not retire the waiting draw")
    assert(w.adds == 0 and w.trace == "" and w.native_visual == BACKPACK, why .. " touched the native HUD")
    finish_native(w)
    step(w) -- never start the remainder of a cancelled gesture, even after the HUD frees up
    step(w)
end

for _, why in ipairs({ "dropped", "despawned", "dead", "missing clip", "actor_on_net_destroy", "load_state" }) do
    local w = boot(true)
    enqueue(w)
    if why ~= "load_state" then step(w, "anm_show") end
    if why == "dropped" then w.item.owner = nil -- still resolves by ID
    elseif why == "despawned" then w.online[w.item:id()] = nil -- captured item still looks actor-owned
    elseif why == "dead" then w.alive = false
    elseif why == "missing clip" then w.ms.anm_activate = 0
    elseif why == "actor_on_net_destroy" then w.cb.actor_on_net_destroy() -- even the handles can look unchanged
    else
        w.cb.load_state({})
        step(w) -- even the queued draw is stale, independent of any change of object identity
        w.online[w.item:id()] = compass(w.api.db.actor, w.item:id()) -- new owned compass with the very same ID
    end
    step(w) -- activate was already queued when the world changed
    step(w, why == "missing clip" and "anm_hide" or nil)
    assert(w.recalls == 0, why .. " fired a recall without a valid activation")
end

-- The native 5 s activation can start late; fire at its raised pose, not on the LAM2 queue clock.
for _, has_home_at_cue in ipairs({ true, false }) do
    local w = boot(true, with_attachments)
    w.ms.anm_activate = 5000
    enqueue(w)
    step(w, "anm_show", HANDS)
    local a = table.remove(w.queue, 1)
    w.native_busy = true
    a:enter()
    a:execute(0.8)
    assert(w.recalls == 0 and not a.played_sec, "teleported while waiting for the hands")
    finish_native(w)
    a:execute(1.0) -- native play actually begins here
    check_play(w, a, HANDS)
    w.home = has_home_at_cue
    assert(a:execute(3.44) == states.running and w.recalls == 0, "recall fired before the raised pose")
    assert(a:execute(3.46) == states.running and w.recalls == 1, "no recall at the raised pose")
    assert(w.saved_break() == false and w.props[PROP], "unused break callback stayed live after recall returned")
    a:execute(5.0)
    assert(a:execute(6.1) == states.success, "recall truncated the gesture")
    a:exit()
    finish_native(w)
    w.trace = ""
    step(w, "anm_hide", HANDS)
    assert(w.recalls == 1, "repeat recall after the cue or a rejected attempt")
end

local function start_activation(w)
    enqueue(w)
    step(w, "anm_show", HANDS)
    local a = table.remove(w.queue, 1)
    a:enter()
    check_play(w, a, HANDS)
    return a
end

do
    local w = boot(true, with_attachments)
    local a = start_activation(w)
    w.api.compass_station.recall_home = function()
        assert(not a.on_execute, "cue still armed during level transfer")
        w.recalls = w.recalls + 1
        w.cb.actor_on_net_destroy()
        w.cb.load_state({})
        return true
    end
    a:execute(0.5)
    assert(w.recalls == 1 and not w.props[PROP] and a:execute(1) == states.fail, "cross-level cue survived teardown")
    a:exit()
    w.trace = ""
    step(w) -- old map's holster cannot restart on arrival
end

-- A viable failure route can tear the level down before recall_home returns.
for _, transfer in ipairs({ true, false }) do
    local w = boot(true, with_attachments)
    if not transfer then w.item, w.spare = w.spare, w.item end -- Select the other copy this time.
    local a = start_activation(w)
    local id, adds = w.item:id(), w.adds
    local calls, moved, saved, reentered = 0, false
    local function release(item, reason)
        calls = calls + 1
        if calls == 1 then reentered = saved() end -- Even re-entry from the helper is too late.
        assert(type(reason) == "string" and reason ~= "")
        item.released = true -- Still resolves by ID and reports actor ownership this frame.
        return true
    end
    if transfer then
        w.api.alife_release_id = function(target, reason) return release(w.online[target], reason) end
    else
        w.api.alife_release_id, w.api.alife_release = nil, release
    end
    local next_action = { tag = "other equipment" }
    table.insert(w.queue, next_action)
    w.api.ChangeLevel = function()
        assert(w.online[id].released and not w.props[PROP], "transfer preceded release/prop cleanup")
        w.cb.actor_on_net_destroy()
        w.cb.load_state({})
    end
    w.api.compass_station.recall_home = function(cb)
        saved, w.recalls = cb, w.recalls + 1
        w.online[id] = compass(w.api.db.actor, id) -- Fresh game-object wrapper for the selected ID.
        if cb() ~= true then return false end
        if transfer then w.api.ChangeLevel() end
        moved = true
        return true
    end
    a:execute(0.5)
    assert(moved and w.online[id].released and not w.item.released and not w.spare.released, "wrong Compass released or no move")
    assert(reentered == false and saved() == false and calls == 1, "break callback was reusable")
    assert(not w.props[PROP] and w.props.backpack_prop, "break did not detach just the Compass")
    assert(a:execute(1) == (transfer and states.fail or states.success) and w.recalls == 1, "broken cue replayed or lost its exit")
    w.trace = ""
    a:exit()
    assert(w.trace == "exit anm_activate", "break bypassed LAM2 input cleanup")
    finish_native(w)
    w.trace = ""
    step(w) -- In particular, the same-level holster sees a still-owned, online object.
    assert(w.adds == adds and w.queue[1] == next_action, "holster redrew the device or disturbed the queue")
end

for _, why in ipairs({ "nil", "false", "truthy", "throw", "object throws", "no API" }) do
    local w = boot(true, with_attachments)
    local a = start_activation(w)
    local calls, result, retry = 0
    local function unconfirmed()
        calls = calls + 1
        if why == "throw" or why == "object throws" then error("release failed") end
        if why == "truthy" then return 1 end
        if why == "false" then return false end
    end
    if why == "no API" then w.api.alife_release_id, w.api.alife_release = nil, nil
    elseif why == "object throws" then w.api.alife_release_id, w.api.alife_release = nil, unconfirmed
    else w.api.alife_release_id = unconfirmed end -- The object helper is a forbidden-side-effect spy.
    w.api.compass_station.recall_home = function(cb)
        result = cb()
        retry = cb() -- A broken station client must not buy another attempt.
        return result
    end
    a:execute(0.5)
    assert(result == false and retry == false and calls == (why == "no API" and 0 or 1), why .. ": accepted or retried release")
    assert(w.props[PROP] == a.played_prop and a:execute(1) == states.success, why .. ": lost live activation")
    a:exit()
    finish_native(w)
    w.trace = ""
    step(w, "anm_hide", HANDS) -- No confirmed release: the Compass still holsters normally.
end

-- The cue was valid, but the selected object, visit, or phase changes inside recall_home.
for _, why in ipairs({ "other owner", "wrong section", "wrong ID", "gone", "dead", "no actor state", "skip", "exit", "load_state", "station throws" }) do
    local w = boot(true, with_attachments)
    local a = start_activation(w)
    local saved, result
    w.api.compass_station.recall_home = function(cb)
        saved = cb
        if why == "other owner" then w.item.owner = { id = function() return 7 end }
        elseif why == "wrong section" then w.item.sec = ITEM .. "_variant"
        elseif why == "wrong ID" then w.online[w.item:id()] = w.spare
        elseif why == "gone" then w.online[w.item:id()] = nil
        elseif why == "dead" then w.alive = false
        elseif why == "no actor state" then w.api.db = nil
        elseif why == "skip" then a:on_skip()
        elseif why == "exit" then a:exit()
        elseif why == "station throws" then error("route error")
        else w.cb.load_state({}) end
        result = cb()
        return result
    end
    a:execute(0.5)
    assert((why == "station throws" or result == false) and saved() == false, why .. ": stale callback authorized release")
end

for _, why in ipairs({ "skip", "exit", "dropped", "despawned", "dead", "load_state", "actor_on_net_destroy" }) do
    local w = boot(true, with_attachments)
    enqueue(w)
    step(w, "anm_show", HANDS)
    local a = w.queue[1]
    a:enter()
    a:execute(0.1)
    if why == "skip" then a:on_skip()
    elseif why == "exit" then a:exit()
    elseif why == "dropped" then w.item.owner = nil
    elseif why == "despawned" then w.online[w.item:id()] = nil
    elseif why == "dead" then w.alive = false
    else w.cb[why]() end
    a:execute(1) -- even a late tick on the retired action must be harmless
    assert(w.recalls == 0, why .. " fired a stale recall")
end

for _, mode in ipairs({ "fitted", "missing grip setting", "missing position API", "missing anchor", "creation failure", "missing scale API", "missing hand clip" }) do
    local w = boot(true, with_attachments)
    if mode == "missing grip setting" then w.grip = nil end
    if mode == "missing position API" then w.no_position_api = true end
    if mode == "missing anchor" then w.anchor = 65535 end
    if mode == "missing hand clip" then w.missing_hands = "anm_activate" end
    enqueue(w)
    for _, name in ipairs(motions) do
        -- Fail just the middle phase; neither neighbour should inherit its fallback.
        w.fail_add = mode == "creation failure" and name == "anm_activate"
        w.no_scale_api = mode == "missing scale API" and name == "anm_activate"
        local adds = w.adds
        local fallback = mode == "missing anchor" or w.fail_add or w.no_scale_api or name == w.missing_hands
        step(w, name, fallback and HUD or HANDS)
        if w.fail_add or w.no_scale_api then assert(w.adds == adds + 1, "prop setup failure was not exercised") end
        if name == w.missing_hands then assert(w.adds == adds, "prop attached for a missing hand clip") end
    end
end

for _, stop in ipairs({ "skip", "load_state", "actor_on_net_destroy", "actor_on_before_death" }) do
    local w = boot(true, with_attachments)
    enqueue(w)
    local active, pending, purged = unpack(w.queue)
    active:enter()
    check_play(w, active, HANDS)
    if stop == "skip" then
        if active.on_skip then active:on_skip() end
    elseif stop == "load_state" then w.cb.load_state({})
    else assert(w.cb[stop], "missing callback: " .. stop)() end
    assert(not w.props[PROP], stop .. " left the active prop attached")
    finish_native(w)

    -- Same actor and item ID, new phase; deliver the retired queue's callbacks late.
    w.queue, w.trace = {}, ""
    enqueue(w)
    local current = w.queue[1]
    current:enter()
    local replacement = assert(w.props[PROP], "no replacement prop after " .. stop)
    if purged.on_skip then purged:on_skip() end -- a phase from the old queue that never entered
    assert(w.props[PROP] == replacement, "purging a queued phase detached the newer prop")
    if stop ~= "skip" then
        w.trace = ""
        table.insert(w.queue, 1, pending)
        step(w) -- invalidated visit: no native enter or exit and no change of prop
    end
    if active.on_skip then active:on_skip() end
    if active.exit then active:exit() end
    assert(w.props[PROP] == replacement, stop .. ": retired phase detached the newer prop")
    current:exit()
    assert(not w.props[PROP], "replacement prop survived its own phase")
end

assert(#unexpected == 0, "gesture performed forbidden side effects: " .. table.concat(unexpected, ", "))
print("guiding_gesture: OK")
