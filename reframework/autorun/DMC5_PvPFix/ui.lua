-- DMC5 PvP Fix: REFramework menu (Insert key -> Script Generated UI).
-- Labels are English on purpose: REFramework's default font has no
-- Cyrillic glyphs. Every option is described in README.md (Russian).

local util = require("DMC5_PvPFix.util")
local G = require("DMC5_PvPFix.gamedata")
local P = require("DMC5_PvPFix.players")
local C = require("DMC5_PvPFix.config")
local R = require("DMC5_PvPFix.reaction")
local T = require("DMC5_PvPFix.tuning")
local D = require("DMC5_PvPFix.discovery")
local M = require("DMC5_PvPFix.pipeline")

local U = {}

local GREEN, RED, YELLOW, GREY = 0xFF66FF66, 0xFF6666FF, 0xFF33DDFF, 0xFFAAAAAA
U.message = nil
U.message_until = 0

local function flash(msg)
    U.message = msg
    U.message_until = util.now() + 6.0
end

local function tip(text)
    if imgui.is_item_hovered and imgui.is_item_hovered() and imgui.set_tooltip then
        imgui.set_tooltip(text)
    end
end

local function checkbox(label, key, help)
    local changed, v = imgui.checkbox(label, C.values[key])
    if changed then C.values[key] = v; C.dirty = true end
    if help then tip(help) end
    return changed
end

local function slider(label, key, lo, hi, help, fmt)
    local changed, v = imgui.slider_float(label, C.values[key], lo, hi, fmt or "%.2f")
    if changed then C.values[key] = v; C.dirty = true end
    if help then tip(help) end
    return changed
end

local function combo(label, key, items, help)
    local changed, v = imgui.combo(label, C.values[key], items)
    if changed then C.values[key] = v; C.dirty = true end
    if help then tip(help) end
    return changed
end

local function type_combo(label, key, help)
    local idx = 1
    for i, name in ipairs(G.DamageTypeList) do
        if name == C.values[key] then idx = i end
    end
    local changed, v = imgui.combo(label, idx, G.DamageTypeList)
    if changed then C.values[key] = G.DamageTypeList[v]; C.dirty = true end
    if help then tip(help) end
end

local function colored(text, color)
    if imgui.text_colored then imgui.text_colored(text, color) else imgui.text(text) end
end

---------------------------------------------------------------------------
-- Sections
---------------------------------------------------------------------------
local function draw_status()
    local cfg = C.values
    local n_hooks = M.installed_count()
    if not cfg.enabled then
        colored("Disabled", GREY)
    elseif M.active then
        colored(cfg.observe_only and "PvP ACTIVE (observe only: nothing is changed)" or "PvP ACTIVE", GREEN)
    else
        colored("Waiting: no remote player detected (Activation = Auto)", YELLOW)
    end
    local lp = P.local_player
    imgui.text(string.format("You: %s | remote players: %d | enemies: %d",
        lp and M.short_name(lp) or "-", P.remote_count, P.enemy_count))
    local hook_color = (n_hooks > 0) and GREEN or RED
    colored(string.format("Damage pipeline hooks: %d installed (%d candidates)", n_hooks, M.candidate_count), hook_color)
    if n_hooks == 0 then
        colored("No hooks: reactions cannot be fixed. Use Diagnostics > Dump methods and report.", RED)
    end
    local th = R.thresholds
    if th then
        imgui.text(string.format("Reaction thresholds: lean %.1f / blown %.1f (%s)", th.lean, th.blown, th.source))
    end
    imgui.text(string.format("PvP hits on you: %d (changed %d) | other hits on you: %d | your hits on remote: %d | errors: %d",
        M.stats.pvp_hits, M.stats.modified, M.stats.other_hits, M.stats.outgoing or 0, M.stats.errors))
    if M.stats.last_error then colored("Last error: " .. tostring(M.stats.last_error), RED) end
    if (M.stats.unmanaged or 0) > 0 then
        colored(string.format("%d hits passed DamageInfo as a struct: cannot edit them. Please send a hit log.",
            M.stats.unmanaged), RED)
    end
    if U.message and util.now() < U.message_until then colored(U.message, YELLOW) end
