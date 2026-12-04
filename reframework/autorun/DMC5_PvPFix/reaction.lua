-- DMC5 PvP Fix: boss-style reaction model.
--
-- A PvP hit on the local player is described by one
-- app.HitController.DamageInfo that travels through several engine stages
-- (calc, damage, reaction...). `sync` is called at every stage (pre and
-- post). It notices values the game wrote since our last write, re-decides
-- from them, and writes the decision back, so it is idempotent and does
-- not depend on which stage happens to be first.
--
-- Profiles
--   Vanilla    : reactions untouched (flags / grabs / damage options only)
--   Boss-like  : like hitting boss Vergil. Each victim has a reaction gauge
--                fed by DamageInfo.DamageReaction that recovers over time.
--                Below the Lean threshold hits micro-stagger, above it
--                medium hits play normally, above Blown heavy properties
--                (launch, knockdown, blow away) apply. Thresholds are read
--                from the game's CharCommonParam when available.
--   Full combo : every hit plays its own reaction, light hits micro-stagger.

local util = require("DMC5_PvPFix.util")
local G = require("DMC5_PvPFix.gamedata")
local P = require("DMC5_PvPFix.players")

local R = {}

R.victims = {}          -- victim addr -> { gauge, t, protect_until, reset_pending }
R.thresholds = nil      -- { lean, blown, source }

local F = G.Flag
local DT = G.DamageType

---------------------------------------------------------------------------
-- Thresholds
---------------------------------------------------------------------------
function R.refresh_thresholds(cfg)
    local t = G.find_threshold(cfg.threshold_source)
    if t ~= nil then
        R.thresholds = { lean = t.lean, blown = math.max(t.lean, t.blown), source = "game: " .. t.name }
    else
        R.thresholds = { lean = cfg.lean_threshold, blown = cfg.blown_threshold, source = "config" }
    end
    return R.thresholds
end

local function thresholds(cfg)
    if R.thresholds == nil then R.refresh_thresholds(cfg) end
    return R.thresholds
end

---------------------------------------------------------------------------
-- Victim state
---------------------------------------------------------------------------
function R.state(victim_addr, now)
    local s = R.victims[victim_addr]
    if s == nil then
        s = { gauge = 0.0, t = now, protect_until = -1 }
        R.victims[victim_addr] = s
    end
    return s
end

function R.decay(s, now, cfg)
    local dt = now - (s.t or now)
    if dt > 0 then
        s.gauge = math.max(0.0, s.gauge - (cfg.gauge_decay_per_sec or 0) * dt)
        s.t = now
    end
end

function R.reset_all()
    R.victims = {}
end

---------------------------------------------------------------------------
-- Decision
---------------------------------------------------------------------------
local function valid_type(t)
    return type(t) == "number" and t >= DT.Minimum and t <= DT.NormalLL
end

local function attack_alt_type(rec, field)
    if rec.attack_data == nil then return nil end
    local v = util.get(rec.attack_data, G.atk(field))
    if valid_type(v) then return v end
    return nil
end

local function is_catch(rec)
    local flag = rec.in_flag or 0
    if util.has_bit(flag, F.Catch) then return "buster" end
    local c = rec.in_catch
    if c == G.CatchReaction.PullDamage or c == G.CatchReaction.PullAttack then return "snatch" end
    if c == G.CatchReaction.Catch then return "buster" end
    if rec.attack_id ~= nil then
        if G.is_snatch_id(rec.attack_id) then return "snatch" end
        if G.is_buster_id(rec.attack_id) then return "buster" end
    end
    return nil
end

-- Gauge gain of this hit.
local function gain_of(rec, cfg)
    local g = rec.max_reaction or 0.0
    if g <= 0 then g = (rec.in_damage or 0.0) * (cfg.reaction_from_damage or 0.0) end
    if rec.victim_in_dt then g = g * (cfg.dt_reaction_scale or 1.0) end
    return math.max(0.0, g)
end

