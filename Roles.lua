-- Roles: works out by itself who in the group tanks, who heals and who deals damage, and who uses mana. Nothing to
-- set: it keeps gathering evidence while you are grouped and picks the strongest.
--
-- Evidence, per group member:
--   * talents   inspected out of combat, again and again until everyone in range is known; cached per character
--               (12 h). Class + talent tree -> role (table below). Retail-style spec ids when the client has them.
--   * gear      a shield in the off hand (warrior, paladin): leans tank
--   * fights    who the enemies attack and who holds aggro (seconds, fading after each fight); heals cast on others
--   * now       Bear Form / Dire Bear Form / Righteous Fury / Defensive Stance on them; the game's assigned role
--   * group     last resort: the only warrior, the only class that can heal
-- Scores (highest wins): assigned role or raid Main Tank mark 90, talents 80, feral talents + bear form or aggro 78, tank form now 75,
-- tanked in fights 70, healed others 70, feral talents alone 50, shield 40, only warrior 30, only healer class 25.
-- The top scorer tanks; anyone else scoring 70 or more tanks too (raids often have two or more tanks).
local addonName, ns = ...
local log = ns.Logger("Roles")
local L = ns.L
local D = ns.Data

local Roles = { evidence = {} }   -- [guid] = { heals, tanked }
ns.Roles = Roles

-- Class + talent tree index -> role. "FERAL" = tank or damage, decided by what the druid does.
local TREE_ROLE = {
    WARRIOR = { "DAMAGER", "DAMAGER", "TANK" },
    PALADIN = { "HEALER", "TANK", "DAMAGER" },
    PRIEST  = { "HEALER", "HEALER", "DAMAGER" },
    DRUID   = { "DAMAGER", "FERAL", "HEALER" },
    SHAMAN  = { "DAMAGER", "DAMAGER", "HEALER" },
    MAGE    = { "DAMAGER", "DAMAGER", "DAMAGER" },
    WARLOCK = { "DAMAGER", "DAMAGER", "DAMAGER" },
    ROGUE   = { "DAMAGER", "DAMAGER", "DAMAGER" },
    HUNTER  = { "DAMAGER", "DAMAGER", "DAMAGER" },
}
-- Retail spec ids -> role: the last resort, when the client's GetSpecializationInfoByID/GetSpecializationRoleByID say nothing.
local SPEC_ROLE = {
    [71] = "DAMAGER", [72] = "DAMAGER", [73] = "TANK", [65] = "HEALER", [66] = "TANK", [70] = "DAMAGER",
    [256] = "HEALER", [257] = "HEALER", [258] = "DAMAGER", [102] = "DAMAGER", [103] = "DAMAGER", [104] = "TANK",
    [105] = "HEALER", [262] = "DAMAGER", [263] = "DAMAGER", [264] = "HEALER",
}
local HEAL_CLASSES = { PRIEST = true, PALADIN = true, DRUID = true, SHAMAN = true }
local TANK_AURAS = { 5487, 9634, 25780, 71 }   -- Bear Form, Dire Bear Form, Righteous Fury, Defensive Stance
local TANK_AURA_NAMES = { "Bear Form", "Dire Bear Form", "Righteous Fury", "Defensive Stance" }
local HEALS = {}
for _, n in ipairs({ "Lesser Heal", "Heal", "Greater Heal", "Flash Heal", "Renew", "Prayer of Healing", "Power Word: Shield",
    "Holy Light", "Flash of Light", "Healing Touch", "Regrowth", "Rejuvenation", "Tranquility", "Swiftmend",
    "Healing Wave", "Lesser Healing Wave", "Chain Heal" }) do HEALS[n] = true end
local HEAL_IDS = { 2050, 2054, 2060, 2061, 139, 596, 17, 635, 19750, 5185, 8936, 774, 740, 18562, 331, 8004, 1064 }

local INSPECT_EVERY = 2          -- seconds between inspect attempts while grouped
local INSPECT_TTL = 12 * 3600    -- re-inspect after this long (respecs)

