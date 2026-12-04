-- DMC5 PvP Fix: hit pipeline.
--
-- Every hooked stage receives the DamageInfo of one hit. Stages of the same
-- hit share one record (keyed by the DamageInfo address) for a couple of
-- frames. A record learns who the victim and the attacker are from the
-- stage owner (`this`) and from the other parameters, then decides whether
-- this is a PvP hit on the local player. Only those hits are changed: the
-- local player's own reaction is computed on the local machine (SSSiyan's
-- PvP routes the remote player's attacks onto the local player there), and
-- the opponent sees it through the normal motion sync.

local util = require("DMC5_PvPFix.util")
local G = require("DMC5_PvPFix.gamedata")
local P = require("DMC5_PvPFix.players")
local C = require("DMC5_PvPFix.config")
local D = require("DMC5_PvPFix.discovery")
local R = require("DMC5_PvPFix.reaction")

local M = {}

M.hooks = {}
M.candidate_count = 0
M.hits = {}
M.frame = 0
M.live = false           -- hooks do work only while true
M.active = false         -- PvP considered active
M.log = util.ring(60)
M.last_trace = nil
M.stats = { stages = 0, pvp_hits = 0, modified = 0, other_hits = 0, errors = 0, last_error = nil,
            undecided = 0, unmanaged = 0, outgoing = 0 }
M.installed = false

local has_storage = (thread ~= nil and thread.get_hook_storage ~= nil)

---------------------------------------------------------------------------
-- Records
---------------------------------------------------------------------------
local function new_rec(key, now)
    return { key = key, frame = M.frame, t = now, trace = {}, stage_count = 0, done = {} }
end

local function short_name(obj)
    if obj == nil then return "?" end
    local info = P.classify(obj)
    local name = util.object_name(obj)
    if info.is_player then
        name = (G.PlayerName[info.player_id or -9] or name)
        if info.is_local then name = name .. " (you)"
        elseif info.is_remote then name = name .. " (remote)"
        elseif info.is_doppel then name = name .. " (doppel)" end
    end
    return name
end
M.short_name = short_name

local function set_victim(rec, ch)
    if ch == nil or rec.victim ~= nil then return end
    rec.victim = ch
    rec.victim_addr = util.addr(ch)
end

local function set_attacker(rec, ch)
    if ch == nil or rec.attacker ~= nil then return end
    if rec.victim_addr ~= nil and util.addr(ch) == rec.victim_addr then return end
    rec.attacker = ch
end

-- Decide whether this record is a PvP hit on the local player.
local function evaluate(rec, cfg, now)
    if rec.decided then return end
    if rec.victim == nil then return end

    local vinfo = P.classify(rec.victim)
    rec.vinfo = vinfo
    if not vinfo.is_local then
        rec.decided, rec.pvp = true, false
        -- Our hit landing on the other player's network copy. Never changed,
        -- only logged: it shows on which machine PvP hits are processed.
        if vinfo.is_remote and vinfo.is_player and not vinfo.is_enemy then
            local ainfo = rec.attacker ~= nil and P.classify(rec.attacker) or nil
            if ainfo == nil or ainfo.is_local or ainfo.is_servant then
                rec.outgoing, rec.reason = true, "your hit on remote player"
            end
        end
        return
    end

    if rec.attacker ~= nil then
        local ainfo = P.classify(rec.attacker)
        rec.ainfo = ainfo
        if ainfo.is_local then
            rec.decided, rec.pvp, rec.reason = true, false, "self"
            return
        end
        if ainfo.is_remote and (ainfo.is_player or ainfo.is_servant) then
            rec.decided, rec.pvp, rec.reason = true, true, "attacker is remote player"
            return
        end
        if ainfo.is_enemy and not ainfo.is_servant then
            P.note_enemy_activity(now)
            rec.decided, rec.pvp, rec.reason = true, false, "enemy"
            return
        end
        if ainfo.is_doppel and ainfo.is_puppet then
            rec.decided, rec.pvp, rec.reason = true, true, "remote doppelganger"
            return
        end
    end

    if cfg.use_attack_ids and rec.attack_data ~= nil then
        local id = util.get(rec.attack_data, G.atk("AttackID"))
        rec.attack_id = rec.attack_id or id
        if G.attack_owner(id) ~= nil then
            rec.decided, rec.pvp, rec.reason = true, true, "player attack id " .. tostring(G.attack_name(id))
            return
        end
    end

    if cfg.duel_fallback and P.remote_count > 0 and not P.enemies_present(now) then
        rec.decided, rec.pvp, rec.reason = true, true, "duel (no enemies)"
        return
    end
end

