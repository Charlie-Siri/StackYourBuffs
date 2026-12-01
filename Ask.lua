-- Ask: when you're in a group, a second row under the reminders with the buffs you're missing (or that run out
-- soon) that someone in the group can give: right class and level, online and alive. Click = whisper that player
-- (or ask in party chat, /syb ask party). Each buff can be asked for once per askCooldown seconds.
local addonName, ns = ...
local log = ns.Logger("Ask")

local Ask = { buttons = {}, askedAt = {} }
ns.Ask = Ask

local POOL = 6
local GAP = 6
local CLASS_NAMES = { PRIEST = "Priest", DRUID = "Druid", MAGE = "Mage", PALADIN = "Paladin" }

local row = CreateFrame("Frame", "StackYourBuffsAskRow", UIParent)
row:SetSize(1, 1)
row:SetFrameStrata("MEDIUM")
row:Hide()

local title = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
title:SetPoint("RIGHT", row, "LEFT", -6, 0)
title:SetText("Ask:")

local function Send(ask)
    local s = ns.db.settings
    local now = GetTime()
    local last = Ask.askedAt[ask.key]
    if last and now - last < s.askCooldown then
        ns.Print("You asked for %s %d s ago; wait a little.", ask.spell, math.floor(now - last))
        return
    end
    local send = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage
    local ok, err
    if s.askMode == "party" then
        local channel = ns.Yes(IsInRaid) and "RAID" or "PARTY"
        ok, err = pcall(send, s.askParty:format(ask.spell), channel)
    else
        ok, err = pcall(send, s.askWhisper:format(ask.spell), "WHISPER", nil, ask.target)
    end
    if ok then
        Ask.askedAt[ask.key] = now
        log.info("Asked %s for %s (%s)", tostring(ask.target), ask.spell, s.askMode)
    else
        log.error("Sending the request failed: %s", tostring(err))
        ns.Print("Couldn't send the request: %s", tostring(err))
    end
    Ask.Repaint()
end

local function ShowTooltip(b)
    local ask = b.ask
    if not ask or not GameTooltip then return end
    GameTooltip:SetOwner(b, "ANCHOR_BOTTOM")
    GameTooltip:AddLine(ask.spell, 1, 0.82, 0)
    GameTooltip:AddLine(ask.remaining and ("Yours ends in %s."):format(ns.Clock(ask.remaining)) or "You don't have it.",
        1, 1, 1)
    local who = ("%s (%s %d)"):format(tostring(ask.who), CLASS_NAMES[ask.def.provider] or ask.def.provider, ask.level)
    if ns.db.settings.askMode == "party" then
        GameTooltip:AddLine(("Click: ask in group chat. %s can cast it."):format(who), 0.2, 1, 0.2, true)
    else
        GameTooltip:AddLine(("Click: whisper %s to ask for it."):format(who), 0.2, 1, 0.2, true)
    end
    if not ask.inRange then GameTooltip:AddLine("They're out of range right now.", 1, 0.5, 0.2) end
    if ask.def.note then GameTooltip:AddLine("Note: " .. ask.def.note .. ".", 0.7, 0.7, 0.7, true) end
    local last = Ask.askedAt[ask.key]
    if last then GameTooltip:AddLine(("Asked %s ago."):format(ns.Clock(GetTime() - last)), 0.7, 0.7, 0.7) end
    GameTooltip:AddLine("Right-click: don't offer this buff for 30 min.", 0.6, 0.6, 0.6, true)
    local dragKey = ns.Display.DragKey()
    if dragKey then GameTooltip:AddLine(dragKey.label .. "+drag: move the rows.", 0.6, 0.6, 0.6, true) end
    GameTooltip:Show()
end

