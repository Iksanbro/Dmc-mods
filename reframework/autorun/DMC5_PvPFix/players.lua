-- DMC5 PvP Fix: who is who.
--
-- The local player is app.PlayerManager:get_manualPlayer(). Remote players
-- (COOP Trainer / vanilla cameo) are app.Player objects whose NetworkType
-- has the Puppet bit. Vergil's Doppelganger is flagged with the Doppel
-- network attribute, V's familiars with Servant.

local util = require("DMC5_PvPFix.util")
local G = require("DMC5_PvPFix.gamedata")

local P = {}

P.local_player = nil
P.local_addr = nil
P.known = {}            -- addr -> entry
P.last_refresh = -1
P.enemy_count = 0
P.enemy_seen_at = -100
P.remote_count = 0

local TD = {}
local function td(name)
    if TD[name] == nil then
        local ok, t = pcall(sdk.find_type_definition, name)
        TD[name] = (ok and t) or false
    end
    return TD[name] or nil
end

function P.types()
    return {
        character = td("app.character.Character"),
        player = td("app.Player"),
        enemy = td("app.Enemy"),
        hit_controller = td("app.HitController"),
        attack_data = td("app.AttackUserData"),
        shell = td("app.Shell"),
        game_object = td("via.GameObject"),
    }
end

---------------------------------------------------------------------------
-- Classification of a single character object.
---------------------------------------------------------------------------
local function net_type(obj)
    return util.u32(util.get(obj, "NetworkType"))
end

