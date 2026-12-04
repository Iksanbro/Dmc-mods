-- Behaviour tests for DMC5 PvP Fix against the mock REFramework world.
-- Run with: python3 tests/run_tests.py

local mock = require("mock_reframework")
local W = require("world")

local results = { passed = 0, failed = 0, messages = {} }

local function check(cond, msg)
    if cond then
        results.passed = results.passed + 1
    else
        results.failed = results.failed + 1
        table.insert(results.messages, "FAIL: " .. msg)
    end
end

local function eq(a, b, msg) check(a == b, string.format("%s (got %s, want %s)", msg, tostring(a), tostring(b))) end

local DT = { None = -1, Minimum = 0, NormalS = 1, NormalL = 2, Blown = 4, Upper = 5, Slam = 6, NormalLL = 23 }

-- Load the mod exactly like REFramework's autorun would.
W.setup({ enemies = false })
dofile(MOD_ROOT .. "/DMC5_PvPFix.lua")

local function errors_in_log()
    local errs = {}
    for _, l in ipairs(mock.logs) do
        if l:sub(1, 1) == "E" or l:find("failed") then errs[#errs + 1] = l end
    end
    return errs
end

check(#errors_in_log() == 0, "no load errors: " .. table.concat(errors_in_log(), " | "))
check(_G.DMC5PvPFix ~= nil and _G.DMC5PvPFix.version ~= nil, "public API exported")

local M = require("DMC5_PvPFix.pipeline")
local C = require("DMC5_PvPFix.config")
local T = require("DMC5_PvPFix.tuning")
local P = require("DMC5_PvPFix.players")
local R = require("DMC5_PvPFix.reaction")

-- Hooks: damageCalc, damageSimple, damageHitCore, attackHitCore; never lateUpdateDamage.
local hooked = {}
for _, h in ipairs(M.hooks) do if h.installed then hooked[h.name] = h end end
check(hooked.damageCalc ~= nil, "HitController.damageCalc hooked")
check(hooked.damageSimple ~= nil, "HitController.damageSimple hooked")
check(hooked.damageHitCore ~= nil, "Player.damageHitCore hooked")
check(hooked.attackHitCore ~= nil, "Player.attackHitCore hooked")
check(hooked.lateUpdateDamage == nil, "update methods are not hooked")
eq(hooked.damageCalc and hooked.damageCalc.role, "damage", "damageCalc role")
eq(hooked.attackHitCore and hooked.attackHitCore.role, "attack", "attackHitCore role")

local function frames(n) for _ = 1, n or 1 do mock.frame(1 / 60) end end
local function settle() frames(4) end

-- Activate: remote player present -> PvP active, tuning applied.
frames(40)
check(M.active, "PvP active with a remote puppet present")
eq(P.remote_count, 1, "one remote player")
eq(W.common.f.DamageParameter.f.MinimumDamageCount, 999, "light-hit limiter lifted while PvP active")
eq(W.foe.f._hc.f.NoHitStop, false, "hit stop kept on")

-- 1. Boss-like: first light combo hit from the opponent micro-staggers.
C.values.profile = 2
local atk_s = W.attack(W.ATK.Dante_Rebellion_Stinger, DT.NormalS)
local di, played = W.hit(W.foe, W.me, atk_s, { reaction = 10 })
settle()
eq(played.result, "micro", "light hit below Lean threshold -> micro-stagger plays")
eq(played.type, DT.Minimum, "type rewritten to Minimum")
eq(played.act, 0, "act type rewritten to Minimum")
check(((played.flag >> 14) & 1) == 0, "Dummy flag removed")
local last = M.log.items[M.log.head]
check(last and last.pvp, "hit logged as PvP")
check(last and last.reason == "attacker is remote player", "attacker resolved from HitController param: " .. tostring(last and last.reason))

-- 2. Gauge builds up: after enough reaction the same hit plays normally.
for _ = 1, 3 do W.hit(W.foe, W.me, atk_s, { reaction = 10 }); frames(1) end
settle()
di, played = W.hit(W.foe, W.me, atk_s, { reaction = 10 })
settle()
eq(played.type, DT.NormalS, "above Lean threshold the hit keeps NormalS")
eq(played.result, "react", "and it reacts")

-- 3. Thresholds were read from the game table (EnemyVergil 25/90).
check(R.thresholds and R.thresholds.lean == 25.0 and R.thresholds.blown == 90.0, "thresholds from CharCommonParam")

-- 4. Launcher always launches with default settings.
mock.time = mock.time + 10; frames(2)
local atk_up = W.attack(W.ATK.Dante_Rebellion_HighTime, DT.Upper)
di, played = W.hit(W.foe, W.me, atk_up, { reaction = 5 })
settle()
eq(played.type, DT.Upper, "launcher keeps Upper")
eq(played.result, "react", "launcher reacts")

-- 5. Boss preset: heavy hit below Lean -> micro, above Blown -> full.
C.apply_preset("boss"); R.reset_all()
mock.time = mock.time + 10; frames(2)
di, played = W.hit(W.foe, W.me, atk_up, { reaction = 5 })
settle()
eq(played.type, DT.Minimum, "boss preset: weak launcher on fresh gauge becomes micro-stagger")
for _ = 1, 9 do W.hit(W.foe, W.me, atk_up, { reaction = 10 }); frames(1) end
settle()
di, played = W.hit(W.foe, W.me, W.attack(W.ATK.Dante_Rebellion_HighTime, DT.Upper), { reaction = 10 })
settle()
check(played.type == DT.Upper or played.type == DT.Minimum, "boss preset: launcher after gauge fill")
-- the Blown hit resets the gauge
local vs = R.victims[W.me:get_address()]
check(vs ~= nil and vs.gauge < 90.0, "gauge reset/decayed after a blown reaction")

-- 5b. Boss preset uses the attack's own Lean / Blown variants as the gauge fills.
R.reset_all()
mock.time = mock.time + 10; frames(2)
local atk_alt = W.attack(W.ATK.Dante_Rebellion_Stinger, DT.NormalS, { lean = DT.NormalL, blown = DT.Blown })
local seen = {}
for i = 1, 12 do
    local _, p = W.hit(W.foe, W.me, atk_alt, { reaction = 10 })
    seen[i] = p.type
    frames(1)
end
settle()
eq(seen[1], DT.Minimum, "boss: 1st hit (gauge 10 < 25) micro-staggers")
eq(seen[3], DT.NormalL, "boss: 3rd hit (gauge 30) uses DamageTypeLean")
local blown_at = nil
for i = 1, 12 do if seen[i] == DT.Blown then blown_at = i break end end
check(blown_at ~= nil and blown_at >= 9, "boss: DamageTypeBlown once the gauge passes 90 (hit " .. tostring(blown_at) .. ")")
check(blown_at and seen[blown_at + 1] == DT.Minimum, "boss: gauge empties after the blow-away (next hit micro-staggers)")

-- 6. Full combo: every hit plays its own type.
C.apply_preset("full_combo"); R.reset_all()
mock.time = mock.time + 10; frames(2)
di, played = W.hit(W.foe, W.me, atk_s, { reaction = 1 })
settle()
eq(played.type, DT.NormalS, "full combo keeps NormalS on a fresh gauge")
eq(played.result, "react", "full combo hit reacts (Dummy removed)")

-- 7. Many light hits: limiter lifted so micro-staggers keep playing.
W.me.f._minimum_count = 0
local atk_min = W.attack(W.ATK.Nero_RedQueen_Combo1, DT.Minimum)
local micro_ok = 0
for _ = 1, 8 do
    local _, p = W.hit(W.foe, W.me, atk_min, { reaction = 1 })
    if p.result == "micro" then micro_ok = micro_ok + 1 end
    frames(1)
end
eq(micro_ok, 8, "8/8 light hits micro-stagger with the limiter lifted")

-- 8. Enemy hits are untouched.
C.apply_preset("recommended")
settle()
local enemy_atk = W.attack(W.ATK.Em0000_Attack, DT.NormalS)
mock.writes = 0
local writes_before = mock.writes
di, played = W.hit(W.enemy, W.me, enemy_atk, { reaction = 1 })
settle()
eq(played.type, DT.NormalS, "enemy hit type untouched")
local e = M.log.items[M.log.head]
check(e and not e.pvp and e.reason == "enemy", "enemy hit classified as enemy: " .. tostring(e and e.reason))

-- 9. Our hit on the remote player is not modified on our machine.
local before_type = DT.NormalL
di, played = W.hit(W.me, W.foe, W.attack(W.ATK.Nero_RedQueen_Combo1, DT.NormalL), { reaction = 1 })
settle()
eq(di.f.DamageType, before_type, "hit on the remote puppet untouched")
e = M.log.items[M.log.head]
check(e and e.dir == "out" and not e.pvp and not e.modified, "own hit on remote player logged as outgoing")
eq(M.stats.outgoing, 1, "outgoing counter")

-- 10. Buster -> Slam, catch removed.
mock.time = mock.time + 10; frames(2)
di, played = W.hit(W.foe, W.me, W.attack(W.ATK.Nero_Buster_Main, DT.NormalL), { reaction = 50, flag = 1 | (1 << 2), catch = 3 })
settle()
eq(played.type, DT.Slam, "Buster becomes Slam")
check(((played.flag >> 2) & 1) == 0, "Catch flag removed")
eq(di.f.CatchReactionType, 0, "catch reaction cleared")

-- 11. Snatch -> pulled toward attacker.
mock.time = mock.time + 10; frames(2)
di, played = W.hit(W.foe, W.me, W.attack(W.ATK.Nero_Snatch_Snatch, DT.NormalS), { reaction = 50, catch = 1 })
settle()
eq(played.type, DT.NormalL, "Snatch becomes NormalL")
check(di.f.HitBackVec.x > 0.5 and di.f.HitBackVec.z > 0.7, "hit-back points toward the attacker")

-- 12. Guard respected.
mock.time = mock.time + 10; frames(2)
di, played = W.hit(W.foe, W.me, atk_up, { reaction = 1, guard = 1 })
settle()
eq(played.result, "guard", "guarded hit keeps guard result")
eq(played.type, DT.Upper, "guarded hit type untouched")

-- 13. Super armor respected.
di, played = W.hit(W.foe, W.me, atk_s, { reaction = 1, flag = 1 | (1 << 18) })
settle()
eq(played.result, "armor", "victim super armor kept")

-- 14. Damage scale applied exactly once across stages.
C.values.damage_scale = 2.0
di, played = W.hit(W.foe, W.me, atk_s, { reaction = 50, damage = 100 })
settle()
eq(played.damage, 200, "damage x2 applied once")
C.values.damage_scale = 1.0

-- 15. Duel fallback: no attacker info at all, no enemies -> still PvP.
mock.time = mock.time + 10; frames(2)
di, played = W.hit(W.foe, W.me, atk_s, { reaction = 50, simple = true })
settle()
check(((played.flag >> 14) & 1) == 0, "duel fallback removed Dummy flag")
local found = false
for _, item in ipairs(require("DMC5_PvPFix.util").ring_list(M.log)) do
    if item.reason == "duel (no enemies)" then found = true break end
end
check(found, "duel fallback reason logged")

-- 16. Same, but enemies alive -> attackHitCore runs after the damage, so no change.
W.em.f._enemyList.items = { W.enemy }
frames(30)
di, played = W.hit(W.foe, W.me, atk_s, { reaction = 50, simple = true })
settle()
eq(played.result, "none", "with enemies alive an unresolved hit is not touched (Dummy still set)")
W.em.f._enemyList.items = {}
frames(120)

-- 17. Knockdown protection.
C.values.down_protect_time = 1.0
mock.time = mock.time + 10; frames(2)
local atk_slam = W.attack(W.ATK.Dante_Rebellion_HighTime, DT.Slam)
di, played = W.hit(W.foe, W.me, atk_slam, { reaction = 100 })
settle()
eq(played.result, "react", "slam floors the victim")
di, played = W.hit(W.foe, W.me, atk_s, { reaction = 100 })
settle()
eq(played.result, "none", "hit inside the protection window has no reaction")
mock.time = mock.time + 2; frames(2)
di, played = W.hit(W.foe, W.me, atk_s, { reaction = 100 })
settle()
eq(played.result, "react", "after the window reactions return")
C.values.down_protect_time = 0.0

-- 18. Observe only writes nothing.
C.values.observe_only = true
frames(40)
eq(W.common.f.DamageParameter.f.MinimumDamageCount, 2, "observe only restores parameter patches")
di, played = W.hit(W.foe, W.me, atk_s, { reaction = 1 })
settle()
eq(played.result, "none", "observe only: game behaviour unchanged")
C.values.observe_only = false
frames(40)

-- 19. Remote player leaves -> inactive, patches restored.
W.pm.f._playerList.items = { W.me }
P.known = {}
frames(400)
check(not M.active, "inactive after the remote player left")
eq(W.common.f.DamageParameter.f.MinimumDamageCount, 2, "limiter restored")

-- 19b. Overlay draws.
C.values.show_overlay = true
frames(2)
C.values.show_overlay = false
eq(M.stats.errors, 0, "overlay draws without errors")

-- 20. UI renders without errors, every section open, buttons work.
mock.press["Dump methods"] = true
mock.press["Save hit log"] = true
mock.draw()
mock.press = {}
check(M.stats.last_error == nil or not tostring(M.stats.last_error):find("UI"), "UI draws: " .. tostring(M.stats.last_error))
check(mock.files["DMC5_PvPFix/methods_dump.json"] ~= nil, "methods dump written")
check(mock.files["DMC5_PvPFix/hit_log.json"] ~= nil, "hit log written")
check(mock.imgui_calls > 50, "UI produced widgets")

-- 21. Config persisted.
C.values.dirty_probe = nil
C.dirty = true
frames(200)
check(mock.files["DMC5_PvPFix/config.json"] ~= nil, "config saved")

-- 22. No runtime errors from hooks.
eq(M.stats.errors, 0, "no hook errors (last: " .. tostring(M.stats.last_error) .. ")")

-- 22b. Projectile / weapon HitController: owner found through its owner
-- field, not through the decoy "last attack" field (which points at us).
mock.time = mock.time + 10; frames(2)
local shell = W.make_shell(W.foe, W.me)
local P_ = require("DMC5_PvPFix.players")
eq(P_.owner_of(shell), W.foe, "shell owner resolved through owner field")
W.em.f._enemyList.items = { W.enemy }   -- no duel fallback: must resolve properly
frames(30)
di, played = W.hit(W.foe, W.me, atk_s, { reaction = 50, attacker_hc = shell })
settle()
local e2 = M.log.items[M.log.head]
check(e2 and e2.pvp and e2.reason == "attacker is remote player", "shell hit resolved to the remote player: " .. tostring(e2 and e2.reason))
W.em.f._enemyList.items = {}
frames(120)

-- 23a. A pooled DamageInfo reused for a second hit in the same frame is a new hit.
W.pm.f._playerList.items = { W.me, W.foe }
frames(40)
C.apply_preset("recommended"); R.reset_all()
mock.time = mock.time + 10; frames(2)
local hits_before = M.stats.pvp_hits
local di1, p1 = W.hit(W.foe, W.me, atk_s, { reaction = 10 })
di1.f.DamageType, di1.f.DamageActType, di1.f.Flag, di1.f.DamageReaction = 0, -1, 1 | (1 << 14), 10
mock.invoke(W.m_damageProc, W.me.f._hc, di1, W.foe.f._hc, atk_s)
local p2 = W.played[#W.played]
settle()
eq(M.stats.pvp_hits - hits_before, 2, "reused DamageInfo counted as two PvP hits")
eq(p1.result, "micro", "first pooled hit micro-staggers")
eq(p2.result, "micro", "second pooled hit processed again (Dummy removed, gauge 20 < 25)")

-- 23b. Field name resolver falls back to auto-property backing fields.
mock.new_type("app.TestBacking")
mock.field("app.TestBacking", "<Foo>k__BackingField", "System.Single")
mock.field("app.TestBacking", "Bar", "System.Single")
local Gd = require("DMC5_PvPFix.gamedata")
eq(Gd.field("app.TestBacking", "Foo"), "<Foo>k__BackingField", "backing field resolved")
eq(Gd.field("app.TestBacking", "Bar"), "Bar", "plain field kept")
eq(Gd.di("DamageType"), "DamageType", "DamageInfo.DamageType resolved")

-- 23. Without CharCommonParam the fallback thresholds are used.
W.setup({ common_param = false })
package.loaded["DMC5_PvPFix.gamedata"].common.param = nil
package.loaded["DMC5_PvPFix.gamedata"].common.last_search = nil
R.thresholds = nil
C.values.threshold_source = "NoSuchClass"
R.refresh_thresholds(C.values)
eq(R.thresholds.source, "config", "fallback thresholds when table missing")

return results
