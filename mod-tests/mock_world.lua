-- Shared mock of REFramework's Lua API and of a DMC5-like world, used by the offline tests.
-- Sets the REFramework globals (sdk, re, imgui, json, fs, log, reframework) and returns a table:
--   { W = world, build_world = fn(opts), callbacks = {...}, files = {...} }
---------------------------------------------------------------------------------------------
-- Mock type system
---------------------------------------------------------------------------------------------
local types = {}

local TD = {}
TD.__index = TD
local function deftype(name, parent, fields, methods)
    local td = setmetatable({ name = name, parent = parent and types[parent] or nil, fields = {}, methods = {} }, TD)
    for _, f in ipairs(fields or {}) do
        td.fields[#td.fields + 1] = { name = f[1], type = f[2] }
    end
    for _, m in ipairs(methods or {}) do
        td.methods[#td.methods + 1] = { name = m[1], ret = m[2], params = m[3] or {}, static = m[4] or false, owner = td }
    end
    types[name] = td
    return td
end
function TD:get_full_name() return self.name end
function TD:get_name() return self.name:match("[^.]+$") end
function TD:get_parent_type() return self.parent end
function TD:get_fields()
    local out = {}
    for _, f in ipairs(self.fields) do
        out[#out + 1] = {
            get_name = function() return f.name end,
            get_type = function() return types[f.type] end,
            is_static = function() return false end,
        }
    end
    return out
end
function TD:get_methods()
    local out = {}
    for _, m in ipairs(self.methods) do
        out[#out + 1] = {
            _m = m,
            get_name = function() return m.name end,
            get_num_params = function() return #m.params end,
            get_return_type = function() return types[m.ret] end,
            is_static = function() return m.static end,
            get_param_types = function()
                local ps = {}
                for i, p in ipairs(m.params) do ps[i] = types[p] end
                return ps
            end,
        }
    end
    return out
end
function TD:get_runtime_type() return { td = self } end

for _, n in ipairs({ "System.Object", "System.Single", "System.Double", "System.Int32", "System.Byte", "System.Boolean",
                     "System.String", "System.Enum", "via.Component", "via.Behavior", "via.GameObject", "via.Transform", "via.Scene" }) do
    deftype(n)
end
types["via.Behavior"].parent = types["via.Component"]

-- managed objects
local OBJ = {}
OBJ.__index = OBJ
local function new(tname, fields, methods)
    return setmetatable({ _t = types[tname], f = fields or {}, m = methods or {} }, OBJ)
end
function OBJ:get_type_definition() return self._t end
function OBJ:get_field(name)
    local v = self.f[name]
    if type(v) == "function" then return v() end
    return v
end
function OBJ:set_field(name, v) self.f[name] = v end
function OBJ:call(name, ...)
    local base = name:match("^([^(]+)") or name
    local fn = self.m[name] or self.m[base]
    if fn == nil then error("no method " .. name .. " on " .. self._t.name) end
    return fn(self, ...)
end
function OBJ:get_address() return tostring(self) end
function OBJ:get_size() return #self.items end
function OBJ:get_element(i) return self.items[i + 1] end
function OBJ:get_elements() return self.items end

local function new_list(elem_type, items)
    local lt = "System.Collections.Generic.List`1<" .. elem_type .. ">"
    if not types[lt] then deftype(lt, "System.Object") end
    local l = new(lt)
    l.items = items
    l.m.get_Count = function(self) return #self.items end
    l.m.get_Item = function(self, i) return self.items[i + 1] end
    return l
end

local function new_array(elem_type, items)
    local at = elem_type .. "[]"
    if not types[at] then deftype(at, "System.Object") end
    local a = new(at)
    a.items = items
    return a
end

---------------------------------------------------------------------------------------------
-- DMC5-like world
---------------------------------------------------------------------------------------------
W = {}

local function build_world(opts)
    opts = opts or {}
    -- HP holders: naming varies per run to exercise the reflective discovery
    local hpn = opts.hp_names or { cur = "HP", max = "HPMax" }
    deftype("app.HitController", "via.Behavior",
        { { hpn.cur, "System.Single" }, { hpn.max, "System.Single" }, { "DamageRate", "System.Single" }, { "HPRecoverTimer", "System.Single" } })
    deftype("app.Character", "via.Behavior", { { "_HitController", "app.HitController" } }, { { "get_hitController", "app.HitController" } })
    deftype("app.Player", "app.Character", { { "DTGauge", "System.Single" } })
    deftype("app.PlayerDante", "app.Player")
    deftype("app.PlayerVergilPL", "app.Player")
    deftype("app.PlayerNero", "app.Player")
    deftype("app.EnemyCharacterBase", "app.Character", { { "IsBoss", "System.Boolean" } })
    deftype("app.Em6000", "app.EnemyCharacterBase")
    deftype("app.Em0000", "app.EnemyCharacterBase")
    deftype("app.PlayerManager", "via.Behavior", {}, { { "get_manualPlayer", "app.Player" } })
    deftype("app.EnemyManager", "via.Behavior", { { "_EnemyList", "System.Collections.Generic.List`1<app.EnemyCharacterBase>" }, { "_Count", "System.Int32" } })
    deftype("app.MissionID", "System.Enum")
    deftype("app.MissionManager", "via.Behavior",
        { { "_MaxMissionNo", "System.Int32" }, { "_MissionClearCount", "System.Int32" }, { "_NowMissionNo", "app.MissionID" } })
    deftype("app.BgmManager", "via.Behavior", { { "_Volume", "System.Single" } },
        { { "setBGMVolume", "System.Void", { "System.Single" } }, { "getBGMVolume", "System.Single" },
          { "stopBGM", "System.Void" }, { "requestBGM", "System.Void", { "System.Int32" } } })
    deftype("app.GameManager", "via.Behavior", { { "_IsPause", "System.Boolean" }, { "_IsPauseEnable", "System.Boolean" } })
    -- cutscene flag + decoys that must not be picked (enable flags, skip requests)
    deftype("app.EventManager", "via.Behavior", { { "_IsPlayingEvent", "System.Boolean" }, { "_IsEventEnable", "System.Boolean" },
        { "_EventSkipRequest", "System.Boolean" } })
    deftype("System.Void")

    local function character(tname, hp, maxhp)
        local hc = new("app.HitController", { [hpn.cur] = hp, [hpn.max] = maxhp, DamageRate = 1.0, HPRecoverTimer = 0.0 })
        local c = new(tname, { _HitController = hc, DTGauge = 0.0, IsBoss = false })
        c.m.get_hitController = function() return hc end
        c.m.get_GameObject = function() return W.go(tname) end
        c.hc = hc
        return c
    end
    W.character = character
    W.go = function(name)
        local g = new("via.GameObject")
        g.m.get_Name = function() return name end
        return g
    end

    W.player = character(opts.player or "app.PlayerDante", 10000, 10000)
    W.boss = character("app.Em6000", 30000, 30000)
    W.enemies = { W.boss }
    W.mission_no = opts.mission or 19
    W.paused = false
    W.event = false

    W.player_manager = new("app.PlayerManager")
    W.player_manager.m.get_manualPlayer = function() return W.player end
    W.enemy_manager = new("app.EnemyManager", { _EnemyList = function() return new_list("app.EnemyCharacterBase", W.enemies) end, _Count = 1 })
    W.mission_manager = new("app.MissionManager", { _MaxMissionNo = 20, _MissionClearCount = 3, _NowMissionNo = function() return W.mission_no end })
    W.bgm_volume = 1.0
    W.bgm_calls = {}
    W.bgm = new("app.BgmManager", { _Volume = 1.0 })
    W.bgm.m.setBGMVolume = function(_, v) W.bgm_volume = v; W.bgm_calls[#W.bgm_calls + 1] = v end
    W.bgm.m.getBGMVolume = function() return W.bgm_volume end
    W.bgm.m.stopBGM = function() end
    W.game_manager = new("app.GameManager", { _IsPause = function() return W.paused end, _IsPauseEnable = true })
    W.event_manager = new("app.EventManager", { _IsPlayingEvent = function() return W.event end, _IsEventEnable = true,
        _EventSkipRequest = false })

    -- scene: root GameObjects carrying the managers
    local roots = { W.mission_manager, W.bgm, W.game_manager, W.event_manager }
    local transforms = {}
    for i, comp in ipairs(roots) do
        local go = new("via.GameObject")
        go.m.get_Components = function() return new_array("via.Component", { comp }) end
        go.m.get_Name = function() return comp._t.name end
        local tr = new("via.Transform")
        tr.m.get_GameObject = function() return go end
        tr.m.get_Next = function() return transforms[i + 1] end
        transforms[i] = tr
    end
    W.scene = new("via.Scene")
    W.scene.m.get_FirstTransform = function() return transforms[1] end
    W.scene.m.findComponents = function(_, t)
        if t and t.td == types["app.EnemyCharacterBase"] then return new_array("app.EnemyCharacterBase", W.enemies) end
        return new_array("via.Component", {})
    end
end

---------------------------------------------------------------------------------------------
-- Mock REFramework API
---------------------------------------------------------------------------------------------
local callbacks = { frame = {}, ui = {}, reset = {}, save = {} }
local files = {}

reframework = { get_game_name = function() return "dmc5" end }
log = { info = function() end, warn = function(m) print("WARN " .. m) end, error = function(m) print("LOG ERROR " .. m) end, debug = function() end }
re = {
    on_frame = function(f) callbacks.frame[#callbacks.frame + 1] = f end,
    on_draw_ui = function(f) callbacks.ui[#callbacks.ui + 1] = f end,
    on_script_reset = function(f) callbacks.reset[#callbacks.reset + 1] = f end,
    on_config_save = function(f) callbacks.save[#callbacks.save + 1] = f end,
    msg = print,
}
json = {
    load_file = function(p) return files[p] end,
    dump_file = function(p, v) files[p] = v return true end,
}
fs = { glob = function() return {} end }
sdk = {
    PreHookResult = { CALL_ORIGINAL = 0, SKIP_ORIGINAL = 1 },
    find_type_definition = function(n) return types[n] end,
    typeof = function(n) return types[n] and types[n]:get_runtime_type() or nil end,
    get_managed_singleton = function(n)
        if n == "app.PlayerManager" then return W.player_manager end
        if n == "app.EnemyManager" then return W.enemy_manager end
        return nil -- the mission / BGM / pause managers are only reachable through the scene
    end,
    get_native_singleton = function(n) return { native = n } end,
    call_native_func = function(obj, td, name) if name == "get_CurrentScene" then return W.scene end end,
    hook = function(m, pre, post) W.hooks = (W.hooks or 0) + 1 end,
}
-- imgui stub: every widget returns "unchanged" + the incoming value, tree nodes are open
local imgui_returns_true = { tree_node = true, tree_node_str_id = true, collapsing_header = true }
imgui = setmetatable({}, { __index = function(_, k)
    return function(...)
        if imgui_returns_true[k] then return true end
        if k == "button" then return false end
        local args = { ... }
        return false, args[2]
    end
end })


return { build_world = build_world, callbacks = function() return callbacks end, reset_callbacks = function() callbacks = { frame = {}, ui = {}, reset = {}, save = {} } end, files = files }
