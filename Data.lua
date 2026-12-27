-- Data: what can be reminded about. Spell ids are the Classic ones (all ranks, lowest first); names are the English
-- fallbacks. At load each spell resolves its localized name from its ids, and on an English client a mismatch between
-- the id's name and the fallback is logged (a wrong id) and the fallback wins. Auras are matched by id or by name, so
-- every rank (and the group versions in `also`) counts.
local addonName, ns = ...

local L = ns.L
local D = {}
ns.Data = D

-- Cozy Sleeping Bag (WoW Forever), from the client tables (build 1.60.1.70790, via the Bedroll addon's source):
D.BEDROLL = {
    item = 211527,     -- Cozy Sleeping Bag
    unroll = 429961,   -- Unroll Bag: 15 s cast, 1 h cooldown, the bag lasts 20 min
    buff = 429959,     -- Well-Rested: +1% quest and kill XP per stack, 3 stacks, 2 h; every stack refreshes the 2 h
    track = 429960,    -- Well-Rested Tracking Aura: on you while you lie on a bag (hidden from addons)
    buffName = "Well-Rested",
    maxStacks = 3,
    duration = 7200,
    icon = 133662,
}

D.WELL_FED = { name = "Well Fed", ids = { 19705, 19706, 19708, 19709, 19710, 19711, 24799, 25694, 25941 }, icon = 136000 }
D.EATING = { name = "Food", ids = { 433, 434, 435, 1127, 1129, 1131, 2639, 5004, 5005, 5006, 5007, 10256, 10257, 18229, 18230, 18231, 18232, 18233, 18234, 24005, 25660, 25695, 25700 } }

-- Reminder entries. kind:
--   spell   a self buff you cast (options = one or more spells; any one of them active satisfies it)
--   imbue   a weapon enchant you cast (shaman)
--   poison  a weapon enchant from an item in your bags (rogue poisons, sharpening stones, oils)
--   food    Well Fed
--   bedroll Cozy Sleeping Bag's Well-Rested
--   itembuff a buff you get by using an item you keep in your bags (item = its id; the buff goes in `also`).
--            Only reminded while the item is in your bags, and never in inns and cities.
--   flask   any flask (auras in `also`), only inside raid instances; the icon drinks the best one in your bags
--            for your raid role, or says which one to bring
-- permanent: no duration (stays until cancelled). short: lasts under 10 min. ownOnly: must be your own cast.
-- travel: options that satisfy the reminder but are never cast by it (Aspect of the Cheetah / Pack).
-- targets: who the buff is for in a group: "all", "mana" (mana users), "tank". Solo (or with party buffs off) it is
-- yours alone; in a group you get it only if you are one of them, and the icon casts it on whoever needs it next.
D.ENTRIES = {
    ---------------------------------------------------------------- everyone
    { key = "FOOD", kind = "food", label = "Well Fed", default = true, order = 1 },
    { key = "BEDROLL", kind = "bedroll", label = "Cozy Sleeping Bag", default = true, order = 2 },
    -- Elemental Attractor (WoW Forever, from Nuara Tremorhoof's quest "Unstable Magic"): using it gives Magical
    -- Awareness for 2 h, which lets Motes of Unstable Magic drop from skilled spellcasters and powerful enemies.
    -- Ids from the client's hotfix cache and the user's own aura log (Magical Awareness#1297774, 2h00, icon 4638533).
    { key = "ELEMENTAL_ATTRACTOR", kind = "itembuff", label = "Elemental Attractor", default = true, order = 3,
      item = 281371, icon = 893777, verb = "USE",
      action = "use the Elemental Attractor: Magical Awareness for 2 h, so Motes of Unstable Magic drop from casters and bosses",
      also = { { name = "Magical Awareness", ids = { 1297774 } } } },
    -- Flask: only inside raid instances. Flasks last 2 h and stay on through death; any of them counts. Which one
    -- to drink: D.FLASK_FOR by your raid role (Rules' OwnRole). Aura ids: Distilled Wisdom 17627 and Flask of the
    -- Titans 17626 as seen in Forever's Warcraft Logs, the other two the Classic ones (names match too).
    { key = "FLASK", kind = "flask", label = "Flask (in raids)", default = true, order = 4,
      also = {
          { name = "Distilled Wisdom", ids = { 17627 } },
          { name = "Supreme Power", ids = { 17628 } },
          { name = "Flask of the Titans", ids = { 17626 } },
          { name = "Chromatic Resistance", ids = { 17629 } },
      } },
    -- A trinket that gives no stats (D.NO_STAT_TRINKETS, plus your own /syb trinket marks), only inside raid
    -- instances: a SWAP icon and one loud warning when you enter the raid or put it on, and at the ready check.
    { key = "TRINKET", kind = "trinket", label = "No-stat trinket (in raids)", default = true, order = 5 },
    -- Weapon oils and stones: reminded only while one is in your bags (and usable on that weapon), never in inns and
    -- cities (they last 30 min: put them on when you head out). Which one: see Rules' WeaponItems. A healer in a
    -- raid with no oil at all still gets a (non-clickable) reminder to bring Lesser Mana Oil.
    { key = "WEAPON_MH", kind = "poison", label = "Weapon oil or stone (main hand)", default = true, slot = 16, order = 90,
      notClass = { ROGUE = true, SHAMAN = true }, weaponItem = true },
    { key = "WEAPON_OH", kind = "poison", label = "Weapon oil or stone (off hand)", default = true, slot = 17, order = 91,
      notClass = { ROGUE = true, SHAMAN = true }, weaponItem = true },

    ---------------------------------------------------------------- mage
    { key = "MAGE_INTELLECT", class = "MAGE", kind = "spell", label = "Arcane Intellect", default = true, targets = "mana",
      options = { { name = "Arcane Intellect", ids = { 1459, 1460, 1461, 10156, 10157 } } },
      also = { { name = "Arcane Brilliance", ids = { 23028 } } } },
    { key = "MAGE_ARMOR", class = "MAGE", kind = "spell", label = "Mage armor", default = true, ownOnly = true,
      options = {
          { name = "Mage Armor", ids = { 6117, 22782, 22783 } },
          { name = "Ice Armor", ids = { 7302, 7320, 10219, 10220 } },
          { name = "Frost Armor", ids = { 168, 7300, 7301 } },
      } },

    ---------------------------------------------------------------- priest
    { key = "PRIEST_FORT", class = "PRIEST", kind = "spell", label = "Power Word: Fortitude", default = true, targets = "all",
      options = { { name = "Power Word: Fortitude", ids = { 1243, 1244, 1245, 2791, 10937, 10938 } } },
      also = { { name = "Prayer of Fortitude", ids = { 21562, 21564 } } } },
    { key = "PRIEST_INNER_FIRE", class = "PRIEST", kind = "spell", label = "Inner Fire", default = true, ownOnly = true,
      options = { { name = "Inner Fire", ids = { 588, 7128, 602, 1006, 10951, 10952 } } } },
    { key = "PRIEST_SPIRIT", class = "PRIEST", kind = "spell", label = "Divine Spirit", default = true, targets = "mana",
      options = { { name = "Divine Spirit", ids = { 14752, 14818, 14819, 27841 } } },
      also = { { name = "Prayer of Spirit", ids = { 27681 } } } },
    { key = "PRIEST_SHADOW_PROT", class = "PRIEST", kind = "spell", label = "Shadow Protection", default = false, targets = "all",
      options = { { name = "Shadow Protection", ids = { 976, 10957, 10958 } } },
      also = { { name = "Prayer of Shadow Protection", ids = { 27683 } } } },
    { key = "PRIEST_SHADOWFORM", class = "PRIEST", kind = "spell", label = "Shadowform", default = true, ownOnly = true,
      permanent = true, options = { { name = "Shadowform", ids = { 15473 } } } },

    ---------------------------------------------------------------- druid
    { key = "DRUID_MOTW", class = "DRUID", kind = "spell", label = "Mark of the Wild", default = true, targets = "all",
      options = { { name = "Mark of the Wild", ids = { 1126, 5232, 6756, 5234, 8907, 9884, 9885 } } },
      also = { { name = "Gift of the Wild", ids = { 21849, 21850 } } } },
    { key = "DRUID_THORNS", class = "DRUID", kind = "spell", label = "Thorns", default = true, short = true, targets = "tank",
      options = { { name = "Thorns", ids = { 467, 782, 1075, 8914, 9756, 9910 } } } },
    -- No Omen of Clarity: in WoW Forever it's a passive proc, not a buff you cast.

    ---------------------------------------------------------------- paladin
    { key = "PALADIN_BLESSING", class = "PALADIN", kind = "spell", label = "Blessing", default = true, short = true,
      options = {
          { name = "Blessing of Might", ids = { 19740, 19834, 19835, 19836, 19837, 19838, 25291 } },
          { name = "Blessing of Wisdom", ids = { 19742, 19850, 19852, 19853, 19854, 25290 } },
          { name = "Blessing of Kings", ids = { 20217 } },
          { name = "Blessing of Sanctuary", ids = { 20911, 20912, 20913, 20914 } },
          { name = "Blessing of Light", ids = { 19977, 19978, 19979 } },
          { name = "Blessing of Salvation", ids = { 1038 } },
      },
      also = {
          { name = "Greater Blessing of Might", ids = { 25782, 25916 } },
          { name = "Greater Blessing of Wisdom", ids = { 25894, 25918 } },
          { name = "Greater Blessing of Kings", ids = { 25898 } },
          { name = "Greater Blessing of Sanctuary", ids = { 25899 } },
          { name = "Greater Blessing of Light", ids = { 25890 } },
          { name = "Greater Blessing of Salvation", ids = { 25895 } },
      } },
    { key = "PALADIN_AURA", class = "PALADIN", kind = "spell", label = "Paladin aura", default = true, ownOnly = true,
      permanent = true,
      options = {
          { name = "Devotion Aura", ids = { 465, 10290, 643, 10291, 1032, 10292, 10293 } },
          { name = "Retribution Aura", ids = { 7294, 10298, 10299, 10300, 10301 } },
          { name = "Concentration Aura", ids = { 19746 } },
          { name = "Sanctity Aura", ids = { 20218 } },
          { name = "Shadow Resistance Aura", ids = { 19876, 19895, 19896 } },
          { name = "Frost Resistance Aura", ids = { 19888, 19897, 19898 } },
          { name = "Fire Resistance Aura", ids = { 19891, 19899, 19900 } },
      } },
    { key = "PALADIN_FURY", class = "PALADIN", kind = "spell", label = "Righteous Fury (tanking)", default = false,
      ownOnly = true, options = { { name = "Righteous Fury", ids = { 25780 } } } },

    ---------------------------------------------------------------- warrior
    { key = "WARRIOR_SHOUT", class = "WARRIOR", kind = "spell", label = "Battle Shout", default = false, short = true,
      options = { { name = "Battle Shout", ids = { 6673, 5242, 6192, 11549, 11550, 11551, 25289 } } } },

    ---------------------------------------------------------------- hunter
    { key = "HUNTER_ASPECT", class = "HUNTER", kind = "spell", label = "Aspect", default = true, ownOnly = true,
      permanent = true,
      options = {
          { name = "Aspect of the Hawk", ids = { 13165, 14318, 14319, 14320, 14321, 14322, 25296 } },
          { name = "Aspect of the Monkey", ids = { 13163 } },
          { name = "Aspect of the Wild", ids = { 20043, 20190 } },
          { name = "Aspect of the Beast", ids = { 13161 } },
          { name = "Aspect of the Cheetah", ids = { 5118 }, travel = true },
          { name = "Aspect of the Pack", ids = { 13159 }, travel = true },
      } },
    { key = "HUNTER_TRUESHOT", class = "HUNTER", kind = "spell", label = "Trueshot Aura", default = true,
      options = { { name = "Trueshot Aura", ids = { 19506, 20905, 20906 } } } },

    ---------------------------------------------------------------- warlock
    { key = "WARLOCK_ARMOR", class = "WARLOCK", kind = "spell", label = "Demon armor", default = true, ownOnly = true,
      options = {
          { name = "Demon Armor", ids = { 706, 1086, 11733, 11734, 11735 } },
          { name = "Demon Skin", ids = { 687, 696 } },
      } },

    ---------------------------------------------------------------- shaman
    { key = "SHAMAN_SHIELD", class = "SHAMAN", kind = "spell", label = "Lightning Shield", default = true, short = true,
      ownOnly = true, options = { { name = "Lightning Shield", ids = { 324, 325, 905, 945, 8134, 10431, 10432 } } } },
    { key = "SHAMAN_IMBUE", class = "SHAMAN", kind = "imbue", label = "Weapon imbue", default = true, short = true,
      slot = 16,
      options = {
          { name = "Windfury Weapon", ids = { 8232, 8235, 10486, 16362 } },
          { name = "Rockbiter Weapon", ids = { 8017, 8018, 8019, 10399, 16314, 16315, 16316 } },
          { name = "Flametongue Weapon", ids = { 8024, 8027, 8030, 16339, 16341, 16342 } },
          { name = "Frostbrand Weapon", ids = { 8033, 8038, 10456, 16355, 16356 } },
      } },

    ---------------------------------------------------------------- rogue
    { key = "ROGUE_POISON_MH", class = "ROGUE", kind = "poison", label = "Poison (main hand)", default = true, slot = 16,
      items = { "Instant Poison", "Deadly Poison", "Wound Poison", "Crippling Poison", "Mind-numbing Poison" } },
    { key = "ROGUE_POISON_OH", class = "ROGUE", kind = "poison", label = "Poison (off hand)", default = true, slot = 17,
      items = { "Deadly Poison", "Instant Poison", "Crippling Poison", "Wound Poison", "Mind-numbing Poison" } },
}

-- Buffs you can ask party members for. provider = class token; minLevel = level the provider learns rank 1.
-- satisfiedBy = entry keys whose spells also count (so asking reuses the same spell data).
D.ASK = {
    { key = "ASK_FORT", provider = "PRIEST", minLevel = 1, entry = "PRIEST_FORT", default = true },
    { key = "ASK_MOTW", provider = "DRUID", minLevel = 1, entry = "DRUID_MOTW", default = true },
    { key = "ASK_INTELLECT", provider = "MAGE", minLevel = 1, entry = "MAGE_INTELLECT", default = true, manaOnly = true },
    { key = "ASK_SPIRIT", provider = "PRIEST", minLevel = 30, entry = "PRIEST_SPIRIT", default = true, manaOnly = true,
      note = "a talent: not every priest has it" },
    { key = "ASK_THORNS", provider = "DRUID", minLevel = 6, entry = "DRUID_THORNS", default = false },
    { key = "ASK_SHADOW_PROT", provider = "PRIEST", minLevel = 30, entry = "PRIEST_SHADOW_PROT", default = false },
    { key = "ASK_BLESSING", provider = "PALADIN", minLevel = 4, entry = "PALADIN_BLESSING", default = true,
      blessing = true },
}

-- Which blessing to ask a paladin for: physical classes want Might, mana users Wisdom (changeable in options).
D.BLESSING_FOR = {
    WARRIOR = "Blessing of Might", ROGUE = "Blessing of Might", HUNTER = "Blessing of Might",
    PALADIN = "Blessing of Might",
    MAGE = "Blessing of Wisdom", PRIEST = "Blessing of Wisdom", WARLOCK = "Blessing of Wisdom",
    DRUID = "Blessing of Wisdom", SHAMAN = "Blessing of Wisdom",
}
-- Weapon oils and stones (names are matched inside item names, so every rank counts: Minor/Lesser/Brilliant/Blessed
-- Wizard Oil, Rough to Dense/Elemental/Consecrated Sharpening Stone...). Stones only on the weapons they fit.
D.WEAPON_ITEMS = {
    healOils = { "Mana Oil", "Wizard Oil" },                  -- healers: healing and mana first
    spellOils = { "Wizard Oil", "Mana Oil" },                 -- casters: spell damage first
    otherOils = { "Shadow Oil", "Frost Oil" },
    sharp = { "Sharpening Stone" },                           -- edged weapons
    blunt = { "Weightstone" },                                -- blunt weapons
}
-- Healers want mana back: Mana Oil (+8 mana every 5 s for Lesser) beats Wizard Oil. In Forever's Hyjal logs 47 of
-- 59 Resto druid kills had Lesser Mana Oil on. Suggested when your bags only hold another oil, or none (raids).
D.HEALER_OIL = { item = 20747, name = "Lesser Mana Oil", what = "+8 mana every 5 s" }

-- Flasks (item ids from the client) and which one each raid role drinks, best first. Chromatic Resistance is for
-- particular bosses: it counts as a flask when it's on you, but is never suggested.
D.FLASKS = {
    WISDOM = { item = 13511, name = "Flask of Distilled Wisdom", what = "+2,000 max mana" },
    POWER = { item = 13512, name = "Flask of Supreme Power", what = "+150 spell damage" },
    TITANS = { item = 13510, name = "Flask of the Titans", what = "+1,200 max health" },
    CHROMATIC = { item = 13513, name = "Flask of Chromatic Resistance", what = "+25 to all resistances" },
}
D.FLASK_FOR = {
    HEALER = { "WISDOM", "TITANS" },
    CASTER = { "POWER", "WISDOM", "TITANS" },
    TANK = { "TITANS" },
    PHYSICAL = { "TITANS" },
}
D.ROLE_TEXT = { HEALER = "Healers", CASTER = "Casters", TANK = "Tanks", PHYSICAL = "Melee and hunters" }

-- Trinkets with no stats at all: worn for reputation, travel or a gadget and easy to forget before a raid. Only
-- these: trinkets whose only power is a Use: effect (Zandalarian Hero Medallion, Diamond Flask...) are raid trinkets,
-- and the ones with stats against undead (Seal/Rune of the Dawn) still count in some raids, so neither is guessed
-- from the tooltip. PvP insignias are left out (worn on purpose against fears). /syb trinket marks others.
D.NO_STAT_TRINKETS = {
    [12846] = { name = "Argent Dawn Commission", what = "Argent Dawn reputation and Scourgestones" },
    [11122] = { name = "Carrot on a Stick", what = "faster mount speed" },
    [273298] = { name = "Lookie's Spyglass", what = "a spyglass to look far away" },   -- new in Forever
}

-- Item ids of the oils, stones and poisons above (every rank): their names differ in every client language.
D.ITEM_IDS = {
    ["Mana Oil"] = { 20745, 20747, 20748 },
    ["Wizard Oil"] = { 20744, 20746, 20749, 20750, 23123, 287979 },
    ["Shadow Oil"] = { 3824 },
    ["Frost Oil"] = { 3829 },
    ["Sharpening Stone"] = { 2862, 2863, 2871, 7964, 12404, 18262, 23122, 211845, 287978, 287980 },
    ["Weightstone"] = { 3239, 3240, 3241, 7965, 12643 },
    ["Instant Poison"] = { 6947, 6949, 6950, 8926, 8927, 8928 },
    ["Deadly Poison"] = { 2892, 2893, 8984, 8985, 20844 },
    ["Wound Poison"] = { 10918, 10920, 10921, 10922 },
    ["Crippling Poison"] = { 3775, 3776 },
    ["Mind-numbing Poison"] = { 5237, 6951, 9186 },
}

D.CASTER_CLASSES = { MAGE = true, PRIEST = true, WARLOCK = true, DRUID = true }
-- Weapon subclass (GetItemInfoInstant) -> which stone fits. Others (fist weapons...) try both.
D.SHARP_WEAPONS = { [0] = true, [1] = true, [6] = true, [7] = true, [8] = true, [15] = true }   -- axes, polearms, swords, daggers
D.BLUNT_WEAPONS = { [4] = true, [5] = true, [10] = true }                                    -- maces, staves
D.NO_BUFF_WEAPONS = { [19] = true, [20] = true }                                            -- wands, fishing poles

D.MANA_CLASSES = { MAGE = true, PRIEST = true, WARLOCK = true, DRUID = true, SHAMAN = true, PALADIN = true, HUNTER = true }

local function Translate(list, ...)
    for _, t in pairs(list) do
        for _, field in ipairs({ ... }) do if t[field] then t[field] = L[t[field]] end end
    end
end
for _, entry in ipairs(D.ENTRIES) do
    local first = entry.options and entry.options[1]
    if first and first.name == entry.label then entry.labelSpell = first end   -- named by the client in D.Resolve
end
Translate(D.ENTRIES, "label", "action", "verb")
Translate(D.ASK, "note")
Translate(D.FLASKS, "name", "what")
Translate(D.NO_STAT_TRINKETS, "name", "what")
Translate({ D.HEALER_OIL }, "name", "what")
for role, text in pairs(D.ROLE_TEXT) do D.ROLE_TEXT[role] = L[text] end

---------------------------------------------------------------------------
-- Name resolution
---------------------------------------------------------------------------
local log = ns.Logger("Data")
local GetSpellName = (C_Spell and C_Spell.GetSpellName) or function(id)
    local name = GetSpellInfo and GetSpellInfo(id)
    return name
end

-- Fill spell.localName and spell.idSet; returns the name to show and match.
local function ResolveSpell(spell)
    spell.idSet = {}
    for _, id in ipairs(spell.ids or {}) do spell.idSet[id] = true end
    local english = GetLocale and GetLocale():sub(1, 2) == "en"
    local resolved
    for _, id in ipairs(spell.ids or {}) do
        local ok, name = pcall(GetSpellName, id)
        name = ok and ns.Value(name) or nil
        if name then
            if not english or name == spell.name then
                resolved = name
                break
            end
            log.warn("Spell id %d resolves to '%s', expected '%s' (wrong id in Data.lua?)", id, name, spell.name)
            spell.idSet[id] = nil
        end
    end
    spell.localName = resolved or spell.name
    return spell.localName
end
D.ResolveSpell = ResolveSpell

function D.Resolve()
    local count = 0
    for _, entry in ipairs(D.ENTRIES) do
        entry.names = {}   -- every aura name that satisfies the entry
        entry.idSet = {}
        for _, list in ipairs({ entry.options or {}, entry.also or {} }) do
            for _, spell in ipairs(list) do
                entry.names[ResolveSpell(spell)] = spell
                for id in pairs(spell.idSet) do entry.idSet[id] = spell end
                count = count + 1
            end
        end
        if entry.labelSpell then entry.label = entry.labelSpell.localName end
    end
    ResolveSpell(D.WELL_FED)
    ResolveSpell(D.EATING)
    local ok, name = pcall(GetSpellName, D.BEDROLL.buff)
    D.BEDROLL.localName = ok and ns.Value(name) or D.BEDROLL.buffName
    D.byKey = {}
    for _, entry in ipairs(D.ENTRIES) do D.byKey[entry.key] = entry end
    log.info("Resolved %d spells for %d reminder entries (bedroll buff: %s)", count, #D.ENTRIES, D.BEDROLL.localName)
    -- A buff watched as an "other long buff" before it got its own reminder (Magical Awareness before 0.2.0):
    -- drop it from that list so it isn't reminded twice.
    for name, seen in pairs(ns.char and ns.char.seen or {}) do
        for _, entry in ipairs(D.ENTRIES) do
            if entry.names[name] or (seen.spellId and entry.idSet[seen.spellId]) then
                ns.char.seen[name] = nil
                if ns.char.watch then ns.char.watch[name] = nil end
                log.info("'%s' has its own reminder now (%s): removed from the other long buffs", name, entry.label)
                break
            end
        end
    end
end

ns.Listen("LOADED", D.Resolve)
