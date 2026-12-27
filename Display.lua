-- Display: the reminder row. One icon per reminder, centered near the top of the screen, empty when all is well.
--   soon     gold border, slow pulse, timer          final   orange border, fast pulse, timer
--   missing  red border, strong pulse               low     blue border (bedroll below 3/3)
--   frozen   dimmed, no pulse (buffs can't be read here; timers are estimates)
-- Left-click fixes it (secure button: casts the buff, eats the food, unrolls the bag, applies the poison).
-- Right-click snoozes 10 min, shift+right-click hides it until the buff is back. Secure buttons can't change in
-- combat: the row only rebuilds out of combat; timers keep counting.
local addonName, ns = ...
local log = ns.Logger("Display")
local L = ns.L
local D = ns.Data

local Disp = { buttons = {}, shown = {} }
ns.Display = Disp

local POOL = 12
local GAP = 6
local COLORS = {
    soon = { 1, 0.82, 0 }, final = { 1, 0.45, 0 }, missing = { 1, 0.15, 0.15 }, low = { 0.35, 0.65, 1 },
    frozen = { 0.5, 0.5, 0.5 },
}
local PULSE = { soon = 1.6, final = 0.5, missing = 0.8, low = 1.6 }

local holder = CreateFrame("Frame", "StackYourBuffsRow", UIParent)
holder:SetSize(1, 1)
holder:SetFrameStrata("MEDIUM")
holder:SetMovable(true)
holder:SetClampedToScreen(true)
Disp.holder = holder

local frozenText = holder:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
frozenText:SetPoint("BOTTOM", holder, "TOP", 0, 4)

-- move mode overlay
local mover = CreateFrame("Frame", nil, UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
mover:SetFrameStrata("DIALOG")
mover:EnableMouse(true)
mover:RegisterForDrag("LeftButton")
mover:Hide()
if mover.SetBackdrop then
    mover:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
    mover:SetBackdropColor(0.1, 0.4, 0.7, 0.45)
    mover:SetBackdropBorderColor(0.4, 0.8, 1, 0.9)
end
local moverText = mover:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
moverText:SetPoint("CENTER")
moverText:SetText(L["Stack Your Buffs: drag to move, /syb lock when done"])
---------------------------------------------------------------------------
-- Moving the rows: drag the blue box in move mode, or hold the drag key (Alt by default) and drag any icon.
-- Both rows move together (the ask row hangs under this one). Not in combat: the icons are secure buttons.
---------------------------------------------------------------------------
Disp.DRAG_KEYS = {
    ALT = { label = L["Alt"], prefix = "alt-", down = function() return IsAltKeyDown and IsAltKeyDown() end },
    CTRL = { label = L["Ctrl"], prefix = "ctrl-", down = function() return IsControlKeyDown and IsControlKeyDown() end },
    SHIFT = { label = L["Shift"], prefix = "shift-", down = function() return IsShiftKeyDown and IsShiftKeyDown() end },
}

-- The drag key's settings entry, or nil when dragging icons is off.
function Disp.DragKey() return Disp.DRAG_KEYS[ns.db and ns.db.settings.dragKey or "ALT"] end
function Disp.DragKeyDown()
    local key = Disp.DragKey()
    return key ~= nil and key.down() == true
end

-- Saved as the row's top-center on UIParent's bottom-left, so the row keeps growing from its middle.
local function SavePosition()
    local cx, top = holder:GetCenter(), holder:GetTop()
    if not cx or not top then return end
    ns.db.settings.point = { "TOP", "BOTTOMLEFT", math.floor(cx + 0.5), math.floor(top + 0.5) }
    holder:ClearAllPoints()
    holder:SetPoint("TOP", UIParent, "BOTTOMLEFT", ns.db.settings.point[3], ns.db.settings.point[4])
    log.info("Rows moved to %d,%d (top center)", ns.db.settings.point[3], ns.db.settings.point[4])
end

local combatWarned = 0
function Disp.StartDrag()
    if Disp.dragging then return end
    if ns.InLockdown() then
        if GetTime() - combatWarned > 10 then
            combatWarned = GetTime()
            ns.Print(L["The rows can't be moved in combat."])
        end
        return
    end
    if GameTooltip then GameTooltip:Hide() end
    holder:StartMoving()
    Disp.dragging = true
end

function Disp.StopDrag()
    if not Disp.dragging then return end
    Disp.dragging = false
    holder:StopMovingOrSizing()
    SavePosition()
end

mover:SetScript("OnDragStart", Disp.StartDrag)
mover:SetScript("OnDragStop", Disp.StopDrag)

---------------------------------------------------------------------------
-- Buttons
---------------------------------------------------------------------------
local function ActionText(rec)
    if rec.frozen then return nil end
    local e = rec.entry
    if rec.cast then
        local name = rec.cast.localName or rec.cast.name
        if rec.unit and rec.unit ~= "player" and rec.who then return (L["cast %s on %s"]):format(name, rec.who) end
        return (L["cast %s"]):format(name)
    end
    if rec.use then
        if e.kind == "food" then
            return (L["eat %s (x%d)%s"]):format(rec.use.name, rec.use.count or 1, rec.use.xp and L[", +5% kill XP"] or "")
        elseif e.kind == "bedroll" then
            return L["unroll the Cozy Sleeping Bag (15 s), then lie on it: +1 stack per minute, 3/3 in 3 min"]
        elseif e.kind == "itembuff" then
            return e.action or (L["use the %s"]):format(e.label)
        elseif e.kind == "flask" then
            return (L["drink %s (x%d): %s for 2 h, kept through death"]):format(rec.use.name, rec.use.count or 1,
                rec.use.what or "")
        else
            return (rec.use.slot == 17 and L["apply %s (x%d) to your off hand"] or L["apply %s (x%d) to your main hand"]):format(
                rec.use.name, rec.use.count or 1)
        end
    end
end

local function StateLine(rec, now)
    local remaining = rec.expires and (rec.expires - now)
    if rec.state == "low" then
        return (L["%d/3 stacks (+%d%% XP), %s left. Lie on a bag to reach 3/3."]):format(rec.stacks, rec.stacks,
            ns.Clock(remaining)), 0.5, 0.75, 1
    elseif rec.state == "missing" then
        if rec.lostAt then return L["Fell off."], 1, 0.3, 0.3 end
        if rec.entry.kind == "food" and not rec.use then return L["Not Well Fed, and no Well Fed food in your bags."], 1, 0.3, 0.3 end
        if rec.entry.kind == "flask" and not rec.use then return L["No flask on you, and none in your bags."], 1, 0.3, 0.3 end
        if rec.entry.kind == "poison" and not rec.use then return L["No oil on your weapon, and none in your bags."], 1, 0.3, 0.3 end
        if rec.entry.kind == "trinket" then
            return ((rec.trinkets and #rec.trinkets > 1) and L["Both your trinkets give no stats."] or L["This trinket gives no stats."]), 1, 0.3, 0.3
        end
        return L["Missing."], 1, 0.3, 0.3
    elseif remaining then
        local stacks = rec.stacks and (" (%d/3)"):format(rec.stacks) or ""
        return (rec.frozen and L["Ends in about %s%s."] or L["Ends in %s%s."]):format(ns.Clock(remaining), stacks),
            unpack(COLORS[rec.state] or COLORS.soon)
    end
    return rec.state, 1, 1, 1
end

local function ShowTooltip(button)
    local rec = button.rec
    if not rec or not GameTooltip then return end
    local now = GetTime()
    GameTooltip:SetOwner(button, "ANCHOR_BOTTOM")
    GameTooltip:AddLine(rec.buffName or rec.entry.label, 1, 0.82, 0)
    local text, r, g, b = StateLine(rec, now)
    if rec.unit and rec.unit ~= "player" and rec.who then text = ("%s: %s"):format(rec.who, text) end
    GameTooltip:AddLine(text, r, g, b, true)
    if rec.tanks then
        local list = {}
        for _, t in ipairs(rec.tanks) do list[#list + 1] = t.why and ("%s (%s)"):format(tostring(t.name), t.why) or tostring(t.name) end
        GameTooltip:AddLine((#list > 1 and L["For the tanks: %s."] or L["For the tank: %s."]):format(table.concat(list, "; ")), 0.7, 0.85, 1, true)
    elseif rec.entry.targets == "mana" and rec.targets then
        GameTooltip:AddLine(L["For mana users in your group (healers first)."], 0.7, 0.85, 1, true)
    end
    if rec.targets and #rec.targets > 1 then
        local others = {}
        for i = 2, #rec.targets do
            local t = rec.targets[i]
            others[#others + 1] = ("%s (%s)"):format(tostring(t.who), t.state == "missing" and L["missing"] or ns.Clock((t.remaining or 0)))
        end
        GameTooltip:AddLine((L["Next: %s"]):format(table.concat(others, ", ")), 0.8, 0.8, 0.8, true)
    end
    if rec.frozen then
        GameTooltip:AddLine((L["Buffs can't be read right now (%s): this is the last known state."]):format(tostring(ns.Rules.frozenWhy or "?")),
             0.7, 0.7, 0.7, true)
    end
    if rec.entry.kind == "food" and rec.use and rec.use.xp then
        GameTooltip:AddLine(L["Nutritious food: +5% XP from kills while Well Fed."], 0.5, 1, 0.5, true)
    end
    -- what to bring: the flask for your raid role, Mana Oil for healers
    if rec.entry.kind == "flask" and rec.want and not (rec.use and rec.use.item == rec.want.item) then
        GameTooltip:AddLine((L["%s drink %s (%s)."]):format(ns.Data.ROLE_TEXT[rec.role] or L["You"], rec.want.name,
            rec.want.what), 0.5, 1, 0.5, true)
    end
    if rec.trinkets then
        for _, t in ipairs(rec.trinkets) do
            GameTooltip:AddLine((L["%s (trinket %d)%s"]):format(t.name, t.slot - 12, t.what and (": " .. t.what) or ""),
                1, 1, 1, true)
        end
        GameTooltip:AddLine(L["Swap it for a raid trinket before the pull (character window)."], 0.5, 1, 0.5, true)
        GameTooltip:AddLine(L["Not a mistake? /syb trinket 1 or 2 stops this warning for that trinket."], 0.7, 0.7, 0.7, true)
    end
    if rec.betterOil then
        local o = rec.betterOil
        GameTooltip:AddLine(rec.use and (L["Healing? %s (%s) does more for your mana than %s."]):format(o.name, o.what, rec.use.name)
            or (L["Healers: bring %s (%s)."]):format(o.name, o.what), 0.5, 1, 0.5, true)
    end
    local action = ActionText(rec)
    if action then
        GameTooltip:AddLine((L["Left-click: %s."]):format(action), 0.2, 1, 0.2, true)
        if ns.Yes(IsMounted) and (rec.entry.kind == "bedroll" or rec.entry.kind == "food") then
            GameTooltip:AddLine(L["Dismount first."], 1, 0.5, 0.2)
        end
        if rec.entry.kind == "bedroll" and ns.Yes(IsResting) then
            GameTooltip:AddLine(L["The bag can't be unrolled in inns and cities."], 1, 0.5, 0.2, true)
        end
    elseif rec.entry.kind == "bedroll" and not rec.frozen then
        if rec.use and rec.use.cooldown and rec.use.cooldown > 0 then
            GameTooltip:AddLine((L["Your bag is ready again in %s."]):format(ns.Clock(rec.use.cooldown)), 0.8, 0.8, 0.8)
        else
            GameTooltip:AddLine(L["You have no Cozy Sleeping Bag: ask your group to unroll one."], 0.8, 0.8, 0.8, true)
        end
    elseif rec.entry.kind == "itembuff" and not rec.frozen and rec.use and rec.use.cooldown and rec.use.cooldown > 0 then
        GameTooltip:AddLine((L["The %s is ready again in %s."]):format(rec.entry.label, ns.Clock(rec.use.cooldown)), 0.8, 0.8, 0.8)
    elseif rec.entry.kind == "other" then
        GameTooltip:AddLine(L["Watched buff: refresh it yourself (/syb options to change how it's watched)."], 0.8, 0.8, 0.8, true)
    end
    GameTooltip:AddLine(L["Right-click: snooze 10 min. Shift+right-click: hide until the buff is back."], 0.6, 0.6, 0.6, true)
    local dragKey = Disp.DragKey()
    if dragKey then GameTooltip:AddLine((L["%s+drag: move the rows."]):format(dragKey.label), 0.6, 0.6, 0.6, true) end
    GameTooltip:Show()
end

local function CreateButton(i)
    local b = CreateFrame("Button", "StackYourBuffsButton" .. i, holder, "SecureActionButtonTemplate")
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b:SetAttribute("useOnKeyDown", false)
    b:Hide()

    b.border = b:CreateTexture(nil, "BACKGROUND")
    b.border:SetTexture("Interface\\Buttons\\WHITE8x8")
    b.border:SetPoint("TOPLEFT", -2, 2)
    b.border:SetPoint("BOTTOMRIGHT", 2, -2)

    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetAllPoints()
    b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

    b.glow = b:CreateTexture(nil, "OVERLAY")
    b.glow:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
    b.glow:SetBlendMode("ADD")
    b.glow:SetPoint("CENTER")
    b.pulse = b.glow:CreateAnimationGroup()
    b.pulse:SetLooping("BOUNCE")
    b.fade = b.pulse:CreateAnimation("Alpha")
    b.fade:SetFromAlpha(0.15)
    b.fade:SetToAlpha(1)
    b.fade:SetDuration(0.8)

    b.stacks = b:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
    b.stacks:SetPoint("TOPRIGHT", -1, -2)

    b.bar = CreateFrame("StatusBar", nil, b)
    b.bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
    b.bar:SetPoint("TOPLEFT", b, "BOTTOMLEFT", 0, -3)
    b.bar:SetPoint("TOPRIGHT", b, "BOTTOMRIGHT", 0, -3)
    b.bar:SetHeight(3)
    b.bar:SetMinMaxValues(0, 1)
    b.barBg = b.bar:CreateTexture(nil, "BACKGROUND")
    b.barBg:SetAllPoints()
    b.barBg:SetColorTexture(0, 0, 0, 0.6)

    b.text = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    b.text:SetPoint("TOP", b.bar, "BOTTOM", 0, -1)

    b:SetScript("OnEnter", function(self) if not Disp.dragging then ns.SafeCall("tooltip", ShowTooltip, self) end end)
    b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
    b:RegisterForDrag("LeftButton")
    b:SetScript("OnDragStart", function() if Disp.DragKeyDown() then ns.SafeCall("drag", Disp.StartDrag) end end)
    b:SetScript("OnDragStop", function() ns.SafeCall("drag", Disp.StopDrag) end)
    b:SetScript("PostClick", function(self, mouse)
        ns.SafeCall("click", function()
            local rec = self.rec
            if not rec then return end
            if mouse == "LeftButton" and Disp.DragKeyDown() then return end   -- a drag-key click doesn't act
            local label = rec.buffName or rec.entry.label
            if mouse == "RightButton" then
                if IsShiftKeyDown() then ns.Rules.Hide(rec.key, label) else ns.Rules.Snooze(rec.key, 600, label) end
            else
                log.info("Clicked %s (%s): %s", rec.key, rec.state, tostring(ActionText(rec) or "no action"))
                if not ActionText(rec) and not ns.InLockdown() then
                    if rec.frozen then
                        ns.Print(L["Buffs can't be read here (%s); nothing to do from the icon."], tostring(ns.Rules.frozenWhy))
                    elseif rec.entry.kind == "food" then
                        ns.Print(L["No Well Fed food in your bags. Cook or buy some: nutritious food gives +5% kill XP."])
                    end
                end
                ns.After(1, "clickRefresh", function() ns.Auras.Changed("click") end)
            end
        end)
    end)
    return b
end

for i = 1, POOL do Disp.buttons[i] = CreateButton(i) end

-- Secure attributes for the left click (out of combat only).
local function SetAction(b, rec)
    b:SetAttribute("type1", nil)
    b:SetAttribute("spell1", nil)
    b:SetAttribute("item1", nil)
    b:SetAttribute("macrotext1", nil)
    b:SetAttribute("unit1", nil)
    if not rec or rec.frozen or rec.test then return end
    if rec.cast and rec.cast.castId then
        b:SetAttribute("type1", "spell")
        b:SetAttribute("spell1", rec.cast.castId)
        if rec.entry.kind == "spell" then b:SetAttribute("unit1", rec.unit or "player") end
    elseif rec.use and rec.use.item and not (rec.use.cooldown and rec.use.cooldown > 0) then
        if rec.use.slot then
            b:SetAttribute("type1", "macro")
            b:SetAttribute("macrotext1", ("/use item:%d\n/use %d"):format(rec.use.item, rec.use.slot))
        else
            b:SetAttribute("type1", "item")
            b:SetAttribute("item1", "item:" .. rec.use.item)
        end
    end
end

-- Visuals only (allowed in combat).
local function Paint(b, rec, now)
    local state = rec.frozen and "frozen" or rec.state
    local c = COLORS[state] or COLORS.soon
    b.border:SetVertexColor(c[1], c[2], c[3], 1)
    b.glow:SetVertexColor(c[1], c[2], c[3])
    b.icon:SetTexture(rec.icon or 134400)
    b.icon:SetDesaturated(rec.state == "missing" and not rec.cast and not rec.use and rec.entry.kind ~= "other")
    local period = not rec.frozen and PULSE[rec.state]
    if period then
        if b.period ~= period then
            b.pulse:Stop()
            b.fade:SetDuration(period)
            b.period = period
        end
        b.glow:Show()
        if not b.pulse:IsPlaying() then b.pulse:Play() end
    else
        b.pulse:Stop()
        b.glow:Hide()
        b.period = nil
    end
    b.stacks:SetText(rec.stacks and (rec.stacks .. "/3") or (rec.charges and rec.charges > 0 and rec.charges)
        or (rec.count and rec.count > 1 and rec.count) or "")
    local remaining = rec.expires and (rec.expires - now)
    if remaining and rec.duration and rec.duration > 0 and rec.state ~= "missing" then
        b.bar:Show()
        b.bar:SetValue(math.max(0, math.min(1, remaining / rec.duration)))
        b.bar:SetStatusBarColor(c[1], c[2], c[3])
    else
        b.bar:Hide()
    end
    local text
    if rec.state == "missing" then
        local e = rec.entry
        text = rec.lostAt and L["GONE"] or (e.kind == "food" and (rec.use and L["EAT"] or L["NO FOOD"]))
            or (e.kind == "flask" and (rec.use and L["DRINK"] or L["NO FLASK"]))
            or (e.kind == "poison" and not rec.use and L["NO OIL"])
            or (e.kind == "trinket" and L["SWAP"])
            or (e.kind == "bedroll" and L["UNROLL"]) or (e.verb and rec.use and e.verb) or (rec.cast and L["CAST"]) or (rec.use and L["APPLY"]) or L["MISSING"]
    elseif remaining then
        text = ns.Short(remaining)
    end
    -- a group buff for someone else: their name instead of CAST / the timer
    if rec.unit and rec.unit ~= "player" and rec.who then
        text = ns.Cut(rec.who, 9) .. (rec.state ~= "missing" and remaining and (" " .. ns.Short(remaining)) or "")
    end
    b.text:SetText(text or "")
    b.text:SetTextColor(c[1], c[2], c[3])
end

---------------------------------------------------------------------------
-- Layout
---------------------------------------------------------------------------
function Disp.ApplyLayout()
    if ns.InLockdown() then return ns.AfterCombat("layout", Disp.ApplyLayout) end
    local s = ns.db.settings
    local p = s.point
    holder:ClearAllPoints()
    holder:SetPoint(p[1], UIParent, p[2], p[3], p[4])
    holder:SetScale(s.scale)
    local size = s.iconSize
    local dragKey = Disp.DragKey()
    for i, b in ipairs(Disp.buttons) do
        -- With the drag key held, a left click does nothing (secure buttons read "alt-type1" before "type1";
        -- an action type that doesn't exist is ignored), so a short Alt+click can't cast by accident.
        for _, key in pairs(Disp.DRAG_KEYS) do b:SetAttribute(key.prefix .. "type1", nil) end
        if dragKey then b:SetAttribute(dragKey.prefix .. "type1", "sybmove") end
        b:SetSize(size, size)
        b.glow:SetSize(size * 1.9, size * 1.9)
        b:ClearAllPoints()
        b:SetPoint("LEFT", holder, "LEFT", (i - 1) * (size + GAP), 0)
    end
    holder:SetHeight(size)
    mover:ClearAllPoints()
    mover:SetPoint("TOPLEFT", holder, "TOPLEFT", -6, 6)
    mover:SetPoint("BOTTOMRIGHT", holder, "BOTTOMRIGHT", 6, -22)
    ns.Fire("LAYOUT_DONE")
end

local current = {}       -- records shown, by button index
local testUntil = 0

local function Apply(list)
    if ns.InLockdown() then
        ns.AfterCombat("display", function() Apply(ns.Rules.reminders) end)
        return
    end
    local s = ns.db.settings
    local size = s.iconSize
    local n = math.min(#list, POOL)
    for i, b in ipairs(Disp.buttons) do
        local rec = list[i]
        if i <= n then
            local old = current[i]
            b.rec = rec
            -- attributes only when the action changed (cheap, and keeps a click in flight working)
            local sig = rec.frozen and "frozen" or (rec.cast and ("s" .. tostring(rec.cast.castId) .. "@" .. tostring(rec.unit or "player")))
                or (rec.use and ("i" .. tostring(rec.use.item) .. ":" .. tostring(rec.use.slot) .. ":" ..
                tostring(rec.use.cooldown and rec.use.cooldown > 0))) or "none"
            if b.sig ~= sig or not old then
                SetAction(b, rec)
                b.sig = sig
            end
            current[i] = rec
            b:Show()
            -- the reminder under the mouse changed (next target, new state): refresh its tooltip
            if old ~= rec and GameTooltip and GameTooltip:IsShown() and GameTooltip.GetOwner and GameTooltip:GetOwner() == b then
                ns.SafeCall("tooltip", ShowTooltip, b)
            end
        else
            current[i] = nil
            b.rec = nil
            if b:IsShown() then
                b:Hide()
                SetAction(b, nil)
                b.sig = nil
            end
        end
    end
    if not mover:IsShown() then
        holder:SetWidth(math.max(1, n * (size + GAP) - GAP))
    else
        holder:SetWidth(math.max(size * 4, n * (size + GAP) - GAP))
    end
    Disp.Repaint()
end

function Disp.Repaint()
    local now = GetTime()
    for i, b in ipairs(Disp.buttons) do
        if b:IsShown() and b.rec then Paint(b, b.rec, now) end
    end
    local frozen = ns.Rules.frozen and #ns.Rules.reminders > 0
    frozenText:SetText(frozen and (L["buffs can't be read: %s"]):format(tostring(ns.Rules.frozenWhy)) or "")
    pcall(holder.SetAlpha, holder, frozen and 0.6 or 1)
end

ns.Listen("REMINDERS", function(list)
    if GetTime() < testUntil then return end
    Apply(list)
end)

-- smooth timers between evaluations
local acc = 0
holder:SetScript("OnUpdate", function(_, elapsed)
    -- the icon being dragged can be hidden mid-drag (its reminder got fixed): stop when the button is released
    if Disp.dragging and IsMouseButtonDown and not IsMouseButtonDown("LeftButton") then ns.SafeCall("drag", Disp.StopDrag) end
    acc = acc + elapsed
    if acc < 0.25 then return end
    acc = 0
    ns.SafeCall("repaint", Disp.Repaint)
end)

---------------------------------------------------------------------------
-- Test preview and move mode
---------------------------------------------------------------------------
ns.Listen("TEST", function()
    if ns.InLockdown() then return ns.Print(L["Not in combat."]) end
    local now = GetTime()
    local B = D.BEDROLL
    local food = D.byKey.FOOD
    local list = {
        { key = "TEST1", entry = D.byKey.BEDROLL, state = "final", expires = now + 170, duration = B.duration, stacks = 3,
          icon = B.icon, buffName = B.localName, test = true },
        { key = "TEST2", entry = food, state = "missing", icon = 133971, buffName = D.WELL_FED.localName, test = true,
          use = { item = 0, name = L["Roasted Boar Meat"], count = 12, xp = true } },
        { key = "TEST3", entry = D.byKey.BEDROLL, state = "low", expires = now + 6000, duration = B.duration, stacks = 1,
          icon = B.icon, buffName = B.localName, test = true },
        { key = "TEST4", entry = food, state = "soon", expires = now + 150, duration = 900, icon = D.WELL_FED.icon,
          buffName = D.WELL_FED.localName, test = true },
        { key = "TEST5", entry = { kind = "spell", label = L["Class buff"] }, state = "missing", icon = 135932,
          buffName = D.byKey.MAGE_INTELLECT.label, test = true, cast = { name = D.byKey.MAGE_INTELLECT.label } },
    }
    testUntil = now + 20
    Apply(list)
    ns.Print(L["Preview for 20 s: final warning, food to eat, bedroll below 3/3, expiring soon, missing class buff. Clicks do nothing in the preview."])
    ns.Fire("TEST_ASK")
    ns.After(20.1, "testEnd", function()
        testUntil = 0
        Apply(ns.Rules.reminders)
    end)
end)

ns.Listen("SET_LOCKED", function(locked)
    if ns.InLockdown() then return ns.Print(L["Not in combat."]) end
    ns.db.settings.locked = locked
    if locked then mover:Hide() else mover:Show() end
    Apply(ns.Rules.reminders)
    ns.Fire("ASK_LOCKED", locked)
    local dragKey = Disp.DragKey()
    ns.Print(locked and L["Rows locked."] or L["Drag the blue boxes to move the rows. /syb lock when done."]
        .. (dragKey and (L[" Any time: %s+drag an icon."]):format(dragKey.label) or ""))
end)

ns.Listen("LAYOUT", Disp.ApplyLayout)
ns.Listen("LOADED", function()
    Disp.ApplyLayout()
    if not ns.db.settings.locked then mover:Show() end
end)
