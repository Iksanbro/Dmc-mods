--[[
    Bury the Light — Devil May Cry 5, Mission 19
    ------------------------------------------------
    Replaces the Mission 19 boss music with "Bury the Light" and makes it adaptive:

      * Dante  : the whole song plays from its beginning to its end, driven by the boss HP.
                 Every part of the song (section) loops seamlessly on the bar grid until the
                 boss HP drops to that section's threshold, then the music moves on (or skips
                 ahead with a beat-matched crossfade if you are dealing damage fast).
                 When the boss dies the song jumps to its outro.
      * Vergil : the same system, but only from the beginning up to the end of the first
                 chorus ("Through vacant halls ... now they remember") — the most epic part
                 is left for Mission 20. The fight ends on that chorus.

    Requires REFramework (DMC5) and the BuryTheLightAudio.dll plugin (reframework/plugins).
    Put your copy of the song into reframework/data/BuryTheLight/ (ogg / mp3 / flac / wav).
    Settings: REFramework menu (Insert) -> Script Generated UI -> "Bury the Light (M19)".
]]

local MOD = "Bury the Light (M19)"
local CONFIG_FILE = "BuryTheLight/config.json"
local DIAG_FILE = "BuryTheLight/diagnostics.json"
local AUDIO_DIR = "reframework/data/BuryTheLight/"
local CONFIG_VERSION = 1

if reframework ~= nil and reframework.get_game_name ~= nil then
    local ok, game = pcall(reframework.get_game_name, reframework)
    if ok and game ~= "dmc5" then
        return
    end
end

------------------------------------------------------------------------------------------------
-- Song map. Timestamps are for the official 9:43 release (Casey Edwards ft. Victor Borba),
-- derived from the time-synced lyrics and a 150 BPM bar grid. Use the "Sync" panel in-game
-- (global offset, per-section nudging) if your file differs.
------------------------------------------------------------------------------------------------

local DEFAULT_SONG = {
    { id = "intro",      name = "Intro",                                start = 0.00,   ["end"] = 56.65,  loop = false },
    { id = "temptation", name = "\"Immortal temptation\"",              start = 56.65,  ["end"] = 82.25,  loop = false },
    { id = "riff",       name = "Riff (instrumental)",                  start = 82.25,  ["end"] = 123.85, loop = true },
    { id = "verse1",     name = "Verse 1 \"I am the storm\"",           start = 123.85, ["end"] = 175.05, loop = true },
    { id = "interlude",  name = "Interlude",                            start = 175.05, ["end"] = 191.05, loop = false },
    { id = "prechorus",  name = "\"Inherit the nightmare\"",            start = 191.05, ["end"] = 216.65, loop = true },
    { id = "chorus1",    name = "Chorus 1 \"Through vacant halls\"",    start = 216.65, ["end"] = 242.25, loop = true },
    { id = "post1",      name = "Post-chorus",                          start = 242.25, ["end"] = 271.05, loop = true },
    { id = "verse2",     name = "Verse 2 \"I am the storm\"",           start = 271.05, ["end"] = 322.25, loop = true },
    { id = "bridge",     name = "\"Disappear into the night\"",         start = 322.25, ["end"] = 347.85, loop = true },
    { id = "breakdown",  name = "Breakdown",                            start = 347.85, ["end"] = 373.45, loop = true },
    { id = "rap",        name = "\"Lurking in the shadows\"",           start = 373.45, ["end"] = 399.05, loop = true },
    { id = "beyond",     name = "\"Beyond the tree\"",                  start = 399.05, ["end"] = 450.25, loop = true },
    { id = "build",      name = "Build-up",                             start = 450.25, ["end"] = 479.05, loop = true },
    { id = "final",      name = "Final chorus \"Bury the light\"",      start = 479.05, ["end"] = 504.65, loop = true },
    { id = "outro",      name = "Outro",                                start = 504.65, ["end"] = -1,     loop = false },
}

-- hp = boss HP (%) at or below which the music is allowed to move into this section.
local DEFAULT_PROFILES = {
    dante = {
        finale = "outro",
        sections = {
            { id = "intro", hp = 100 }, { id = "temptation", hp = 97 }, { id = "riff", hp = 94 },
            { id = "verse1", hp = 88 }, { id = "interlude", hp = 82 }, { id = "prechorus", hp = 77 },
            { id = "chorus1", hp = 71 }, { id = "post1", hp = 64 }, { id = "verse2", hp = 52 },
            { id = "bridge", hp = 45 }, { id = "breakdown", hp = 39 }, { id = "rap", hp = 33 },
            { id = "beyond", hp = 26 }, { id = "build", hp = 18 }, { id = "final", hp = 9 },
            { id = "outro", hp = 0 },
        },
    },
    vergil = {
        finale = "chorus1",
        sections = {
            { id = "intro", hp = 100 }, { id = "temptation", hp = 95 }, { id = "riff", hp = 88 },
            { id = "verse1", hp = 72 }, { id = "interlude", hp = 58 }, { id = "prechorus", hp = 45 },
            { id = "chorus1", hp = 25 },
        },
    },
}

local function deep_copy(v)
    if type(v) ~= "table" then return v end
    local t = {}
    for k, x in pairs(v) do t[k] = deep_copy(x) end
    return t
end

local DEFAULT_CONFIG = {
    version = CONFIG_VERSION,
    enabled = true,
    volume = 0.85,
    audio_file = "",            -- empty: first audio file found in reframework/data/BuryTheLight/
    offset = 0.0,               -- seconds added to every timestamp (if your file starts later/earlier)
    mission = 19,               -- mission number to react to
    require_mission = true,     -- false: react to any boss fight of the right character (testing)
    play_as_dante = true,
    play_as_vergil = true,
    mute_game_bgm = true,
    pause_with_game = true,
    mute_unfocused = true,
    start_delay = 0.5,          -- boss must be present this long before the music starts
    fade_in = 1.5,
    stop_fade = 2.5,
    finale_max_seconds = 0,     -- 0 = let the finale play to its end; otherwise fade out after N s
    retry_reset_jump = 25,      -- boss HP jump (in %) that is treated as a retry / checkpoint restart
    grid = { bpm = 150, beats_per_bar = 4, origin = 2.25, quant_bars = 2 },
    transitions = {
        loop_pre = 0.025, loop_post = 0.025,
        jump_pre = 0.8, jump_post = 0.8,
        max_wait = 12.8, end_fade = 3.0, skip = true,
        finale_wait = 26.0,     -- boss died in the section right before the finale: let it finish if it ends within N s
    },
    song = deep_copy(DEFAULT_SONG),
    profiles = deep_copy(DEFAULT_PROFILES),
    advanced = {
        mission_source = "",    -- "Type::member" picked in the Detection panel ("" = automatic)
        boss_filter = "",       -- substring of the boss type / GameObject name ("" = strongest enemy)
        bgm_strategy = "auto",  -- auto | volume | stop | none
    },
}

------------------------------------------------------------------------------------------------
-- Utilities
------------------------------------------------------------------------------------------------

local A = BTLAudio -- provided by BuryTheLightAudio.dll
local cfg = deep_copy(DEFAULT_CONFIG)
local last_error = nil
local errors_logged = {}
local notes = {}

local function log_info(msg)
    if log ~= nil and log.info ~= nil then log.info("[BuryTheLight] " .. msg) end
end

local function log_error_once(msg)
    last_error = msg
    if not errors_logged[msg] then
        errors_logged[msg] = true
        if log ~= nil and log.error ~= nil then log.error("[BuryTheLight] " .. msg) end
    end
end

local clock_fn = os.clock
if clock_fn == nil and sdk ~= nil then
    -- older REFramework builds have no os.clock: use the engine's uptime
    local okm, m = pcall(function() return sdk.find_type_definition("via.Application"):get_method("get_UpTimeSecond") end)
    clock_fn = function()
        if okm and m ~= nil then
            local ok, v = pcall(m.call, m, nil)
            if ok and type(v) == "number" then return v end
        end
        return 0
    end
end
local function now()
    return clock_fn()
end

local function merge(dst, src)
    for k, v in pairs(src) do
        if type(v) == "table" and type(dst[k]) == "table" and #v == 0 and next(v) ~= nil then
            merge(dst[k], v)
        else
            dst[k] = deep_copy(v)
        end
    end
