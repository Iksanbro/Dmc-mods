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
    version = function() return 110 end,
    exists = function(p) return p == "reframework/data/BuryTheLight/bury_the_light.mp3" end,
    open = function(p) Audio.calls[#Audio.calls + 1] = "open " .. p; return true end,
    unload = function() Audio.calls[#Audio.calls + 1] = "unload" end,
    status = function() return Audio.status end,
    length = function() return Audio.length end,
    decoded = function() return Audio.length end,
    sample_rate = function() return 44100 end,
    clear_sections = function() Audio.sections = {} end,
    add_section = function(a, b, c, d, e) Audio.sections[#Audio.sections + 1] = { a, b, c, d, e }; return #Audio.sections end,
    set_grid = function(...) Audio.grid = { ... } end,
    set_transitions = function(...) Audio.trans = { ... } end,
    play = function(i, fade, at)
        Audio.calls[#Audio.calls + 1] = "play " .. i
        Audio.playing, Audio.section, Audio.target, Audio.finale = true, i, i, false
    end,
    set_target = function(i, urgent)
        Audio.calls[#Audio.calls + 1] = "target " .. i .. (urgent and "!" or "")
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
-- Scenario 1: Dante, full fight in two phases; the mid-fight cutscene hides the boss
---------------------------------------------------------------------------------------------
print("scenario: Dante, mission 19 (two phases, boss hidden by the cutscene)")
build_world({ player = "app.PlayerDante" })
reset_audio()
load_script()
check(M ~= nil and M.State ~= nil, "script did not return its module")
frames(1.0)
check(M.State.phase == "fight", "fight did not start (phase " .. M.State.phase .. ", reason " .. M.State.reason .. ")")
check(#Audio.sections == 17, "Dante profile should configure 8 + 8 + outro = 17 sections, got " .. #Audio.sections)
check(Audio.sections[17] and Audio.sections[17][2] == 583.0, "outro should end at the file length")
check(Audio.sections[9] and math.abs(Audio.sections[9][1] - 479.05) < 1e-6 and Audio.sections[9][5] == true
    and Audio.sections[9][4] == false, "section 9 must be the final chorus, played once in full (hold, no loop)")
check(Audio.sections[8] and Audio.sections[8][4] == true, "the last phase-1 section must loop until the cutscene")
check(Audio.sections[16] and Audio.sections[16][4] == true and Audio.sections[16][5] ~= true,
    "the last phase-2 section (final chorus) must loop until the kill")
check(calls_matching("^play")[1] == "play 1", "music should start at section 1")
check(W.bgm_volume == 0.0, "game BGM should be silenced (volume " .. tostring(W.bgm_volume) .. ")")
check(M.Mission.chosen and M.Mission.chosen.id == "app.MissionManager::_NowMissionNo",
    "mission member: " .. tostring(M.Mission.chosen and M.Mission.chosen.id))
check(math.abs(Audio.volume - M.cfg.volume) < 1e-6, "volume should be the user volume")
draw_ui()

-- phase 1: HP goes down to just above the cutscene threshold (50%)
local hp = 1.0
local seen_targets = {}
while hp > 0.53 do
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
check(Audio.target == 8, "just above the cutscene HP the target should be the post-chorus (8), got " .. Audio.target)
check(M.State.fight_phase == 1, "still in phase 1")
draw_ui()

-- the cutscene: the boss disappears for 12 s, the music keeps playing quietly
local plays_before = #calls_matching("^play")
local hidden = W.enemies
W.enemies = {}
frames(2.0)
check(M.State.phase == "intermission", "a vanished boss should pause the fight logic (phase " .. M.State.phase .. ")")
check(Audio.playing, "the music must keep playing through the cutscene")
check(math.abs(Audio.volume - M.cfg.volume * M.cfg.phases.cutscene_volume) < 1e-3,
    "the music should be ducked during the cutscene, volume " .. Audio.volume)
draw_ui()
frames(10.0)
check(M.State.phase == "intermission", "still in the cutscene after 12 s")
W.enemies = hidden
set_boss_hp(0.5)
frames(0.6)
check(M.State.phase == "fight" and M.State.fight_phase == 2, "after the cutscene the second phase should start (phase " ..
    M.State.phase .. ", fight phase " .. tostring(M.State.fight_phase) .. ")")
check(calls_matching("^target 9!$")[1] ~= nil, "the second phase must open with an urgent jump to the final chorus (9)")
check(#calls_matching("^play") == plays_before, "entering phase 2 must not restart the music")
check(M.State.cutscene_seen ~= nil and math.abs(M.State.cutscene_seen.hp - 54) < 1.5,
    "the cutscene HP should be remembered, got " .. tostring(M.State.cutscene_seen and M.State.cutscene_seen.hp))
frames(1.5)
check(math.abs(Audio.volume - M.cfg.volume) < 1e-3, "volume should be restored after the cutscene, got " .. Audio.volume)
check(Audio.target == 10, "after the final chorus the second phase continues with verse 2 (10), got " .. Audio.target)
draw_ui()

-- phase 2: thresholds relative to the HP at the start of phase 2 (50%)
set_boss_hp(0.40) -- 80% of the phase
frames(0.5)
check(Audio.target == 11, "at 80% of phase 2 the target should be the bridge (11), got " .. Audio.target)
seen_targets = {}
hp = 0.40
while hp > 0.02 do
    hp = hp - 0.01
    set_boss_hp(hp)
    frames(0.3)
    seen_targets[#seen_targets + 1] = Audio.target
end
monotonic = true
for i = 2, #seen_targets do
    if seen_targets[i] < seen_targets[i - 1] then monotonic = false end
end
check(monotonic, "phase 2 targets must never go backwards")
check(Audio.target == 16, "at ~2% HP the target should be the final chorus (16), got " .. Audio.target)
-- a heal (HP regen) of 10% must not move the music backwards
set_boss_hp(0.12)
frames(0.5)
check(Audio.target == 16 and M.State.phase == "fight", "small HP rise must not reset the music")
-- kill
set_boss_hp(0.0)
frames(0.5)
check(M.State.phase == "defeated", "boss death should trigger the finale (phase " .. M.State.phase .. ")")
check(calls_matching("^finish")[1] == "finish 17", "finale should be the outro (17): " .. tostring(calls_matching("^finish")[1]))
-- finale ends
Audio.playing = false
frames(0.5)
check(M.State.phase == "done", "after the finale the phase should be done")
check(W.bgm_volume == 1.0, "game BGM volume should be restored, got " .. tostring(W.bgm_volume))
draw_ui()

---------------------------------------------------------------------------------------------
-- Scenario 1b: cutscene flag + HP refill, death and checkpoint in phase 2
---------------------------------------------------------------------------------------------
print("scenario: Dante, cutscene flag with a boss HP refill")
build_world({ player = "app.PlayerDante" })
reset_audio()
load_script()
frames(1.0)
hp = 1.0
while hp > 0.56 do
    hp = hp - 0.01
    set_boss_hp(hp)
    frames(0.3)
end
check(M.State.phase == "fight" and Audio.target == 8, "phase 1 at 55%: target 8, got " .. Audio.target)
local ids = {}
for _, c in ipairs(M.Cutscene.candidates) do ids[#ids + 1] = c.id end
check(#ids == 1 and ids[1] == "app.EventManager::_IsPlayingEvent",
    "only the 'playing event' flag should be a cutscene candidate, got: " .. table.concat(ids, ", "))
W.event = true
frames(1.0)
check(M.State.phase == "intermission", "the cutscene flag should start the intermission (phase " .. M.State.phase .. ")")
check(M.State.reason:find("_IsPlayingEvent", 1, true) ~= nil, "reason should name the flag: " .. M.State.reason)
set_boss_hp(1.0) -- the boss is healed during the cutscene
frames(6.0)
W.event = false
frames(0.6)
check(M.State.phase == "fight" and M.State.fight_phase == 2, "phase 2 after the flag cutscene (phase " .. M.State.phase .. ")")
check(math.abs((M.State.phase2_start or 0) - 1.0) < 1e-6, "phase 2 should be measured from the refilled HP")
check(calls_matching("^target 9!$")[1] ~= nil, "urgent jump to the final chorus after the refill")
set_boss_hp(0.5) -- 50% of phase 2 -> "Lurking in the shadows" (57) is the last threshold above
frames(0.5)
check(Audio.target == 13, "at 50% of a refilled phase 2 the target should be 13, got " .. Audio.target)
-- the flag must not count again while it stays false
frames(5.0)
check(M.State.phase == "fight", "no intermission without the flag")
-- an HP refill without a cutscene in phase 1 also starts phase 2 (tested via the retry path below)

---------------------------------------------------------------------------------------------
-- Scenario 1c: no cutscene noticed -> HP fallback; death and phase-2 checkpoint
---------------------------------------------------------------------------------------------
print("scenario: Dante, HP fallback and a phase-2 checkpoint")
build_world({ player = "app.PlayerDante" })
reset_audio()
load_script()
M.cfg.advanced.cutscene_source = "none"
frames(1.0)
hp = 1.0
while hp > 0.43 do
    hp = hp - 0.01
    set_boss_hp(hp)
    frames(0.3)
end
check(M.State.fight_phase == 1, "43% is still inside the fallback margin (phase 1)")
set_boss_hp(0.41)
frames(0.5)
check(M.State.fight_phase == 2 and calls_matching("^target 9!$")[1] ~= nil,
    "below cutscene HP - fallback_drop the second phase should start by itself")
check(M.State.reason:find("no cutscene", 1, true) ~= nil, "fallback reason: " .. M.State.reason)
set_boss_hp(0.2)
frames(0.5)
local plays_before_death = #calls_matching("^play")
W.player.hc.f.HP = 0
frames(0.5)
check(M.State.phase == "player_dead", "death in phase 2 stops the music")
W.player.hc.f.HP = 10000
set_boss_hp(0.41) -- continue from a checkpoint at the start of phase 2
frames(1.5)
local plays = calls_matching("^play")
check(M.State.phase == "fight" and M.State.fight_phase == 2 and #plays == plays_before_death + 1 and plays[#plays] == "play 9",
    "a checkpoint inside phase 2 should restart at the final chorus (9): " .. tostring(plays[#plays]))
-- full retry of the fight
W.player.hc.f.HP = 0
frames(0.5)
W.player.hc.f.HP = 10000
set_boss_hp(1.0)
frames(1.5)
plays = calls_matching("^play")
check(M.State.phase == "fight" and M.State.fight_phase == 1 and plays[#plays] == "play 1", "a full retry restarts phase 1")

---------------------------------------------------------------------------------------------
-- Scenario 1d: the player object vanishes during the cutscene
---------------------------------------------------------------------------------------------
print("scenario: Dante, player not visible during the cutscene")
build_world({ player = "app.PlayerDante" })
reset_audio()
load_script()
frames(1.0)
set_boss_hp(0.53)
frames(0.5)
local player = W.player
W.player = nil
frames(1.0)
check(M.State.phase == "intermission" and Audio.playing, "player gone: intermission, music keeps playing (" .. M.State.phase .. ")")
frames(20.0)
check(M.State.phase == "intermission", "short player gap keeps the fight")
W.player = player
set_boss_hp(0.5)
frames(0.6)
check(M.State.phase == "fight" and M.State.fight_phase == 2, "player back after the cutscene: phase 2 (" .. M.State.phase .. ")")
-- a very long gap stops the music, and the fight resumes in phase 2 when everything is back
build_world({ player = "app.PlayerDante" })
reset_audio()
load_script()
frames(1.0)
set_boss_hp(0.52)
frames(0.5)
player = W.player
W.player = nil
frames(50.0)
check(M.State.phase == "idle" and not Audio.playing, "a 50 s player gap should stop the music (" .. M.State.phase .. ")")
W.player = player
set_boss_hp(1.0)
frames(1.5)
plays = calls_matching("^play")
check(M.State.phase == "fight" and M.State.fight_phase == 2 and plays[#plays] == "play 9",
    "after a long cutscene the music should resume in phase 2: " .. tostring(plays[#plays]))

---------------------------------------------------------------------------------------------
-- Scenario 1e: trigger "hp"
---------------------------------------------------------------------------------------------
print("scenario: Dante, phase 2 by HP only")
build_world({ player = "app.PlayerDante" })
reset_audio()
load_script()
M.cfg.phases.trigger = "hp"
M.cfg.phases.cutscene_hp = 60
frames(1.0)
set_boss_hp(0.65)
frames(0.5)
check(M.State.fight_phase == 1, "above 60%: phase 1")
set_boss_hp(0.6)
frames(0.5)
check(M.State.fight_phase == 2 and calls_matching("^target 9!$")[1] ~= nil, "at the configured HP the second phase starts")
W.enemies = {}
frames(5.0)
W.enemies = { W.boss }
frames(0.6)
check(M.State.phase == "fight" and M.State.fight_phase == 2, "a later gap only ducks the music")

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
local vplays = #calls_matching("^play")
W.enemies = {}
frames(4.0)
check(M.State.phase == "intermission" and Audio.volume < M.cfg.volume, "Vergil: a hidden boss ducks the music")
W.enemies = { W.boss }
frames(2.0)
check(M.State.phase == "fight" and #calls_matching("^play") == vplays and Audio.target == 7,
    "Vergil: the fight resumes without restarting the music")
check(math.abs(Audio.volume - M.cfg.volume) < 1e-3, "Vergil: volume restored")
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
check(Audio.target == 8 and M.State.fight_phase == 1,
    "at 50% (cutscene HP) Dante stays on the post-chorus (8) until the cutscene, got " .. Audio.target)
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
M.Test.running, M.Test.dead = false, false
frames(0.5)
M.Test.profile, M.Test.hp, M.Test.running = "dante", 100, true
frames(0.5)
check(M.State.phase == "fight" and #Audio.sections == 17, "test mode should start a Dante fight")
M.Test.hp = 55
frames(0.5)
M.Test.cutscene = true
frames(1.0)
check(M.State.phase == "intermission", "test cutscene button -> intermission")
M.Test.cutscene = false
frames(0.6)
check(M.State.fight_phase == 2 and calls_matching("^target 9!$")[1] ~= nil, "test cutscene end -> phase 2")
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
