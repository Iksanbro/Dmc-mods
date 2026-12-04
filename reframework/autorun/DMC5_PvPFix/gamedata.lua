-- DMC5 PvP Fix: game constants.
--
-- Every enum below was taken from the DMC5 type database (il2cpp cache of
-- REE-Lib-Resources and the RE_RSZ dmc5 dump), so names and values match
-- the game. Field names used elsewhere (Damage, DamageType, Flag, ...) come
-- from the same dumps.

local util = require("DMC5_PvPFix.util")

local G = {}

-- app.AttackUserData.DamageTypeEnum (DamageInfo.DamageType)
G.DamageType = {
    None = -1, Minimum = 0, NormalS = 1, NormalL = 2, Collapse = 3, Blown = 4,
    Upper = 5, Slam = 6, SlamBound = 7, DiagonalBlown = 8, Spin = 9,
    RollingUpper = 10, HyperUpper = 11, HyperUpperAir = 12, Down = 13,
    DownBound = 14, WindS = 15, WindL = 16, SnatchRelase = 17,
    StraightBlown = 18, Tremor = 19, Inhale = 20, MotionContinue = 21,
    Explosion = 22, NormalLL = 23,
}

-- app.AttackUserData.DamageActTypeEnum (DamageInfo.DamageActType)
G.ActType = {
    None = -1, Minimum = 0, NormalS = 1, NormalL = 2, NormalLL = 3, Down = 4,
    DownBound = 5, Slam = 6, SlamBound = 7, Upper = 8, HyperUpper = 9,
    HyperUpperAir = 10, Blown = 11, Collapse = 12, RollingUpper = 13,
    CheckSpin = 14, Spin = 15, DiagonalBlown = 16, WindS = 17, WindL = 18,
    SnatchRelase = 19, StraightBlown = 20, Tremor = 21, Inhale = 22,
    MotionContinue = 23, Explosion = 24,
}

-- app.HitController.DamageInfo.Flags: bit indices into DamageInfo.Flag.
G.Flag = {
    Damage = 0, DieDamage = 1, Catch = 2, NoReaction = 3, Stun = 4,
    InvalidNoDie = 5, NoDie = 6, Die1Hit = 7, Dying = 8, InvalidDamage = 9,
    NoHitEffect = 10, SlowBreak = 11, NoAddStun = 12, NoAddElement = 13,
    Dummy = 14, ForceReaction = 15, DieEnemyHit = 16, HitMyself = 17,
    SuperArmor = 18, FixedDamage = 19, ForceReactionLvUp = 20, NoHitSE = 21,
    MaximumAttack = 22, NoAddReaction = 23, Die1HitFromDifficulty = 24,
    NoDieFromServant = 25, NoDying = 26, NotCalcCatchOthersHit = 27,
    NoAddStylishPoint = 28, NoAddDevilTriggerGauge = 29, Element = 30,
    DontDownStylishRank = 31,
}

-- app.HitController.GuardTypeEnum
G.GuardType = {
    NoGuard = 0, Guard = 1, DefendFail = 2, AttackFail = 3, AttackFailL = 4,
    BothFail = 5, GuardBreak = 6,
}

-- app.HitController.CatchReactionEnum
G.CatchReaction = {
    NoReaction = 0, PullDamage = 1, PullAttack = 2, Catch = 3, Fail = 4,
    FailL = 5, AttackerOnly = 6,
}

-- app.network.NetworkObjectType (flags)
G.NetType = { None = 1, Initialize = 2, SoloPlayer = 4, Replay = 8, Master = 16, Puppet = 32 }

-- app.network.NetworkObjectAttribute (flags)
G.NetAttr = {
    Player = 1, Enemy = 2, Gimmick = 4, Shell = 8, Weapon = 16, Servant = 32,
    LockOnSP = 64, Event = 256, Child = 512, Doppel = 1024, Accessory = 4096,
}

-- app.PlayerID
G.PlayerID = { None = -1, Nero = 0, Dante = 1, Gilver = 2, Vergil = 3, VergilPL = 4 }
G.PlayerName = { [0] = "Nero", [1] = "Dante", [2] = "V", [3] = "Vergil", [4] = "Vergil" }

-- app.CharCommonParam.DamageTypeCharEnum
G.DamageTypeChar = { Player = 0, EnemyVergil = 30, EnemyVergilM20 = 31 }

