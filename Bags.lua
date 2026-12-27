-- Bags: what in your bags can fix a reminder. Well Fed foods are found by their tooltip text ("...you will become
-- well fed..."), and foods whose tooltip mentions experience are flagged as XP food (Forever's nutritious dishes,
-- +5% kill XP). Also weapon poisons, stones and oils (by name), and the Cozy Sleeping Bag with its cooldown.
local addonName, ns = ...
local log = ns.Logger("Bags")

local B = {
    foods = {},     -- Well Fed foods you can eat now, best first: { itemID, name, icon, count, xp, minLevel }
    tooLow = {},    -- Well Fed foods your level is too low for
    counts = {},    -- [itemID] = count
    names = {},     -- [itemID] = name (cached items only)
    scannedAt = 0,
    pending = 0,    -- items whose data wasn't loaded yet (rescan when it arrives)
}
ns.Bags = B

local foodInfo = {}   -- [itemID] = { wellFed = bool, xp = bool } once known (tooltips don't change)

local GetItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
local GetItemIcon = (C_Item and C_Item.GetItemIconByID) or GetItemIcon

local function TooltipText(itemID)
    local get = C_TooltipInfo and C_TooltipInfo.GetItemByID
    if not get then return nil end
    local ok, data = pcall(get, itemID)
    if not ok or type(data) ~= "table" or type(data.lines) ~= "table" or #data.lines < 2 then return nil end
    local parts = {}
    for _, line in ipairs(data.lines) do
        local l, r = ns.Value(line.leftText), ns.Value(line.rightText)
        if type(l) == "string" then parts[#parts + 1] = l end
        if type(r) == "string" then parts[#parts + 1] = r end
    end
    return table.concat(parts, "\n"):lower()
end

-- Food tooltips in the client's language: English, Spanish and Portuguese.
local WELL_FED = { "well fed", "bien alimentad", "alimentarás bien", "bem alimentad" }
local EATING = { "eat", "seated", "sentad", "comes", "comiendo", "comendo" }
local XP = { "experience", "experiencia", "experiência", " xp" }
local function HasAny(text, words)
    for _, word in ipairs(words) do if text:find(word, 1, true) then return true end end
    return false
end

-- Is this item a Well Fed food? nil = can't tell yet (item data not loaded).
local function FoodInfo(itemID)
    local known = foodInfo[itemID]
    if known then return known end
    local text = TooltipText(itemID)
    if not text then return nil end
    local wellFed = (ns.Data.WELL_FED.localName or "Well Fed"):lower()
    local info = { wellFed = text:find(wellFed, 1, true) ~= nil or HasAny(text, WELL_FED), xp = HasAny(text, XP) }
    -- only food items (eaten while seated) can be "Well Fed food"; a tooltip mentioning Well Fed on a quest item isn't
    info.wellFed = info.wellFed and HasAny(text, EATING)
    -- a tooltip without its "Use:" line may still be loading: don't remember a "no" from it
    if info.wellFed or text:find((ITEM_SPELL_TRIGGER_ONUSE or "Use:"):lower(), 1, true) then foodInfo[itemID] = info end
    if info.wellFed then
        log.debug("Item %d is Well Fed food%s", itemID, info.xp and " with an XP bonus" or "")
    end
    return info
end

local function ForEachBagItem(fn)
    local C = C_Container
    if not (C and C.GetContainerNumSlots and C.GetContainerItemInfo) then return false end
    for bag = 0, 5 do
        local ok, slots = pcall(C.GetContainerNumSlots, bag)
        slots = ok and ns.Num(slots) or 0
        for slot = 1, slots do
            local ok2, info = pcall(C.GetContainerItemInfo, bag, slot)
            if ok2 and type(info) == "table" and info.itemID then fn(info.itemID, info.stackCount or 1, bag, slot) end
        end
    end
    return true
end

function B.Scan(reason)
    local counts = {}
    if not ForEachBagItem(function(itemID, count) counts[itemID] = (counts[itemID] or 0) + count end) then
        log.warn("C_Container API missing: bag scan skipped")
        return
    end
    local level = ns.PlayerLevel()
    local foods, tooLow, names, pending = {}, {}, {}, 0
    for itemID, count in pairs(counts) do
        local name, _, _, _, minLevel, _, _, _, _, icon, _, classID, subclassID = GetItemInfo(itemID)
        if name then
            names[itemID] = name
            -- consumables only (class 0) when the client tells us; food & drink is subclass 5
            if classID == nil or classID == 0 then
                local info = FoodInfo(itemID)
                if info == nil then
                    pending = pending + 1
                elseif info.wellFed then
                    local f = { itemID = itemID, name = name, icon = icon or (GetItemIcon and GetItemIcon(itemID)),
                        count = count, xp = info.xp, minLevel = minLevel or 0 }
                    if f.minLevel <= level then foods[#foods + 1] = f else tooLow[#tooLow + 1] = f end
                end
            end
        else
            pending = pending + 1
            if C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, itemID) end
        end
    end
    -- best first: XP food, then the highest level food (better stats), then the bigger stack
    table.sort(foods, function(a, b)
        if a.xp ~= b.xp then return a.xp end
        if a.minLevel ~= b.minLevel then return a.minLevel > b.minLevel end
        if a.count ~= b.count then return a.count > b.count end
        return a.itemID < b.itemID
    end)
    local before = B.foods[1] and B.foods[1].itemID
    B.counts, B.names, B.foods, B.tooLow, B.pending, B.scannedAt = counts, names, foods, tooLow, pending, GetTime()
    local after = foods[1] and foods[1].itemID
    if before ~= after or reason == "login" then
        local list = {}
        for _, f in ipairs(foods) do list[#list + 1] = ("%s x%d%s"):format(f.name, f.count, f.xp and " (XP)" or "") end
        log.info("Bag scan (%s): %d Well Fed foods [%s], %d too high level, %d items not loaded yet", tostring(reason),
            #foods, table.concat(list, ", "), #tooLow, pending)
    end
    ns.Fire("REEVALUATE", "bags")
end

function B.Count(itemID) return B.counts[itemID] or 0 end

local idSets = {}
for name, ids in pairs(ns.Data.ITEM_IDS) do
    idSets[name] = {}
    for _, id in ipairs(ids) do idSets[name][id] = true end
end
-- Is this item an oil, stone or poison of that kind (D.ITEM_IDS)? By its English name too, for ids not listed there.
function B.IsKind(itemID, kind)
    local name = B.names[itemID]
    return idSets[kind] ~= nil and idSets[kind][itemID] == true or name ~= nil and name:find(kind, 1, true) ~= nil
end

-- Best item in the bags of one of these kinds (earlier = preferred), usable at your level.
function B.FindByName(patterns)
    local level = ns.PlayerLevel()
    for _, pattern in ipairs(patterns) do
        local best, bestLevel
        for itemID in pairs(B.names) do
            if B.IsKind(itemID, pattern) then
                local _, _, _, _, minLevel = GetItemInfo(itemID)
                minLevel = minLevel or 0
                if minLevel <= level and (not best or minLevel > bestLevel) then best, bestLevel = itemID, minLevel end
            end
        end
        if best then return best, B.names[best], B.counts[best] end
    end
end

-- Seconds until an item can be used again (0 = ready).
function B.Cooldown(itemID)
    local get = (C_Container and C_Container.GetItemCooldown) or GetItemCooldown
    if not get then return 0 end
    local ok, start, duration = pcall(get, itemID)
    start, duration = ok and ns.Num(start), ok and ns.Num(duration)
    if not (start and duration) or start == 0 or duration <= 1.5 then return 0 end
    return math.max(0, start + duration - GetTime())
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local function Rescan(reason) ns.Debounce("bagScan", 0.3, function() B.Scan(reason) end) end
ns.On("BAG_UPDATE_DELAYED", function() Rescan("bags") end)
ns.On("PLAYER_LEVEL_UP", function() Rescan("levelUp") end)
ns.On("GET_ITEM_INFO_RECEIVED", function() if B.pending > 0 then Rescan("itemInfo") end end)
ns.On("BAG_UPDATE_COOLDOWN", function() ns.Debounce("bagCooldown", 0.3, function() ns.Fire("REEVALUATE", "cooldown") end) end)
ns.Listen("LOGIN", function() ns.After(2, "loginBagScan", function() B.Scan("login") end) end)
