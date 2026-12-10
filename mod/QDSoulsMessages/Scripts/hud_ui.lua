-- Retro PS1/King's Field HUD & Menu UI rendered natively via FS_HUD_C:ReceiveDrawHUD
-- Performance rule: ZERO UObject array scans inside on_draw_hud.
local mod_paths = require("mod_paths")
local lexicon = require("lexicon")
local store = require("store")
local world_signs = require("world_signs")

local hud_ui = {
    hooked = false,
    first_draw_logged = false,
    legacy_size_logged = false,
    legacy_size_writable = true,
    krl = nil,
    kgs = nil,
    font = nil,
    uibg_native = nil,
    stone_bg = nil,
    border_gold = nil,
    border_stone = nil,
    badge_normal = nil,
    badge_featured = nil,
    last_resource_check = -10.0,
    menu_open = false,
    menu_mode = "messages", -- "messages" (2-tab gameplay) or "settings" (PauseMenu)
    opened_from_pause = false,
    pause_menu_ref = nil,
    pause_button_injected = false,
    active_tab = 1, -- 1=Write, 2=My Messages
    reading_msg = nil,
    reading_opened_at = 0,
    near_msg = nil,
    placement_check = nil,
    toast_text = nil,
    toast_until = 0,
    waiting_rebind_action = nil,
    last_sync_clock = 0,
    last_pulse_clock = 0,
    on_tick_sync = nil,
    world_hold_until = 0,

    write = {
        compound = false,
        slot = 1, -- 1=T1, 2=W1(cat+word), 3=Conj, 4=T2, 5=W2(cat+word)
        col = 1,
        t1_idx = 4,
        c1_idx = 1,
        w1_idx = 3,
        conj_idx = 4,
        t2_idx = 5,
        c2_idx = 2,
        w2_idx = 3,
    },
    my_idx = 1,
    set_idx = 1,
    log_fn = function() end,
}

local ASSETS_DIR = mod_paths.assets .. "\\"

-- Queen's Domain translucent stone & olive-green palette (matches PauseMenu & Knight Camp)
local TINT_MENU      = { R = 0.20, G = 0.24, B = 0.48, A = 0.82 }
local TINT_SUBPANEL  = { R = 0.12, G = 0.15, B = 0.30, A = 0.78 }
local TINT_PLAQUE    = { R = 0.14, G = 0.16, B = 0.24, A = 0.82 }

local C_NAVY_BG      = { R = 0.045, G = 0.055, B = 0.145, A = 0.84 }
local C_PANEL_ALT    = { R = 0.065, G = 0.080, B = 0.175, A = 0.80 }
local C_CHARCOAL     = { R = 0.060, G = 0.068, B = 0.110, A = 0.84 }

-- Fallback gold & grey-stone chisel border colors (used only before PNG borders load)
local C_OBS_DARK     = { R = 0.055, G = 0.047, B = 0.027, A = 1.00 }
local C_UMBER_GOLD   = { R = 0.341, G = 0.294, B = 0.122, A = 1.00 }
local C_GOLD_HI      = { R = 0.776, G = 0.714, B = 0.353, A = 1.00 }
local C_GOLD_CORE    = { R = 0.620, G = 0.553, B = 0.231, A = 1.00 }
local C_GOLD_SHADE   = { R = 0.431, G = 0.380, B = 0.149, A = 1.00 }
local C_NAVY_RECESS  = { R = 0.067, G = 0.078, B = 0.169, A = 1.00 }

local C_STONE_DARK   = { R = 0.051, G = 0.055, B = 0.078, A = 1.00 }
local C_STONE_UMBER  = { R = 0.196, G = 0.212, B = 0.259, A = 1.00 }
local C_STONE_HI     = { R = 0.478, G = 0.502, B = 0.573, A = 1.00 }
local C_STONE_CORE   = { R = 0.322, G = 0.341, B = 0.400, A = 1.00 }
local C_STONE_SHADE  = { R = 0.220, G = 0.235, B = 0.286, A = 1.00 }

-- Slider & toggle colors
local C_TRACK_FILL   = { R = 0.095, G = 0.105, B = 0.175, A = 0.92 }
local C_TRACK_LIP    = { R = 0.290, G = 0.314, B = 0.408, A = 0.90 }
local C_TOGGLE_OFF   = { R = 0.075, G = 0.088, B = 0.165, A = 0.90 }

-- Text & selection colors
local C_TEXT_WHITE   = { R = 1.000, G = 1.000, B = 1.000, A = 1.00 }
local C_TEXT_GOLD    = { R = 0.980, G = 0.890, B = 0.560, A = 1.00 }
local C_TEXT_DIM     = { R = 0.720, G = 0.740, B = 0.800, A = 1.00 }
local C_TEXT_MUTED   = { R = 0.460, G = 0.490, B = 0.570, A = 1.00 }
local C_TEXT_SHADOW  = { R = 0.000, G = 0.000, B = 0.000, A = 0.92 }
local C_GREEN        = { R = 0.480, G = 0.900, B = 0.540, A = 1.00 }
local C_RED          = { R = 0.950, G = 0.380, B = 0.350, A = 1.00 }
local C_VOTE_GOOD    = { R = 0.980, G = 0.840, B = 0.360, A = 1.00 }
local C_VOTE_POOR    = { R = 0.820, G = 0.560, B = 0.950, A = 1.00 }
local C_SEL_OLIVE    = { R = 0.310, G = 0.471, B = 0.267, A = 0.78 }
local C_SEL_MUTED    = { R = 0.155, G = 0.205, B = 0.330, A = 0.72 }

local FONT_CANDIDATES = {
    "/Game/UI/UI_Style/FontStyles/Rockwell.Rockwell",
    "/Engine/EngineFonts/Roboto.Roboto",
    "/Game/UI/UI_Style/FontStyles/Silver_Font.Silver_Font",
}

local function is_valid(obj)
    if obj == nil then return false end
    local ok, valid = pcall(function() return obj:IsValid() end)
    return ok and valid == true
end

local function tr(zh, en)
    return (store.settings.lang == "en") and en or zh
end

function hud_ui.show_toast(zh, en, duration)
    hud_ui.toast_text = tr(zh, en)
    hud_ui.toast_until = os.clock() + (duration or 2.5)
end

local function load_font_candidate(path)
    local f = StaticFindObject(path)
    if not is_valid(f) then
        pcall(function() f = LoadAsset(path) end)
    end
    return is_valid(f) and f or nil
end

local function cache_static_ui_refs()
    if not is_valid(hud_ui.krl) then
        hud_ui.krl = StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary")
    end
    if not is_valid(hud_ui.kgs) then
        hud_ui.kgs = StaticFindObject("/Script/Engine.Default__GameplayStatics")
    end
    if not is_valid(hud_ui.font) then
        for _, p in ipairs(FONT_CANDIDATES) do
            local f = load_font_candidate(p)
            if f then
                hud_ui.font = f
                hud_ui.log_fn("UI Font loaded: " .. tostring(f:GetFullName()))
                break
            end
        end
    end
    if not is_valid(hud_ui.uibg_native) then
        local uibg = StaticFindObject("/Game/UI/UI_Style/uibg.uibg")
        if not is_valid(uibg) then
            pcall(function() uibg = LoadAsset("/Game/UI/UI_Style/uibg.uibg") end)
        end
        if is_valid(uibg) then
            hud_ui.uibg_native = uibg
            hud_ui.stone_bg = uibg
            hud_ui.log_fn("Native stone bg loaded: " .. tostring(uibg:GetFullName()))
        end
    end
