-- Rasterise the real stencil_arc() from the mod script so the arc fill can be
-- checked pixel-for-pixel against the sprite it masks.
-- Usage: lua graphics/reactor_ui/test_arc_fill.lua [modscript.lua]
local script_path = arg[1] or "data/scripts_lily/lily_aux_reactor.lua"
local f = assert(io.open(script_path, "r"))
local src = f:read("*a")
f:close()
src = src:gsub("\r\n", "\n")

-- slice [from_marker, to_marker) out of the source, line-wise
local function slice(from_marker, to_marker)
    local s = src:find(from_marker, 1, true)
    assert(s, "marker not found: " .. from_marker)
    local e = src:find(to_marker, s + #from_marker, true)
    assert(e, "end marker not found: " .. to_marker)
    return src:sub(s, e - 1)
end

local segs = src:match("local ARC_SEGS = (%b{})")
assert(segs, "ARC_SEGS not found")
local helpers_src = slice("-- RENDER HELPERS", "-- RENDER\n-- ====")

local W, H = 49, 22
local ARC_X, ARC_Y = 9, 37
local grid = {}
local function clear() grid = {} end
local function draw(x, y, w, h)
    local sx, sy = x - ARC_X, y - ARC_Y
    for yy = sy, sy + h - 1 do
        for xx = sx, sx + w - 1 do
            if xx >= 0 and xx < W and yy >= 0 and yy < H then
                grid[yy * W + xx] = true
            end
        end
    end
end

local env = setmetatable({
    ARC_X = ARC_X, ARC_Y = ARC_Y,
    ARC_ZONES = {
        { tMax = 100,  f0 = 0.00, f1 = 0.16 },
        { tMax = 200,  f0 = 0.16, f1 = 0.32 },
        { tMax = 400,  f0 = 0.32, f1 = 0.55 },
        { tMax = 700,  f0 = 0.55, f1 = 0.69 },
        { tMax = 1400, f0 = 0.69, f1 = 0.83 },
        { tMax = 3000, f0 = 0.83, f1 = 1.00 },
    },
    STABILITY_MAX = 100,
    REACTOR_X = 0, REACTOR_Y = 0,
    CRT_X = 0, CRT_Y = 0, CRT_W = 15, CRT_H = 8,
    Graphics = {
        GL_Color = function(...) return { ... } end,
        CSurface = { GL_DrawRect = function(x, y, w, h) draw(x, y, w, h) end },
    },
}, { __index = _G })

local chunk = table.concat({
    "local ARC_SEGS = " .. segs,
    "local function clamp(val, lo, hi) if val < lo then return lo end if val > hi then return hi end return val end",
    helpers_src,
    "return { heatArcFraction = heatArcFraction, stencil_arc = stencil_arc }",
}, "\n")
local helpers = assert(load(chunk, "helpers", "t", env))()

-- 1) fraction mapping sanity: zone boundaries land on the zone shares
for _, c in ipairs({ { 0, 0.00 }, { 100, 0.16 }, { 200, 0.32 }, { 400, 0.55 },
                     { 700, 0.69 }, { 1400, 0.83 }, { 3000, 1.00 }, { 7000, 1.00 } }) do
    local got = helpers.heatArcFraction(c[1])
    assert(math.abs(got - c[2]) < 0.005,
        ("heatArcFraction(%d) = %.3f, expected %.3f"):format(c[1], got, c[2]))
end
print("heatArcFraction: zone boundaries OK")

-- 2) dump the rasterised mask for a spread of fractions
for _, frac in ipairs({ 0.05, 0.15, 0.30, 0.45, 0.60, 0.75, 0.90, 1.00 }) do
    clear()
    helpers.stencil_arc(frac)
    local out = { ("# frac %.2f"):format(frac) }
    for y = 0, H - 1 do
        local row = {}
        for x = 0, W - 1 do row[#row + 1] = grid[y * W + x] and "#" or "." end
        out[#out + 1] = table.concat(row)
    end
    print(table.concat(out, "\n"))
end
