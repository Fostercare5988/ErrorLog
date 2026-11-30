-- !ErrorLog: every Lua error, kept across sessions (/err), and the stutter
-- profiler (/lag, Profiler.lua). Its page is in ClassicAPI's Settings window
-- (AddOn Options > !ErrorLog). Doc headings are ClassicAPI's docs/API.md.
if not CLASSIC_API_VERSION then error("!ErrorLog needs ClassicAPI.", 0) end

local _, EL = ...
ErrorLog_DB = ErrorLog_DB or {} -- restored first: LoadSavedVariablesFirst
local db = ErrorLog_DB
EL.db = db

-- Every saved key this addon owns; one sweep clears the rest (KNOWN_PATTERNS KP-64).
local OWNED = { profile = true, minimap = true, minimapAngle = true, session = true, errors = true,
    hitches = true, slow = true, seconds = true, cpu = true, garbage = true, garbageBy = true,
    coverage = true, addons = true, game = true }
for key in pairs(db) do if not OWNED[key] then db[key] = nil end end
for _, key in ipairs({ "errors", "hitches", "slow" }) do
    if type(db[key]) ~= "table" then db[key] = {} end
end
db.profile = db.profile == true
if type(db.minimap) ~= "boolean" then db.minimap = true end
if type(db.minimapAngle) ~= "number" then db.minimapAngle = 137 end
db.session = (tonumber(db.session) or 0) + 1
local session = db.session
EL.session = session

local MAX_ERRORS = 100

function EL.Print(text) DEFAULT_CHAT_FRAME:AddMessage("|cffff9e38!ErrorLog:|r " .. text) end

-- A repeat costs one lookup: an addon can raise the same error every frame.
local byMsg = {}
for _, e in ipairs(db.errors) do byMsg[e.msg] = e end

function EL.Unseen()
    local n = 0
    for _, e in ipairs(db.errors) do if not e.seen then n = n + 1 end end
    return n
end

-- Newest first, for the window and before the list is cut.
function EL.SortErrors() table.sort(db.errors, function(a, b) return a.last > b.last end) end

-- The counter: the unread errors, or P while the profiler runs; hidden otherwise.
local counter = CreateFrame("Button", "ErrorLogButton", UIParent)
counter:SetSize(28, 28)
counter:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -200, -10)
counter:SetFrameStrata("HIGH")
counter:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", tile = true, tileSize = 16, edgeSize = 14,
    insets = { left = 3, right = 3, top = 3, bottom = 3 } })
counter:SetMovable(true)
counter:SetClampedToScreen(true)
counter:RegisterForDrag("LeftButton")
counter:SetScript("OnDragStart", function() this:StartMoving() end)
counter:SetScript("OnDragStop", function() this:StopMovingOrSizing() end)
counter:SetScript("OnClick", function() EL.OpenErrors() end)
counter:SetScript("OnEnter", function()
    GameTooltip:SetOwner(this, "ANCHOR_BOTTOMLEFT")
    GameTooltip:SetText("!ErrorLog")
    GameTooltip:AddLine(EL.Unseen() .. " unread. Click: errors. Drag: move.", 1, 1, 1)
    if db.profile then GameTooltip:AddLine("The stutter profiler is on: /lag off stops it.", 1, 0.65, 0.15) end
    GameTooltip:Show()
end)
counter:SetScript("OnLeave", function() GameTooltip:Hide() end)
local count = counter:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
count:SetPoint("CENTER", counter, "CENTER", 0, 0)

-- The open page first (it marks the error it shows as read), then the counter.
-- `fromError`: a new or returning error, which keeps the page being read.
function EL.Changed(fromError)
    if EL.Refresh then EL.Refresh(fromError) end
    local n = EL.Unseen()
    if n > 0 then
        count:SetText(n)
        counter:SetBackdropColor(0.55, 0.05, 0.05, 0.9)
        counter:SetBackdropBorderColor(1, 0.3, 0.3, 1)
    else
        count:SetText("P")
        counter:SetBackdropColor(0.55, 0.32, 0.02, 0.9)
        counter:SetBackdropBorderColor(1, 0.65, 0.15, 1)
    end
    counter:SetShown(n > 0 or db.profile)
