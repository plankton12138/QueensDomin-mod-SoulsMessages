-- QDMessageRecon - Phase 0 Diagnostic Probe for Queen's Domain
-- Strictly game-thread-safe: uses RegisterKeyBind + ExecuteInGameThread only.
-- Never passes Lua nil for UObject*/UClass* UFunction parameters.

local UEHelpers = require("UEHelpers")
local LOG_PATH = "c:\\Projects\\mods\\logs\\phase0_recon.log"

local function log_line(msg)
    local ts = os.date("%Y-%m-%d %H:%M:%S")
    local line = string.format("[%s] [QDMessageRecon] %s", ts, tostring(msg))
    print(line)
    local f = io.open(LOG_PATH, "a")
    if f then
        f:write(line .. "\n")
        f:close()
    end
end

local function is_valid(obj)
    if obj == nil then return false end
    local ok, valid = pcall(function() return obj:IsValid() end)
    return ok and valid == true
end

local function safe_fullname(obj)
    if not is_valid(obj) then return "<invalid>" end
    local ok, name = pcall(function() return obj:GetFullName() end)
    return ok and tostring(name) or "<error>"
end

local function safe_prop(obj, prop_name)
    if not is_valid(obj) then return nil end
    local ok, val = pcall(function() return obj[prop_name] end)
    if ok then return val end
    return nil
end

local function fmt_vec(v)
    if v == nil then return "nil" end
    local ok, s = pcall(function()
        return string.format("(%.2f, %.2f, %.2f)", v.X or 0, v.Y or 0, v.Z or 0)
    end)
    return ok and s or tostring(v)
end

local function fmt_rot(r)
    if r == nil then return "nil" end
    local ok, s = pcall(function()
        return string.format("(P=%.2f, Y=%.2f, R=%.2f)", r.Pitch or 0, r.Yaw or 0, r.Roll or 0)
    end)
    return ok and s or tostring(r)
end

local function get_player_and_pc()
    local player = FindFirstOf("FS_PlayerChar_C")
    local pc = FindFirstOf("FS_PlayerController_BP_C")
    if not is_valid(pc) then
        pc = UEHelpers.GetPlayerController()
    end
    return player, pc
end

-- F6: Player & World Probe
local function probe_player_world()
    log_line("========== [F6] PLAYER & WORLD PROBE ==========")
    local player, pc = get_player_and_pc()
    log_line("Player: " .. safe_fullname(player))
    log_line("PlayerController: " .. safe_fullname(pc))

    if is_valid(player) then
        local ok_w, world = pcall(function() return player:GetWorld() end)
        log_line("World: " .. (ok_w and safe_fullname(world) or "err"))

        local ok_loc, loc = pcall(function() return player:K2_GetActorLocation() end)
        local ok_rot, rot = pcall(function() return player:K2_GetActorRotation() end)
        log_line("Location: " .. (ok_loc and fmt_vec(loc) or "err"))
        log_line("Rotation: " .. (ok_rot and fmt_rot(rot) or "err"))

        local props = {
            "Area", "Dashing", "CustomDashIsActive", "CurrentFSMoveIsGrounded",
            "CanInteract", "CanInteractFlags", "Current Interact Actor", "CurrentGameMenu"
        }
        for _, p in ipairs(props) do
            local val = safe_prop(player, p)
            if type(val) == "userdata" then
                log_line(string.format("  Player.%s = %s", p, safe_fullname(val)))
            else
                log_line(string.format("  Player.%s = %s", p, tostring(val)))
            end
        end

        local cmc = safe_prop(player, "CharacterMovement")
        log_line("CharacterMovement: " .. safe_fullname(cmc))
        if is_valid(cmc) then
            log_line("  MovementMode = " .. tostring(safe_prop(cmc, "MovementMode")))
            local ok_g, on_ground = pcall(function() return cmc:IsMovingOnGround() end)
            log_line("  IsMovingOnGround() = " .. (ok_g and tostring(on_ground) or "err"))
        end

        local pic = safe_prop(player, "PlayerInteractionComponent")
        log_line("PlayerInteractionComponent: " .. safe_fullname(pic))
        if is_valid(pic) then
            local cur = safe_prop(pic, "Current Interact Actor")
            local dist = safe_prop(pic, "InteractionDistance")
            local disabled = safe_prop(pic, "DisableInteraction")
            log_line("  PIC.Current Interact Actor = " .. safe_fullname(cur))
            log_line("  PIC.InteractionDistance = " .. tostring(dist))
            log_line("  PIC.DisableInteraction = " .. tostring(disabled))
        end
    end

    if is_valid(pc) then
        log_line("  PC.bShowMouseCursor = " .. tostring(safe_prop(pc, "bShowMouseCursor")))
        log_line("  PC.bWindowFocused = " .. tostring(safe_prop(pc, "bWindowFocused")))
    end
end