local function net_attr(obj)
    local status = util.get(obj, "NetworkAttribute")
    if status == nil then return nil end
    -- app.NetworkStatus`1<...> stores the flags in `bit`
    if type(status) == "number" then return util.u32(status) end
    return util.u32(util.get(status, "bit"))
end

function P.player_id(obj)
    local id = util.get(obj, "<playerID>k__BackingField")
    if type(id) ~= "number" then id = util.call(obj, "get_playerID") end
    if type(id) ~= "number" then id = util.get(obj, "playerID") end
    if type(id) ~= "number" then
        local tn = util.type_name(obj)
        if tn:find("Nero") then id = 0
        elseif tn:find("Dante") then id = 1
        elseif tn:find("PlayerV$") or tn:find("PlayerV%f[^%w]") then id = 2
        elseif tn:find("Vergil") then id = 4 end
    end
    return id
end

-- Returns a fresh info table (cached per frame by callers when needed).
function P.classify(obj)
    local info = {
        obj = obj, addr = util.addr(obj),
        is_character = false, is_player = false, is_enemy = false,
        is_local = false, is_remote = false, is_doppel = false, is_servant = false,
        net_type = nil, net_attr = nil, name = nil, player_id = nil,
    }
    if obj == nil then return info end
    local t = P.types()
    info.is_character = util.is_a(obj, t.character or "app.character.Character")
    if not info.is_character then return info end

    info.is_player = util.is_a(obj, t.player or "app.Player")
    info.is_enemy = (t.enemy ~= nil) and util.is_a(obj, t.enemy) or false
    info.net_type = net_type(obj)
    info.net_attr = net_attr(obj)

    if info.net_attr ~= nil then
        info.is_doppel = util.has_mask(info.net_attr, G.NetAttr.Doppel)
        info.is_servant = util.has_mask(info.net_attr, G.NetAttr.Servant)
    end

    local lp = P.local_player
    info.is_local = (lp ~= nil and info.addr ~= nil and info.addr == P.local_addr)

    local puppet = info.net_type ~= nil and util.has_mask(info.net_type, G.NetType.Puppet)
    info.is_puppet = puppet
    if info.is_player then
        info.player_id = P.player_id(obj)
        -- A player that is not ours: a network puppet, or (if the network
        -- type cannot be read) any non-manual, non-doppel player.
        info.is_remote = not info.is_local and not info.is_doppel and
            (puppet or info.net_type == nil)
    elseif info.is_servant then
        info.is_remote = puppet
    end
    return info
end

---------------------------------------------------------------------------
-- Owner resolution: HitController / Shell / GameObject -> Character.
-- Accessors are discovered per type with reflection and cached.
---------------------------------------------------------------------------
local owner_accessors = {}  -- type full name -> list of {kind, name}

local function discover_owner_accessors(tdef)
    local t = P.types()
    local list = {}
    local cur = tdef
    local depth = 0
    while cur ~= nil and depth < 6 do
        local okf, fields = pcall(cur.get_fields, cur)
        if okf and fields then
            for _, f in ipairs(fields) do
                local oks, is_static = pcall(f.is_static, f)
                local okt, ft = pcall(f.get_type, f)
                if okt and ft and not (oks and is_static) then
                    if (t.character and util.td_is_a(ft, t.character)) then
                        list[#list + 1] = { kind = "field", name = f:get_name(), prio = 0 }
                    elseif (t.hit_controller and util.td_is_a(ft, t.hit_controller)) then
                        local fname = f:get_name()
                        if fname:lower():find("owner") or fname:lower():find("parent") then
                            list[#list + 1] = { kind = "field", name = fname, prio = 2 }
                        end
                    end
                end
            end
        end
        local okm, methods = pcall(cur.get_methods, cur)
        if okm and methods then
            for _, m in ipairs(methods) do
                local okn, mname = pcall(m.get_name, m)
                local okp, np = pcall(m.get_num_params, m)
                local okr, rt = pcall(m.get_return_type, m)
                local oks, is_static = pcall(m.is_static, m)
                if okn and okp and okr and np == 0 and rt and not (oks and is_static)
                    and mname:sub(1, 4) == "get_" and t.character and util.td_is_a(rt, t.character) then
                    list[#list + 1] = { kind = "method", name = mname, prio = 1 }
                end
            end
        end
        local okp, parent = pcall(cur.get_parent_type, cur)
        cur = okp and parent or nil
        depth = depth + 1
    end
    -- Drop accessors that clearly point at *another* character (last
    -- attacker, lock-on target...), rank owner-like names first.
    local filtered = {}
    for _, acc in ipairs(list) do
        local n = acc.name:lower()
        if not (n:find("target") or n:find("attack") or n:find("damage") or n:find("last")
                or n:find("enemy") or n:find("lock") or n:find("catch") or n:find("hit")) then
            local owner_like = n:find("owner") or n:find("parent") or n:find("cached")
                or n:find("master") or n:find("chara") or n:find("self")
            acc.rank = acc.prio * 10 + (owner_like and 0 or 5)
            filtered[#filtered + 1] = acc
        end
    end
    table.sort(filtered, function(a, b)
        if a.rank ~= b.rank then return a.rank < b.rank end
        return a.name < b.name
    end)
    return filtered
end

function P.owner_accessors_for(obj)
    local tdef = util.typedef(obj)
    if tdef == nil then return {} end
    local key = tdef:get_full_name()
    local list = owner_accessors[key]
    if list == nil then
        list = discover_owner_accessors(tdef)
        owner_accessors[key] = list
    end
    return list, key
end

local character_systype = nil
local function character_component(go)
    if go == nil then return nil end
    if character_systype == nil then
        local ok, t = pcall(sdk.typeof, "app.character.Character")
        character_systype = (ok and t) or false
    end
    if not character_systype then return nil end
    return util.call(go, "getComponent(System.Type)", character_systype)
end

-- Resolve the character that owns `obj` (Character, HitController, Shell...).
-- Cached per object address for a short time: hooks ask this a lot.
local owner_cache, owner_cache_frame = {}, -1
P.frame = 0

function P.owner_of(obj, depth)
    if obj == nil then return nil end
    depth = depth or 0
    local t = P.types()
    if t.character and util.is_a(obj, t.character) then return obj end
    if depth > 2 then return nil end

    local a = util.addr(obj)
    if depth == 0 and a ~= nil then
        if owner_cache_frame ~= P.frame then owner_cache, owner_cache_frame = {}, P.frame end
        local cached = owner_cache[a]
        if cached ~= nil then return cached or nil end
    end

    local result = nil
    if t.game_object and util.is_a(obj, t.game_object) then
        -- GameObject: its Character component.
        result = character_component(obj)
    else
        -- 1) Component on the character's own GameObject (most HitControllers).
        result = character_component(util.call(obj, "get_GameObject"))
        -- 2) Owner-like fields / getters (weapons, shells, familiars).
        if result == nil then
            for _, acc in ipairs(P.owner_accessors_for(obj)) do
                local v
                if acc.kind == "field" then v = util.get(obj, acc.name) else v = util.call(obj, acc.name) end
                if v ~= nil and util.addr(v) ~= a then
                    result = P.owner_of(v, depth + 1)
                    if result ~= nil then break end
                end
            end
        end
    end

    if depth == 0 and a ~= nil then owner_cache[a] = result or false end
    return result
end

---------------------------------------------------------------------------
-- Periodic refresh of the local player, remote players and enemy count.
---------------------------------------------------------------------------
local list_fields_cache = {}

local function collection_fields(host)
    local tdef = util.typedef(host)
    if tdef == nil then return {} end
    local key = tdef:get_full_name()
    if list_fields_cache[key] then return list_fields_cache[key] end
    local out = {}
    local cur = tdef
    while cur ~= nil do
        local okf, fields = pcall(cur.get_fields, cur)
        if okf and fields then
            for _, f in ipairs(fields) do
                local oks, is_static = pcall(f.is_static, f)
                local okt, ft = pcall(f.get_type, f)
                if okt and ft and not (oks and is_static) then
                    local okn, fname = pcall(ft.get_full_name, ft)
                    if okn and fname and (fname:find("List`1<", 1, true) or fname:find("[]", 1, true)) and
                        (fname:find("app.Player", 1, true) or fname:find("app.Enemy", 1, true) or
                         fname:find("app.character.Character", 1, true) or fname:find("CharacterPtrInfo", 1, true) or
                         fname:find("app.NetworkPlayer", 1, true)) then
                        out[#out + 1] = f:get_name()
                    end
                end
            end
        end
        local okp, parent = pcall(cur.get_parent_type, cur)
        cur = okp and parent or nil
    end
    list_fields_cache[key] = out
    return out
end

local function each_character_in(host, fn)
    if host == nil then return end
    for _, fname in ipairs(collection_fields(host)) do
        for _, item in ipairs(util.to_list(util.get(host, fname), 64)) do
            local c = item
            if not util.is_a(c, "app.character.Character") then
                c = util.get(item, "CharacterPtr") or util.get(item, "Object")
                if c ~= nil and util.is_a(c, "via.GameObject") then c = P.owner_of(c) end
            end
            if c ~= nil and util.is_a(c, "app.character.Character") then fn(c, fname) end
        end
    end
end

function P.note_character(obj, now)
    local a = util.addr(obj)
    if a == nil then return end
    local e = P.known[a]
    if e == nil then
        e = { obj = obj, first_seen = now }
        P.known[a] = e
    end
    e.obj = obj
    e.last_seen = now
end

function P.refresh(now, force)
    if not force and now - P.last_refresh < 0.25 then return end
    P.last_refresh = now

    local ok, pm = pcall(sdk.get_managed_singleton, "app.PlayerManager")
    pm = ok and pm or nil
    local lp = pm and (util.call(pm, "get_manualPlayer") or util.get(pm, "manualPlayer")) or nil
    P.local_player = lp
    P.local_addr = util.addr(lp)

    -- Collect players from managers.
    each_character_in(pm, function(c) P.note_character(c, now) end)
    local okn, ncm = pcall(sdk.get_managed_singleton, "app.NetworkCharacterManager")
    if okn and ncm ~= nil then each_character_in(ncm, function(c) P.note_character(c, now) end) end
    if lp ~= nil then P.note_character(lp, now) end

    -- Enemy count.
    local oke, em = pcall(sdk.get_managed_singleton, "app.EnemyManager")
    local enemies = 0
    if oke and em ~= nil then
        each_character_in(em, function(c)
            if util.is_a(c, "app.Enemy") then
                local dead = util.call(c, "get_isDead") or util.call(c, "isDead")
                if dead ~= true then enemies = enemies + 1 end
            end
        end)
    end
    P.enemy_count = enemies
    if enemies > 0 then P.enemy_seen_at = now end

    -- Drop stale entries and count remote players.
    local remote = 0
    for a, e in pairs(P.known) do
        if now - (e.last_seen or 0) > 5.0 then
            P.known[a] = nil
        else
            local info = P.classify(e.obj)
            e.info = info
            if info.is_player and info.is_remote then remote = remote + 1 end
        end
    end
    P.remote_count = remote
end

function P.enemies_present(now, grace)
    return P.enemy_count > 0 or (now - P.enemy_seen_at) < (grace or 1.5)
end

function P.note_enemy_activity(now)
    P.enemy_seen_at = now
end

function P.list()
    local out = {}
    for _, e in pairs(P.known) do
        if e.info ~= nil and e.info.is_character then out[#out + 1] = e.info end
    end
    table.sort(out, function(a, b) return (a.addr or 0) < (b.addr or 0) end)
    return out
end

-- Is the character in Devil Trigger? Different getters per class.
local dt_getters = {}
function P.in_devil_trigger(obj)
    local key = util.type_name(obj)
    local getter = dt_getters[key]
    if getter == nil then
        getter = false
        local tdef = util.typedef(obj)
        for _, name in ipairs({ "get_isDevil", "get_isDevilTrigger", "get_isTheDevilTrigger", "isDevilTrigger" }) do
            local okm, m = pcall(tdef.get_method, tdef, name)
            if okm and m ~= nil then getter = name break end
        end
        dt_getters[key] = getter
    end
    if not getter then return false end
    return util.call(obj, getter) == true
end

-- Ground / air status for the damage conversion table.
local ground_getters = {}
function P.is_airborne(obj)
    local key = util.type_name(obj)
    local getter = ground_getters[key]
    if getter == nil then
        getter = false
        local tdef = util.typedef(obj)
        for _, name in ipairs({ "get_isGround", "get_IsGround", "isGround", "checkGround" }) do
            local okm, m = pcall(tdef.get_method, tdef, name)
            if okm and m ~= nil then
                local okp, np = pcall(m.get_num_params, m)
                if okp and np == 0 then getter = name break end
            end
        end
        ground_getters[key] = getter
    end
    if not getter then return false end
    local g = util.call(obj, getter)
    if g == nil then return false end
    return g == false
end

return P