end

local function load_config()
    if json == nil then return end
    local ok, data = pcall(json.load_file, CONFIG_FILE)
    if not ok or type(data) ~= "table" then return end
    if (data.version or 0) ~= CONFIG_VERSION then
        -- song map / profiles changed between versions: keep the user's simple settings only
        data.song, data.profiles, data.grid = nil, nil, nil
        data.version = CONFIG_VERSION
    end
    merge(cfg, data)
end

local function save_config()
    if json == nil then return end
    pcall(json.dump_file, CONFIG_FILE, cfg, 4)
end

local function fmt_time(t)
    if t == nil then return "--:--" end
    local neg = t < 0
    t = math.abs(t)
    return string.format("%s%d:%05.2f", neg and "-" or "", math.floor(t / 60), t % 60)
end

local function lower(s) return string.lower(tostring(s or "")) end

local function safe_call(obj, method, ...)
    if obj == nil then return nil end
    local ok, r = pcall(obj.call, obj, method, ...)
    if ok then return r end
    return nil
end

local function safe_field(obj, name)
    if obj == nil then return nil end
    local ok, r = pcall(obj.get_field, obj, name)
    if ok then return r end
    return nil
end

local function type_name(obj)
    if obj == nil then return "" end
    local ok, td = pcall(obj.get_type_definition, obj)
    if not ok or td == nil then return "" end
    local ok2, n = pcall(td.get_full_name, td)
    return ok2 and n or ""
end

local INT_TYPES = {
    ["System.Int32"] = true, ["System.UInt32"] = true, ["System.Int16"] = true, ["System.UInt16"] = true,
    ["System.Byte"] = true, ["System.SByte"] = true, ["System.Int64"] = true, ["System.UInt64"] = true,
}
local FLOAT_TYPES = { ["System.Single"] = true, ["System.Double"] = true }

local function td_name(td)
    if td == nil then return "" end
    local ok, n = pcall(td.get_full_name, td)
    return ok and n or ""
end

local function is_enum(td)
    if td == nil then return false end
    local ok, p = pcall(td.get_parent_type, td)
    return ok and p ~= nil and td_name(p) == "System.Enum"
end

local function is_intlike(td) return INT_TYPES[td_name(td)] or is_enum(td) end
local function is_floatlike(td) return FLOAT_TYPES[td_name(td)] == true end

-- Iterates instance fields of an app type and its app parents (stops at via./System. bases).
local function each_field(td, fn)
    local depth = 0
    while td ~= nil and depth < 8 do
        local n = td_name(td)
        if n == "" or n:find("^via%.") or n:find("^System%.") then break end
        local ok, fields = pcall(td.get_fields, td)
        if ok and fields then
            for _, f in ipairs(fields) do
                local ok_s, st = pcall(f.is_static, f)
                if not (ok_s and st) then
                    if fn(f, td) == false then return end
                end
            end
        end
        local okp, p = pcall(td.get_parent_type, td)
        td = okp and p or nil
        depth = depth + 1
    end
end

local function each_method(td, fn)
    local depth = 0
    while td ~= nil and depth < 8 do
        local n = td_name(td)
        if n == "" or n:find("^via%.") or n:find("^System%.") then break end
        local ok, methods = pcall(td.get_methods, td)
        if ok and methods then
            for _, m in ipairs(methods) do
                if fn(m, td) == false then return end
            end
        end
        local okp, p = pcall(td.get_parent_type, td)
        td = okp and p or nil
        depth = depth + 1
    end
end

local function method_info(m)
    local ok1, name = pcall(m.get_name, m)
    local ok2, np = pcall(m.get_num_params, m)
    local ok3, rt = pcall(m.get_return_type, m)
    local ok4, st = pcall(m.is_static, m)
    return ok1 and name or "", ok2 and np or -1, ok3 and rt or nil, ok4 and st or false
end

local function param_type_names(m)
    local ok, ps = pcall(m.get_param_types, m)
    local out = {}
    if ok and ps then
        for i, p in ipairs(ps) do out[i] = td_name(p) end
    end
    return out
end

