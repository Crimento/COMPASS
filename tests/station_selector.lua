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
local rounds = { [101] = 8, [607] = 0, [307] = 0 }
local carried = 0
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
        if rounds[source] ~= nil then return { rounds = rounds[source], capacity = 8, trip_cost = 2 } end
    end,
    recharge_station = function(source)
        record("recharge", source)
        local added = math.min(carried, 8 - rounds[source])
        rounds[source], carried = rounds[source] + added, carried - added
        return added > 0
    end,
    teleport_to_station = function(source, dest)
        record("teleport", source, dest)
        for _, id in ipairs(targets[source]) do
            if id == dest and rounds[source] >= 2 then
                rounds[source] = rounds[source] - 2
                return true
            end
        end
        return false
    end,
    is_home_station = function(id) return id == home end,
    set_home_station = function(id) home = id; record("home", id); return true end,
}
local translations = { st_compass_home_tag = "[Home]", st_compass_source_power = "Charge %g%% / trips %d" }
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
        if id == 607 then
            assert(region.color == argb(255, 255, 170, 70), "calibrating region lost its color")
            assert(row.children["destination_row:chance"].text == "25%", "risk display changed")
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
local function power_state(percent, trips)
    local text = percent and ("Charge %s / trips %d"):format(percent, trips) or ""
    assert(dialog.source_power.shown == (percent ~= nil) and dialog.source_power.text == text,
        "wrong source charge/trip readout: " .. tostring(dialog.source_power.text))
    assert(dialog.btn_recharge.enabled == (percent ~= nil and percent ~= "100%"), "wrong recharge availability")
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
power_state("100%", 4)
travel(5, 101, 607) -- receiver has zero rounds
-- Late events on the now hidden selector must not spend more rounds or change Home.
dialog.callbacks[fifth]()
dialog.callbacks[dialog.btn_recharge.name]()
dialog.callbacks[dialog.btn_home.name]()
expect()

open(607)
power_state("0%", 0)
assert(dialog.status.text == "st_compass_news_low_charge", "disabled departures need an explanation")
-- Events for a removed slot or a visible but disabled one must be inert.
dialog.callbacks[fifth]()
dialog.callbacks[row_button(1).name]()
expect()
set_home(607)
carried = 1
top_up(607)
power_state("12.5%", 0)
check_rows(targets[607])
home_state(true)
carried = 4
top_up(607)
power_state("62.5%", 2)
rounds[607] = 4 -- changed since the last render; even a no-ammo recharge must refresh
top_up(607)
power_state("50%", 2)
travel(1, 607, 503)
open(607)
power_state("25%", 1)
travel(2, 607, 203)

local pinned = {607, 203, 307, 409, 503}
open(101, pinned)
power_state("75%", 3)
travel(1, 101, 607)
open(101, pinned)
power_state("50%", 2)
set_home(101)
check_rows(targets[101]) -- same open dialog; former home is unmarked and back in slot five
travel(5, 101, 607)

open(101)
power_state("25%", 1)
table.remove(targets[101], 5) -- backend now denies this still-enabled button
click(row_button(5))
expect("teleport", 101, 607)
assert(dialog:IsShown(), "denied travel closed the selector")
check_rows(targets[101])
power_state("25%", 1)
dialog.callbacks[fifth]()
expect()
travel(1, 101, 203)
open(101)
power_state("0%", 0) -- four accepted departures since full
click(dialog.btn_close)
expect("hide", "unregister", "UICompassStation")

open(307)
power_state("0%", 0)
assert(dialog.status.text == "st_compass_no_destinations")
set_home(307)
carried = 8
top_up(307) -- Home and recharge work even with no other stations
power_state("100%", 4)
assert(registrations == first_count, "reopening or refreshing added dialog callbacks")
click(dialog.btn_close)
expect("hide", "unregister", "UICompassStation")

targets[307] = {101, 203, 409, 503, 607, 701, 809, 907, 1009}
open(307)
rounds[307] = 1 -- a late click on what was an enabled ninth row
click(row_button(9))
expect()
assert(dialog:IsShown())
power_state("12.5%", 0)
check_rows(targets[307])
rounds[307] = 8 -- likewise, a stale top-up click must not load a full station
click(dialog.btn_recharge)
expect()
power_state("100%", 4)
rounds[307] = 2 -- an event for the disabled button can refresh, but must not load
dialog.callbacks[dialog.btn_recharge.name]()
expect()
power_state("25%", 1)
travel(9, 307, 1009)

rounds[101] = nil
open(101, {307, 203, 409, 503})
power_state(nil, 0)
assert(dialog.status.text == "st_compass_source_unavailable", "missing source looked usable")
click(dialog.btn_close)
expect("hide", "unregister", "UICompassStation")
print("station_selector: OK")