end

function hud_ui.init_static_refs()
    cache_static_ui_refs()
end

local function import_pixel_texture(world, filename)
    if not is_valid(hud_ui.krl) or not is_valid(world) then return nil end
    local ok, tex = pcall(function()
        return hud_ui.krl:ImportFileAsTexture2D(world, ASSETS_DIR .. filename)
    end)
    if ok and is_valid(tex) then
        pcall(function() tex.Filter = 0 end) -- TF_Nearest
        pcall(function() tex.SRGB = true end)
        pcall(function() tex.AddressX = 0; tex.AddressY = 0 end)
        return tex
    end
    return nil
end

-- GC-safe lazy reload using cached krl/LoadAsset (at most every 3s if invalidated)
local function ensure_ui_resources(hud)
    local font_ok   = is_valid(hud_ui.font)
    local bg_ok     = is_valid(hud_ui.stone_bg)
    local bgold_ok  = is_valid(hud_ui.border_gold)
    local bstone_ok = is_valid(hud_ui.border_stone)
    local bn_ok     = is_valid(hud_ui.badge_normal)
    local bf_ok     = is_valid(hud_ui.badge_featured)
    if font_ok and bg_ok and bgold_ok and bstone_ok and bn_ok and bf_ok then
        return
    end

    local now = os.clock()
    if (now - hud_ui.last_resource_check) < 3.0 then
        return
    end
    hud_ui.last_resource_check = now

    if not font_ok then
        for _, p in ipairs(FONT_CANDIDATES) do
            local ok_l, f = pcall(function() return LoadAsset(p) end)
            if ok_l and is_valid(f) then
                hud_ui.font = f
                hud_ui.log_fn("UI Font lazy-loaded: " .. tostring(f:GetFullName()))
                break
            end
        end
    end

    local world = nil
    pcall(function() world = hud:GetWorld() end)

    if not bg_ok then
        if not is_valid(hud_ui.uibg_native) then
            local ok_u, uibg = pcall(function() return LoadAsset("/Game/UI/UI_Style/uibg.uibg") end)
            if ok_u and is_valid(uibg) then
                hud_ui.uibg_native = uibg
                hud_ui.log_fn("Native stone bg lazy-loaded: " .. tostring(uibg:GetFullName()))
            end
        end
        if is_valid(hud_ui.uibg_native) then
            hud_ui.stone_bg = hud_ui.uibg_native
        elseif is_valid(world) then
            local fallback_bg = import_pixel_texture(world, "ui_stone_bg.png")
            if is_valid(fallback_bg) then
                hud_ui.stone_bg = fallback_bg
                hud_ui.log_fn("Fallback stone bg imported: ui_stone_bg.png")
            end
        end
    end

    if is_valid(world) then
        if not bgold_ok then
            local tg = import_pixel_texture(world, "ui_gold_border.png")
            if is_valid(tg) then hud_ui.border_gold = tg end
        end
        if not bstone_ok then
            local ts = import_pixel_texture(world, "ui_stone_border.png")
            if is_valid(ts) then hud_ui.border_stone = ts end
        end
        if not bn_ok then
            local t1 = import_pixel_texture(world, "badge_normal.png")
            if is_valid(t1) then hud_ui.badge_normal = t1 end
        end
        if not bf_ok then
            local t2 = import_pixel_texture(world, "badge_featured.png")
            if is_valid(t2) then hud_ui.badge_featured = t2 end
        end
    end
end

local function draw_rect(hud, col, x, y, w, h)
    pcall(function() hud:DrawRect(col, x, y, w, h) end)
end

local function draw_tex(hud, tex, x, y, w, h, u, v, uw, vh, tint)
    pcall(function()
        hud:DrawTexture(tex, x, y, w, h, u, v, uw, vh, tint or C_TEXT_WHITE, 1, 1.0, false, 0, { X = 0, Y = 0 })
    end)
end

-- Native-resolution vector rasterization via LegacyFontSize + Scale=1.0 with crisp 2px black drop-shadow
local function draw_text(hud, txt, col, x, y, pt_size)
    if not is_valid(hud_ui.font) or not txt or #txt == 0 then return end
    local target_pt = math.max(12, math.floor(pt_size or 22))
    local scale = 1.0
    local orig_size = nil

    if hud_ui.legacy_size_writable then
        local ok_get, cur_sz = pcall(function() return hud_ui.font.LegacyFontSize end)
        if ok_get and type(cur_sz) == "number" then
            orig_size = cur_sz
            local ok_set = pcall(function() hud_ui.font.LegacyFontSize = target_pt end)
            local ok_chk, after_sz = pcall(function() return hud_ui.font.LegacyFontSize end)
            if not hud_ui.legacy_size_logged then
                hud_ui.legacy_size_logged = true
                hud_ui.log_fn(string.format("LegacyFontSize probe: orig=%s set=%s after=%s",
                    tostring(orig_size), tostring(ok_set), tostring(ok_chk and after_sz or "err")))
                if not ok_set or not ok_chk or after_sz ~= target_pt then
                    hud_ui.legacy_size_writable = false
                end
            end
            if not hud_ui.legacy_size_writable then
                scale = target_pt / math.max(10, orig_size)
            end
        else
            hud_ui.legacy_size_writable = false
            scale = target_pt / 12.0
        end
    else
        local ok_get, cur_sz = pcall(function() return hud_ui.font.LegacyFontSize end)
        local base = (ok_get and type(cur_sz) == "number" and cur_sz > 4) and cur_sz or 12
        scale = target_pt / base
    end

    pcall(function()
        hud:DrawText(txt, C_TEXT_SHADOW, x + 2, y + 2, hud_ui.font, scale, false)
        hud:DrawText(txt, col, x, y, hud_ui.font, scale, false)
    end)

    if hud_ui.legacy_size_writable and orig_size then
        pcall(function() hud_ui.font.LegacyFontSize = orig_size end)
    end
end

local function draw_ring(hud, x, y, w, h, off, t, col_tl, col_br)
    local rx = x + off
    local ry = y + off
    local rw = w - off * 2
    local rh = h - off * 2
    if rw <= 0 or rh <= 0 then return end
    local c_br = col_br or col_tl
    draw_rect(hud, c_br, rx, ry + rh - t, rw, t)
    draw_rect(hud, c_br, rx + rw - t, ry, t, rh)
    draw_rect(hud, col_tl, rx, ry, rw, t)
    draw_rect(hud, col_tl, rx, ry, t, rh)
end

-- 9-slice pixel-grain border from 64x64 RGBA texture (8px border, 48px period middle span)
local function draw_9slice_border(hud, tex, x, y, w, h, b, ui)
    local seg = math.max(32, math.floor(48 * ui + 0.5))
    draw_tex(hud, tex, x,         y,         b, b, 0.000, 0.000, 0.125, 0.125)
    draw_tex(hud, tex, x + w - b, y,         b, b, 0.875, 0.000, 0.125, 0.125)
    draw_tex(hud, tex, x,         y + h - b, b, b, 0.000, 0.875, 0.125, 0.125)
    draw_tex(hud, tex, x + w - b, y + h - b, b, b, 0.875, 0.875, 0.125, 0.125)

    local span_w = w - b * 2
    local ox = 0
    while ox < span_w do
        local cw = math.min(seg, span_w - ox)
        local du = 0.75 * (cw / seg)
        draw_tex(hud, tex, x + b + ox, y,         cw, b, 0.125, 0.000, du, 0.125)
        draw_tex(hud, tex, x + b + ox, y + h - b, cw, b, 0.125, 0.875, du, 0.125)
        ox = ox + cw
    end

    local span_h = h - b * 2
    local oy = 0
    while oy < span_h do
        local ch = math.min(seg, span_h - oy)
        local dv = 0.75 * (ch / seg)
        draw_tex(hud, tex, x,         y + b + oy, b, ch, 0.000, 0.125, 0.125, dv)
        draw_tex(hud, tex, x + w - b, y + b + oy, b, ch, 0.875, 0.125, 0.125, dv)
        oy = oy + ch
    end