-- Returns target DamageType (or nil = leave), target flag, notes.
function R.decide(rec, cfg, now)
    local in_type = rec.in_type
    local in_flag = rec.in_flag or 0
    local target_type = nil
    local notes = {}

    local guarded = cfg.respect_guard and rec.in_guard ~= nil and rec.in_guard ~= G.GuardType.NoGuard
    rec.guarded = guarded

    -- Flags ---------------------------------------------------------------
    local flag = in_flag
    if cfg.clear_no_reaction and not guarded then
        flag = flag & ~util.bit(F.NoReaction) & ~util.bit(F.NoAddReaction)
    end
    if cfg.clear_dummy_flag then flag = flag & ~util.bit(F.Dummy) end
    if not cfg.respect_super_armor then flag = flag & ~util.bit(F.SuperArmor) end
    if cfg.force_reaction_flag and not guarded then flag = flag | util.bit(F.ForceReaction) end
    if cfg.disable_stun then flag = flag | util.bit(F.NoAddStun) end

    -- Grabs -----------------------------------------------------------------
    local catch = is_catch(rec)
    rec.catch_kind = catch
    if catch ~= nil and cfg.catch_mode >= 2 then
        flag = flag & ~util.bit(F.Catch)
        if cfg.catch_mode == 2 and not guarded then
            local name = (catch == "snatch") and cfg.snatch_reaction or cfg.buster_reaction
            target_type = DT[name] or DT.NormalL
            notes[#notes + 1] = catch .. "->" .. G.type_name(target_type)
        end
    end

    -- Knockdown protection (wake-up window) -------------------------------
    local vstate = rec.vstate
    if vstate and cfg.down_protect_time > 0 and now < (vstate.protect_until or -1) then
        flag = flag | util.bit(F.NoReaction)
        notes[#notes + 1] = "down-protect"
        return nil, flag, notes
    end

    -- Super armor of the victim wins in every profile.
    if cfg.respect_super_armor and util.has_bit(in_flag, F.SuperArmor) then
        notes[#notes + 1] = "super-armor"
        return target_type, flag, notes
    end

    if guarded or target_type ~= nil or cfg.profile == 1 or in_type == nil then
        return target_type, flag, notes
    end

    -- Reaction profiles -------------------------------------------------------
    if in_type == DT.None then
        if cfg.none_to_micro and ((rec.max_reaction or 0) > 0 or (rec.in_damage or 0) > 0) then
            target_type = DT.Minimum
        end
        return target_type, flag, notes
    end

    if G.LIGHT[in_type] then
        return nil, flag, notes   -- Minimum stays Minimum; flags make sure it plays
    end

    if cfg.profile == 3 then
        return nil, flag, notes   -- full combo: every hit keeps its own property
    end

    -- Boss-like. Same data the game uses against heavy enemies / bosses:
    --   gauge <  Lean          -> micro-stagger (Minimum)
    --   Lean <= gauge < Blown  -> the attack's DamageTypeLean (or a plain lean)
    --   gauge >= Blown         -> the attack's DamageTypeBlown (or its own type)
    -- Launchers / knockdowns can be allowed to bypass the gauge.
    local th = thresholds(cfg)
    local gauge = (rec.gauge_before or 0.0) + gain_of(rec, cfg)
    rec.gauge_after = gauge
    local heavy = G.is_heavy(in_type)
    local use_alt = cfg.use_attack_lean_types

    if heavy and cfg.launchers_ignore_threshold then
        notes[#notes + 1] = "property"
    elseif gauge >= th.blown then
        target_type = use_alt and attack_alt_type(rec, "DamageTypeBlown") or nil
        notes[#notes + 1] = "blown"
    elseif gauge >= th.lean then
        target_type = use_alt and attack_alt_type(rec, "DamageTypeLean") or nil
        if target_type == nil and heavy then target_type = DT.NormalL end
        notes[#notes + 1] = "lean"
    elseif cfg.micro_stagger then
        target_type = DT.Minimum
        notes[#notes + 1] = "micro"
    end
    if target_type == in_type then target_type = nil end
    -- A heavy reaction (launch, knockdown, blow away) empties the gauge, like
    -- a boss that was knocked over starts accumulating from zero again.
    rec.reset_gauge = G.is_heavy(target_type or in_type) and true or nil
    return target_type, flag, notes
end

---------------------------------------------------------------------------
-- Act type for a changed DamageType.
---------------------------------------------------------------------------
function R.act_for(target_type, rec, cfg)
    local status = G.DamageStatus.Ground
    if rec.victim_airborne then status = G.DamageStatus.Fly end
    local act = G.player_act_for(target_type, status)
    if act ~= nil then return act end
    act = G.act_for_type(target_type)
    if act ~= nil and cfg.remap_unknown_acts then
        act = G.SAFE_ACT_REMAP[act] or act
    end
    return act
end

---------------------------------------------------------------------------
-- Sync one stage.
---------------------------------------------------------------------------
local function read(di)
    return {
        type = util.get(di, G.di("DamageType")),
        act = util.get(di, G.di("DamageActType")),
        flag = util.u32(util.get(di, G.di("Flag"))),
        damage = util.get(di, G.di("Damage")),
        reaction = util.get(di, G.di("DamageReaction")),
        stun = util.get(di, G.di("DamageStun")),
        guard = util.get(di, G.di("GuardType")),
        catch = util.get(di, G.di("CatchReactionType")),
    }
end
R.read = read

-- Called for PvP hits only. `write` = false for observe-only mode.
function R.sync(rec, di, cfg, now, write)
    local cur = read(di)
    rec.stage_count = (rec.stage_count or 0) + 1

    if not rec.started then
        rec.started = true
        rec.first = cur
        local vaddr = rec.victim_addr or 0
        local s = R.state(vaddr, now)
        R.decay(s, now, cfg)
        rec.vstate = s
        rec.gauge_before = s.gauge
        rec.gained = 0.0
        if rec.victim ~= nil then
            rec.victim_in_dt = P.in_devil_trigger(rec.victim)
            rec.victim_airborne = P.is_airborne(rec.victim)
        end
        if rec.attack_data ~= nil then
            rec.attack_id = util.get(rec.attack_data, G.atk("AttackID"))
        end
    end

    -- Adopt values the game wrote since our last write.
    if cur.type ~= nil and cur.type ~= rec.w_type then rec.in_type = cur.type end
    if cur.act ~= nil and cur.act ~= rec.w_act then rec.in_act = cur.act end
    if cur.flag ~= nil and cur.flag ~= rec.w_flag then rec.in_flag = cur.flag end
    if cur.damage ~= nil and cur.damage ~= rec.w_damage then rec.in_damage = cur.damage end
    if cur.guard ~= nil then rec.in_guard = cur.guard end
    if cur.catch ~= nil and cur.catch ~= rec.w_catch then rec.in_catch = cur.catch end
    if type(cur.reaction) == "number" and cur.reaction > (rec.max_reaction or 0) then
        rec.max_reaction = cur.reaction
    end

    local target_type, target_flag, notes = R.decide(rec, cfg, now)
    rec.target_type, rec.notes = target_type, notes

    -- Gauge bookkeeping (delta so repeated stages do not double count). A
    -- heavy reaction empties the gauge right away so the next hit of the
    -- same combo starts from zero.
    if rec.vstate ~= nil then
        local g = gain_of(rec, cfg)
        if rec.reset_gauge then
            rec.vstate.gauge = 0.0
        else
            rec.vstate.gauge = rec.vstate.gauge + (g - (rec.gained or 0.0))
        end
        rec.gained = g
    end

    if not write then return end

    -- Flag
    if target_flag ~= nil and cur.flag ~= nil and target_flag ~= cur.flag then
        if util.set(di, G.di("Flag"), target_flag) then rec.w_flag = target_flag; rec.modified = true end
    end

    -- Type / act type. If an earlier stage changed the type but the decision
    -- is now "leave it" (e.g. the reaction value arrived later), put the
    -- game's own values back.
    local want_type = target_type
    if want_type == nil and rec.w_type ~= nil then want_type = rec.in_type end
    if want_type ~= nil and cur.type ~= nil and cur.type ~= want_type then
        if util.set(di, G.di("DamageType"), want_type) then rec.w_type = want_type; rec.modified = true end
    end
    if cur.act ~= nil and cur.act ~= G.ActType.None then
        local want_act = nil
        if target_type ~= nil then
            want_act = R.act_for(target_type, rec, cfg)
        elseif rec.w_act ~= nil then
            want_act = rec.in_act
        end
        if want_act ~= nil and want_act ~= cur.act then
            if util.set(di, G.di("DamageActType"), want_act) then rec.w_act = want_act end
        end
    end

    -- Grab reaction type
    if rec.catch_kind ~= nil and cfg.catch_mode >= 2 and cur.catch ~= nil and cur.catch ~= G.CatchReaction.NoReaction then
        if util.set(di, G.di("CatchReactionType"), G.CatchReaction.NoReaction) then
            rec.w_catch = G.CatchReaction.NoReaction
            rec.modified = true
        end
    end

    -- Snatch pull: point the hit-back toward the attacker.
    if rec.catch_kind == "snatch" and cfg.catch_mode == 2 and not rec.pulled and rec.attacker ~= nil and rec.victim ~= nil then
        local a, v = util.position(rec.attacker), util.position(rec.victim)
        if a and v then
            local dx, dz = a.x - v.x, a.z - v.z
            local len = math.sqrt(dx * dx + dz * dz)
            if len > 0.05 and Vector3f ~= nil then
                pcall(util.set, di, G.di("HitBackVec"), Vector3f.new(dx / len, 0.0, dz / len))
                util.set(di, G.di("HitBackZ"), math.min(len, cfg.snatch_pull))
                rec.pulled = true
            end
        end
    end

    -- Damage scale
    if cfg.damage_scale ~= 1.0 and rec.in_damage ~= nil and rec.in_damage > 0 then
        local want = rec.in_damage * cfg.damage_scale
        if cur.damage ~= want then
            if util.set(di, G.di("Damage"), want) then rec.w_damage = want; rec.modified = true end
        end
    end

    -- Stun
    if cfg.disable_stun and type(cur.stun) == "number" and cur.stun ~= 0 then
        util.set(di, G.di("DamageStun"), 0.0)
    end
end

-- Called once when the hit record expires.
function R.commit(rec, cfg, now)
    local s = rec.vstate
    if s == nil then return end
    local final = rec.w_type or rec.in_type
    if final ~= nil and G.FLOORS[final] and cfg.down_protect_time > 0 then
        s.protect_until = now + cfg.down_protect_time
    end
    rec.final_type = final
end

return R
