-- QDSoulsMessages - Phase 2 Asynchronous Online Client Entry Point
-- Strictly game-thread-safe, zero per-frame UObject scans, keyboard-driven (default G/H/J/K).

local UEHelpers = require("UEHelpers")
local mod_paths = require("mod_paths")
local lexicon = require("lexicon")
local net_client = require("net_client")
local store = require("store")
local world_signs = require("world_signs")
local hud_ui = require("hud_ui")

local LOG_PATH = mod_paths.log

local function log_line(msg)
    local ts = os.date("%Y-%m-%d %H:%M:%S")
    local line = string.format("[%s] [QDSoulsMessages] %s", ts, tostring(msg))
    print(line)
    local f = io.open(LOG_PATH, "a")
    if f then
        f:write(line .. "\n")
        f:close()
    end
end

world_signs.log_fn = log_line
hud_ui.log_fn = log_line
net_client.log_fn = log_line

local function is_valid(obj)
    if obj == nil then return false end
    local ok, valid = pcall(function() return obj:IsValid() end)
    return ok and valid == true
end

-- Cached object references
local cached_player = nil
local cached_pc = nil
local cached_hud = nil
local cached_world = nil
local last_lookup_clock = -10.0

local function refresh_cached_refs(force)
    local now = os.clock()
    if not force and is_valid(cached_player) and is_valid(cached_pc) and is_valid(cached_hud) then
        return
    end
    if not force and (now - last_lookup_clock) < 2.0 then
        return
    end
    last_lookup_clock = now

    if not is_valid(cached_player) then
        cached_player = FindFirstOf("FS_PlayerChar_C")
    end
    if not is_valid(cached_pc) then
        cached_pc = FindFirstOf("FS_PlayerController_BP_C")
        if not is_valid(cached_pc) then
            cached_pc = UEHelpers.GetPlayerController()
        end
    end
    if not is_valid(cached_hud) then
        cached_hud = FindFirstOf("FS_HUD_C")
    end
    if is_valid(cached_player) then
        local ok_w, w = pcall(function() return cached_player:GetWorld() end)
        if ok_w and is_valid(w) then
            cached_world = w
        end
    end
end

-- Initialize lexicon, store & async Phase 2 network agent
local ok_lex, err_lex = lexicon.load()
log_line("Lexicon loaded: " .. tostring(ok_lex) .. (err_lex and (" err=" .. err_lex) or ""))
store.load()
store.init_network()
world_signs.apply_visual_settings(store.settings.sign_opacity, store.settings.sign_glow)
log_line(string.format("Store loaded: online=%s (%s), mode=%s, lang=%s, opacity=%.2f, glow=%.2f, keys=(menu=%s,read=%s,good=%s,poor=%s)",
    tostring(store.settings.online), tostring(store.net_status), tostring(store.settings.display_mode), tostring(store.settings.lang),
    tonumber(store.settings.sign_opacity) or 0.60, tonumber(store.settings.sign_glow) or 0.70,
    store.get_key("menu"), store.get_key("read"), store.get_key("vote_good"), store.get_key("vote_poor")))

local last_logged_net_err = nil

local function render_visible_world_signs(map_name, p_loc)
    if not is_valid(cached_world) or not p_loc then return end
    local visible = store.query_visible(map_name, { x = p_loc.X, y = p_loc.Y, z = p_loc.Z })
    world_signs.sync_signs(cached_world, visible)
end

local function refresh_world_sync()
    if os.clock() < (hud_ui.world_hold_until or 0) then
        return
    end
    net_client.poll()
    refresh_cached_refs(false)
    if is_valid(cached_hud) then
        hud_ui.try_hook_hud(cached_hud)
    end

    if not is_valid(cached_player) then
        world_signs.clear_all()
        hud_ui.near_msg = nil
        hud_ui.reading_msg = nil
        return
    end

    if not is_valid(cached_world) then
        local ok_w, w = pcall(function() return cached_player:GetWorld() end)
        if ok_w and is_valid(w) then cached_world = w end
    end
    if not is_valid(cached_world) then return end

    local ok_loc, p_loc = pcall(function() return cached_player:K2_GetActorLocation() end)
    if not ok_loc or not p_loc then return end

    local wname = tostring(cached_world:GetFullName())
    local map_name = wname:match("/([^/%.]+)%.") or "Ruins_Level_00"
    if map_name == "title_screen" or map_name == "Entry" then
        world_signs.clear_all()
        hud_ui.near_msg = nil
        hud_ui.reading_msg = nil
        return
    end

    if store.settings.online then
        local _, cx, cy = store.compute_cell(p_loc.X, p_loc.Y)
        store.sync_area(map_name, cx, cy, false, function(ok_sync, err_sync)
            if ok_sync then
                last_logged_net_err = nil
                if is_valid(cached_player) then
                    local ok_l2, pl2 = pcall(function() return cached_player:K2_GetActorLocation() end)
                    if ok_l2 and pl2 then
                        render_visible_world_signs(map_name, pl2)
                    end
                end
            elseif err_sync and err_sync ~= last_logged_net_err then
                last_logged_net_err = err_sync
                log_line("Cloud sync warning: " .. tostring(err_sync))
            end
        end)
    end

    render_visible_world_signs(map_name, p_loc)

    if not hud_ui.menu_open then
        local near_m, _ = world_signs.find_nearest_readable(cached_player)
        hud_ui.near_msg = near_m
        if hud_ui.reading_msg and hud_ui.reading_msg.pos then
            local dx = hud_ui.reading_msg.pos.x - p_loc.X
            local dy = hud_ui.reading_msg.pos.y - p_loc.Y
            local dz = hud_ui.reading_msg.pos.z - p_loc.Z
            if (dx * dx + dy * dy + dz * dz) > (260.0 * 260.0) or not store.settings.online then
                hud_ui.reading_msg = nil
            end
        end
    end