end

local function draw_presets()
    imgui.text("Presets:")
    imgui.same_line()
    if imgui.button("Recommended") then C.apply_preset("recommended"); R.reset_all(); flash("Preset: Recommended") end
    imgui.same_line()
    if imgui.button("Boss-like") then C.apply_preset("boss"); R.reset_all(); flash("Preset: Boss-like") end
    imgui.same_line()
    if imgui.button("Full combo") then C.apply_preset("full_combo"); R.reset_all(); flash("Preset: Full combo") end
    imgui.same_line()
    if imgui.button("Observe only") then C.apply_preset("observe"); flash("Preset: Observe only (diagnostics)") end
end

local function draw_reactions()
    if not imgui.tree_node("Reactions") then return end
    combo("Profile", "profile", C.PROFILES,
        "Vanilla: reaction types untouched.\nBoss-like: reaction gauge with Lean/Blown thresholds like boss Vergil.\nFull combo: every hit plays its own property.")
    checkbox("Micro-stagger light hits", "micro_stagger",
        "Hits below the Lean threshold become a micro-stagger (DamageType Minimum) instead of nothing.")
    checkbox("Attacks with no reaction also micro-stagger", "none_to_micro",
        "DamageType None (rapid multi-hits) will flinch too. Makes some moves lock the opponent.")
    checkbox("Launchers / knockdowns ignore thresholds", "launchers_ignore_threshold",
        "Boss-like profile: launch, slam, blow-away always apply (they reset the gauge).")
    checkbox("Use the attack's own Lean/Blown variants", "use_attack_lean_types",
        "Use AttackUserData.DamageTypeLean / DamageTypeBlown like the game does for bosses.")
    local changed, text = imgui.input_text("Threshold class (from game table)", C.values.threshold_source)
    if changed then C.values.threshold_source = text; C.dirty = true; R.thresholds = nil end
    tip("Class name fragment searched in CharCommonParam.DamageReactionThreshold (default: Vergil).")
    if slider("Lean threshold (fallback)", "lean_threshold", 0.0, 500.0, "Used when the game table is not found.", "%.1f") then R.thresholds = nil end
    if slider("Blown threshold (fallback)", "blown_threshold", 0.0, 1000.0, "Used when the game table is not found.", "%.1f") then R.thresholds = nil end
    slider("Gauge recovery / sec", "gauge_decay_per_sec", 0.0, 500.0, "How fast the reaction gauge empties.", "%.1f")
    slider("Gauge gain in Devil Trigger", "dt_reaction_scale", 0.0, 2.0, "Victim in DT fills the gauge slower (boss SDT style).")
    slider("Gauge per damage (if no reaction value)", "reaction_from_damage", 0.0, 5.0)
    imgui.tree_pop()
end

local function draw_flags()
    if not imgui.tree_node("Hit flags") then return end
    checkbox("Remove NoReaction / NoAddReaction", "clear_no_reaction",
        "PvP hits that arrive flagged as 'no reaction' get their reaction back.")
    checkbox("Remove network Dummy flag", "clear_dummy_flag",
        "Hits coming from a network puppet carry the Dummy flag; drop it so they act like real hits.")
    checkbox("Respect victim super armor", "respect_super_armor",
        "Keep armor of DT activation, armored moves etc. Untick = everything flinches.")
    checkbox("Set ForceReaction (aggressive)", "force_reaction_flag",
        "Forces a reaction even through some internal checks. Try if hits still do not flinch.")
    checkbox("Respect guard / Royal Guard", "respect_guard",
        "Guarded hits (GuardType != NoGuard) keep the game's guard result.")
    imgui.tree_pop()
end

local function draw_grabs()
    if not imgui.tree_node("Grabs (Buster / Snatch)") then return end
    combo("Grab mode", "catch_mode", C.CATCH_MODES,
        "Players have no 'being bustered' animations. Emulate turns Buster into a heavy hit and Snatch into a pull.")
    type_combo("Buster reaction", "buster_reaction")
    type_combo("Snatch reaction", "snatch_reaction")
    slider("Snatch pull distance", "snatch_pull", 0.0, 15.0, "Hit-back toward the attacker (experimental).", "%.1f")
    imgui.tree_pop()
