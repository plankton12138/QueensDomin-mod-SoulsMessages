-- 3D world ground sign spawning, material/texture loading, and placement validation
local UEHelpers = require("UEHelpers")
local mod_paths = require("mod_paths")

local world_signs = {
    spawned = {}, -- msg_id -> { actor, smc, mid, msg }
    tex_normal = nil,
    tex_featured = nil,
    tex_own = nil,
    sign_opacity = 0.60,
    sign_glow = 0.70,
    last_pulse = 1.0,
    chosen_mat_log = false,
    log_fn = function() end,
    cache = {
        ksl = nil,
        kml = nil,
        krl = nil,
        iface = nil,
        sma_cls = nil,
        plane_mesh = nil,
        mat1 = nil,
        mat2 = nil,
        mat3 = nil,
        mats_checked = false,
    },
}

local ASSETS_DIR = mod_paths.assets .. "\\"

local function is_valid(obj)
    if obj == nil then return false end
    local ok, valid = pcall(function() return obj:IsValid() end)
    return ok and valid == true
end

local function safe_fullname(obj)
    if not is_valid(obj) then return "" end
    local ok, n = pcall(function() return obj:GetFullName() end)
    return ok and tostring(n) or ""
end

local function safe_prop(obj, prop_name)
    if not is_valid(obj) then return nil end
    local ok, val = pcall(function() return obj[prop_name] end)
    return ok and val or nil
end

local function ensure_static_refs()
    local c = world_signs.cache
    if not is_valid(c.ksl) then c.ksl = UEHelpers.GetKismetSystemLibrary() end
    if not is_valid(c.kml) then c.kml = UEHelpers.GetKismetMathLibrary() end
    if not is_valid(c.krl) then c.krl = StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary") end
    if not is_valid(c.iface) then c.iface = StaticFindObject("/Game/LD45/Blueprints/InteractibleInterface.InteractibleInterface_C") end
    if not is_valid(c.sma_cls) then c.sma_cls = StaticFindObject("/Script/Engine.StaticMeshActor") end
    if not is_valid(c.plane_mesh) then
        c.plane_mesh = StaticFindObject("/Engine/BasicShapes/Plane.Plane")
        if not is_valid(c.plane_mesh) then
            pcall(function() c.plane_mesh = LoadAsset("/Engine/BasicShapes/Plane.Plane") end)
        end
    end
    if not c.mats_checked then
        c.mats_checked = true
        c.mat1 = StaticFindObject("/Engine/EngineMaterials/Widget3DPassThrough_Translucent.Widget3DPassThrough_Translucent")
        if not is_valid(c.mat1) then
            pcall(function() c.mat1 = LoadAsset("/Engine/EngineMaterials/Widget3DPassThrough_Translucent.Widget3DPassThrough_Translucent") end)
        end
        c.mat2 = StaticFindObject("/Game/Blueprints/WallHint/WallHint_MA.WallHint_MA")
        if not is_valid(c.mat2) then
            pcall(function() c.mat2 = LoadAsset("/Game/Blueprints/WallHint/WallHint_MA.WallHint_MA") end)
        end
        c.mat3 = StaticFindObject("/Game/BaseMaterials/SimpleGlows_MA.SimpleGlows_MA")
        if not is_valid(c.mat3) then
            pcall(function() c.mat3 = LoadAsset("/Game/BaseMaterials/SimpleGlows_MA.SimpleGlows_MA") end)
        end
    end
end

local function load_pixel_texture(world, filename)
    ensure_static_refs()
    local krl = world_signs.cache.krl
    if not is_valid(krl) or not is_valid(world) then return nil end
    local ok, tex = pcall(function()
        return krl:ImportFileAsTexture2D(world, ASSETS_DIR .. filename)
    end)
    if ok and is_valid(tex) then
        pcall(function() tex.Filter = 0 end) -- TF_Nearest
        pcall(function() tex.SRGB = true end)
        return tex
    end
    return nil
end

function world_signs.ensure_textures(world)
    if not is_valid(world_signs.tex_normal) then
        world_signs.tex_normal = load_pixel_texture(world, "rune_normal.png")
        world_signs.log_fn("Loaded rune_normal.png -> " .. tostring(is_valid(world_signs.tex_normal)))
    end
    if not is_valid(world_signs.tex_featured) then
        world_signs.tex_featured = load_pixel_texture(world, "rune_featured.png")
        world_signs.log_fn("Loaded rune_featured.png -> " .. tostring(is_valid(world_signs.tex_featured)))
    end
    if not is_valid(world_signs.tex_own) then
        world_signs.tex_own = load_pixel_texture(world, "rune_own.png")
        world_signs.log_fn("Loaded rune_own.png -> " .. tostring(is_valid(world_signs.tex_own)))
    end
