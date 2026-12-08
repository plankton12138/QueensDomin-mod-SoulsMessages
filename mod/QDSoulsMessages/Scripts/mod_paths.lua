-- Portable path resolver for the installed QDSoulsMessages mod.
-- All runtime files (logs / assets / lexicon / agent) are located relative to
-- the installed Mods folder, so the package works on any Steam library path.
local mod_paths = {}

local function file_exists(path)
    local f = io.open(path, "rb")
    if f then
        f:close()
        return true
    end
    return false
end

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

local function add_root(roots, root)
    if root and #root > 0 then
        roots[#roots + 1] = root
    end
end

local function candidate_roots()
    local roots = {}
    local ok, info = pcall(debug.getinfo, 1, "S")
    if ok and info and type(info.source) == "string" then
        local src = info.source:gsub("^@", "")
        local root = src:match("^(.*)[/\\][Ss]cripts[/\\][^/\\]+$")
        add_root(roots, root)
    end
    -- UE4SS runs from the game's Win64 directory; this works for any install path.
    add_root(roots, "Mods\\QDSoulsMessages")
    add_root(roots, "Mods/QDSoulsMessages")
    -- Standard development install location.
    add_root(roots, "C:\\Program Files (x86)\\Steam\\steamapps\\common\\QueensDomain\\QueensDomain\\Binaries\\Win64\\Mods\\QDSoulsMessages")
    -- Developer workspace fallback.
    add_root(roots, "c:\\Projects\\mods\\mod\\QDSoulsMessages")
    return roots
end

function mod_paths.init()
    if mod_paths.root then return mod_paths.root end
    for _, root in ipairs(candidate_roots()) do
        if file_exists(root .. "\\Scripts\\main.lua") and file_exists(root .. "\\Data\\lexicon_v1.json") then
            mod_paths.root = root
            break
        end
    end
    if not mod_paths.root then
        mod_paths.root = "Mods\\QDSoulsMessages"
    end

    mod_paths.scripts = mod_paths.root .. "\\Scripts"
    mod_paths.data = mod_paths.root .. "\\Data"
    mod_paths.assets = mod_paths.root .. "\\Assets"
    mod_paths.bin = mod_paths.root .. "\\Bin"
    mod_paths.lexicon = mod_paths.data .. "\\lexicon_v1.json"
    mod_paths.agent = mod_paths.bin .. "\\qd_net_agent.exe"

    local appdata = os.getenv("LOCALAPPDATA")
    if appdata and #appdata > 0 then
        mod_paths.local_dir = appdata .. "\\QDSoulsMessages"
    else
        mod_paths.local_dir = mod_paths.root .. "\\local"
    end
    ensure_dir(mod_paths.local_dir)
    ensure_dir(mod_paths.local_dir .. "\\ipc")
    mod_paths.log = mod_paths.local_dir .. "\\QDSoulsMessages.log"
    return mod_paths.root
end

mod_paths.init()
return mod_paths
