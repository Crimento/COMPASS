-- Run from the repository root: luajit tests/station_fuel.lua
local SCRIPT = "gamedata/scripts/compass_station_fuel.script"
local CELL, GOOD, OLD, DAMAGED = "batteries_exo", "ammo_gauss", "ammo_gauss_bad", "ammo_gauss_verybad"
local CAP, SHOT = 10000, 1250
local tests = 0
local function test(name, run)
    run()
    tests = tests + 1
    print("ok   " .. name)
end

local function world(defined)
    local w = { ids = {}, online = {}, releases = {}, scans = 0, defined = defined, actor = { id = function() return 0 end } }
    function w.actor:iterate_inventory(visit)
        w.scans, w.iterating = w.scans + 1, true
        for _, id in ipairs(w.ids) do
            local item = w.online[id]
            if item then visit(self, item) end
        end
        w.iterating = false
        if w.after_scan then w.after_scan() end
    end
    function w:add(id, section, value)
        local item = { key = id, sec = section, owner = self.actor, value = value, reads = 0, writes = 0 }
        function item:id() return self.key end
        function item:section() return self.sec end
        function item:parent() return self.owner end
        local function read(self)
            self.reads = self.reads + 1
            return self.value
        end
        local function write(self, n)
            if w.iterating or w.online[id] ~= self or self.owner ~= w.actor then w.unsafe = true end
            self.writes = self.writes + 1
            if self.on_set then return self:on_set(n) end
            self.value = n -- synchronous, no return value
        end
        if section:match("^ammo_") then
            item.ammo_get_count, item.ammo_set_count = read, write
        else
            item.condition, item.set_condition = read, write
        end
        self.ids[#self.ids + 1], self.online[id] = id, item
        return item
    end
    function w:reload_module()
        local env = setmetatable({
            db = { actor = self.actor },
            ini_sys = { section_exist = function(_, sec)
                assert(sec == CELL, "wrong section probe")
                return self.defined
            end },
            level = { object_by_id = function(id) return self.online[id] end },
            alife_release_id = function(id)
                local item = self.online[id]
                if self.iterating or not item or item.value ~= 0 or item.owner ~= self.actor then self.unsafe = true end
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
    function w:take(space, expected, kind, ...)
        local got, selected = self.api.take_charge(self.actor, space, ...)
        assert(got == expected and selected == kind, ("space %s: expected %s/%s, got %s/%s"):format(
            tostring(space), expected, tostring(kind), tostring(got), tostring(selected)))
        assert(not self.unsafe, "mutated during enumeration, wrote a stale/foreign item, or released a nonempty item")
    end
    w:reload_module()
    return w
end

test("select from the merged section even without items; only an explicit false selects Gauss", function()
    local w = world(true)
    assert(w.api.CAPACITY == CAP and w.api.GAUSS_ROUND == SHOT and w.api.take_rounds == nil)
    assert(w.api.fuel_kind() == "military" and w.scans == 0)
    w:take(CAP, 0, "military")
    w.defined = false
    w:take(CAP, 0, "gauss")
    local box, cell = w:add(1, GOOD, 8), w:add(2, CELL, 0.5)
    local merged = w.api.ini_sys
    w.api.ini_sys = nil
    w:take(CAP, 0, nil)
    w.api.system_ini = function() error("not ready") end
    w:take(CAP, 0, nil)
    w.api.system_ini = function() return merged end
    assert(w.api.fuel_kind() == "gauss")
    w.api.ini_sys = { section_exist = function() error("unavailable") end }
    w:take(CAP, 0, nil) -- don't turn a failing merged probe into stock Gauss
    w.api.ini_sys = merged
    for _, value in ipairs({ 0, 1, "false" }) do
        w.defined = value
        w:take(CAP, 0, nil)
    end
    w.defined = nil
    w:take(CAP, 0, nil)
    assert(w.scans == 2 and box.reads + cell.reads == 0)
    w.defined = true
    w:take(CAP, 5000, "military", "gauss") -- stale UI selection cannot force the fallback
    w:take(CAP, 0, "military")
    assert(box.reads == 0 and box.value == 8)
    local spare = w:add(3, CELL, 1)
    w.defined = false
    w:take(SHOT, SHOT, "gauss", "military")
    assert(spare.reads == 0 and box.value == 7)
end)

test("exact loose sections only; no lookalikes, suits, nested, foreign, or unowned fuel", function()
    for _, defined in ipairs({ true, false }) do
        local w = world(defined)
        for id, sec in ipairs({ "ammo_gauss_cardan", "ammo_gauss_fake", "ammo_batteries_ccell", "batteries_dead",
            "batteries_ccell", "batteries_ccell_empty", "batteries_aa", "exo_power_supply_military", "af_dummy_battery",
            "military_exo_outfit", "wpn_gauss", "mag_gauss" }) do
            w:add(id, sec, 1)
        end
        for i, sec in ipairs({ CELL, GOOD }) do
            w:add(20 + i, sec, 1).owner = w.online[10]
            w:add(30 + i, sec, 1).owner = { id = function() return 77 end }
            w:add(40 + i, sec, 1).owner = nil
        end
        w:take(CAP, 0, defined and "military" or "gauss")
        for _, item in pairs(w.online) do assert(item.reads == 0 and item.writes == 0) end
        assert(#w.releases == 0)
    end
end)

test("passing a trade partner as the inventory owner cannot debit their own fuel", function()
    for _, defined in ipairs({ true, false }) do
        local w = world(defined)
        local partner = { id = function() return 77 end, iterate_inventory = w.actor.iterate_inventory }
        local item = w:add(1, defined and CELL or GOOD, 1)
        item.owner = partner
        local n, kind = w.api.take_charge(partner, CAP)
        assert(n == 0 and kind == (defined and "military" or "gauss"))
        assert(w.scans == 0 and item.reads == 0 and item.writes == 0 and #w.releases == 0)
    end
end)

test("combine partial military cells, keep the positive remainder and ignore carried Gauss", function()
    local w = world(true)
    local gauss, a, b = w:add(1, DAMAGED, 8), w:add(2, CELL, 0.27), w:add(3, CELL, 0.5400000214576721)
    w:take(6001, 6001, "military")
    assert(gauss.reads == 0 and a.value == 0 and b.value == 2099 / CAP)
    assert(#w.releases == 1 and w.releases[1] == 2 and w.online[3] == b)
    w:take(CAP, 2099, "military")
    w:take(CAP, 0, "military")
    assert(w.releases[2] == 3 and gauss.value == 8 and gauss.writes == 0)
end)

test("round native condition to the nearest unit; invalid, zero and sub-unit dust cannot pay", function()
    for _, t in ipairs({ {1, CAP}, {0.5400000214576721, 5400}, {0.123451, 1235}, {0.123449, 1234},
        {0.000051, 1}, {0.000049, 0}, {0, 0}, {-0.01, 0}, {1.01, 0}, {math.huge, 0}, {0/0, 0}, {"1", 0}, {nil, 0} }) do
        local w = world(true)
        local cell = w:add(1, CELL, t[1])
        w:take(CAP, t[2], "military")
        if t[2] == 0 then assert(w.online[1] == cell and cell.writes == 0 and #w.releases == 0)
        else assert(cell.value == 0 and w.releases[1] == 1) end
    end
end)

test("one-unit top-offs survive native float write/read-back without minting charge", function()
    local function f32(n)
        if string.pack then return (string.unpack("f", string.pack("f", n))) end
        return tonumber(require("ffi").new("float[1]", n)[0]) -- LuaJIT
    end
    local w = world(true)
    local cell = w:add(1, CELL, f32(0.54))
    cell.on_set = function(self, n) self.value = f32(self.value + f32(f32(n) - self.value)) end
    for i = 1, 7 do
        w:take(1.99, 1, "military")
        assert(math.abs(cell.value - (5400 - i) / CAP) < 1e-7 and w.online[1] == cell)
    end
    w:take(CAP, 5393, "military")
    w:take(CAP, 0, "military")
    assert(cell.writes == 8 and #w.releases == 1)
end)

test("a refused write with half-unit float noise earns nothing; a tiny positive residual is never released", function()
    local w = world(true)
    local noisy = w:add(1, CELL, 0.000150000005)
    noisy.condition = function(self)
        self.reads = self.reads + 1
        return self.reads % 2 == 1 and self.value or 0.000149999995
    end
    noisy.on_set = function() return true end
    w:take(1, 0, "military")
    w:take(1, 0, "military")
    local cell = w:add(2, CELL, 0.25)
    cell.on_set = function(self) self.value = 0.00000002 end
    w:take(CAP, 2500, "military")
    w:take(CAP, 0, "military")
    assert(cell.writes == 1 and cell.value > 0 and w.online[2] == cell and #w.releases == 0)
end)

test("fallback debits only whole shots that fit, including odd boxes and odd space", function()
    for _, t in ipairs({ {8, CAP, 8}, {8, 3 * SHOT + 111, 3}, {3, 2 * SHOT, 2}, {1, CAP, 1},
        {5, 2.75 * SHOT, 2}, {8, SHOT - 1, 0}, {0, CAP, 0} }) do
        local before, space, debit = t[1], t[2], t[3]
        local w = world(false)
        local box = w:add(41, GOOD, before)
        w:take(space, debit * SHOT, "gauss")
        assert(box.value == before - debit)
        local exhausted = before > 0 and debit == before
        assert(#w.releases == (exhausted and 1 or 0) and (w.online[41] == nil) == exhausted)
        if space < SHOT then assert(w.scans == 0 and box.writes == 0) end
    end
end)

test("fallback spends damaged then old then good, regardless of inventory order", function()
    local w = world(false)
    local good, old = w:add(41, GOOD, 8), w:add(42, OLD, 4)
    local a, b = w:add(43, DAMAGED, 1), w:add(44, DAMAGED, 2)
    w:take(5 * SHOT, 5 * SHOT, "gauss")
    assert(a.value == 0 and b.value == 0 and #w.releases == 2)
    assert(old.value == 2 and good.value == 8 and good.writes == 0)
end)

-- Exercise the same transaction failures using real condition fractions or actual ammo counts.
for _, mode in ipairs({ { "military", CELL, CELL, CELL, 1/8 }, { "gauss", DAMAGED, OLD, GOOD, 1 } }) do
    local kind, poor, old, good, scale = (table.unpack or unpack)(mode)
    local function fixture() return world(kind == "military") end

    test(kind .. ": re-resolve ID, section, ownership and current balance after enumeration", function()
        local w = fixture()
        local gone, moved, changed = w:add(1, old, 8 * scale), w:add(2, old, 8 * scale), w:add(3, old, 8 * scale)
        local wrong, live = w:add(4, old, 8 * scale), w:add(5, old, 8 * scale)
        w.after_scan = function()
            w.online[1] = nil
            moved.owner = { id = function() return 99 end }
            changed.sec = GOOD -- even another valid Gauss grade isn't the collected section
            wrong.key, live.value = 70, 3 * scale
        end
        w:take(CAP, 3 * SHOT, kind)
        assert(gone.writes + moved.writes + changed.writes + wrong.writes == 0)
        assert(#w.releases == 1 and w.releases[1] == 5)
    end)

    test(kind .. ": deferred release cannot pay twice across clicks/reload; recycled IDs still work", function()
        local w = fixture()
        local item = w:add(8, good, 3 * scale)
        w.ids[#w.ids + 1] = 8
        w.on_release = function() return true end
        w:take(CAP, 3 * SHOT, kind)
        assert(w.online[8] == item and item.value == 0)
        w:take(CAP, 0, kind)
        w:reload_module()
        w:take(CAP, 0, kind)
        assert(#w.releases == 1 and item.writes == 1)
        w.online[8] = nil
        local new = w:add(8, good, 4 * scale)
        w:take(3 * SHOT, 3 * SHOT, kind)
        assert(new.value == scale and #w.releases == 1)
    end)

    test(kind .. ": failed cleanup does not undo a verified zero or pay twice", function()
        for _, failure in ipairs({ function() return false end, function() error("release failed") end }) do
            local w = fixture()
            local item = w:add(1, old, scale)
            w.on_release = failure
            w:take(CAP, SHOT, kind)
            w:take(CAP, 0, kind)
            assert(item.value == 0 and item.writes == 1 and #w.releases == 1)
        end
    end)

    test(kind .. ": read-back decides credit for no-op, partial, and throwing setters", function()
        local w = fixture()
        local refused, clamped, written = w:add(1, poor, 2 * scale), w:add(2, old, 3 * scale), w:add(3, good, 5 * scale)
        refused.on_set = function() return true end
        clamped.on_set = function(self, n) self.value = math.max(n, scale) end
        written.on_set = function(self, n) self.value = n; error("error after write") end
        table.insert(w.ids, 3, 2)
        w:take(5 * SHOT, 5 * SHOT, kind)
        assert(refused.value == 2 * scale and clamped.value == scale and clamped.writes == 1 and written.value == 2 * scale)
        assert(#w.releases == 0)
    end)

    test(kind .. ": unknown debit stops the batch with only earlier verified credit", function()
        for _, fault in ipairs({ "unreadable", "overdrawn", "increased", "moved" }) do
            local w = fixture()
            local first, uncertain, spare = w:add(1, poor, scale), w:add(2, old, 6 * scale), w:add(3, good, 8 * scale)
            uncertain.on_set = function(self, n)
                self.value = n
                if fault == "unreadable" then
                    self.condition, self.ammo_get_count = nil, nil
                elseif fault == "overdrawn" then self.value = n - scale
                elseif fault == "increased" then self.value = 7 * scale
                else self.owner = nil end
            end
            w:take(4 * SHOT, SHOT, kind)
            assert(first.value == 0 and uncertain.writes == 1 and spare.writes == 0 and #w.releases == 1)
        end
    end)

    test(kind .. ": missing actor or no usable space cannot debit", function()
        local w = fixture()
        local item = w:add(1, good, 8 * scale)
        for _, space in ipairs({ 0, -1, 0.75, false, "8", math.huge, 0/0 }) do w:take(space, 0, kind) end
        w:take(nil, 0, kind)
        local n, selected = w.api.take_charge(nil, CAP)
        assert(n == 0 and selected == kind and item.writes == 0 and w.scans == 0)
    end)
end

print(("%d station fuel tests passed"):format(tests))
