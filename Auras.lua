-- Auras: reads the player's buffs and weapon enchants. Out of combat only, and never while the client hides aura data
-- (Forever: in dungeons and battlegrounds auras can be secret even out of combat). While unreadable the last good read
-- is kept and `readable` is false, so reminders freeze instead of turning into false alarms.
local addonName, ns = ...
local log = ns.Logger("Auras")
local L = ns.L

local A = {
    readable = false,  -- the last attempt could read auras
    list = {},         -- { name, icon, count, duration, expires, spellId, source } from the last good read
    byName = {},       -- [name] = aura (first one)
    byId = {},         -- [spellId] = aura
    readAt = 0,        -- GetTime() of the last good read
    settleUntil = 0,   -- after a loading screen auras can read empty for a moment: no "lost" alerts until then
    weapon = {},       -- [16|17] = { equipped, isWeapon, has, expires, charges, enchantId, duration }
    why = L["not read yet"],
}
ns.Auras = A

local Value, Num = ns.Value, ns.Num

local function ReadOne(i)
    if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
        local ok, a = pcall(C_UnitAuras.GetAuraDataByIndex, "player", i, "HELPFUL")
        if not ok then return false, "GetAuraDataByIndex failed: " .. tostring(a) end
        if type(a) ~= "table" then return nil end
        return {
            name = Value(a.name), icon = Value(a.icon), count = Num(a.applications) or 0,
            duration = Num(a.duration) or 0, expires = Num(a.expirationTime) or 0,
            spellId = Num(a.spellId), source = Value(a.sourceUnit), secret = Value(a.name) == nil,
        }
    elseif UnitAura then
        local ok, name, icon, count, _, duration, expires, source, _, _, spellId = pcall(UnitAura, "player", i, "HELPFUL")
        if not ok then return false, "UnitAura failed: " .. tostring(name) end
        if name == nil then return nil end
        return { name = Value(name), icon = Value(icon), count = Num(count) or 0, duration = Num(duration) or 0,
            expires = Num(expires) or 0, spellId = Num(spellId), source = Value(source), secret = Value(name) == nil }
    end
    return false, "no aura API"
end