end

local function draw_damage()
    if not imgui.tree_node("Damage / stun / knockdown") then return end
    slider("Extra PvP damage x", "damage_scale", 0.0, 10.0,
        "Multiplier on top of whatever SSSiyan PvP deals. 1.0 = unchanged.")
    checkbox("No stun build-up in PvP", "disable_stun", "Removes DamageStun and adds NoAddStun.")
    slider("Knockdown protection (s)", "down_protect_time", 0.0, 3.0,
        "After you are floored, hits in this window deal damage without reaction. 0 = off (OTG allowed).")
    imgui.tree_pop()
end

local function draw_params()
    if not imgui.tree_node("Player parameters (restored when PvP ends)") then return end
    checkbox("Remove light-hit reaction limiter", "unlimit_minimum_damage",
        "app.player.Damage.MinimumDamageCount: players stop flinching to light hits after a few of them.")
    local changed, v = imgui.slider_int("Light reactions allowed", C.values.minimum_damage_count, 1, 999)
    if changed then C.values.minimum_damage_count = v; C.dirty = true end
    checkbox("Keep hit stop on players", "force_hitstop", "HitController.NoHitStop = false for both players.")
    checkbox("Boss threshold table (experimental)", "boss_threshold_table",
        "BaseParam.UseThresholdCharTbl = EnemyVergil for players. Game-native boss thresholds.")
    checkbox("Safe act remap", "remap_unknown_acts",
        "When a reaction must be rewritten after the game converted it, map exotic enemy-only reactions to ones players have.")
    for tag, status in pairs(T.status) do imgui.text(tag .. ": " .. status) end
    imgui.tree_pop()
end

local function draw_hit_log()
    if not imgui.tree_node("Hit log (newest first)") then return end
    local list = util.ring_list(M.log)
    if #list == 0 then imgui.text("No hits yet.") end
    for i, e in ipairs(list) do
        if i > 25 then break end
        local line = string.format("%s %s -> %s | %s -> %s | act %s | dmg %.0f->%.0f | react %s | %s%s%s",
            e.pvp and "[PvP]" or (e.dir == "out" and "[out]" or "[---]"), e.attacker, e.victim, e.type_in, e.type_out, e.act,
            e.damage_in or 0, e.damage_out or e.damage_in or 0,
            e.reaction and string.format("%.1f", e.reaction) or "-",
            e.reason, (e.notes ~= "" and (" | " .. e.notes) or ""),
            (e.flags ~= "" and (" | " .. e.flags) or ""))
        colored(line, e.pvp and (e.modified and GREEN or 0xFFFFFFFF) or GREY)
        if e.attack then imgui.text("      attack: " .. e.attack) end
    end
    imgui.tree_pop()
end