end

local post_tick_sync_hook = nil
hud_ui.on_tick_sync = function()
    refresh_world_sync()
    if post_tick_sync_hook then
        pcall(post_tick_sync_hook)
    end
end
hud_ui.on_fast_net_poll = function()
    if next(net_client.pending) ~= nil then
        net_client.poll()
    end
end

local write_in_flight = false

local function place_current_draft()
    if not store.settings.online then
        hud_ui.show_toast("离线状态无法刻写", "Offline: cannot write", 2.0)
        return
    end
    if write_in_flight then
        return
    end
    refresh_cached_refs(false)
    local check = world_signs.check_placement(cached_player)
    hud_ui.placement_check = check
    if not check.ok then
        hud_ui.show_toast(check.reason_zh, check.reason_en, 2.5)
        return
    end

    local draft = hud_ui.build_draft_msg()
    draft.map = check.map
    draft.sublevel = check.sublevel
    draft.pos = check.pos
    draft.normal = check.normal
    draft.yaw = check.yaw

    write_in_flight = true
    hud_ui.show_toast("正在上传建言...", "Uploading message...", 1.5)
    store.create_message_async(draft, function(created, err)
        write_in_flight = false
        if not created then
            if err == "limit_all_protected" then
                local own_limit = store.get_own_message_limit()
                hud_ui.show_toast(string.format("已达%d条上限且全部已锁定，请先删除或解锁一条", own_limit),
                    string.format("%d-message limit reached (all locked)", own_limit), 3.0)
            elseif err == "rate_limited" then
                hud_ui.show_toast("刻写过于频繁，请稍后再试", "Rate limited: wait a few seconds", 2.5)
            else
                hud_ui.show_toast("刻写失败（网络异常）", "Failed to place: " .. tostring(err), 2.5)
            end
            return
        end

        log_line("Placed cloud message " .. tostring(created.id) .. " at " .. tostring(created.sublevel))
        hud_ui.set_menu_open(false, cached_player, cached_pc, cached_hud)
        refresh_world_sync()
        hud_ui.show_toast("已刻写建言", "Message placed", 2.0)
    end)
end