end

local function clamp_num(v, lo, hi, fallback)
    local n = tonumber(v)
    if not n then return fallback end
    return math.max(lo, math.min(hi, n))
end

local function get_sign_color(msg, pulse)
    local glow = (world_signs.sign_glow or 0.70) * (pulse or 1.0)
    local op = world_signs.sign_opacity or 0.60
    if msg.is_mine then
        return { R = 0.480 * glow, G = 0.850 * glow, B = 0.960 * glow, A = math.min(1.0, 0.95 * op) }
    elseif msg.tier == "featured" then
        return { R = 1.000 * glow, G = 0.900 * glow, B = 0.640 * glow, A = math.min(1.0, 1.00 * op) }
    else
        return { R = 0.940 * glow, G = 0.600 * glow, B = 0.240 * glow, A = math.min(1.0, 0.92 * op) }
    end
end

local function apply_entry_visuals(entry, pulse)
    if not entry or not is_valid(entry.mid) or not entry.msg then return end
    local p = pulse or world_signs.last_pulse or 1.0
    local glow = world_signs.sign_glow or 0.70
    local op = world_signs.sign_opacity or 0.60
    local col = get_sign_color(entry.msg, p)
    if entry.mat_kind == "widget3d" then
        pcall(function() entry.mid:SetVectorParameterValue(FName("TintColorAndOpacity"), col) end)
    elseif entry.mat_kind == "wallhint" then
        pcall(function() entry.mid:SetVectorParameterValue(FName("ColorA"), col) end)
        pcall(function() entry.mid:SetVectorParameterValue(FName("ColorB"), col) end)
        pcall(function() entry.mid:SetScalarParameterValue(FName("brightness"), 1.6 * glow * p) end)
        pcall(function() entry.mid:SetScalarParameterValue(FName("opacity"), op) end)
    elseif entry.mat_kind == "simpleglow" then
        pcall(function() entry.mid:SetVectorParameterValue(FName("Color"), col) end)
        pcall(function() entry.mid:SetScalarParameterValue(FName("brightnessA"), 1.5 * glow * p) end)
        pcall(function() entry.mid:SetScalarParameterValue(FName("brightnessB"), 1.5 * glow * p) end)
        pcall(function() entry.mid:SetScalarParameterValue(FName("opacity"), op) end)
    end
end

function world_signs.apply_visual_settings(opacity, glow)
    world_signs.sign_opacity = clamp_num(opacity, 0.20, 1.00, 0.60)
    world_signs.sign_glow = clamp_num(glow, 0.30, 1.50, 0.70)
    for _, entry in pairs(world_signs.spawned) do
        apply_entry_visuals(entry, world_signs.last_pulse)
    end
end

local function pick_sign_texture(msg)
    if msg.is_mine and is_valid(world_signs.tex_own) then
        return world_signs.tex_own
    elseif msg.tier == "featured" and is_valid(world_signs.tex_featured) then
        return world_signs.tex_featured
    end
    return world_signs.tex_normal
end

