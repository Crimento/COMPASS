-- Run from the repository root: luajit tests/station_icon.lua
-- Check the shipped kit icon without a game install or either source mod.
local kit, section = {}, nil
for line in io.lines("gamedata/configs/items/items/items_compass_station.ltx") do
    section = line:match("^%s*%[([^%]]+)%]") or section
    if section == "itm_compass_station" then
        local key, value = line:match("^%s*([%w_]+)%s*=%s*([^%s;]+)")
        if key then kit[key] = value end
    end
end
assert(kit.icons_texture == [[ui\icons\compass_station_radio_crepis]], "expected the bundled station atlas")
assert(kit.inv_grid_x == "0" and kit.inv_grid_y == "0" and kit.inv_grid_width == "2" and kit.inv_grid_height == "1", "expected a 2x1 kit at the atlas origin")
-- HD icon packs can set scale 2 on the parent af_compass. The framework divides the kit's dimensions by the effective scale.
local effective_scale = tonumber(kit.inv_grid_scale or "2")
assert(effective_scale and kit.inv_grid_width / effective_scale == 2 and kit.inv_grid_height / effective_scale == 1,
    "the kit must still display at two full cells by one with an HD-scaled parent")

local f = assert(io.open("gamedata/textures/" .. kit.icons_texture:gsub("\\", "/") .. ".dds", "rb"))
local dds = f:read("*a")
f:close()
local function u32(offset)
    local a, b, c, d = dds:byte(offset + 1, offset + 4)
    return a + 256 * (b + 256 * (c + 256 * d))
end
assert(dds:sub(1, 4) == "DDS " and u32(4) == 124, "invalid DDS header")
local w, h = u32(16), u32(12)
assert(w == 128 and h == 64 and u32(84) == 0 and u32(88) == 32 and u32(104) == 0xff000000, "expected a padded 32-bit RGBA atlas")
assert(#dds >= 128 + w * h * 4, "truncated DDS")
local visible = false
for y = 0, h - 1 do
    for x = 0, w - 1 do
        if dds:byte(128 + (y * w + x) * 4 + 4) > 0 then
            assert(x < 100 and y < 50, "unexpected artwork outside the two 50px cells")
            visible = true
        end
    end
end
assert(visible, "empty station icon")
print("station_icon: OK")
