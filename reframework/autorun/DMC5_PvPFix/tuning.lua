-- DMC5 PvP Fix: player parameter patches.
--
-- While PvP is active a few per-player values are changed and remembered;
-- they are restored as soon as PvP turns off, the option is unticked, or
-- the script is reset, so solo play and co-op against enemies are never
-- affected.
--
--   app.Player.CommonParamter.DamageParameter.MinimumDamageCount
--       app.player.Damage {MinimumDamageTimer, MinimumDamageCount}: the
--       player's limiter for light (Minimum) damage reactions. Against a
--       player opponent it swallows micro-staggers after a few hits.
--   app.HitController.NoHitStop
--       keeps hit stop on for both players.
--   <PlayerParameter>.BaseParam.UseThresholdCharTbl   (experimental)
--       switch the player to the EnemyVergil threshold table so the game's
--       own threshold logic treats them like the boss.

local util = require("DMC5_PvPFix.util")
local G = require("DMC5_PvPFix.gamedata")

local T = {}

T.patches = {}       -- key -> { obj, field, original, value, tag, alive }
T.status = {}        -- tag -> human readable result for the UI

local function key_of(obj, field)
    return tostring(util.addr(obj)) .. ":" .. field
end

function T.patch(obj, field, value, tag)
    if obj == nil then
        T.status[tag] = "object not found"
        return false
    end
    local cur = util.get(obj, field)
    if cur == nil then
        T.status[tag] = "field " .. field .. " not readable"
        return false
    end
    local key = key_of(obj, field)
    local p = T.patches[key]
    if p == nil then
        p = { obj = obj, field = field, original = cur, tag = tag }
        T.patches[key] = p
    end
    p.value, p.alive = value, true
    if cur ~= value then
        if not util.set(obj, field, value) then
            T.status[tag] = "write failed"
            return false
        end
    end
    T.status[tag] = string.format("%s: %s -> %s", field, tostring(p.original), tostring(value))
    return true
end

function T.restore(key)
    local p = T.patches[key]
    if p == nil then return end
    util.set(p.obj, p.field, p.original)
    T.patches[key] = nil
end

function T.restore_all()
    for key in pairs(T.patches) do T.restore(key) end
    T.patches = {}
    T.status = {}
end

---------------------------------------------------------------------------
-- Field discovery (cached per type).
---------------------------------------------------------------------------
local field_cache = {}

-- First instance field (walking parents) whose type satisfies `pred`.
local function find_field(obj, cache_tag, pred)
    local tdef = util.typedef(obj)
    if tdef == nil then return nil end
    local key = tdef:get_full_name() .. "|" .. cache_tag
    local name = field_cache[key]
    if name == nil then
        name = false
        local cur = tdef
        while cur ~= nil and not name do
            local okf, fields = pcall(cur.get_fields, cur)
            if okf and fields then
                for _, f in ipairs(fields) do
                    local oks, st = pcall(f.is_static, f)
                    local okt, ft = pcall(f.get_type, f)
                    if okt and ft and not (oks and st) and pred(ft) then
                        name = f:get_name()
                        break
                    end
                end
            end
            local okp, parent = pcall(cur.get_parent_type, cur)
            cur = okp and parent or nil
        end
        field_cache[key] = name
    end
    if not name then return nil end
    return util.get(obj, name)
end

function T.hit_controller(player)
    local hc_td = sdk.find_type_definition("app.HitController")
    local hc = find_field(player, "hitcontroller", function(ft) return util.td_is_a(ft, hc_td) end)
    if hc == nil then hc = util.get_component(player, "app.HitController") end
    return hc
end

function T.base_param(player)
    local base_td = sdk.find_type_definition("app.CharacterParameter.BaseParameter")
    if base_td == nil then return nil end
    local param = find_field(player, "playerparam", function(ft)
        local okf, f = pcall(ft.get_field, ft, "BaseParam")
        if not okf or f == nil then return false end
        local okt, t = pcall(f.get_type, f)
        return okt and t ~= nil and util.td_is_a(t, base_td)
    end)
    return util.get(param, "BaseParam")
end

function T.damage_param(player)
    local cp = util.get(player, "CommonParamter") or util.get(player, "CommonParameter")
    return util.get(cp, "DamageParameter")
end

---------------------------------------------------------------------------
-- Per-frame update (throttled by the caller).
---------------------------------------------------------------------------
function T.update(active, players, cfg)
    if not active or cfg.observe_only then
        if next(T.patches) ~= nil then T.restore_all() end
        return
    end

    for _, p in pairs(T.patches) do p.alive = false end

    for _, info in ipairs(players) do
        if info.is_player and not info.is_doppel and (info.is_local or info.is_remote) then
            local obj = info.obj
            if cfg.unlimit_minimum_damage then
                T.patch(T.damage_param(obj), "MinimumDamageCount", cfg.minimum_damage_count, "micro-stagger limiter")
            end
            if cfg.force_hitstop then
                T.patch(T.hit_controller(obj), "NoHitStop", false, "hit stop")
            end
            if cfg.boss_threshold_table then
                T.patch(T.base_param(obj), "UseThresholdCharTbl", G.ThresholdChar.EnemyVergil, "boss threshold table")
            end
        end
    end

    for key, p in pairs(T.patches) do
        if not p.alive then T.restore(key) end
    end
end

return T
