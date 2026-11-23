-- Run from the repository root: luajit tests/station_fuel.lua
local SCRIPT = "gamedata/scripts/compass_station_fuel.script"
local GOOD, OLD, DAMAGED = "ammo_gauss", "ammo_gauss_bad", "ammo_gauss_verybad"
local tests = 0
local function test(name, run)
    run()
    tests = tests + 1
    print("ok   " .. name)
end

local function world()
    local w = { ids = {}, online = {}, releases = {}, scans = 0, actor = { id = function() return 0 end } }
    function w.actor:iterate_inventory(visit)
        w.scans, w.iterating = w.scans + 1, true
        for _, id in ipairs(w.ids) do
            local item = w.online[id]
            if item then visit(self, item) end
        end
        w.iterating = false
        if w.after_scan then w.after_scan() end
    end
    function w:add(id, section, rounds)
        local box = { key = id, sec = section, owner = self.actor, rounds = rounds, writes = 0 }
        function box:id() return self.key end
        function box:section() return self.sec end
        function box:parent() return self.owner end
        function box:ammo_get_count() return self.rounds end
        function box:ammo_set_count(n)
            if w.iterating or w.online[id] ~= self or self.owner ~= w.actor then w.unsafe = true end
            self.writes = self.writes + 1
            if self.on_set then return self:on_set(n) end
            self.rounds = n -- synchronous; deliberately no return value
        end
        self.ids[#self.ids + 1], self.online[id] = id, box
        return box
    end
    function w:reload_module()
        local env = setmetatable({
            level = { object_by_id = function(id) return self.online[id] end },
            alife_release_id = function(id)
                local box = self.online[id]
                if self.iterating or not box or box.rounds ~= 0 or box.owner ~= self.actor then self.unsafe = true end
                self.releases[#self.releases + 1] = id
                if self.on_release then return self.on_release(id) end
                self.online[id] = nil
                return true
            end,
        }, { __index = _G })
        local chunk = assert(loadfile(SCRIPT, "t", env))
        if setfenv then setfenv(chunk, env) end -- Lua 5.1
        chunk()
        self.api = env
    end
    function w:take(limit, expected)
        local got = self.api.take_rounds(self.actor, limit)
        assert(got == expected, ("limit %s: expected %s rounds, got %s"):format(tostring(limit), expected, tostring(got)))
        assert(not self.unsafe, "mutated during enumeration, wrote a stale/foreign item, or released a nonempty box")
    end
    w:reload_module()
    return w
end

test("full box, partial boxes, odd free space and shortage", function()
    for _, case in ipairs({ {8, 8, 8}, {8, 3, 3}, {3, 2, 2}, {1, 8, 1}, {5, 2.75, 2}, {0, 8, 0} }) do
        local before, limit, debit = case[1], case[2], case[3]
        local w = world()
        local box = w:add(41, GOOD, before)
        w:take(limit, debit)
        assert(box.rounds == before - debit)
        local exhausted = before > 0 and debit == before
        assert(#w.releases == (exhausted and 1 or 0) and (w.online[41] == nil) == exhausted)
    end
end)

test("combine boxes, prefer damaged then old, keep the unused rounds", function()
    local w = world()
    local good, old = w:add(41, GOOD, 8), w:add(42, OLD, 4)
    local a, b = w:add(43, DAMAGED, 1), w:add(44, DAMAGED, 2)
    w:take(5, 5)
    assert(a.rounds == 0 and b.rounds == 0 and #w.releases == 2)
    assert(old.rounds == 2 and good.rounds == 8 and good.writes == 0)
end)

test("no homemade cells, other batteries, loaded weapons/magazines or foreign ammo", function()
    local w = world()
    for id, section in ipairs({ "ammo_gauss_cardan", "ammo_gauss_fake", "batteries_dead", "wpn_gauss", "mag_gauss" }) do
        w:add(id, section, 8)
    end
    -- A loose section nested under a magazine, not a direct child of the actor.
    w:add(6, GOOD, 8).owner = w.online[5]
    w:add(7, OLD, 8).owner = nil
    w:take(8, 0)
    for _, item in pairs(w.online) do assert(item.writes == 0 and item.rounds == 8) end
    assert(#w.releases == 0)
end)

test("re-resolve collected IDs, ownership, exact section and current count", function()
    local w = world()
    local gone, moved, changed, wrong_id, live = w:add(1, OLD, 8), w:add(2, OLD, 8), w:add(3, OLD, 8), w:add(4, OLD, 8), w:add(5, OLD, 8)
    w.after_scan = function()
        w.online[1] = nil
        moved.owner = { id = function() return 99 end }
        changed.sec = GOOD -- even a different eligible grade is not the collected box
        wrong_id.key = 70
        live.rounds = 3
    end
    w:take(8, 3)
    assert(gone.writes + moved.writes + changed.writes + wrong_id.writes == 0)
    assert(#w.releases == 1 and w.releases[1] == 5)
end)

test("queued release stays visible across repeated calls; recycled IDs still work", function()
    local w = world()
    local box = w:add(8, GOOD, 3)
    w.ids[#w.ids + 1] = 8 -- duplicate entry in the same enumeration, too
    w.on_release = function() return true end -- both parent and online object survive until the engine processes it
    w:take(8, 3)
    assert(w.online[8] == box and box.rounds == 0)
    w:take(8, 0)
    w:reload_module()
    w:take(8, 0)
    assert(#w.releases == 1 and box.writes == 1)
    w.online[8] = nil -- release finally completes, then a genuinely new object gets this ID
    local new = w:add(8, GOOD, 4)
    w:take(3, 3)
    assert(new.rounds == 1 and #w.releases == 1)
end)

test("failed empty-box cleanup does not undo a confirmed debit or let it pay twice", function()
    for _, failure in ipairs({ function() return false end, function() error("release failed") end }) do
        local w = world()
        local box = w:add(1, OLD, 1)
        w.on_release = failure
        w:take(8, 1)
        w:take(8, 0)
        assert(box.rounds == 0 and #w.releases == 1)
    end
end)

test("read-back, not setter success, decides credit; don't release a nonempty box", function()
    local w = world()
    local refused, clamped, written = w:add(1, DAMAGED, 2), w:add(2, OLD, 3), w:add(3, GOOD, 5)
    refused.on_set = function() return true end -- did nothing
    clamped.on_set = function(self, n) self.rounds = math.max(n, 1) end -- build rejects zero
    written.on_set = function(self, n) self.rounds = n; error("error after write") end
    w.ids[#w.ids + 1] = 2
    w:take(5, 5)
    assert(refused.rounds == 2 and clamped.rounds == 1 and clamped.writes == 1 and written.rounds == 2)
    assert(#w.releases == 0)
end)

test("unverifiable write stops the batch, retaining only earlier confirmed credit", function()
    local w = world()
    local first, uncertain, spare = w:add(1, DAMAGED, 1), w:add(2, OLD, 6), w:add(3, GOOD, 8)
    uncertain.on_set = function(self, n)
        self.rounds = n
        self.ammo_get_count = function() error("read-back unavailable") end
    end
    w:take(4, 1)
    assert(first.rounds == 0 and uncertain.rounds == 3 and spare.writes == 0 and #w.releases == 1)
end)

test("missing actor or no usable limit cannot debit", function()
    local w = world()
    local box = w:add(1, GOOD, 8)
    for _, limit in ipairs({ 0, -1, 0.75, false, "8", math.huge, 0/0 }) do w:take(limit, 0) end
    w:take(nil, 0)
    assert(w.api.take_rounds(nil, 8) == 0 and box.writes == 0 and w.scans == 0)
end)

print(("%d station fuel tests passed"):format(tests))