-- Helper to dump UMG widget tree recursively
local function dump_widget(widget, depth, max_depth)
    if not is_valid(widget) or depth > max_depth then return end
    local indent = string.rep("  ", depth)
    local ok_n, wname = pcall(function() return widget:GetFName():ToString() end)
    local ok_c, wcls = pcall(function() return widget:GetClass():GetFName():ToString() end)
    local ok_vis, wvis = pcall(function() return widget:GetVisibility() end)
    log_line(string.format("%s- %s [%s] (vis=%s)", indent, ok_n and wname or "?", ok_c and wcls or "?", ok_vis and tostring(wvis) or "?"))

    local ok_cnt, cnt = pcall(function() return widget:GetChildrenCount() end)
    if ok_cnt and type(cnt) == "number" and cnt > 0 then
        for i = 0, cnt - 1 do
            local ok_ch, child = pcall(function() return widget:GetChildAt(i) end)
            if ok_ch and is_valid(child) then
                dump_widget(child, depth + 1, max_depth)
            end
        end
    end
end

local function dump_menu_class(cls_name)
    local menus = FindAllOf(cls_name)
    if menus == nil or #menus == 0 then
        log_line(cls_name .. ": none found")
        return
    end
    log_line(cls_name .. " count: " .. tostring(#menus))
    for idx, m in ipairs(menus) do
        if is_valid(m) then
            local is_open = safe_prop(m, "IsOpen")
            local block_unpause = safe_prop(m, "BlockUnPause")
            local ok_vp, in_vp = pcall(function() return m:IsInViewport() end)
            local ok_vis, vis = pcall(function() return m:GetVisibility() end)
            log_line(string.format("  [%d] %s | inVP=%s | vis=%s | IsOpen=%s | BlockUnPause=%s",
                idx, safe_fullname(m), ok_vp and tostring(in_vp) or "?", ok_vis and tostring(vis) or "?",
                tostring(is_open), tostring(block_unpause)))
            local wt = safe_prop(m, "WidgetTree")
            if is_valid(wt) then
                local root = safe_prop(wt, "RootWidget")
                if is_valid(root) then
                    log_line("  WidgetTree.RootWidget:")
                    dump_widget(root, 2, 6)
                end
            end
        end
    end
end

-- F7: PauseMenu, GameMenu & Active Viewport Widgets Probe
local function probe_ui()
    log_line("========== [F7] PAUSEMENU, GAMEMENU & UI PROBE ==========")
    dump_menu_class("PauseMenu_C")
    dump_menu_class("GameMenu_C")

    local all_widgets = FindAllOf("UserWidget")
    if all_widgets then
        log_line("Visible UserWidgets in Viewport (cap 30, total=" .. tostring(#all_widgets) .. "):")
        local shown = 0
        for _, w in ipairs(all_widgets) do
            if is_valid(w) then
                local ok_vp, in_vp = pcall(function() return w:IsInViewport() end)
                local ok_vis, vis = pcall(function() return w:GetVisibility() end)
                if ok_vp and in_vp == true and ok_vis and (vis == 0 or vis == 3 or vis == 4) then
                    shown = shown + 1
                    log_line(string.format("  [VP %d] vis=%s | %s", shown, tostring(vis), safe_fullname(w)))
                    if shown >= 30 then break end
                end
            end
        end
    end

    local dm = FindFirstOf("DialogueManager_C")
    log_line("DialogueManager_C: " .. safe_fullname(dm))
    local hud = FindFirstOf("FS_HUD_C")
    log_line("FS_HUD_C: " .. safe_fullname(hud))
    if is_valid(hud) then
        log_line("  FS_HUD.CanInteract = " .. tostring(safe_prop(hud, "CanInteract")))
        log_line("  FS_HUD.Current Interact Actor = " .. safe_fullname(safe_prop(hud, "Current Interact Actor")))
    end
    local phud = FindFirstOf("FS_PlayerHUD_C")
    log_line("FS_PlayerHUD_C: " .. safe_fullname(phud))
end

-- F8: Ground LineTrace, PIC Target & Closest WallHints Probe
local function probe_interactables_and_wallhints()
    log_line("========== [F8] GROUND TRACE, INTERACT & WALLHINT PROBE ==========")
    local player, _ = get_player_and_pc()
    if not is_valid(player) then
        log_line("Player not valid")
        return
    end

    local ok_loc, p_loc = pcall(function() return player:K2_GetActorLocation() end)
    if not ok_loc or p_loc == nil then
        log_line("Could not get player location")
        return
    end
    log_line("Player Location: " .. fmt_vec(p_loc))

    -- 1. Downward LineTraceSingle (safe signature from LineTraceMod)
    local ksl = UEHelpers.GetKismetSystemLibrary()
    if is_valid(ksl) then
        local start_v = { X = p_loc.X, Y = p_loc.Y, Z = p_loc.Z }
        local end_v = { X = p_loc.X, Y = p_loc.Y, Z = p_loc.Z - 250.0 }
        local zero_col = { R = 0.0, G = 0.0, B = 0.0, A = 0.0 }
        local hit_res = {}
        local ok_tr, was_hit = pcall(function()
            return ksl:LineTraceSingle(
                player,
                start_v,
                end_v,
                0,      -- TraceTypeQuery1 (Visibility)
                false,  -- bTraceComplex
                { player },
                0,      -- EDrawDebugTrace::None
                hit_res,
                true,   -- bIgnoreSelf
                zero_col,
                zero_col,
                0.0
            )
        end)
        log_line(string.format("Downward LineTraceSingle ok=%s hit=%s", tostring(ok_tr), tostring(was_hit)))
        if ok_tr and was_hit then
            local ok_ha, hit_actor = pcall(function() return hit_res.Actor:Get() end)
            local imp_pt = hit_res.ImpactPoint
            local imp_n = hit_res.ImpactNormal
            local slope_str = "?"
            if imp_n and imp_n.Z then
                local nz = math.max(-1.0, math.min(1.0, imp_n.Z))
                local deg = math.deg(math.acos(nz))
                slope_str = string.format("%.2f deg", deg)
            end
            log_line("  HitActor: " .. (ok_ha and safe_fullname(hit_actor) or "err"))
            log_line("  ImpactPoint: " .. fmt_vec(imp_pt))
            log_line("  ImpactNormal: " .. fmt_vec(imp_n) .. " | Slope=" .. slope_str)
        end
    else
        log_line("KismetSystemLibrary invalid")
    end

    -- 2. Active PlayerInteractionComponent target + Interface check
    local iface = StaticFindObject("/Game/LD45/Blueprints/InteractibleInterface.InteractibleInterface_C")
    log_line("InteractibleInterface_C: " .. safe_fullname(iface))

    local pic = safe_prop(player, "PlayerInteractionComponent")
    if is_valid(pic) then
        local cur = safe_prop(pic, "Current Interact Actor")
        log_line("Active PIC Target: " .. safe_fullname(cur))
        if is_valid(cur) then
            local ok_cl, cloc = pcall(function() return cur:K2_GetActorLocation() end)
            if ok_cl and cloc then
                local dx, dy, dz = cloc.X - p_loc.X, cloc.Y - p_loc.Y, cloc.Z - p_loc.Z
                log_line(string.format("  Target Location=%s dist=%.1fcm", fmt_vec(cloc), math.sqrt(dx*dx + dy*dy + dz*dz)))
            end
            if is_valid(ksl) and is_valid(iface) then
                local ok_if, implements = pcall(function() return ksl:DoesImplementInterface(cur, iface) end)
                log_line(string.format("  DoesImplementInterface ok=%s result=%s", tostring(ok_if), tostring(implements)))
            end
        end
    end

    -- 3. Closest 3 WallHint_Base_BP_C instances
    local hints = FindAllOf("WallHint_Base_BP_C")
    if hints == nil or #hints == 0 then
        log_line("WallHint_Base_BP_C: none found")
    else
        log_line("WallHint_Base_BP_C total: " .. tostring(#hints))
        local list = {}
        for _, h in ipairs(hints) do
            if is_valid(h) then
                local ok_hl, hloc = pcall(function() return h:K2_GetActorLocation() end)
                if ok_hl and hloc then
                    local dx, dy, dz = hloc.X - p_loc.X, hloc.Y - p_loc.Y, hloc.Z - p_loc.Z
                    local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
                    table.insert(list, { dist = dist, actor = h })
                end
            end
        end
        table.sort(list, function(a, b) return a.dist < b.dist end)
        for i = 1, math.min(3, #list) do
            local entry = list[i]
            local h = entry.actor
            local smc = safe_prop(h, "StaticMeshComponent")
            local mesh = smc and safe_prop(smc, "StaticMesh") or nil
            local ok_mat, mat0 = pcall(function() return smc and smc:GetMaterial(0) or nil end)
            log_line(string.format("  Closest WallHint #%d dist=%.1fcm | %s | mesh=%s | mat0=%s",
                i, entry.dist, safe_fullname(h), safe_fullname(mesh), ok_mat and safe_fullname(mat0) or "err"))
        end
    end
end

local function safe_bind(key, fn)
    RegisterKeyBind(key, function()
        ExecuteInGameThread(function()
            local ok, err = pcall(fn)
            if not ok then
                log_line("ERROR: " .. tostring(err))
            end
        end)
    end)
end

-- Observe PauseMenu / GameMenu creation lazily
pcall(function()
    NotifyOnNewObject("/Game/UI/Menus/PauseMenu.PauseMenu_C", function(obj)
        ExecuteInGameThread(function()
            log_line("NotifyOnNewObject PauseMenu_C: " .. safe_fullname(obj))
        end)
    end)
    NotifyOnNewObject("/Game/UI/Menus/GameMenu.GameMenu_C", function(obj)
        ExecuteInGameThread(function()
            log_line("NotifyOnNewObject GameMenu_C: " .. safe_fullname(obj))
        end)
    end)
end)

log_line("Loaded QDMessageRecon v2. Keys: F6=Player/World, F7=Menus/UI, F8=GroundTrace/Interact/WallHint")
safe_bind(Key.F6, probe_player_world)
safe_bind(Key.F7, probe_ui)
safe_bind(Key.F8, probe_interactables_and_wallhints)
