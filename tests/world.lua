-- Toy DMC5 world for the tests: the types/fields the mod touches, with
-- names taken from the DMC5 dumps, plus a fake hit routine that behaves
-- like the reported PvP problems (Dummy-flagged hits and the light-hit
-- limiter swallow reactions).

local mock = require("mock_reframework")
local W = {}

local new_type, field, method = mock.new_type, mock.field, mock.method

-- primitives
for _, n in ipairs({ "System.Void", "System.Single", "System.Int32", "System.UInt32", "System.UInt64",
                     "System.Boolean", "System.String", "System.Object", "System.Type", "via.vec3" }) do
    new_type(n, nil, { value_type = n ~= "System.String" and n ~= "System.Object" and n ~= "System.Type" })
end
for _, n in ipairs({ "app.AttackUserData.DamageTypeEnum", "app.AttackUserData.DamageActTypeEnum",
                     "app.HitController.GuardTypeEnum", "app.HitController.CatchReactionEnum",
                     "app.network.NetworkObjectType", "app.PlayerID", "app.CharCommonParam.DamageThresholdCharEnum" }) do
    new_type(n, "System.Int32", { value_type = true })
end

new_type("via.Component")
new_type("via.Transform")
new_type("via.GameObject")
field("via.GameObject", "_name", "System.String")
method("via.GameObject", "get_Name", {}, function(self) return self.f._name end, { ret = "System.String" })
method("via.GameObject", "get_Transform", {}, function(self) return self.f._tr end, { ret = "via.Transform" })
method("via.GameObject", "getComponent(System.Type)", { "System.Type" }, function(self, t)
    for _, c in ipairs(self.f._components or {}) do
        if c.__type:is_a(t) then return c end
    end
    return nil
end, { ret = "via.Component" })
field("via.Transform", "_pos", "via.vec3")
method("via.Transform", "get_Position", {}, function(self) return self.f._pos end, { ret = "via.vec3" })
method("via.Component", "get_GameObject", {}, function(self) return self.f._go end, { ret = "via.GameObject" })

-- Network status wrapper: app.NetworkStatus`1<...>.bit
new_type("app.NetworkStatus`1<app.network.NetworkObjectAttribute>")
field("app.NetworkStatus`1<app.network.NetworkObjectAttribute>", "bit", "System.UInt32")

-- Characters
new_type("app.character.Character", "via.Component")
field("app.character.Character", "NetworkType", "app.network.NetworkObjectType")
field("app.character.Character", "NetworkAttribute", "app.NetworkStatus`1<app.network.NetworkObjectAttribute>")
field("app.character.Character", "_hc", "app.HitController")
new_type("app.Player", "app.character.Character")
new_type("app.Enemy", "app.character.Character")
for _, n in ipairs({ "app.PlayerNero", "app.PlayerDante", "app.PlayerV", "app.PlayerVergilPL" }) do new_type(n, "app.Player") end

new_type("app.player.Damage")
field("app.player.Damage", "MinimumDamageTimer", "System.Single")
field("app.player.Damage", "MinimumDamageCount", "System.Int32")
new_type("app.PlayerCommonParameter")
field("app.PlayerCommonParameter", "DamageParameter", "app.player.Damage")
field("app.Player", "CommonParamter", "app.PlayerCommonParameter")
field("app.Player", "<playerID>k__BackingField", "app.PlayerID")
field("app.Player", "_ground", "System.Boolean")
method("app.Player", "get_isGround", {}, function(self) return self.f._ground ~= false end, { ret = "System.Boolean" })

-- Parameters
new_type("app.CharacterParameter.BaseParameter")
field("app.CharacterParameter.BaseParameter", "UseThresholdCharTbl", "app.CharCommonParam.DamageThresholdCharEnum")
new_type("app.PlayerParameter")
field("app.PlayerParameter", "BaseParam", "app.CharacterParameter.BaseParameter")
field("app.Player", "<PlayerParam>k__BackingField", "app.PlayerParameter")