-- One trace line: the values the game had when the stage was reached and,
-- if the mod changed them, what they became.
local function trace_push(rec, h, phase, before, di)
    if #rec.trace >= 32 or before == nil then return end
    local after = R.read(di)
    rec.trace[#rec.trace + 1] = {
        stage = h.label, phase = phase,
        type = before.type, act = before.act, flag = before.flag, damage = before.damage,
        reaction = before.reaction, guard = before.guard, catch = before.catch,
        new_type = (after.type ~= before.type) and after.type or nil,
        new_act = (after.act ~= before.act) and after.act or nil,
        new_flag = (after.flag ~= before.flag) and after.flag or nil,
        new_damage = (after.damage ~= before.damage) and after.damage or nil,
    }
end

---------------------------------------------------------------------------
-- Stage processing
---------------------------------------------------------------------------
function M.stage(h, args, now)
    local cfg = C.values
    local base = h.is_static and 1 or 2
    local di_ptr = args[base + h.di_index]
    local key = util.ptr_key(di_ptr)
    if key == nil or key == 0 then return nil end

    -- A record lives for the frames of one hit. If this stage already ran to
    -- completion for the record, the game reused the DamageInfo object for
    -- a new hit (pooling), so start a fresh record.
    local rec = M.hits[key]
    if rec ~= nil and (M.frame - rec.frame > 1 or rec.done[h] ~= nil) then
        M.finish(rec, now)
        rec = nil
    end

    local di = nil
    if rec == nil then
        di = util.to_obj(di_ptr)
        if di == nil then
            -- Not a managed object (would mean DamageInfo is passed as a
            -- struct): nothing can be changed safely, count it for the UI.
            h.unmanaged = (h.unmanaged or 0) + 1
            M.stats.unmanaged = (M.stats.unmanaged or 0) + 1
            return nil
        end
        rec = new_rec(key, now)
        M.hits[key] = rec
    else
        di = rec.di
    end
    rec.di = di
    rec.frame = M.frame
    h.calls = (h.calls or 0) + 1
    M.stats.stages = M.stats.stages + 1

    -- Who owns this stage?
    if not h.is_static then
        local self_obj = util.to_obj(args[2])
        local self_char = self_obj and P.owner_of(self_obj) or nil
        if self_char ~= nil then
            if h.role == "damage" then set_victim(rec, self_char)
            elseif h.role == "attack" then set_attacker(rec, self_char) end
        end
        rec.stage_self = rec.stage_self or self_char
    end

    -- Other parameters.
    for _, p in ipairs(h.params) do
        if p.index ~= h.di_index and p.kind ~= "value" then
            local o = util.to_obj(args[base + p.index])
            if o ~= nil then
                if p.kind == "attack_data" then
                    if rec.attack_data == nil and util.get(o, G.atk("AttackID")) ~= nil then rec.attack_data = o end
                elseif p.kind == "act_info" then
                    local atk = util.get(o, "AttackOwnerHitController") or util.get(o, "AttackHitController")
                    set_attacker(rec, P.owner_of(atk))
                else
                    local ch = P.owner_of(o)
                    if ch ~= nil then
                        if h.role == "damage" then set_attacker(rec, ch)
                        elseif h.role == "attack" then set_victim(rec, ch) end
                    end
                end
            end
        end
    end

    evaluate(rec, cfg, now)

    local tracing = cfg.trace_stages and (rec.pvp or rec.outgoing or (rec.victim_addr ~= nil and rec.victim_addr == P.local_addr))
    local before = tracing and R.read(di) or nil
    if rec.pvp then
        h.pvp_calls = (h.pvp_calls or 0) + 1
        R.sync(rec, di, cfg, now, not cfg.observe_only)
    end
    if tracing then trace_push(rec, h, "pre", before, di) end
    return key
end

function M.post_stage(h, key, now)
    local rec = M.hits[key]
    if rec == nil or rec.di == nil then return end
    rec.done[h] = true
    local cfg = C.values
    if rec.pvp then
        local before = cfg.trace_stages and R.read(rec.di) or nil
        R.sync(rec, rec.di, cfg, now, not cfg.observe_only)
        if before then trace_push(rec, h, "post", before, rec.di) end
    end
end

