-- Persistent settings & async Phase 2 cloud store for QDSoulsMessages
-- Intentionally exposes ZERO vote counts (only tier = "normal" | "featured" and my_vote = -1 | 0 | 1).
local json = require("json")
local mod_paths = require("mod_paths")
local net_client = require("net_client")

local DEFAULT_SERVER_URL = os.getenv("QD_SERVER_URL") or "http://3.149.6.133/qd-api"

local DEFAULT_KEYS = {
    menu = "H",
    read = "G",
    vote_good = "J",
    vote_poor = "K",
}

local DEFAULT_OWN_MESSAGE_LIMIT = 10

local store = {
    remote_messages = {},
    own_messages = {},
    own_message_limit = DEFAULT_OWN_MESSAGE_LIMIT,
    net_status = "connecting", -- "offline" | "connecting" | "connected" | "error"
    last_net_error = nil,
    last_sync_key = nil,
    last_sync_clock = -1000.0,
    sync_in_flight = false,
    mine_in_flight = false,
    settings = {
        settings_version = 3,
        server_url = DEFAULT_SERVER_URL,
        online = true,
        display_mode = "all", -- "all" | "mine_only" | "hide"
        density = "standard", -- "minimal" | "sparse" | "standard" | "rich" | "dense"
        sign_opacity = 0.60,  -- 0.20 .. 1.00 (step 0.10)
        sign_glow = 0.70,     -- 0.30 .. 1.50 (step 0.10)
        filter_low_quality = false,
        lang = "zh-Hans",     -- "zh-Hans" | "en"
        keys = {
            menu = DEFAULT_KEYS.menu,
            read = DEFAULT_KEYS.read,
            vote_good = DEFAULT_KEYS.vote_good,
            vote_poor = DEFAULT_KEYS.vote_poor,
        },
    },
}

local CELL_SIZE = 4000.0
local MIN_SIGN_SPACING = 250.0
local SYNC_TTL_SECONDS = 45.0

local DENSITY_CAPS = {
    minimal = { per_cell = 2, total = 8 },
    sparse = { per_cell = 4, total = 12 },
    standard = { per_cell = 8, total = 24 },
    rich = { per_cell = 12, total = 36 },
    dense = { per_cell = 16, total = 48 },
}

local function resolve_settings_path()
    return mod_paths.local_dir .. "\\settings.json"
end

local LEGACY_SETTINGS_PATH = mod_paths.data .. "\\phase1_settings.json"
local SETTINGS_PATH = resolve_settings_path()