local function draw_trace()
    if not imgui.tree_node("Last hit: stage trace") then return end
    local lt = M.last_trace
    if lt == nil then
        imgui.text("Nothing yet. Enable 'Trace stages' and get hit.")
    else
        imgui.text(string.format("%s -> %s (%s)", lt.entry.attacker, lt.entry.victim, lt.entry.reason))
        for _, s in ipairs(lt.trace) do
            local line = string.format("%-4s %-40s type %s act %s flag %08X dmg %.1f react %s",
                s.phase, s.stage, G.type_name(s.type), G.act_name(s.act), s.flag or 0, s.damage or 0,
                s.reaction and string.format("%.1f", s.reaction) or "-")
            local changes = {}
            if s.new_type then changes[#changes + 1] = "type->" .. G.type_name(s.new_type) end
            if s.new_act then changes[#changes + 1] = "act->" .. G.act_name(s.new_act) end
            if s.new_flag then changes[#changes + 1] = string.format("flag->%08X", s.new_flag) end
            if s.new_damage then changes[#changes + 1] = string.format("dmg->%.1f", s.new_damage) end
            if #changes > 0 then
                colored(line .. "  => " .. table.concat(changes, " "), GREEN)
            else
                imgui.text(line)
            end
        end
    end
    imgui.tree_pop()
end

local function draw_diagnostics()
    if not imgui.tree_node("Diagnostics") then return end
    checkbox("Observe only (change nothing)", "observe_only", "Logs PvP hits but writes nothing to the game.")
    checkbox("Log hits", "log_hits")
    checkbox("Trace stages", "trace_stages")
    checkbox("Treat hits as PvP when no enemies are alive", "duel_fallback",
        "If the attacker cannot be resolved and no enemy is alive, a hit on you comes from the opponent.")
    checkbox("Recognise player attack ids", "use_attack_ids",
        "Nero_/Dante_/Vergil_/V_ attack ids mark a hit as a player attack.")
    checkbox("Show overlay", "show_overlay", "Small always-on status window.")
    local changed, v = imgui.slider_int("Max hooks (needs script reset)", C.values.max_hooks, 8, 400)
    if changed then C.values.max_hooks = v; C.dirty = true end

    if imgui.button("Dump methods") then
        local ok = D.dump("DMC5_PvPFix/methods_dump.json")
        flash(ok and "Wrote reframework/data/DMC5_PvPFix/methods_dump.json" or "Dump failed")
    end
    imgui.same_line()
    if imgui.button("Save hit log") then
        local ok = M.dump_log("DMC5_PvPFix/hit_log.json")
        flash(ok and "Wrote reframework/data/DMC5_PvPFix/hit_log.json" or "Save failed")
    end
    imgui.same_line()
    if imgui.button("Clear log") then M.clear_log() end
    imgui.same_line()
    if imgui.button("Reload game tables") then
        G.common.last_search = nil
        G.common.param = nil
        R.thresholds = nil
        flash("Will search CharCommonParam again")
    end

    if imgui.tree_node("Hooks") then
        for _, h in ipairs(M.hooks) do
            local text = string.format("[%s] %s  calls %d  pvp %d", h.role, h.signature, h.calls or 0, h.pvp_calls or 0)
            colored(text, h.installed and ((h.pvp_calls or 0) > 0 and GREEN or 0xFFFFFFFF) or RED)
        end
        imgui.tree_pop()
    end
    if imgui.tree_node("Players") then
        for _, info in ipairs(P.list()) do
            imgui.text(string.format("%s | %s | net %s attr %s | %s%s%s%s",
                M.short_name(info.obj), util.type_name(info.obj),
                info.net_type and string.format("0x%X", info.net_type) or "?",
                info.net_attr and string.format("0x%X", info.net_attr) or "?",
                info.is_local and "local " or "", info.is_remote and "remote " or "",
                info.is_doppel and "doppel " or "", info.is_servant and "servant" or ""))
        end
        imgui.tree_pop()
    end
    imgui.tree_pop()
end

---------------------------------------------------------------------------
function U.draw()
    if not imgui.tree_node("DMC5 PvP Fix v" .. C.VERSION) then return end
    local cfg = C.values
    local changed_enabled, enabled = imgui.checkbox("Enabled", cfg.enabled)
    if changed_enabled then cfg.enabled = enabled; C.dirty = true end
    imgui.same_line()
    combo("Activation", "activation", C.ACTIVATION,
        "Auto: active while a remote player is in your session. SSSiyan's PvP must be on for both players.")
    draw_status()
    draw_presets()
    imgui.separator()
    draw_reactions()
    draw_flags()
    draw_grabs()
    draw_damage()
    draw_params()
    imgui.separator()
    draw_hit_log()
    draw_trace()
    draw_diagnostics()
    if C.dirty then
        C.sanitize()
        if imgui.button("Save settings") then C.save(); flash("Saved") end
        imgui.same_line()
        imgui.text("(also saved automatically)")
    end
    imgui.tree_pop()
end

function U.overlay()
    if not imgui.begin_window then return end
    local open = imgui.begin_window("DMC5 PvP Fix", true, 64 + 1) -- AlwaysAutoResize | NoTitleBar
    if open ~= false then
        if M.active then colored("PvP Fix: ACTIVE", GREEN) else colored("PvP Fix: waiting", YELLOW) end
        local last = util.ring_list(M.log)[1]
        if last then
            imgui.text(string.format("last: %s | %s -> %s", last.attacker, last.type_in, last.type_out))
        end
    end
    imgui.end_window()
end

return U