end

local function draw_fallback_border(hud, x, y, w, h, stone_style, ui)
    local b1 = math.max(2, math.floor(2 * ui + 0.5))
    local b2 = math.max(1, math.floor(1 * ui + 0.5))
    local b3 = math.max(1, math.floor(1 * ui + 0.5))
    local b4 = math.max(2, math.floor(2 * ui + 0.5))
    local b5 = math.max(1, math.floor(1 * ui + 0.5))
    local b6 = math.max(1, math.floor(1 * ui + 0.5))
    local o1 = b1
    local o2 = o1 + b2
    local o3 = o2 + b3
    local o4 = o3 + b4
    local o5 = o4 + b5
    if stone_style then
        draw_ring(hud, x, y, w, h, 0,  b1, C_STONE_DARK)
        draw_ring(hud, x, y, w, h, o1, b2, C_STONE_UMBER)
        draw_ring(hud, x, y, w, h, o2, b3, C_STONE_HI, C_STONE_SHADE)
        draw_ring(hud, x, y, w, h, o3, b4, C_STONE_CORE)
        draw_ring(hud, x, y, w, h, o4, b5, C_STONE_SHADE, C_STONE_UMBER)
        draw_ring(hud, x, y, w, h, o5, b6, C_NAVY_RECESS)
    else
        draw_ring(hud, x, y, w, h, 0,  b1, C_OBS_DARK)
        draw_ring(hud, x, y, w, h, o1, b2, C_UMBER_GOLD)
        draw_ring(hud, x, y, w, h, o2, b3, C_GOLD_HI, C_GOLD_SHADE)
        draw_ring(hud, x, y, w, h, o3, b4, C_GOLD_CORE)
        draw_ring(hud, x, y, w, h, o4, b5, C_GOLD_SHADE, C_UMBER_GOLD)
        draw_ring(hud, x, y, w, h, o5, b6, C_NAVY_RECESS)
    end
    return b1 + b2 + b3 + b4 + b5 + b6
end

-- Theme: "menu" (Pause/Main menu gold), "subpanel" (inner gold), "plaque" (charcoal stone)
local function draw_chisel_box(hud, x, y, w, h, theme, ui)
    local is_plaque = (theme == "plaque")
    local tint = (theme == "menu") and TINT_MENU or (is_plaque and TINT_PLAQUE or TINT_SUBPANEL)
    local fallback_bg = (theme == "menu") and C_NAVY_BG or (is_plaque and C_CHARCOAL or C_PANEL_ALT)
    local border_tex = is_plaque and hud_ui.border_stone or hud_ui.border_gold
    local b = math.max(8, math.floor(8 * ui + 0.5))

    local ix = x + b
    local iy = y + b
    local iw = math.max(1, w - b * 2)
    local ih = math.max(1, h - b * 2)

    if is_valid(hud_ui.stone_bg) then
        local tile_sz = is_valid(hud_ui.uibg_native) and (256.0 * ui) or (128.0 * ui)
        draw_tex(hud, hud_ui.stone_bg, ix, iy, iw, ih, 0, 0, iw / tile_sz, ih / tile_sz, tint)
    else
        draw_rect(hud, fallback_bg, ix, iy, iw, ih)
    end

    if is_valid(border_tex) then
        draw_9slice_border(hud, border_tex, x, y, w, h, b, ui)
        return b
    end
    return draw_fallback_border(hud, x, y, w, h, is_plaque, ui)
end

local function draw_chisel_divider(hud, x, y, w, stone_style, ui)
    local tex = stone_style and hud_ui.border_stone or hud_ui.border_gold
    local h = math.max(6, math.floor(7 * ui + 0.5))
    if is_valid(tex) then
        local cap = math.max(6, math.floor(8 * ui + 0.5))
        local seg = math.max(32, math.floor(48 * ui + 0.5))
        draw_tex(hud, tex, x, y, cap, h, 0.000, 0.000, 0.125, 0.125)
        draw_tex(hud, tex, x + w - cap, y, cap, h, 0.875, 0.000, 0.125, 0.125)
        local span = w - cap * 2
        local ox = 0
        while ox < span do
            local cw = math.min(seg, span - ox)
            local du = 0.75 * (cw / seg)
            draw_tex(hud, tex, x + cap + ox, y, cw, h, 0.125, 0.000, du, 0.125)
            ox = ox + cw
        end
        return
    end
    local s = math.max(1, math.floor(ui + 0.5))
    local core_h = math.max(2, math.floor(2 * ui + 0.5))
    local c_dark = stone_style and C_STONE_DARK or C_OBS_DARK
    local c_hi   = stone_style and C_STONE_HI   or C_GOLD_HI
    local c_core = stone_style and C_STONE_CORE or C_GOLD_CORE
    local c_shd  = stone_style and C_STONE_SHADE or C_GOLD_SHADE
    draw_rect(hud, c_dark, x, y, w, s)
    draw_rect(hud, c_hi,   x, y + s, w, s)
    draw_rect(hud, c_core, x, y + s * 2, w, core_h)
    draw_rect(hud, c_shd,  x, y + s * 2 + core_h, w, s)
    draw_rect(hud, c_dark, x, y + s * 3 + core_h, w, s)
end

