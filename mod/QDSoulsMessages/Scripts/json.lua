-- Pure-Lua UTF-8 JSON encoder/decoder for QDSoulsMessages
local json = {}

local escape_map = {
    ['"'] = '\\"',
    ['\\'] = '\\\\',
    ['\b'] = '\\b',
    ['\f'] = '\\f',
    ['\n'] = '\\n',
    ['\r'] = '\\r',
    ['\t'] = '\\t',
}

local unescape_map = {
    ['"'] = '"',
    ['\\'] = '\\',
    ['/'] = '/',
    ['b'] = '\b',
    ['f'] = '\f',
    ['n'] = '\n',
    ['r'] = '\r',
    ['t'] = '\t',
}

local function encode_str(s)
    return '"' .. s:gsub('[%z\1-\31\\"]', function(ch)
        return escape_map[ch] or string.format("\\u%04x", ch:byte())
    end) .. '"'
end

local function is_array(tbl)
    local max_idx = 0
    local count = 0
    for k, _ in pairs(tbl) do
        if type(k) ~= "number" or k <= 0 or math.floor(k) ~= k then
            return false, 0
        end
        if k > max_idx then max_idx = k end
        count = count + 1
    end
    if count == 0 then
        -- Empty table defaults to array when tagged, else object
        return tbl.__is_array == true, 0
    end
    return max_idx == count, max_idx
end

