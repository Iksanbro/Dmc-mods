-- Drives every BTLAudio binding from a Lua state owned by another Lua copy.
local A = assert(BTLAudio, "BTLAudio global missing")
local function sleep(ms) local t = os.clock() + ms / 1000 while os.clock() < t do end end
print("round", ROUND, "version", A.version())
local wav = WAV_PATH or "synthetic_clicks.wav"
print("exists", A.exists(wav), A.exists("definitely_missing.ogg"), A.exists(nil), A.exists(123))
local ok = A.open(wav)
print("open", ok, "status", A.status(), "rate", A.sample_rate())
assert(ok, "open failed")
for i = 1, 200 do
  if A.status() == 2 then break end
  sleep(10)
end
print("status", A.status(), "length", string.format("%.3f", A.length()), "decoded", string.format("%.3f", A.decoded()))
A.clear_sections()
local idx = {}
-- 5th argument (plugin 110+): hold = a non-loop section that is always played to its end
local secs = { {0, 19.85, 0.65, true}, {19.85, 32.65, 19.85, false, true}, {32.65, 45.45, 32.65, true} }
for _, s in ipairs(secs) do idx[#idx + 1] = A.add_section(s[1], s[2], s[3], s[4], s[5]) end
print("section indices", table.concat(idx, ","))
A.set_grid(150, 4, 0.65, 2)
A.set_transitions(0.025, 0.025, 0.8, 0.8, 6.4, 3.0, true)
A.set_volume(0.5)
A.set_mute_unfocused(false)
A.play(1, 0.5)
-- hammer the API and the GC of the *host* Lua copy while audio runs
for i = 1, 300 do
  A.set_target(1 + (i // 100), i % 7 == 0) -- 2nd argument (plugin 110+): urgent
  local junk = {}
  for j = 1, 200 do junk[j] = { tostring(j) .. "x", j * 0.5 } end
  if i % 50 == 0 then collectgarbage("collect") end
  local k, from, to, at, serial = A.last_transition()
  assert(type(k) == "number" and type(at) == "number" and type(serial) == "number")
  assert(type(A.position()) == "number" and type(A.is_playing()) == "boolean")
  sleep(5)
end
print("position", string.format("%.2f", A.position()), "section", A.section(), "target", A.target(),
      "playing", A.is_playing(), "finale", A.is_finale())
print("last transition", A.last_transition())
A.finish(3)
sleep(200)
print("after finish: finale", A.is_finale(), "section", A.section())
A.preview(30.0, 31.0)
sleep(300)
print("preview section", A.section(), "pos", string.format("%.2f", A.position()))
A.set_paused(true); sleep(300); local p0 = A.position(); sleep(300)
print("paused position stable", math.abs(A.position() - p0) < 1e-6)
A.set_paused(false)
A.stop(0.1); sleep(400)
print("stopped, playing =", A.is_playing())
-- bad arguments must never raise errors
A.play("x", nil); A.set_target(nil); A.add_section(); A.set_grid("a"); A.stop(); A.preview()
A.set_target(2, "yes"); A.set_target(2, {}); A.add_section(1, 2, 1, true, "x"); A.add_section(1, 2, 1, nil, 5); A.stop()
if ROUND == 1 then A.unload(); print("unloaded, status", A.status()) end
print("SMOKE OK round", ROUND)