end

local function Record(msg, stack, locals)
    local now = date("%Y-%m-%d %H:%M:%S")
    local e = byMsg[msg]
    if e then
        e.count, e.last, e.lastSession = e.count + 1, now, session
        -- The one on the open page stays read: an OnUpdate error repeats every frame.
        if e.seen and e ~= (EL.Reading and EL.Reading()) then
            e.seen = nil
            EL.Print("again in " .. e.addon .. " (x" .. e.count .. ") - /err")
            EL.Changed(true)
        end
        return
    end
    local addon = string.match(msg, "AddOns\\([^\\]+)\\") or string.match(stack, "AddOns\\([^\\]+)\\") or "?"
    e = { msg = msg, stack = stack, locals = locals, addon = addon, count = 1, first = now, last = now,
        zone = GetRealZoneText() or "?", session = session, lastSession = session }
    table.insert(db.errors, 1, e)
    byMsg[msg] = e
    if #db.errors > MAX_ERRORS then
        EL.SortErrors()
        byMsg[table.remove(db.errors).msg] = nil
    end
    EL.Print("new error in " .. addon .. " - /err")
    EL.Changed(true)
end

-- Never passed on: ClassicAPI's error window stays shut (the user's order, 2026-11-22).
-- The stack and locals are of the code that failed, read only for a new message
-- (### GetCallstackHeight() / GetErrorCallstackHeight(), ### debuglocals); a
-- direct call of the handler has no error height and no locals.
seterrorhandler(function(msg)
    msg = tostring(msg)
    local stack, locals = "", nil
    if not byMsg[msg] then
        local height = GetErrorCallstackHeight()
        if height then
            local level = GetCallstackHeight() - height + 1
            stack, locals = debugstack(level, 14, 0), debuglocals(level, true)
        else
            stack = debugstack(2, 14, 0)
        end
    end
    pcall(Record, msg, stack or "", locals) -- the logger itself must never raise
end)

function EL.ClearErrors()
    db.errors, byMsg = {}, {}
    EL.Changed()
end
EL.Changed()

SettingsRegistrar:AddRegistrant(function()
    local category, layout = Settings.RegisterVerticalLayoutCategory("!ErrorLog")
    local profile = Settings.RegisterAddOnSetting(category, "ErrorLog_profile", "profile", db,
        Settings.VarType.Boolean, "Stutter profiler", false)
    -- Its hooks go in at load: a change reloads the UI.
    profile:SetValueChangedCallback(function(_, on) if on ~= EL.profiling then ReloadUI() end end)
    Settings.CreateCheckbox(category, profile,
        "Saves every frame over 100 ms and what ran in it. It slows the game a little: turning it on or off reloads the UI.")
    local minimap = Settings.RegisterAddOnSetting(category, "ErrorLog_minimap", "minimap", db,
        Settings.VarType.Boolean, "Minimap button", true)
    minimap:SetValueChangedCallback(function() EL.MinimapButton() end)
    Settings.CreateCheckbox(category, minimap, "Click: errors. Right-click: stutter report. Drag: move.")
    layout:AddInitializer(CreateSettingsButtonInitializer("Errors", "Show",
        function() EL.OpenErrors() end, "Every error kept, newest first (/err).", true))
    layout:AddInitializer(CreateSettingsButtonInitializer("Stutter report", "Show",
        function() EL.OpenStutters() end, "The stutters, garbage and CPU per addon (/lag).", true))
    Settings.RegisterAddOnCategory(category)
end)

SLASH_ERRORLOG1 = "/err"
SlashCmdList.ERRORLOG = function(text)
    if string.lower(text or "") == "clear" then
        EL.ClearErrors()
        EL.Print("errors cleared.")
    else
        EL.OpenErrors()
    end
end
