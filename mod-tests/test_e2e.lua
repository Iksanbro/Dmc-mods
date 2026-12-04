-- End-to-end: real BuryTheLightAudio plugin (native build, null audio device) + real controller
-- script + mock DMC5 world. Run through the plugin test host from a directory that contains
-- reframework/data/BuryTheLight/bury_the_light.wav (a 9:43 synthetic track):
--   host ./libbtl.so test_e2e.lua      (env BTL_SCRIPT, BTL_TESTS point to the files)
if ROUND ~= 0 then return end
local SCRIPT = os.getenv("BTL_SCRIPT")
local MW = dofile(os.getenv("BTL_TESTS") .. "/mock_world.lua")
local A = assert(BTLAudio, "plugin not loaded")
local failures = 0
local function check(c, m) if not c then failures = failures + 1; print("  FAIL: " .. m) end end

MW.build_world({ player = "app.PlayerDante" })
local M = assert(loadfile(SCRIPT))()
local T = 0
M.set_clock(function() return T end)
local function run(seconds, until_fn)
    local t_end = T + seconds
    while T < t_end do
        os.execute("sleep 0.05")
        T = T + 0.05
        for _, f in ipairs(MW.callbacks().frame) do f() end
        if until_fn and until_fn() then return true end
    end
    return until_fn == nil
end
local function boss_hp(frac) W.boss.hc.f.HP = 30000 * frac end
local function show(tag)
    local k, from, to, at = A.last_transition()
    print(string.format("  %-28s phase=%-9s section=%2d target=%2d pos=%7.2f playing=%s finale=%s last=%d:%d->%d@%.2f",
        tag, M.State.phase, A.section(), A.target(), A.position(), tostring(A.is_playing()), tostring(A.is_finale()), k, from, to, at))
end

check(run(3, function() return A.is_playing() end), "music did not start")
show("fight start")
check(A.section() == 1, "should start in the intro")
check(math.abs(A.length() - 583) < 0.1, "track length " .. A.length())

boss_hp(0.5)
check(run(6, function() return A.section() == 9 end), "did not reach verse 2 after HP dropped to 50%")
show("boss at 50%")
check(A.position() > 270 and A.position() < 280, "position should be inside verse 2, got " .. A.position())

boss_hp(0.08)
check(run(6, function() return A.section() == 15 end), "did not reach the final chorus at 8%")
show("boss at 8%")

M.cfg.finale_max_seconds = 2
boss_hp(0)
-- the boss dies 3 s into the final chorus: it is allowed to finish (finale_wait), then the outro starts
check(run(4, function() return A.section() == 16 end) == false, "final chorus should not be cut by the finale")
check(run(30, function() return A.section() == 16 end), "finale (outro) not reached")
check(A.position() >= 504.6 and A.position() < 506, "outro should start right after the final chorus, at " .. A.position())
show("boss dead")
check(A.is_finale(), "finale flag")
check(run(10, function() return M.State.phase == "done" end), "finale did not finish (phase " .. M.State.phase .. ")")
show("done")
check(not A.is_playing(), "music should have stopped")
print(failures == 0 and "E2E PASSED" or (failures .. " E2E FAILURE(S)"))
if failures > 0 then error("e2e failed") end
