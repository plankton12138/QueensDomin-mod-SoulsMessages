-- Lexicon loader and bilingual phrase renderer for QDSoulsMessages
local json = require("json")
local mod_paths = require("mod_paths")

local lexicon = {
    data = nil,
    templates_by_id = {},
    conjunctions_by_id = {},
    words_by_id = {},
}

local DEFAULT_LEXICON_PATH = mod_paths.lexicon

function lexicon.load(path)
    local candidates = {}
    if path then
        candidates[#candidates + 1] = path
    else
        candidates[#candidates + 1] = DEFAULT_LEXICON_PATH
    end

    local f, err = nil, "no candidate path"
    for _, p in ipairs(candidates) do
        f, err = io.open(p, "rb")
        if f then break end
    end
    if not f then
        return false, "Cannot open lexicon: " .. tostring(err)
    end
    local raw = f:read("*a")
    f:close()

    local decoded, jerr = json.decode(raw)
    if not decoded then
        return false, "Invalid lexicon JSON: " .. tostring(jerr)
    end

    lexicon.data = decoded
    lexicon.templates_by_id = {}
    lexicon.conjunctions_by_id = {}
    lexicon.words_by_id = {}

    for _, t in ipairs(decoded.templates or {}) do
        lexicon.templates_by_id[t.id] = t
    end
    for _, c in ipairs(decoded.conjunctions or {}) do
        lexicon.conjunctions_by_id[c.id] = c
    end
    for _, cat in ipairs(decoded.categories or {}) do
        for _, w in ipairs(cat.words or {}) do
            lexicon.words_by_id[w.id] = w
        end
    end
    return true, nil
end

function lexicon.get_templates()
    return (lexicon.data and lexicon.data.templates) or {}
end

function lexicon.get_conjunctions()
    return (lexicon.data and lexicon.data.conjunctions) or {}
end

function lexicon.get_categories()
    return (lexicon.data and lexicon.data.categories) or {}
end

function lexicon.get_word(id)
    return lexicon.words_by_id[id]
end

function lexicon.template_has_slot(tpl_id)
    local t = lexicon.templates_by_id[tpl_id]
    if not t then return true end
    local s = t["zh-Hans"] or t["en"] or ""
    return s:find("{}", 1, true) ~= nil
end

local function format_clause(tpl_id, word_id, lang)
    local t = lexicon.templates_by_id[tpl_id]
    local w = lexicon.words_by_id[word_id]
    local l = (lang == "en") and "en" or "zh-Hans"
    local t_str = t and (t[l] or t["en"]) or "{}"
    local w_str = w and (w[l] or w["en"]) or "???"
    return (t_str:gsub("{}", w_str, 1))
end

local function ends_with_terminal_punct(s)
    if not s or #s == 0 then return false end
    for _, suf in ipairs({ "！", "？", "……", "!", "?", "..." }) do
        local slen = #suf
        if #s >= slen and s:sub(#s - slen + 1) == suf then
            return true
        end
    end
    return false
end

-- Returns (line1, line2_or_nil)
function lexicon.render(msg, lang)
    if not msg then return "", nil end
    local l = (lang == "en") and "en" or "zh-Hans"
    local line1 = format_clause(msg.t1, msg.w1, l)
    if not msg.conj or msg.conj == 0 then
        return line1, nil
    end
    local c = lexicon.conjunctions_by_id[msg.conj]
    local c_str = c and (c[l] or c["en"]) or ","
    c_str = c_str:gsub("\n", "")
    local line2 = format_clause(msg.t2, msg.w2, l)
    if c_str == "，" or c_str == "," then
        if ends_with_terminal_punct(line1) then
            return line1, line2
        end
        return line1 .. c_str, line2
    end
    local sep
    if l == "en" then
        sep = ends_with_terminal_punct(line1) and " " or ", "
    else
        sep = ends_with_terminal_punct(line1) and "" or "，"
    end
    return line1 .. sep .. c_str, line2
end

function lexicon.format_single_line(msg, lang)
    local l1, l2 = lexicon.render(msg, lang)
    if l2 and #l2 > 0 then
        return l1 .. " " .. l2
    end
    return l1
end

return lexicon
