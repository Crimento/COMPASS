-- Run from the repository root: luajit tests/station_selector.lua
-- Widgets retain script-visible state only; no XML layout, rendering or hit testing.
local function noop() end
local function identity(x) return x end

local effects = {}
local function record(...)
    for _, v in ipairs({...}) do effects[#effects + 1] = v end
end
local function expect(...)
    local wanted = {...}
    for i = 1, math.max(#wanted, #effects) do
        if wanted[i] ~= effects[i] then
            error(("expected [%s], got [%s]"):format(table.concat(wanted, " "), table.concat(effects, " ")), 2)
        end
    end
    effects = {}
end

local function argb(a, r, g, b) return ((a * 256 + r) * 256 + g) * 256 + b end
local Widget = { TextControl = identity, TextItemControl = identity }
function Widget:SetTextColor(color) self.color = color end
function Widget:SetText(text) self.text = text end
function Widget:Show(on) self.shown = on end
function Widget:Enable(on) self.enabled = on end
local function widget(_, path, parent)
    local w = setmetatable({ path = path, parent = parent, children = {}, enabled = true }, { __index = Widget })
    if parent then parent.children[path] = w end
    return w
end
local xml = { ParseFile = noop, InitFrame = widget, InitTextWnd = widget, InitStatic = widget, Init3tButton = widget }
function xml:InitScrollView(path, parent)
    local view = widget(self, path, parent)
    view.rows = {}
    function view:Clear() self.rows = {} end
    function view:AddWindow(row, owned)
        assert(owned, "expected scroll-owned destination rows")
        self.rows[#self.rows + 1], row.parent = row, self
    end
    return view
end

local CLICK, registrations = "BUTTON_CLICKED", 0
local Window = { SetWndRect = noop, SetAutoDelete = noop }
function Window:ShowDialog() self.shown = true end
function Window:IsShown() return self.shown end
function Window:HideDialog() self.shown = false; record("hide") end
function Window:Register(button, name) button.name = name end
function Window:AddCallback(name, event, fn, owner)
    assert(event == CLICK, "unexpected event for " .. name)
    assert(not self.callbacks[name], "duplicate click callback: " .. name)
    self.callbacks[name] = function() fn(owner) end
    registrations = registrations + 1
end

local targets = { [101] = {203, 307, 409, 503, 607}, [607] = {503, 203}, [307] = {} }
local CAPACITY, TRIP_COST = 10000, 2500
local charge = { [101] = CAPACITY, [607] = 0, [307] = 0 }
local min_refill = { military = 1, gauss = 1250 }
local fuel -- the backend has not resolved the game configuration yet
local carried = { military = 0, gauss = 1250 } -- available charge units, independent of the configured fuel
local home
local backend = {
    get_destination_options = function(source)
        local options = {}
        for _, id in ipairs(assert(targets[source], "unexpected selector source")) do
            local option = { id = id, level_label = "Level " .. id, is_home = id == home,
                calibration_ready = id ~= 607, success_chance = id == 607 and 25 or 90 }
            table.insert(options, option.is_home and 1 or #options + 1, option)
        end
        return options
    end,
    get_station_power = function(source)
        if charge[source] ~= nil then
            return { charge = charge[source], capacity = CAPACITY, trip_cost = TRIP_COST, fuel = fuel, min_refill = min_refill[fuel] }
        end
    end,
    recharge_station = function(source)
        record("recharge", source)
        local step = assert(min_refill[fuel], "unexpected recharge without a known fuel")
        local added = math.floor(math.min(carried[fuel], CAPACITY - charge[source]) / step) * step
        charge[source], carried[fuel] = charge[source] + added, carried[fuel] - added
        return added > 0
    end,
    teleport_to_station = function(source, dest)
        record("teleport", source, dest)
        for _, id in ipairs(targets[source]) do
            if id == dest and charge[source] >= TRIP_COST then
                charge[source] = charge[source] - TRIP_COST
                return true
            end
        end
        return false
    end,
    is_home_station = function(id) return id == home end,
    set_home_station = function(id) home = id; record("home", id); return true end,
}
local MILITARY, GAUSS, UNAVAILABLE = "Load military battery", "Load Gauss batteries", "Recharge unavailable"
local translations = {
    st_compass_home_tag = "[Home]", st_compass_source_power = "Charge %g%% / trips %d",
    st_compass_load_military = MILITARY, st_compass_load_gauss = GAUSS, st_compass_recharge_unavailable = UNAVAILABLE,
}
local ui = setmetatable({
    compass_station = backend, GetARGB = argb,
    game = { translate_string = function(id) return translations[id] or id end },
    CScriptXmlInit = function() return xml end, Frect = function() return { set = identity } end,
    CUIScriptWnd = Window, super = noop, ui_events = { BUTTON_CLICKED = CLICK },
    Register_UI = function(name) record("register", name) end,
    Unregister_UI = function(name) record("unregister", name) end,
}, { __index = _G })
function ui.class(name)
    return function(base)
        ui[name] = setmetatable({}, { __index = base, __call = function(cls)
            local obj = setmetatable({ children = {}, callbacks = {} }, { __index = cls })
            obj:__init()
            return obj
        end })
    end
end
setfenv(assert(loadfile("gamedata/scripts/compass_station_ui.script")), ui)()

local dialog
local function home_state(current)
    local text = current and "st_compass_current_home" or "st_compass_set_home"
    local btn = dialog.btn_home
    assert(btn.text == text and btn.enabled == (not current), "wrong Home text/enabled state: expected " .. text)
end
local function check_rows(ids)
    local rows = dialog.scroll.rows
    local visible = #ids > 0
    assert(dialog.scroll.shown == visible and dialog.scroll.enabled == visible, "wrong list visibility/scroll access")
    for _, header in pairs(dialog.header_labels) do assert(header.shown == visible, "wrong header visibility") end
    assert(#rows == #ids, ("expected %d scroll rows, got %d"):format(#ids, #rows))
    for i, id in ipairs(ids) do
        local row = rows[i]
        local region = row.children["destination_row:region"]
        local suffix = id == home and " %c[255,90,220,120][Home]" or ""
        assert(row.path == "destination_row" and region.text == "Level " .. id .. suffix,
            "wrong destination or tag in slot " .. i)
        local chance = row.children["destination_row:chance"]
        assert(chance.shown and chance.text == (id == 607 and "25%" or "90%"), "wrong chance in slot " .. i)
        if id == 607 then
            assert(region.color == argb(255, 255, 170, 70), "calibrating region lost its color")
        end
    end
end
local function open(source, ordered_ids)
    ui.start_dialog(source)
    dialog = dialog or ui.GUI
    assert(ui.GUI == dialog and dialog:IsShown(), "expected the same open dialog")
    expect("register", "UICompassStation")
    check_rows(ordered_ids or targets[source])
    home_state(home == source)
end
local function click(button)
    local name = assert(button.name, "unregistered button")
    local w = button
    while w do
        assert(w.shown ~= false and w.enabled ~= false, "inactive button: " .. name)
        w = w.parent
    end
    assert(dialog.callbacks[name], "missing callback: " .. name)()
end
local function row_button(i) return dialog.scroll.rows[i].children["destination_row:button"] end
local function power_state(percent, trips, label, refill_enabled)
    local text = percent and ("Charge %s / trips %d"):format(percent, trips) or ""
    assert(dialog.source_power.shown == (percent ~= nil) and dialog.source_power.text == text,
        "wrong source charge/trip readout: " .. tostring(dialog.source_power.text))
    assert(dialog.btn_recharge.text == label, "wrong recharge label: " .. tostring(dialog.btn_recharge.text))
    assert(dialog.btn_recharge.enabled == refill_enabled, "wrong recharge availability for " .. label)
    for i = 1, #dialog.scroll.rows do
        assert(row_button(i).enabled == (trips > 0), "wrong departure availability in slot " .. i)
    end
end
local function top_up(source)
    click(dialog.btn_recharge)
    expect("recharge", source)
    assert(dialog:IsShown(), "recharge closed the selector")
end
local function travel(slot, source, dest)
    click(row_button(slot))
    expect("teleport", source, dest, "hide", "unregister", "UICompassStation")
    assert(not dialog:IsShown(), "travel left the dialog open")
end
local function set_home(source)
    click(dialog.btn_home)
    expect("home", source)
    assert(home == source and dialog:IsShown(), "Home must set the source without closing")
    home_state(true)
end

open(101)
local first_count, fifth = registrations, row_button(5).name
power_state("100%", 4, UNAVAILABLE, false)
assert(dialog.status.text == "st_compass_select_destination", "unknown fuel must not block a charged source")
travel(5, 101, 607) -- fuel unresolved; no charge needed at the receiver
-- Late events on the now hidden selector must not spend charge or change Home.
dialog.callbacks[fifth]()
dialog.callbacks[dialog.btn_recharge.name]()
dialog.callbacks[dialog.btn_home.name]()
expect()

open(607)
power_state("0%", 0, UNAVAILABLE, false)
assert(dialog.status.text == "st_compass_news_low_charge", "disabled departures need an explanation")
-- Events for a removed slot or a visible but disabled one must be inert.
dialog.callbacks[fifth]()
dialog.callbacks[row_button(1).name]()
expect()
set_home(607)
fuel = "military"
dialog.callbacks[dialog.btn_recharge.name]() -- previously disabled: refresh, do not load
expect()
power_state("0%", 0, MILITARY, true)
carried.military = 1234
top_up(607)
power_state("12.34%", 0, MILITARY, true)
check_rows(targets[607])
home_state(true)
carried.military = 5000
top_up(607)
power_state("62.34%", 2, MILITARY, true)
charge[607] = 5000 -- only Gauss remains in inventory; a denied military recharge must still refresh
top_up(607)
power_state("50%", 2, MILITARY, true)
travel(1, 607, 503)
open(607)
power_state("25%", 1, MILITARY, true)
travel(2, 607, 203)

local pinned = {607, 203, 307, 409, 503}
open(101, pinned)
power_state("75%", 3, MILITARY, true)
travel(1, 101, 607)
open(101, pinned)
power_state("50%", 2, MILITARY, true)
set_home(101)
check_rows(targets[101]) -- same open dialog; former home is unmarked and back in slot five
travel(5, 101, 607)

open(101)
power_state("25%", 1, MILITARY, true)
table.remove(targets[101], 5) -- backend now denies this still-enabled button
click(row_button(5))
expect("teleport", 101, 607)
assert(dialog:IsShown(), "denied travel closed the selector")
check_rows(targets[101])
power_state("25%", 1, MILITARY, true)
dialog.callbacks[fifth]()
expect()
travel(1, 101, 203)
open(101)
power_state("0%", 0, MILITARY, true) -- four accepted departures since full
click(dialog.btn_close)
expect("hide", "unregister", "UICompassStation")

open(307)
power_state("0%", 0, MILITARY, true)
assert(dialog.status.text == "st_compass_no_destinations")
set_home(307)
carried.military = CAPACITY
top_up(307) -- Home and recharge work even with no other stations
power_state("100%", 4, MILITARY, false)
assert(registrations == first_count, "reopening or refreshing added dialog callbacks")
click(dialog.btn_close)
expect("hide", "unregister", "UICompassStation")

targets[307] = {101, 203, 409, 503, 607, 701, 809, 907, 1009}
open(307)
charge[307] = 2499 -- a late click on what was an enabled ninth row
click(row_button(9))
expect()
assert(dialog:IsShown())
power_state("24.99%", 0, MILITARY, true)
check_rows(targets[307])
charge[307] = CAPACITY -- likewise, a stale top-up click must not load a full station
click(dialog.btn_recharge)
expect()
power_state("100%", 4, MILITARY, false)
charge[307], carried.military = 9999, 1 -- a disabled button can refresh, but must not load
dialog.callbacks[dialog.btn_recharge.name]()
expect()
power_state("99.99%", 3, MILITARY, true)
top_up(307)
power_state("100%", 4, MILITARY, false)
travel(9, 307, 1009)

open(307)
power_state("75%", 3, MILITARY, true)
fuel = "gauss" -- backend reports that the military section is absent
click(dialog.btn_recharge) -- a stale military action must not spend a Gauss round
expect()
power_state("75%", 3, GAUSS, true)
charge[307] = 8751 -- less room than one Gauss round since the last render
click(dialog.btn_recharge)
expect()
power_state("87.51%", 3, GAUSS, false)
charge[307] = 8750
dialog.callbacks[dialog.btn_recharge.name]()
expect()
power_state("87.5%", 3, GAUSS, true)
fuel = nil -- unreadable configuration is not the Gauss fallback
click(dialog.btn_recharge)
expect()
power_state("87.5%", 3, UNAVAILABLE, false)
fuel = "gauss"
dialog.callbacks[dialog.btn_recharge.name]()
expect()
power_state("87.5%", 3, GAUSS, true)
top_up(307)
power_state("100%", 4, GAUSS, false)
click(dialog.btn_close)
expect("hide", "unregister", "UICompassStation")

charge[101] = nil
open(101, {307, 203, 409, 503})
power_state(nil, 0, UNAVAILABLE, false)
assert(dialog.status.text == "st_compass_source_unavailable", "missing source looked usable")
click(dialog.btn_close)
expect("hide", "unregister", "UICompassStation")
print("station_selector: OK")
