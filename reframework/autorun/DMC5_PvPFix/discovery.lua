-- DMC5 PvP Fix: find the damage pipeline at runtime.
--
-- Public dumps of DMC5 only carry type/field names, not method names, so
-- instead of hard-coding hook targets the mod looks through the classes
-- that process hits (app.character.Character, app.Player and its four
-- playable subclasses, app.HitController) for every method that takes an
-- app.HitController.DamageInfo. Confirmed example from other DMC5 mods:
-- app.Player.attackHitCore(app.HitController.DamageInfo).

local util = require("DMC5_PvPFix.util")

local D = {}

D.DAMAGE_INFO = "app.HitController.DamageInfo"

D.CHARACTER_TYPES = {
    "app.character.Character", "app.Player",
    "app.PlayerNero", "app.PlayerDante", "app.PlayerV", "app.PlayerVergilPL",
}
D.CONTROLLER_TYPES = { "app.HitController" }

-- Never hook per-frame or lifecycle functions even if they take a DamageInfo.
local EXCLUDE = { "update", "draw", "debug", "gui", "awake", "destroy", "serialize", "tostring", "clone", "equals", "gethashcode" }

local ATTACK_WORDS = { "attack", "atk", "catch" }
-- Only words that clearly describe the receiving side; "hit" alone is
-- ambiguous (hit stop, hit effect) and stays in the "other" role.
local DAMAGE_WORDS = { "damage", "dmg", "guard", "parry", "caught", "reaction", "stun", "die", "dying" }

local function lower(s) return (s or ""):lower() end

local function has_any(s, words)
    for _, w in ipairs(words) do
        if s:find(w, 1, true) then return true end
    end
    return false
end

function D.role_for(name)
    local n = lower(name)
    -- "attackHitCore", "atkCalcDamage", "onAttackHit"
    if n:find("^attack") or n:find("^atk") or n:find("^onattack") or n:find("^onatk") then return "attack" end
    if has_any(n, ATTACK_WORDS) and not n:find("damage", 1, true) then return "attack" end
    if has_any(n, DAMAGE_WORDS) then return "damage" end
    return "other"
end

local function param_kind(ptype, T)
    if ptype == nil then return "value" end
    local ok, name = pcall(ptype.get_full_name, ptype)
    name = ok and name or ""
    if name == D.DAMAGE_INFO then return "damage_info" end
    if T.attack_data and util.td_is_a(ptype, T.attack_data) then return "attack_data" end
    if T.hit_base and util.td_is_a(ptype, T.hit_base) then return "attack_data" end
    if T.hit_controller and util.td_is_a(ptype, T.hit_controller) then return "hit_controller" end
    if T.character and util.td_is_a(ptype, T.character) then return "character" end
    if T.game_object and util.td_is_a(ptype, T.game_object) then return "game_object" end
    if name == "app.HitController.DamageActInfo" then return "act_info" end
    local okv, is_value = pcall(ptype.is_value_type, ptype)
    if okv and is_value then return "value" end
    return "object"
end

