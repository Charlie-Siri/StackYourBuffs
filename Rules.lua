-- Rules: turns auras + bags into reminders, and fires the one-time alerts on state changes.
--
-- Each reminder has a state:
--   soon     early warning: the icon appears quietly with a timer
--   final    final warning: sound + chat (+ center text for the bedroll and food), once per buff application
--   missing  the buff is gone (and you can fix it, or you asked to be told anyway)
--   low      bedroll below 3/3 stacks
-- "Lost" (a buff fell off) is detected when a buff present at one evaluation is still absent a second later (a loading
-- screen or zone change can read empty for a moment), and never while auras can't be read. Losses while dead are
-- summed up in one line after you are back.
local addonName, ns = ...
local log = ns.Logger("Rules")
local L = ns.L
local D = ns.Data

local R = {
    reminders = {},  -- current main-row records, sorted
    asks = {},       -- current ask-row records
    snoozed = {},    -- [key] = GetTime() until which the reminder is hidden
    hidden = {},     -- [key] = true: hidden until the buff is back
    frozen = false,  -- auras unreadable: reminders kept as they were
    frozenWhy = nil,
}
ns.Rules = R

local SEVERITY = { soon = 1, low = 1, final = 2, missing = 3 }
R.SEVERITY = SEVERITY

---------------------------------------------------------------------------
-- Spell knowledge
---------------------------------------------------------------------------
local function KnowsId(id)
    if IsPlayerSpell and ns.Read(IsPlayerSpell, id) then return true end
    if C_SpellBook and C_SpellBook.IsSpellKnown and ns.Read(C_SpellBook.IsSpellKnown, id) then return true end
    if IsSpellKnown and ns.Read(IsSpellKnown, id) then return true end
    return false
end