-- app.CharCommonParam.DamageThresholdCharEnum
G.ThresholdChar = { Player = 0, EnemyVergil = 31, EnemyVergilM20 = 32, EnemyVergilDown = 33 }

-- app.CharCommonParam.DamageStatusTypeEnum
G.DamageStatus = { Ground = 0, Fly = 1, Down = 2 }

---------------------------------------------------------------------------
-- Reverse maps and helpers.
---------------------------------------------------------------------------
local function invert(t)
    local r = {}
    for k, v in pairs(t) do r[v] = k end
    return r
end

G.DamageTypeName = invert(G.DamageType)
G.ActTypeName = invert(G.ActType)
G.FlagName = invert(G.Flag)
G.GuardTypeName = invert(G.GuardType)
G.CatchReactionName = invert(G.CatchReaction)

-- DamageType names in enum order, used by UI combos.
G.DamageTypeList = {}
for v = -1, 23 do G.DamageTypeList[#G.DamageTypeList + 1] = G.DamageTypeName[v] end

function G.type_name(v) return G.DamageTypeName[v] or tostring(v) end
function G.act_name(v) return G.ActTypeName[v] or tostring(v) end

-- Straight name mapping DamageType -> DamageActType (same identifiers).
function G.act_for_type(t)
    local name = G.DamageTypeName[t]
    if name == nil then return nil end
    return G.ActType[name]
end

-- Reaction classes used by the boss model.
G.LIGHT = {
    [G.DamageType.Minimum] = true,
}
G.MEDIUM = {
    [G.DamageType.NormalS] = true, [G.DamageType.NormalL] = true,
    [G.DamageType.NormalLL] = true, [G.DamageType.WindS] = true,
    [G.DamageType.Tremor] = true, [G.DamageType.MotionContinue] = true,
}
G.LAUNCH = {
    [G.DamageType.Upper] = true, [G.DamageType.HyperUpper] = true,
    [G.DamageType.HyperUpperAir] = true, [G.DamageType.RollingUpper] = true,
}
G.KNOCKDOWN = {
    [G.DamageType.Down] = true, [G.DamageType.DownBound] = true,
    [G.DamageType.Slam] = true, [G.DamageType.SlamBound] = true,
    [G.DamageType.Blown] = true, [G.DamageType.DiagonalBlown] = true,
    [G.DamageType.StraightBlown] = true, [G.DamageType.Explosion] = true,
    [G.DamageType.Collapse] = true, [G.DamageType.WindL] = true,
    [G.DamageType.Spin] = true,
}
G.SPECIAL = {
    [G.DamageType.SnatchRelase] = true, [G.DamageType.Inhale] = true,
}

function G.is_heavy(t)
    return G.LAUNCH[t] or G.KNOCKDOWN[t] or G.SPECIAL[t] or false
end

-- Reactions that put the victim on the floor (used by knockdown protection).
G.FLOORS = {
    [G.DamageType.Down] = true, [G.DamageType.DownBound] = true,
    [G.DamageType.Slam] = true, [G.DamageType.SlamBound] = true,
    [G.DamageType.Blown] = true, [G.DamageType.DiagonalBlown] = true,
    [G.DamageType.StraightBlown] = true, [G.DamageType.Explosion] = true,
    [G.DamageType.Collapse] = true,
}

-- Conservative act-type remap used only when the game already converted the
-- reaction and the game's own player conversion table could not be read.
-- Keeps the victim on reactions every playable character is known to have.
G.SAFE_ACT_REMAP = {
    [G.ActType.CheckSpin] = G.ActType.Upper,
    [G.ActType.Spin] = G.ActType.Upper,
    [G.ActType.RollingUpper] = G.ActType.Upper,
    [G.ActType.Inhale] = G.ActType.NormalL,
    [G.ActType.SnatchRelase] = G.ActType.NormalL,
    [G.ActType.Tremor] = G.ActType.NormalS,
    [G.ActType.WindS] = G.ActType.NormalS,
    [G.ActType.MotionContinue] = G.ActType.NormalS,
    [G.ActType.WindL] = G.ActType.Blown,
    [G.ActType.Explosion] = G.ActType.Blown,
    [G.ActType.Collapse] = G.ActType.NormalLL,
    [G.ActType.DiagonalBlown] = G.ActType.Blown,
    [G.ActType.StraightBlown] = G.ActType.Blown,
}

---------------------------------------------------------------------------
-- Field names. The dumps give the serialized names (e.g. "DamageType"); if
-- a build stores one as an auto-property the backing field is used instead.
---------------------------------------------------------------------------
local field_names = {}

function G.field(type_name, logical)
    local key = type_name .. "|" .. logical
    local cached = field_names[key]
    if cached ~= nil then return cached end
    local resolved = logical
    local ok, td = pcall(sdk.find_type_definition, type_name)
    if ok and td ~= nil then
        local lower_first = logical:sub(1, 1):lower() .. logical:sub(2)
        for _, cand in ipairs({ logical, "<" .. logical .. ">k__BackingField", lower_first,
                                "<" .. lower_first .. ">k__BackingField", "_" .. lower_first }) do
            local okf, f = pcall(td.get_field, td, cand)
            if okf and f ~= nil then resolved = cand break end
        end
    end
    field_names[key] = resolved
    return resolved
end

function G.di(logical) return G.field("app.HitController.DamageInfo", logical) end
function G.atk(logical) return G.field("app.AttackUserData", logical) end

---------------------------------------------------------------------------
-- Attack ID classification (app.AttackUserData.AttackIdEnum).
-- 1666 ids; player moves are prefixed Nero_/Dante_/Vergil_/V_ and V's
-- familiars Shadow_/Griffon_/Nightmare_. Enemy attacks use Em*/Default.
---------------------------------------------------------------------------
G.attack_names = nil

local PLAYER_PREFIX = {
    Nero = "Nero", Dante = "Dante", Vergil = "Vergil", V = "V",
    Shadow = "V", Griffon = "V", Nightmare = "V",
}

function G.load_attack_names()
    if G.attack_names ~= nil then return G.attack_names end
    G.attack_names = {}
    local ok, td = pcall(sdk.find_type_definition, "app.AttackUserData.AttackIdEnum")
    if not ok or td == nil then return G.attack_names end
    local ok2, fields = pcall(td.get_fields, td)
    if not ok2 or fields == nil then return G.attack_names end
    for _, f in ipairs(fields) do
        local ok3, is_static = pcall(f.is_static, f)
        if ok3 and is_static then
            local okn, name = pcall(f.get_name, f)
            local okv, value = pcall(f.get_data, f, nil)
            if okn and okv and type(value) == "number" then
                G.attack_names[value] = name
            end
        end
    end
    return G.attack_names
end

function G.attack_name(id)
    if id == nil then return nil end
    return G.load_attack_names()[id]
end

-- Returns owner name ("Nero", "Dante", "Vergil", "V") or nil for enemies.
function G.attack_owner(id)
    local name = G.attack_name(id)
    if name == nil then return nil end
    local prefix = name:match("^([^_]+)_")
    return prefix and PLAYER_PREFIX[prefix] or nil
end

function G.is_buster_id(id)
    local name = G.attack_name(id)
    return name ~= nil and (name:find("Buster", 1, true) ~= nil or name:find("_Catch", 1, true) ~= nil)
end

function G.is_snatch_id(id)
    local name = G.attack_name(id)
    return name ~= nil and name:find("Snatch", 1, true) ~= nil
end

---------------------------------------------------------------------------
-- CharCommonParam (the game's damage reaction tables). Found at runtime by
-- scanning a few singletons for a field of that type. Optional: every user
-- of these tables has a fallback.
---------------------------------------------------------------------------
G.common = {
    last_search = nil,    -- retried every 10 s until the table is found
    param = nil,
    source = nil,
    player_convert = nil, -- [status][damage_type] = act_type
    thresholds = {},      -- list of { name, lean, blown }
    threshold_tbl = {},   -- [threshold_char] = { ground, fly, down }
}

local COMMON_PARAM_HOSTS = {
    "app.CharacterManager", "app.GameManager", "app.EnemyManager",
    "app.PlayerManager", "app.GameModel", "app.BattleManager",
}

local function find_common_param()
    for _, host_name in ipairs(COMMON_PARAM_HOSTS) do
        local ok, host = pcall(sdk.get_managed_singleton, host_name)
        if ok and host ~= nil then
            local td = util.typedef(host)
            while td ~= nil do
                local okf, fields = pcall(td.get_fields, td)
                if okf and fields then
                    for _, f in ipairs(fields) do
                        local okt, ft = pcall(f.get_type, f)
                        local oks, is_static = pcall(f.is_static, f)
                        if okt and ft and not (oks and is_static) then
                            local okn, fname = pcall(ft.get_full_name, ft)
                            if okn and fname == "app.CharCommonParam" then
                                local v = util.get(host, f:get_name())
                                if v ~= nil then return v, host_name .. "." .. f:get_name() end
                            end
                        end
                    end
                end
                local okp, parent = pcall(td.get_parent_type, td)
                td = okp and parent or nil
            end
            -- getter fallback
            for _, m in ipairs({ "get_CharCommonParam", "get_charCommonParam", "get_CommonParam" }) do
                local v = util.call(host, m)
                if v ~= nil and util.is_a(v, "app.CharCommonParam") then return v, host_name .. "." .. m end
            end
        end
    end
    return nil
end

function G.load_common_param()
    local c = G.common
    if c.param ~= nil then return c end
    local now = util.now()
    if c.last_search ~= nil and now - c.last_search < 10.0 then return c end
    local first = (c.last_search == nil)
    c.last_search = now

    local param, source = find_common_param()
    if param == nil then
        if first then util.log("CharCommonParam not found yet; using built-in reaction defaults") end
        return c
    end
    c.param, c.source = param, source
    c.thresholds, c.threshold_tbl, c.player_convert = {}, {}, nil

    -- Reaction thresholds per character class (Lean / Blown).
    local rt = util.get(param, "DamageReactionThreshold")
    for _, pc in ipairs(util.to_list(util.get(rt, "PerChar"))) do
        c.thresholds[#c.thresholds + 1] = {
            name = tostring(util.get(pc, "ClassName") or "?"),
            lean = util.get(pc, "Lean") or 0.0,
            blown = util.get(pc, "Blown") or 0.0,
        }
    end

    -- Threshold table, indexed by DamageThresholdCharEnum.
    local tt = util.get(param, "DamageThresholdTbl")
    for i, row in ipairs(util.to_list(util.get(tt, "CharTbl"))) do
        local function th(name)
            return util.get(util.get(row, name), "Threshold")
        end
        c.threshold_tbl[i - 1] = { ground = th("TypeGround"), fly = th("TypeFly"), down = th("TypeDown"),
                                    name = util.get(row, "CharTableName") }
    end

    -- Player DamageType -> ActType conversion (first PerChar entry = Player,
    -- index order follows DamageTypeCharEnum where Player = 0).
    local conv = util.get(param, "DamageTypeConvert")
    local per_char = util.to_list(util.get(conv, "PerChar"))
    local player_row = nil
    for _, row in ipairs(per_char) do
        local cname = tostring(util.get(row, "ClassName") or "")
        if cname:lower():find("player", 1, true) or cname:lower():find("pl0", 1, true) then
            player_row = row
            break
        end
    end
    player_row = player_row or per_char[1]
    if player_row ~= nil then
        local map = {}
        for si, status in ipairs(util.to_list(util.get(player_row, "PerStatus"))) do
            local m = {}
            for ti, dt in ipairs(util.to_list(util.get(status, "PerDamageType"))) do
                local act = util.get(dt, "ActType")
                if type(act) == "number" then m[ti - 1] = act end
            end
            map[si - 1] = m
        end
        if next(map) ~= nil then c.player_convert = map end
    end

    util.log("CharCommonParam found at %s (%d threshold classes, player convert=%s)",
        tostring(source), #c.thresholds, c.player_convert and "yes" or "no")
    return c
end

-- Find Lean/Blown thresholds for a class name fragment (e.g. "Vergil").
function G.find_threshold(fragment)
    local c = G.load_common_param()
    if fragment == nil or fragment == "" then return nil end
    local frag = fragment:lower()
    for _, t in ipairs(c.thresholds) do
        if t.name:lower():find(frag, 1, true) and (t.lean or 0) > 0 then
            return t
        end
    end
    return nil
end

-- Player conversion of a DamageType for a damage status, if the table was read.
function G.player_act_for(damage_type, status)
    local c = G.common
    if c.player_convert == nil then return nil end
    local m = c.player_convert[status or 0] or c.player_convert[0]
    if m == nil then return nil end
    local act = m[damage_type]
    if act == nil or act == G.ActType.None then return nil end
    return act
end

return G
