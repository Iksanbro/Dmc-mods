--[[
    DMC5 PvP Fix  (REFramework Lua)
    ------------------------------------------------------------------
    Companion for:
      * COOP Trainer for Devil May Cry 5        (Nexus mod 353)
      * SSSiyan's Collaborative Cheat Trainer   (Nexus mod 369) -> PvP

    SSSiyan's PvP option makes player attacks connect with other players.
    This script fixes what happens after the hit lands on you: light hits
    micro-stagger, launchers launch, knockdowns knock down, guard/armor is
    respected and grabs do something sensible, using the same reaction data
    the game uses for the boss Vergil fight.

    Every player in the match should run it. Settings: REFramework menu
    (Insert) -> Script Generated UI -> "DMC5 PvP Fix".
    Files: reframework/autorun/DMC5_PvPFix.lua + DMC5_PvPFix/*.lua
    Data : reframework/data/DMC5_PvPFix/ (config, dumps, hit logs)
]]

local ok_load, load_err = pcall(function()
    local util = require("DMC5_PvPFix.util")
    local G = require("DMC5_PvPFix.gamedata")
    local C = require("DMC5_PvPFix.config")
    local P = require("DMC5_PvPFix.players")
    local R = require("DMC5_PvPFix.reaction")
    local T = require("DMC5_PvPFix.tuning")
    local M = require("DMC5_PvPFix.pipeline")
    local U = require("DMC5_PvPFix.ui")

    C.load()
    M.install()

    local last_tune, last_tables, last_save_check = -1, -1, -1
    local was_active = false

    re.on_frame(function()
        local ok, err = pcall(function()
            local now = util.now()
            local cfg = C.values

            if not cfg.enabled then
                M.set_live(false, false)
                if was_active then T.restore_all(); R.reset_all(); was_active = false end
                return
            end

            P.refresh(now)
            local active = (cfg.activation == 1) or (P.remote_count > 0)
            M.set_live(active or cfg.observe_only, active)
            M.on_frame(now)

            if active ~= was_active then
                if not active then R.reset_all() end
                last_tune = -1
                was_active = active
                util.log("PvP %s", active and "active" or "inactive")
            end

            if now - last_tune > 0.5 then
                last_tune = now
                T.update(active, P.list(), cfg)
            end

            if active and now - last_tables > 5.0 then
                last_tables = now
                G.load_common_param()
                R.refresh_thresholds(cfg)
            end

            if C.dirty and now - last_save_check > 2.0 then
                last_save_check = now
                C.sanitize()
                C.save()
            end

            if cfg.show_overlay then U.overlay() end
        end)
        if not ok then
            M.stats.errors = M.stats.errors + 1
            M.stats.last_error = tostring(err)
        end
    end)

    re.on_draw_ui(function()
        local ok, err = pcall(U.draw)
        if not ok then
            M.stats.last_error = "UI: " .. tostring(err)
        end
    end)

    re.on_config_save(function()
        pcall(C.save)
    end)

    if re.on_script_reset then
        re.on_script_reset(function()
            pcall(T.restore_all)
        end)
    end

    -- Tiny read-only API for other scripts (e.g. a co-op HUD).
    _G.DMC5PvPFix = {
        version = C.VERSION,
        is_active = function() return M.active end,
        hit_log = function() return util.ring_list(M.log) end,
    }

    util.log("v%s loaded", C.VERSION)
end)

if not ok_load then
    local msg = "[DMC5 PvP Fix] failed to load: " .. tostring(load_err)
    if log and log.error then log.error(msg) else print(msg) end
    if re and re.on_draw_ui then
        re.on_draw_ui(function()
            if imgui.tree_node("DMC5 PvP Fix (load error)") then
                imgui.text(msg)
                imgui.tree_pop()
            end
        end)
    end
end