local lastSignature
-- Returns true when a fresh read was taken.
function A.Read(reason)
    if ns.AurasSecret() then
        A.readable, A.why = false, L["the game hides buffs from addons here"]
        return false
    end
    if ns.InCombat() then
        A.readable, A.why = false, L["in combat"]
        return false
    end
    local list, byName, byId = {}, {}, {}
    for i = 1, 60 do
        local a, err = ReadOne(i)
        if a == false then
            A.readable, A.why = false, err
            log.warn("Aura read stopped: %s", tostring(err))
            return false
        end
        if not a then break end
        if a.secret then
            A.readable, A.why = false, L["aura data is secret here"]
            return false
        end
        list[#list + 1] = a
        if a.name and not byName[a.name] then byName[a.name] = a end
        if a.spellId then byId[a.spellId] = a end
    end
    A.list, A.byName, A.byId = list, byName, byId
    A.readable, A.readAt, A.why = true, GetTime(), "ok"

    -- Log the buff list whenever it changes (names and ids are how camp/new Forever buffs get identified later).
    local parts = {}
    for _, a in ipairs(list) do
        parts[#parts + 1] = ("%s#%s%s%s"):format(a.name or "?", tostring(a.spellId),
            a.count > 1 and ("x" .. a.count) or "",
            a.expires > 0 and ("(" .. ns.Short(a.expires - GetTime()) .. "/" .. ns.Short(a.duration) .. ")") or "")
    end
    local sig = table.concat(parts, ", ")
    local plain = sig:gsub("%b()", "")
    if plain ~= lastSignature then
        lastSignature = plain
        log.debug("Buffs (%s, %d): %s", tostring(reason), #list, sig)
    end
    return true
end

---------------------------------------------------------------------------
-- Weapon enchants (poisons, oils, stones, shaman imbues)
---------------------------------------------------------------------------
local function IsWeapon(itemID)
    if not itemID then return false end
    local get = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    if not get then return true end
    local ok, _, _, _, equipLoc, _, classID = pcall(get, itemID)
    if not ok then return true end
    if classID ~= nil then return classID == 2 end
    return equipLoc ~= "INVTYPE_SHIELD" and equipLoc ~= "INVTYPE_HOLDABLE"
end

function A.ReadWeapons()
    if not GetWeaponEnchantInfo then return end
    local ok, hasMH, mhMs, mhCharges, mhId, hasOH, ohMs, ohCharges, ohId = pcall(GetWeaponEnchantInfo)
    if not ok then
        log.warn("GetWeaponEnchantInfo failed: %s", tostring(hasMH))
        return
    end
    local now = GetTime()
    local function Fill(slot, has, ms, charges, id)
        local w = A.weapon[slot] or {}
        A.weapon[slot] = w
        local item = Num(ns.Read(GetInventoryItemID, "player", slot))
        w.equipped, w.isWeapon, w.item = item ~= nil, IsWeapon(item), item
        -- hidden from addons right now (Forever can do that in instances): keep the last read, don't guess "none"
        if has ~= nil and Value(has) == nil then
            if not w.unknown then log.info("Weapon slot %d enchant can't be read right now: keeping the last state", slot) end
            w.unknown = true
            return
        end
        w.unknown = nil
        has, ms = Value(has), Num(ms)
        local was = w.has
        w.has = has == true or has == 1
        w.charges, w.enchantId = Num(charges) or 0, Num(id)
        if w.has and ms then
            local left = ms / 1000
            w.expires = now + left
            if not was or not w.duration or left > w.duration + 5 then w.duration = left end
        else
            w.expires, w.duration = 0, nil
        end
        if was ~= w.has then
            log.debug("Weapon slot %d enchant: %s (id %s, %s left, %d charges)", slot, tostring(w.has),
                tostring(w.enchantId), ms and ns.Short(ms / 1000) or "-", w.charges)
        end
    end
    Fill(16, hasMH, mhMs, mhCharges, mhId)
    Fill(17, hasOH, ohMs, ohCharges, ohId)
end

---------------------------------------------------------------------------
-- Lookups used by the rules
---------------------------------------------------------------------------
-- First aura matching an entry (by id or name). ownOnly: only your own casts count.
function A.FindEntry(entry)
    for _, a in ipairs(A.list) do
        local spell = (a.spellId and entry.idSet[a.spellId]) or (a.name and entry.names[a.name])
        if spell and (not entry.ownOnly or a.source == nil or a.source == "player" or a.source == "pet") then
            return a, spell
        end
    end
end

function A.FindSpell(spell)
    for _, a in ipairs(A.list) do
        if (a.spellId and spell.idSet and spell.idSet[a.spellId]) or (a.name and a.name == spell.localName) then
            return a
        end
    end
end

---------------------------------------------------------------------------
-- Other group members' buffs (read on demand; same secret/combat rules as yours)
---------------------------------------------------------------------------
-- Returns the list of buffs on `unit`, or nil when they can't be read.
function A.ReadUnit(unit)
    if unit == "player" then return A.readable and A.list or nil end
    if ns.AurasSecret() or ns.InCombat() then return nil end
    local list = {}
    for i = 1, 40 do
        local name, icon, count, duration, expires, spellId, source
        if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
            local ok, a = pcall(C_UnitAuras.GetAuraDataByIndex, unit, i, "HELPFUL")
            if not ok then return nil end
            if type(a) ~= "table" then break end
            name, icon, count, duration, expires, spellId, source = Value(a.name), Value(a.icon), Num(a.applications),
                Num(a.duration), Num(a.expirationTime), Num(a.spellId), Value(a.sourceUnit)
            if a.name ~= nil and name == nil then return nil end   -- secret
        elseif UnitAura then
            local ok, n, ic, c, _, d, e, src, _, _, id = pcall(UnitAura, unit, i, "HELPFUL")
            if not ok then return nil end
            if n == nil then break end
            name, icon, count, duration, expires, spellId, source = Value(n), Value(ic), Num(c), Num(d), Num(e), Num(id), Value(src)
            if name == nil then return nil end
        else
            return nil
        end
        list[#list + 1] = { name = name, icon = icon, count = count or 0, duration = duration or 0, expires = expires or 0,
            spellId = spellId, source = source }
    end
    return list
end

-- The entry's buff on `unit` (anyone's cast counts on others), or nil; second value false when unreadable.
function A.FindEntryOn(entry, unit)
    if unit == "player" then return A.FindEntry(entry), A.readable end
    local list = A.ReadUnit(unit)
    if not list then return nil, false end
    for _, a in ipairs(list) do
        local spell = (a.spellId and entry.idSet[a.spellId]) or (a.name and entry.names[a.name])
        if spell then return a, true end
    end
    return nil, true
end

-- Any of these buffs (names set or spell ids) on `unit`?
function A.UnitHasAny(unit, names, ids)
    local list = unit == "player" and A.list or A.ReadUnit(unit)
    if not list then return false end
    local idSet = {}
    for _, id in ipairs(ids or {}) do idSet[id] = true end
    for _, a in ipairs(list) do
        if (a.spellId and idSet[a.spellId]) or (a.name and names[a.name]) then return true end
    end
    return false
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local function Changed(reason)
    ns.Debounce("auraRead", 0.15, function()
        A.Read(reason)
        A.ReadWeapons()
        ns.Fire("REEVALUATE", reason)
    end)
end
A.Changed = Changed

ns.On("UNIT_AURA", function(_, unit)
    if unit == "player" then Changed("aura")
    elseif type(unit) == "string" and (unit:match("^party%d$") or unit:match("^raid%d+$")) then
        ns.Debounce("groupAura", 0.15, function() ns.Fire("REEVALUATE", "groupAura") end)
    end
end)
ns.On("UNIT_INVENTORY_CHANGED", function(_, unit) if unit == "player" then Changed("inventory") end end)
ns.On("PLAYER_EQUIPMENT_CHANGED", function() Changed("equipment") end)
ns.On("PLAYER_ENTERING_WORLD", function(_, isLogin, isReload)
    A.settleUntil = GetTime() + 4
    log.info("Entering world (login %s, reload %s), auras secret here: %s", tostring(isLogin), tostring(isReload),
        tostring(ns.AurasSecret()))
    ns.After(1, "enterWorldRead", function() Changed("enterWorld") end)
end)
ns.On("ZONE_CHANGED_NEW_AREA", function() Changed("zone") end)
ns.Listen("COMBAT", function(inCombat) if not inCombat then Changed("combatEnded") end end)

---------------------------------------------------------------------------
-- /syb auras
---------------------------------------------------------------------------
ns.Listen("DUMP_AURAS", function()
    A.Read("dump")
    A.ReadWeapons()
    if not A.readable then
        ns.Print(L["Can't read buffs right now (%s). Showing the last good read from %s ago."], A.why,
            ns.Short(GetTime() - A.readAt))
    end
    ns.Print(L["%d buffs:"], #A.list)
    local now = GetTime()
    for _, a in ipairs(A.list) do
        print((L["  %s  id %s%s  %s  from %s"]):format(a.name or "?", tostring(a.spellId),
            a.count > 1 and ("  x" .. a.count) or "",
            a.expires > 0 and (L["%s of %s"]):format(ns.Clock(a.expires - now), ns.Clock(a.duration)) or L["no duration"],
            tostring(a.source)))
    end
    for _, slot in ipairs({ 16, 17 }) do
        local w = A.weapon[slot]
        if w and w.equipped then
            print((slot == 16 and L["  Main hand: %s"] or L["  Off hand: %s"]):format(
                w.has and ((L["enchant %s, %s left%s"]):format(tostring(w.enchantId), ns.Clock(w.expires - now),
                    w.charges > 0 and (L[", %d charges"]):format(w.charges) or "")) or L["no temporary enchant"]))
        end
    end
end)
