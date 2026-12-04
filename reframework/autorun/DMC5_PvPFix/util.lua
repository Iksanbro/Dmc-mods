-- DMC5 PvP Fix: small helpers shared by every module.
-- Everything that touches game objects goes through pcall so one bad
-- field name never breaks the hit pipeline or the other mods in the
-- same REFramework Lua state (COOP Trainer, etc.).

local util = {}

util.PREFIX = "[DMC5 PvP Fix] "

local function fmt(f, ...)
    if select("#", ...) == 0 then return tostring(f) end
    local ok, msg = pcall(string.format, f, ...)
    return ok and msg or tostring(f)
end

function util.log(f, ...)
    local msg = util.PREFIX .. fmt(f, ...)
    if log and log.info then pcall(log.info, msg) else print(msg) end
end

function util.warn(f, ...)
    local msg = util.PREFIX .. fmt(f, ...)
    if log and log.warn then pcall(log.warn, msg) else print(msg) end
end

---------------------------------------------------------------------------
-- Time. os.clock() is wall time since process start on MSVC builds, which
-- is what REFramework ships, so it is fine for short gameplay windows.
---------------------------------------------------------------------------
function util.now()
    return os.clock()
end

---------------------------------------------------------------------------
-- Bit helpers. DamageInfo.Flag is a UInt32 whose bit N is the flag whose
-- enum value is N (app.HitController.DamageInfo.Flags is an index enum).
---------------------------------------------------------------------------
function util.bit(index)
    return 1 << index
end

function util.has_bit(value, index)
    return value ~= nil and ((value >> index) & 1) == 1
end

function util.has_mask(value, mask)
    return value ~= nil and (value & mask) ~= 0
end

function util.u32(value)
    local i = value ~= nil and math.tointeger(value) or nil
    if i == nil then return nil end
    return i & 0xFFFFFFFF
end

---------------------------------------------------------------------------
-- Safe reflection access.
---------------------------------------------------------------------------
function util.get(obj, name)
    if obj == nil then return nil end
    local ok, v = pcall(obj.get_field, obj, name)
    if ok then return v end
    return nil
end

function util.set(obj, name, value)
    if obj == nil then return false end
    local ok = pcall(obj.set_field, obj, name, value)
    return ok
end

function util.call(obj, method, ...)
    if obj == nil then return nil end
    local ok, v = pcall(obj.call, obj, method, ...)
    if ok then return v end
    return nil
end

function util.typedef(obj)
    if obj == nil then return nil end
    local ok, td = pcall(obj.get_type_definition, obj)
    if ok then return td end
    return nil
end

function util.type_name(obj)
    local td = util.typedef(obj)
    if td == nil then return "?" end
    local ok, name = pcall(td.get_full_name, td)
    return ok and name or "?"
end

-- `is_a` accepts a type name or a type definition.
function util.is_a(obj, type_or_name)
    local td = util.typedef(obj)
    if td == nil or type_or_name == nil then return false end
    local ok, res = pcall(td.is_a, td, type_or_name)
    return ok and res or false
end

function util.td_is_a(td, type_or_name)
    if td == nil or type_or_name == nil then return false end
    local ok, res = pcall(td.is_a, td, type_or_name)
    return ok and res or false
end

function util.addr(obj)
    if obj == nil then return nil end
    local ok, a = pcall(obj.get_address, obj)
    if ok then return a end
    return nil
end

-- Convert a hook argument (raw pointer) into a managed object if it is one.
function util.to_obj(ptr)
    if ptr == nil then return nil end
    local ok, is_obj = pcall(sdk.is_managed_object, ptr)
    if not ok or not is_obj then return nil end
    local ok2, obj = pcall(sdk.to_managed_object, ptr)
    if ok2 then return obj end
    return nil
end

function util.ptr_key(ptr)
    if ptr == nil then return nil end
    local ok, v = pcall(sdk.to_int64, ptr)
    if ok then return v end
    return nil
end

-- Iterate a System.Array or a List`1 and return a plain Lua array.
function util.to_list(obj, limit)
    local out = {}
    if obj == nil then return out end
    limit = limit or 512

    local ok, elems = pcall(obj.get_elements, obj)
    if ok and type(elems) == "table" then
        for i = 1, math.min(#elems, limit) do out[#out + 1] = elems[i] end
        return out
    end

    local count = util.call(obj, "get_Count")
    if type(count) == "number" then
        for i = 0, math.min(count, limit) - 1 do
            local item = util.call(obj, "get_Item", i)
            if item ~= nil then out[#out + 1] = item end
        end
    end
    return out
end

---------------------------------------------------------------------------
-- Game object helpers.
---------------------------------------------------------------------------
function util.position(component)
    local go = util.call(component, "get_GameObject")
    local tr = go and util.call(go, "get_Transform")
    local pos = tr and util.call(tr, "get_Position")
    if pos == nil then return nil end
    local ok, x, y, z = pcall(function() return pos.x, pos.y, pos.z end)
    if not ok or x == nil then return nil end
    return { x = x, y = y, z = z }
end

function util.object_name(component)
    local go = util.call(component, "get_GameObject")
    local name = go and util.call(go, "get_Name")
    if type(name) == "string" then return name end
    return util.type_name(component)
end

function util.get_component(component, type_name)
    local go = util.call(component, "get_GameObject")
    if go == nil then return nil end
    local ok, t = pcall(sdk.typeof, type_name)
    if not ok or t == nil then return nil end
    return util.call(go, "getComponent(System.Type)", t)
end

---------------------------------------------------------------------------
-- Tables.
---------------------------------------------------------------------------
function util.copy(t)
    if type(t) ~= "table" then return t end
    local r = {}
    for k, v in pairs(t) do r[k] = util.copy(v) end
    return r
end

function util.merge_defaults(dst, defaults)
    for k, v in pairs(defaults) do
        if dst[k] == nil or type(dst[k]) ~= type(v) then
            dst[k] = util.copy(v)
        elseif type(v) == "table" and type(dst[k]) == "table" then
            util.merge_defaults(dst[k], v)
        end
    end
    return dst
end

function util.clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

-- Fixed-size ring buffer used by the diagnostics log.
function util.ring(size)
    return { size = size, items = {}, head = 0 }
end

function util.ring_push(r, item)
    r.head = r.head % r.size + 1
    r.items[r.head] = item
end

-- Newest first.
function util.ring_list(r)
    local out = {}
    for i = 0, r.size - 1 do
        local idx = (r.head - i - 1) % r.size + 1
        local item = r.items[idx]
        if item == nil then break end
        out[#out + 1] = item
    end
    return out
end

function util.ring_clear(r)
    r.items = {}
    r.head = 0
end

return util