local function create_sign_material(smc, msg)
    ensure_static_refs()
    local c = world_signs.cache
    local tex = pick_sign_texture(msg)
    local col = get_sign_color(msg, world_signs.last_pulse or 1.0)
    local glow = world_signs.sign_glow or 0.70
    local op = world_signs.sign_opacity or 0.60

    if is_valid(c.mat1) and is_valid(tex) then
        local ok_m, mid = pcall(function()
            return smc:CreateDynamicMaterialInstance(0, c.mat1, FName("None"))
        end)
        if ok_m and is_valid(mid) then
            pcall(function() mid:SetTextureParameterValue(FName("SlateUI"), tex) end)
            pcall(function() mid:SetScalarParameterValue(FName("OpacityFromTexture"), 1.0) end)
            pcall(function() mid:SetVectorParameterValue(FName("TintColorAndOpacity"), col) end)
            if not world_signs.chosen_mat_log then
                world_signs.chosen_mat_log = true
                world_signs.log_fn("Sign material tier 1 active: Widget3DPassThrough_Translucent")
            end
            return mid, "widget3d"
        end
    end

    if is_valid(c.mat2) and is_valid(tex) then
        local ok_m, mid = pcall(function()
            return smc:CreateDynamicMaterialInstance(0, c.mat2, FName("None"))
        end)
        if ok_m and is_valid(mid) then
            pcall(function() mid:SetTextureParameterValue(FName("GodTX"), tex) end)
            pcall(function() mid:SetVectorParameterValue(FName("ColorA"), col) end)
            pcall(function() mid:SetVectorParameterValue(FName("ColorB"), col) end)
            pcall(function() mid:SetScalarParameterValue(FName("brightness"), 1.6 * glow) end)
            pcall(function() mid:SetScalarParameterValue(FName("opacity"), op) end)
            pcall(function() mid:SetScalarParameterValue(FName("colormaskpow"), 1.0) end)
            pcall(function() smc:SetCustomPrimitiveDataFloat(0, 1.0) end)
            if not world_signs.chosen_mat_log then
                world_signs.chosen_mat_log = true
                world_signs.log_fn("Sign material tier 2 active: WallHint_MA")
            end
            return mid, "wallhint"
        end
    end

    if is_valid(c.mat3) then
        local ok_m, mid = pcall(function()
            return smc:CreateDynamicMaterialInstance(0, c.mat3, FName("None"))
        end)
        if ok_m and is_valid(mid) then
            pcall(function() mid:SetVectorParameterValue(FName("Color"), col) end)
            pcall(function() mid:SetScalarParameterValue(FName("brightnessA"), 1.5 * glow) end)
            pcall(function() mid:SetScalarParameterValue(FName("brightnessB"), 1.5 * glow) end)
            pcall(function() mid:SetScalarParameterValue(FName("opacity"), op) end)
            if not world_signs.chosen_mat_log then
                world_signs.chosen_mat_log = true
                world_signs.log_fn("Sign material tier 3 active: SimpleGlows_MA")
            end
            return mid, "simpleglow"
        end
    end

    return nil, "none"
end

local function extract_sublevel(hit_actor)
    local fn = safe_fullname(hit_actor)
    local sub = fn:match("/Maps/([^/%.]+)%.")
    if sub and #sub > 0 then return sub end
    return "Ruins_Level_00"
end

local function extract_map_name(world)
    local fn = safe_fullname(world)
    local m = fn:match("/([^/%.]+)%.")
    if m and #m > 0 then return m end
    return "Ruins_Level_00"
end

local function line_trace_single(ksl, player, start_v, end_v)
    local zero_col = { R = 0.0, G = 0.0, B = 0.0, A = 0.0 }
    local hit_res = {}
    local ok, hit = pcall(function()
        return ksl:LineTraceSingle(
            player,
            start_v,
            end_v,
            0,
            false,
            { player },
            0,
            hit_res,
            true,
            zero_col,
            zero_col,
            0.0
        )
    end)
    if ok and hit then
        return true, hit_res
    end
    return false, nil
end

