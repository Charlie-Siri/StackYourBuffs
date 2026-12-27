-- Core: namespace, saved variables, event dispatch, internal messages, shared helpers, slash commands.
local addonName, ns = ...
local L = ns.L

ns.name = addonName
ns.title = "Stack Your Buffs"
local log = ns.Logger("Core")

local DB_DEFAULTS = {
    version = 1,
    settings = {
        -- look
        iconSize = 40,
        scale = 1.0,
        point = { "TOP", "TOP", 0, -150 },   -- anchor on UIParent: point, relativePoint, x, y
        askPoint = nil,                      -- nil = under the main row
        locked = true,
        dragKey = "ALT",     -- hold it and drag any icon to move the rows: ALT, CTRL, SHIFT or OFF
        -- alerts
        sound = true,        -- one sound when a buff falls off, enters its final warning, or food is ready to eat
        bigText = true,      -- center-screen text for the important ones (bedroll final warning, buff lost)
        chat = true,         -- one chat line per event
        -- warning windows (minutes): "soon" = icon appears quietly, "final" = sound + chat
        bedrollLead = 10,
        bedrollFinal = 3,    -- the user asked for at least 3 min warning before the bedroll falls off
        foodLead = 3,
        foodFinal = 1,
        buffLead = 5,        -- class and weapon buffs: never more than 25% of the buff's duration
        buffFinal = 1,
        -- when to stay quiet
        hideXPInTowns = true,    -- food and bedroll reminders wait until you leave inns and cities
        hideShortInTowns = true, -- buffs under 10 min don't nag in inns and cities
        foodAtMaxLevel = false,  -- Well Fed reminders at the level cap (no XP bonus there)
        noFoodWarning = false,   -- show the food icon even when you have no Well Fed food in your bags
        -- party
        partyBuffs = true,       -- group buffs go to who needs them: Thorns on every tank, Intellect/Spirit on mana users
        askMode = "whisper",     -- whisper | party | off
        askCooldown = 60,        -- seconds between two requests for the same buff
        askWhisper = L["Hi! Could I get %s please? :)"],
        askParty = L["Could someone buff me with %s please? :)"],
        -- other buffs you get (camp, elixirs, world buffs...): default watch mode
        watchOthers = "chat",    -- off | chat | icon
        watchMinMinutes = 5,     -- only buffs lasting at least this long are watched
        -- trinkets: [itemID] = true (no stats: warn in raids) or false (fine), set with /syb trinket
        trinkets = {},
    },
}

local CHAR_DEFAULTS = {
    families = {},  -- [familyKey] = true/false: overrides the family's default on/off
    prefer = {},    -- [groupKey] = familyKey last cast/chosen (paladin aura, hunter aspect, shaman imbue...)
    watch = {},     -- [auraName] = "off" | "chat" | "icon" for other buffs
    seen = {},      -- [auraName] = { icon, duration, spellId, last } other long buffs seen on this character
    stats = { lost = 0, warned = 0 },
}

local function ApplyDefaults(target, defaults)
    for k, v in pairs(defaults) do
        if target[k] == nil then
            if type(v) == "table" then
                target[k] = {}
                ApplyDefaults(target[k], v)
            else
                target[k] = v
            end
        elseif type(v) == "table" and type(target[k]) == "table" then
            ApplyDefaults(target[k], v)
        end
    end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local eventFrame = CreateFrame("Frame")
local handlers = {}
local QUIET_EVENTS = {   -- too frequent to log each time; their handlers log what matters
    UNIT_AURA = true, BAG_UPDATE = true, BAG_UPDATE_DELAYED = true, GET_ITEM_INFO_RECEIVED = true,
    UNIT_INVENTORY_CHANGED = true, SPELL_UPDATE_COOLDOWN = true, BAG_UPDATE_COOLDOWN = true,
    GROUP_ROSTER_UPDATE = true, UNIT_SPELLCAST_SUCCEEDED = true, PLAYER_FLAGS_CHANGED = true,
    UNIT_FLAGS = true, UNIT_CONNECTION = true, PLAYER_XP_UPDATE = true,
}