-- HitController & DamageInfo
new_type("app.HitController", "via.Component")
field("app.HitController", "<CachedCharacter>k__BackingField", "app.character.Character")
field("app.HitController", "NoHitStop", "System.Boolean")
new_type("app.HitBaseUserData")
new_type("app.AttackUserData", "app.HitBaseUserData")
for _, f in ipairs({ { "AttackID", "System.Int32" }, { "DamageType", "app.AttackUserData.DamageTypeEnum" },
                     { "DamageTypeLean", "app.AttackUserData.DamageTypeEnum" },
                     { "DamageTypeBlown", "app.AttackUserData.DamageTypeEnum" },
                     { "DamageValue", "System.Single" }, { "DmgReactionValue", "System.Single" } }) do
    field("app.AttackUserData", f[1], f[2])
end
new_type("app.HitController.DamageInfo")
for _, f in ipairs({ { "Damage", "System.Single" }, { "DamageReaction", "System.Single" }, { "DamageStun", "System.Single" },
                     { "DamageType", "app.AttackUserData.DamageTypeEnum" }, { "DamageActType", "app.AttackUserData.DamageActTypeEnum" },
                     { "GuardType", "app.HitController.GuardTypeEnum" }, { "CatchReactionType", "app.HitController.CatchReactionEnum" },
                     { "HitBackVec", "via.vec3" }, { "HitBackZ", "System.Single" }, { "Flag", "System.UInt32" } }) do
    field("app.HitController.DamageInfo", f[1], f[2])
end

-- Attack id enum (static literal fields like the real enum)
new_type("app.AttackUserData.AttackIdEnum", "System.Int32", { value_type = true })
W.ATK = { Default = 0, Nero_RedQueen_Combo1 = 100, Nero_Buster_Main = 15, Nero_Snatch_Snatch = 662,
          Dante_Rebellion_Stinger = 900, Dante_Rebellion_HighTime = 901, Em0000_Attack = 1600 }
for name, v in pairs(W.ATK) do field("app.AttackUserData.AttackIdEnum", name, "app.AttackUserData.AttackIdEnum", { static = true, data = v }) end