local function find_types(names)
    local out = {}
    for _, n in ipairs(names) do
        local ok, t = pcall(sdk.find_type_definition, n)
        if ok and t ~= nil then out[#out + 1] = { name = n, td = t } end
    end
    return out
end

local function known_types()
    local function t(n)
        local ok, v = pcall(sdk.find_type_definition, n)
        return ok and v or nil
    end
    return {
        attack_data = t("app.AttackUserData"),
        hit_base = t("app.HitBaseUserData"),
        hit_controller = t("app.HitController"),
        character = t("app.character.Character"),
        game_object = t("via.GameObject"),
    }
end

local function signature(m)
    local okn, name = pcall(m.get_name, m)
    local okp, params = pcall(m.get_param_types, m)
    local parts = {}
    if okp and params then
        for _, p in ipairs(params) do
            local okf, pn = pcall(p.get_full_name, p)
            parts[#parts + 1] = okf and pn or "?"
        end
    end
    return (okn and name or "?") .. "(" .. table.concat(parts, ", ") .. ")"
end
D.signature = signature

local function excluded(name)
    local n = lower(name)
    for _, w in ipairs(EXCLUDE) do
        if n:find(w, 1, true) then return true end
    end
    return false
end

-- Score: lower = hooked first when the hook budget is limited.
local function score(entry)
    local n = lower(entry.name)
    local s = 50
    if n:find("core", 1, true) then s = s - 30 end
    if entry.role == "damage" then s = s - 10 elseif entry.role == "attack" then s = s - 5 end
    if entry.owner_kind == "character" then s = s - 5 end
    if #entry.params > 4 then s = s + 10 end
    return s
end

-- Returns the list of hook candidates (sorted, deduplicated by native function).
function D.find_damage_methods(opts)
    opts = opts or {}
    local T = known_types()
    local candidates = {}
    local seen_fn = {}

    local groups = { { kind = "character", names = D.CHARACTER_TYPES } }
    if opts.include_controller ~= false then
        groups[#groups + 1] = { kind = "controller", names = D.CONTROLLER_TYPES }
    end

    for _, group in ipairs(groups) do
        for _, ty in ipairs(find_types(group.names)) do
            local okm, methods = pcall(ty.td.get_methods, ty.td)
            if okm and methods then
                for _, m in ipairs(methods) do
                    local okn, mname = pcall(m.get_name, m)
                    local okp, ptypes = pcall(m.get_param_types, m)
                    if okn and okp and ptypes and not excluded(mname) then
                        local params, di_index = {}, nil
                        for i, p in ipairs(ptypes) do
                            local kind = param_kind(p, T)
                            params[i] = { index = i, kind = kind }
                            if kind == "damage_info" and di_index == nil then di_index = i end
                        end
                        if di_index ~= nil then
                            local okf, fn = pcall(m.get_function, m)
                            local fkey = okf and tostring(fn) or (ty.name .. "." .. signature(m))
                            if not seen_fn[fkey] then
                                seen_fn[fkey] = true
                                local oks, is_static = pcall(m.is_static, m)
                                local entry = {
                                    method = m,
                                    type_name = ty.name,
                                    name = mname,
                                    label = ty.name:gsub("^app%.", "") .. "." .. mname,
                                    signature = ty.name .. "." .. signature(m),
                                    role = D.role_for(mname),
                                    owner_kind = group.kind,
                                    di_index = di_index,
                                    params = params,
                                    is_static = oks and is_static or false,
                                }
                                entry.score = score(entry)
                                candidates[#candidates + 1] = entry
                            end
                        end
                    end
                end
            end
        end
    end

    table.sort(candidates, function(a, b)
        if a.score ~= b.score then return a.score < b.score end
        return a.signature < b.signature
    end)

    local limit = opts.max_hooks or 96
    local out = {}
    for i = 1, math.min(#candidates, limit) do out[i] = candidates[i] end
    return out, #candidates
end

---------------------------------------------------------------------------
-- Research dump: every damage/hit related method and the field layout of
-- the key classes, written to reframework/data/DMC5_PvPFix/.
---------------------------------------------------------------------------
local DUMP_TYPES = {
    "app.character.Character", "app.Player", "app.PlayerNero", "app.PlayerDante",
    "app.PlayerV", "app.PlayerVergilPL", "app.Enemy", "app.HitController",
    "app.HitController.DamageInfo", "app.PlayerManager", "app.NetworkCharacterManager",
    "app.EnemyManager", "app.CharacterManager", "app.player.PlayerBase",
}
local DUMP_WORDS = { "damage", "hit", "reaction", "catch", "caught", "guard", "parry", "stun", "down",
                     "blown", "network", "puppet", "dummy", "pvp", "player", "attack", "super", "armor",
                     "invinc", "muteki", "threshold", "lean", "manual" }

function D.dump(path)
    local out = { types = {} }
    for _, ty in ipairs(find_types(DUMP_TYPES)) do
        local entry = { methods = {}, fields = {} }
        local okm, methods = pcall(ty.td.get_methods, ty.td)
        if okm and methods then
            for _, m in ipairs(methods) do
                local sig = signature(m)
                local l = lower(sig)
                if has_any(l, DUMP_WORDS) or ty.name == "app.HitController" then
                    local okr, rt = pcall(m.get_return_type, m)
                    local rn = (okr and rt) and rt:get_full_name() or "?"
                    entry.methods[#entry.methods + 1] = sig .. " -> " .. rn
                end
            end
            table.sort(entry.methods)
        end
        local okf, fields = pcall(ty.td.get_fields, ty.td)
        if okf and fields then
            for _, f in ipairs(fields) do
                local okt, ft = pcall(f.get_type, f)
                local oko, off = pcall(f.get_offset_from_base, f)
                local oks, st = pcall(f.is_static, f)
                entry.fields[#entry.fields + 1] = string.format("%s%s : %s @0x%X",
                    (oks and st) and "static " or "", f:get_name(),
                    (okt and ft) and ft:get_full_name() or "?", (oko and off) or 0)
            end
        end
        local okp, parent = pcall(ty.td.get_parent_type, ty.td)
        entry.parent = (okp and parent) and parent:get_full_name() or nil
        out.types[ty.name] = entry
    end
    local ok = pcall(json.dump_file, path, out)
    return ok
end

return D