function world_signs.check_placement(player)
    ensure_static_refs()
    local res = {
        ok = false,
        reason_zh = "无法获取玩家状态",
        reason_en = "Player state unavailable",
    }
    if not is_valid(player) then return res end

    local cmc = safe_prop(player, "CharacterMovement")
    if is_valid(cmc) then
        local mode = safe_prop(cmc, "MovementMode")
        local ok_g, on_ground = pcall(function() return cmc:IsMovingOnGround() end)
        if mode ~= 1 or not (ok_g and on_ground) or safe_prop(player, "Dashing") == true then
            res.reason_zh = "仅可在平地站立时刻写建言"
            res.reason_en = "Must be standing firmly on ground"
            return res
        end
    end

    local pic = safe_prop(player, "PlayerInteractionComponent")
    if is_valid(pic) and is_valid(safe_prop(pic, "Current Interact Actor")) then
        res.reason_zh = "附近存在可交互物体，无法在此刻写"
        res.reason_en = "Cannot write near an interactive object"
        return res
    end

    local ok_loc, p_loc = pcall(function() return player:K2_GetActorLocation() end)
    local ok_rot, p_rot = pcall(function() return player:K2_GetActorRotation() end)
    if not ok_loc or not p_loc then return res end

    local ksl = world_signs.cache.ksl
    if not is_valid(ksl) then return res end

    local start_v = { X = p_loc.X, Y = p_loc.Y, Z = p_loc.Z }
    local end_v = { X = p_loc.X, Y = p_loc.Y, Z = p_loc.Z - 250.0 }
    local hit, hit_res = line_trace_single(ksl, player, start_v, end_v)
    if not hit or not hit_res then
        res.reason_zh = "脚下无稳固静态地面，无法刻写"
        res.reason_en = "No solid ground beneath feet"
        return res
    end

    local imp_n = hit_res.ImpactNormal or { X = 0, Y = 0, Z = 1 }
    local nz = math.max(-1.0, math.min(1.0, imp_n.Z or 1.0))
    local slope_deg = math.deg(math.acos(nz))
    if slope_deg > 35.0 then
        res.reason_zh = "地面坡度过大，无法刻写"
        res.reason_en = "Ground slope is too steep"
        return res
    end

    local ok_ha, hit_actor = pcall(function() return hit_res.Actor:Get() end)
    local iface = world_signs.cache.iface
    if ok_ha and is_valid(hit_actor) then
        local aname = safe_fullname(hit_actor)
        if aname:find("Elevator") or aname:find("Breakable") or aname:find("Enemy") or aname:find("Pawn") then
            res.reason_zh = "不可在移动平台或可破坏物上刻写"
            res.reason_en = "Cannot write on moving or breakable surfaces"
            return res
        end
        if is_valid(iface) then
            local ok_if, has_if = pcall(function() return ksl:DoesImplementInterface(hit_actor, iface) end)
            if ok_if and has_if then
                res.reason_zh = "附近存在可交互物体，无法在此刻写"
                res.reason_en = "Cannot write on an interactive object"
                return res
            end
        end
    end

    if is_valid(iface) then
        local ray_z = p_loc.Z - 25.0
        for i = 0, 7 do
            local ang = (i * math.pi) / 4.0
            local rx = p_loc.X + math.cos(ang) * 200.0
            local ry = p_loc.Y + math.sin(ang) * 200.0
            local r_hit, r_res = line_trace_single(ksl, player, { X = p_loc.X, Y = p_loc.Y, Z = ray_z }, { X = rx, Y = ry, Z = ray_z })
            if r_hit and r_res then
                local ok_ra, r_actor = pcall(function() return r_res.Actor:Get() end)
                if ok_ra and is_valid(r_actor) then
                    local ok_if, has_if = pcall(function() return ksl:DoesImplementInterface(r_actor, iface) end)
                    if ok_if and has_if then
                        res.reason_zh = "附近存在可交互物体，无法在此刻写"
                        res.reason_en = "Too close to an interactive object"
                        return res
                    end
                end
            end
        end
    end

    local imp_pt = hit_res.ImpactPoint or p_loc
    for _, entry in pairs(world_signs.spawned) do
        local m = entry.msg
        if m and m.pos then
            local dx = imp_pt.X - m.pos.x
            local dy = imp_pt.Y - m.pos.y
            local dz = math.abs(imp_pt.Z - m.pos.z)
            if dz < 150.0 and (dx * dx + dy * dy) < (220.0 * 220.0) then
                res.reason_zh = "附近已有其他符文，请稍移几步"
                res.reason_en = "Too close to another message sign"
                return res
            end
        end
    end

    local ok_w, world = pcall(function() return player:GetWorld() end)
    res.ok = true
    res.reason_zh = "当前位置可刻写"
    res.reason_en = "Valid ground for writing"
    res.pos = { x = imp_pt.X, y = imp_pt.Y, z = imp_pt.Z }
    res.normal = { x = imp_n.X, y = imp_n.Y, z = imp_n.Z }
    res.yaw = (ok_rot and p_rot and p_rot.Yaw) or 0.0
    res.map = ok_w and extract_map_name(world) or "Ruins_Level_00"
    res.sublevel = (ok_ha and is_valid(hit_actor)) and extract_sublevel(hit_actor) or "Ruins_Level_00"
    return res
end

