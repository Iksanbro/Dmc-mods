-- Offline integration test for reframework/autorun/BuryTheLight_M19.lua
-- Builds a mock REFramework + DMC5 world, loads the script and plays scripted fights.
--   runlua test_controller.lua <path to BuryTheLight_M19.lua>

local SCRIPT = arg[1] or "../mod/reframework/autorun/BuryTheLight_M19.lua"
local failures = 0
local function check(cond, msg)
    if not cond then
        failures = failures + 1
        print("  FAIL: " .. msg)
    end
end

local here = (arg[0] or ""):match("^(.*[/\\])") or "./"
local MW = dofile(here .. "mock_world.lua")
local build_world = MW.build_world

-- Mock plugin: models just enough of the sequencer to observe the controller
local Audio = {}
local function reset_audio()
    Audio = { calls = {}, sections = {}, playing = false, section = 0, target = 0, finale = false, status = 2, length = 583.0, volume = 0 }
end
reset_audio()
BTLAudio = {
    version = function() return 100 end,
    exists = function(p) return p == "reframework/data/BuryTheLight/bury_the_light.mp3" end,
    open = function(p) Audio.calls[#Audio.calls + 1] = "open " .. p; return true end,
    unload = function() Audio.calls[#Audio.calls + 1] = "unload" end,
    status = function() return Audio.status end,
    length = function() return Audio.length end,
    decoded = function() return Audio.length end,
    sample_rate = function() return 44100 end,
    clear_sections = function() Audio.sections = {} end,
    add_section = function(a, b, c, d) Audio.sections[#Audio.sections + 1] = { a, b, c, d }; return #Audio.sections end,
    set_grid = function(...) Audio.grid = { ... } end,
    set_transitions = function(...) Audio.trans = { ... } end,
    play = function(i, fade, at)
        Audio.calls[#Audio.calls + 1] = "play " .. i
        Audio.playing, Audio.section, Audio.target, Audio.finale = true, i, i, false
    end,
    set_target = function(i)
        Audio.calls[#Audio.calls + 1] = "target " .. i
        Audio.target = i
        if Audio.playing and not Audio.finale then Audio.section = math.max(Audio.section, i) end
    end,
    finish = function(i) Audio.calls[#Audio.calls + 1] = "finish " .. i; Audio.finale = true; Audio.section = i end,
    stop = function(f) Audio.calls[#Audio.calls + 1] = "stop"; Audio.playing = false end,
    preview = function() end,
    set_volume = function(v) Audio.volume = v end,
    set_paused = function(p) Audio.calls[#Audio.calls + 1] = "paused " .. tostring(p) end,
    set_mute_unfocused = function() end,
    position = function() return 0 end,
    section = function() return Audio.section end,
    target = function() return Audio.target end,
    is_playing = function() return Audio.playing end,
    is_finale = function() return Audio.finale end,
    last_transition = function() return 0, 0, 0, 0, 0 end,
}

---------------------------------------------------------------------------------------------
-- Harness
---------------------------------------------------------------------------------------------
local T = 0.0
local M -- module returned by the script

local callbacks
local function load_script()
    MW.reset_callbacks()
    callbacks = MW.callbacks()
    T = 0.0
    local chunk = assert(loadfile(SCRIPT))
    M = chunk()
    M.set_clock(function() return T end)
end

local function frames(seconds, fn)
    local n = math.floor(seconds / 0.05 + 0.5)
    for _ = 1, n do
        T = T + 0.05
        if fn then fn() end
        for _, f in ipairs(callbacks.frame) do f() end
    end
end

local function draw_ui()
    for _, f in ipairs(callbacks.ui) do f() end
end

local function calls_matching(pat)
    local out = {}
    for _, c in ipairs(Audio.calls) do
        if c:match(pat) then out[#out + 1] = c end
    end
    return out
end

local function set_boss_hp(frac) W.boss.hc.f[(W.hpn or "HP")] = 30000 * frac end

---------------------------------------------------------------------------------------------
-- Scenario 1: Dante, full fight
---------------------------------------------------------------------------------------------
print("scenario: Dante, mission 19")
build_world({ player = "app.PlayerDante" })
reset_audio()
load_script()
check(M ~= nil and M.State ~= nil, "script did not return its module")
frames(1.0)
check(M.State.phase == "fight", "fight did not start (phase " .. M.State.phase .. ", reason " .. M.State.reason .. ")")
check(#Audio.sections == 16, "Dante profile should configure 16 sections, got " .. #Audio.sections)
check(Audio.sections[16] and Audio.sections[16][2] == 583.0, "outro should end at the file length")
check(calls_matching("^play")[1] == "play 1", "music should start at section 1")
check(W.bgm_volume == 0.0, "game BGM should be silenced (volume " .. tostring(W.bgm_volume) .. ")")
check(M.Mission.chosen and M.Mission.chosen.id == "app.MissionManager::_NowMissionNo",
    "mission member: " .. tostring(M.Mission.chosen and M.Mission.chosen.id))
draw_ui()

-- HP goes down in steps; record targets
local hp = 1.0
local seen_targets = {}
while hp > 0.02 do
    hp = hp - 0.01
    set_boss_hp(hp)
    frames(0.3)
    seen_targets[#seen_targets + 1] = Audio.target
end
local monotonic = true
for i = 2, #seen_targets do
    if seen_targets[i] < seen_targets[i - 1] then monotonic = false end
end
check(monotonic, "targets must never go backwards")
check(Audio.target == 15, "at ~2% HP the target should be the final chorus (15), got " .. Audio.target)
-- a heal (HP regen) of 10% must not move the music backwards
set_boss_hp(0.12)
frames(0.5)
check(Audio.target == 15 and M.State.phase == "fight", "small HP rise must not reset the music")
-- kill
set_boss_hp(0.0)
frames(0.5)
check(M.State.phase == "defeated", "boss death should trigger the finale (phase " .. M.State.phase .. ")")
check(calls_matching("^finish")[1] == "finish 16", "finale should be the outro (16): " .. tostring(calls_matching("^finish")[1]))
-- finale ends
Audio.playing = false
frames(0.5)
check(M.State.phase == "done", "after the finale the phase should be done")
check(W.bgm_volume == 1.0, "game BGM volume should be restored, got " .. tostring(W.bgm_volume))
draw_ui()

---------------------------------------------------------------------------------------------
-- Scenario 2: Vergil, mission 19 -> up to the end of chorus 1
---------------------------------------------------------------------------------------------
print("scenario: Vergil, mission 19")
build_world({ player = "app.PlayerVergilPL" })
reset_audio()
load_script()
frames(1.0)
check(M.State.phase == "fight", "Vergil fight did not start")
check(#Audio.sections == 7, "Vergil profile should configure 7 sections (intro..chorus1), got " .. #Audio.sections)
check(Audio.sections[7] and math.abs(Audio.sections[7][2] - 242.25) < 1e-6, "last Vergil section must end at the end of chorus 1 (4:02.25)")
for f = 0.95, 0.30, -0.05 do
    set_boss_hp(f)
    frames(0.3)
end
check(Audio.target == 6, "at 30% the Vergil target should be section 6 (pre-chorus, <=45%), got " .. Audio.target)
set_boss_hp(0.2)
frames(0.3)
check(Audio.target == 7, "at 20% the Vergil target should be chorus 1 (7), got " .. Audio.target)
set_boss_hp(0)
frames(0.3)
check(calls_matching("^finish")[1] == "finish 7", "Vergil finale should be chorus 1 (7)")

---------------------------------------------------------------------------------------------
-- Scenario 3: wrong mission / wrong character -> silence
---------------------------------------------------------------------------------------------
print("scenario: Dante, mission 18 / Nero, mission 19")
build_world({ player = "app.PlayerDante", mission = 18 })
reset_audio()
load_script()
frames(2.0)
check(#calls_matching("^play") == 0, "must not play outside mission 19")
build_world({ player = "app.PlayerNero", mission = 19 })
reset_audio()
load_script()
frames(2.0)
check(#calls_matching("^play") == 0, "must not play for Nero")

---------------------------------------------------------------------------------------------
-- Scenario 4: player dies, retry from full HP
---------------------------------------------------------------------------------------------
print("scenario: player death and retry")
build_world({ player = "app.PlayerDante" })
reset_audio()
load_script()
frames(1.0)
set_boss_hp(0.4)
frames(0.5)
local t_before = Audio.target
W.player.hc.f.HP = 0
frames(0.5)
check(M.State.phase == "player_dead", "player death should stop the music (phase " .. M.State.phase .. ")")
check(not Audio.playing, "music should be stopped while the player is dead")
W.player.hc.f.HP = 10000
set_boss_hp(1.0)
frames(1.5)
check(M.State.phase == "fight", "retry should start a new fight (phase " .. M.State.phase .. ")")
local plays = calls_matching("^play")
check(#plays == 2 and plays[2] == "play 1", "retry should restart from section 1")
check(t_before > 5, "target before death should have advanced")

---------------------------------------------------------------------------------------------
-- Scenario 5: other HP naming + pause + leaving the mission
---------------------------------------------------------------------------------------------
print("scenario: alternative HP names, pause, leaving the mission")
W.hpn = "_Vital"
build_world({ player = "app.PlayerDante", hp_names = { cur = "_Vital", max = "_MaxVital" } })
reset_audio()
load_script()
frames(1.0)
check(M.State.phase == "fight", "fight with _Vital/_MaxVital naming did not start (" .. M.State.reason .. ")")
set_boss_hp(0.5)
frames(0.5)
check(Audio.target == 9, "at 50% the Dante target should be verse 2 (9), got " .. Audio.target)
W.paused = true
frames(0.3)
check(calls_matching("^paused true")[1] ~= nil, "pause flag should pause the music")
W.paused = false
frames(0.3)
check(calls_matching("^paused false")[1] ~= nil, "unpause should resume the music")
W.mission_no = 20
frames(1.0)
check(M.State.phase == "idle" and not Audio.playing, "leaving the mission should stop the music")
W.hpn = nil

---------------------------------------------------------------------------------------------
-- Scenario 6: test mode from the UI state
---------------------------------------------------------------------------------------------
print("scenario: test mode")
build_world({ player = "app.PlayerNero", mission = 3 })
reset_audio()
load_script()
M.Test.enabled, M.Test.running, M.Test.profile, M.Test.hp = true, true, "vergil", 100
frames(0.5)
check(M.State.phase == "fight" and #Audio.sections == 7, "test mode should start a Vergil fight")
M.Test.hp = 40
frames(0.5)
check(Audio.target == 6, "test HP 40% -> Vergil target 6, got " .. Audio.target)
M.Test.dead = true
frames(0.5)
check(calls_matching("^finish")[1] == "finish 7", "test kill should play the Vergil finale")
draw_ui()

---------------------------------------------------------------------------------------------
-- Static checks of the default song map
---------------------------------------------------------------------------------------------
print("static: song map")
local song = M.cfg.song
for i = 2, #song do
    check(math.abs(song[i].start - song[i - 1]["end"]) < 1e-6, "sections must be contiguous: " .. song[i - 1].id .. " -> " .. song[i].id)
end
local g = M.cfg.grid
local unit = 60 / g.bpm * g.beats_per_bar * g.quant_bars
for i, s in ipairs(song) do
    if s.loop then
        local k = ((s.loop_start or s.start) - g.origin) / unit
        check(math.abs(k - math.floor(k + 0.5)) < 1e-4, "loop start of " .. s.id .. " is not on the 2-bar grid")
        if s["end"] > 0 then
            local k2 = (s["end"] - g.origin) / unit
            check(math.abs(k2 - math.floor(k2 + 0.5)) < 1e-4, "end of " .. s.id .. " is not on the 2-bar grid")
        end
    end
end

print(failures == 0 and "ALL CONTROLLER TESTS PASSED" or (failures .. " FAILURE(S)"))
os.exit(failures == 0 and 0 or 1)
