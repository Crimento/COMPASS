-- luajit tests/guiding_icons.lua [path/to/aaa_rax_icon_override_mcm.script]
-- With the optional argument, run the installed framework itself against memory-only engine fixtures.
local overlay = "optional/hd-inventory-icons-framework/gamedata/scripts/compass_guiding_hd_icons.script"
local SOURCE, TARGET, STATION = "af_compass", "itm_guiding_compass", "itm_compass_station"
local stock = [[ui\ui_icon_equipment]]
local function noop() end
local function script(path, globals)
    local ns = setmetatable({ _G = globals }, { __index = globals })
    setfenv(assert(loadfile(path)), ns)()
    return ns
end
local function icon(texture, x, y, w, h, scale)
    return { icons_texture = texture, inv_grid_x = x, inv_grid_y = y,
        inv_grid_width = w, inv_grid_height = h, inv_grid_scale = scale }
end
local function reader(rows)
    local r = {}
    function r:section_exist(s) return rows[s] ~= nil end
    function r:r_string_ex(s, k) return rows[s] and rows[s][k] ~= nil and tostring(rows[s][k]) or nil end
    function r:r_float_ex(s, k) return tonumber(self:r_string_ex(s, k)) end
    return r
end

-- Model _g.script's ini_file_ex: r_*_ex consult the native handle, not the w_value cache.
local function override(rows, allowed)
    local ini = reader(rows)
    ini.readonly, ini.autosave, ini.replace = true, true, false
    function ini:save_at_end(b) assert(b == false); self.autosave = b end
    function ini:set_readonly(b) self.readonly = b end
    function ini:set_override_names(b) self.replace = b end
    function ini:w_string(s, k, v)
        assert(not self.readonly and not self.autosave, "unsafe native INI write")
        assert(s == TARGET and allowed[k] ~= nil, "unrelated write: " .. s .. "." .. k)
        rows[s] = rows[s] or {}
        assert(self.replace or rows[s][k] == nil, "key already exists")
        rows[s][k] = v
    end
    local o = { ini = ini, cache = {} }
    function o:section_exist(s) return self.ini:section_exist(s) end
    function o:r_string_ex(s, k) return self.ini:r_string_ex(s, k) end
    function o:r_float_ex(s, k) return self.ini:r_float_ex(s, k) end
    function o:w_value(s, k, v) self.cache[s .. "&" .. k] = v; self.ini:w_string(s, k, tostring(v)) end
    return o
end

local function framework(sys, o)
    local xml = { screen_ratio = function() return 1 end }
    local g = setmetatable({ ini_sys = sys, utils_xml = xml }, { __index = _G })
    function g.SYS_GetParam(typ, sec, key, def) assert(typ == 2); return sys:r_float_ex(sec, key) or def end
    if arg[1] then
        g.utils_ui = { UICellItem = {}, UICellContainer = {} }
        g.utils_item, g.item_artefact, g.ui_inventory = {}, { UIBelt = {} }, { UIInventory = {} }
        g.size_table, g.GetARGB = function() return 0 end, noop
        function sys:line_count(sec) assert(sec == "item_kind_order"); return 0 end
        function g.ini_file_ex(fname) assert(fname == [[icon_override\icon_override.ltx]]); return o end
        g.aaa_rax_icon_override_mcm = script(arg[1], g)
    else
        g.aaa_rax_icon_override_mcm = { icon_override = o }
        function xml.get_icons_texture(s)
            return o:r_string_ex(s, "icons_texture") or sys:r_string_ex(s, "icons_texture") or stock
        end
        function xml.get_item_axis(s, size)
            local function cell(k) return (o:r_float_ex(s, k) or sys:r_float_ex(s, k) or 0) * (size or 50) end
            return { x1 = cell("inv_grid_x"), y1 = cell("inv_grid_y"), w = cell("inv_grid_width"), h = cell("inv_grid_height") }
        end
    end
    return g
end

local function check_render(g, sec, expected)
    local x, y, w, h = 50 * expected.inv_grid_x, 50 * expected.inv_grid_y, 50 * expected.inv_grid_width, 50 * expected.inv_grid_height
    local x1, y1, x2, y2 = g.utils_xml.get_item_axis(sec, nil, true)
    assert(g.utils_xml.get_icons_texture(sec) == expected.icons_texture and x1 == x and y1 == y and x2 == x+w and y2 == y+h,
        sec .. ": wrong texture or pixel crop")
    local cell = { showcase = 1, grid_size = 50, GetXML = noop, Add_Icon = noop, Add_Shadow = noop, Add_Layers = noop,
        Update = function() return true end, cell = { Show = noop } }
    assert(g.utils_ui.UICellItem.Set(cell, sec))
    assert(cell.scale == expected.inv_grid_scale and cell.W == math.ceil(w / cell.scale) and cell.H == math.ceil(h / cell.scale),
        sec .. ": wrong inventory cell scale or dimensions")
end

local function check(label, system, profile, expected)
    local sys = reader({ [SOURCE] = system, [TARGET] = icon(stock, 17, 71, 1, 1, 1) })
    local target = { ["1icon_layer"] = "keep_layer", upgr_icon_path = "keep_upgrade", inv_grid_x = "99" }
    local station = icon("station_radio", 0, 0, 2, 1, 1)
    local rows = profile and { [SOURCE] = profile, [TARGET] = target, [STATION] = station } or {}
    local o = override(rows, expected)
    local native = o.ini
    local g = framework(sys, o)
    local axis, texture = g.utils_xml.get_item_axis, g.utils_xml.get_icons_texture
    local patch = script(overlay, g)
    patch.on_game_start()
    patch.on_game_start() -- already populated, including keys other scripts might have added
    assert(g.aaa_rax_icon_override_mcm.icon_override == o and o.ini == native and native.readonly and not native.replace and not native.autosave)
    assert(g.utils_xml.get_item_axis == axis and g.utils_xml.get_icons_texture == texture, "replaced a UI function")
    for k, value in pairs(expected) do
        assert(o:r_string_ex(TARGET, k) == tostring(value), label .. ": wrong " .. k)
    end
    if profile then
        assert(rows[TARGET] == target and target["1icon_layer"] == "keep_layer" and target.upgr_icon_path == "keep_upgrade")
        assert(rows[SOURCE] == profile and rows[STATION] == station and station.icons_texture == "station_radio")
    end
    if arg[1] then check_render(g, SOURCE, expected); check_render(g, TARGET, expected) end
end

local absent = setmetatable({}, { __index = _G })
local patch = script(overlay, absent)
patch.on_game_start()
absent.aaa_rax_icon_override_mcm = { icon_override = {} } -- incompatible/missing native handle
patch.on_game_start()

check("framework only", icon(nil, 17, 71, 1, 1), nil, icon(stock, 17, 71, 1, 1, 1))
local system = icon([[ui\system_profile]], 5, 7, 3, 2, 2)
check("system profile", system, nil, system)
check("partial override", system, { inv_grid_x = 0, inv_grid_height = 4, ["1icon_layer"] = "do_not_copy" },
    icon([[ui\system_profile]], 0, 7, 3, 4, 1)) -- an override section without scale ignores system scale 2
local hd = icon([[ui\other_profile]], 12, 0, 5, 3, 3)
check("full override", system, hd, hd)
print("guiding_icons: OK (" .. (arg[1] and "installed framework" or "fixture") .. ")")
