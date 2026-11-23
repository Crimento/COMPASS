-- luajit tests/guiding_wheel.lua [path/to/haru_arm.script path/to/haru_quick_action_wheel_mcm.script]
-- No game required. The optional pair also exercises the installed wheel's actual tab, save and input code.
local overlay = "optional/quick-action-wheel/gamedata/scripts/compass_guiding_qaw.script"
local DEVICE, CLASS = "itm_guiding_compass", "QCompassGuidingWheelOption"
local UI = "UIHaruQAW"
local function noop() end
local function run(path, ns) setfenv(assert(loadfile(path)), ns)() end

-- Just the X-Ray script namespace, Lua class declaration and super constructor conventions.
local function namespace(globals)
    local ns = setmetatable({ _G = globals }, { __index = globals })
    function ns.class(name)
        assert(not rawget(ns, name), "class redeclared: " .. name)
        local proto, mt = {}, {}
        ns[name] = setmetatable(proto, mt)
        function proto.construct(obj, ...)
            local previous = ns.super
            ns.super = function(...) mt.__index.construct(obj, ...) end
            proto.__init(obj, ...)
            ns.super = previous
        end
        function mt.__call(_, ...)
            local obj = setmetatable({}, { __index = proto })
            proto.construct(obj, ...)
            return obj
        end
        return function(base) mt.__index = base end
    end
    return ns
end