local function spawn_sign_actor(world, msg)
    ensure_static_refs()
    world_signs.ensure_textures(world)
    local c = world_signs.cache
    if not is_valid(c.sma_cls) or not is_valid(c.plane_mesh) then
        world_signs.log_fn("Missing StaticMeshActor or Plane mesh")
        return nil
    end

    local n = msg.normal or { x = 0, y = 0, z = 1 }
    local loc = {
        X = msg.pos.x + (n.x or 0) * 3.0,
        Y = msg.pos.y + (n.y or 0) * 3.0,
        Z = msg.pos.z + (n.z or 1) * 3.0,
    }
    local yaw_rad = math.rad(msg.yaw or 0)
    local fwd = { X = math.cos(yaw_rad), Y = math.sin(yaw_rad), Z = 0.0 }
    local rot = { Pitch = 0.0, Yaw = (msg.yaw or 0.0) - 90.0, Roll = 0.0 }

    local kml = c.kml
    if is_valid(kml) then
        local ok_r, aligned_rot = pcall(function()
            return kml:MakeRotFromZX({ X = n.x or 0, Y = n.y or 0, Z = n.z or 1 }, fwd)
        end)
        if ok_r and aligned_rot then
            local ok_c, comb = pcall(function()
                return kml:ComposeRotators({ Pitch = 0.0, Yaw = -90.0, Roll = 0.0 }, aligned_rot)
            end)
            rot = (ok_c and comb) or aligned_rot
        end
    end

    local ok_s, actor = pcall(function()
        return world:SpawnActor(c.sma_cls, loc, rot)
    end)
    if not ok_s or not is_valid(actor) then
        world_signs.log_fn("SpawnActor failed for " .. tostring(msg.id))
        return nil
    end

    local smc = safe_prop(actor, "StaticMeshComponent")
    if not is_valid(smc) then
        pcall(function() actor:K2_DestroyActor() end)
        return nil
    end

    pcall(function() smc:SetMobility(2) end)
    pcall(function() actor:SetActorEnableCollision(false) end)
    pcall(function() smc:SetCollisionEnabled(0) end)
    pcall(function() smc:SetCastShadow(false) end)
    pcall(function() smc:SetStaticMesh(c.plane_mesh) end)

    -- Proportional square scale for 128x128 organic non-rectangular sigil
    local sc = (msg.tier == "featured") and 1.55 or 1.45
    pcall(function() actor:SetActorScale3D({ X = sc, Y = sc, Z = 1.0 }) end)

    local mid, mat_kind = create_sign_material(smc, msg)
    return { actor = actor, smc = smc, mid = mid, mat_kind = mat_kind, msg = msg }
end

function world_signs.clear_all()
    for id, entry in pairs(world_signs.spawned) do
        if is_valid(entry.actor) then
            pcall(function() entry.actor:K2_DestroyActor() end)
        end
        world_signs.spawned[id] = nil
    end
end

function world_signs.sync_signs(world, visible_msgs)
    if not is_valid(world) then
        world_signs.clear_all()
        return
    end

    local wanted = {}
    for _, m in ipairs(visible_msgs) do
        wanted[m.id] = m
    end

    for id, entry in pairs(world_signs.spawned) do
        if not wanted[id] or not is_valid(entry.actor) then
            if is_valid(entry.actor) then
                pcall(function() entry.actor:K2_DestroyActor() end)
            end
            world_signs.spawned[id] = nil
        else
            entry.msg = wanted[id]
        end
    end

    for id, m in pairs(wanted) do
        if not world_signs.spawned[id] then
            local created = spawn_sign_actor(world, m)
            if created then
                world_signs.spawned[id] = created
            end
        end
    end
end

function world_signs.update_pulse(time_sec)
    local s = 0.90 + 0.10 * math.sin((time_sec or 0) * (2.0 * math.pi / 3.5))
    world_signs.last_pulse = s
    if next(world_signs.spawned) == nil then return end
    for _, entry in pairs(world_signs.spawned) do
        apply_entry_visuals(entry, s)
    end
end

function world_signs.find_nearest_readable(player)
    if next(world_signs.spawned) == nil or not is_valid(player) then return nil end
    local pic = safe_prop(player, "PlayerInteractionComponent")
    if is_valid(pic) and is_valid(safe_prop(pic, "Current Interact Actor")) then
        return nil
    end

    local ok_loc, p_loc = pcall(function() return player:K2_GetActorLocation() end)
    local ok_rot, p_rot = pcall(function() return player:K2_GetActorRotation() end)
    if not ok_loc or not p_loc then return nil end

    local yaw_rad = math.rad((ok_rot and p_rot and p_rot.Yaw) or 0.0)
    local fx, fy = math.cos(yaw_rad), math.sin(yaw_rad)

    local best_msg = nil
    local best_dist = 220.0
    for _, entry in pairs(world_signs.spawned) do
        local m = entry.msg
        if m and m.pos then
            local dx = m.pos.x - p_loc.X
            local dy = m.pos.y - p_loc.Y
            local dz = m.pos.z - p_loc.Z
            local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
            if dist <= best_dist then
                local horiz = math.sqrt(dx * dx + dy * dy)
                local facing_ok = true
                if horiz > 35.0 then
                    local dot = (dx / horiz) * fx + (dy / horiz) * fy
                    facing_ok = (dot > 0.25)
                end
                if facing_ok then
                    best_dist = dist
                    best_msg = m
                end
            end
        end
    end
    return best_msg, best_dist
end

return world_signs