local function read_json_file(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local raw = f:read("*a")
    f:close()
    local data, _ = json.decode(raw)
    return data
end

local function write_json_file(path, data)
    local f, err = io.open(path, "wb")
    if not f then return false, err end
    f:write(json.encode(data, true))
    f:close()
    return true, nil
end

local function url_encode(str)
    str = tostring(str or "")
    return (str:gsub("([^%w%-_%.~])", function(c)
        return string.format("%%%02X", string.byte(c))
    end))
end

local function server_base()
    local u = store.settings.server_url or DEFAULT_SERVER_URL
    return (u:gsub("/+$", ""))
end

function store.get_key(action)
    local k = store.settings.keys and store.settings.keys[action]
    return k or DEFAULT_KEYS[action] or "H"
end

function store.compute_cell(x, y)
    local cx = math.floor((x or 0) / CELL_SIZE)
    local cy = math.floor((y or 0) / CELL_SIZE)
    return string.format("%d_%d", cx, cy), cx, cy
end

local function clamp_round_step(val, min_v, max_v, default_v)
    local n = tonumber(val)
    if not n then return default_v end
    local clamped = math.max(min_v, math.min(max_v, n))
    return math.floor(clamped * 100.0 + 0.5) / 100.0
end

function store.load()
    SETTINGS_PATH = resolve_settings_path()
    local loaded_settings = read_json_file(SETTINGS_PATH)
    if type(loaded_settings) ~= "table" and SETTINGS_PATH ~= LEGACY_SETTINGS_PATH then
        loaded_settings = read_json_file(LEGACY_SETTINGS_PATH)
    end

    if type(loaded_settings) == "table" then
        local loaded_ver = tonumber(loaded_settings.settings_version) or 1
        for k, v in pairs(loaded_settings) do
            if k == "keys" and type(v) == "table" then
                for ak, av in pairs(v) do
                    if type(av) == "string" and #av > 0 then
                        store.settings.keys[ak] = av
                    end
                end
            elseif k ~= "keys" then
                store.settings[k] = v
            end
        end
        store.settings.sign_opacity = clamp_round_step(store.settings.sign_opacity, 0.20, 1.00, 0.60)
        store.settings.sign_glow = clamp_round_step(store.settings.sign_glow, 0.30, 1.50, 0.70)

        local needs_save = (loaded_settings.sign_opacity == nil) or (loaded_settings.sign_glow == nil)
        if loaded_ver < 2 then
            store.settings.keys = {
                menu = DEFAULT_KEYS.menu,
                read = DEFAULT_KEYS.read,
                vote_good = DEFAULT_KEYS.vote_good,
                vote_poor = DEFAULT_KEYS.vote_poor,
            }
            needs_save = true
        end
        if loaded_ver < 3 or type(store.settings.server_url) ~= "string" or #store.settings.server_url == 0 then
            store.settings.server_url = DEFAULT_SERVER_URL
            needs_save = true
        end
        if loaded_ver < 3 then
            store.settings.settings_version = 3
            needs_save = true
        end

        local keys = store.settings.keys
        if keys.vote_good == keys.read then
            keys.vote_good = "J"
            if keys.vote_poor == keys.menu or keys.vote_poor == keys.read or keys.vote_poor == "H" then
                keys.vote_poor = "K"
            end
            needs_save = true
        end
        if needs_save then
            store.save_settings()
        end
    else
        store.settings.settings_version = 3
        store.settings.server_url = DEFAULT_SERVER_URL
        store.save_settings()
    end

    store.net_status = store.settings.online and "connecting" or "offline"
end

function store.save_settings()
    SETTINGS_PATH = resolve_settings_path()
    return write_json_file(SETTINGS_PATH, store.settings)
end

function store.invalidate_sync_cache()
    store.last_sync_key = nil
    store.last_sync_clock = -1000.0
end

local function apply_server_limit(body)
    local n = (type(body) == "table") and tonumber(body.max_own_messages) or nil
    if n and n > 0 then
        store.own_message_limit = math.floor(n)
    end
end

function store.get_own_message_limit()
    return store.own_message_limit or DEFAULT_OWN_MESSAGE_LIMIT
end

function store.init_network()
    if not store.settings.online then
        store.net_status = "offline"
        store.remote_messages = {}
        return
    end
    store.net_status = "connecting"
    net_client.init()
    store.sync_mine()
end

function store.get_own_messages()
    local mine = {}
    for _, m in ipairs(store.own_messages) do
        mine[#mine + 1] = m
    end
    table.sort(mine, function(a, b)
        return (a.created_at or 0) > (b.created_at or 0)
    end)
    return mine
end

function store.sync_mine(on_done)
    if not store.settings.online then
        store.net_status = "offline"
        if on_done then on_done(false, "offline") end
        return
    end
    if store.mine_in_flight then return end
    store.mine_in_flight = true

    local url = server_base() .. "/v1/messages/mine"
    net_client.request("GET", url, nil, function(ok, status, body, err)
        store.mine_in_flight = false
        if not store.settings.online then
            store.net_status = "offline"
            if on_done then on_done(false, "offline") end
            return
        end
        if ok and type(body) == "table" and body.ok and type(body.messages) == "table" then
            apply_server_limit(body)
            store.own_messages = body.messages
            store.net_status = "connected"
            store.last_net_error = nil
            if on_done then on_done(true, nil) end
        else
            store.net_status = "error"
            store.last_net_error = (body and body.error) or err or ("http_" .. tostring(status))
            if on_done then on_done(false, store.last_net_error) end
        end
    end)
end

function store.sync_area(map_name, cx, cy, force, on_done)
    if not store.settings.online then
        store.remote_messages = {}
        store.net_status = "offline"
        return
    end
    local s = store.settings
    if s.display_mode == "hide" then
        return
    end

    local sync_key = string.format("%s|%d_%d|%s|%s|%s",
        tostring(map_name), cx, cy, tostring(s.density),
        tostring(s.filter_low_quality == true), tostring(s.display_mode))
    local now = os.clock()
    if not force and store.last_sync_key == sync_key and (now - store.last_sync_clock) < SYNC_TTL_SECONDS then
        return
    end
    if store.sync_in_flight then
        return
    end
    store.sync_in_flight = true
    if store.net_status ~= "connected" then
        store.net_status = "connecting"
    end

    local url = string.format(
        "%s/v1/messages?map=%s&cx=%d&cy=%d&density=%s&filter_low=%s&mode=%s",
        server_base(),
        url_encode(map_name),
        cx,
        cy,
        url_encode(s.density or "standard"),
        (s.filter_low_quality == true) and "1" or "0",
        (s.display_mode == "mine_only") and "mine_only" or "all"
    )

    net_client.request("GET", url, nil, function(ok, status, body, err)
        store.sync_in_flight = false
        if not store.settings.online then
            store.remote_messages = {}
            store.net_status = "offline"
            return
        end
        if ok and type(body) == "table" and body.ok and type(body.messages) == "table" then
            apply_server_limit(body)
            local remotes = {}
            local mine_by_id = {}
            for _, m in ipairs(store.own_messages) do
                mine_by_id[m.id] = m
            end
            for _, m in ipairs(body.messages) do
                if m.is_mine then
                    mine_by_id[m.id] = m
                else
                    remotes[#remotes + 1] = m
                end
            end
            store.remote_messages = remotes
            store.net_status = "connected"
            store.last_net_error = nil
            store.last_sync_key = sync_key
            store.last_sync_clock = os.clock()
            if on_done then on_done(true, nil) end
        else
            store.net_status = "error"
            store.last_net_error = (body and body.error) or err or ("http_" .. tostring(status))
            store.last_sync_key = sync_key
            store.last_sync_clock = os.clock() - (SYNC_TTL_SECONDS - 8.0) -- retry after 8s on error
            if on_done then on_done(false, store.last_net_error) end
        end
    end)
end

function store.create_message_async(payload, cb)
    if not store.settings.online then
        if cb then cb(nil, "offline") end
        return
    end
    local req_body = {
        map = payload.map or "Ruins_Level_00",
        sublevel = payload.sublevel or "Unknown",
        pos = payload.pos,
        normal = payload.normal or { x = 0, y = 0, z = 1 },
        yaw = payload.yaw or 0,
        t1 = payload.t1,
        w1 = payload.w1,
        conj = payload.conj or 0,
        t2 = payload.t2 or 0,
        w2 = payload.w2 or 0,
    }
    net_client.request("POST", server_base() .. "/v1/messages", req_body, function(ok, status, body, err)
        if ok and type(body) == "table" and body.ok and type(body.message) == "table" then
            apply_server_limit(body)
            store.net_status = "connected"
            store.last_net_error = nil
            store.own_messages[#store.own_messages + 1] = body.message
            if #store.own_messages > store.get_own_message_limit() then
                store.sync_mine()
            end
            store.invalidate_sync_cache()
            if cb then cb(body.message, nil) end
        else
            local code_err = (type(body) == "table" and body.error) or err or ("http_" .. tostring(status))
            if status == 0 then
                store.net_status = "error"
                store.last_net_error = code_err
            end
            if cb then cb(nil, code_err) end
        end
    end)
end

function store.delete_message_async(id, cb)
    if not store.settings.online then
        if cb then cb(false, "offline") end
        return
    end
    local url = server_base() .. "/v1/messages/" .. url_encode(id)
    net_client.request("DELETE", url, nil, function(ok, status, body, err)
        if ok and type(body) == "table" and body.ok then
            store.net_status = "connected"
            for i = #store.own_messages, 1, -1 do
                if store.own_messages[i].id == id then
                    table.remove(store.own_messages, i)
                end
            end
            for i = #store.remote_messages, 1, -1 do
                if store.remote_messages[i].id == id then
                    table.remove(store.remote_messages, i)
                end
            end
            store.invalidate_sync_cache()
            if cb then cb(true, nil) end
        else
            local code_err = (type(body) == "table" and body.error) or err or ("http_" .. tostring(status))
            if cb then cb(false, code_err) end
        end
    end)
end

function store.toggle_protect_async(id, cb)
    if not store.settings.online then
        if cb then cb(false, false, "offline") end
        return
    end
    local url = server_base() .. "/v1/messages/" .. url_encode(id) .. "/protect"
    net_client.request("PATCH", url, {}, function(ok, status, body, err)
        if ok and type(body) == "table" and body.ok then
            store.net_status = "connected"
            local prot = (body.protected == true)
            for _, m in ipairs(store.own_messages) do
                if m.id == id then m.protected = prot end
            end
            for _, m in ipairs(store.remote_messages) do
                if m.id == id then m.protected = prot end
            end
            if cb then cb(true, prot, nil) end
        else
            local code_err = (type(body) == "table" and body.error) or err or ("http_" .. tostring(status))
            if cb then cb(false, false, code_err) end
        end
    end)
end

function store.vote_message_async(id, vote_val, cb)
    if not store.settings.online then
        if cb then cb(false, 0, "offline") end
        return
    end
    local url = server_base() .. "/v1/messages/" .. url_encode(id) .. "/vote"
    net_client.request("POST", url, { vote = vote_val }, function(ok, status, body, err)
        if ok and type(body) == "table" and body.ok then
            store.net_status = "connected"
            local new_v = tonumber(body.my_vote) or vote_val
            local changed = (body.changed ~= false)
            for _, m in ipairs(store.own_messages) do
                if m.id == id then m.my_vote = new_v end
            end
            for _, m in ipairs(store.remote_messages) do
                if m.id == id then m.my_vote = new_v end
            end
            if cb then cb(changed, new_v, nil) end
        else
            local code_err = (type(body) == "table" and body.error) or err or ("http_" .. tostring(status))
            if cb then cb(false, 0, code_err) end
        end
    end)
end

local function in_neighbor_cells(msg_cell, cx, cy)
    if not msg_cell then return true end
    local mx, my = msg_cell:match("^(-?%d+)_(-?%d+)$")
    mx, my = tonumber(mx), tonumber(my)
    if not mx or not my then return true end
    return math.abs(mx - cx) <= 1 and math.abs(my - cy) <= 1
end

function store.query_visible(map_name, player_pos)
    local s = store.settings
    if not s.online or s.display_mode == "hide" then
        return {}
    end

    local _, cx, cy = store.compute_cell(player_pos.x, player_pos.y)
    local by_id = {}
    local merged = {}

    for _, m in ipairs(store.own_messages) do
        if m.id and not by_id[m.id] then
            by_id[m.id] = true
            merged[#merged + 1] = m
        end
    end
    for _, m in ipairs(store.remote_messages) do
        if m.id and not by_id[m.id] then
            by_id[m.id] = true
            merged[#merged + 1] = m
        end
    end

    local candidates = {}
    for _, m in ipairs(merged) do
        local map_ok = (not map_name) or (m.map == map_name)
        local mode_ok = (s.display_mode ~= "mine_only") or (m.is_mine == true)
        if map_ok and mode_ok and in_neighbor_cells(m.cell, cx, cy) then
            candidates[#candidates + 1] = m
        end
    end

    table.sort(candidates, function(a, b)
        if (a.is_mine == true) ~= (b.is_mine == true) then
            return a.is_mine == true
        end
        if (a.tier == "featured") ~= (b.tier == "featured") then
            return a.tier == "featured"
        end
        return (a.created_at or 0) > (b.created_at or 0)
    end)

    local caps = DENSITY_CAPS[s.density] or DENSITY_CAPS.standard
    local selected = {}
    local cell_counts = {}
    local other_total = 0

    for _, m in ipairs(candidates) do
        local ckey = m.cell or "0_0"
        local c_used = cell_counts[ckey] or 0

        local cap_ok = true
        if not m.is_mine then
            if other_total >= caps.total or c_used >= caps.per_cell then
                cap_ok = false
            end
        end

        if cap_ok then
            local too_close = false
            for _, placed in ipairs(selected) do
                local dx = m.pos.x - placed.pos.x
                local dy = m.pos.y - placed.pos.y
                local dz = math.abs(m.pos.z - placed.pos.z)
                if dz < 150.0 and (dx * dx + dy * dy) < (MIN_SIGN_SPACING * MIN_SIGN_SPACING) then
                    too_close = true
                    break
                end
            end

            if not too_close then
                selected[#selected + 1] = m
                if not m.is_mine then
                    other_total = other_total + 1
                    cell_counts[ckey] = c_used + 1
                end
            end
        end
    end

    return selected
end

return store
