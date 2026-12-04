-- Minimal stand-in for the REFramework Lua API and a toy DMC5 type system.
-- It is NOT the game: it reproduces the shapes the mod relies on (types,
-- fields from the DMC5 dumps, hooks with REFramework's args layout) so the
-- scripts can be loaded and exercised outside the game.

local mock = {}
mock.time = 0.0
mock.logs = {}
mock.files = {}
mock.hooks = {}          -- method -> list of {pre, post}
mock.callbacks = { frame = {}, draw = {}, config_save = {}, reset = {} }
mock.singletons = {}
local next_addr = 0x10000

os.clock = function() return mock.time end

---------------------------------------------------------------------------
-- Type system
---------------------------------------------------------------------------
local TypeDef = {}
TypeDef.__index = TypeDef
local types = {}

local function new_type(name, parent, opts)
    local t = setmetatable({ name = name, parent = parent and types[parent] or nil, fields = {}, methods = {},
                             value_type = opts and opts.value_type or false }, TypeDef)
    types[name] = t
    return t
end
mock.new_type = new_type
mock.types = types

function TypeDef:get_full_name() return self.name end
function TypeDef:get_name() return self.name:match("([^%.]+)$") end
function TypeDef:get_parent_type() return self.parent end
function TypeDef:is_value_type() return self.value_type end
function TypeDef:is_a(other)
    if type(other) == "string" then other = types[other] end
    local cur = self
    while cur do
        if cur == other then return true end
        cur = cur.parent
    end
    return false
end
function TypeDef:get_fields() return self.fields end
function TypeDef:get_methods() return self.methods end
function TypeDef:get_field(name)
    local cur = self
    while cur do
        for _, f in ipairs(cur.fields) do if f.name == name then return f end end
        cur = cur.parent
    end
    return nil
end
function TypeDef:get_method(name)
    local cur = self
    while cur do
        for _, m in ipairs(cur.methods) do
            if m.name == name or m:sig() == name then return m end
        end
        cur = cur.parent
    end
    return nil
end

local Field = {}
Field.__index = Field
function Field:get_name() return self.name end
function Field:get_type() return types[self.type_name] end
function Field:is_static() return self.static or false end
function Field:get_data() return self.data end
function Field:get_offset_from_base() return 0 end

local Method = {}
Method.__index = Method
local fn_counter = 0
function Method:get_name() return self.name end
function Method:get_num_params() return #self.params end
function Method:get_param_types()
    local out = {}
    for i, p in ipairs(self.params) do out[i] = types[p] end
    return out
end
function Method:get_return_type() return types[self.ret or "System.Void"] end
function Method:get_function() return self.fn_id end
function Method:is_static() return self.static or false end
function Method:get_declaring_type() return self.owner end
function Method:sig() return self.name .. "(" .. table.concat(self.params, ", ") .. ")" end

function mock.field(type_name, name, ftype, opts)
    local t = types[type_name]
    local f = setmetatable({ name = name, type_name = ftype, static = opts and opts.static, data = opts and opts.data }, Field)
    t.fields[#t.fields + 1] = f
    return f
end

function mock.method(type_name, name, params, impl, opts)
    local t = types[type_name]
    fn_counter = fn_counter + 1
    local m = setmetatable({ name = name, params = params or {}, impl = impl, owner = t, fn_id = fn_counter,
                             ret = opts and opts.ret, static = opts and opts.static }, Method)
    t.methods[#t.methods + 1] = m
    return m
end

---------------------------------------------------------------------------
-- Objects
---------------------------------------------------------------------------
local Obj = {}
Obj.__index = Obj

function mock.new(type_name, values)
    next_addr = next_addr + 0x100
    local o = setmetatable({ __managed = true, __type = types[type_name], __addr = next_addr, f = {} }, Obj)
    assert(o.__type, "unknown type " .. type_name)
    for k, v in pairs(values or {}) do o.f[k] = v end
    return o
end

function Obj:get_type_definition() return self.__type end
function Obj:get_address() return self.__addr end
function Obj:get_field(name)
    if self.__type:get_field(name) == nil then error("no field " .. name .. " on " .. self.__type.name) end
    return self.f[name]
end
function Obj:set_field(name, value)
    if self.__type:get_field(name) == nil then error("no field " .. name .. " on " .. self.__type.name) end
    self.f[name] = value
    mock.writes = (mock.writes or 0) + 1
end
function Obj:call(name, ...)
    local m = self.__type:get_method(name)
    if m == nil then error("no method " .. name .. " on " .. self.__type.name) end
    return mock.invoke(m, self, ...)
end

-- Generic list object (List`1<T>)
function mock.list(type_name, items)
    local o = mock.new(type_name, {})
    o.items = items or {}
    return o
end

---------------------------------------------------------------------------
-- Invocation with hooks (REFramework layout: args[1] ctx, args[2] this, ...)
---------------------------------------------------------------------------
mock.storage_stack = {}

function mock.invoke(m, this, ...)
    local hooks = mock.hooks[m]
    local params = { ... }
    local storages = {}
    if hooks then
        for i, h in ipairs(hooks) do
            local args = { "ctx" }
            if not m.static then args[2] = this end
            for _, p in ipairs(params) do args[#args + 1] = p end
            local st = {}
            storages[i] = st
            table.insert(mock.storage_stack, st)
            if h.pre then h.pre(args) end
            table.remove(mock.storage_stack)
        end
    end
    local ret = m.impl and m.impl(this, table.unpack(params)) or nil
    if hooks then
        for i, h in ipairs(hooks) do
            table.insert(mock.storage_stack, storages[i])
            if h.post then ret = h.post(ret) end
            table.remove(mock.storage_stack)
        end
    end
    return ret
end

---------------------------------------------------------------------------
-- Globals: sdk, re, imgui, json, log, thread, Vector3f
---------------------------------------------------------------------------
sdk = {}
function sdk.find_type_definition(name) return types[name] end
function sdk.get_managed_singleton(name) return mock.singletons[name] end
function sdk.hook(m, pre, post)
    assert(getmetatable(m) == Method, "hook target is not a method")
    mock.hooks[m] = mock.hooks[m] or {}
    table.insert(mock.hooks[m], { pre = pre, post = post })
end
function sdk.is_managed_object(p) return type(p) == "table" and p.__managed == true end
function sdk.to_managed_object(p) return p end
function sdk.to_int64(p) if type(p) == "table" then return p.__addr end return tonumber(p) or 0 end
function sdk.typeof(name) return types[name] end
sdk.PreHookResult = { CALL_ORIGINAL = 0, SKIP_ORIGINAL = 1 }

re = {}
function re.on_frame(f) table.insert(mock.callbacks.frame, f) end
function re.on_draw_ui(f) table.insert(mock.callbacks.draw, f) end
function re.on_config_save(f) table.insert(mock.callbacks.config_save, f) end
function re.on_script_reset(f) table.insert(mock.callbacks.reset, f) end

log = {
    info = function(m) table.insert(mock.logs, "I " .. m) end,
    warn = function(m) table.insert(mock.logs, "W " .. m) end,
    error = function(m) table.insert(mock.logs, "E " .. m) end,
}

thread = { get_hook_storage = function() return mock.storage_stack[#mock.storage_stack] end }

Vector3f = { new = function(x, y, z) return { x = x, y = y, z = z } end }

json = {}
local function deep_copy(t)
    if type(t) ~= "table" then return t end
    local r = {}
    for k, v in pairs(t) do r[k] = deep_copy(v) end
    return r
end
function json.dump_file(path, tbl)
    -- refuse non-serialisable values like the real implementation would choke on functions
    local function check(v, depth)
        if depth > 40 then error("too deep") end
        if type(v) == "function" then error("function in json") end
        if type(v) == "table" then for k, x in pairs(v) do check(x, depth + 1) end end
    end
    check(tbl, 0)
    mock.files[path] = deep_copy(tbl)
    return true
end
function json.load_file(path) return deep_copy(mock.files[path]) end

-- imgui: every tree node open, buttons configurable.
mock.imgui_calls = 0
mock.press = {}
imgui = {}
local function counted(ret) return function(...) mock.imgui_calls = mock.imgui_calls + 1; return ret end end
imgui.tree_node = counted(true)
imgui.tree_pop = counted(nil)
imgui.text = counted(nil)
imgui.text_colored = counted(nil)
imgui.same_line = counted(nil)
imgui.separator = counted(nil)
imgui.is_item_hovered = counted(false)
imgui.set_tooltip = counted(nil)
imgui.begin_window = counted(true)
imgui.end_window = counted(nil)
function imgui.button(label) mock.imgui_calls = mock.imgui_calls + 1; return mock.press[label] == true end
function imgui.checkbox(label, v) mock.imgui_calls = mock.imgui_calls + 1; return false, v end
function imgui.slider_float(label, v) mock.imgui_calls = mock.imgui_calls + 1; return false, v end
function imgui.slider_int(label, v) mock.imgui_calls = mock.imgui_calls + 1; return false, v end
function imgui.combo(label, v, items)
    mock.imgui_calls = mock.imgui_calls + 1
    assert(type(items) == "table" and #items > 0, "combo needs items: " .. label)
    assert(type(v) == "number" and v >= 1 and v <= #items, "combo index out of range: " .. label .. " = " .. tostring(v))
    return false, v
end
function imgui.input_text(label, v) mock.imgui_calls = mock.imgui_calls + 1; return false, v end

function mock.frame(dt)
    mock.time = mock.time + (dt or 1 / 60)
    for _, f in ipairs(mock.callbacks.frame) do f() end
end

function mock.draw()
    for _, f in ipairs(mock.callbacks.draw) do f() end
end

return mock
