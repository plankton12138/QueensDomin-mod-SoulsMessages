-- Non-blocking file-IPC HTTP client for QDSoulsMessages (Phase 2)
-- Communicates with Bin\qd_net_agent.exe without blocking the UE4 game thread.
local json = require("json")
local mod_paths = require("mod_paths")

local net_client = {
    initialized = false,
    base_dir = nil,
    ipc_dir = nil,
    identity_path = nil,
    agent_exe = nil,
    identity = nil,
    seq = 0,
    pending = {},
    last_launch_clock = -100.0,
    consecutive_timeouts = 0,
    log_fn = function() end,
}

local function ensure_dir(dir)
    if not dir or #dir == 0 then return end
    local probe = dir .. "\\.qd_probe"
    local f = io.open(probe, "wb")
    if f then
        f:close()
        os.remove(probe)
        return
    end
    os.execute('mkdir "' .. dir .. '" >nul 2>&1')
end

local function random_hex(num_bytes)
    local t = {}
    for i = 1, num_bytes do
        t[i] = string.format("%02x", math.random(0, 255))
    end
    return table.concat(t)
end

local function load_or_create_identity(path)
    local f = io.open(path, "rb")
    if f then
        local raw = f:read("*a")
        f:close()
        local data, _ = json.decode(raw)
        if type(data) == "table" and type(data.player_id) == "string" and #data.player_id >= 16
            and type(data.player_token) == "string" and #data.player_token >= 32 then
            return data
        end
    end

    local addr = tonumber(tostring({}):match("0x(%x+)") or "0", 16) or 0
    math.randomseed(os.time() + math.floor(os.clock() * 1000000) + addr)
    math.random(); math.random(); math.random()

    local ident = {
        player_id = "qd_" .. random_hex(16),
        player_token = random_hex(32),
        created_at = os.time(),
    }
    local wf = io.open(path, "wb")
    if wf then
        wf:write(json.encode(ident, true))
        wf:close()
    end
    return ident
end

function net_client.init()
    if net_client.initialized then return true end
    net_client.base_dir = mod_paths.local_dir
    net_client.ipc_dir = net_client.base_dir .. "\\ipc"
    net_client.identity_path = net_client.base_dir .. "\\identity.json"

    ensure_dir(net_client.base_dir)
    ensure_dir(net_client.ipc_dir)

    net_client.identity = load_or_create_identity(net_client.identity_path)
    net_client.agent_exe = mod_paths.agent
    net_client.initialized = true
    net_client.ensure_agent(true)
    return true
end

local function agent_heartbeat_fresh()
    local f = io.open(net_client.ipc_dir .. "\\agent.heartbeat", "rb")
    if not f then return false end
    local raw = f:read("*a") or ""
    f:close()
    local ts = tonumber(raw:match("(%d+)%s*$"))
    if not ts then return false end
    local now = os.time()
    return ts <= (now + 2) and (now - ts) <= 6
end

function net_client.ensure_agent(force)
    if not net_client.initialized then
        net_client.init()
    end
    local now = os.clock()
    if not force and (now - net_client.last_launch_clock) < 15.0 then
        return
    end
    if force and (now - net_client.last_launch_clock) < 5.0 then
        return
    end
    if agent_heartbeat_fresh() then
        net_client.last_launch_clock = now
        return
    end

    local f = io.open(net_client.agent_exe, "rb")
    if not f then
        net_client.log_fn("WARNING: qd_net_agent.exe not found at " .. tostring(net_client.agent_exe))
        return
    end
    f:close()

    net_client.last_launch_clock = now
    local cmd = string.format('start "" /B "%s" --ipc "%s" --watch-game',
        net_client.agent_exe, net_client.ipc_dir)
    os.execute(cmd)
    net_client.log_fn("Launched qd_net_agent.exe (ipc=" .. net_client.ipc_dir .. ")")
end

function net_client.request(method, url, body_tbl, cb)
    net_client.init()
    net_client.seq = net_client.seq + 1
    local req_id = string.format("%d_%d", os.time(), net_client.seq)
    local req_tmp = net_client.ipc_dir .. "\\req_" .. req_id .. ".tmp"
    local req_final = net_client.ipc_dir .. "\\req_" .. req_id .. ".json"
    local res_path = net_client.ipc_dir .. "\\res_" .. req_id .. ".json"

    local payload = {
        id = req_id,
        method = method or "GET",
        url = url,
        player_id = net_client.identity.player_id,
        player_token = net_client.identity.player_token,
    }
    if body_tbl ~= nil then
        payload.body = body_tbl
    end

    local f, err = io.open(req_tmp, "wb")
    if not f then
        if cb then cb(false, 0, nil, "ipc_write_failed:" .. tostring(err), nil) end
        return nil
    end
    f:write(json.encode(payload, false))
    f:close()

    os.remove(req_final)
    local ok_ren, rerr = os.rename(req_tmp, req_final)
    if not ok_ren then
        os.remove(req_tmp)
        if cb then cb(false, 0, nil, "ipc_rename_failed:" .. tostring(rerr), nil) end
        return nil
    end

    net_client.pending[req_id] = {
        id = req_id,
        cb = cb,
        sent_at = os.clock(),
        req_path = req_final,
        res_path = res_path,
    }
    return req_id
end

function net_client.poll()
    if not net_client.initialized then return end
    local now = os.clock()
    local done = {}

    for req_id, entry in pairs(net_client.pending) do
        local f = io.open(entry.res_path, "rb")
        if f then
            local raw = f:read("*a")
            f:close()
            os.remove(entry.res_path)
            done[#done + 1] = { entry = entry, kind = "reply", raw = raw }
        elseif (now - entry.sent_at) > 10.0 then
            os.remove(entry.req_path)
            done[#done + 1] = { entry = entry, kind = "timeout" }
        end
    end

    for _, item in ipairs(done) do
        local entry = item.entry
        net_client.pending[entry.id] = nil

        if item.kind == "timeout" then
            net_client.consecutive_timeouts = net_client.consecutive_timeouts + 1
            if net_client.consecutive_timeouts >= 2 then
                net_client.ensure_agent(true)
            end
            if entry.cb then
                pcall(entry.cb, false, 0, nil, "timeout", nil)
            end
        else
            net_client.consecutive_timeouts = 0
            local resp, _ = json.decode(item.raw)
            local ok = (type(resp) == "table" and resp.ok == true)
            local status = (type(resp) == "table" and tonumber(resp.status)) or 0
            local raw_body = (type(resp) == "table" and type(resp.body) == "string") and resp.body or ""
            local err = (type(resp) == "table" and resp.error) or "invalid_ipc_response"
            local parsed_body = nil
            if #raw_body > 0 then
                local pb, _ = json.decode(raw_body)
                if type(pb) == "table" then
                    parsed_body = pb
                end
            end
            if entry.cb then
                pcall(entry.cb, ok, status, parsed_body, err, raw_body)
            end
        end
    end
end

return net_client