-- Recompute which options are known and the highest known rank (cast by id so the best rank is used).
function R.RefreshKnown()
    local known = {}
    for _, entry in ipairs(D.ENTRIES) do
        for _, spell in ipairs(entry.options or {}) do
            spell.castId = nil
            for i = #spell.ids, 1, -1 do
                if KnowsId(spell.ids[i]) then spell.castId = spell.ids[i] break end
            end
            if not spell.castId and C_Spell and C_Spell.GetSpellInfo then
                -- fallback: the name, when it resolves to a spell you know (ranks unknown to Data.lua)
                local ok, info = pcall(C_Spell.GetSpellInfo, spell.localName or spell.name)
                local id = ok and type(info) == "table" and ns.Num(info.spellID)
                if id and KnowsId(id) then spell.castId = id end
            end
            spell.known = spell.castId ~= nil
            if spell.known then known[#known + 1] = ("%s(%d)"):format(spell.name, spell.castId) end
        end
    end
    log.info("Known buff spells: %s", #known > 0 and table.concat(known, ", ") or "none")
end

local function SpellIcon(spell)
    local get = C_Spell and C_Spell.GetSpellTexture or GetSpellTexture
    if not get then return 134400 end
    local ok, tex = pcall(get, spell.castId or (spell.ids and spell.ids[1]))
    return ok and ns.Value(tex) or 134400
end
R.SpellIcon = SpellIcon

function R.Enabled(key, default)
    local v = ns.char.families[key]
    if v == nil then return default and true or false end
    return v
end

local function EntryApplies(entry, class)
    if entry.class and entry.class ~= class then return false end
    if entry.notClass and entry.notClass[class] then return false end
    return true
end
R.EntryApplies = EntryApplies

-- The option the reminder casts: your last cast/chosen one when known, else the first known (travel ones never).
function R.Preferred(entry)
    local want = ns.char.prefer[entry.key]
    local first
    for _, spell in ipairs(entry.options or {}) do
        if spell.known and not spell.travel then
            if spell.name == want then return spell end
            first = first or spell
        end
    end
    return first
end

---------------------------------------------------------------------------
-- Context
---------------------------------------------------------------------------
local function Context()
    local ctx = { now = GetTime(), class = ns.PlayerClass(), level = ns.PlayerLevel(), maxLevel = ns.MaxLevel() }
    ctx.dead = ns.Yes(UnitIsDeadOrGhost, "player")
    ctx.taxi = ns.Yes(UnitOnTaxi, "player")
    ctx.resting = ns.Yes(IsResting)
    ctx.mounted = ns.Yes(IsMounted)
    ctx.combat = ns.InCombat()
    local ok, inside, kind = pcall(IsInInstance)
    ctx.instance = ok and ns.Value(inside) == true and ns.Value(kind) or nil
    ctx.pvp = ctx.instance == "pvp" or ctx.instance == "arena"
    ctx.settling = ctx.now < ns.Auras.settleUntil
    return ctx
end

-- Your role for the flask and the healer oil: "HEALER", "CASTER", "TANK" or "PHYSICAL", and why. Forever's specs
-- don't tell (every druid reads as plain "Druid"), and a druid may tank dungeons and heal raids, so the gear you
-- wear right now decides first: in Classic +healing gear adds only to healing, +spell damage gear to both, so
-- healing well above spell damage is healing gear. Then the group roles (heals cast, assigned role, tanking).
local lastRole
local function SpellBonuses()
    local heal = GetSpellBonusHealing and ns.Num(ns.Read(GetSpellBonusHealing)) or 0
    local dmg = 0
    if GetSpellBonusDamage then
        for school = 2, 7 do dmg = math.max(dmg, ns.Num(ns.Read(GetSpellBonusDamage, school)) or 0) end
    end
    return heal, dmg
end
local function OwnRole(ctx)
    if ctx.role then return ctx.role, ctx.roleWhy end
    local heal, dmg = SpellBonuses()
    local role, why
    if heal >= 150 and heal >= dmg * 1.5 then
        role, why = "HEALER", (L["healing gear: +%d healing, +%d spell damage"]):format(heal, dmg)
    elseif ns.Roles.IsHealer("player") then
        role, why = "HEALER", L["healing in this group"]
    else
        for _, t in ipairs(ns.Yes(IsInGroup) and ns.Roles.Tanks() or {}) do
            if t.unit == "player" or ns.Yes(UnitIsUnit, t.unit, "player") then role, why = "TANK", L["tanking in this group"] end
        end
        if not role and (dmg >= 150 or ctx.class == "MAGE" or ctx.class == "WARLOCK") then
            role, why = "CASTER", (L["+%d spell damage"]):format(dmg)
        end
        if not role then role, why = "PHYSICAL", (L["+%d healing, +%d spell damage"]):format(heal, dmg) end
    end
    ctx.role, ctx.roleWhy = role, why
    if role ~= lastRole then
        lastRole = role
        log.info("Your role for flasks and oils: %s (%s)", role, why)
    end
    return role, why
end
R.OwnRole = function() return OwnRole(Context()) end

local function ItemIcon(item)
    local get = (C_Item and C_Item.GetItemIconByID) or GetItemIcon
    local ok, icon = pcall(get, item)
    return ok and ns.Value(icon) or nil
end

-- Warning windows (seconds) for a buff of `duration`.
local function Windows(kind, duration)
    local s = ns.db.settings
    if kind == "bedroll" then
        local final = math.max(3, s.bedrollFinal) * 60   -- never less than 3 min
        return math.max(final, s.bedrollLead * 60), final
    elseif kind == "food" then
        local lead, final = s.foodLead * 60, s.foodFinal * 60
        if duration and duration > 0 then lead, final = math.min(lead, duration * 0.3), math.min(final, duration * 0.15) end
        return lead, final
    end
    local lead, final = s.buffLead * 60, s.buffFinal * 60
    if duration and duration > 0 then lead, final = math.min(lead, duration * 0.25), math.min(final, duration * 0.1) end
    return lead, final
end
R.Windows = Windows

local function Stage(remaining, lead, final)
    if remaining <= final then return "final" end
    if remaining <= lead then return "soon" end
end

---------------------------------------------------------------------------
-- Per-kind evaluation: returns record or nil, plus `present` (the buff is on you) for loss detection
---------------------------------------------------------------------------
local Eval = {}

function Eval.spell(entry, ctx)
    local anyKnown = false
    for _, spell in ipairs(entry.options) do if spell.known then anyKnown = true break end end
    if not anyKnown then return nil, nil end
    local aura, spell = ns.Auras.FindEntry(entry)
    local cast = (spell and spell.known and not spell.travel and spell) or R.Preferred(entry)
    if aura then
        if entry.permanent or aura.expires <= 0 then return nil, true end
        local remaining = aura.expires - ctx.now
        local lead, final = Windows("spell", aura.duration)
        local state = Stage(remaining, lead, final)
        if not state then return nil, true end
        return { state = state, remaining = remaining, duration = aura.duration, icon = aura.icon or SpellIcon(cast or spell),
            buffName = aura.name, cast = cast }, true
    end
    if not cast then return nil, false end
    return { state = "missing", icon = SpellIcon(cast), buffName = cast.localName, cast = cast }, false
end

function Eval.imbue(entry, ctx)
    local cast = R.Preferred(entry)
    if not cast then return nil, nil end
    local w = ns.Auras.weapon[entry.slot]
    if not (w and w.equipped and w.isWeapon) then return nil, nil end
    if w.has then
        local remaining = w.expires - ctx.now
        local lead, final = Windows("spell", w.duration)
        local state = Stage(remaining, lead, final)
        if not state then return nil, true end
        return { state = state, remaining = remaining, duration = w.duration, icon = SpellIcon(cast), buffName = cast.localName,
            cast = cast }, true
    end
    return { state = "missing", icon = SpellIcon(cast), buffName = cast.localName, cast = cast }, false
end

-- Oils and stones that fit the weapon in `slot`, best first for you: healers Mana Oil, casters Wizard Oil, everyone
-- else a stone of the right kind (Sharpening Stone on edged weapons, Weightstone on blunt ones), then any oil.
local function WeaponItems(slot, ctx)
    local W = D.WEAPON_ITEMS
    local w = ns.Auras.weapon[slot]
    local get = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    local sub
    if w and w.item and get then
        local ok, _, _, _, _, _, _, subclass = pcall(get, w.item)
        sub = ok and ns.Num(subclass) or nil
    end
    if sub and D.NO_BUFF_WEAPONS[sub] then return {} end
    local stones = {}
    if not sub or not D.BLUNT_WEAPONS[sub] then for _, n in ipairs(W.sharp) do stones[#stones + 1] = n end end
    if not sub or not D.SHARP_WEAPONS[sub] then for _, n in ipairs(W.blunt) do stones[#stones + 1] = n end end
    local healer = OwnRole(ctx) == "HEALER"
    local caster = D.CASTER_CLASSES[ctx.class] or healer
    local oils = healer and W.healOils or W.spellOils
    local out = {}
    local function Add(list) for _, n in ipairs(list) do out[#out + 1] = n end end
    if caster then Add(oils); Add(stones) else Add(stones); Add(oils) end
    Add(W.otherOils)
    return out
end
R.WeaponItems = WeaponItems

function Eval.poison(entry, ctx)
    local w = ns.Auras.weapon[entry.slot]
    if not (w and w.equipped and w.isWeapon) then return nil, nil end
    if w.unknown then return nil, nil end   -- can't be read right now: no guess either way
    local items = entry.weaponItem and WeaponItems(entry.slot, ctx) or entry.items
    if #items == 0 then return nil, nil end  -- a wand or a fishing pole: nothing to put on it
    local item, itemName, count = ns.Bags.FindByName(items)
    local icon = item and ItemIcon(item) or 136242
    local use = item and { item = item, name = itemName, count = count, slot = entry.slot }
    -- healers: Mana Oil gives mana back. When the best you have is another oil (or none), say what to bring.
    local betterOil = entry.weaponItem and OwnRole(ctx) == "HEALER"
        and not (item and ns.Bags.IsKind(item, "Mana Oil")) and D.HEALER_OIL or nil
    if w.has then
        local remaining = w.expires - ctx.now
        local lead, final = Windows("spell", w.duration)
        local state = Stage(remaining, lead, final)
        if not state and w.charges > 0 and w.charges <= 5 then state = "final" end
        if not state then return nil, true end
        return { state = state, remaining = remaining, duration = w.duration, icon = icon, buffName = entry.label,
            use = use, charges = w.charges, betterOil = betterOil }, true
    end
    if not use then
        -- nothing in the bags to fix it with: quiet, except a healer in a raid (nothing to click, it says what to bring)
        if betterOil and ctx.instance == "raid" then
            return { state = "missing", icon = ItemIcon(betterOil.item) or icon, buffName = entry.label,
                betterOil = betterOil }, false
        end
        return nil, false
    end
    return { state = "missing", icon = icon, buffName = entry.label, use = use, betterOil = betterOil }, false
end

-- The flask for your raid role: the best one in your bags (and how many), and the one you should drink.
local function FlaskPick(ctx)
    local list = D.FLASK_FOR[OwnRole(ctx)] or D.FLASK_FOR.PHYSICAL
    local want = D.FLASKS[list[1]]
    for _, k in ipairs(list) do
        local f = D.FLASKS[k]
        local n = ns.Bags.Count(f.item)
        if n > 0 then return f, n, want end
    end
    return nil, 0, want
end

-- Any flask on you, inside raid instances only. Missing: DRINK (the best one in your bags) or NO FLASK (none).
function Eval.flask(entry, ctx)
    if ctx.instance ~= "raid" then return nil, nil end
    local f, count, want = FlaskPick(ctx)
    local use = f and { item = f.item, name = ns.Bags.names[f.item] or f.name, count = count, what = f.what }
    local icon = ItemIcon((f or want).item) or 134821
    local aura = ns.Auras.FindEntry(entry)
    if aura then
        if aura.expires <= 0 then return nil, true end
        local remaining = aura.expires - ctx.now
        local lead, final = Windows("spell", aura.duration)
        local state = Stage(remaining, lead, final)
        if not state then return nil, true end
        return { state = state, remaining = remaining, duration = aura.duration, icon = aura.icon or icon,
            buffName = aura.name, use = use, want = want, role = ctx.role }, true
    end
    return { state = "missing", icon = icon, buffName = entry.label, use = use, want = want, role = ctx.role }, false
end

-- Is this trinket one with no stats? Your own /syb trinket marks first (true or false), then D.NO_STAT_TRINKETS.
local function NoStatTrinket(id)
    local mark = ns.db.settings.trinkets[id]
    if mark ~= nil then return mark, D.NO_STAT_TRINKETS[id] end
    return D.NO_STAT_TRINKETS[id] ~= nil, D.NO_STAT_TRINKETS[id]
end
R.NoStatTrinket = NoStatTrinket

-- The trinket's name: the item cache, else the equipped item's link (it carries the name even before the cache has
-- the item), else D.NO_STAT_TRINKETS.
local function TrinketName(id, known, slot)
    local get = (C_Item and C_Item.GetItemNameByID) or GetItemInfo
    local name = ns.Read(get, id)
    if not name and slot then
        local link = ns.Read(GetInventoryItemLink, "player", slot)
        name = type(link) == "string" and link:match("%[(.-)%]") or nil
    end
    return name or (known and known.name) or (L["item %d"]):format(id)
end
R.TrinketName = TrinketName

-- A trinket with no stats in either trinket slot, inside raid instances only: SWAP (nothing to click: the trinket
-- to put on instead is yours to pick). Equipment, not auras, so it reads fine while buffs are hidden. Returns
-- (nil, true) when in a raid with real trinkets on, and never "present" while wearing one (so swapping one on isn't
-- reported as a buff that fell off).
function Eval.trinket(entry, ctx)
    if ctx.instance ~= "raid" then return nil, nil end
    local found = {}
    for _, slot in ipairs({ 13, 14 }) do
        local id = ns.Num(ns.Read(GetInventoryItemID, "player", slot))
        local noStats, known = false, nil
        if id then noStats, known = NoStatTrinket(id) end
        if noStats then
            found[#found + 1] = { slot = slot, item = id, name = TrinketName(id, known, slot), what = known and known.what,
                icon = ns.Read(GetInventoryItemTexture, "player", slot) or ItemIcon(id) }
        end
    end
    if #found == 0 then return nil, true end
    local names, ids = {}, {}
    for _, t in ipairs(found) do names[#names + 1] = t.name; ids[#ids + 1] = t.item end
    return { state = "missing", icon = found[1].icon or 134400, buffName = table.concat(names, L[" and "]),
        trinkets = found, sig = table.concat(ids, "+") }, nil
end

function Eval.food(entry, ctx)
    local s = ns.db.settings
    if ctx.maxLevel and not s.foodAtMaxLevel then return nil, nil end
    local best = ns.Bags.foods[1]
    local use = best and { item = best.itemID, name = best.name, count = best.count, xp = best.xp }
    local aura = ns.Auras.FindSpell(D.WELL_FED)
    if aura then
        if aura.expires <= 0 then return nil, true end
        local remaining = aura.expires - ctx.now
        local lead, final = Windows("food", aura.duration)
        local state = Stage(remaining, lead, final)
        if not state then return nil, true end
        return { state = state, remaining = remaining, duration = aura.duration, icon = aura.icon or D.WELL_FED.icon,
            buffName = aura.name, use = use }, true
    end
    if ns.Auras.FindSpell(D.EATING) then return nil, false end   -- eating: Well Fed lands after 10 s
    if not use and not s.noFoodWarning then return nil, false end
    return { state = "missing", icon = (best and best.icon) or D.WELL_FED.icon, buffName = D.WELL_FED.localName,
        use = use }, false
end

function Eval.bedroll(entry, ctx)
    if ctx.maxLevel then return nil, nil end
    local B = D.BEDROLL
    local have = ns.Bags.Count(B.item) > 0
    local aura = ns.Auras.byId[B.buff] or ns.Auras.byName[B.localName or B.buffName]
    local cooldown = have and ns.Bags.Cooldown(B.item) or 0
    local use = have and { item = B.item, name = ns.Bags.names[B.item] or entry.label, cooldown = cooldown }
    if aura then
        local stacks = math.max(1, math.min(B.maxStacks, aura.count))
        local remaining = aura.expires > 0 and (aura.expires - ctx.now) or B.duration
        local lead, final = Windows("bedroll", aura.duration)
        local state = Stage(remaining, lead, final)
        -- on the bag (resting) the stacks are coming in: no "low" nagging, and no early warning in town either
        if state == "soon" and ctx.resting then state = nil end
        if not state and stacks < B.maxStacks and not ctx.resting and have and cooldown == 0 then state = "low" end
        if not state then return nil, true end
        return { state = state, remaining = remaining, duration = aura.duration > 0 and aura.duration or B.duration,
            stacks = stacks, icon = B.icon, buffName = aura.name or B.buffName, use = use }, true
    end
    if not have or cooldown > 0 then return nil, false end
    return { state = "missing", icon = B.icon, buffName = B.localName or B.buffName, use = use }, false
end

-- A buff from an item you keep in your bags (Elemental Attractor): reminded only while you have the item.
function Eval.itembuff(entry, ctx)
    local have = ns.Bags.Count(entry.item) > 0
    local cooldown = have and ns.Bags.Cooldown(entry.item) or 0
    local icon = (C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(entry.item)) or entry.icon
    local use = have and { item = entry.item, name = ns.Bags.names[entry.item] or entry.label, cooldown = cooldown }
    local aura = ns.Auras.FindEntry(entry)
    if aura then
        if aura.expires <= 0 then return nil, true end
        local remaining = aura.expires - ctx.now
        local lead, final = Windows("spell", aura.duration)
        local state = Stage(remaining, lead, final)
        if not state then return nil, true end
        return { state = state, remaining = remaining, duration = aura.duration, icon = icon, buffName = entry.label,
            auraName = aura.name, use = use }, true
    end
    if not have then return nil, false end
    return { state = "missing", icon = icon, buffName = entry.label, use = use }, false
end

-- Town rules: XP buffs wait until you leave (except the bedroll's final warning); short buffs, item buffs and weapon
-- oils, stones and poisons don't nag in town (inns and cities, i.e. resting). Instances and the open world: all of them.
local function Suppressed(entry, rec, ctx)
    local s = ns.db.settings
    if ctx.resting then
        if (entry.kind == "food" or entry.kind == "bedroll") and s.hideXPInTowns then
            return not (entry.kind == "bedroll" and rec.state == "final")
        end
        if entry.short and s.hideShortInTowns then return true end
        if entry.kind == "itembuff" then return true end   -- nothing to collect in town: remind once you're out
        -- oils, stones and poisons last 30 min: none of them in inns and cities, they show once you head out
        if entry.kind == "poison" then return true end
    end
    return false
end

---------------------------------------------------------------------------
-- Transitions: one-time alerts
---------------------------------------------------------------------------
local present = {}       -- [key] = true/false at the last readable evaluation
local lostSince = {}     -- [key] = GetTime() the buff was first seen missing
local finalAlerted = {}  -- [key] = expiry time the final warning was given for
local lastState = {}     -- [key] = state at the last evaluation
local presentState = {}  -- [key] = state at the last evaluation the buff was on you (soon/final = it was running out)
local foodAlertAt = 0
local deathLosses = nil  -- list while dead/just revived
local wasDead = false
local loginSummaryDone = false
local otherLostShown = {} -- [auraName] = GetTime() lost (icon mode shows it for 2 min)

local function Label(entry, rec)
    local label = (rec and rec.buffName) or entry.label
    if rec and rec.unit and rec.unit ~= "player" and rec.who then label = (L["%s on %s"]):format(label, rec.who) end
    return label
end

local function Fix(entry, rec)
    if rec.cast then return L["click the icon to cast it"] end
    if rec.use and entry.kind == "food" then
        return (L["click the icon to eat %s%s"]):format(rec.use.name, rec.use.xp and L[" (+5% XP)"] or "")
    end
    if rec.use and entry.kind == "bedroll" then return L["click the icon to unroll the bag and lie on it for a minute"] end
    if rec.use and entry.kind == "itembuff" then return (L["click the icon to use the %s"]):format(entry.label) end
    if rec.use and entry.kind == "flask" then return (L["click the icon to drink %s"]):format(rec.use.name) end
    if rec.use then return (L["click the icon to apply %s"]):format(rec.use.name) end
    return nil
end

local EARLY_DETAIL = L[" (dispelled, cancelled or replaced)"]
local function Announce(kind, text, big, r, g, b)
    local s = ns.db.settings
    if s.chat then ns.Print(text) else log.info("Alert (chat off): %s", text) end
    if big then
        local headline = ns.StripColors(text):match("^(.-%.)%s") or ns.StripColors(text)
        local from, to = headline:find(EARLY_DETAIL, 1, true)
        if from then headline = headline:sub(1, from - 1) .. headline:sub(to + 1) end
        ns.BigText(headline, r, g, b)
    end
    ns.Sound(kind)
end

local function OnLost(entry, rec, ctx, info)
    ns.char.stats.lost = (ns.char.stats.lost or 0) + 1
    local name = info.name
    if deathLosses then
        deathLosses[#deathLosses + 1] = name
        return
    end
    log.info("Lost: %s %s (%s)", name, info.expired and "ran out" or "fell off early", entry and entry.key or "other")
    if entry and R.snoozed[entry.key] and R.snoozed[entry.key] > ctx.now then return end
    local fix = rec and entry and Fix(entry, rec)
    local text = (info.expired and L["|cffff5555%s ran out.|r%s"] or L["|cffff5555%s fell off early (dispelled, cancelled or replaced).|r%s"]):format(name, fix and (" " .. fix:gsub("^%l", string.upper) .. ".") or "")
    local big = entry ~= nil
    Announce("lost", text, big, 1, 0.3, 0.3)
    if entry and entry.kind == "food" then foodAlertAt = ctx.now end
end

function R.FinalWarning(entry, key, rec, ctx, estimated)
    if not rec.remaining then return end
    local expiry = math.floor(ctx.now + rec.remaining)
    if finalAlerted[key] and math.abs(finalAlerted[key] - expiry) <= 5 then return end
    finalAlerted[key] = expiry
    ns.char.stats.warned = (ns.char.stats.warned or 0) + 1
    if (R.snoozed[key] and R.snoozed[key] > ctx.now) or R.hidden[key] then return end
    local fix = not estimated and Fix(entry, rec)
    local what = rec.charges and rec.charges > 0 and rec.charges <= 5 and
        (L["%s has %d charges left"]):format(Label(entry, rec), rec.charges) or
        (estimated and L["%s ends in about %s"] or L["%s ends in %s"]):format(Label(entry, rec), ns.Clock(rec.remaining))
    local big = entry.kind == "bedroll" or entry.kind == "food"
    log.info("Final warning: %s%s", what, estimated and " (estimated: buffs unreadable here)" or "")
    Announce("final", ("|cffffd100%s.|r%s"):format(what, fix and (" " .. fix:gsub("^%l", string.upper) .. ".") or ""),
        big, 1, 0.82, 0)
end

local function Transitions(entry, key, rec, isPresent, ctx, readable, suppressed)
    local state = rec and rec.state
    if not readable then
        -- buffs unreadable here: only the final warning, estimated from the last good read
        if state == "final" and not suppressed then R.FinalWarning(entry, key, rec, ctx, true) end
        return
    end
    if isPresent == nil then return end
    -- loss detection, confirmed one second later
    if present[key] and isPresent == false then
        if not ctx.settling then lostSince[key] = lostSince[key] or ctx.now end
    end
    if isPresent then lostSince[key] = nil end
    if lostSince[key] and isPresent == false and ctx.now - lostSince[key] >= 1 then
        local wasExpiring = presentState[key] == "final" or presentState[key] == "soon"
        lostSince[key] = nil
        present[key] = false
        OnLost(entry, rec, ctx, { name = Label(entry, rec), expired = wasExpiring })
    elseif not lostSince[key] then
        present[key] = isPresent
    end

    -- final warning, once per application (a refreshed buff gets a new expiry, so a new warning later)
    if state == "final" and not suppressed then R.FinalWarning(entry, key, rec, ctx, false) end
    -- food in the bags but not Well Fed: tell once (again after 5 min; a "Well Fed ran out" line covers the loss)
    if entry.kind == "food" then
        local ready = state == "missing" and rec.use ~= nil and not suppressed
        local was = lastState[key] == "missing" and R.foodReadyBefore
        if ready and not was and not lostSince[key] and ctx.now - foodAlertAt > 300 and not deathLosses then
            foodAlertAt = ctx.now
            if not (R.snoozed[key] and R.snoozed[key] > ctx.now) and not R.hidden[key] then
                Announce("food", (L["|cff88ff88You have %s%s but no Well Fed.|r Click the food icon to eat it."]):format(
                    rec.use.name, rec.use.xp and L[" (+5% kill XP)"] or ""), false)
            end
        end
        R.foodReadyBefore = ready
    end
    lastState[key] = state
    if isPresent then presentState[key] = state or "fine" end
end

---------------------------------------------------------------------------
-- Other long buffs (camp objects, elixirs, world buffs...): watched by name
---------------------------------------------------------------------------
local function MatchedByEntry(a)
    for _, entry in ipairs(D.ENTRIES) do
        if entry.names and ((a.spellId and entry.idSet[a.spellId]) or (a.name and entry.names[a.name])) then return true end
    end
    if a.name == D.WELL_FED.localName or (a.spellId and D.WELL_FED.idSet[a.spellId]) then return true end
    if a.spellId == D.BEDROLL.buff or a.name == D.BEDROLL.localName then return true end
    return false
end

local function WatchMode(name)
    return ns.char.watch[name] or ns.db.settings.watchOthers
end
R.WatchMode = WatchMode

local function EvaluateOthers(ctx, readable, out)
    local s = ns.db.settings
    local onNow = {}
    if readable then
        for _, a in ipairs(ns.Auras.list) do
            if a.name and a.duration >= s.watchMinMinutes * 60 and not MatchedByEntry(a) then
                onNow[a.name] = a
                local seen = ns.char.seen[a.name]
                if not seen then
                    seen = {}
                    ns.char.seen[a.name] = seen
                    log.info("New long buff seen: %s (id %s, %s)", a.name, tostring(a.spellId), ns.Clock(a.duration))
                end
                seen.icon, seen.duration, seen.spellId, seen.last = a.icon, a.duration, a.spellId, time()
            end
        end
    end
    for name, seen in pairs(ns.char.seen) do
        local mode = WatchMode(name)
        if mode ~= "off" then
            local key = "OTHER:" .. name
            local a = onNow[name]
            local rec
            if a and a.expires > 0 then
                local remaining = a.expires - ctx.now
                local final = math.min(60, a.duration * 0.1)
                local lead = mode == "icon" and math.min(s.buffLead * 60, a.duration * 0.25) or final
                local state = Stage(remaining, lead, final)
                if state then
                    rec = { state = state, remaining = remaining, expires = a.expires, duration = a.duration, icon = a.icon,
                        buffName = name }
                end
            end
            local pseudo = { key = key, kind = "other", label = name }
            if readable then
                local was = present[key]
                if was and not a and not ctx.settling then
                    lostSince[key] = lostSince[key] or ctx.now
                    if ctx.now - lostSince[key] >= 1 then
                        lostSince[key] = nil
                        present[key] = false
                        local expired = presentState[key] == "final" or presentState[key] == "soon"
                        if deathLosses then
                            deathLosses[#deathLosses + 1] = name
                        else
                            log.info("Lost (watched, %s): %s %s", mode, name, expired and "ran out" or "fell off early")
                            if s.chat then
                                ns.Print(expired and L["%s ran out."] or L["%s fell off early."], name)
                            end
                            otherLostShown[name] = ctx.now
                        end
                    end
                else
                    if a then lostSince[key] = nil end
                    if not lostSince[key] then present[key] = a ~= nil end
                end
                if rec and rec.state == "final" and lastState[key] ~= "final" and s.chat then
                    ns.Print(L["%s ends in %s."], name, ns.Clock(rec.remaining))
                end
                lastState[key] = rec and rec.state
                if a then presentState[key] = rec and rec.state or "fine" end
            end
            if mode == "icon" then
                if not rec and not a and otherLostShown[name] and ctx.now - otherLostShown[name] < 120 then
                    rec = { state = "missing", icon = seen.icon, buffName = name, lostAt = otherLostShown[name] }
                end
                if rec then
                    rec.key, rec.entry = key, pseudo
                    out[#out + 1] = rec
                end
            end
        end
    end
end

---------------------------------------------------------------------------
-- Party asks
---------------------------------------------------------------------------
local function GroupUnits()
    local units = {}
    local inRaid = ns.Yes(IsInRaid)
    local n = ns.Num(ns.Read(GetNumGroupMembers)) or 0
    if inRaid then
        for i = 1, n do units[#units + 1] = "raid" .. i end
    else
        for i = 1, math.max(0, n - 1) do units[#units + 1] = "party" .. i end
    end
    return units
end

local function EvaluateAsks(ctx, readable)
    local asks = {}
    local s = ns.db.settings
    if s.askMode == "off" or not readable or ctx.combat or ctx.pvp or not ns.Yes(IsInGroup) then return asks end
    local units = GroupUnits()
    for _, def in ipairs(D.ASK) do
        local entry = D.byKey[def.entry]
        if entry and R.Enabled(def.key, def.default) and def.provider ~= ctx.class
            and (not def.manaOnly or D.MANA_CLASSES[ctx.class]) then
            local aura = ns.Auras.FindEntry(entry)
            local remaining = aura and aura.expires > 0 and (aura.expires - ctx.now) or nil
            local lead = aura and Windows("spell", aura.duration)
            if not aura or (remaining and remaining <= lead) then
                -- best provider: right class and level, online, alive, visible; highest level first
                local best, bestLevel, bestRange
                for _, unit in ipairs(units) do
                    if not ns.Yes(UnitIsUnit, unit, "player") then
                        local ok, _, token = pcall(UnitClass, unit)
                        local level = ns.Num(ns.Read(UnitLevel, unit)) or 0
                        if ok and ns.Value(token) == def.provider and level >= def.minLevel
                            and ns.Yes(UnitIsConnected, unit) and not ns.Yes(UnitIsDeadOrGhost, unit) then
                            local okR, inRange = pcall(UnitInRange, unit)
                            inRange = okR and ns.Value(inRange) == true
                            if not best or (inRange and not bestRange) or (inRange == bestRange and level > bestLevel) then
                                best, bestLevel, bestRange = unit, level, inRange
                            end
                        end
                    end
                end
                if best then
                    local spellName = entry.options[1].localName or entry.options[1].name
                    local spellObj = entry.options[1]
                    if def.blessing then
                        local want = ns.char.prefer.ASK_BLESSING or D.BLESSING_FOR[ctx.class] or "Blessing of Might"
                        for _, sp in ipairs(entry.options) do
                            if sp.name == want then spellName, spellObj = sp.localName or sp.name, sp end
                        end
                    end
                    local okN, uname, realm = pcall(UnitName, best)
                    uname, realm = okN and ns.Value(uname), okN and ns.Value(realm)
                    asks[#asks + 1] = { key = def.key, def = def, unit = best, who = uname,
                        target = (realm and realm ~= "") and (uname .. "-" .. realm) or uname,
                        level = bestLevel, inRange = bestRange, spell = spellName,
                        icon = SpellIcon({ ids = spellObj.ids }), remaining = remaining }
                end
            end
        end
    end
    return asks
end

---------------------------------------------------------------------------
-- Group buffs: one reminder per buff, for everyone in the group it is for (Thorns: every tank; Arcane Intellect,
-- Divine Spirit: mana users; Mark of the Wild, Fortitude: everyone). You are in the list only if you want it too.
---------------------------------------------------------------------------
local function UnitName_(unit)
    local ok, n = pcall(UnitName, unit)
    return ok and ns.Value(n) or unit
end

local function CanBuff(unit)
    return ns.Yes(UnitIsConnected, unit) and not ns.Yes(UnitIsDeadOrGhost, unit)
        and (not UnitIsVisible or ns.Yes(UnitIsVisible, unit))
        -- UnitInRange can return a secret boolean (in groups, in combat): ns.Read turns that into nil = "maybe"
        and (not UnitInRange or ns.Read(UnitInRange, unit) ~= false)
end

-- Returns the reminder (or nil) and whether the buff is on you (nil when it isn't for you, so no loss alerts).
local function EvalGroup(entry, ctx)
    local cast = R.Preferred(entry)
    local roles = ns.Roles
    local assigned = roles.Assign()
    local tanks = entry.targets == "tank" and roles.Tanks() or nil
    local isTank = {}
    for _, t in ipairs(tanks or {}) do isTank[t.unit] = true end
    local selfWants = roles.Wants(entry.targets, "player", tanks)
    local needs, selfPresent = {}, nil
    if selfWants then
        local rec, present = Eval.spell(entry, ctx)
        selfPresent = present
        if rec then rec.unit, rec.who = "player", UnitName_("player") ; needs[#needs + 1] = rec end
    end
    if not cast then return needs[1], selfPresent end
    for _, unit in ipairs(roles.Members()) do
        if unit ~= "player" and roles.Wants(entry.targets, unit, tanks) and CanBuff(unit) then
            local aura, readable = ns.Auras.FindEntryOn(entry, unit)
            if readable then
                local state, remaining, duration
                if not aura then state = "missing"
                elseif aura.expires > 0 then
                    remaining = aura.expires - ctx.now
                    local lead, final = Windows("spell", aura.duration)
                    state = Stage(remaining, lead, final)
                    duration = aura.duration
                end
                if state then
                    needs[#needs + 1] = { state = state, remaining = remaining, duration = duration, unit = unit,
                        who = UnitName_(unit), cast = cast, icon = SpellIcon(cast), buffName = cast.localName }
                end
            end
        end
    end
    if #needs == 0 then return nil, selfPresent end
    -- most urgent first; tanks first among equals (the main tank first), then you
    table.sort(needs, function(a, b)
        local sa, sb = SEVERITY[a.state] or 0, SEVERITY[b.state] or 0
        if sa ~= sb then return sa > sb end
        local ta, tb = isTank[a.unit] or false, isTank[b.unit] or false
        if ta ~= tb then return ta end
        if ta and tanks[1] and (a.unit == tanks[1].unit) ~= (b.unit == tanks[1].unit) then return a.unit == tanks[1].unit end
        local ha = assigned[a.unit] and assigned[a.unit].role == "HEALER" or false
        local hb = assigned[b.unit] and assigned[b.unit].role == "HEALER" or false
        if entry.targets == "mana" and ha ~= hb then return ha end   -- mana buffs: healers first
        if (a.unit == "player") ~= (b.unit == "player") then return a.unit == "player" end
        return tostring(a.who) < tostring(b.who)
    end)
    local first = needs[1]
    first.targets = needs
    first.count = #needs
    if entry.targets == "tank" and tanks and #tanks > 0 then first.tanks = tanks end
    return first, selfPresent
end
R.EvalGroup = EvalGroup

local function GroupMode(entry, ctx)
    return entry.targets ~= nil and ns.db.settings.partyBuffs ~= false and ns.Yes(IsInGroup) and not ctx.pvp
end

---------------------------------------------------------------------------
-- Evaluate
---------------------------------------------------------------------------
local function Sort(a, b)
    local sa, sb = SEVERITY[a.state] or 0, SEVERITY[b.state] or 0
    if sa ~= sb then return sa > sb end
    local oa, ob = a.entry.order or 50, b.entry.order or 50
    if oa ~= ob then return oa < ob end
    return a.key < b.key
end

local lastSummary = ""
local oilTipShown = false   -- the healer oil tip: once per session
-- The no-stat trinket, checked in every state (it's equipment: readable even when buffs aren't). One loud warning
-- per trinket set: entering the raid with it on, or putting it on there. Snoozed or hidden: no icon, no warning.
local trinketWarned = nil
local function TrinketCheck(ctx, out)
    local entry = D.byKey.TRINKET
    if not entry or not R.Enabled(entry.key, entry.default) then trinketWarned = nil return end
    local rec, fine = Eval.trinket(entry, ctx)
    if fine then R.hidden[entry.key] = nil end
    if not rec then trinketWarned = nil return end
    rec.key, rec.entry = entry.key, entry
    if ctx.dead or ctx.taxi then return end
    if (R.snoozed[entry.key] and R.snoozed[entry.key] > ctx.now) or R.hidden[entry.key] then return end
    out[#out + 1] = rec
    if trinketWarned == rec.sig then return end
    trinketWarned = rec.sig
    local t = rec.trinkets[1]
    log.info("No-stat trinket in a raid: %s (%s)", rec.buffName, rec.sig)
    local text = (#rec.trinkets > 1 and L["|cffff5555%s give no stats.|r Swap them for raid trinkets before the pull.%s"]
        or L["|cffff5555%s gives no stats.|r Swap it for a raid trinket before the pull.%s"]):format(rec.buffName,
        (#rec.trinkets == 1 and t.what) and (L[" (It's for %s.)"]):format(t.what) or "")
    Announce("final", text, true, 1, 0.3, 0.3)
end
R.TrinketCheck = TrinketCheck

function R.Evaluate(reason)
    if not ns.db or not D.byKey then return end
    local ctx = Context()
    local A = ns.Auras
    if not A.readable and not ctx.combat then A.Read("evaluate") end
    local readable = A.readable

    -- death: losses are collected and summed up once you are back
    if ctx.dead then
        if not wasDead then
            wasDead = true
            deathLosses = {}
            log.info("Died: buff losses are summed up after you are back")
        end
    elseif wasDead and readable and not ctx.settling then
        wasDead = false
        ns.After(2.5, "deathSummary", function()
            local list = deathLosses or {}
            deathLosses = nil
            if #list > 0 then
                ns.Print(L["Lost on death: %s."], table.concat(list, ", "))
            else
                log.info("Back alive: no tracked buffs lost")
            end
            R.Refresh("deathSummary")
        end)
    end

    local out = {}
    if not readable and not ctx.combat then
        -- frozen: timers keep counting from the last good read (so the final warnings still come, marked as
        -- estimates); "missing" reminders stay as they were, dimmed; nothing new can be detected (Display shows why)
        R.frozen, R.frozenWhy = true, A.why
        local keep = {}
        for _, old in ipairs(R.reminders) do
            if old.state == "missing" and old.entry.kind ~= "other" and old.entry.kind ~= "trinket" then
                old.frozen = true
                keep[old.key] = old
            end
        end
        for _, entry in ipairs(D.ENTRIES) do
            if entry.kind ~= "trinket" and EntryApplies(entry, ctx.class) and R.Enabled(entry.key, entry.default) then
                local rec = Eval[entry.kind](entry, ctx)
                if rec and (rec.state == "soon" or rec.state == "final") then
                    rec.key, rec.entry, rec.frozen = entry.key, entry, true
                    rec.expires = ctx.now + rec.remaining
                    if rec.remaining <= 0 then rec.state = "missing" end
                    local suppressed = Suppressed(entry, rec, ctx)
                    Transitions(entry, entry.key, rec, nil, ctx, false, suppressed)
                    if not suppressed and not R.hidden[entry.key]
                        and not (R.snoozed[entry.key] and R.snoozed[entry.key] > ctx.now) then
                        out[#out + 1] = rec
                    end
                    keep[entry.key] = nil
                end
            end
        end
        for _, old in pairs(keep) do out[#out + 1] = old end
        TrinketCheck(ctx, out)
        table.sort(out, Sort)
        R.reminders, R.asks = out, {}
        ns.Fire("REMINDERS", R.reminders, R.asks, ctx)
        return
    end
    if ctx.combat then
        R.frozen, R.frozenWhy = true, L["in combat"]
        ns.Fire("REMINDERS", R.reminders, R.asks, ctx)
        return
    end
    R.frozen, R.frozenWhy = false, nil

    for _, entry in ipairs(D.ENTRIES) do
        if entry.kind ~= "trinket" and EntryApplies(entry, ctx.class) and R.Enabled(entry.key, entry.default) then
            local rec, isPresent
            if GroupMode(entry, ctx) then rec, isPresent = EvalGroup(entry, ctx)
            else rec, isPresent = Eval[entry.kind](entry, ctx) end
            local key = entry.key
            local suppressed = false
            if rec then
                rec.key, rec.entry = key, entry
                if rec.remaining then rec.expires = ctx.now + rec.remaining end
                suppressed = ctx.dead or ctx.taxi or ctx.pvp or Suppressed(entry, rec, ctx)
            end
            Transitions(entry, key, rec, isPresent, ctx, readable, suppressed)
            if rec and rec.betterOil and not suppressed and not oilTipShown then
                oilTipShown = true
                local o = rec.betterOil
                if rec.use then
                    ns.Print(L["Healer tip: %s (%s) does more for your mana than %s."], o.name, o.what, rec.use.name)
                else
                    ns.Print(L["Healer tip: no weapon oil in your bags. Bring %s (%s) to raids."], o.name, o.what)
                end
            end
            if rec then
                if isPresent and R.hidden[key] then R.hidden[key] = nil end
                local snoozed = R.snoozed[key] and R.snoozed[key] > ctx.now
                if not snoozed and not R.hidden[key] and not suppressed then out[#out + 1] = rec end
            elseif isPresent then
                R.hidden[key] = nil
            end
        end
    end
    EvaluateOthers(ctx, readable, out)
    TrinketCheck(ctx, out)
    if ctx.dead or ctx.taxi or ctx.pvp then
        for i = #out, 1, -1 do if out[i].entry.kind == "other" then table.remove(out, i) end end
    end
    for i = #out, 1, -1 do
        local k = out[i].key
        if (R.snoozed[k] and R.snoozed[k] > ctx.now) or R.hidden[k] then table.remove(out, i) end
    end
    table.sort(out, Sort)
    R.reminders = out
    R.asks = (ctx.dead or ctx.taxi) and {} or EvaluateAsks(ctx, readable)

    -- log the reminder set when it changes (not the timers)
    local parts = {}
    for _, rec in ipairs(out) do parts[#parts + 1] = rec.key .. "=" .. rec.state end
    for _, ask in ipairs(R.asks) do parts[#parts + 1] = ask.key .. "->" .. tostring(ask.who) end
    local summary = table.concat(parts, " ")
    if summary ~= lastSummary then
        lastSummary = summary
        log.debug("Reminders (%s): %s", tostring(reason), summary ~= "" and summary or "none")
    end

    if not loginSummaryDone and ns.Bags.scannedAt > 0 and readable and not ctx.settling then
        loginSummaryDone = true
        local missing = {}
        for _, rec in ipairs(out) do
            -- food has its own "you have food but no Well Fed" line
            -- (the trinket has its own loud warning)
            if rec.state == "missing" and rec.entry.kind ~= "food" and rec.entry.kind ~= "trinket" then
                missing[#missing + 1] = Label(rec.entry, rec)
            end
        end
        if #missing > 0 then
            ns.Print(L["Missing: %s. Click the icons to fix (right-click: snooze 10 min)."], table.concat(missing, ", "))
        end
    end
    ns.Fire("REMINDERS", R.reminders, R.asks, ctx)
end

function R.Refresh(reason) ns.Debounce("evaluate", 0.1, function() R.Evaluate(reason) end) end

---------------------------------------------------------------------------
-- Before the pull (raids): a ready check or a pull timer (DBM's and BigWigs' are the game's countdown) with no
-- flask or no weapon oil on you, or a trinket with no stats, gets one loud warning: center text, sound and a chat line. Snoozed or hidden
-- reminders still warn here (it's the last chance); unchecking them in the options turns this off too.
---------------------------------------------------------------------------
local lastPullWarning = 0
local function PullCheck(why)
    local ctx = Context()
    if ctx.instance ~= "raid" or ctx.combat or ctx.dead then return end
    local A = ns.Auras
    A.Read("pullCheck")
    A.ReadWeapons()
    local missing, fixes = {}, {}
    -- the trinket is equipment: checked even when buffs can't be read
    local trinket = D.byKey.TRINKET
    if trinket and R.Enabled(trinket.key, trinket.default) then
        local rec = Eval.trinket(trinket, ctx)
        if rec then
            missing[#missing + 1] = (L["%s on (no stats)"]):format(rec.buffName)
            fixes[#fixes + 1] = #rec.trinkets > 1 and L["swap them for raid trinkets"] or L["swap it for a raid trinket"]
        end
    end
    local flask = D.byKey.FLASK
    if not A.readable then
        log.info("Pull check (%s): buffs can't be read right now (%s), only the trinket checked", why, tostring(A.why))
    elseif flask and R.Enabled(flask.key, flask.default) then
        local rec = Eval.flask(flask, ctx)
        if rec and rec.state == "missing" then
            missing[#missing + 1] = L["no flask"]
            fixes[#fixes + 1] = rec.use and (L["click the flask icon to drink %s"]):format(rec.use.name)
                or (L["%s drink %s (%s)"]):format(D.ROLE_TEXT[ctx.role] or L["You"], rec.want.name, rec.want.what)
        end
    end
    for _, key in ipairs({ "WEAPON_MH", "WEAPON_OH" }) do
        local e = D.byKey[key]
        if A.readable and e and EntryApplies(e, ctx.class) and R.Enabled(e.key, e.default) then
            local rec = Eval.poison(e, ctx)
            if rec and rec.state == "missing" and missing[#missing] ~= "no weapon oil" then
                missing[#missing + 1] = L["no weapon oil"]
                fixes[#fixes + 1] = rec.use and (L["click the oil icon to apply %s"]):format(rec.use.name)
                    or (L["bring %s (%s)"]):format(rec.betterOil.name, rec.betterOil.what)
            end
        end
    end
    log.info("Pull check (%s, %s): %s", why, tostring(ctx.role), #missing > 0 and table.concat(missing, ", ") or "all set")
    if #missing == 0 or ctx.now - lastPullWarning < 20 then return end   -- ready check + pull timer: one warning
    lastPullWarning = ctx.now
    local text = ("|cffff5555%s: %s.|r %s."):format(why == "ready" and L["Ready check"] or L["Pull timer"],
        table.concat(missing, ", "), (table.concat(fixes, "; "):gsub("^%l", string.upper)))
    Announce("final", text, true, 1, 0.3, 0.3)
    R.Refresh("pullCheck")
end
R.PullCheck = PullCheck
ns.On("READY_CHECK", function() PullCheck("ready") end)
ns.On("START_PLAYER_COUNTDOWN", function() PullCheck("pull") end)

---------------------------------------------------------------------------
-- Snooze / hide
---------------------------------------------------------------------------
function R.Snooze(key, seconds, label)
    R.snoozed[key] = GetTime() + seconds
    log.info("Snoozed %s for %ds", key, seconds)
    ns.Print(L["%s snoozed for %d min. /syb unsnooze brings it back."], label or key, math.floor(seconds / 60))
    R.Refresh("snooze")
end
function R.Hide(key, label)
    R.hidden[key] = true
    log.info("Hidden until fixed: %s", key)
    ns.Print(L["%s hidden until the buff is back. /syb unsnooze brings it back."], label or key)
    R.Refresh("hide")
end
ns.Listen("UNSNOOZE", function()
    wipe(R.snoozed)
    wipe(R.hidden)
    ns.Print(L["All snoozed and hidden reminders are back."])
    R.Refresh("unsnooze")
end)

---------------------------------------------------------------------------
-- Status (/syb status)
---------------------------------------------------------------------------
local STATE_NAMES = { soon = L["ending soon"], final = L["about to end"], missing = L["missing"], low = L["below 3 stacks"] }
ns.Listen("STATUS", function()
    ns.Auras.Read("status")
    ns.Auras.ReadWeapons()
    local ctx = Context()
    ns.Print(L["Status (%s, level %d%s%s%s):"], ctx.class, ctx.level, ctx.resting and L[", resting"] or "",
        ctx.mounted and L[", mounted"] or "", ns.Auras.readable and "" or (L[", buffs unreadable: %s"]):format(ns.Auras.why))
    print((L["  Your role for flask and oil: %s (%s)."]):format(OwnRole(ctx)))
    if ns.Yes(IsInGroup) then
        print((L["  Group buffs on who needs them: %s. %s."]):format(ns.db.settings.partyBuffs ~= false and L["on"] or L["off"], ns.Roles.Describe()))
    end
    for _, entry in ipairs(D.ENTRIES) do
        if EntryApplies(entry, ctx.class) then
            local enabled = R.Enabled(entry.key, entry.default)
            local line
            if not enabled then
                line = L["off"]
            else
                local rec, isPresent
                if GroupMode(entry, ctx) then rec, isPresent = EvalGroup(entry, ctx)
                else rec, isPresent = Eval[entry.kind](entry, ctx) end
                if rec then
                    line = STATE_NAMES[rec.state] .. (rec.unit and rec.unit ~= "player" and rec.who and (" (%s)"):format(rec.who) or "")
                        .. (rec.count and rec.count > 1 and (L[" (+%d more)"]):format(rec.count - 1) or "")
                        .. (rec.remaining and (L[", %s left"]):format(ns.Clock(rec.remaining)) or "")
                        .. (rec.stacks and (", " .. rec.stacks .. "/3") or "")
                        .. (Suppressed(entry, rec, ctx) and L[" (waiting: in town)"] or "")
                elseif isPresent then
                    line = L["active, fine"]
                elseif isPresent == nil then
                    line = L["not applicable (spell not known / no weapon / level cap / not in a raid)"]
                else
                    line = L["missing, nothing to fix it with"]
                end
            end
            print(("  %s: %s"):format(entry.label, line))
        end
    end
    local f = ns.Bags.foods[1]
    print((L["  Food in bags: %s"]):format(f and (L["%s x%d%s (%d Well Fed foods)"]):format(f.name, f.count,
        f.xp and L[" +XP"] or "", #ns.Bags.foods) or L["no Well Fed food"]))
    print((L["  Asks: %d, snoozed: %d"]):format(#R.asks, (function() local n = 0 for _ in pairs(R.snoozed) do n = n + 1 end return n end)()))
end)

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
ns.Listen("REEVALUATE", function(reason) R.Refresh(reason) end)
ns.Listen("LOGIN", function()
    D.Resolve()
    R.RefreshKnown()
    local ticker = CreateFrame("Frame")
    local acc, readAcc = 0, 0
    ticker:SetScript("OnUpdate", function(_, elapsed)
        acc, readAcc = acc + elapsed, readAcc + elapsed
        if acc >= 1 then
            acc = 0
            ns.SafeCall("tick", function()
                -- re-read now and then: catches buffs becoming readable again (leaving a dungeon) and timers
                if readAcc >= 10 then
                    readAcc = 0
                    ns.Auras.Read("tick")
                    ns.Auras.ReadWeapons()
                end
                R.Evaluate("tick")
            end)
        end
    end)
end)
local function KnownChanged() ns.Debounce("known", 0.5, function() R.RefreshKnown() R.Refresh("spells") end) end
ns.On("SPELLS_CHANGED", KnownChanged)
ns.On("LEARNED_SPELL_IN_TAB", KnownChanged)
ns.On("PLAYER_LEVEL_UP", KnownChanged)
ns.On("PLAYER_UPDATE_RESTING", function() R.Refresh("resting") end)
ns.On("PLAYER_MOUNT_DISPLAY_CHANGED", function() R.Refresh("mount") end)
ns.On("GROUP_ROSTER_UPDATE", function() R.Refresh("group") end)
ns.On("PLAYER_DEAD", function() R.Refresh("dead") end)
ns.On("PLAYER_UNGHOST", function() R.Refresh("unghost") end)
ns.On("PLAYER_ALIVE", function() R.Refresh("alive") end)

-- Remember which option you cast (paladin aura, blessing, aspect, armor, imbue), so the reminder casts the same.
ns.On("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellId)
    if unit ~= "player" then return end
    spellId = ns.Num(spellId)
    if not spellId then return end
    for _, entry in ipairs(D.ENTRIES) do
        if entry.options and #entry.options > 1 then
            for _, spell in ipairs(entry.options) do
                if spell.idSet and spell.idSet[spellId] and not spell.travel then
                    if ns.char.prefer[entry.key] ~= spell.name then
                        ns.char.prefer[entry.key] = spell.name
                        log.info("Preferred %s is now %s (you cast it)", entry.key, spell.name)
                    end
                end
            end
        end
    end
end)