---------------------------------------------------------------------------
-- Finishing a record: commit reaction state, write the hit log.
---------------------------------------------------------------------------
local function flag_diff(a, b)
    if a == nil or b == nil or a == b then return "" end
    local added, removed = {}, {}
    for i = 0, 31 do
        local x, y = util.has_bit(a, i), util.has_bit(b, i)
        if x and not y then removed[#removed + 1] = G.FlagName[i] or tostring(i) end
        if y and not x then added[#added + 1] = G.FlagName[i] or tostring(i) end
    end
    local parts = {}
    if #added > 0 then parts[#parts + 1] = "+" .. table.concat(added, ",+") end
    if #removed > 0 then parts[#parts + 1] = "-" .. table.concat(removed, ",-") end
    return table.concat(parts, " ")
end

function M.finish(rec, now)
    M.hits[rec.key] = nil
    local cfg = C.values
    local local_victim = rec.victim_addr ~= nil and rec.victim_addr == P.local_addr
    if rec.pvp then
        R.commit(rec, cfg, now)
        M.stats.pvp_hits = M.stats.pvp_hits + 1
        if rec.modified then M.stats.modified = M.stats.modified + 1 end
    elseif local_victim then
        if not rec.decided then M.stats.undecided = M.stats.undecided + 1 end
        M.stats.other_hits = M.stats.other_hits + 1
    elseif rec.outgoing then
        M.stats.outgoing = M.stats.outgoing + 1
    end

    if not (rec.pvp or local_victim or rec.outgoing) then return end

    local first = rec.first or (rec.trace[1] or {})
    local entry = {
        t = rec.t,
        pvp = rec.pvp == true,
        dir = rec.outgoing and "out" or "in",
        reason = rec.reason or (rec.decided and "not pvp" or "undecided"),
        attacker = rec.attacker and short_name(rec.attacker) or "?",
        victim = rec.victim and short_name(rec.victim) or "?",
        attack = rec.attack_id and (G.attack_name(rec.attack_id) or tostring(rec.attack_id)) or nil,
        type_in = G.type_name(rec.in_type or first.type),
        type_out = G.type_name(rec.final_type or rec.w_type or rec.in_type or first.type),
        act = rec.w_act and G.act_name(rec.w_act) or (first.act and G.act_name(first.act)) or "?",
        flags = flag_diff(first.flag, rec.w_flag),
        damage_in = first.damage, damage_out = rec.w_damage or rec.in_damage,
        reaction = rec.max_reaction, gauge = rec.gauge_after,
        notes = rec.notes and table.concat(rec.notes, ", ") or "",
        guard = rec.in_guard and G.GuardTypeName[rec.in_guard] or nil,
        catch = rec.catch_kind,
        stages = rec.stage_count or #rec.trace,
        modified = rec.modified == true,
    }
    if cfg.log_hits then util.ring_push(M.log, entry) end
    if #rec.trace > 0 then
        M.last_trace = { entry = entry, trace = rec.trace }
    end
end

---------------------------------------------------------------------------
-- Frame update
---------------------------------------------------------------------------
function M.on_frame(now)
    M.frame = M.frame + 1
    P.frame = M.frame
    for _, rec in pairs(M.hits) do
        if M.frame - rec.frame > 1 then M.finish(rec, now) end
    end
end

function M.set_live(live, active)
    M.live = live
    M.active = active
end

---------------------------------------------------------------------------
-- Installation
---------------------------------------------------------------------------
function M.install()
    if M.installed then return end
    M.installed = true
    local cfg = C.values
    local list, total = D.find_damage_methods({ max_hooks = cfg.max_hooks, include_controller = true })
    M.candidate_count = total or #list

    for _, h in ipairs(list) do
        local pre = function(args)
            if not M.live then return end
            local now = util.now()
            local ok, key = pcall(M.stage, h, args, now)
            if not ok then
                M.stats.errors = M.stats.errors + 1
                M.stats.last_error = tostring(key)
                return
            end
            if has_storage and key ~= nil then
                local okst, st = pcall(thread.get_hook_storage)
                if okst and st ~= nil then st.pvpfix_key = key end
            end
        end
        local post = function(retval)
            if M.live and has_storage then
                local okst, st = pcall(thread.get_hook_storage)
                local key = okst and st and st.pvpfix_key or nil
                if key ~= nil then
                    local ok, err = pcall(M.post_stage, h, key, util.now())
                    if not ok then
                        M.stats.errors = M.stats.errors + 1
                        M.stats.last_error = tostring(err)
                    end
                end
            end
            return retval
        end
        local ok, err = pcall(sdk.hook, h.method, pre, post)
        h.installed = ok
        if not ok then
            h.error = tostring(err)
            util.warn("hook failed: %s (%s)", h.signature, tostring(err))
        end
        M.hooks[#M.hooks + 1] = h
    end

    local n = 0
    for _, h in ipairs(M.hooks) do if h.installed then n = n + 1 end end
    util.log("installed %d/%d damage pipeline hooks (%d candidates)", n, #M.hooks, M.candidate_count)
end

function M.installed_count()
    local n = 0
    for _, h in ipairs(M.hooks) do if h.installed then n = n + 1 end end
    return n
end

function M.clear_log()
    util.ring_clear(M.log)
    M.last_trace = nil
    for k in pairs(M.stats) do
        if type(M.stats[k]) == "number" then M.stats[k] = 0 end
    end
    M.stats.last_error = nil
end

function M.dump_log(path)
    local out = { stats = M.stats, hits = util.ring_list(M.log), last_trace = M.last_trace, hooks = {} }
    for _, h in ipairs(M.hooks) do
        out.hooks[#out.hooks + 1] = { sig = h.signature, role = h.role, installed = h.installed,
                                      calls = h.calls or 0, pvp_calls = h.pvp_calls or 0, error = h.error }
    end
    return pcall(json.dump_file, path, out)
end

return M