local function world()
    local g = setmetatable({}, { __index = _G })
    local w = { online = {}, alive = true, calls = {}, closes = 0, accept = true }
    local actor = { id = function() return 0 end, alive = function() return w.alive end,
        object = function(_, sec) assert(sec == DEVICE); return w.carried end }
    function w:give(id)
        local obj = { sec = DEVICE, owner = actor, id = function() return id end,
            section = function(i) return i.sec end, parent = function(i) return i.owner end }
        self.carried, self.online[id] = obj, obj
        return obj
    end
    g.db, g.level = { actor = actor }, { object_by_id = function(id) return w.online[id] end }
    -- Anomaly's named Check_UI returns membership, not the GUI or its native visibility.
    local uis = {}
    function g.Register_UI(name, path, instance) uis[name] = {path = path, instance = instance} end
    function g.Check_UI(name)
        if name then return uis[name] ~= nil end
        return next(uis) ~= nil
    end
    function g.Unregister_UI(name)
        if not uis[name] then return end
        uis[name] = nil
        if name == UI and w.on_close then w.on_close() end -- synchronous GUI_on_hide
    end
    g.compass_guiding = { recall_from_wheel = function(obj)
        assert(not uis[UI] and not w.input_owned, "core called before wheel released input")
        w.calls[#w.calls+1] = obj
        return w.accept
    end }
    local ns = namespace(g)
    run(overlay, ns)
    return g, w, ns
end

local function fixture(g)
    local q = namespace(g)
    q.class "ItemWheelOption"
    function q.ItemWheelOption:__init(_, parent, sec) self.parent, self.section = parent, sec end
    function q.ItemWheelOption:GetCellItem() return self.item_cont.cell[1] end
    function q.ItemWheelOption.GetTabParams(_, sec) return {sec} end
    function q.ItemWheelOption:OnRightClick() self.parent.removed = self.idx end
    q.class "TabManager"
    function q.TabManager:__init() self:InitClasses() end
    function q.TabManager:InitClasses() self.classes = { existing = true } end
    g.haru_quick_action_wheel_mcm = q
    return q
end

local function make_gui(w, q)
    local gui = { shown = false, options = {}, IsShown = function(self) return self.shown end,
        ShowDialog = function(self) self.shown, w.input_owned = true, true end,
        HideDialog = function(self)
            if not w.delay_hide then self.shown = false end
            w.input_owned, w.closes = false, w.closes + 1
        end,
        Close = function(self) self:HideDialog(); q.Unregister_UI(UI) end }
    w.gui, q.GUI = gui, gui
    return gui
end

local function open_option(w, q, class, args)
    local gui = q.GUI or make_gui(w, q)
    assert(not gui:IsShown())
    local opt = class({ReadAttribute = function() return "0" end}, gui, unpack(args))
    gui.options[1], opt.idx = opt, 1
    opt.item_cont = {cell = {{Colorize = function(_, color) w.color = color end}}}
    gui:ShowDialog(true)
    q.Register_UI(UI, "haru_quick_action_wheel_mcm")
    return opt
end

-- Absent or incompatible wheel: no callbacks, polling, changes to input, or dependency in the base mod.
do
    local g, _, ns = world()
    ns.on_game_start()
    g.haru_quick_action_wheel_mcm = { TabManager = {} }
    ns.on_game_start()
    local q = fixture(g); local init = q.TabManager.InitClasses
    q.ItemWheelOption.GetTabParams = nil
    ns.on_game_start()
    assert(q.TabManager.InitClasses == init and not ns[CLASS])
end

for _, wheel_first in ipairs({false, true}) do
    local g, w, ns = world()
    local q = fixture(g)
    if wheel_first then q.TAB_MANAGER = q.TabManager() end
    ns.on_game_start()
    local hook = q.TabManager.InitClasses
    ns.on_game_start(); assert(q.TabManager.InitClasses == hook)
    q.TAB_MANAGER = q.TAB_MANAGER or q.TabManager()
    local options = q.TAB_MANAGER.classes
    local class = assert(options[CLASS]); assert(options.existing)
    assert(class.CanAddToTab(nil, DEVICE) and not class.CanAddToTab(nil, "af_compass"))
    assert(not class.is_obj and class.OnRightClick == q.ItemWheelOption.OnRightClick)
    local first = w:give(7)
    local saved = {class = CLASS, args = class.GetTabParams(first, DEVICE)}
    assert(#saved.args == 1 and saved.args[1] == DEVICE) -- no captured object or original ID in the constructor args
    q.TAB_MANAGER = q.TabManager() -- restore validates saved class immediately, before any update
    assert(q.TAB_MANAGER.classes[saved.class] == class and q.TAB_MANAGER.classes.existing)
    local function open() return open_option(w, q, class, saved.args) end
    local opt = open()
    local function unavailable()
        local n = w.closes; opt:Update(); assert(w.color == "hide")
        assert(opt:OnClick() == false and w.closes == n and #w.calls == 0)
    end
    w.carried = nil; unavailable(); w.carried = first
    first.owner = {id = function() return 42 end}; unavailable(); first.owner = g.db.actor
    first.sec = "af_compass"; unavailable(); first.sec = DEVICE
    w.online[7] = nil; unavailable(); w.online[7] = first
    w.alive = false; unavailable(); w.alive = true
    local core = g.compass_guiding; g.compass_guiding = {}; unavailable()
    assert(not class.CanAddToTab(nil, DEVICE)); g.compass_guiding = core
    opt.section = "medkit"; unavailable(); opt.section = DEVICE
    local fresh = w:give(8); opt:Update(); assert(w.color == "def" and #w.calls == 0)
    w.gui.options = {}; assert(not opt:OnClick() and w.closes == 0) -- tab changed / pin removed
    w.gui.options = {opt}; q.GUI = nil; assert(not opt:OnClick() and w.closes == 0); q.GUI = w.gui
    w.on_close = function() w.online[8] = nil; w:give(9) end
    assert(not opt:OnClick() and w.closes == 1 and #w.calls == 0) -- never substitute the spare mid-click
    w.online[8], w.carried = fresh, fresh
    local actor, reopened = g.db.actor, nil
    for _, interrupt in ipairs({
        function() g.db.actor = setmetatable({}, {__index = actor}) end, -- same actor ID, different world
        function() g.compass_guiding = nil end,
        function() fresh.sec = "af_compass" end,
        function() fresh.owner = nil end,
        function() reopened = open() end, -- GUI_on_hide reopened the same GUI with fresh options
    }) do
        w.on_close, opt = interrupt, open()
        local n = w.closes
        assert(not opt:OnClick() and w.closes == n + 1 and #w.calls == 0)
        g.db.actor, g.compass_guiding = actor, core
        fresh.sec, fresh.owner = DEVICE, actor
    end
    local n = w.closes
    assert(not opt:OnClick() and w.closes == n and g.Check_UI(UI)) -- old option of the reopened GUI
    w.on_close, opt, w.delay_hide = nil, reopened, true
    g.Register_UI("Other", "unrelated_ui") -- only the wheel's registration matters
    assert(opt:OnClick() == true and #w.calls == 1 and w.calls[1] == fresh,
        "unregistered wheel with delayed IsShown lost the pinned recall")
    assert(w.gui:IsShown() and not g.Check_UI(UI) and w.closes == n + 1)
    assert(not opt:OnClick() and #w.calls == 1 and w.closes == n + 1) -- stale input before native hide
    w.gui.shown, w.delay_hide = false, false
    opt, w.accept = open(), false
    assert(opt:OnClick() == false and #w.calls == 2 and not w.gui.shown) -- no alternate action on denial

    opt = open()
    w.on_close = function() q.GUI = nil end -- wheel destroyed during Close
    assert(not opt:OnClick() and #w.calls == 2)
    q.GUI, w.on_close = w.gui, nil
    opt = open()
    local close = w.gui.Close
    w.gui.Close = noop -- true close failure
    assert(not opt:OnClick() and g.Check_UI(UI) and w.gui:IsShown() and #w.calls == 2)
    w.gui.Close = w.gui.HideDialog -- hidden but still registered
    assert(not opt:OnClick() and g.Check_UI(UI) and not w.gui:IsShown() and #w.calls == 2)
    w.gui.Close = close; g.Unregister_UI(UI)

    -- Without a registry query, require the old positive evidence of a native hide.
    g.Check_UI, w.accept, w.delay_hide = nil, true, true
    assert(not open():OnClick() and #w.calls == 2)
    w.gui.shown, w.delay_hide = false, false
    assert(open():OnClick() and #w.calls == 3 and w.calls[3] == fresh)
end

if arg[1] or arg[2] then
    assert(arg[1] and arg[2], "pass both haru_arm.script and the winning wheel .script")
    local g, w, ns = world()
    local arm, q = namespace(g), namespace(g)
    g.haru_arm, g.haru_quick_action_wheel_mcm = arm, q
    g.GetARGB, g.CScriptXmlInit, g.sound_object = noop, function() return {ParseFile = noop, ReadAttribute = function() return "0" end} end, noop
    g.ui_mcm, g.game = {}, {translate_string = function(s) return s end}
    g.script_name = function() return "haru_quick_action_wheel_mcm" end
    g.CUIScriptWnd = { OnKeyboard = function() return false end }
    g.DIK_keys = {DIK_B = 48, DIK_ESCAPE = 1, MOUSE_1 = 337, MOUSE_2 = 338}
    for i = 0, 9 do g.DIK_keys["DIK_" .. i] = 10+i end
    g.ui_events, g.dik_to_bind = {WINDOW_KEY_PRESSED = 1}, function() return -1 end
    g.dup_table = function(t) local out = {}; for k,v in pairs(t) do out[k]=v end; return out end
    g.invert_table = function(t) local out = {}; for k,v in pairs(t) do out[v]=k end; return out end
    g.is_empty = function(t) return next(t) == nil end; g.is_not_empty = function(t) return next(t) ~= nil end
    g.IsWeapon, g.IsItem, g.SCANNED_SLOTS = noop, noop, {}
    g.ini_sys = {r_float_ex = function() return -1 end, section_exist = function(s, sec) return sec == DEVICE end}
    g.ui_debug_main, g.utils_item = {get_spawn_table = function() return {} end}, {}
    g.RegisterScriptCallback = noop
    run(arg[1], arm); run(arg[2], q)
    ns.on_game_start(); q.TAB_MANAGER = q.TabManager(); q.MCM_SETTINGS.tab_slot = 10
    local tab, item, add = q.TAB_MANAGER, w:give(11), q.add_to_qaw_functor
    tab.current_tab = 2; assert(not add[2](item, "actor_bag", "inventory"), "dynamic Devices tab accepted pin")
    tab.current_tab = 1; assert(add[2](item, "actor_bag", "inventory")); add[5](item); add[5](item)
    assert(#tab.tabs[1] == 1 and tab.tabs[1][1].class == CLASS)
    local save = {}; tab:save_state(save)
    q.TAB_MANAGER = q.TabManager(); q.TAB_MANAGER:load_state(save)
    assert(q.TAB_MANAGER.tabs[1][1], "real QAW pruned saved pin")
    local gui = setmetatable(make_gui(w, q), {__index = arm.UIAdvancedRadialMenu})
    -- Run the real open, option rebuild, keyboard and close paths without rendering.
    q.InitEx = function() return {GetWndPos = function() return {x=0,y=0} end, GetWidth = function() return 0 end,
        SetWndPos = noop, SetText = noop, Show = noop, SetTextureColor = noop} end
    g.vector2 = function() return {set = noop} end
    g.hide_hud_inventory, g._GUIs_keyfree = noop, {}
    q.patch_GUI(gui); gui.DrawOptions, gui.ResetUI = noop, noop
    q.MCM_SETTINGS.hold, g.key_state = true, function() return 0 end
    local function open()
        q.open_radial_menu(); assert(gui.shown and g.Check_UI(UI))
        gui.hovered_idx = 1
    end
    open(); gui:OnKeyboard(g.DIK_keys.MOUSE_1, 2); assert(#w.calls == 0 and gui.shown) -- release is not selection
    gui:UpdateCallback(); assert(not gui.shown and not g.Check_UI(UI) and #w.calls == 0) -- let go of wheel key
    open(); gui:OnKeyboard(g.DIK_keys.DIK_ESCAPE, 1); assert(not gui.shown and #w.calls == 0)
    open(); w.delay_hide = true
    gui:OnKeyboard(g.DIK_keys.MOUSE_1, 1)
    assert(gui:IsShown() and not g.Check_UI(UI) and not w.input_owned and w.closes == 3)
    assert(#w.calls == 1 and w.calls[1] == item, "unregistered wheel with delayed IsShown lost the pinned recall")
    gui:OnKeyboard(g.DIK_keys.MOUSE_1, 1); assert(#w.calls == 1 and w.closes == 3) -- late press before native hide
    gui.shown, w.delay_hide = false, false
    open(); w.on_close = open -- GUI_on_hide re-registers the real wheel and rebuilds its options
    gui:OnKeyboard(g.DIK_keys.MOUSE_1, 1); assert(gui.shown and g.Check_UI(UI) and #w.calls == 1)
    w.on_close = nil
    gui:OnKeyboard(g.DIK_keys.MOUSE_2, 1) -- inherited OnRightClick
    assert(gui.shown and #w.calls == 1 and #q.TAB_MANAGER.tabs[1] == 0)
    q.TAB_MANAGER:save_state(save); q.TAB_MANAGER = q.TabManager(); q.TAB_MANAGER:load_state(save)
    assert(#q.TAB_MANAGER.tabs[1] == 0 and not q.TAB_MANAGER.tabs[1].__sections[DEVICE])
    print("Installed QAW: custom-tab add, save/restore, input, removal and reload passed")
end
print("Guiding Compass wheel tests passed")
