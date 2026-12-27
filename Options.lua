-- Options: /syb opens a scrollable window. Reminder choices are per character (every class differs); warning times,
-- alerts, party and look settings are account-wide.
local addonName, ns = ...
local log = ns.Logger("Options")
local L = ns.L
local D = ns.Data

local W, ROW = 460, 24
local frame = CreateFrame("Frame", "StackYourBuffsOptions", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
frame:SetSize(W, 560)
frame:SetPoint("CENTER")
frame:SetFrameStrata("DIALOG")
frame:SetMovable(true)
frame:EnableMouse(true)
frame:RegisterForDrag("LeftButton")
frame:SetScript("OnDragStart", frame.StartMoving)
frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
frame:SetClampedToScreen(true)
frame:Hide()
if frame.SetBackdrop then
    frame:SetBackdrop({ bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border", tile = true, tileSize = 32, edgeSize = 24,
        insets = { left = 6, right = 6, top = 6, bottom = 6 } })
end
tinsert(UISpecialFrames, "StackYourBuffsOptions")   -- Escape closes it

local titleText = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
titleText:SetPoint("TOP", 0, -14)
titleText:SetText("Stack Your Buffs")

local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
close:SetPoint("TOPRIGHT", -4, -4)

local scroll = CreateFrame("ScrollFrame", "StackYourBuffsOptionsScroll", frame, "UIPanelScrollFrameTemplate")
scroll:SetPoint("TOPLEFT", 14, -40)
scroll:SetPoint("BOTTOMRIGHT", -32, 48)
local content = CreateFrame("Frame", nil, scroll)
content:SetSize(W - 50, 10)
scroll:SetScrollChild(content)

---------------------------------------------------------------------------
-- Widget pools (the window is rebuilt every time it opens, so lists match the character and what was seen)
---------------------------------------------------------------------------
local pools = { check = {}, button = {}, text = {}, icon = {} }
local used = { check = 0, button = 0, text = 0, icon = 0 }
local y = 0

local function Take(kind, make)
    used[kind] = used[kind] + 1
    local w = pools[kind][used[kind]]
    if not w then
        w = make()
        pools[kind][used[kind]] = w
    end
    w:ClearAllPoints()
    w:Show()
    return w
end

local function Reset()
    for kind, list in pairs(pools) do
        for _, w in ipairs(list) do w:Hide() end
        used[kind] = 0
    end
    y = 0
end

local function Header(text)
    y = y - 10
    local fs = Take("text", function() return content:CreateFontString(nil, "OVERLAY", "GameFontNormal") end)
    fs:SetFontObject("GameFontNormal")
    fs:SetPoint("TOPLEFT", 0, y)
    fs:SetText(text)
    y = y - 20
end

local function Note(text, indent)
    local fs = Take("text", function() return content:CreateFontString(nil, "OVERLAY", "GameFontNormal") end)
    fs:SetFontObject("GameFontDisableSmall")
    fs:SetPoint("TOPLEFT", indent or 4, y)
    fs:SetWidth(W - 70 - (indent or 4))
    fs:SetJustifyH("LEFT")
    fs:SetText(text)
    y = y - math.max(14, fs:GetStringHeight() + 4)
end

local Rebuild

local function Check(label, get, set, indent, tip)
    local cb = Take("check", function()
        local c = CreateFrame("CheckButton", nil, content, "UICheckButtonTemplate")
        c:SetSize(24, 24)
        c.label = c:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        c.label:SetPoint("LEFT", c, "RIGHT", 2, 0)
        c:SetScript("OnEnter", function(self)
            if self.tip and GameTooltip then
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:AddLine(self.tip, 1, 1, 1, true)
                GameTooltip:Show()
            end
        end)
        c:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
        return c
    end)
    cb:SetPoint("TOPLEFT", indent or 0, y)
    cb.label:SetText(label)
    cb.tip = tip
    cb:SetChecked(get() and true or false)
    cb:SetScript("OnClick", function(self)
        ns.SafeCall("optionCheck", function()
            set(self:GetChecked() and true or false)
            log.info("Option '%s' = %s", label, tostring(self:GetChecked()))
            ns.Fire("REEVALUATE", "options")
        end)
    end)
    y = y - ROW
    return cb
end

local function Button(text, x, width, onClick, yOffset)
    local b = Take("button", function()
        return CreateFrame("Button", nil, content, "UIPanelButtonTemplate")
    end)
    b:SetSize(width, 20)
    b:SetPoint("TOPLEFT", x, (yOffset or y) - 2)
    b:SetText(text)
    b:SetScript("OnClick", function() ns.SafeCall("optionButton", onClick) end)
    return b
end

-- "label  [-] value [+]"
local function Stepper(label, get, set, min, max, step, unit)
    local fs = Take("text", function() return content:CreateFontString(nil, "OVERLAY", "GameFontNormal") end)
    fs:SetFontObject("GameFontHighlight")
    fs:SetPoint("TOPLEFT", 6, y - 4)
    fs:SetWidth(250)
    fs:SetJustifyH("LEFT")
    fs:SetText(("%s: |cffffd100%s%s|r"):format(label, tostring(get()), unit or ""))
    local function change(delta)
        local v = math.max(min(), math.min(max(), get() + delta))
        set(v)
        log.info("Option '%s' = %s", label, tostring(v))
        ns.Fire("REEVALUATE", "options")
        Rebuild()
    end
    Button("-", 270, 26, function() change(-step) end)
    Button("+", 300, 26, function() change(step) end)
    y = y - ROW
end

-- "label  [value]" cycling through choices
local function Cycle(label, choices, get, set, indent)
    local fs = Take("text", function() return content:CreateFontString(nil, "OVERLAY", "GameFontNormal") end)
    fs:SetFontObject("GameFontHighlightSmall")
    fs:SetPoint("TOPLEFT", indent or 6, y - 5)
    fs:SetText(label)
    local current = get()
    local idx = 1
    for i, c in ipairs(choices) do if c.value == current then idx = i end end
    Button(choices[idx] and choices[idx].text or tostring(current), (indent or 6) + 150, 210, function()
        local nextChoice = choices[idx % #choices + 1]
        set(nextChoice.value)
        log.info("Option '%s' = %s", label, tostring(nextChoice.value))
        ns.Fire("REEVALUATE", "options")
        Rebuild()
    end)
    y = y - ROW
end

local function Icon(tex, x)
    local t = Take("icon", function() return content:CreateTexture(nil, "ARTWORK") end)
    t:SetSize(18, 18)
    t:SetPoint("TOPLEFT", x, y - 3)
    t:SetTexture(tex or 134400)
    t:SetTexCoord(0.07, 0.93, 0.07, 0.93)
end

---------------------------------------------------------------------------
-- Content
---------------------------------------------------------------------------
local MODES = { { value = L["off"], text = L["Off"] }, { value = "chat", text = L["Chat: ending + fell off"] },
    { value = "icon", text = L["Icon + chat"] } }

function Rebuild()
    Reset()
    local s, c = ns.db.settings, ns.char
    local class = ns.PlayerClass()
    local R = ns.Rules

    Header((L["Reminders for this character (%s)"]):format(ns.ClassName(class)))
    for _, entry in ipairs(D.ENTRIES) do
        if R.EntryApplies(entry, class) then
            local label = entry.label
            local known = true
            if entry.options then
                known = false
                for _, sp in ipairs(entry.options) do if sp.known then known = true end end
                if not known then label = label .. L[" |cff808080(not learned yet)|r"] end
            end
            local tip
            if entry.kind == "food" then
                tip = L["Warns before Well Fed runs out, and tells you when you have Well Fed food in your bags but aren't Well Fed. Nutritious food gives +5% kill XP. Waits until you leave town (see Warnings)."]
            elseif entry.kind == "bedroll" then
                tip = L["Cozy Sleeping Bag: early warning, then a final warning (sound + center text) before Well-Rested runs out, and a reminder below 3/3 stacks when the bag is ready. One minute on the bag before it ends gives a fresh 2 h."]
            elseif entry.kind == "itembuff" then
                tip = (L["While the %s is in your bags: a USE icon when its buff (%s) is missing, and the usual warnings before it runs out. Not in inns and cities."]):format(
                    entry.label, entry.also and entry.also[1] and (entry.also[1].localName or entry.also[1].name) or "?")
            elseif entry.kind == "trinket" then
                tip = L["Inside raids only: a SWAP icon and one loud warning when you're wearing a trinket that gives no stats (Argent Dawn Commission, for example), when you enter the raid or put it on there, and again at the ready check or pull timer. /syb trinket marks other trinkets."]
            elseif entry.kind == "flask" then
                tip = L["Inside raids only: a DRINK icon when no flask is on you (the best one in your bags for your role: Distilled Wisdom for healers, Supreme Power for casters, Titans for the rest), NO FLASK when you have none, and warnings before it runs out. A ready check or pull timer with no flask or no weapon oil on you gets a loud warning."]
            end
            Check(label, function() return R.Enabled(entry.key, entry.default) end,
                function(v) c.families[entry.key] = v end, 0, tip)
            if entry.options and #entry.options > 1 and known then
                local choices = {}
                for _, sp in ipairs(entry.options) do
                    if sp.known and not sp.travel then choices[#choices + 1] = { value = sp.name, text = sp.localName or sp.name } end
                end
                if #choices > 1 then
                    Cycle(L["Click casts:"], choices, function()
                        local p = R.Preferred(entry)
                        return p and p.name
                    end, function(v) c.prefer[entry.key] = v end, 30)
                    Note(L["(it also switches to whatever you cast yourself)"], 36)
                end
            end
        end
    end

    Header(L["Warnings"])
    Stepper(L["Bedroll early warning"], function() return s.bedrollLead end, function(v) s.bedrollLead = v end,
        function() return math.max(3, s.bedrollFinal) end, function() return 60 end, 1, " min")
    Stepper(L["Bedroll final warning"], function() return s.bedrollFinal end, function(v) s.bedrollFinal = v end,
        function() return 3 end, function() return math.min(30, s.bedrollLead) end, 1, " min")
    Stepper(L["Well Fed early warning"], function() return s.foodLead end, function(v) s.foodLead = v end,
        function() return math.max(1, s.foodFinal) end, function() return 10 end, 1, " min")
    Stepper(L["Class buff early warning"], function() return s.buffLead end, function(v) s.buffLead = v end,
        function() return math.max(1, s.buffFinal) end, function() return 15 end, 1, " min")
    Note(L["Early warning: the icon appears quietly with a timer. Final warning: a sound and a chat line (and center-screen text for the bedroll and food). Class buffs warn at most in the last 25% of their duration."])
    Check(L["Sounds"], function() return s.sound end, function(v) s.sound = v end)
    Check(L["Center-screen text for important warnings"], function() return s.bigText end, function(v) s.bigText = v end)
    Check(L["Chat lines"], function() return s.chat end, function(v) s.chat = v end)
    Check(L["Food and bedroll reminders wait until you leave town"], function() return s.hideXPInTowns end,
        function(v) s.hideXPInTowns = v end, 0,
        L["In inns and cities you aren't earning XP, so eating there wastes Well Fed. The bedroll's final warning still shows."])
    Check(L["Short buffs (under 10 min) don't nag in town"], function() return s.hideShortInTowns end,
        function(v) s.hideShortInTowns = v end)
    Check(L["Well Fed reminders at the level cap"], function() return s.foodAtMaxLevel end,
        function(v) s.foodAtMaxLevel = v end)
    Check(L["Show the food icon even with no Well Fed food in bags"], function() return s.noFoodWarning end,
        function(v) s.noFoodWarning = v end)

    Header(L["Party: your group buffs"])
    Check(L["Cast group buffs on the members who need them"], function() return s.partyBuffs ~= false end,
        function(v) s.partyBuffs = v; R.Refresh("partyBuffs") end, 0,
        L["In a group: Thorns goes to every tank; Arcane Intellect and Divine Spirit to mana users; Mark of the Wild and Fortitude to everyone. You only get a reminder for yourself if you need the buff too."])
    Note(ns.Roles.Describe() .. ".", 6)

    Header(L["Party: ask for buffs"])
    Cycle(L["Ask by:"], { { value = "whisper", text = L["Whisper the player"] }, { value = "party", text = L["Group chat"] },
        { value = L["off"], text = L["Off (no ask row)"] } }, function() return s.askMode end, function(v) s.askMode = v end)
    for _, def in ipairs(D.ASK) do
        local entry = D.byKey[def.entry]
        if entry and def.provider ~= class then
            local name = entry.options[1].localName or entry.options[1].name
            if def.blessing then name = L["Paladin blessing"] end
            Check((L["%s (from a %s)"]):format(name, ns.ClassName(def.provider)),
                function() return R.Enabled(def.key, def.default) end, function(v) c.families[def.key] = v end, 0,
                def.manaOnly and L["Only offered to classes that use mana."] or nil)
        end
    end
    if class ~= "PALADIN" then
        local blessings = {}
        for _, sp in ipairs(D.byKey.PALADIN_BLESSING.options) do
            blessings[#blessings + 1] = { value = sp.name, text = sp.localName or sp.name }
        end
        Cycle(L["Blessing to ask for:"], blessings, function() return c.prefer.ASK_BLESSING or D.BLESSING_FOR[class] end,
            function(v) c.prefer.ASK_BLESSING = v end)
    end

    Header(L["Other long buffs (camp, elixirs, world buffs...)"])
    Cycle(L["New ones default to:"], MODES, function() return s.watchOthers end, function(v) s.watchOthers = v end)
    local names = {}
    for name in pairs(c.seen) do names[#names + 1] = name end
    table.sort(names)
    if #names == 0 then
        Note(L["None seen yet. Every buff lasting 5+ min that isn't covered above shows up here once you've had it."])
    end
    for _, name in ipairs(names) do
        local seen = c.seen[name]
        Icon(seen.icon, 6)
        Cycle("    " .. name, MODES, function() return R.WatchMode(name) end, function(v) c.watch[name] = v end, 6)
    end

    Header(L["Look"])
    Stepper(L["Icon size"], function() return s.iconSize end, function(v) s.iconSize = v ns.Fire("LAYOUT") end,
        function() return 24 end, function() return 64 end, 4, " px")
    Stepper(L["Scale"], function() return s.scale end, function(v) s.scale = math.floor(v * 10 + 0.5) / 10 ns.Fire("LAYOUT") end,
        function() return 0.5 end, function() return 2 end, 0.1, "")
    Cycle(L["Move rows with:"], {
        { value = "ALT", text = L["Alt + drag an icon"] }, { value = "CTRL", text = L["Ctrl + drag an icon"] },
        { value = "SHIFT", text = L["Shift + drag an icon"] }, { value = "OFF", text = L["Off (Move rows button only)"] },
    }, function() return s.dragKey end, function(v) s.dragKey = v ns.Fire("LAYOUT") end)

    content:SetHeight(-y + 20)
end

-- bottom buttons (fixed)
local function Bottom(text, x, onClick)
    local b = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    b:SetSize(130, 22)
    b:SetPoint("BOTTOMLEFT", x, 16)
    b:SetText(text)
    b:SetScript("OnClick", function() ns.SafeCall("optionBottom", onClick) end)
    return b
end
local moveBtn = Bottom(L["Move rows"], 18, function()
    ns.Fire("SET_LOCKED", not ns.db.settings.locked)
end)
Bottom(L["Preview"], 162, function() ns.Fire("TEST") end)
Bottom(L["Unsnooze all"], 306, function() ns.Fire("UNSNOOZE") end)

frame:SetScript("OnShow", function()
    ns.SafeCall("optionsShow", function()
        Rebuild()
        moveBtn:SetText(ns.db.settings.locked and L["Move rows"] or L["Lock rows"])
    end)
end)
ns.Listen("ASK_LOCKED", function(locked) moveBtn:SetText(locked and L["Move rows"] or L["Lock rows"]) end)

ns.Listen("TOGGLE_OPTIONS", function()
    if frame:IsShown() then frame:Hide() else frame:Show() end
end)

---------------------------------------------------------------------------
-- /syb diag
---------------------------------------------------------------------------
ns.Listen("DIAG", function()
    local function has(path)
        local v = _G
        for part in path:gmatch("[^%.]+") do
            if type(v) ~= "table" then return false end
            v = v[part]
        end
        return v ~= nil
    end
    local apis = { "C_UnitAuras.GetAuraDataByIndex", "C_UnitAuras.GetPlayerAuraBySpellID", "C_Secrets.ShouldAurasBeSecret",
        "issecretvalue", "C_Spell.GetSpellName", "C_Spell.GetSpellInfo", "C_Spell.GetSpellTexture", "IsPlayerSpell",
        "C_SpellBook.IsSpellKnown", "C_Container.GetContainerItemInfo", "C_Container.GetItemCooldown",
        "C_TooltipInfo.GetItemByID", "GetWeaponEnchantInfo", "C_ChatInfo.SendChatMessage", "SendChatMessage",
        "UnitInRange", "C_Item.GetItemInfo", "C_Item.GetItemInfoInstant" }
    local yes, no = {}, {}
    for _, api in ipairs(apis) do
        if has(api) then yes[#yes + 1] = api else no[#no + 1] = api end
    end
    ns.Print(L["Diagnostics:"])
    print((L["  missing APIs: %s"]):format(#no > 0 and table.concat(no, ", ") or L["none"]))
    print((L["  auras secret now: %s, in combat: %s, last read: %s (%s ago), %d buffs"]):format(
        tostring(ns.AurasSecret()), tostring(ns.InCombat()), tostring(ns.Auras.why),
        ns.Short(GetTime() - ns.Auras.readAt), #ns.Auras.list))
    local known = {}
    for _, entry in ipairs(D.ENTRIES) do
        for _, sp in ipairs(entry.options or {}) do
            if sp.known then known[#known + 1] = ("%s=%d"):format(sp.localName or sp.name, sp.castId) end
        end
    end
    print((L["  known buff spells: %s"]):format(#known > 0 and table.concat(known, ", ") or L["none"]))
    print((L["  Well Fed name: %s, bedroll buff name: %s, bags: %d Well Fed foods, %d items still loading"]):format(
        tostring(D.WELL_FED.localName), tostring(D.BEDROLL.localName), #ns.Bags.foods, ns.Bags.pending))
    log.info("Diag: missing APIs [%s]; known [%s]", table.concat(no, ", "), table.concat(known, ", "))
end)