local function CreateButton(i)
    local b = CreateFrame("Button", nil, row)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetAllPoints()
    b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    b.bubble = b:CreateTexture(nil, "OVERLAY")
    b.bubble:SetTexture("Interface\\GossipFrame\\GossipGossipIcon")
    b.bubble:SetPoint("BOTTOMRIGHT", 4, -4)
    b.bubble:SetSize(16, 16)
    b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    b.text:SetPoint("TOP", b, "BOTTOM", 0, -2)
    b:SetScript("OnEnter", function(self) if not ns.Display.dragging then ns.SafeCall("askTooltip", ShowTooltip, self) end end)
    b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
    -- drag key + drag moves both rows (this one hangs under the reminder row)
    b:RegisterForDrag("LeftButton")
    b:SetScript("OnDragStart", function() if ns.Display.DragKeyDown() then ns.SafeCall("drag", ns.Display.StartDrag) end end)
    b:SetScript("OnDragStop", function() ns.SafeCall("drag", ns.Display.StopDrag) end)
    b:SetScript("OnClick", function(self, mouse)
        ns.SafeCall("askClick", function()
            if not self.ask or self.ask.test then return end
            if mouse == "LeftButton" and ns.Display.DragKeyDown() then return end   -- a drag-key click doesn't whisper
            if mouse == "RightButton" then
                ns.Rules.snoozed[self.ask.key] = GetTime() + 1800
                log.info("Ask %s snoozed 30 min", self.ask.key)
                Ask.Show(ns.Rules.asks)
            else
                Send(self.ask)
            end
        end)
    end)
    b:Hide()
    return b
end
for i = 1, POOL do Ask.buttons[i] = CreateButton(i) end

function Ask.Layout()
    local size = math.floor(ns.db.settings.iconSize * 0.8)
    row:ClearAllPoints()
    row:SetPoint("TOP", ns.Display.holder, "BOTTOM", 0, -24)
    row:SetScale(ns.db.settings.scale)
    for i, b in ipairs(Ask.buttons) do
        b:SetSize(size, size)
        b:ClearAllPoints()
        b:SetPoint("LEFT", row, "LEFT", (i - 1) * (size + GAP), 0)
    end
    row:SetHeight(size)
end

function Ask.Repaint()
    local now = GetTime()
    for _, b in ipairs(Ask.buttons) do
        local ask = b.ask
        if ask and b:IsShown() then
            local last = Ask.askedAt[ask.key]
            local cooling = last and now - last < ns.db.settings.askCooldown
            b.icon:SetDesaturated(cooling or not ask.inRange)
            b:SetAlpha((cooling or not ask.inRange) and 0.6 or 1)
            b.text:SetText(cooling and "asked" or (ask.who and ask.who:sub(1, 8)) or "")
        end
    end
end

local testUntil = 0
function Ask.Show(list)
    if GetTime() < testUntil then return end
    local now = GetTime()
    local shown = {}
    for _, ask in ipairs(list or {}) do
        if not (ns.Rules.snoozed[ask.key] and ns.Rules.snoozed[ask.key] > now) then shown[#shown + 1] = ask end
    end
    local n = math.min(#shown, POOL)
    local size = math.floor(ns.db.settings.iconSize * 0.8)
    for i, b in ipairs(Ask.buttons) do
        b.ask = shown[i]
        if i <= n then
            b.icon:SetTexture(shown[i].icon or 134400)
            b:Show()
        else
            b:Hide()
        end
    end
    row:SetWidth(math.max(1, n * (size + GAP) - GAP))
    if n > 0 and not ns.InCombat() then row:Show() else row:Hide() end
    Ask.Repaint()
end

ns.Listen("REMINDERS", function(_, asks) Ask.Show(asks) end)
ns.Listen("COMBAT", function(inCombat) if inCombat then row:Hide() end end)
ns.Listen("LAYOUT_DONE", Ask.Layout)

local acc = 0
row:SetScript("OnUpdate", function(_, elapsed)
    acc = acc + elapsed
    if acc < 1 then return end
    acc = 0
    ns.SafeCall("askRepaint", Ask.Repaint)
end)

ns.Listen("TEST_ASK", function()
    testUntil = 0
    local entry = ns.Data.byKey.PRIEST_FORT
    Ask.Show({ { key = "TEST_ASK", def = ns.Data.ASK[1], who = "Priestly", target = "Priestly", level = 24,
        inRange = true, spell = entry.options[1].localName or "Power Word: Fortitude",
        icon = ns.Rules.SpellIcon(entry.options[1]), test = true } })
    testUntil = GetTime() + 20
    ns.After(20.1, "askTestEnd", function()
        testUntil = 0
        Ask.Show(ns.Rules.asks)
    end)
end)