local function delete_selected_message()
    if not store.settings.online then return end
    local mine = store.get_own_messages()
    local target = mine[hud_ui.my_idx]
    if target then
        store.delete_message_async(target.id, function(ok_del, err)
            if not ok_del then
                hud_ui.show_toast("删除失败（网络异常）", "Delete failed: " .. tostring(err), 2.0)
                return
            end
            local rem = store.get_own_messages()
            if hud_ui.my_idx > #rem then
                hud_ui.my_idx = math.max(1, #rem)
            end
            refresh_world_sync()
            hud_ui.show_toast("已删除建言", "Message deleted", 1.5)
        end)
    end
end

local function toggle_lock_selected_message()
    if not store.settings.online then return end
    local mine = store.get_own_messages()
    local target = mine[hud_ui.my_idx]
    if target then
        store.toggle_protect_async(target.id, function(ok_prot, locked, err)
            if not ok_prot then
                hud_ui.show_toast("锁定操作失败", "Lock toggle failed: " .. tostring(err), 2.0)
                return
            end
            hud_ui.show_toast(locked and "已锁定保护" or "已解除保护", locked and "Message locked" or "Message unlocked", 1.5)
        end)
    end
end

local REBIND_KEYS = {
    "G", "H", "F", "J", "K", "L", "M", "N", "O", "P",
    "R", "T", "U", "V", "X", "Y", "Z", "B", "C", "Q", "E",
    "F5", "F6", "F7", "F8", "F9", "F10",
}

local SETTINGS_REBIND_ACTIONS = {
    [8] = "menu",
    [9] = "read",
    [10] = "vote_good",
    [11] = "vote_poor",
}

local function step_float_setting(cur, delta, min_v, max_v, step_v)
    local next_v = (tonumber(cur) or min_v) + delta * step_v
    next_v = math.max(min_v, math.min(max_v, next_v))
    return math.floor(next_v * 100.0 + 0.5) / 100.0
end

local function cycle_preset_key(action, delta)
    local cur = store.get_key(action)
    local idx = 1
    for i, kn in ipairs(REBIND_KEYS) do
        if kn == cur then idx = i; break end
    end
    local next_idx = ((idx - 1 + delta) % #REBIND_KEYS) + 1
    store.settings.keys[action] = REBIND_KEYS[next_idx]
end

local function handle_menu_nav(dir)
    if not hud_ui.menu_open or hud_ui.waiting_rebind_action then return end
    if hud_ui.menu_mode == "settings" then
        local total_rows = 11
        if dir == "up" then
            hud_ui.set_idx = (hud_ui.set_idx > 1) and (hud_ui.set_idx - 1) or total_rows
        elseif dir == "down" then
            hud_ui.set_idx = (hud_ui.set_idx < total_rows) and (hud_ui.set_idx + 1) or 1
        elseif dir == "left" or dir == "right" or dir == "enter" then
            local s = store.settings
            local delta = (dir == "left") and -1 or 1
            local rebind_act = SETTINGS_REBIND_ACTIONS[hud_ui.set_idx]
            if rebind_act then
                if dir == "enter" then
                    hud_ui.waiting_rebind_action = rebind_act
                    return
                else
                    cycle_preset_key(rebind_act, delta)
                end
            elseif hud_ui.set_idx == 1 then
                local modes = { "all", "mine_only", "hide" }
                local cur = (s.display_mode == "mine_only" and 2) or (s.display_mode == "hide" and 3) or 1
                s.display_mode = modes[((cur - 1 + delta) % 3) + 1]
                store.invalidate_sync_cache()
            elseif hud_ui.set_idx == 2 then
                local dens = { "minimal", "sparse", "standard", "rich", "dense" }
                local cur = 3
                for i, v in ipairs(dens) do
                    if s.density == v then cur = i; break end
                end
                s.density = dens[((cur - 1 + delta) % #dens) + 1]
                store.invalidate_sync_cache()
            elseif hud_ui.set_idx == 3 then
                s.sign_opacity = step_float_setting(s.sign_opacity or 0.60, delta, 0.20, 1.00, 0.10)
                world_signs.apply_visual_settings(s.sign_opacity, s.sign_glow)
            elseif hud_ui.set_idx == 4 then
                s.sign_glow = step_float_setting(s.sign_glow or 0.70, delta, 0.30, 1.50, 0.10)
                world_signs.apply_visual_settings(s.sign_opacity, s.sign_glow)
            elseif hud_ui.set_idx == 5 then
                s.filter_low_quality = not s.filter_low_quality
                store.invalidate_sync_cache()
            elseif hud_ui.set_idx == 6 then
                s.lang = (s.lang == "en") and "zh-Hans" or "en"
            elseif hud_ui.set_idx == 7 then
                s.online = not s.online
                if not s.online then
                    store.remote_messages = {}
                    store.net_status = "offline"
                    world_signs.clear_all()
                else
                    store.init_network()
                    store.invalidate_sync_cache()
                end
            end
            store.save_settings()
            refresh_world_sync()
        end
    elseif hud_ui.active_tab == 1 then
        if not store.settings.online then return end
        local w = hud_ui.write
        local tpls = lexicon.get_templates()
        local conjs = lexicon.get_conjunctions()
        local cats = lexicon.get_categories()
        local max_slot = w.compound and 5 or 2

        local function is_slot_enabled(s)
            if s == 2 then
                local t1 = tpls[w.t1_idx] or tpls[1]
                return lexicon.template_has_slot(t1 and t1.id or 1)
            elseif s == 5 then
                local t2 = tpls[w.t2_idx] or tpls[1]
                return lexicon.template_has_slot(t2 and t2.id or 1)
            end
            return true
        end

        if dir == "left" then
            if (w.slot == 2 or w.slot == 5) and w.col == 2 and is_slot_enabled(w.slot) then
                w.col = 1
            else
                repeat
                    w.slot = (w.slot > 1) and (w.slot - 1) or max_slot
                until is_slot_enabled(w.slot)
                w.col = 1
            end
        elseif dir == "right" then
            if (w.slot == 2 or w.slot == 5) and w.col == 1 and is_slot_enabled(w.slot) then
                w.col = 2
            else
                repeat
                    w.slot = (w.slot < max_slot) and (w.slot + 1) or 1
                until is_slot_enabled(w.slot)
                w.col = 1
            end
        elseif dir == "up" or dir == "down" then
            local delta = (dir == "up") and -1 or 1
            local function wrap(idx, n)
                if n <= 0 then return 1 end
                return ((idx - 1 + delta) % n) + 1
            end
            if w.slot == 1 then
                w.t1_idx = wrap(w.t1_idx, #tpls)
            elseif w.slot == 4 then
                w.t2_idx = wrap(w.t2_idx, #tpls)
            elseif w.slot == 3 then
                w.conj_idx = wrap(w.conj_idx, #conjs)
            elseif w.slot == 2 and is_slot_enabled(2) then
                if w.col == 1 then
                    w.c1_idx = wrap(w.c1_idx, #cats)
                    w.w1_idx = 1
                else
                    local words = (cats[w.c1_idx] and cats[w.c1_idx].words) or {}
                    w.w1_idx = wrap(w.w1_idx, #words)
                end
            elseif w.slot == 5 and is_slot_enabled(5) then
                if w.col == 1 then
                    w.c2_idx = wrap(w.c2_idx, #cats)
                    w.w2_idx = 1
                else
                    local words = (cats[w.c2_idx] and cats[w.c2_idx].words) or {}
                    w.w2_idx = wrap(w.w2_idx, #words)
                end
            end
        elseif dir == "enter" then
            if (w.slot == 2 or w.slot == 5) and w.col == 1 and is_slot_enabled(w.slot) then
                w.col = 2
            else
                local next_s = nil
                for s = w.slot + 1, max_slot do
                    if is_slot_enabled(s) then
                        next_s = s
                        break
                    end
                end
                if next_s then
                    w.slot = next_s
                    w.col = 1
                else
                    place_current_draft()
                end
            end
        elseif dir == "tab" then
            w.compound = not w.compound
            if not w.compound and w.slot > 2 then
                w.slot = 1
            end
        end
    elseif hud_ui.active_tab == 2 then
        local mine = store.get_own_messages()
        if #mine == 0 then return end
        if dir == "up" then
            hud_ui.my_idx = (hud_ui.my_idx > 1) and (hud_ui.my_idx - 1) or #mine
        elseif dir == "down" then
            hud_ui.my_idx = (hud_ui.my_idx < #mine) and (hud_ui.my_idx + 1) or 1
        end
    end
end

local function is_pause_menu_visible()
    local pm = hud_ui.pause_menu_ref
    if not is_valid(pm) then return false end
    local ok_vp, in_vp = pcall(function() return pm:IsInViewport() end)
    local ok_vis, vis = pcall(function() return pm:GetVisibility() end)
    return ok_vp and in_vp and ok_vis and vis ~= 1 and vis ~= 2
end

local ensure_pause_menu_hooked

-- Central dispatcher for all rebindable keys
local function on_rebindable_key(key_name)
    -- 1. Key-rebinding capture mode
    if hud_ui.menu_open and hud_ui.waiting_rebind_action then
        local act = hud_ui.waiting_rebind_action
        store.settings.keys[act] = key_name
        store.save_settings()
        hud_ui.waiting_rebind_action = nil
        hud_ui.show_toast("键位已修改为 [" .. key_name .. "]", "Key rebound to [" .. key_name .. "]", 2.0)
        return
    end

    -- 2. Menu-open context shortcuts
    if hud_ui.menu_open then
        if key_name == store.get_key("menu") then
            refresh_cached_refs(false)
            hud_ui.set_menu_open(false, cached_player, cached_pc, cached_hud)
            return
        elseif hud_ui.menu_mode ~= "settings" and hud_ui.active_tab == 1 and key_name == "F9" then
            place_current_draft()
            return
        elseif hud_ui.menu_mode ~= "settings" and hud_ui.active_tab == 2 and key_name == "P" then
            toggle_lock_selected_message()
            return
        end
        return
    end

    -- 3. Read-overlay context (same open key closes; Good / Poor keys vote; 0.15s open debounce)
    if hud_ui.reading_msg then
        if (os.clock() - hud_ui.reading_opened_at) < 0.15 then
            return
        end
        if key_name == store.get_key("read") then
            hud_ui.reading_msg = nil
            return
        elseif hud_ui.reading_msg.is_mine and
            (key_name == store.get_key("vote_good") or key_name == store.get_key("vote_poor")) then
            hud_ui.show_toast("不能评价自己刻下的谏言", "You cannot appraise your own message", 1.5)
            return
        elseif key_name == store.get_key("vote_good") then
            local msg_ref = hud_ui.reading_msg
            if msg_ref.my_vote == 1 then return end
            store.vote_message_async(msg_ref.id, 1, function(changed, new_v, err)
                if err then
                    hud_ui.show_toast("评价失败（网络异常）", "Appraisal failed", 1.5)
                    return
                end
                msg_ref.my_vote = new_v
                if changed then
                    hud_ui.show_toast("已给出好评", "Appraised: Good", 1.5)
                end
            end)
            return
        elseif key_name == store.get_key("vote_poor") then
            local msg_ref = hud_ui.reading_msg
            if msg_ref.my_vote == -1 then return end
            store.vote_message_async(msg_ref.id, -1, function(changed, new_v, err)
                if err then
                    hud_ui.show_toast("评价失败（网络异常）", "Appraisal failed", 1.5)
                    return
                end
                msg_ref.my_vote = new_v
                if changed then
                    hud_ui.show_toast("已给出差评", "Appraised: Poor", 1.5)
                end
            end)
            return
        end
        return
    end

    -- 4. Normal gameplay or PauseMenu
    if key_name == store.get_key("menu") then
        refresh_cached_refs(true)
        ensure_pause_menu_hooked()
        hud_ui.try_hook_hud(cached_hud)
        if not is_valid(cached_player) then return end
        local mode = is_pause_menu_visible() and "settings" or "messages"
        hud_ui.set_menu_open(true, cached_player, cached_pc, cached_hud, mode)
        return
    end

    if key_name == store.get_key("read") and not is_pause_menu_visible() then
        refresh_cached_refs(false)
        local near_m, _ = world_signs.find_nearest_readable(cached_player)
        if near_m then
            hud_ui.reading_msg = near_m
            hud_ui.reading_opened_at = os.clock()
        end
    end
end

local function bind_safe(key, fn)
    if not key then
        log_line("WARNING: nil key in bind_safe")
        return
    end
    RegisterKeyBind(key, function()
        ExecuteInGameThread(function()
            local ok, err = pcall(fn)
            if not ok then
                log_line("KeyBind error: " .. tostring(err))
            end
        end)
    end)
end

-- Register rebindable key pool
for _, kname in ipairs(REBIND_KEYS) do
    local kobj = Key[kname]
    if kobj then
        bind_safe(kobj, function() on_rebindable_key(kname) end)
    end
end

local injected_pause_btn = nil
local injected_pause_btn_name = nil
local injected_pause_owner_name = nil
local fs_button_hook_registered = false
local pause_open_hooked = false
local pause_new_obj_hooked = false
local last_logged_pm_name = nil
-- UMG pause-menu row injection proved unstable across menu rebuilds and level
-- transitions; keep the persistent HUD banner instead.
local PAUSE_MENU_INJECTION_ENABLED = false

local function construct_umg_widget(cls, outer, wbl, pc, prefer_wbl)
    if prefer_wbl and is_valid(wbl) then
        local ok_w, w = pcall(function() return wbl:Create(outer, cls, pc) end)
        if ok_w and is_valid(w) then return w, "wbl:Create" end
    end
    local ok_s, w2 = pcall(function() return StaticConstructObject(cls, outer) end)
    if ok_s and is_valid(w2) then return w2, "StaticConstructObject" end
    return nil, tostring(w2)
end

local function widget_class_name(w)
    local ok, n = pcall(function() return w:GetClass():GetFName():ToString() end)
    return ok and tostring(n) or "?"
end

local function resolve_pause_anchor(pm)
    local candidates = {
        "OptionsButton", "OptionsButton_1", "ContinueButton", "Guides",
        "Challenges", "JournalButton", "PhotoMode", "Button_0",
        "QuitToDesktopButton", "QuitTomenuButton", "SkipCutsceneButton",
    }
    for _, cand in ipairs(candidates) do
        local w = nil
        pcall(function() w = pm:GetWidgetFromName(FName(cand)) end)
        if not is_valid(w) then
            local ok_p, prop = pcall(function() return pm[cand] end)
            if ok_p then w = prop end
        end
        if is_valid(w) then
            return w, cand
        end
    end
    return nil, nil
end

-- One-shot diagnostic dump of the live PauseMenu widget hierarchy (kept for troubleshooting).
local pause_tree_dumped = {}
local function dump_pause_widget_tree(pm)
    local pm_name = tostring(pm:GetFullName())
    if pause_tree_dumped[pm_name] then return end
    pause_tree_dumped[pm_name] = true
    log_line("PauseMenu tree begin: " .. pm_name)
    local visited = {}
    local function dump(w, depth)
        if not is_valid(w) or depth > 10 then return end
        local full = "?"
        pcall(function() full = tostring(w:GetFullName()) end)
        if visited[full] then return end
        visited[full] = true
        local nm, vis = "?", "?"
        pcall(function() nm = w:GetFName():ToString() end)
        pcall(function() vis = tostring(w:GetVisibility()) end)
        local parent_note = ""
        pcall(function()
            local s = w.Slot
            if is_valid(s) then
                local p = s.Parent
                if is_valid(p) then
                    parent_note = string.format(" parent=%s[%s]",
                        tostring(p:GetFName():ToString()), widget_class_name(p))
                end
            end
        end)
        log_line(string.rep("  ", depth) .. string.format("%s [%s] vis=%s%s",
            nm, widget_class_name(w), vis, parent_note))
        local wt = nil
        pcall(function() wt = w.WidgetTree end)
        if is_valid(wt) then
            local root = nil
            pcall(function() root = wt.RootWidget end)
            if is_valid(root) and root ~= w then
                dump(root, depth + 1)
            end
        end
        local cnt = nil
        pcall(function() cnt = w:GetChildrenCount() end)
        if type(cnt) == "number" and cnt > 0 then
            for i = 0, cnt - 1 do
                local ch = nil
                pcall(function() ch = w:GetChildAt(i) end)
                if is_valid(ch) then
                    dump(ch, depth + 1)
                end
            end
        end
    end
    dump(pm, 0)
    log_line("PauseMenu tree end")
end

local function try_inject_pause_button(pm)
    if not PAUSE_MENU_INJECTION_ENABLED then
        hud_ui.pause_button_injected = false
        return false
    end
    if not is_valid(pm) then
        log_line("PauseMenu inject skipped: invalid PauseMenu_C")
        return false
    end
    local pm_name = tostring(pm:GetFullName())
    if injected_pause_owner_name == pm_name and is_valid(injected_pause_btn) then
        hud_ui.pause_button_injected = true
        return true
    end
    hud_ui.pause_button_injected = false
    log_line("PauseMenu inject start: " .. pm_name)
    dump_pause_widget_tree(pm)

    local ok, err = pcall(function()
        local opt_btn, anchor_name = resolve_pause_anchor(pm)
        if not is_valid(opt_btn) then error("no valid pause menu anchor button") end
        log_line("PauseMenu anchor: " .. tostring(anchor_name))
        local opt_slot = opt_btn.Slot
        if not is_valid(opt_slot) then error("anchor.Slot invalid") end
        local anchor_parent = opt_slot.Parent
        if not is_valid(anchor_parent) then error("anchor slot parent invalid") end
        local insert_after = opt_btn
        local vbox = anchor_parent
        if widget_class_name(anchor_parent) == "SizeBox" then
            local sb_slot = anchor_parent.Slot
            if not is_valid(sb_slot) or not is_valid(sb_slot.Parent) then
                error("SizeBox.Slot invalid")
            end
            vbox = sb_slot.Parent
            insert_after = anchor_parent
        end
        log_line(string.format("PauseMenu container: %s[%s] insert after %s",
            tostring(vbox:GetFName():ToString()), widget_class_name(vbox),
            tostring(insert_after:GetFName():ToString())))

        local wbl = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
        local sb_cls = StaticFindObject("/Script/UMG.SizeBox")
        local btn_cls = StaticFindObject("/Game/UI/UI_Style/FS_Button.FS_Button_C")
        if not is_valid(btn_cls) then
            pcall(function() btn_cls = LoadAsset("/Game/UI/UI_Style/FS_Button.FS_Button_C") end)
        end
        local border_cls = StaticFindObject("/Script/UMG.Border")
        local txt_cls = StaticFindObject("/Script/CommonUI.CommonTextBlock")
        if not is_valid(sb_cls) or not is_valid(btn_cls) or not is_valid(border_cls) or not is_valid(txt_cls) then
            error(string.format("missing classes sb=%s btn=%s brd=%s txt=%s",
                tostring(is_valid(sb_cls)), tostring(is_valid(btn_cls)),
                tostring(is_valid(border_cls)), tostring(is_valid(txt_cls))))
        end

        refresh_cached_refs(false)
        local pc = cached_pc
        local sb, sb_how = construct_umg_widget(sb_cls, pm, wbl, pc, false)
        local btn, btn_how = construct_umg_widget(btn_cls, pm, wbl, pc, true)
        local brd, brd_how = construct_umg_widget(border_cls, pm, wbl, pc, false)
        local txt, txt_how = construct_umg_widget(txt_cls, pm, wbl, pc, false)
        log_line(string.format("PauseMenu construct widgets: sb=%s(%s) btn=%s(%s) brd=%s(%s) txt=%s(%s)",
            tostring(is_valid(sb)), sb_how, tostring(is_valid(btn)), btn_how,
            tostring(is_valid(brd)), brd_how, tostring(is_valid(txt)), txt_how))
        if not is_valid(sb) or not is_valid(btn) or not is_valid(brd) or not is_valid(txt) then
            error("widget construction returned invalid object")
        end

        pcall(function() sb:SetWidthOverride(500.0) end)
        pcall(function() sb:SetHeightOverride(50.0) end)
        pcall(function()
            if opt_btn.Style then btn:SetStyle(opt_btn.Style) end
        end)

        local opt_sub = nil
        pcall(function() opt_sub = opt_btn:GetContentForSlot(FName("Subcontent")) end)
        pcall(function()
            brd:SetBrushColor({ R = 1.0, G = 1.0, B = 1.0, A = 0.0 })
            if is_valid(opt_sub) and opt_sub.BrushColor then
                brd:SetBrushColor(opt_sub.BrushColor)
            end
            brd:SetPadding({ Left = 0.0, Top = 1.0, Right = 0.0, Bottom = 0.0 })
        end)

        local label_str = (store.settings.lang == "en") and "Message Settings" or "建言设置"
        local ok_txt, txt_err = pcall(function()
            local ok_ft, ft = pcall(function() return FText(label_str) end)
            if ok_ft and ft ~= nil then
                txt:SetText(ft)
            else
                local ktl = StaticFindObject("/Script/Engine.Default__KismetTextLibrary")
                if is_valid(ktl) then
                    txt:SetText(ktl:Conv_StringToText(label_str))
                else
                    txt:SetText(label_str)
                end
            end
        end)
        if not ok_txt then
            log_line("PauseMenu SetText warn: " .. tostring(txt_err))
        end

        local txt_style_set = false
        pcall(function()
            if is_valid(opt_sub) and opt_sub.GetContent then
                local opt_txt = opt_sub:GetContent()
                if is_valid(opt_txt) and opt_txt.Style then
                    txt:SetStyle(opt_txt.Style)
                    txt_style_set = true
                end
            end
            if not txt_style_set then
                local def_style = StaticFindObject("/Game/UI/UI_Style/FontStyles/DefaultTextStyle.DefaultTextStyle_C")
                if not is_valid(def_style) then
                    def_style = LoadAsset("/Game/UI/UI_Style/FontStyles/DefaultTextStyle.DefaultTextStyle_C")
                end
                if is_valid(def_style) then
                    txt:SetStyle(def_style)
                    txt_style_set = true
                end
            end
        end)

        local ok_set1 = pcall(function() brd:SetContent(txt) end)
        local ok_set2 = pcall(function() btn:SetContentForSlot(FName("Subcontent"), brd) end)
        local ok_set3 = pcall(function() sb:SetContent(btn) end)

        local attached_how = "none"
        local ok_ins, ins_res = pcall(function()
            local idx = vbox:GetChildIndex(insert_after)
            if type(idx) == "number" and idx >= 0 and vbox.InsertChildAt then
                vbox:InsertChildAt(idx + 1, sb)
                return idx + 1
            end
            return nil
        end)
        if ok_ins and ins_res ~= nil then
            attached_how = "InsertChildAt@" .. tostring(ins_res)
        else
            local ok_add, slot_res = pcall(function() return vbox:AddChildToVerticalBox(sb) end)
            if not ok_add or not is_valid(slot_res) then
                error("AddChildToVerticalBox failed: " .. tostring(slot_res))
            end
            attached_how = "AddChildToVerticalBox"
        end
        log_line(string.format("PauseMenu attach: content=(%s,%s,%s) style=%s via=%s",
            tostring(ok_set1), tostring(ok_set2), tostring(ok_set3), tostring(txt_style_set), attached_how))

        injected_pause_btn = btn
        injected_pause_btn_name = tostring(btn:GetFullName())
        injected_pause_owner_name = pm_name

        if not fs_button_hook_registered then
            local function on_btn_clicked(self)
                if not is_valid(injected_pause_btn) then return end
                local ok_n, fn = pcall(function() return tostring(self:GetFullName()) end)
                if ok_n and fn == injected_pause_btn_name then
                    ExecuteInGameThread(function()
                        log_line("PauseMenu injected button clicked -> opening settings")
                        refresh_cached_refs(true)
                        hud_ui.try_hook_hud(cached_hud)
                        if is_valid(cached_player) then
                            hud_ui.set_menu_open(true, cached_player, cached_pc, cached_hud, "settings")
                        end
                    end)
                end
            end

            local hook_target = "/Game/UI/UI_Style/FS_Button.FS_Button_C:BP_OnClicked"
            local ok_hk, hk_err = pcall(function() RegisterHook(hook_target, on_btn_clicked) end)
            if not ok_hk then
                hook_target = "/Script/CommonUI.CommonButtonBase:BP_OnClicked"
                ok_hk, hk_err = pcall(function() RegisterHook(hook_target, on_btn_clicked) end)
            end
            fs_button_hook_registered = ok_hk
            log_line("PauseMenu click hook (" .. hook_target .. ") -> " .. tostring(ok_hk) .. (ok_hk and "" or (" err=" .. tostring(hk_err))))
        end

        hud_ui.pause_button_injected = fs_button_hook_registered
    end)

    log_line("PauseMenu inject result: pause_button_injected=" .. tostring(hud_ui.pause_button_injected) .. (ok and "" or (" err=" .. tostring(err))))
    return hud_ui.pause_button_injected
end

ensure_pause_menu_hooked = function()
    local pm = hud_ui.pause_menu_ref
    if not is_valid(pm) then
        local ok_f, found = pcall(function() return FindFirstOf("PauseMenu_C") end)
        if ok_f and is_valid(found) then
            pm = found
            hud_ui.pause_menu_ref = pm
        end
    end

    if is_valid(pm) then
        local pm_name = tostring(pm:GetFullName())
        if last_logged_pm_name ~= pm_name then
            last_logged_pm_name = pm_name
            log_line("PauseMenu_C found: " .. pm_name)
        end
        try_inject_pause_button(pm)
    end

    local pm_cls = StaticFindObject("/Game/UI/Menus/PauseMenu.PauseMenu_C")
    if is_valid(pm_cls) then
        if not pause_open_hooked then
            local ok_o, err_o = pcall(function()
                RegisterHook("/Game/UI/Menus/PauseMenu.PauseMenu_C:Open", function(self)
                    ExecuteInGameThread(function()
                        hud_ui.pause_menu_ref = self
                        local pm_name = tostring(self:GetFullName())
                        if last_logged_pm_name ~= pm_name then
                            last_logged_pm_name = pm_name
                            log_line("PauseMenu_C:Open -> " .. pm_name)
                        end
                        try_inject_pause_button(self)
                        if is_valid(cached_hud) then
                            pcall(function() cached_hud.bShowHUD = true end)
                        end
                    end)
                end)
            end)
            pause_open_hooked = ok_o
            log_line("PauseMenu_C:Open hook -> " .. tostring(ok_o) .. (ok_o and "" or (" err=" .. tostring(err_o))))
        end
        if not pause_new_obj_hooked then
            local ok_n, err_n = pcall(function()
                NotifyOnNewObject("/Game/UI/Menus/PauseMenu.PauseMenu_C", function(obj)
                    ExecuteInGameThread(function()
                        hud_ui.pause_menu_ref = obj
                        log_line("PauseMenu_C NotifyOnNewObject -> " .. tostring(obj:GetFullName()))
                        try_inject_pause_button(obj)
                        if is_valid(cached_hud) then
                            pcall(function() cached_hud.bShowHUD = true end)
                        end
                    end)
                end)
            end)
            pause_new_obj_hooked = ok_n
            log_line("PauseMenu_C NotifyOnNewObject hook -> " .. tostring(ok_n) .. (ok_n and "" or (" err=" .. tostring(err_n))))
        end
    end
end

-- Retry pause-menu injection once the menu has actually been constructed & shown.
-- NotifyOnNewObject fires before the UMG widget tree is built, so the first
-- attempt can see an invalid OptionsButton; this cheap 1s-throttled retry in
-- the HUD tick fixes that without per-frame scans.
local pause_inject_attempts = {}
local pause_inject_last_try = -10.0
post_tick_sync_hook = function()
    if hud_ui.pause_button_injected then return end
    local now = os.clock()
    if (now - pause_inject_last_try) < 1.0 then return end
    local pm = hud_ui.pause_menu_ref
    if not is_valid(pm) then return end
    local ok_vp, in_vp = pcall(function() return pm:IsInViewport() end)
    local ok_vis, vis = pcall(function() return pm:GetVisibility() end)
    if not (ok_vp and in_vp and ok_vis and vis ~= 1 and vis ~= 2) then return end
    local pm_name = tostring(pm:GetFullName())
    local attempts = pause_inject_attempts[pm_name] or 0
    if attempts >= 3 then return end
    pause_inject_attempts[pm_name] = attempts + 1
    pause_inject_last_try = now
    try_inject_pause_button(pm)
    if hud_ui.pause_button_injected then
        pause_inject_attempts[pm_name] = 0
    end
end

-- Fixed UI navigation keys (keyboard-only)
bind_safe(Key.ESCAPE, function()
    if hud_ui.menu_open then
        if hud_ui.waiting_rebind_action then
            hud_ui.waiting_rebind_action = nil
            hud_ui.show_toast("已取消改键", "Rebind cancelled", 1.2)
            return
        end
        refresh_cached_refs(false)
        hud_ui.set_menu_open(false, cached_player, cached_pc, cached_hud)
    elseif hud_ui.reading_msg then
        hud_ui.reading_msg = nil
    else
        ensure_pause_menu_hooked()
    end
end)

bind_safe(Key.ONE, function()
    if hud_ui.menu_open and not hud_ui.waiting_rebind_action and hud_ui.menu_mode ~= "settings" then
        hud_ui.active_tab = 1
    end
end)
bind_safe(Key.TWO, function()
    if hud_ui.menu_open and not hud_ui.waiting_rebind_action and hud_ui.menu_mode ~= "settings" then
        hud_ui.active_tab = 2
        if store.settings.online then
            store.sync_mine()
        end
    end
end)
bind_safe(Key.UP_ARROW, function() handle_menu_nav("up") end)
bind_safe(Key.DOWN_ARROW, function() handle_menu_nav("down") end)
bind_safe(Key.LEFT_ARROW, function() handle_menu_nav("left") end)
bind_safe(Key.RIGHT_ARROW, function() handle_menu_nav("right") end)
bind_safe(Key.TAB, function() handle_menu_nav("tab") end)
bind_safe(Key.RETURN, function() handle_menu_nav("enter") end)

bind_safe(Key.BACKSPACE, function()
    if not hud_ui.menu_open or hud_ui.waiting_rebind_action or hud_ui.menu_mode == "settings" or hud_ui.active_tab ~= 1 then return end
    local w = hud_ui.write
    if w.slot > 1 then w.slot = w.slot - 1; w.col = 1 end
end)

bind_safe(Key.DEL, function()
    if not hud_ui.menu_open or hud_ui.waiting_rebind_action or hud_ui.menu_mode == "settings" or hud_ui.active_tab ~= 2 then return end
    delete_selected_message()
end)

-- Event-driven caching (ZERO per-frame GUObjectArray scans)
pcall(function()
    if hud_ui.init_static_refs then hud_ui.init_static_refs() end
    refresh_cached_refs(true)
    hud_ui.try_hook_hud(cached_hud)
    ensure_pause_menu_hooked()
end)

pcall(function()
    RegisterHook("/Script/Engine.PlayerController:ClientRestart", function()
        ExecuteInGameThread(function()
            cached_player = nil
            cached_world = nil
            hud_ui.menu_open = false
            hud_ui.pause_menu_ref = nil
            hud_ui.near_msg = nil
            hud_ui.reading_msg = nil
            -- The HUD draw hook keeps firing through level teardown/load; hold
            -- all mod-side UObject access until the new world is stable.
            hud_ui.world_hold_until = os.clock() + 6.0
        end)
    end)
end)

pcall(function()
    NotifyOnNewObject("/Game/Player/FS_PlayerChar.FS_PlayerChar_C", function(obj)
        ExecuteInGameThread(function()
            cached_player = obj
            cached_world = nil
            refresh_cached_refs(true)
        end)
    end)
end)

pcall(function()
    NotifyOnNewObject("/Script/Engine.HUD", function(obj)
        ExecuteInGameThread(function()
            cached_hud = obj
            pcall(hud_ui.try_hook_hud, cached_hud)
        end)
    end)
end)

log_line("QDSoulsMessages Phase 2 Online initialized (async HTTP sidecar, DS3 lexicon, Rockwell font, G/H/J/K).")