local function GUID(unit) return ns.Read(UnitGUID, unit) end
local function Name(unit) local ok, n = pcall(UnitName, unit) return ok and ns.Value(n) or nil end
local function ClassOf(unit) local ok, _, t = pcall(UnitClass, unit) return ok and ns.Value(t) or nil end
local function Cache() ns.char.roles = ns.char.roles or {} return ns.char.roles end
local function Ev(guid)
    local e = Roles.evidence[guid]
    if not e then e = { heals = 0, tanked = 0 } Roles.evidence[guid] = e end
    return e
end

-- Group members including you: "player", then party1-4 (or raid1-40).
function Roles.Members()
    local units = { "player" }
    if ns.Yes(IsInRaid) then
        for i = 1, 40 do
            local u = "raid" .. i
            if ns.Yes(UnitExists, u) and not ns.Yes(UnitIsUnit, u, "player") then units[#units + 1] = u end
        end
    elseif ns.Yes(IsInGroup) then
        for i = 1, 4 do
            local u = "party" .. i
            if ns.Yes(UnitExists, u) then units[#units + 1] = u end
        end
    end
    return units
end

---------------------------------------------------------------------------
-- Talents and gear
---------------------------------------------------------------------------
-- Points per tree; handles (name, icon, points, ...) and (id, name, desc, icon, points, ...).
local function TreePoints(isInspect)
    if not GetTalentTabInfo then return nil end
    local n = (GetNumTalentTabs and ns.Num(ns.Read(GetNumTalentTabs, isInspect))) or 3
    local out, total = {}, 0
    for tab = 1, math.min(n, 4) do
        local ok, a, b, c, d, e = pcall(GetTalentTabInfo, tab, isInspect)
        if not ok then return nil end
        local points = ns.Num((type(a) == "number" and type(b) == "string") and e or c) or 0
        out[tab] = points
        total = total + points
    end
    return total > 0 and out or nil
end

local function RoleFromTrees(class, points)
    local roles = TREE_ROLE[class or ""]
    if not roles or not points then return nil end
    local best, tab = -1, nil
    for t, p in pairs(points) do if p > best then best, tab = p, t end end
    if not tab or best <= 0 then return nil end
    return roles[tab], (L["%d points in tree %d"]):format(best, tab)
end

-- Specs. WoW Forever's talent window is retail's (Blizzard_PlayerSpells): no talent tabs (GetTalentTabInfo) and no
-- global GetSpecialization, so until 0.3.1 nobody was ever inspected and your own talents read as nothing. Specs
-- come from C_SpecializationInfo (you) and GetInspectSpecialization (others), as VuhDo does on Forever.
local function SpecAPI(name)
    local SI = C_SpecializationInfo
    return (SI and type(SI[name]) == "function" and SI[name]) or (type(_G[name]) == "function" and _G[name]) or nil
end

-- Spec id -> role ("FERAL" for a druid's Feral spec: tank or damage, decided by what the druid does), "spec <name>".
local function SpecRoleOf(specID, class)
    specID = ns.Num(specID)
    if not specID or specID == 0 then return nil end
    local name, role
    if GetSpecializationInfoByID then
        local ok, _, n, _, _, r = pcall(GetSpecializationInfoByID, specID)
        if ok then name, role = ns.Value(n), ns.Value(r) end
    end
    local why = (L["spec %s"]):format(tostring(name or specID))
    if class == "DRUID" and name and name:find("Feral") then return "FERAL", why end
    -- the client's own answer first (Forever may use its own spec ids), the retail table last
    if role ~= "TANK" and role ~= "HEALER" and role ~= "DAMAGER" then
        role = GetSpecializationRoleByID and ns.Read(GetSpecializationRoleByID, specID)
    end
    if role ~= "TANK" and role ~= "HEALER" and role ~= "DAMAGER" then role = SPEC_ROLE[specID] end
    if role ~= "TANK" and role ~= "HEALER" and role ~= "DAMAGER" then return nil end
    return role, why
end

-- Your own spec: role, why, spec id, spec name.
local function OwnSpec()
    local getSpec, getInfo = SpecAPI("GetSpecialization"), SpecAPI("GetSpecializationInfo")
    if not (getSpec and getInfo) then return nil end
    local index = ns.Num(ns.Read(getSpec))
    if not index or index == 0 then return nil end
    local ok, id, name, _, _, role = pcall(getInfo, index)
    if not ok then return nil end
    id, name, role = ns.Num(id), ns.Value(name), ns.Value(role)
    local r, why = SpecRoleOf(id, ClassOf("player"))
    if not r and (role == "TANK" or role == "HEALER" or role == "DAMAGER") then r, why = role, (L["spec %s"]):format(tostring(name)) end
    return r, why, id, name
end

local function HasShield(unit)
    local id = GetInventoryItemID and ns.Num(ns.Read(GetInventoryItemID, unit, 17))
    if not id then return false end
    local get = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    if not get then return false end
    local ok, _, _, _, equipLoc, _, classID, subclassID = pcall(get, id)
    return ok and (ns.Value(equipLoc) == "INVTYPE_SHIELD" or (ns.Num(classID) == 4 and ns.Num(subclassID) == 6))
end

---------------------------------------------------------------------------
-- The inspect loop: keeps going while grouped until every member is known (and again after INSPECT_TTL)
---------------------------------------------------------------------------
local current = nil
local function NeedsInspect(unit)
    local guid = GUID(unit)
    if not guid then return false end
    local c = Cache()[guid]
    if not c then return true end
    if time() - (c.at or 0) > INSPECT_TTL then return true end
    local level = ns.Num(ns.Read(UnitLevel, unit))
    return level ~= nil and c.level ~= nil and level ~= c.level   -- levelled up: more talent points
end

local function InspectTick()
    if current and GetTime() - current.at > 5 then
        log.debug("Inspect of %s got no answer; will retry", tostring(current.name))
        current = nil
    end
    if current or not ns.Yes(IsInGroup) or ns.InCombat() then return end
    if not (NotifyInspect and (GetInspectSpecialization or GetTalentTabInfo)) then
        if not Roles.noInspectLogged then
            Roles.noInspectLogged = true
            log.warn("Can't inspect on this client (NotifyInspect %s, GetInspectSpecialization %s, GetTalentTabInfo %s): roles come from what's seen",
                type(NotifyInspect), type(GetInspectSpecialization), type(GetTalentTabInfo))
        end
        return
    end
    if InspectFrame and InspectFrame.IsShown and InspectFrame:IsShown() then return end   -- you are inspecting someone
    for _, unit in ipairs(Roles.Members()) do
        -- CanInspect/CheckInteractDistance may answer nil or a secret value: only a plain "no" skips the member
        if unit ~= "player" and NeedsInspect(unit) and ns.Yes(UnitIsConnected, unit)
            and (not CanInspect or ns.Read(CanInspect, unit) ~= false)
            and (not CheckInteractDistance or ns.Read(CheckInteractDistance, unit, 1) ~= false) then
            current = { unit = unit, guid = GUID(unit), name = Name(unit), at = GetTime() }
            local ok = pcall(NotifyInspect, unit)
            log.debug("Inspecting %s (%s): %s", tostring(current.name), unit, ok and "sent" or "failed")
            if not ok then current = nil end
            return
        end
    end
end

local function OnInspectReady(_, guid)
    if not current or current.guid ~= guid then return end
    local unit = current.unit
    current = nil
    local class = ClassOf(unit)
    local role, why
    local specID = GetInspectSpecialization and ns.Num(ns.Read(GetInspectSpecialization, unit))
    if specID and specID > 0 then role, why = SpecRoleOf(specID, class) end
    local spec = role ~= nil
    if not role and GetTalentTabInfo then role, why = RoleFromTrees(class, TreePoints(true)) end
    if not role then log.debug("Inspect of %s: spec %s, no role from it", tostring(Name(unit)), tostring(specID)) end
    local entry = { name = Name(unit), class = class, role = role, why = why, spec = spec, shield = HasShield(unit), at = time(),
        level = ns.Num(ns.Read(UnitLevel, unit)) }
    Cache()[guid] = entry
    log.info("Inspected %s (%s): %s%s", tostring(entry.name), tostring(class), tostring(role or "no talents"),
        (why and (" (" .. why .. ")") or "") .. (entry.shield and ", shield" or ""))
    if ClearInspectPlayer then pcall(ClearInspectPlayer) end
    ns.Rules.Refresh("inspect")
end

---------------------------------------------------------------------------
-- Fights: who the enemies attack, who holds aggro, who heals others
---------------------------------------------------------------------------
local function WatchFight()
    if not ns.Yes(IsInGroup) then return end
    local members = Roles.Members()
    local inCombat = false
    for _, u in ipairs(members) do if ns.Yes(UnitAffectingCombat, u) then inCombat = true break end end
    if not inCombat then return end
    -- holding aggro on anything
    for _, u in ipairs(members) do
        if UnitThreatSituation and ns.Num(ns.Read(UnitThreatSituation, u)) == 3 then
            local guid = GUID(u)
            if guid then Ev(guid).tanked = Ev(guid).tanked + 1 end
        end
    end
    -- being attacked: enemies (nameplates) targeting a member
    if C_NamePlate and C_NamePlate.GetNamePlates then
        local ok, plates = pcall(C_NamePlate.GetNamePlates)
        for _, p in ipairs(ok and plates or {}) do
            local unit = p.namePlateUnitToken or (p.UnitFrame and p.UnitFrame.unit)
            if unit and ns.Yes(UnitCanAttack, "player", unit) and ns.Yes(UnitAffectingCombat, unit) then
                for _, m in ipairs(members) do
                    if ns.Yes(UnitIsUnit, unit .. "target", m) then
                        local guid = GUID(m)
                        if guid then Ev(guid).tanked = Ev(guid).tanked + 0.5 end
                    end
                end
            end
        end
    end
end

local healNames
local function IsHeal(spellID)
    if not healNames then
        healNames = {}
        for n in pairs(HEALS) do healNames[n] = true end
        for _, id in ipairs(HEAL_IDS) do
            local n = C_Spell and C_Spell.GetSpellName and ns.Read(C_Spell.GetSpellName, id)
            if n then healNames[n] = true end
        end
    end
    local name = spellID and C_Spell and C_Spell.GetSpellName and ns.Read(C_Spell.GetSpellName, spellID)
    return name ~= nil and healNames[name] == true
end

local function OnCast(_, unit, _, spellID)
    if type(unit) ~= "string" or not (unit == "player" or unit:match("^party%d$") or unit:match("^raid%d+$")) then return end
    spellID = ns.Num(spellID)
    if not spellID or not IsHeal(spellID) then return end
    local guid = GUID(unit)
    if not guid then return end
    local e = Ev(guid)
    e.heals = e.heals + 1
    if e.heals == 3 then log.info("%s heals the group (3 heals seen)", tostring(Name(unit))) end
end

---------------------------------------------------------------------------
-- Scores and roles
---------------------------------------------------------------------------
local tankAuraNames
local function HasTankAura(unit)
    if not tankAuraNames then
        tankAuraNames = {}
        for _, n in ipairs(TANK_AURA_NAMES) do tankAuraNames[n] = true end
        for _, id in ipairs(TANK_AURAS) do
            local n = C_Spell and C_Spell.GetSpellName and ns.Read(C_Spell.GetSpellName, id)
            if n then tankAuraNames[n] = true end
        end
    end
    return ns.Auras.UnitHasAny(unit, tankAuraNames, TANK_AURAS)
end

-- Talent role for a member: yours read directly, others from the inspect cache.
local function TalentRole(unit)
    if unit == "player" then
        local role, why = OwnSpec()
        if role then return role, (L["your %s"]):format(why) end
        local r, why = RoleFromTrees(ClassOf("player"), TreePoints(false))
        return r, why and (L["your talents: %s"]):format(why)
    end
    local c = Cache()[GUID(unit) or ""]
    if c and c.role then
        local why = c.why or "?"
        return c.role, (c.spec or why:find("^spec ")) and why or L["talents: %s"]:format(why), c
    end
    return nil, nil, c
end

-- { tank = score, tankWhy, healer = score, healerWhy } for one member.
local function Scores(unit)
    local guid = GUID(unit)
    local class = ClassOf(unit)
    local e = guid and Roles.evidence[guid] or { heals = 0, tanked = 0 }
    local s = { tank = 0, healer = 0 }
    local function Tank(score, why) if score > s.tank then s.tank, s.tankWhy = score, why end end
    local function Heal(score, why) if score > s.healer then s.healer, s.healerWhy = score, why end end
    local assigned = UnitGroupRolesAssigned and ns.Read(UnitGroupRolesAssigned, unit)
    if assigned == "TANK" then Tank(90, L["the group's assigned role"]) end
    if GetPartyAssignment and ns.Read(GetPartyAssignment, "MAINTANK", unit) then Tank(90, L["marked Main Tank in the raid"]) end
    if assigned == "HEALER" then Heal(90, L["the group's assigned role"]) end
    local role, why, cached = TalentRole(unit)
    local form = HasTankAura(unit)
    if role == "TANK" then Tank(80, why) end
    if role == "HEALER" then Heal(80, why) end
    if role == "FERAL" then
        if form or e.tanked >= 5 then Tank(78, why .. (form and L[", in Bear Form"] or L[", holds aggro"])) else Tank(50, why) end
    end
    if form then Tank(75, L["Bear Form, Righteous Fury or Defensive Stance"]) end
    if e.tanked >= 8 then Tank(70, (L["enemies were on them for %d s in recent fights"]):format(math.floor(e.tanked))) end
    if e.heals >= 3 then Heal(70, (L["cast %d heals"]):format(math.floor(e.heals))) end
    local shield = (unit == "player" and HasShield("player")) or (cached and cached.shield)
    if shield and (class == "WARRIOR" or class == "PALADIN") then Tank(40, L["a shield equipped"]) end
    -- someone whose talents say damage/heal isn't the tank, whatever else is seen (a mage pulling aggro)
    if (role == "DAMAGER" or role == "HEALER") and s.tank < 80 then s.tank = math.min(s.tank, 20) end
    return s
end
Roles.Scores = Scores

-- A second (third...) tank needs a strong sign of its own: assigned role, tank talents, a tank form or stance, or
-- enemies on them in fights. The best-scoring member is the tank on weaker signs too (a shield, the only warrior).
local EXTRA_TANK = 70

-- Everyone's role: { [unit] = { role, why } }, the main tank unit, and every tank (main tank first). Raids often
-- have more than one tank: each of them gets Thorns.
function Roles.Assign()
    local members = Roles.Members()
    local out, bestTank, bestScore = {}, nil, 0
    local scores = {}
    for _, u in ipairs(members) do
        scores[u] = Scores(u)
        if scores[u].tank > bestScore then bestTank, bestScore = u, scores[u].tank end
    end
    -- group makeup, when nothing better is known
    if not bestTank and #members > 1 then
        local warriors = {}
        for _, u in ipairs(members) do if ClassOf(u) == "WARRIOR" then warriors[#warriors + 1] = u end end
        if #warriors == 1 then
            bestTank, bestScore = warriors[1], 30
            scores[warriors[1]].tank, scores[warriors[1]].tankWhy = 30, L["the only warrior in the group"]
        end
    end
    local tanks, isTank = {}, {}
    if bestTank then tanks[1], isTank[bestTank] = bestTank, true end
    for _, u in ipairs(members) do
        if not isTank[u] and scores[u].tank >= EXTRA_TANK then tanks[#tanks + 1], isTank[u] = u, true end
    end
    table.sort(tanks, function(a, b)
        if a == bestTank or b == bestTank then return a == bestTank end
        if scores[a].tank ~= scores[b].tank then return scores[a].tank > scores[b].tank end
        return tostring(Name(a)) < tostring(Name(b))
    end)
    local healCapable = {}
    for _, u in ipairs(members) do if HEAL_CLASSES[ClassOf(u) or ""] and not isTank[u] then healCapable[#healCapable + 1] = u end end
    for _, u in ipairs(members) do
        local s = scores[u]
        if isTank[u] then out[u] = { role = "TANK", why = s.tankWhy, score = s.tank }
        elseif s.healer >= 50 then out[u] = { role = "HEALER", why = s.healerWhy, score = s.healer }
        elseif #healCapable == 1 and healCapable[1] == u and #members > 2 then out[u] = { role = "HEALER", why = L["the only class here that can heal"], score = 25 }
        else out[u] = { role = "DAMAGER", why = nil, score = 0 } end
    end
    if #members == 1 then out.player = { role = "TANK", why = L["solo"], score = 100 }; bestTank = "player"; tanks = { "player" } end
    return out, bestTank, tanks
end

-- The group's main tank: unit, name, reason. nil when there is no signal at all yet. Solo: you.
function Roles.Tank()
    local roles, tank = Roles.Assign()
    if not tank then return nil end
    return tank, Name(tank), roles[tank] and roles[tank].why, roles[tank] and roles[tank].score
end

-- Every tank: { { unit, name, why }, ... }, main tank first. Empty when there is no signal yet.
function Roles.Tanks()
    local roles, _, tanks = Roles.Assign()
    local out = {}
    for _, u in ipairs(tanks) do out[#out + 1] = { unit = u, name = Name(u), why = roles[u] and roles[u].why } end
    return out
end

function Roles.IsHealer(unit)
    local roles = Roles.Assign()
    for u, r in pairs(roles) do if r.role == "HEALER" and ns.Yes(UnitIsUnit, u, unit) then return true end end
    return false
end

local function UsesMana(unit)
    local class = ClassOf(unit)
    if class then return D.MANA_CLASSES[class] == true end
    return ns.Num(ns.Read(UnitPowerType, unit)) == 0
end
Roles.UsesMana = UsesMana

-- Does `unit` want a buff with this target rule? ("tank" | "mana" | "all"). `tanks` is Roles.Tanks(), when the
-- caller already has it.
function Roles.Wants(rule, unit, tanks)
    if rule == "all" then return true end
    if rule == "mana" then return UsesMana(unit) end
    if rule == "tank" then
        for _, t in ipairs(tanks or Roles.Tanks()) do
            if t.unit == unit or ns.Yes(UnitIsUnit, unit, t.unit) then return true end
        end
        return false
    end
    return unit == "player"
end

-- Lines for /syb status, /syb roles and the options window.
function Roles.Describe()
    local members = Roles.Members()
    if #members == 1 then return L["Solo: you are your own tank"] end
    local roles = Roles.Assign()
    local parts, unknown = {}, 0
    for _, u in ipairs(members) do
        local r = roles[u]
        local label = r.role == "TANK" and L["tank"] or r.role == "HEALER" and L["healer"] or L["damage"]
        parts[#parts + 1] = ("%s %s%s"):format(tostring(Name(u)), label, r.why and (" (" .. r.why .. ")") or "")
        if u ~= "player" and NeedsInspect(u) then unknown = unknown + 1 end
    end
    local text = (L["Roles: %s"]):format(table.concat(parts, "; "))
    if unknown > 0 then text = text .. (L[" (%d not inspected yet; it keeps trying when they're in range)"]):format(unknown) end
    return text
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local lastSummary
ns.On("GROUP_ROSTER_UPDATE", function()
    if not ns.Yes(IsInGroup) then wipe(Roles.evidence) end
    ns.Rules.Refresh("roster")
end)
ns.On("PLAYER_REGEN_ENABLED", function()
    -- older fights count less
    for _, e in pairs(Roles.evidence) do e.tanked = e.tanked * 0.8; e.heals = e.heals * 0.9 end
end)
ns.On("INSPECT_READY", OnInspectReady)
ns.On("UNIT_SPELLCAST_SUCCEEDED", OnCast)
-- Once per session: which talent API this client has, and what your own spec reads as (for the log).
ns.Listen("LOGIN", function()
    ns.After(3, "talentApi", function()
        local role, why, id, name = OwnSpec()
        local trees = TreePoints(false)
        log.info("Talent API: C_SpecializationInfo %s, GetInspectSpecialization %s, GetTalentTabInfo %s, NotifyInspect %s; your spec %s (%s) -> %s%s",
            type(C_SpecializationInfo), type(GetInspectSpecialization), type(GetTalentTabInfo), type(NotifyInspect),
            tostring(name), tostring(id), tostring(role or "no role"),
            trees and (", talent tabs " .. table.concat(trees, "/")) or "")
    end)
end)
ns.Listen("LOADED", function()
    C_Timer.NewTicker(1, function() ns.SafeCall("WatchFight", WatchFight) end)
    C_Timer.NewTicker(INSPECT_EVERY, function() ns.SafeCall("InspectTick", InspectTick) end)
    -- forget cached talents of characters not seen for a week
    local cutoff = time() - 7 * 86400
    for guid, c in pairs(Cache()) do if (c.at or 0) < cutoff then Cache()[guid] = nil end end
end)
ns.Listen("REMINDERS", function()
    if not ns.Yes(IsInGroup) then return end
    local now = Roles.Describe()
    if now ~= lastSummary then
        lastSummary = now
        log.info("%s", now)
    end
end)