local function encode_val(v, indent, level)
    local tv = type(v)
    if v == nil then
        return "null"
    elseif tv == "boolean" then
        return v and "true" or "false"
    elseif tv == "number" then
        if v ~= v or v == math.huge or v == -math.huge then
            return "0"
        end
        return tostring(v)
    elseif tv == "string" then
        return encode_str(v)
    elseif tv == "table" then
        local arr, n = is_array(v)
        local pad = indent and ("\n" .. string.rep(indent, level + 1)) or ""
        local end_pad = indent and ("\n" .. string.rep(indent, level)) or ""
        local sep = indent and ": " or ":"
        local parts = {}
        if arr then
            if n == 0 then return "[]" end
            for i = 1, n do
                parts[#parts + 1] = pad .. encode_val(v[i], indent, level + 1)
            end
            return "[" .. table.concat(parts, ",") .. end_pad .. "]"
        else
            local keys = {}
            for k, _ in pairs(v) do
                if k ~= "__is_array" and type(k) == "string" then
                    keys[#keys + 1] = k
                end
            end
            table.sort(keys)
            if #keys == 0 then return "{}" end
            for _, k in ipairs(keys) do
                parts[#parts + 1] = pad .. encode_str(k) .. sep .. encode_val(v[k], indent, level + 1)
            end
            return "{" .. table.concat(parts, ",") .. end_pad .. "}"
        end
    else
        return encode_str(tostring(v))
    end
end

function json.encode(v, pretty)
    return encode_val(v, pretty and "  " or nil, 0)
end

local function utf8_from_codepoint(cp)
    if cp < 0x80 then
        return string.char(cp)
    elseif cp < 0x800 then
        return string.char(
            0xC0 + math.floor(cp / 64),
            0x80 + (cp % 64)
        )
    elseif cp < 0x10000 then
        return string.char(
            0xE0 + math.floor(cp / 4096),
            0x80 + (math.floor(cp / 64) % 64),
            0x80 + (cp % 64)
        )
    else
        return string.char(
            0xF0 + math.floor(cp / 262144),
            0x80 + (math.floor(cp / 4096) % 64),
            0x80 + (math.floor(cp / 64) % 64),
            0x80 + (cp % 64)
        )
    end
end

function json.decode(str)
    if type(str) ~= "string" then return nil, "expected string" end
    -- Strip UTF-8 BOM if present
    if str:sub(1, 3) == "\xEF\xBB\xBF" then
        str = str:sub(4)
    end
    local pos = 1
    local len = #str

    local function skip_ws()
        while pos <= len do
            local b = str:byte(pos)
            if b == 32 or b == 9 or b == 10 or b == 13 then
                pos = pos + 1
            else
                break
            end
        end
    end

    local parse_value

    local function parse_string()
        pos = pos + 1 -- skip opening quote
        local out = {}
        while pos <= len do
            local ch = str:sub(pos, pos)
            if ch == '"' then
                pos = pos + 1
                return table.concat(out)
            elseif ch == '\\' then
                pos = pos + 1
                local esc = str:sub(pos, pos)
                if esc == 'u' then
                    local hex = str:sub(pos + 1, pos + 4)
                    local cp = tonumber(hex, 16) or 63
                    pos = pos + 5
                    if cp >= 0xD800 and cp <= 0xDBFF and str:sub(pos, pos + 1) == '\\u' then
                        local hex2 = str:sub(pos + 2, pos + 5)
                        local cp2 = tonumber(hex2, 16)
                        if cp2 and cp2 >= 0xDC00 and cp2 <= 0xDFFF then
                            cp = 0x10000 + ((cp - 0xD800) * 0x400) + (cp2 - 0xDC00)
                            pos = pos + 6
                        end
                    end
                    out[#out + 1] = utf8_from_codepoint(cp)
                else
                    out[#out + 1] = unescape_map[esc] or esc
                    pos = pos + 1
                end
            else
                local next_special = str:find('[\\"]', pos)
                if not next_special then
                    error("Unterminated string at " .. pos)
                end
                if next_special > pos then
                    out[#out + 1] = str:sub(pos, next_special - 1)
                end
                pos = next_special
            end
        end
        error("Unterminated string")
    end

    local function parse_number()
        local start_p = pos
        local s = str:match("^-?%d+%.?%d*[eE]?[+-]?%d*", pos)
        if not s or #s == 0 then
            error("Invalid number at " .. pos)
        end
        pos = start_p + #s
        return tonumber(s)
    end

    local function parse_array()
        pos = pos + 1 -- skip '['
        local arr = {}
        skip_ws()
        if str:sub(pos, pos) == ']' then
            pos = pos + 1
            return arr
        end
        while pos <= len do
            arr[#arr + 1] = parse_value()
            skip_ws()
            local ch = str:sub(pos, pos)
            if ch == ',' then
                pos = pos + 1
            elseif ch == ']' then
                pos = pos + 1
                return arr
            else
                error("Expected ',' or ']' at " .. pos)
            end
        end
        error("Unterminated array")
    end

    local function parse_object()
        pos = pos + 1 -- skip '{'
        local obj = {}
        skip_ws()
        if str:sub(pos, pos) == '}' then
            pos = pos + 1
            return obj
        end
        while pos <= len do
            skip_ws()
            if str:sub(pos, pos) ~= '"' then
                error("Expected string key at " .. pos)
            end
            local key = parse_string()
            skip_ws()
            if str:sub(pos, pos) ~= ':' then
                error("Expected ':' at " .. pos)
            end
            pos = pos + 1
            obj[key] = parse_value()
            skip_ws()
            local ch = str:sub(pos, pos)
            if ch == ',' then
                pos = pos + 1
            elseif ch == '}' then
                pos = pos + 1
                return obj
            else
                error("Expected ',' or '}' at " .. pos)
            end
        end
        error("Unterminated object")
    end

    parse_value = function()
        skip_ws()
        local ch = str:sub(pos, pos)
        if ch == '"' then
            return parse_string()
        elseif ch == '{' then
            return parse_object()
        elseif ch == '[' then
            return parse_array()
        elseif ch == 't' and str:sub(pos, pos + 3) == 'true' then
            pos = pos + 4
            return true
        elseif ch == 'f' and str:sub(pos, pos + 4) == 'false' then
            pos = pos + 5
            return false
        elseif ch == 'n' and str:sub(pos, pos + 3) == 'null' then
            pos = pos + 4
            return nil
        else
            return parse_number()
        end
    end

    local ok, res = pcall(parse_value)
    if ok then return res, nil end
    return nil, res
end

return json
