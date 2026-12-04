-- DMC5 PvP Fix: settings, presets, persistence.
-- Saved to <game>/reframework/data/DMC5_PvPFix/config.json

local util = require("DMC5_PvPFix.util")

local C = {}

C.VERSION = "1.0.0"
C.PATH = "DMC5_PvPFix/config.json"

C.ACTIVATION = { "Always", "Auto (remote player present)" }
C.PROFILES = { "Vanilla (no reaction changes)", "Boss-like (Vergil fight)", "Full combo (every hit reacts)" }
C.CATCH_MODES = { "Leave to game", "Emulate (Buster = slam, Snatch = pull)", "Ignore grab part (hit only)" }

C.defaults = {
    enabled = true,
    activation = 2,               -- index into C.ACTIVATION
    observe_only = false,         -- log everything, change nothing

    -- Detection -----------------------------------------------------------
    duel_fallback = true,         -- no enemies alive: unknown hits on us are PvP
    use_attack_ids = true,        -- Nero_/Dante_/Vergil_/V_ attack ids = player attack

    -- Reaction model --------------------------------------------------------
    profile = 2,                  -- index into C.PROFILES
    micro_stagger = true,         -- light hits always micro-stagger (DamageType Minimum)
    none_to_micro = false,        -- attacks without reaction (None) also micro-stagger
    launchers_ignore_threshold = true,  -- launches / knockdowns always apply (boss profile)
    use_attack_lean_types = true, -- use the attack's own DamageTypeLean / DamageTypeBlown
    threshold_source = "Vergil",  -- CharCommonParam class to copy Lean/Blown thresholds from
    lean_threshold = 30.0,        -- used when the game table could not be read
    blown_threshold = 120.0,
    gauge_decay_per_sec = 45.0,   -- reaction gauge recovery
    dt_reaction_scale = 0.6,      -- victim in Devil Trigger builds the gauge slower
    reaction_from_damage = 1.0,   -- gauge gain per point of Damage when DamageReaction is 0

    -- DamageInfo flags --------------------------------------------------------
    clear_no_reaction = true,     -- drop NoReaction / NoAddReaction on PvP hits
    clear_dummy_flag = true,      -- drop the network Dummy flag on PvP hits
    respect_super_armor = true,   -- keep the victim's own super armor (DT burst, armor moves)
    force_reaction_flag = false,  -- also set ForceReaction (aggressive)
    respect_guard = true,         -- guarded / Royal Guard hits are left to the game

    -- Grabs -----------------------------------------------------------------
    catch_mode = 2,               -- index into C.CATCH_MODES
    buster_reaction = "Slam",     -- DamageType used for Buster on a player
    snatch_reaction = "NormalL",  -- DamageType used for Snatch / Wire Snatch
    snatch_pull = 4.0,            -- pull strength toward the attacker

    -- Damage ----------------------------------------------------------------
    damage_scale = 1.0,           -- extra PvP damage multiplier on top of the trainer (1.0 = unchanged)
    disable_stun = false,         -- remove stun build-up from PvP hits

    -- Knockdown protection ----------------------------------------------------
    down_protect_time = 0.0,      -- seconds of no-reaction after a knockdown (0 = off)

    -- Player parameters (restored when PvP turns off) -------------------------
    unlimit_minimum_damage = true,  -- player anti-stunlock limiter for light hits
    minimum_damage_count = 999,
    force_hitstop = true,           -- make sure HitController.NoHitStop is off for players
    boss_threshold_table = false,   -- experimental: players use EnemyVergil threshold table
    remap_unknown_acts = true,      -- safe act remap when the player table is unreadable

    -- Diagnostics -------------------------------------------------------------
    log_hits = true,
    trace_stages = true,
    max_hooks = 96,
    show_overlay = false,
}

C.presets = {
    recommended = {},
    boss = {
        profile = 2, micro_stagger = true, launchers_ignore_threshold = false,
        use_attack_lean_types = true, catch_mode = 2, down_protect_time = 0.8,
    },
    full_combo = {
        profile = 3, micro_stagger = true, none_to_micro = false,
        launchers_ignore_threshold = true, catch_mode = 2, down_protect_time = 0.0,
    },
    observe = { observe_only = true, log_hits = true, trace_stages = true },
}

C.values = util.copy(C.defaults)
C.dirty = false

function C.load()
    local data = nil
    if json ~= nil and json.load_file ~= nil then
        local ok, d = pcall(json.load_file, C.PATH)
        if ok and type(d) == "table" then data = d end
    end
    local v = util.copy(C.defaults)
    if data ~= nil then
        for k, val in pairs(data) do
            if C.defaults[k] ~= nil and type(C.defaults[k]) == type(val) then v[k] = val end
        end
    end
    C.values = v
    C.sanitize()
    return v
end

function C.save()
    if json == nil or json.dump_file == nil then return false end
    local ok = pcall(json.dump_file, C.PATH, C.values)
    C.dirty = false
    return ok
end

function C.sanitize()
    local v = C.values
    v.activation = util.clamp(math.tointeger(v.activation) or 2, 1, #C.ACTIVATION)
    v.profile = util.clamp(math.tointeger(v.profile) or 2, 1, #C.PROFILES)
    v.catch_mode = util.clamp(math.tointeger(v.catch_mode) or 2, 1, #C.CATCH_MODES)
    v.max_hooks = util.clamp(math.tointeger(v.max_hooks) or 96, 8, 400)
    v.minimum_damage_count = util.clamp(math.tointeger(v.minimum_damage_count) or 999, 0, 100000)
    v.damage_scale = util.clamp(v.damage_scale, 0.0, 50.0)
    v.lean_threshold = math.max(0.0, v.lean_threshold)
    v.blown_threshold = math.max(v.lean_threshold, v.blown_threshold)
end

function C.apply_preset(name)
    local base = util.copy(C.defaults)
    -- keep things that are not gameplay
    for _, k in ipairs({ "enabled", "activation", "max_hooks", "show_overlay", "log_hits", "trace_stages" }) do
        base[k] = C.values[k]
    end
    for k, val in pairs(C.presets[name] or {}) do base[k] = val end
    C.values = base
    C.sanitize()
    C.dirty = true
end

function C.get() return C.values end

return C