-- Register a handler. Unknown events (API differences between clients) are logged and skipped instead of erroring.
function ns.On(event, fn)
    if not handlers[event] then
        local ok, err = pcall(eventFrame.RegisterEvent, eventFrame, event)
        if not ok then
            log.warn("Event %s not available on this client, handler skipped: %s", event, err)
            return false
        end
        handlers[event] = {}
    end
    table.insert(handlers[event], fn)
    return true
end

eventFrame:SetScript("OnEvent", function(_, event, ...)
    local list = handlers[event]
    if not list then return end
    if not QUIET_EVENTS[event] then
        log.debug("Event %s (%s, %s)", event, tostring((...)), tostring((select(2, ...))))
    end
    for i = 1, #list do
        ns.SafeCall("Event:" .. event, list[i], event, ...)
    end
end)

-- Internal messages between modules: ns.Listen("REEVALUATE", fn); ns.Fire("REEVALUATE", ...)
local listeners = {}
function ns.Listen(msg, fn)
    listeners[msg] = listeners[msg] or {}
    table.insert(listeners[msg], fn)
end
function ns.Fire(msg, ...)
    local list = listeners[msg]
    if not list then return end
    for i = 1, #list do ns.SafeCall("Msg:" .. msg, list[i], ...) end
end

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
local function StripColors(text)
    return (tostring(text):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end
ns.StripColors = StripColors

-- Chat message for the user; also recorded in the log.
function ns.Print(msg, ...)
    if select("#", ...) > 0 then msg = msg:format(...) end
    print("|cff66ccffStack Your Buffs|r: " .. msg)
    log.info("Chat: %s", StripColors(msg))
end

local timers = {}
-- Run fn once after `delay` seconds of quiet; repeated calls restart the wait.
function ns.Debounce(key, delay, fn)
    if timers[key] then timers[key]:Cancel() end
    timers[key] = C_Timer.NewTimer(delay, function()
        timers[key] = nil
        ns.SafeCall("Debounce:" .. key, fn)
    end)
end

-- C_Timer.After with errors logged.
function ns.After(delay, label, fn)
    C_Timer.After(delay, function() ns.SafeCall(label, fn) end)
end

-- Secret values: in combat (and in some instances) the client hands addons values Lua may not compare or do
-- arithmetic on. These return nil for them so the rest of the code can treat "secret" as "unknown".
local function IsSecret(v) return issecretvalue ~= nil and issecretvalue(v) == true end
ns.IsSecret = IsSecret
function ns.Value(v)
    if v ~= nil and not IsSecret(v) then return v end
    return nil
end
function ns.Num(v)
    if v == nil or IsSecret(v) or type(v) ~= "number" then return nil end
    return v
end
-- pcall(fn, ...) returning the first value when the call worked and the value is readable.
function ns.Read(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, v = pcall(fn, ...)
    if not ok then return nil end
    return ns.Value(v)
end
function ns.Yes(fn, ...)
    local v = ns.Read(fn, ...)
    return v == true or v == 1
end

-- Whether the client currently hides aura data from addons (Forever: in combat, and in dungeons/battlegrounds).
function ns.AurasSecret()
    local fn = C_Secrets and C_Secrets.ShouldAurasBeSecret
    if not fn then return false end
    local ok, v = pcall(fn)
    return ok and ns.Value(v) == true
end

-- Protected-action lockdown (secure buttons can't change in combat).
function ns.InLockdown()
    local fn = InCombatLockdown or (C_RestrictedActions and C_RestrictedActions.InCombatLockdown)
    return fn ~= nil and ns.Read(fn) == true
end
function ns.InCombat() return ns.InLockdown() or ns.Yes(UnitAffectingCombat, "player") end

-- Run fn now, or as soon as combat ends (latest call per key wins).
local deferred, deferOrder = {}, {}
function ns.AfterCombat(key, fn)
    if not ns.InLockdown() then return ns.SafeCall("AfterCombat:" .. key, fn) end
    if not deferred[key] then deferOrder[#deferOrder + 1] = key end
    deferred[key] = fn
end
local function RunDeferred()
    local order = deferOrder
    deferOrder = {}
    for _, key in ipairs(order) do
        local fn = deferred[key]
        deferred[key] = nil
        if fn then ns.SafeCall("AfterCombat:" .. key, fn) end
    end
end

function ns.Clock(s)
    s = math.max(0, math.floor((s or 0) + 0.5))
    if s >= 3600 then return ("%d:%02d:%02d"):format(math.floor(s / 3600), math.floor(s / 60) % 60, s % 60) end
    return ("%d:%02d"):format(math.floor(s / 60), s % 60)
end
-- Compact time for under an icon: 1h05, 12m, 0:45
function ns.Short(s)
    s = math.max(0, math.floor((s or 0) + 0.5))
    if s >= 3600 then return ("%dh%02d"):format(math.floor(s / 3600), math.floor(s / 60) % 60) end
    if s >= 600 then return ("%dm"):format(math.floor(s / 60)) end
    return ("%d:%02d"):format(math.floor(s / 60), s % 60)
end

function ns.ClassName(token)
    return (LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[token]) or token:sub(1, 1) .. token:sub(2):lower()
end
-- The first `count` letters of a name (accented letters are more than one byte).
function ns.Cut(name, count)
    return name:match("^" .. ("[%z\1-\127\194-\244][\128-\191]*"):rep(count)) or name
end

function ns.PlayerLevel() return ns.Num(ns.Read(UnitLevel, "player")) or 1 end
function ns.MaxLevel()
    local cap = ns.Num(ns.Read(GetMaxPlayerLevel)) or 60
    return ns.PlayerLevel() >= cap
end
function ns.PlayerClass()
    local ok, _, token = pcall(UnitClass, "player")
    return ok and ns.Value(token) or "UNKNOWN"
end

-- Sounds: SOUNDKIT names with numeric fallbacks.
local SOUNDS = {
    lost  = { "RAID_WARNING", 8959 },
    final = { "ALARM_CLOCK_WARNING_3", 12889 },
    food  = { "READY_CHECK", 8960 },
}
function ns.Sound(kind)
    if not ns.db.settings.sound then return end
    local s = SOUNDS[kind]
    if not s then return end
    local id = (SOUNDKIT and SOUNDKIT[s[1]]) or s[2]
    pcall(PlaySound, id, "Master")
    log.debug("Sound %s (%s)", kind, tostring(id))
end

-- Center-screen text, like a raid warning (only for the important events).
-- In its own frame: using RaidWarningFrame taints it, and Blizzard's boss messages then error on secret values.
local BIG_HOLD, BIG_FADE = 5, 1
local bigFrame = CreateFrame("Frame", "StackYourBuffsBigText", UIParent)
bigFrame:SetSize(800, 60)
bigFrame:SetPoint("TOP", UIParent, "TOP", 0, -270)
bigFrame:SetFrameStrata("HIGH")
bigFrame:Hide()
local bigLines = {} -- newest first
for i = 1, 2 do
    local fs = bigFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
    fs:SetPoint("TOP", 0, -(i - 1) * 30)
    fs:SetWidth(800)
    fs:SetWordWrap(false)
    bigLines[i] = { fs = fs, ends = 0 }
end

local function DrawBigText()
    local now, any = GetTime(), false
    for _, line in ipairs(bigLines) do
        local left = line.ends - now
        line.fs:SetShown(left > 0)
        if left > 0 then
            any = true
            line.fs:SetAlpha(math.min(1, left / BIG_FADE))
        end
    end
    if not any then bigFrame:Hide() end
end
bigFrame:SetScript("OnUpdate", DrawBigText)

function ns.BigText(text, r, g, b)
    if not ns.db.settings.bigText then return end
    local new, old = bigLines[1], bigLines[2]
    old.fs:SetText(new.fs:GetText() or "")
    old.fs:SetTextColor(new.fs:GetTextColor())
    old.ends = new.ends
    new.fs:SetText(text)
    new.fs:SetTextColor(r or 1, g or 0.8, b or 0.2)
    new.ends = GetTime() + BIG_HOLD + BIG_FADE
    bigFrame:Show()
    DrawBigText()
    log.debug("Big text: %s", text)
end

---------------------------------------------------------------------------
-- Loading
---------------------------------------------------------------------------
ns.On("ADDON_LOADED", function(_, name)
    if name ~= addonName then return end
    ns.InitLog()
    StackYourBuffsDB = StackYourBuffsDB or {}
    ApplyDefaults(StackYourBuffsDB, DB_DEFAULTS)
    StackYourBuffsCharDB = StackYourBuffsCharDB or {}
    ApplyDefaults(StackYourBuffsCharDB, CHAR_DEFAULTS)
    ns.db, ns.char = StackYourBuffsDB, StackYourBuffsCharDB
    local lines, level = ns.LogStats()
    log.info("Loaded v%s (log: %d lines, level %s)", C_AddOns and C_AddOns.GetAddOnMetadata
        and tostring(C_AddOns.GetAddOnMetadata(addonName, "Version")) or "?", lines, level)
    ns.Fire("LOADED")
end)

ns.On("PLAYER_LOGIN", function()
    local _, build, _, toc = pcall(GetBuildInfo)
    log.info("Login: %s level %d %s, build %s, interface %s, auras secret now: %s",
        tostring(ns.Read(UnitName, "player")), ns.PlayerLevel(), ns.PlayerClass(), tostring(build), tostring(toc),
        tostring(ns.AurasSecret()))
    ns.Fire("LOGIN")
end)

ns.On("PLAYER_REGEN_ENABLED", function()
    RunDeferred()
    ns.Fire("COMBAT", false)
end)
ns.On("PLAYER_REGEN_DISABLED", function() ns.Fire("COMBAT", true) end)

---------------------------------------------------------------------------
-- Slash commands
---------------------------------------------------------------------------
local HELP = {
    L["/syb - options window"],
    L["/syb status - what is tracked right now and why"],
    L["/syb trinket [1|2] - your trinkets; with 1 or 2, mark that one as having no stats (or not)"],
    L["/syb test - show a preview of every reminder for 20 s"],
    L["/syb move | lock - drag the reminder rows"],
    L["/syb dragkey alt|ctrl|shift|off - hold it and drag any icon to move the rows (default alt)"],
    L["/syb reset - put the rows back in their default place"],
    L["/syb unsnooze - bring back snoozed and hidden reminders"],
    L["/syb sound | bigtext | chat - toggle alerts"],
    L["/syb bedroll <minutes> - bedroll early warning (final warning stays at 3 min)"],
    L["/syb ask whisper|party|off - how buff requests are sent"],
    L["/syb party on|off - group buffs on the members who need them (Thorns on every tank, Intellect on mana users)"],
    L["/syb roles - who the addon thinks tanks, heals and deals damage, and why (worked out automatically)"],
    L["/syb auras - list your current buffs (names, ids, time left)"],
    L["/syb diag - check what this client supports"],
    "/syb log [n] | log level <lvl> | log echo [on|off] | log clear",
}

-- /syb trinket: what's in your trinket slots and whether it counts as "no stats"; /syb trinket 1|2 flips that
-- trinket's mark (saved for every character).
function ns.TrinketCommand(rest)
    local R = ns.Rules
    local n = tonumber(rest)
    if n == 1 or n == 2 then
        local slot = 12 + n
        local id = ns.Num(ns.Read(GetInventoryItemID, "player", slot))
        if not id then ns.Print(L["Nothing in trinket slot %d."], n) return end
        local noStats, known = R.NoStatTrinket(id)
        local name = R.TrinketName(id, known, slot)
        local listed = ns.Data.NO_STAT_TRINKETS[id] ~= nil
        -- flipping back to the built-in answer drops the mark instead of storing it
        local want = not noStats
        if want == listed then ns.db.settings.trinkets[id] = nil else ns.db.settings.trinkets[id] = want end
        ns.Print(want and L["%s now counts as a trinket with no stats: you'll be warned when you wear it in a raid."]
            or L["%s now counts as a real trinket: no warning for it."], name)
        R.Refresh("trinketMark")
        return
    end
    for i = 1, 2 do
        local id = ns.Num(ns.Read(GetInventoryItemID, "player", 12 + i))
        if id then
            local noStats, known = R.NoStatTrinket(id)
            local mark = ns.db.settings.trinkets[id]
            ns.Print(L["Trinket %d: %s%s%s."], i, R.TrinketName(id, known, 12 + i),
                noStats and L[" |cffff5555(no stats: warned in raids)|r"] or L[" (fine)"],
                mark ~= nil and L[" - your mark"] or "")
        else
            ns.Print(L["Trinket %d: empty."], i)
        end
    end
    ns.Print(L["/syb trinket 1 or 2 marks that trinket as having no stats, or clears it."])
end

local function Toggle(key, label, rest)
    local s = ns.db.settings
    if rest == "on" then s[key] = true elseif rest == "off" then s[key] = false else s[key] = not s[key] end
    ns.Print("%s: %s.", label, s[key] and L["on"] or L["off"])
end

local ASK_MODES = { whisper = L["whisper"], party = L["group chat"], off = L["off"] }

SLASH_STACKYOURBUFFS1 = "/syb"
SLASH_STACKYOURBUFFS2 = "/stackyourbuffs"
SlashCmdList.STACKYOURBUFFS = function(input)
    ns.SafeCall("Slash", function()
        input = input or ""
        log.info("Slash: /syb %s", input)
        local cmd, rest = input:match("^(%S*)%s*(.-)$")
        cmd = cmd:lower()
        if cmd == "" or cmd == "options" or cmd == "config" then
            ns.Fire("TOGGLE_OPTIONS")
        elseif cmd == "status" then
            ns.Fire("STATUS")
        elseif cmd == "test" then
            ns.Fire("TEST")
        elseif cmd == "move" or cmd == "unlock" then
            ns.Fire("SET_LOCKED", false)
        elseif cmd == "lock" then
            ns.Fire("SET_LOCKED", true)
        elseif cmd == "dragkey" or cmd == "drag" then
            local key = rest:upper():gsub("CONTROL", "CTRL")
            if key == "ALT" or key == "CTRL" or key == "SHIFT" or key == "OFF" then
                ns.db.settings.dragKey = key
                ns.Fire("LAYOUT")
                ns.Print(key == "OFF" and L["Dragging icons is off (/syb move still works)."]
                    or (L["Hold %s and drag any icon to move the rows."]):format(ns.Display.DRAG_KEYS[key].label))
            else
                local cur = ns.Display.DragKey()
                ns.Print(L["Drag key: %s. Use /syb dragkey alt|ctrl|shift|off."], cur and cur.label or L["off"])
            end
        elseif cmd == "reset" then
            ns.db.settings.point = { "TOP", "TOP", 0, -150 }
            ns.db.settings.askPoint = nil
            ns.Fire("LAYOUT")
            ns.Print(L["Reminder rows moved back to their default place."])
        elseif cmd == "unsnooze" then
            ns.Fire("UNSNOOZE")
        elseif cmd == "sound" then
            Toggle("sound", L["Sounds"], rest)
        elseif cmd == "bigtext" then
            Toggle("bigText", L["Center-screen text"], rest)
        elseif cmd == "chat" then
            Toggle("chat", L["Chat lines"], rest)
        elseif cmd == "bedroll" then
            local n = tonumber(rest)
            if n and n >= ns.db.settings.bedrollFinal and n <= 60 then
                ns.db.settings.bedrollLead = n
                ns.Print(L["Bedroll early warning at %d min left (final warning at %d min)."], n, ns.db.settings.bedrollFinal)
                ns.Fire("REEVALUATE", "setting")
            else
                ns.Print(L["Usage: /syb bedroll <%d-60>. Now %d min."], ns.db.settings.bedrollFinal, ns.db.settings.bedrollLead)
            end
        elseif cmd == "party" then
            Toggle("partyBuffs", L["Group buffs on the members who need them"], rest)
            ns.Rules.Refresh("partyBuffs")
        elseif cmd == "roles" or cmd == "tank" then
            ns.Print(ns.Roles.Describe())
        elseif cmd == "ask" then
            if rest == "whisper" or rest == "party" or rest == "off" then
                ns.db.settings.askMode = rest
                ns.Print(L["Buff requests: %s."], ASK_MODES[rest])
                ns.Fire("REEVALUATE", "setting")
            else
                ns.Print(L["Buff requests are sent by: %s. Use /syb ask whisper|party|off."], ASK_MODES[ns.db.settings.askMode])
            end
        elseif cmd == "trinket" or cmd == "trinkets" then
            ns.TrinketCommand(rest)
        elseif cmd == "auras" then
            ns.Fire("DUMP_AURAS")
        elseif cmd == "diag" then
            ns.Fire("DIAG")
        elseif cmd == "log" then
            ns.LogCommand(rest)
        else
            ns.Print(L["Commands:"])
            for _, line in ipairs(HELP) do print("  " .. line) end
        end
    end)
end