-- Managers
new_type("System.Collections.Generic.List`1<app.Player>")
new_type("System.Collections.Generic.List`1<app.Enemy>")
for _, ln in ipairs({ "System.Collections.Generic.List`1<app.Player>", "System.Collections.Generic.List`1<app.Enemy>" }) do
    method(ln, "get_Count", {}, function(self) return #self.items end, { ret = "System.Int32" })
    method(ln, "get_Item", { "System.Int32" }, function(self, i) return self.items[i + 1] end, { ret = "System.Object" })
end
new_type("app.PlayerManager")
field("app.PlayerManager", "manualPlayer", "app.Player")
field("app.PlayerManager", "_playerList", "System.Collections.Generic.List`1<app.Player>")
method("app.PlayerManager", "get_manualPlayer", {}, function(self) return self.f.manualPlayer end, { ret = "app.Player" })
new_type("app.EnemyManager")
field("app.EnemyManager", "_enemyList", "System.Collections.Generic.List`1<app.Enemy>")

-- CharCommonParam with Vergil thresholds
new_type("app.CharCommonParam")
new_type("app.CharCommonParam.DamageReactionThresholdParam")
new_type("app.CharCommonParam.DamageReactionThresholdParam.PerCharParam")
new_type("System.Collections.Generic.List`1<PerCharParam>")
method("System.Collections.Generic.List`1<PerCharParam>", "get_Count", {}, function(self) return #self.items end)
method("System.Collections.Generic.List`1<PerCharParam>", "get_Item", { "System.Int32" }, function(self, i) return self.items[i + 1] end)
field("app.CharCommonParam", "DamageReactionThreshold", "app.CharCommonParam.DamageReactionThresholdParam")
field("app.CharCommonParam.DamageReactionThresholdParam", "PerChar", "System.Collections.Generic.List`1<PerCharParam>")
for _, f in ipairs({ { "ClassName", "System.String" }, { "Lean", "System.Single" }, { "Blown", "System.Single" } }) do
    field("app.CharCommonParam.DamageReactionThresholdParam.PerCharParam", f[1], f[2])
end
new_type("app.CharacterManager")
field("app.CharacterManager", "<CommonParam>k__BackingField", "app.CharCommonParam")

---------------------------------------------------------------------------
-- Game behaviour
---------------------------------------------------------------------------
W.played = {}   -- reactions played on the local machine: {victim, act, type}

local function has_bit(v, i) return ((v or 0) >> i) & 1 == 1 end

-- The fake "player damage" routine with the PvP problems baked in.
local function player_react(victim, di)
    local flag = di.f.Flag or 0
    local entry = { victim = victim, type = di.f.DamageType, act = di.f.DamageActType, flag = flag, damage = di.f.Damage }
    if has_bit(flag, 3) or has_bit(flag, 14) then          -- NoReaction / Dummy: swallowed
        entry.result = "none"
    elseif has_bit(flag, 18) then                           -- SuperArmor
        entry.result = "armor"
    elseif di.f.GuardType and di.f.GuardType ~= 0 then
        entry.result = "guard"
    elseif di.f.DamageType == 0 then                         -- Minimum: limiter
        local dp = victim.f.CommonParamter.f.DamageParameter
        victim.f._minimum_count = (victim.f._minimum_count or 0) + 1
        if victim.f._minimum_count > dp.f.MinimumDamageCount then entry.result = "none"
        else entry.result = "micro" end
    else
        entry.result = "react"
    end
    table.insert(W.played, entry)
end

-- Character.damageHitCore(DamageInfo): apply reaction
W.m_damageHitCore = method("app.Player", "damageHitCore", { "app.HitController.DamageInfo" }, function(self, di)
    player_react(self, di)
end)
-- Player.attackHitCore(DamageInfo): attacker callback (runs late)
W.m_attackHitCore = method("app.Player", "attackHitCore", { "app.HitController.DamageInfo" }, function(self, di) end)
-- HitController.damageProc(DamageInfo, HitController attacker, AttackUserData)
W.m_damageProc = method("app.HitController", "damageCalc", { "app.HitController.DamageInfo", "app.HitController", "app.AttackUserData" },
    function(self, di, atk_hc, atk)
        -- calc: copy attack data, convert to act type (identity table)
        di.f.DamageType = atk.f.DamageType
        di.f.DamageActType = ({ [0] = 0, [1] = 1, [2] = 2, [5] = 8, [6] = 6, [4] = 11, [23] = 3 })[di.f.DamageType] or -1
        local owner = self.f["<CachedCharacter>k__BackingField"]
        mock.invoke(W.m_damageHitCore, owner, di)
    end)
-- HitController.damageSimple(DamageInfo): no attacker information at all
W.m_damageSimple = method("app.HitController", "damageSimple", { "app.HitController.DamageInfo" }, function(self, di)
    local owner = self.f["<CachedCharacter>k__BackingField"]
    mock.invoke(W.m_damageHitCore, owner, di)
end)
-- A weapon / shell HitController on its own GameObject. It has a decoy
-- field pointing at the last character it hit and a real owner field.
new_type("app.ShellHitController", "app.HitController")
field("app.ShellHitController", "<LastAttackCharacter>k__BackingField", "app.character.Character")
field("app.ShellHitController", "<OwnerChara>k__BackingField", "app.character.Character")

function W.make_shell(owner, last_hit)
    local go = mock.new("via.GameObject", { _name = "shell" })
    local hc = mock.new("app.ShellHitController", { ["<OwnerChara>k__BackingField"] = owner,
        ["<LastAttackCharacter>k__BackingField"] = last_hit, NoHitStop = false, _go = go })
    go.f._components = { hc }
    return hc
end

-- An update method that must never be hooked
method("app.HitController", "lateUpdateDamage", { "app.HitController.DamageInfo" }, function() end)

---------------------------------------------------------------------------
-- Scene construction
---------------------------------------------------------------------------
function W.make_char(type_name, opts)
    local go = mock.new("via.GameObject", { _name = opts.name or type_name })
    local tr = mock.new("via.Transform", { _pos = opts.pos or { x = 0, y = 0, z = 0 } })
    go.f._tr = tr
    local status = mock.new("app.NetworkStatus`1<app.network.NetworkObjectAttribute>", { bit = opts.attr or 1 })
    local c = mock.new(type_name, { NetworkType = opts.net or 16, NetworkAttribute = status, _go = go })
    local hc = mock.new("app.HitController", { ["<CachedCharacter>k__BackingField"] = c, NoHitStop = opts.no_hitstop or false, _go = go })
    c.f._hc = hc
    go.f._components = { c, hc }
    if mock.types[type_name]:is_a("app.Player") then
        c.f.CommonParamter = opts.common
        c.f["<playerID>k__BackingField"] = opts.pid or 0
        c.f["<PlayerParam>k__BackingField"] = mock.new("app.PlayerParameter", {
            BaseParam = mock.new("app.CharacterParameter.BaseParameter", { UseThresholdCharTbl = 0 }) })
    end
    return c
end

function W.setup(opts)
    opts = opts or {}
    W.played = {}
    local common = mock.new("app.PlayerCommonParameter", {
        DamageParameter = mock.new("app.player.Damage", { MinimumDamageTimer = 1.0, MinimumDamageCount = 2 }) })
    W.common = common
    W.me = W.make_char("app.PlayerNero", { name = "pl0000", net = 16, pid = 0, common = common, pos = { x = 0, y = 0, z = 0 } })
    W.foe = W.make_char("app.PlayerDante", { name = "pl0100", net = 32, pid = 1, common = common, pos = { x = 3, y = 0, z = 4 } })
    W.enemy = W.make_char("app.Enemy", { name = "em0000", net = 16, attr = 2 })
    local pm = mock.new("app.PlayerManager", { manualPlayer = W.me,
        _playerList = mock.list("System.Collections.Generic.List`1<app.Player>", { W.me, W.foe }) })
    local em = mock.new("app.EnemyManager", {
        _enemyList = mock.list("System.Collections.Generic.List`1<app.Enemy>", opts.enemies and { W.enemy } or {}) })
    mock.singletons["app.PlayerManager"] = pm
    mock.singletons["app.EnemyManager"] = em
    W.pm, W.em = pm, em

    if opts.common_param ~= false then
        local per = mock.list("System.Collections.Generic.List`1<PerCharParam>", {
            mock.new("app.CharCommonParam.DamageReactionThresholdParam.PerCharParam", { ClassName = "Player", Lean = 0.0, Blown = 0.0 }),
            mock.new("app.CharCommonParam.DamageReactionThresholdParam.PerCharParam", { ClassName = "EnemyVergil", Lean = 25.0, Blown = 90.0 }),
        })
        local ccp = mock.new("app.CharCommonParam", {
            DamageReactionThreshold = mock.new("app.CharCommonParam.DamageReactionThresholdParam", { PerChar = per }) })
        mock.singletons["app.CharacterManager"] = mock.new("app.CharacterManager", { ["<CommonParam>k__BackingField"] = ccp })
    else
        mock.singletons["app.CharacterManager"] = nil
    end
end

function W.attack(id, dtype, opts)
    opts = opts or {}
    return mock.new("app.AttackUserData", { AttackID = id, DamageType = dtype,
        DamageTypeLean = opts.lean or -1, DamageTypeBlown = opts.blown or -1, DamageValue = 100, DmgReactionValue = opts.reaction or 10 })
end

-- Simulate one hit resolved on the local machine.
function W.hit(attacker, victim, atk, opts)
    opts = opts or {}
    local flag = opts.flag or 1
    if attacker.f.NetworkType == 32 then flag = flag | (1 << 14) end   -- network Dummy
    local di = mock.new("app.HitController.DamageInfo", { Damage = opts.damage or 100, DamageReaction = opts.reaction or 10,
        DamageStun = 5, DamageType = 0, DamageActType = -1, GuardType = opts.guard or 0, CatchReactionType = opts.catch or 0,
        HitBackVec = { x = 0, y = 0, z = 1 }, HitBackZ = 1.0, Flag = flag })
    if opts.simple then
        di.f.DamageType = atk.f.DamageType
        mock.invoke(W.m_damageSimple, victim.f._hc, di)
    else
        mock.invoke(W.m_damageProc, victim.f._hc, di, opts.attacker_hc or attacker.f._hc, atk)
    end
    mock.invoke(W.m_attackHitCore, attacker, di)
    return di, W.played[#W.played]
end

return W