-- Items of a System.Collections.Generic.List`1<T> or of an array.
local function collection_items(obj, limit)
    local out = {}
    if obj == nil then return out end
    limit = limit or 256
    local tn = type_name(obj)
    if tn:sub(-2) == "[]" then
        local ok, n = pcall(obj.get_size, obj)
        if ok and type(n) == "number" then
            for i = 0, math.min(n, limit) - 1 do
                local oke, e = pcall(obj.get_element, obj, i)
                if oke and e ~= nil then out[#out + 1] = e end
            end
        end
        return out
    end
    local n = safe_call(obj, "get_Count")
    if type(n) == "number" then
        for i = 0, math.min(n, limit) - 1 do
            local e = safe_call(obj, "get_Item", i)
            if e ~= nil then out[#out + 1] = e end
        end
    end
    return out
end

-- Root GameObjects of the current scene and their components (managers usually live here).
local function scene_root_components(filter, max_objects)
    local out = {}
    if sdk == nil then return out end
    local ok, scene = pcall(function()
        local sm = sdk.get_native_singleton("via.SceneManager")
        local smt = sdk.find_type_definition("via.SceneManager")
        return sdk.call_native_func(sm, smt, "get_CurrentScene")
    end)
    if not ok or scene == nil then return out end
    local tr = safe_call(scene, "get_FirstTransform")
    local count = 0
    while tr ~= nil and count < (max_objects or 4000) do
        local go = safe_call(tr, "get_GameObject")
        local comps = go and safe_call(go, "get_Components")
        if comps ~= nil then
            local okc, elems = pcall(comps.get_elements, comps)
            if okc and elems then
                for _, c in ipairs(elems) do
                    local tn = type_name(c)
                    if filter(tn, c) then out[#out + 1] = { obj = c, type = tn, go = go } end
                end
            end
        end
        tr = safe_call(tr, "get_Next")
        count = count + 1
    end
    return out
end

local function guessed_singletons(names)
    local out = {}
    if sdk == nil then return out end
    for _, n in ipairs(names) do
        local okt, td = pcall(sdk.find_type_definition, n)
        if okt and td ~= nil then
            local ok, s = pcall(sdk.get_managed_singleton, n)
            if ok and s ~= nil then out[#out + 1] = { obj = s, type = n } end
        end
    end
    return out
end

------------------------------------------------------------------------------------------------
-- Player / character
------------------------------------------------------------------------------------------------

local Player = {}

function Player.get()
    if sdk == nil then return nil end
    local ok, pm = pcall(sdk.get_managed_singleton, "app.PlayerManager")
    if not ok or pm == nil then return nil end
    return safe_call(pm, "get_manualPlayer")
end

local GO_IDS = { pl0000 = "nero", pl0100 = "dante", pl0300 = "v", pl0800 = "vergil" }

function Player.character(p)
    if p == nil then return nil, "" end
    local tn = type_name(p)
    local l = lower(tn)
    if l:find("vergil") then return "vergil", tn end
    if l:find("dante") then return "dante", tn end
    if l:find("nero") then return "nero", tn end
    if l:find("playerv") then return "v", tn end
    local go = safe_call(p, "get_GameObject")
    local gname = lower(go and safe_call(go, "get_Name") or "")
    for id, ch in pairs(GO_IDS) do
        if gname:find(id) then return ch, tn .. " / " .. gname end
    end
    return "other", tn
end

------------------------------------------------------------------------------------------------
-- HP discovery (reflective): finds current / max HP on an enemy or player object.
------------------------------------------------------------------------------------------------

local HP = { cache = {}, neg = {} }

local HP_NAME = { "hp", "vital", "hitpoint", "life", "health" }
local HP_BAD = { "rate", "ratio", "regen", "recover", "damage", "gauge", "percent", "scale", "timer", "time",
                 "old", "prev", "last", "limit", "reduc", "add", "bonus", "speed", "level", "lv", "flag", "draw", "ui" }
local HP_MAXWORD = { "max", "default", "init", "base", "full", "origin" }
local HOLDER_WORDS = { "hit", "vital", "hp", "status", "life", "health", "param" }

local function has_any(s, words)
    for _, w in ipairs(words) do
        if s:find(w, 1, true) then return true end
    end
    return false
end

local function score_hp_name(n, want_max)
    local l = lower(n)
    if not has_any(l, HP_NAME) then return nil end
    local is_max = has_any(l, HP_MAXWORD)
    if is_max ~= want_max then return nil end
    local bad = l
    for _, w in ipairs(HP_MAXWORD) do bad = bad:gsub(w, "") end
    if has_any(bad, HP_BAD) then return nil end
    local s = 10
    if l:find("now") or l:find("current") or l:find("cur") then s = s + 2 end
    if l == "hp" or l == "_hp" or l == "vital" or l == "_vital" then s = s + 3 end
    return s
end

-- Finds the best float member for current / max HP directly on `obj`.
local function find_hp_members(obj)
    local ok, td = pcall(obj.get_type_definition, obj)
    if not ok or td == nil then return nil end
    local best_cur, best_max = nil, nil
    each_field(td, function(f)
        local okt, ft = pcall(f.get_type, f)
        if okt and is_floatlike(ft) then
            local name = f:get_name()
            local sc = score_hp_name(name, false)
            if sc and (best_cur == nil or sc > best_cur.score) then best_cur = { kind = "field", name = name, score = sc } end
            local sm = score_hp_name(name, true)
            if sm and (best_max == nil or sm > best_max.score) then best_max = { kind = "field", name = name, score = sm } end
        end
    end)
    each_method(td, function(m)
        local name, np, rt, st = method_info(m)
        if np == 0 and not st and name:find("^get_") and is_floatlike(rt) then
            local base = name:sub(5)
            local sc = score_hp_name(base, false)
            if sc and (best_cur == nil or sc - 1 > best_cur.score) then best_cur = { kind = "method", name = name, score = sc - 1 } end
            local sm = score_hp_name(base, true)
            if sm and (best_max == nil or sm - 1 > best_max.score) then best_max = { kind = "method", name = name, score = sm - 1 } end
        end
    end)
    if best_cur == nil then return nil end
    return { cur = best_cur, max = best_max }
end

local function read_member(obj, m)
    if m == nil or obj == nil then return nil end
    local v
    if m.kind == "field" then v = safe_field(obj, m.name) else v = safe_call(obj, m.name) end
    if type(v) == "number" then return v end
    return nil
end

local function get_holder(obj, h)
    if h == nil then return obj end
    if h.kind == "field" then return safe_field(obj, h.name) end
    return safe_call(obj, h.name)
end

-- Builds (and caches per type) the path to the HP members of `obj`.
function HP.accessor(obj)
    local tn = type_name(obj)
    if tn == "" then return nil end
    local cached = HP.cache[tn]
    if cached ~= nil then return cached end
    local failed_at = HP.neg[tn]
    if failed_at ~= nil and now() - failed_at < 5 then return nil end

    local acc = nil
    local direct = find_hp_members(obj)
    if direct ~= nil then
        acc = { holder = nil, cur = direct.cur, max = direct.max, desc = tn .. "." .. direct.cur.name }
    else
        -- look one level deeper: HitController / Vital / Status style holders
        local okt, td = pcall(obj.get_type_definition, obj)
        local holders = {}
        if okt and td ~= nil then
            each_field(td, function(f)
                local name = f:get_name()
                if has_any(lower(name), HOLDER_WORDS) then
                    local okft, ft = pcall(f.get_type, f)
                    if okft and ft ~= nil and not is_floatlike(ft) and not is_intlike(ft) then
                        holders[#holders + 1] = { kind = "field", name = name }
                    end
                end
            end)
            each_method(td, function(m)
                local name, np, rt, st = method_info(m)
                if np == 0 and not st and name:find("^get_") and has_any(lower(name:sub(5)), HOLDER_WORDS)
                    and rt ~= nil and not is_floatlike(rt) and not is_intlike(rt) then
                    holders[#holders + 1] = { kind = "method", name = name }
                end
            end)
        end
        for _, h in ipairs(holders) do
            local sub = get_holder(obj, h)
            if sub ~= nil and type(sub) ~= "number" and type(sub) ~= "boolean" and type(sub) ~= "string" then
                local mem = find_hp_members(sub)
                if mem ~= nil then
                    acc = { holder = h, cur = mem.cur, max = mem.max,
                            desc = tn .. "." .. h.name .. " -> " .. type_name(sub) .. "." .. mem.cur.name }
                    break
                end
            end
        end
    end
    if acc ~= nil then HP.cache[tn] = acc else HP.neg[tn] = now() end
    return acc
end

-- Returns cur, max (max may be nil) for an object.
function HP.read(obj)
    local acc = HP.accessor(obj)
    if acc == nil then return nil end
    local holder = get_holder(obj, acc.holder)
    if holder == nil then return nil end
    local cur = read_member(holder, acc.cur)
    if cur == nil then return nil end
    local max = read_member(holder, acc.max)
    if max ~= nil and max <= 0 then max = nil end
    return cur, max, acc
end

------------------------------------------------------------------------------------------------
-- Mission number discovery
------------------------------------------------------------------------------------------------

local Mission = { candidates = {}, chosen = nil, scanned_at = -1e9, value = nil }

local MISSION_SINGLETONS = {
    "app.GameManager", "app.MissionManager", "app.GameModel", "app.MissionModel", "app.StageManager",
    "app.GameStateManager", "app.GameFlowManager", "app.FlowManager", "app.SaveDataManager", "app.SaveManager",
    "app.ProgressManager", "app.StatusManager", "app.LoadManager", "app.SceneLoadManager", "app.GameSceneManager",
    "app.MainGameManager", "app.MissionFlowManager", "app.MissionController",
}

local function score_mission_member(name, owner)
    local l = lower(name)
    if not l:find("mission") then return nil end
    local s = 0
    if l:find("no") or l:find("num") or l:find("id") or l:find("index") then s = s + 3 end
    if l:find("now") or l:find("current") or l:find("cur") or l:find("play") or l:find("active") then s = s + 2 end
    for _, w in ipairs({ "max", "clear", "count", "prev", "next", "last", "select", "open", "unlock", "total",
                         "rank", "result", "time", "score", "flag", "start", "kind", "type", "mode", "difficulty" }) do
        if l:find(w, 1, true) then s = s - 5 end
    end
    local lo = lower(owner)
    if lo:find("mission") then s = s + 2 end
    if lo:find("game") then s = s + 1 end
    return s
end

local function read_candidate(c)
    local v
    if c.kind == "field" then v = safe_field(c.obj, c.name) else v = safe_call(c.obj, c.name) end
    if type(v) == "number" then return math.floor(v) end
    return nil
end

function Mission.scan()
    Mission.scanned_at = now()
    local sources = guessed_singletons(MISSION_SINGLETONS)
    local seen = {}
    for _, s in ipairs(sources) do seen[s.type] = true end
    for _, c in ipairs(scene_root_components(function(tn)
        local l = lower(tn)
        return not seen[tn] and tn:find("^app%.") ~= nil and (l:find("manager") or l:find("mission") or l:find("game")
            or l:find("stage") or l:find("flow")) ~= nil
    end)) do
        if not seen[c.type] then
            seen[c.type] = true
            sources[#sources + 1] = c
        end
    end

    local cands = {}
    for _, src in ipairs(sources) do
        local okt, td = pcall(src.obj.get_type_definition, src.obj)
        if okt and td ~= nil then
            each_field(td, function(f)
                local okft, ft = pcall(f.get_type, f)
                if okft and is_intlike(ft) then
                    local name = f:get_name()
                    local sc = score_mission_member(name, src.type)
                    if sc ~= nil then
                        cands[#cands + 1] = { obj = src.obj, type = src.type, kind = "field", name = name, score = sc }
                    end
                end
            end)
            each_method(td, function(m)
                local name, np, rt, st = method_info(m)
                if np == 0 and not st and name:find("^get_") and is_intlike(rt) then
                    local sc = score_mission_member(name, src.type)
                    if sc ~= nil then
                        cands[#cands + 1] = { obj = src.obj, type = src.type, kind = "method", name = name, score = sc - 1 }
                    end
                end
            end)
        end
    end
    for _, c in ipairs(cands) do
        c.id = c.type .. "::" .. c.name
        local v = read_candidate(c)
        c.last = v
        if v == nil or v < 0 or v > 30 then c.score = c.score - 4 end
    end
    table.sort(cands, function(a, b) return a.score > b.score end)
    Mission.candidates = cands
    Mission.chosen = nil
    local pinned = cfg.advanced.mission_source
    for _, c in ipairs(cands) do
        if pinned ~= "" and c.id == pinned then Mission.chosen = c break end
    end
    if Mission.chosen == nil and pinned == "" and #cands > 0 and cands[1].score > 0 then
        Mission.chosen = cands[1]
    end
end

function Mission.get()
    local t = now()
    if Mission.chosen == nil then
        if t - Mission.scanned_at > 15 then Mission.scan() end
        if Mission.chosen == nil then
            Mission.value = nil
            return nil
        end
    end
    local v = read_candidate(Mission.chosen)
    if v == nil then
        -- the owning object was probably destroyed (stage change): rescan soon
        Mission.chosen = nil
        Mission.scanned_at = t - 13
    end
    Mission.value = v
    return v
end

------------------------------------------------------------------------------------------------
-- Enemies / boss
------------------------------------------------------------------------------------------------

local Boss = { sources = nil, scanned_at = -1e9, info = nil, list = {} }

local ENEMY_BASES = { "app.EnemyCharacterBase", "app.EnemyBase", "app.Enemy", "app.EnemyCharacter" }

function Boss.scan_sources()
    Boss.scanned_at = now()
    local src = {}
    -- 1) lists / arrays of enemies inside app.EnemyManager
    local ok, em = pcall(sdk.get_managed_singleton, "app.EnemyManager")
    if ok and em ~= nil then
        local okt, td = pcall(em.get_type_definition, em)
        if okt and td ~= nil then
            each_field(td, function(f)
                local okft, ft = pcall(f.get_type, f)
                local n = okft and td_name(ft) or ""
                local l = lower(n)
                if (l:find("list") or n:sub(-2) == "[]") and (l:find("enemy") or n:find("app%.Em%d")) then
                    src[#src + 1] = { kind = "manager", obj = em, field = f:get_name(), desc = "app.EnemyManager." .. f:get_name() }
                end
            end)
        end
    end
    -- 2) every component deriving from a known enemy base type
    for _, base in ipairs(ENEMY_BASES) do
        local okt, td = pcall(sdk.find_type_definition, base)
        if okt and td ~= nil then
            src[#src + 1] = { kind = "components", type = base, desc = "findComponents(" .. base .. ")" }
        end
    end
    -- 3) fallback: root GameObjects with an app.EmXXXX component
    src[#src + 1] = { kind = "roots", desc = "scene roots app.Em*" }
    Boss.sources = src
end

local function current_scene()
    local ok, scene = pcall(function()
        local sm = sdk.get_native_singleton("via.SceneManager")
        local smt = sdk.find_type_definition("via.SceneManager")
        return sdk.call_native_func(sm, smt, "get_CurrentScene")
    end)
    return ok and scene or nil
end

local function enemies_from(source)
    if source.kind == "manager" then
        return collection_items(safe_field(source.obj, source.field), 128)
    elseif source.kind == "components" then
        local scene = current_scene()
        if scene == nil then return {} end
        local okt, t = pcall(sdk.typeof, source.type)
        if not okt or t == nil then return {} end
        return collection_items(safe_call(scene, "findComponents(System.Type)", t), 128)
    else
        if source.cache ~= nil and now() - source.cache_t < 2.0 then return source.cache end
        local out = {}
        for _, c in ipairs(scene_root_components(function(tn) return tn:find("^app%.Em%d%d%d%d") ~= nil end, 3000)) do
            out[#out + 1] = c.obj
        end
        source.cache, source.cache_t = out, now()
        return out
    end
end

local function enemy_label(e)
    local tn = type_name(e)
    local go = safe_call(e, "get_GameObject")
    local gname = go and safe_call(go, "get_Name") or nil
    if gname ~= nil then return tn .. " (" .. tostring(gname) .. ")" end
    return tn
end

-- Returns { obj, frac, cur, max, label, accessor } for the boss, or nil.
function Boss.find()
    if Boss.sources == nil or (Boss.info == nil and now() - Boss.scanned_at > 5) then Boss.scan_sources() end
    local filter = lower(cfg.advanced.boss_filter)
    local best = nil
    local list = {}
    for _, source in ipairs(Boss.sources or {}) do
        local enemies = enemies_from(source)
        for _, e in ipairs(enemies) do
            local cur, max, acc = HP.read(e)
            if cur ~= nil then
                local label = enemy_label(e)
                local item = { obj = e, cur = cur, max = max, label = label, accessor = acc, source = source.desc }
                list[#list + 1] = item
                if filter == "" or lower(label):find(filter, 1, true) then
                    local strength = max or cur
                    if best == nil or strength > (best.max or best.cur) then best = item end
                end
            end
        end
        if #list > 0 then break end -- first source that yields enemies wins
    end
    Boss.list = list
    Boss.info = best
    return best
end

------------------------------------------------------------------------------------------------
-- Game BGM silencer + pause detection (both reflective, every step guarded)
------------------------------------------------------------------------------------------------

local Silencer = { scanned = false, targets = {}, engaged = false, hooked = false, block = false, last_apply = -1e9, desc = "not scanned" }

local BGM_SINGLETONS = {
    "app.BGMManager", "app.BgmManager", "app.SoundManager", "app.WwiseBGMManager", "app.MusicManager",
    "app.BattleBGMManager", "app.BGMController", "app.BgmController", "app.SoundBGMManager",
}

function Silencer.scan()
    Silencer.scanned = true
    local sources = guessed_singletons(BGM_SINGLETONS)
    local seen = {}
    for _, s in ipairs(sources) do seen[s.type] = true end
    for _, c in ipairs(scene_root_components(function(tn)
        local l = lower(tn)
        return tn:find("^app%.") ~= nil and (l:find("bgm") or l:find("music") or l:find("sound")) ~= nil
    end)) do
        if not seen[c.type] then
            seen[c.type] = true
            sources[#sources + 1] = c
        end
    end
    local targets = {}
    for _, src in ipairs(sources) do
        local owner_is_bgm = lower(src.type):find("bgm") or lower(src.type):find("music")
        local okt, td = pcall(src.obj.get_type_definition, src.obj)
        if okt and td ~= nil then
            local t = { obj = src.obj, type = src.type }
            each_method(td, function(m)
                local name, np, rt, st = method_info(m)
                if st then return end
                local l = lower(name)
                local about_bgm = owner_is_bgm or l:find("bgm") or l:find("music")
                if not about_bgm then return end
                local params = param_type_names(m)
                if l:find("vol") and l:find("^set") and np == 1 and FLOAT_TYPES[params[1]] then
                    t.set_volume = t.set_volume or (name .. "(" .. params[1] .. ")")
                elseif l:find("vol") and l:find("^get") and np == 0 and is_floatlike(rt) then
                    t.get_volume = t.get_volume or name
                elseif l:find("^stop") and (np == 0 or (np == 1 and FLOAT_TYPES[params[1]])) then
                    t.stop = t.stop or { sig = name .. "(" .. table.concat(params, ", ") .. ")", np = np }
                elseif (l:find("^play") or l:find("^request") or l:find("^start")) and np >= 1 then
                    t.plays = t.plays or {}
                    t.plays[#t.plays + 1] = m
                end
            end)
            if t.set_volume or t.stop then targets[#targets + 1] = t end
        end
    end
    Silencer.targets = targets
    if #targets == 0 then
        Silencer.desc = "no BGM controller found - set the in-game BGM volume to 0 for this mission"
    else
        local parts = {}
        for _, t in ipairs(targets) do
            parts[#parts + 1] = t.type .. (t.set_volume and (" [" .. t.set_volume .. "]") or "") .. (t.stop and (" [" .. t.stop.sig .. "]") or "")
        end
        Silencer.desc = table.concat(parts, "; ")
    end
end

local function strategy()
    local s = cfg.advanced.bgm_strategy
    if s == "auto" then
        for _, t in ipairs(Silencer.targets) do
            if t.set_volume then return "volume" end
        end
        return "stop"
    end
    return s
end

function Silencer.apply()
    local st = strategy()
    for _, t in ipairs(Silencer.targets) do
        if st == "volume" and t.set_volume then
            if t.saved_volume == nil then
                t.saved_volume = t.get_volume and safe_call(t.obj, t.get_volume) or 1.0
                if type(t.saved_volume) ~= "number" then t.saved_volume = 1.0 end
            end
            safe_call(t.obj, t.set_volume, 0.0)
        elseif st == "stop" and t.stop then
            if t.stop.np == 0 then safe_call(t.obj, t.stop.sig) else safe_call(t.obj, t.stop.sig, 1.0) end
        end
    end
end

function Silencer.install_hooks()
    if Silencer.hooked or sdk == nil or sdk.hook == nil then return end
    Silencer.hooked = true
    for _, t in ipairs(Silencer.targets) do
        for _, m in ipairs(t.plays or {}) do
            pcall(sdk.hook, m, function(args)
                if Silencer.block then return sdk.PreHookResult.SKIP_ORIGINAL end
            end, function(retval) return retval end)
        end
    end
end

function Silencer.engage()
    if not cfg.mute_game_bgm or cfg.advanced.bgm_strategy == "none" then return end
    if not Silencer.scanned then Silencer.scan() end
    Silencer.engaged = true
    if strategy() == "stop" then
        Silencer.install_hooks()
        Silencer.block = true
    end
    Silencer.apply()
    Silencer.last_apply = now()
end

function Silencer.update()
    if not Silencer.engaged then return end
    if now() - Silencer.last_apply > 1.0 then
        Silencer.apply()
        Silencer.last_apply = now()
    end
end

function Silencer.release()
    if not Silencer.engaged then return end
    Silencer.engaged = false
    Silencer.block = false
    for _, t in ipairs(Silencer.targets) do
        if t.set_volume and t.saved_volume ~= nil then
            safe_call(t.obj, t.set_volume, t.saved_volume)
            t.saved_volume = nil
        end
    end
end

local Pause = { scanned_at = -1e9, member = nil, desc = "not found" }

function Pause.scan()
    Pause.scanned_at = now()
    Pause.member = nil
    local sources = guessed_singletons({ "app.GameManager", "app.PauseManager", "app.TimeManager", "app.GameStateManager" })
    for _, c in ipairs(scene_root_components(function(tn)
        local l = lower(tn)
        return tn:find("^app%.") ~= nil and (l:find("pause") or l:find("game") or l:find("time")) ~= nil
    end)) do
        sources[#sources + 1] = c
    end
    for _, src in ipairs(sources) do
        local okt, td = pcall(src.obj.get_type_definition, src.obj)
        if okt and td ~= nil then
            each_field(td, function(f)
                local okft, ft = pcall(f.get_type, f)
                local n = lower(f:get_name())
                if okft and td_name(ft) == "System.Boolean" and (n:match("^_?is_?paused?$") or n:match("^_?paused?$")) then
                    Pause.member = { obj = src.obj, kind = "field", name = f:get_name() }
                    Pause.desc = src.type .. "." .. f:get_name()
                    return false
                end
            end)
            if Pause.member then return end
            each_method(td, function(m)
                local name, np, rt, st = method_info(m)
                local n = lower(name)
                if np == 0 and not st and td_name(rt) == "System.Boolean" and (n:match("^get_?is_?paused?$") or n:match("^is_?paused?$")) then
                    Pause.member = { obj = src.obj, kind = "method", name = name }
                    Pause.desc = src.type .. "." .. name .. "()"
                    return false
                end
            end)
            if Pause.member then return end
        end
    end
end

function Pause.is_paused()
    if not cfg.pause_with_game then return false end
    if Pause.member == nil then
        if now() - Pause.scanned_at > 30 then Pause.scan() end
        if Pause.member == nil then return false end
    end
    local m = Pause.member
    local v
    if m.kind == "field" then v = safe_field(m.obj, m.name) else v = safe_call(m.obj, m.name) end
    if v == nil then Pause.member = nil return false end
    return v == true
end

------------------------------------------------------------------------------------------------
-- Track (plugin side)
------------------------------------------------------------------------------------------------

local Track = { path = nil, opened = false, configured = nil, dirty = true, status = 0, length = 0, missing_reported = false }

local STATUS_TEXT = { [0] = "not loaded", [1] = "decoding...", [2] = "ready",
                      [-1] = "cannot open / decode the file", [-2] = "audio device error", [-3] = "out of memory" }

local AUDIO_NAMES = { "bury_the_light", "Bury the Light", "BuryTheLight", "Bury The Light", "bury the light", "music", "track" }
local AUDIO_EXTS = { "ogg", "mp3", "flac", "wav" }

function Track.find_file()
    if A == nil then return nil end
    local custom = cfg.audio_file or ""
    if custom ~= "" then
        if A.exists(custom) then return custom end
        if A.exists(AUDIO_DIR .. custom) then return AUDIO_DIR .. custom end
    end
    for _, n in ipairs(AUDIO_NAMES) do
        for _, e in ipairs(AUDIO_EXTS) do
            local p = AUDIO_DIR .. n .. "." .. e
            if A.exists(p) then return p end
        end
    end
    if fs ~= nil and fs.glob ~= nil then
        local ok, files = pcall(fs.glob, [[BuryTheLight\\.*\.(ogg|mp3|flac|wav|OGG|MP3|FLAC|WAV)$]])
        if ok and type(files) == "table" then
            for _, f in ipairs(files) do
                local p = "reframework/data/" .. f
                if A.exists(p) then return p end
            end
        end
    end
    return nil
end

function Track.ensure_open()
    if A == nil then return false end
    if not Track.opened then
        Track.path = Track.find_file()
        if Track.path == nil then
            Track.status = -1
            if not Track.missing_reported then
                Track.missing_reported = true
                log_error_once("audio file not found: put bury_the_light.ogg/.mp3/.flac/.wav into " .. AUDIO_DIR)
            end
            return false
        end
        Track.opened = A.open(Track.path)
        Track.dirty = true
        if not Track.opened then
            Track.status = A.status()
            log_error_once("could not open " .. Track.path .. ": " .. (STATUS_TEXT[Track.status] or tostring(Track.status)))
            return false
        end
    end
    Track.status = A.status()
    Track.length = A.length()
    return Track.status == 2
end

function Track.close()
    if A ~= nil and Track.opened then A.unload() end
    Track.opened = false
    Track.configured = nil
    Track.status = 0
end

local function song_by_id()
    local m = {}
    for i, s in ipairs(cfg.song) do m[s.id] = s; s.index = i end
    return m
end

-- Ordered list of { song section, hp } for a profile.
local function profile_sections(profile)
    local p = cfg.profiles[profile]
    local byid = song_by_id()
    local out = {}
    if p == nil then return out end
    for _, e in ipairs(p.sections) do
        local s = byid[e.id]
        if s ~= nil then out[#out + 1] = { song = s, hp = e.hp, id = e.id, entry = e } end
    end
    return out
end

local function finale_index(profile)
    local p = cfg.profiles[profile]
    local secs = profile_sections(profile)
    for i, e in ipairs(secs) do
        if p and e.id == p.finale then return i end
    end
    return #secs
end

function Track.configure(profile)
    local secs = profile_sections(profile)
    local len = A.length()
    local off = cfg.offset or 0
    A.clear_sections()
    for _, e in ipairs(secs) do
        local s = e.song
        local start = s.start + off
        local stop = s["end"]
        if stop == nil or stop < 0 then stop = len else stop = stop + off end
        if len > 0 then stop = math.min(stop, len) end
        local loop_start = (s.loop_start or s.start) + off
        A.add_section(start, stop, loop_start, s.loop == true)
    end
    local g = cfg.grid
    A.set_grid(g.bpm, g.beats_per_bar, g.origin + off, g.quant_bars)
    local t = cfg.transitions
    A.set_transitions(t.loop_pre, t.loop_post, t.jump_pre, t.jump_post, t.max_wait, t.end_fade, t.skip, t.finale_wait or 26.0)
    A.set_volume(cfg.volume)
    A.set_mute_unfocused(cfg.mute_unfocused)
    Track.configured = profile
    Track.dirty = false
end

function Track.ready_for(profile)
    if not Track.ensure_open() then return false end
    if Track.dirty or Track.configured ~= profile then Track.configure(profile) end
    return true
end

------------------------------------------------------------------------------------------------
-- Fight state machine
------------------------------------------------------------------------------------------------

local State = {
    phase = "idle",        -- idle | armed | fight | defeated | done | player_dead
    profile = nil,
    char = nil, char_type = "",
    mission = nil,
    boss_frac = nil, min_frac = 1.0,
    target = 0,
    present_since = nil, lost_since = nil, defeated_at = nil, done_at = nil, idle_since = nil,
    paused = false,
    reason = "",
}

local Test = { enabled = false, profile = "dante", hp = 100.0, running = false, dead = false }

local function target_for(profile, frac)
    local secs = profile_sections(profile)
    local pct = frac * 100.0
    local t = 1
    for i, e in ipairs(secs) do
        if pct <= (e.hp or 0) + 1e-6 then t = i end
    end
    return t
end

local function set_phase(p, reason)
    if State.phase ~= p then
        log_info("phase " .. State.phase .. " -> " .. p .. (reason and (" (" .. reason .. ")") or ""))
    end
    State.phase = p
    State.reason = reason or ""
end

local function start_music(frac)
    local t = target_for(State.profile, frac)
    State.target = t
    State.min_frac = frac
    A.play(t, cfg.fade_in)
    A.set_target(t)
    Silencer.engage()
    set_phase("fight", string.format("boss HP %.0f%%", frac * 100))
end

local function stop_music(fade, phase, reason)
    if A ~= nil then A.stop(fade or cfg.stop_fade) end
    Silencer.release()
    set_phase(phase or "idle", reason)
end

local function on_defeat()
    State.defeated_at = now()
    State.finale_started_at = nil
    A.finish(finale_index(State.profile))
    set_phase("defeated", "boss defeated")
end

-- One detection/update step (10 Hz).
local function step()
    local t = now()
    if A == nil then return end

    -- context ------------------------------------------------------------------------------
    local profile, in_mission, boss = nil, false, nil
    local player_dead = false

    if Test.enabled then
        profile = Test.profile
        in_mission = Test.running
        if in_mission then boss = { frac = Test.dead and 0 or Test.hp / 100.0, label = "test boss" } end
    else
        local player = Player.get()
        local ch, tn = Player.character(player)
        State.char, State.char_type = ch, tn
        if ch == "dante" and cfg.play_as_dante then profile = "dante" end
        if ch == "vergil" and cfg.play_as_vergil then profile = "vergil" end
        local mission = nil
        if player ~= nil then mission = Mission.get() end
        State.mission = mission
        if cfg.require_mission then
            in_mission = mission ~= nil and mission == cfg.mission
        else
            in_mission = player ~= nil
        end
        if player ~= nil and profile ~= nil and in_mission then
            local pc, pm = HP.read(player)
            if pc ~= nil and pc > 0 then State.player_seen_alive = true end
            if pc ~= nil and pc <= 0 and pm ~= nil and pm > 0 and State.player_seen_alive then player_dead = true end
            local b = Boss.find()
            if b ~= nil then
                local max = b.max
                if max == nil then
                    State.assumed_max = math.max(State.assumed_max or 0, b.cur)
                    max = State.assumed_max
                end
                boss = { frac = math.max(0, math.min(1, b.cur / max)), label = b.label, cur = b.cur, max = max }
            end
        end
    end

    if profile == nil or not in_mission then
        if State.phase ~= "idle" then stop_music(cfg.stop_fade, "idle", "left the mission / other character") end
        State.profile = nil
        State.player_seen_alive = false
        State.assumed_max = nil
        State.idle_since = State.idle_since or t
        if Track.opened and not Test.enabled and t - State.idle_since > 60 then Track.close() end
        return
    end
    State.idle_since = nil

    if State.profile ~= profile then
        if State.phase ~= "idle" then stop_music(0.5, "idle", "character changed") end
        State.profile = profile
    end
    if not Track.ready_for(profile) then return end

    State.boss_frac = boss and boss.frac or nil
    State.boss_label = boss and boss.label or nil

    -- pause --------------------------------------------------------------------------------
    local paused = (not Test.enabled) and Pause.is_paused() or false
    if paused ~= State.paused then
        State.paused = paused
        A.set_paused(paused)
    end

    local phase = State.phase
    if phase == "idle" or phase == "armed" then
        if phase == "idle" then set_phase("armed", "mission " .. tostring(cfg.mission) .. " as " .. profile) end
        if boss ~= nil and boss.frac > 0 and not player_dead then
            State.present_since = State.present_since or t
            if t - State.present_since >= (Test.enabled and 0 or cfg.start_delay) then start_music(boss.frac) end
        else
            State.present_since = nil
        end
    elseif phase == "fight" then
        Silencer.update()
        if player_dead then
            stop_music(cfg.stop_fade, "player_dead", "player died")
            return
        end
        if boss ~= nil then
            State.lost_since = nil
            if boss.frac <= 0 then
                on_defeat()
            elseif boss.frac > State.min_frac + (cfg.retry_reset_jump or 25) / 100.0 then
                -- HP went up a lot: retry / checkpoint restart -> start over from the matching section
                start_music(boss.frac)
            else
                State.min_frac = math.min(State.min_frac, boss.frac)
                local tg = target_for(profile, State.min_frac)
                if tg ~= State.target then
                    State.target = tg
                    A.set_target(tg)
                end
            end
        else
            State.lost_since = State.lost_since or t
            if State.min_frac <= 0.03 then
                on_defeat() -- boss vanished at (almost) zero HP: killed
            elseif t - State.lost_since > 3.0 then
                stop_music(cfg.stop_fade, "armed", "boss lost (loading / retry)")
            end
        end
    elseif phase == "defeated" then
        Silencer.update()
        -- the finale is entered on the next bar-grid boundary: measure its length from there
        if State.finale_started_at == nil and (A.section() >= finale_index(profile) or t - State.defeated_at > (cfg.transitions.finale_wait or 26) + 10) then
            State.finale_started_at = t
        end
        local maxs = cfg.finale_max_seconds or 0
        if maxs > 0 and State.finale_started_at ~= nil and t - State.finale_started_at > maxs and A.is_playing() then
            A.stop(4.0)
        end
        if not A.is_playing() then
            Silencer.release()
            State.done_at = t
            set_phase("done", "finale finished")
        end
    elseif phase == "done" then
        -- stays silent until a new fight with full HP appears (mission restarted from the menu)
        if boss ~= nil and boss.frac >= 0.99 and t - (State.done_at or t) > 5 then
            set_phase("armed", "new fight")
        end
    elseif phase == "player_dead" then
        if not player_dead and boss ~= nil and boss.frac > 0 then
            State.present_since = nil
            set_phase("armed", "player is back")
        end
    end
end

------------------------------------------------------------------------------------------------
-- Diagnostics
------------------------------------------------------------------------------------------------

local function diagnostics()
    local report = { time = os.date and os.date() or "", plugin = A and A.version() or "missing" }
    local player = Player.get()
    local ch, tn = Player.character(player)
    report.player = { character = ch, type = tn }
    local pc, pm, pacc = nil, nil, nil
    if player ~= nil then pc, pm, pacc = HP.read(player) end
    report.player.hp = { cur = pc, max = pm, accessor = pacc and pacc.desc or nil }
    Mission.scan()
    report.mission = { chosen = Mission.chosen and Mission.chosen.id or nil, candidates = {} }
    for _, c in ipairs(Mission.candidates) do
        report.mission.candidates[#report.mission.candidates + 1] = { id = c.id, value = read_candidate(c), score = c.score }
    end
    Boss.scan_sources()
    report.enemy_sources = {}
    for _, s in ipairs(Boss.sources or {}) do
        local n = #enemies_from(s)
        report.enemy_sources[#report.enemy_sources + 1] = { source = s.desc, count = n }
    end
    Boss.find()
    report.enemies = {}
    for _, e in ipairs(Boss.list) do
        report.enemies[#report.enemies + 1] = { label = e.label, cur = e.cur, max = e.max, accessor = e.accessor and e.accessor.desc, source = e.source }
    end
    Silencer.scan()
    report.bgm = Silencer.desc
    Pause.scan()
    report.pause = Pause.desc
    report.state = { phase = State.phase, reason = State.reason, profile = State.profile, mission = State.mission }
    pcall(json.dump_file, DIAG_FILE, report, 4)
    return report
end

------------------------------------------------------------------------------------------------
-- REFramework callbacks
------------------------------------------------------------------------------------------------

load_config()

local next_step = 0
local function on_frame()
    if A == nil then return end
    if not cfg.enabled then
        if State.phase ~= "idle" then stop_music(1.0, "idle", "disabled") end
        return
    end
    local t = now()
    if t < next_step then return end
    next_step = t + 0.1
    local ok, err = pcall(step)
    if not ok then log_error_once(tostring(err)) end
end

if re ~= nil then
    re.on_frame(on_frame)
    re.on_script_reset(function()
        if A ~= nil then A.stop(0.2) end
        Silencer.release()
    end)
    re.on_config_save(save_config)
end

------------------------------------------------------------------------------------------------
-- UI
------------------------------------------------------------------------------------------------

local COLOR_OK, COLOR_WARN, COLOR_ERR = 0xFF7FFF7F, 0xFF4FD7FF, 0xFF6F6FFF
local KIND_TEXT = { [0] = "-", "start", "continue", "loop", "jump", "finale jump", "end", "stop", "preview" }
local ui = { profile_idx = 1, diag = nil }
local PROFILE_NAMES = { "dante", "vergil" }

local function changed_any(...)
    for i = 1, select("#", ...) do
        if select(i, ...) then return true end
    end
    return false
end

local function draw_status()
    if A == nil then
        imgui.text_colored("BuryTheLightAudio.dll is not loaded: copy it into reframework/plugins and restart the game.", COLOR_ERR)
        return
    end
    local st = Track.opened and A.status() or Track.status
    local ttxt = STATUS_TEXT[st] or tostring(st)
    imgui.text("Track: " .. (Track.path or "(not found)") .. "  -  " .. ttxt ..
        (st == 2 and ("  " .. fmt_time(A.length())) or ""))
    if Track.path == nil and Track.status == -1 then
        imgui.text_colored("Put your copy of the song into " .. AUDIO_DIR .. " (ogg / mp3 / flac / wav).", COLOR_WARN)
    end
    local char = Test.enabled and ("TEST " .. Test.profile) or (State.char or "-")
    imgui.text(string.format("Phase: %s  |  character: %s  |  mission: %s  |  boss HP: %s",
        State.phase, char, tostring(State.mission or "?"),
        State.boss_frac and string.format("%.1f%%", State.boss_frac * 100) or "-"))
    if State.reason ~= "" then imgui.text("  " .. State.reason) end
    if A.is_playing() then
        local secs = profile_sections(Track.configured or State.profile or "dante")
        local cur = A.section()
        local tgt = A.target()
        local name = secs[cur] and secs[cur].song.name or "-"
        local tname = secs[tgt] and secs[tgt].song.name or "-"
        imgui.text(string.format("Playing %s  [%d/%d] %s   ->  target [%d] %s%s", fmt_time(A.position()), cur, #secs, name, tgt, tname,
            A.is_finale() and "  (FINALE)" or ""))
        local k, from, to, at = A.last_transition()
        imgui.text(string.format("Last transition: %s %d -> %d at %s", KIND_TEXT[k] or "?", from, to, fmt_time(at)))
    end
    if last_error then imgui.text_colored("Last error: " .. last_error, COLOR_ERR) end
end

local function draw_general()
    local c1, c2, c3, c4, c5, c6, c7
    c1, cfg.enabled = imgui.checkbox("Enabled", cfg.enabled)
    c2, cfg.volume = imgui.slider_float("Volume", cfg.volume, 0.0, 1.5, "%.2f")
    c3, cfg.mute_game_bgm = imgui.checkbox("Silence the game's own BGM during the fight", cfg.mute_game_bgm)
    c4, cfg.pause_with_game = imgui.checkbox("Pause with the game", cfg.pause_with_game)
    c5, cfg.mute_unfocused = imgui.checkbox("Pause when the game window is not focused", cfg.mute_unfocused)
    c6, cfg.play_as_dante = imgui.checkbox("Dante (full song)", cfg.play_as_dante)
    imgui.same_line()
    c7, cfg.play_as_vergil = imgui.checkbox("Vergil (up to the end of chorus 1)", cfg.play_as_vergil)
    if c2 and A then A.set_volume(cfg.volume) end
    if c5 and A then A.set_mute_unfocused(cfg.mute_unfocused) end
    if c3 and not cfg.mute_game_bgm then Silencer.release() end
    local c8, fm = imgui.drag_float("Finale max length (s, 0 = to the end)", cfg.finale_max_seconds, 1.0, 0, 600, "%.0f")
    if c8 then cfg.finale_max_seconds = fm end
    local c9, sd = imgui.drag_float("Start delay after the boss appears (s)", cfg.start_delay, 0.1, 0, 30, "%.1f")
    if c9 then cfg.start_delay = sd end
    if changed_any(c1, c2, c3, c4, c5, c6, c7, c8, c9) then save_config() end
end

local function draw_test()
    if not imgui.tree_node("Test mode (hear the system without fighting)") then return end
    local c1
    c1, Test.enabled = imgui.checkbox("Enable test mode (ignores the game)", Test.enabled)
    if c1 and not Test.enabled then
        Test.running = false
        stop_music(0.5, "idle", "test mode off")
    end
    local cp
    cp, ui.profile_idx = imgui.combo("Character", ui.profile_idx, { "Dante", "Vergil" })
    if cp then
        Test.profile = PROFILE_NAMES[ui.profile_idx]
        if Test.running then stop_music(0.3, "idle", "profile changed") end
    end
    local _
    _, Test.hp = imgui.slider_float("Simulated boss HP %", Test.hp, 0.0, 100.0, "%.1f")
    if imgui.button("Start fight") then
        Test.enabled, Test.running, Test.dead = true, true, false
        Test.hp = 100.0
        State.present_since = nil
        if State.phase ~= "idle" then stop_music(0.3, "idle", "test restart") end
    end
    imgui.same_line()
    if imgui.button("-10% HP") then Test.hp = math.max(0.5, Test.hp - 10) end
    imgui.same_line()
    if imgui.button("Kill boss") then Test.dead = true end
    imgui.same_line()
    if imgui.button("Stop") then
        Test.running = false
        stop_music(1.0, "idle", "test stopped")
    end
    imgui.tree_pop()
end

local function draw_sections()
    if not imgui.tree_node("Song sections & boss HP thresholds") then return end
    local _
    _, ui.profile_idx = imgui.combo("Profile", ui.profile_idx, { "Dante (full song)", "Vergil (to end of chorus 1)" })
    local profile = PROFILE_NAMES[ui.profile_idx]
    local p = cfg.profiles[profile]
    local secs = profile_sections(profile)
    local any = false
    imgui.text("hp = the boss HP (%) at which the music may move into the section; loop = repeats until then.")
    for i, e in ipairs(secs) do
        local s = e.song
        imgui.push_id(profile .. i)
        local label = string.format("%2d. %-34s %s - %s", i, s.name, fmt_time(s.start + cfg.offset),
            (s["end"] or -1) < 0 and "end" or fmt_time(s["end"] + cfg.offset))
        if imgui.tree_node_str_id(profile .. "_sec" .. i, label) then
            local c1, c2, c3, c4, c5
            c1, s.start = imgui.drag_float("start (s)", s.start, 0.01, 0, 2000, "%.3f")
            c2, s["end"] = imgui.drag_float("end (s, -1 = end of file)", s["end"], 0.01, -1, 2000, "%.3f")
            c3, s.loop = imgui.checkbox("loop while waiting", s.loop == true)
            local ls = s.loop_start or s.start
            c4, ls = imgui.drag_float("loop start (s)", ls, 0.01, 0, 2000, "%.3f")
            if c4 then s.loop_start = ls end
            c5, e.entry.hp = imgui.slider_float("boss HP threshold %", e.hp, 0, 100, "%.0f")
            local bar = 60.0 / cfg.grid.bpm * cfg.grid.beats_per_bar
            if imgui.button("start -1 bar") then s.start = s.start - bar; c1 = true end
            imgui.same_line()
            if imgui.button("start +1 bar") then s.start = s.start + bar; c1 = true end
            imgui.same_line()
            if imgui.button("end -1 bar") and s["end"] > 0 then s["end"] = s["end"] - bar; c2 = true end
            imgui.same_line()
            if imgui.button("end +1 bar") and s["end"] > 0 then s["end"] = s["end"] + bar; c2 = true end
            local live = (State.phase == "fight" or State.phase == "defeated") and not Test.enabled
            if live then imgui.text("(previews are disabled during a fight)") end
            if not live and imgui.button("Preview start") and A then
                A.preview(math.max(0, s.start + cfg.offset - 3), s.start + cfg.offset + 8)
            end
            imgui.same_line()
            if not live and imgui.button("Preview loop seam") and A and Track.ready_for(profile) then
                local stop = (s["end"] or -1) < 0 and A.length() or (s["end"] + cfg.offset)
                A.play(i, 0.05, math.max(0, stop - 5))
                A.set_target(i)
            end
            imgui.same_line()
            if imgui.button("Stop preview") and A then A.stop(0.3) end
            if changed_any(c1, c2, c3, c4, c5) then any = true end
            imgui.tree_pop()
        end
        imgui.pop_id()
    end
    imgui.text("Finale (played when the boss dies): " .. tostring(p.finale))
    if imgui.button("Reset sections of this profile to defaults") then
        cfg.profiles[profile] = deep_copy(DEFAULT_PROFILES[profile])
        cfg.song = deep_copy(DEFAULT_SONG)
        any = true
    end
    if any then
        Track.dirty = true
        save_config()
    end
    imgui.tree_pop()
end

local function draw_sync()
    if not imgui.tree_node("Sync & transitions") then return end
    local g, t = cfg.grid, cfg.transitions
    local c = {}
    c[1], cfg.offset = imgui.drag_float("Global offset (s)", cfg.offset, 0.005, -10, 10, "%.3f")
    imgui.text("Positive offset if your file starts later than the official release (e.g. extra silence).")
    c[2], g.bpm = imgui.drag_float("Tempo (BPM)", g.bpm, 0.01, 0, 300, "%.2f")
    c[3], g.origin = imgui.drag_float("Grid origin (a downbeat, s)", g.origin, 0.005, 0, 30, "%.3f")
    c[4], g.quant_bars = imgui.drag_float("Early jumps every N bars", g.quant_bars, 1, 1, 16, "%.0f")
    c[5], t.jump_pre = imgui.drag_float("Jump crossfade before (s)", t.jump_pre, 0.01, 0, 4, "%.2f")
    c[6], t.jump_post = imgui.drag_float("Jump crossfade after (s)", t.jump_post, 0.01, 0, 4, "%.2f")
    c[7], t.loop_pre = imgui.drag_float("Loop crossfade before (s)", t.loop_pre, 0.001, 0, 1, "%.3f")
    c[8], t.loop_post = imgui.drag_float("Loop crossfade after (s)", t.loop_post, 0.001, 0, 1, "%.3f")
    c[9], t.max_wait = imgui.drag_float("Max wait for a section end before jumping early (s)", t.max_wait, 0.1, 0, 120, "%.1f")
    c[10], t.end_fade = imgui.drag_float("Fade-out after the last section (s)", t.end_fade, 0.1, 0, 20, "%.1f")
    c[11], t.skip = imgui.checkbox("Skip straight to the target section (otherwise walk through every section)", t.skip)
    c[12], cfg.fade_in = imgui.drag_float("Fade-in at fight start (s)", cfg.fade_in, 0.05, 0, 10, "%.2f")
    c[13], t.finale_wait = imgui.drag_float("Boss died just before the finale: let the section finish if it ends within (s)", t.finale_wait or 26.0, 0.5, 0, 120, "%.1f")
    local any = false
    for i = 1, 13 do any = any or c[i] == true end
    if imgui.button("Reset sync to defaults") then
        cfg.offset = 0
        cfg.grid = deep_copy(DEFAULT_CONFIG.grid)
        cfg.transitions = deep_copy(DEFAULT_CONFIG.transitions)
        any = true
    end
    if any then
        Track.dirty = true
        save_config()
    end
    imgui.tree_pop()
end

local function draw_detection()
    if not imgui.tree_node("Detection & diagnostics") then return end
    local c1, c2, c3, c4, c5, c6
    c1, cfg.require_mission = imgui.checkbox("Only in the mission below (uncheck = any boss fight, for testing)", cfg.require_mission)
    c2, cfg.mission = imgui.drag_int("Mission number", cfg.mission, 1, 0, 30)
    imgui.text("Player: " .. tostring(State.char) .. "  " .. tostring(State.char_type))
    imgui.text("Mission source: " .. (Mission.chosen and Mission.chosen.id or "(not found)") ..
        "  value: " .. tostring(Mission.value))
    if #Mission.candidates > 0 then
        local names, sel = { "automatic" }, 1
        for i, c in ipairs(Mission.candidates) do
            names[#names + 1] = string.format("%s = %s", c.id, tostring(read_candidate(c)))
            if cfg.advanced.mission_source == c.id then sel = i + 1 end
        end
        local ch, v = imgui.combo("Mission member", sel, names)
        if ch then
            cfg.advanced.mission_source = v == 1 and "" or Mission.candidates[v - 1].id
            Mission.chosen = nil
            Mission.scan()
            c3 = true
        end
    end
    if imgui.button("Rescan mission") then Mission.scan() end
    imgui.text("Boss: " .. (Boss.info and string.format("%s  %.0f / %s", Boss.info.label, Boss.info.cur, tostring(Boss.info.max)) or "-"))
    if Boss.info and Boss.info.accessor then imgui.text("  HP via " .. Boss.info.accessor.desc) end
    c4, cfg.advanced.boss_filter = imgui.input_text("Boss filter (part of the type/GameObject name)", cfg.advanced.boss_filter)
    imgui.text("Game BGM control: " .. Silencer.desc)
    local strategies = { "auto", "volume", "stop", "none" }
    local si = 1
    for i, s in ipairs(strategies) do if s == cfg.advanced.bgm_strategy then si = i end end
    local cs
    cs, si = imgui.combo("BGM silencing", si, strategies)
    if cs then cfg.advanced.bgm_strategy = strategies[si]; c5 = true end
    imgui.text("Pause flag: " .. Pause.desc)
    if imgui.button("Write diagnostics (reframework/data/" .. DIAG_FILE .. ")") then
        local ok, r = pcall(diagnostics)
        ui.diag = ok and "written" or ("failed: " .. tostring(r))
    end
    if ui.diag then imgui.same_line(); imgui.text(ui.diag) end
    local c7, f = imgui.input_text("Audio file (name in BuryTheLight/ or full path, empty = auto)", cfg.audio_file)
    if c7 then cfg.audio_file = f; c6 = true end
    if imgui.button("Reload audio file") then
        Track.close()
        Track.missing_reported = false
        last_error = nil
        Track.ensure_open()
    end
    if changed_any(c1, c2, c3, c4, c5, c6) then save_config() end
    imgui.tree_pop()
end

if re ~= nil and imgui ~= nil then
    re.on_draw_ui(function()
        if not imgui.collapsing_header(MOD) then return end
        local ok, err = pcall(function()
            draw_status()
            draw_general()
            draw_test()
            draw_sections()
            draw_sync()
            draw_detection()
        end)
        if not ok then imgui.text_colored("UI error: " .. tostring(err), COLOR_ERR) end
    end)
end

if A == nil then
    log_error_once("BTLAudio missing: install reframework/plugins/BuryTheLightAudio.dll")
else
    A.stop(0.1) -- in case scripts were reset while music was playing
    log_info("loaded, plugin version " .. tostring(A.version()))
end

-- exported for the offline tests
return { State = State, Test = Test, HP = HP, Mission = Mission, Boss = Boss, Silencer = Silencer,
         Track = Track, cfg = cfg, target_for = target_for, step = step, profile_sections = profile_sections,
         finale_index = finale_index, set_clock = function(f) clock_fn = f end }