-- Recessed dark-stone slider with vertical stone thumb (Queen's Domain Controls style)
local function draw_stone_slider(hud, x, y, w, h, norm_val, label_txt, selected, ui)
    local t = math.max(0.0, math.min(1.0, norm_val or 0.5))
    local b = math.max(2, math.floor(2 * ui + 0.5))
    draw_rect(hud, C_OBS_DARK, x, y, w, h)
    draw_rect(hud, C_TRACK_FILL, x + b, y + b, w - b * 2, h - b * 2)
    draw_rect(hud, C_TRACK_LIP, x + b, y + h - b, w - b * 2, math.max(1, math.floor(1 * ui)))

    local thumb_w = math.max(10, math.floor(12 * ui + 0.5))
    local thumb_h = h + math.floor(10 * ui + 0.5)
    local usable = math.max(1, w - b * 2 - thumb_w)
    local fill_w = math.floor(t * usable + thumb_w * 0.5)
    if fill_w > 0 then
        draw_rect(hud, selected and C_SEL_OLIVE or C_SEL_MUTED, x + b, y + b, fill_w, h - b * 2)
    end

    local tx = x + b + math.floor(t * usable)
    local ty = y - math.floor(5 * ui + 0.5)
    draw_rect(hud, C_OBS_DARK, tx, ty, thumb_w, thumb_h)
    draw_rect(hud, selected and C_GOLD_HI or C_STONE_HI, tx + 1, ty + 1, thumb_w - 2, thumb_h - 2)
    draw_rect(hud, selected and C_GOLD_SHADE or C_STONE_SHADE, tx + 3, ty + 3, thumb_w - 4, thumb_h - 4)
    draw_rect(hud, selected and C_GOLD_CORE or C_STONE_CORE, tx + 2, ty + 2, thumb_w - 4, thumb_h - 4)

    draw_text(hud, label_txt, selected and C_TEXT_GOLD or C_TEXT_WHITE, x + w + 16 * ui, y - 6 * ui, 19 * ui)
end

-- Stone [ 关 | 开 ] / [ OFF | ON ] toggle
local function draw_stone_toggle(hud, x, y, w, h, is_on, selected, ui)
    local b = math.max(2, math.floor(2 * ui + 0.5))
    local half_w = math.floor((w - b * 3) * 0.5)
    local lx = x + b
    local rx = lx + half_w + b
    draw_rect(hud, selected and C_GOLD_CORE or C_OBS_DARK, x, y, w, h)
    draw_rect(hud, C_OBS_DARK, x + 1, y + 1, w - 2, h - 2)

    local lbl_off = (store.settings.lang == "en") and "OFF" or "关"
    local lbl_on  = (store.settings.lang == "en") and "ON"  or "开"

    draw_rect(hud, (not is_on) and C_SEL_OLIVE or C_TOGGLE_OFF, lx, y + b, half_w, h - b * 2)
    draw_rect(hud, is_on and C_SEL_OLIVE or C_TOGGLE_OFF, rx, y + b, half_w, h - b * 2)
    if not is_on then
        draw_rect(hud, C_GOLD_HI, lx, y + b, half_w, math.max(1, math.floor(1.5 * ui)))
    else
        draw_rect(hud, C_GOLD_HI, rx, y + b, half_w, math.max(1, math.floor(1.5 * ui)))
    end

    local pad_off = (store.settings.lang == "en") and (18 * ui) or (26 * ui)
    local pad_on  = (store.settings.lang == "en") and (22 * ui) or (26 * ui)
    draw_text(hud, lbl_off, (not is_on) and C_TEXT_WHITE or C_TEXT_MUTED, lx + pad_off, y + 3 * ui, 18 * ui)
    draw_text(hud, lbl_on,  is_on and C_TEXT_WHITE or C_TEXT_MUTED,       rx + pad_on,  y + 3 * ui, 18 * ui)
end

function hud_ui.build_draft_msg()
    local tpls = lexicon.get_templates()
    local conjs = lexicon.get_conjunctions()
    local cats = lexicon.get_categories()
    local w = hud_ui.write

    local t1 = tpls[w.t1_idx] or tpls[1]
    local t1_id = t1 and t1.id or 1
    local cat1 = cats[w.c1_idx] or cats[1]
    local word1 = (cat1 and cat1.words and (cat1.words[w.w1_idx] or cat1.words[1])) or { id = 101 }
    local w1_id = lexicon.template_has_slot(t1_id) and word1.id or 0

    local conj_id = 0
    local t2_id = 0
    local w2_id = 0
    if w.compound then
        local c = conjs[w.conj_idx] or conjs[1]
        local t2 = tpls[w.t2_idx] or tpls[1]
        t2_id = t2 and t2.id or 1
        local cat2 = cats[w.c2_idx] or cats[1]
        local word2 = (cat2 and cat2.words and (cat2.words[w.w2_idx] or cat2.words[1])) or { id = 201 }
        conj_id = c and c.id or 1
        w2_id = lexicon.template_has_slot(t2_id) and word2.id or 0
    end

    return {
        t1 = t1_id,
        w1 = w1_id,
        conj = conj_id,
        t2 = t2_id,
        w2 = w2_id,
    }
end

local function draw_pause_banner(hud, sw, sh, ui)
    local k_menu = store.get_key("menu")
    local bw = 460 * ui
    local bh = 62 * ui
    local bx = (sw - bw) * 0.5
    local by = sh * 0.81
    draw_chisel_box(hud, bx, by, bw, bh, "menu", ui)
    draw_text(hud, string.format("[%s] %s", k_menu, tr("建言设置 / Message Settings", "Message Settings")), C_TEXT_WHITE, bx + 44 * ui, by + 16 * ui, 20 * ui)
end

local function draw_interact_prompt(hud, sw, sh, ui)
    local k_read = store.get_key("read")
    local bw = 340 * ui
    local bh = 62 * ui
    local bx = (sw - bw) * 0.5
    local by = sh - 178 * ui
    draw_chisel_box(hud, bx, by, bw, bh, "plaque", ui)
    draw_text(hud, string.format("[%s] %s", k_read, tr("阅读建言", "Read Message")), C_TEXT_WHITE, bx + 52 * ui, by + 16 * ui, 21 * ui)
end

-- Non-blocking first-person read overlay (骑士营地 stone plaque style, NEVER shows vote counts)
local function draw_read_overlay(hud, sw, sh, ui)
    local m = hud_ui.reading_msg
    if not m then return end
    local bw = math.min(sw * 0.62, 960 * ui)
    local bh = 196 * ui
    local bx = (sw - bw) * 0.5
    local by = sh - bh - 50 * ui
    draw_chisel_box(hud, bx, by, bw, bh, "plaque", ui)

    local tex = (m.tier == "featured") and hud_ui.badge_featured or hud_ui.badge_normal
    local sz = math.floor(64 * ui)
    local badge_x = bx + 26 * ui
    local badge_y = by + 24 * ui
    if is_valid(tex) then
        pcall(function()
            hud:DrawTexture(tex, badge_x, badge_y, sz, sz, 0, 0, 1, 1, { R = 1, G = 1, B = 1, A = 1 }, 1, 1.0, false, 0, { X = 0, Y = 0 })
        end)
    else
        draw_rect(hud, C_STONE_DARK, badge_x, badge_y, sz, sz)
        draw_rect(hud, (m.tier == "featured") and C_GOLD_HI or C_STONE_CORE, badge_x + 2, badge_y + 2, sz - 4, sz - 4)
        draw_rect(hud, C_NAVY_RECESS, badge_x + 6, badge_y + 6, sz - 12, sz - 12)
    end

    local l1, l2 = lexicon.render(m, store.settings.lang)
    draw_text(hud, l1, C_TEXT_WHITE, bx + 112 * ui, by + 24 * ui, 25 * ui)
    if l2 and #l2 > 0 then
        draw_text(hud, l2, C_TEXT_WHITE, bx + 112 * ui, by + 68 * ui, 25 * ui)
    end

    draw_chisel_divider(hud, bx + 18 * ui, by + 124 * ui, bw - 36 * ui, true, ui)

    local k_read = store.get_key("read")
    local fy = by + 142 * ui

    if m.is_mine then
        draw_text(hud, tr("这是你自己刻下的谏言，无法评价", "This is your own message and cannot be appraised"), C_TEXT_DIM, bx + 36 * ui, fy, 19 * ui)
        draw_text(hud, string.format("[%s / ESC] %s", k_read, tr("关闭", "Close")), C_TEXT_DIM, bx + bw - 235 * ui, fy, 18 * ui)
        return
    end

    local k_good = store.get_key("vote_good")
    local k_poor = store.get_key("vote_poor")

    local lbl_good = (m.my_vote == 1)
        and string.format("[%s] %s", k_good, tr("已好评 *", "Good *"))
        or string.format("[%s] %s", k_good, tr("好评", "Good"))
    local lbl_poor = (m.my_vote == -1)
        and string.format("[%s] %s", k_poor, tr("已差评 *", "Poor *"))
        or string.format("[%s] %s", k_poor, tr("差评", "Poor"))

    if m.my_vote == 1 then
        draw_rect(hud, C_SEL_OLIVE, bx + 24 * ui, fy - 4 * ui, 210 * ui, 36 * ui)
    elseif m.my_vote == -1 then
        draw_rect(hud, C_SEL_OLIVE, bx + 276 * ui, fy - 4 * ui, 210 * ui, 36 * ui)
    end

    draw_text(hud, lbl_good, (m.my_vote == 1) and C_TEXT_GOLD or C_TEXT_WHITE, bx + 36 * ui, fy, 20 * ui)
    draw_text(hud, lbl_poor, (m.my_vote == -1) and C_TEXT_GOLD or C_TEXT_WHITE, bx + 288 * ui, fy, 20 * ui)
    draw_text(hud, string.format("[%s / ESC] %s", k_read, tr("关闭", "Close")), C_TEXT_DIM, bx + bw - 235 * ui, fy, 18 * ui)
end

local function compute_centered_window(sel_idx, total, visible_rows)
    if total <= visible_rows then
        return 1, total
    end
    local start_i = math.max(1, sel_idx - math.floor(visible_rows / 2))
    local end_i = math.min(total, start_i + visible_rows - 1)
    if (end_i - start_i + 1) < visible_rows and start_i > 1 then
        start_i = math.max(1, end_i - visible_rows + 1)
    end
    return start_i, end_i
end

local function draw_write_tab(hud, bx, by, bw, bh, ui)
    local lang = store.settings.lang
    local tpls = lexicon.get_templates()
    local conjs = lexicon.get_conjunctions()
    local cats = lexicon.get_categories()
    local w = hud_ui.write

    local pt_big = 24 * ui
    local pt_med = 20 * ui
    local pt_sml = 17 * ui
    local row_h = 44 * ui

    if not store.settings.online then
        draw_chisel_box(hud, bx + 28 * ui, by + 110 * ui, bw - 56 * ui, 200 * ui, "subpanel", ui)
        draw_text(hud, tr("当前处于离线状态，在线建言已隐藏。", "Offline: online messages are hidden."), C_RED, bx + 56 * ui, by + 155 * ui, pt_big)
        draw_text(hud, tr("请在「暂停菜单 -> 建言设置」中恢复在线。", "Switch back to Online in Pause -> Message Settings."), C_TEXT_DIM, bx + 56 * ui, by + 220 * ui, pt_med)
        return
    end

    local prev_y = by + 90 * ui
    local prev_h = 104 * ui
    local draft = hud_ui.build_draft_msg()
    local l1, l2 = lexicon.render(draft, lang)
    draw_chisel_box(hud, bx + 24 * ui, prev_y, bw - 48 * ui, prev_h, "subpanel", ui)
    draw_text(hud, tr("[预览]", "[PREVIEW]"), C_TEXT_DIM, bx + 42 * ui, prev_y + 18 * ui, pt_med)
    draw_text(hud, l1, C_TEXT_GOLD, bx + 178 * ui, prev_y + 14 * ui, pt_big)
    if l2 and #l2 > 0 then
        draw_text(hud, l2, C_TEXT_WHITE, bx + 178 * ui, prev_y + 56 * ui, pt_big)
    end

    local status_y = prev_y + prev_h + 10 * ui
    local pc = hud_ui.placement_check
    local status_col = (pc and pc.ok) and C_GREEN or C_RED
    local status_prefix = (pc and pc.ok) and "[OK] " or "[!] "
    local status_txt = pc and (lang == "en" and pc.reason_en or pc.reason_zh) or "..."
    if pc and pc.ok and pc.sublevel then
        status_txt = status_txt .. " (" .. tostring(pc.sublevel) .. ")"
    end
    draw_text(hud, status_prefix .. status_txt, status_col, bx + 28 * ui, status_y + 2 * ui, pt_sml)
    draw_text(hud, tr("[Tab] 模式: ", "[Tab] Mode: ") .. (w.compound and tr("双句", "Compound") or tr("单句", "Single")), C_TEXT_GOLD, bx + bw - 260 * ui, status_y + 2 * ui, pt_sml)

    local t1 = tpls[w.t1_idx] or tpls[1]
    local t2 = tpls[w.t2_idx] or tpls[1]
    local t1_has_slot = lexicon.template_has_slot(t1 and t1.id or 1)
    local t2_has_slot = lexicon.template_has_slot(t2 and t2.id or 1)

    local slot_y = status_y + 34 * ui
    local slot_labels = w.compound
        and {
            tr("模板1", "Tpl 1"),
            t1_has_slot and tr("词汇1", "Word 1") or tr("纯语气", "No Word"),
            tr("连词", "Conj"),
            tr("模板2", "Tpl 2"),
            t2_has_slot and tr("词汇2", "Word 2") or tr("纯语气", "No Word"),
        }
        or {
            tr("模板1", "Tpl 1"),
            t1_has_slot and tr("词汇1", "Word 1") or tr("纯语气", "No Word"),
        }
    local pill_gap = 10 * ui
    local pill_w = math.min(186 * ui, math.floor((bw - 56 * ui - pill_gap * 4) / 5))
    local pill_h = 38 * ui
    local sx = bx + 28 * ui
    for idx, sl in ipairs(slot_labels) do
        local active = (w.slot == idx)
        local disabled = ((idx == 2 and not t1_has_slot) or (idx == 5 and not t2_has_slot))
        draw_rect(hud, C_OBS_DARK, sx - 1, slot_y - 1, pill_w + 2, pill_h + 2)
        draw_rect(hud, active and C_SEL_OLIVE or C_PANEL_ALT, sx, slot_y, pill_w, pill_h)
        draw_rect(hud, active and C_GOLD_HI or (disabled and C_STONE_DARK or C_GOLD_SHADE), sx, slot_y + pill_h - 3, pill_w, active and 3 or 2)
        local txt_col = active and C_TEXT_WHITE or (disabled and C_TEXT_MUTED or C_TEXT_DIM)
        draw_text(hud, (active and "> " or "  ") .. sl, txt_col, sx + 12 * ui, slot_y + 5 * ui, pt_med)
        sx = sx + pill_w + pill_gap
    end

    local list_y = slot_y + pill_h + 12 * ui
    local list_h = (by + bh) - list_y - 52 * ui
    local lkey = (lang == "en") and "en" or "zh-Hans"
    local lx = bx + 24 * ui
    local lw = bw - 48 * ui

    if w.slot == 1 or w.slot == 4 then
        local bin = draw_chisel_box(hud, lx, list_y, lw, list_h, "subpanel", ui)
        local cur_idx = (w.slot == 1) and w.t1_idx or w.t2_idx
        local visible_rows = math.max(3, math.floor((list_h - bin * 2 - 8 * ui) / row_h))
        local start_i, end_i = compute_centered_window(cur_idx, #tpls, visible_rows)
        local row_w = lw - bin * 2
        local ry = list_y + bin + 6 * ui
        for i = start_i, end_i do
            local sel = (i == cur_idx)
            if sel then
                draw_rect(hud, C_SEL_OLIVE, lx + bin, ry - 3 * ui, row_w, row_h - 2 * ui)
            end
            draw_text(hud, (sel and "> " or "  ") .. (tpls[i][lkey] or tpls[i].en), C_TEXT_WHITE, lx + bin + 14 * ui, ry + 2 * ui, pt_med)
            ry = ry + row_h
        end
    elseif w.slot == 3 then
        local bin = draw_chisel_box(hud, lx, list_y, lw, list_h, "subpanel", ui)
        local visible_rows = math.max(3, math.floor((list_h - bin * 2 - 8 * ui) / row_h))
        local start_i, end_i = compute_centered_window(w.conj_idx, #conjs, visible_rows)
        local row_w = lw - bin * 2
        local ry = list_y + bin + 6 * ui
        for i = start_i, end_i do
            local c = conjs[i]
            local sel = (i == w.conj_idx)
            if sel then
                draw_rect(hud, C_SEL_OLIVE, lx + bin, ry - 3 * ui, row_w, row_h - 2 * ui)
            end
            local txt = (c[lkey] or c.en):gsub("\n", "")
            if txt == "，" or txt == "," then txt = tr("，（仅换行）", ", (newline only)") end
            draw_text(hud, (sel and "> " or "  ") .. txt, C_TEXT_WHITE, lx + bin + 14 * ui, ry + 2 * ui, pt_med)
            ry = ry + row_h
        end
    else
        local slot_enabled = (w.slot == 2) and t1_has_slot or t2_has_slot
        if not slot_enabled then
            draw_chisel_box(hud, lx, list_y, lw, list_h, "subpanel", ui)
            draw_text(hud, tr("当前模板为纯语气句，无需选词。", "Current template is a standalone phrase; no word needed."),
                C_TEXT_DIM, lx + 36 * ui, list_y + 44 * ui, pt_med)
        else
            local col_gap = 12 * ui
            local left_w = math.floor((lw - col_gap) * 0.36)
            local right_x = lx + left_w + col_gap
            local right_w = lw - left_w - col_gap
            local bin_l = draw_chisel_box(hud, lx, list_y, left_w, list_h, "subpanel", ui)
            local bin_r = draw_chisel_box(hud, right_x, list_y, right_w, list_h, "subpanel", ui)

            local is_w1 = (w.slot == 2)
            local c_idx = is_w1 and w.c1_idx or w.c2_idx
            local w_idx = is_w1 and w.w1_idx or w.w2_idx

            local visible_rows = math.max(3, math.floor((list_h - bin_l * 2 - 8 * ui) / row_h))
            local c_start, c_end = compute_centered_window(c_idx, #cats, visible_rows)
            local c_row_w = left_w - bin_l * 2
            local cy = list_y + bin_l + 6 * ui
            for i = c_start, c_end do
                local cat = cats[i]
                local sel = (i == c_idx)
                if sel then
                    draw_rect(hud, (w.col == 1) and C_SEL_OLIVE or C_SEL_MUTED, lx + bin_l, cy - 3 * ui, c_row_w, row_h - 2 * ui)
                end
                draw_text(hud, (sel and "> " or "  ") .. (cat[lkey] or cat.en), C_TEXT_WHITE, lx + bin_l + 10 * ui, cy + 2 * ui, pt_med)
                cy = cy + row_h
            end

            local cur_cat = cats[c_idx]
            local words = (cur_cat and cur_cat.words) or {}
            local w_start, w_end = compute_centered_window(w_idx, #words, visible_rows)
            local w_row_w = right_w - bin_r * 2
            local wy = list_y + bin_r + 6 * ui
            for i = w_start, w_end do
                local sel = (i == w_idx)
                if sel then
                    draw_rect(hud, (w.col == 2) and C_SEL_OLIVE or C_SEL_MUTED, right_x + bin_r, wy - 3 * ui, w_row_w, row_h - 2 * ui)
                end
                draw_text(hud, (sel and "> " or "  ") .. (words[i][lkey] or words[i].en), C_TEXT_WHITE, right_x + bin_r + 12 * ui, wy + 2 * ui, pt_med)
                wy = wy + row_h
            end
        end
    end

    draw_text(hud, tr("[方向键] 选择/切栏  [Enter] 下一步/刻写  [F9] 立即刻写  [ESC -> 暂停菜单] 可调整建言设置",
        "[Arrows] Nav  [Enter] Next/Place  [F9] Place Now  [ESC -> Pause] Message Settings"),
        C_TEXT_DIM, bx + 28 * ui, by + bh - 38 * ui, pt_sml)
end

local function draw_my_messages_tab(hud, bx, by, bw, bh, ui)
    local pt_big = 24 * ui
    local pt_med = 20 * ui
    local pt_sml = 17 * ui
    local row_h = 46 * ui

    if not store.settings.online then
        draw_chisel_box(hud, bx + 28 * ui, by + 110 * ui, bw - 56 * ui, 180 * ui, "subpanel", ui)
        draw_text(hud, tr("离线状态下无法查看或管理在线建言。", "Offline: cannot view or manage online messages."), C_RED, bx + 56 * ui, by + 175 * ui, pt_big)
        return
    end

    local mine = store.get_own_messages()
    local own_limit = store.get_own_message_limit()
    draw_text(hud, tr(string.format("已发布建言 (%d / %d) - 满 %d 条自动替换最旧未锁定符文", #mine, own_limit, own_limit),
        string.format("Active Messages (%d / %d) - oldest unlocked replaced after %d", #mine, own_limit, own_limit)),
        C_TEXT_DIM, bx + 28 * ui, by + 90 * ui, pt_sml)

    local lx = bx + 24 * ui
    local lw = bw - 48 * ui
    local list_y = by + 124 * ui
    local list_h = bh - 178 * ui
    local bin = draw_chisel_box(hud, lx, list_y, lw, list_h, "subpanel", ui)
    local visible_rows = math.max(3, math.floor((list_h - bin * 2 - 8 * ui) / row_h))

    if #mine == 0 then
        draw_text(hud, tr("暂无已发布的建言。", "You have no active messages yet."), C_TEXT_DIM, lx + bin + 22 * ui, list_y + 42 * ui, pt_med)
    else
        if hud_ui.my_idx > #mine then hud_ui.my_idx = #mine end
        if hud_ui.my_idx < 1 then hud_ui.my_idx = 1 end
        local start_i, end_i = compute_centered_window(hud_ui.my_idx, #mine, visible_rows)
        local row_w = lw - bin * 2
        local ry = list_y + bin + 6 * ui
        for i = start_i, end_i do
            local m = mine[i]
            local sel = (i == hud_ui.my_idx)
            if sel then
                draw_rect(hud, C_SEL_OLIVE, lx + bin, ry - 3 * ui, row_w, row_h - 2 * ui)
            end
            local lock_tag = m.protected and tr("[锁] ", "[LOCK] ") or "[  ] "
            local area_tag = "[" .. tostring(m.sublevel or m.map or "?") .. "] "
            local txt = lexicon.format_single_line(m, store.settings.lang)
            draw_text(hud, (sel and "> " or "  ") .. lock_tag .. area_tag .. txt, C_TEXT_WHITE, lx + bin + 14 * ui, ry + 2 * ui, pt_med)
            ry = ry + row_h
        end
    end

    draw_text(hud, tr("[↑↓] 选择  [P] 锁定/解锁  [Del] 删除  [ESC -> 暂停菜单] 可调整建言设置",
        "[Up/Down] Select  [P] Lock/Unlock  [Del] Delete  [ESC -> Pause] Message Settings"),
        C_TEXT_DIM, bx + 28 * ui, by + bh - 38 * ui, pt_sml)
end

local function draw_messages_menu(hud, sw, sh, ui)
    local bw = math.min(sw * 0.62, 1280 * ui)
    local bh = math.min(sh * 0.68, 760 * ui)
    local bx = (sw - bw) * 0.5
    local by = sh * 0.22
    if (by + bh) > (sh - 16 * ui) then
        bh = sh - by - 16 * ui
    end

    draw_chisel_box(hud, bx, by, bw, bh, "menu", ui)

    local tabs = {
        tr("[1] 撰写建言", "[1] Write"),
        tr("[2] 我的建言", "[2] My Messages"),
    }
    draw_text(hud, tr("建言系统", "MESSAGES"), C_TEXT_GOLD, bx + 28 * ui, by + 19 * ui, 26 * ui)
    local tab_gap = 14 * ui
    local tab_w = math.min(260 * ui, math.floor((bw - 290 * ui - tab_gap) / 2))
    local tab_h = 44 * ui
    local tx = bx + 240 * ui
    local cur_tab = (hud_ui.active_tab == 2) and 2 or 1
    for i, tname in ipairs(tabs) do
        local active = (cur_tab == i)
        draw_rect(hud, C_OBS_DARK, tx - 1, by + 14 * ui - 1, tab_w + 2, tab_h + 2)
        draw_rect(hud, active and C_SEL_OLIVE or C_PANEL_ALT, tx, by + 14 * ui, tab_w, tab_h)
        draw_rect(hud, active and C_GOLD_HI or C_GOLD_SHADE, tx, by + 14 * ui + tab_h - 3, tab_w, active and 3 or 2)
        draw_text(hud, tname, active and C_TEXT_WHITE or C_TEXT_DIM, tx + 20 * ui, by + 21 * ui, 20 * ui)
        tx = tx + tab_w + tab_gap
    end

    draw_chisel_divider(hud, bx + 16 * ui, by + 72 * ui, bw - 32 * ui, false, ui)

    if cur_tab == 1 then
        draw_write_tab(hud, bx, by, bw, bh, ui)
    else
        draw_my_messages_tab(hud, bx, by, bw, bh, ui)
    end
end

-- Standalone Settings Panel (PauseMenu -> 建言设置, 控制选项 style)
local function draw_settings_panel(hud, sw, sh, ui)
    local bw = math.min(sw * 0.62, 1280 * ui)
    local bh = math.min(sh * 0.68, 760 * ui)
    local bx = (sw - bw) * 0.5
    local by = sh * 0.22
    if (by + bh) > (sh - 16 * ui) then
        bh = sh - by - 16 * ui
    end

    draw_chisel_box(hud, bx, by, bw, bh, "menu", ui)

    local title = tr("建言设置", "MESSAGE SETTINGS")
    local est_w = (store.settings.lang == "en") and (220 * ui) or (104 * ui)
    draw_text(hud, title, C_TEXT_GOLD, bx + (bw - est_w) * 0.5, by + 19 * ui, 26 * ui)

    draw_chisel_divider(hud, bx + 16 * ui, by + 68 * ui, bw - 32 * ui, false, ui)

    local s = store.settings
    local opacity = tonumber(s.sign_opacity) or 0.60
    local glow    = tonumber(s.sign_glow) or 0.70
    opacity = math.max(0.20, math.min(1.00, opacity))
    glow    = math.max(0.30, math.min(1.50, glow))

    local mode_lbl = (s.display_mode == "all" and tr("全部显示", "Show All"))
        or (s.display_mode == "mine_only" and tr("仅显示自己的", "Mine Only"))
        or tr("完全隐藏", "Hide All")
    local dens_lbl = (s.density == "minimal" and tr("极稀 (8)", "Minimal (8)"))
        or (s.density == "sparse" and tr("稀疏 (12)", "Sparse (12)"))
        or (s.density == "dense" and tr("极丰 (48)", "Dense (48)"))
        or (s.density == "rich" and tr("丰富 (36)", "Rich (36)"))
        or tr("标准 (24)", "Standard (24)")
    local lang_lbl = (s.lang == "en") and "English" or "简体中文"

    local function key_lbl(action)
        if hud_ui.waiting_rebind_action == action then
            return tr("< 请按新按键... ESC取消 >", "< Press New Key... ESC >")
        end
        return "< " .. store.get_key(action) .. " >"
    end

    local net_note = tr("离线", "Offline")
    local net_col = C_TEXT_MUTED
    if s.online then
        if store.net_status == "connected" then
            net_note = tr("已连接", "Connected")
            net_col = C_GREEN
        elseif store.net_status == "error" then
            net_note = tr("连接失败", "Error")
            net_col = C_RED
        else
            net_note = tr("连接中...", "Connecting")
            net_col = C_TEXT_GOLD
        end
    end

    local rows = {
        { kind = "cycle",  k = tr("1. 显示范围", "1. Display Mode"),       v = "< " .. mode_lbl .. " >" },
        { kind = "cycle",  k = tr("2. 符文密度", "2. Sign Density"),       v = "< " .. dens_lbl .. " >" },
        { kind = "slider", k = tr("3. 符文透明度", "3. Sign Opacity"),     norm = (opacity - 0.20) / 0.80, lbl = string.format("%d%%", math.floor(opacity * 100 + 0.5)) },
        { kind = "slider", k = tr("4. 符文发光度", "4. Sign Glow"),        norm = (glow - 0.30) / 1.20,    lbl = string.format("%d%%", math.floor(glow * 100 + 0.5)) },
        { kind = "toggle", k = tr("5. 过滤极低口碑", "5. Filter Low Quality"), on = (s.filter_low_quality == true) },
        { kind = "cycle",  k = tr("6. 建言词库语言", "6. Message Language"), v = "< " .. lang_lbl .. " >" },
        { kind = "toggle", k = tr("7. 联机状态", "7. Online Mode"),        on = (s.online == true), note = net_note, note_col = net_col },
        { kind = "rebind", k = tr("8. 键位: 打开菜单/设置", "8. Key: Menu / Settings"), v = key_lbl("menu"),      rebind = "menu" },
        { kind = "rebind", k = tr("9. 键位: 阅读地面符文", "9. Key: Read Ground Sign"), v = key_lbl("read"),      rebind = "read" },
        { kind = "rebind", k = tr("10. 键位: 好评按键", "10. Key: Appraise Good"),     v = key_lbl("vote_good"), rebind = "vote_good" },
        { kind = "rebind", k = tr("11. 键位: 差评按键", "11. Key: Appraise Poor"),     v = key_lbl("vote_poor"), rebind = "vote_poor" },
    }

    local lx = bx + 24 * ui
    local lw = bw - 48 * ui
    local list_y = by + 84 * ui
    local list_h = bh - 138 * ui
    local bin = draw_chisel_box(hud, lx, list_y, lw, list_h, "subpanel", ui)

    local pt_med = 20 * ui
    local pt_sml = 17 * ui
    local row_h = 44 * ui
    local visible_rows = math.max(5, math.floor((list_h - bin * 2 - 8 * ui) / row_h))
    local start_i, end_i = compute_centered_window(hud_ui.set_idx, #rows, visible_rows)

    local ctrl_x = bx + bw - 370 * ui
    local ry = list_y + bin + 6 * ui
    for i = start_i, end_i do
        local r = rows[i]
        local sel = (i == hud_ui.set_idx)
        local waiting = (r.rebind ~= nil and hud_ui.waiting_rebind_action == r.rebind)
        if sel then
            draw_rect(hud, C_SEL_OLIVE, lx + bin, ry - 3 * ui, lw - bin * 2, row_h - 2 * ui)
        end
        draw_text(hud, (sel and "> " or "  ") .. r.k, C_TEXT_WHITE, lx + bin + 14 * ui, ry + 4 * ui, pt_med)

        if r.kind == "slider" then
            draw_stone_slider(hud, ctrl_x, ry + 12 * ui, 210 * ui, 14 * ui, r.norm, r.lbl, sel, ui)
        elseif r.kind == "toggle" then
            draw_stone_toggle(hud, ctrl_x, ry + 4 * ui, 180 * ui, 30 * ui, r.on, sel, ui)
            if r.note then
                draw_text(hud, r.note, r.note_col or C_TEXT_DIM, ctrl_x + 196 * ui, ry + 5 * ui, pt_sml)
            end
        else
            local vcol = waiting and C_VOTE_GOOD or (sel and C_TEXT_GOLD or C_TEXT_WHITE)
            draw_text(hud, r.v, vcol, ctrl_x, ry + 4 * ui, pt_med)
        end
        ry = ry + row_h
    end

    draw_text(hud, tr("[↑↓] 选择项  [←→] 调节/切换  [Enter] 修改键位/切换  [ESC] 返回暂停菜单",
        "[Up/Down] Select  [Left/Right] Adjust  [Enter] Rebind/Toggle  [ESC] Back"),
        C_TEXT_DIM, bx + 28 * ui, by + bh - 38 * ui, pt_sml)
end

function hud_ui.on_draw_hud(hud, sw, sh)
    -- Level transitions (load game / return to title) tear down UObjects while
    -- ReceiveDrawHUD keeps firing; touching anything during that window can
    -- crash the process. Stay completely hands-off until the world settles.
    if os.clock() < (hud_ui.world_hold_until or 0) then
        return
    end
    ensure_ui_resources(hud)
    local width = (type(sw) == "number" and sw > 100) and sw or 1920
    local height = (type(sh) == "number" and sh > 100) and sh or 1080
    local ui = math.max(1.0, math.min(width / 1920.0, height / 1080.0))

    if not hud_ui.first_draw_logged then
        hud_ui.first_draw_logged = true
        hud_ui.log_fn(string.format("ReceiveDrawHUD active: %dx%d (ui=%.2f)", width, height, ui))
    end

    local now = os.clock()
    if (now - hud_ui.last_sync_clock) >= 0.50 then
        hud_ui.last_sync_clock = now
        if hud_ui.on_tick_sync then
            pcall(hud_ui.on_tick_sync)
        end
    end
    if (now - hud_ui.last_pulse_clock) >= 0.06 then
        hud_ui.last_pulse_clock = now
        world_signs.update_pulse(now)
        if hud_ui.on_fast_net_poll then
            pcall(hud_ui.on_fast_net_poll)
        end
    end

    local pm = hud_ui.pause_menu_ref
    if is_valid(pm) and not hud_ui.menu_open then
        local ok_vp, in_vp = pcall(function() return pm:IsInViewport() end)
        local ok_vis, vis = pcall(function() return pm:GetVisibility() end)
        if ok_vp and in_vp and ok_vis and vis ~= 1 and vis ~= 2 then
            draw_pause_banner(hud, width, height, ui)
        end
    end

    if hud_ui.menu_open then
        if hud_ui.menu_mode == "settings" then
            draw_settings_panel(hud, width, height, ui)
        else
            draw_messages_menu(hud, width, height, ui)
        end
    elseif hud_ui.reading_msg then
        draw_read_overlay(hud, width, height, ui)
    elseif hud_ui.near_msg and store.settings.online and store.settings.display_mode ~= "hide" then
        draw_interact_prompt(hud, width, height, ui)
    end

    if hud_ui.toast_text and now < hud_ui.toast_until then
        local tw = 560 * ui
        local th = 56 * ui
        local tx = (width - tw) * 0.5
        local ty = hud_ui.menu_open and (height - th - 20 * ui) or (height * 0.24)
        draw_chisel_box(hud, tx, ty, tw, th, "plaque", ui)
        draw_text(hud, hud_ui.toast_text, C_TEXT_WHITE, tx + 32 * ui, ty + 16 * ui, 20 * ui)
    end
end

function hud_ui.try_hook_hud(cached_hud)
    cache_static_ui_refs()
    if hud_ui.hooked then return true end
    local hud = is_valid(cached_hud) and cached_hud or FindFirstOf("FS_HUD_C")
    if not is_valid(hud) then return false end

    local ok = pcall(function()
        RegisterHook("/Game/Player/Assets/Input/FS_HUD.FS_HUD_C:ReceiveDrawHUD", function(self_hud, size_x, size_y)
            local sw = (type(size_x) == "userdata" and size_x:get()) or size_x
            local sh = (type(size_y) == "userdata" and size_y:get()) or size_y
            hud_ui.on_draw_hud(self_hud:get(), sw, sh)
        end)
    end)
    if ok then
        hud_ui.hooked = true
        hud_ui.log_fn("Hooked FS_HUD_C:ReceiveDrawHUD successfully")
        return true
    end
    return false
end

function hud_ui.set_menu_open(open, player, pc, cached_hud, mode)
    cache_static_ui_refs()
    hud_ui.menu_open = open
    hud_ui.waiting_rebind_action = nil
    if open then
        hud_ui.reading_msg = nil
        hud_ui.placement_check = world_signs.check_placement(player)

        local pm = hud_ui.pause_menu_ref
        if is_valid(pm) then
            local ok_vp, in_vp = pcall(function() return pm:IsInViewport() end)
            local ok_vis, vis = pcall(function() return pm:GetVisibility() end)
            if ok_vp and in_vp and ok_vis and vis ~= 1 and vis ~= 2 then
                hud_ui.opened_from_pause = true
                pcall(function() pm:SetVisibility(2) end)
            else
                hud_ui.opened_from_pause = false
            end
        else
            hud_ui.opened_from_pause = false
        end

        hud_ui.menu_mode = mode or (hud_ui.opened_from_pause and "settings" or "messages")
        if hud_ui.menu_mode == "messages" and hud_ui.active_tab > 2 then
            hud_ui.active_tab = 1
        end

        if is_valid(cached_hud) then
            pcall(function() cached_hud.bShowHUD = true end)
        end
        if is_valid(pc) then
            pcall(function() pc:SetIgnoreLookInput(true) end)
            pcall(function() pc:SetIgnoreMoveInput(true) end)
        end
        local kgs = is_valid(hud_ui.kgs) and hud_ui.kgs or StaticFindObject("/Script/Engine.Default__GameplayStatics")
        if is_valid(kgs) and is_valid(player) then
            pcall(function() kgs:SetGamePaused(player, true) end)
        end
    else
        if is_valid(pc) then
            pcall(function() pc:SetIgnoreLookInput(false) end)
            pcall(function() pc:SetIgnoreMoveInput(false) end)
        end
        if hud_ui.opened_from_pause and is_valid(hud_ui.pause_menu_ref) then
            pcall(function() hud_ui.pause_menu_ref:SetVisibility(4) end)
        else
            local kgs = is_valid(hud_ui.kgs) and hud_ui.kgs or StaticFindObject("/Script/Engine.Default__GameplayStatics")
            if is_valid(kgs) and is_valid(player) then
                pcall(function() kgs:SetGamePaused(player, false) end)
            end
        end
        hud_ui.opened_from_pause = false
    end
end

function hud_ui.open_settings(player, pc, cached_hud)
    hud_ui.set_menu_open(true, player, pc, cached_hud, "settings")
end

return hud_ui
