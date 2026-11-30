-- !ErrorLog: one window, two pages: the errors, newest first, and the stutter
-- report. Copy puts the page on the clipboard as plain text
-- (### CopyToClipboard). The text is a font string, which never takes the
-- keyboard. Escape closes the window; the client keeps its place.
local _, EL = ...
local db = EL.db
if not db then return end

local BACKDROP = { bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", tile = true, tileSize = 16, edgeSize = 14,
    insets = { left = 3, right = 3, top = 3, bottom = 3 } }

local w = CreateFrame("Frame", "ErrorLogWindow", UIParent)
w:SetSize(620, 420)
w:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
w:SetFrameStrata("DIALOG")
w:SetBackdrop(BACKDROP)
w:SetBackdropColor(0.06, 0.06, 0.08, 0.95)
w:SetBackdropBorderColor(0.55, 0.55, 0.6, 1)
w:EnableMouse(true)
w:SetMovable(true)
w:SetClampedToScreen(true)
w:RegisterForDrag("LeftButton")
w:SetScript("OnDragStart", function() this:StartMoving() end)
w:SetScript("OnDragStop", function() this:StopMovingOrSizing() end)
w:Hide()
table.insert(UISpecialFrames, "ErrorLogWindow")

local title = w:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
title:SetPoint("TOPLEFT", w, "TOPLEFT", 14, -12)
local sub = w:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -4)
sub:SetTextColor(0.7, 0.7, 0.7)
CreateFrame("Button", nil, w, "UIPanelCloseButton"):SetPoint("TOPRIGHT", w, "TOPRIGHT", -2, -2)

local scroll = CreateFrame("ScrollFrame", "ErrorLogScroll", w, "UIPanelScrollFrameTemplate")
scroll:SetPoint("TOPLEFT", w, "TOPLEFT", 16, -56)
scroll:SetPoint("BOTTOMRIGHT", w, "BOTTOMRIGHT", -34, 42)
local body = CreateFrame("Frame", nil, scroll)
body:SetSize(566, 1)
scroll:SetScrollChild(body)
local text = body:CreateFontString(nil, "OVERLAY", "ChatFontNormal")
text:SetPoint("TOPLEFT", body, "TOPLEFT", 0, 0)
text:SetWidth(566)
text:SetJustifyH("LEFT")

local mode, index, shown, showing = "errors", 1, "", nil

local function Button(label, width, onClick)
    local b = CreateFrame("Button", nil, w, "UIPanelButtonTemplate")
    b:SetSize(width, 22)
    b:SetText(label)
    b:SetScript("OnClick", onClick)
    return b
end

local function Details(e)
    local seen = e.session == e.lastSession and e.session or (e.session .. " to " .. e.lastSession)
    return table.concat({ e.msg, "", "Addon:    " .. e.addon,
        "Seen:     " .. e.count .. "x, first " .. e.first .. ", last " .. e.last,
        "Zone:     " .. e.zone,
        "Session:  " .. seen .. (e.lastSession == EL.session and "  (this session)" or ""),
        "", "Stack:", e.stack ~= "" and e.stack or "(none)", "", "Locals:", e.locals or "(none)" }, "\n")
end

-- The error on the open page, if any.
function EL.Reading() return w:IsShown() and mode == "errors" and showing or nil end

local switch, newer, older
-- Draws the page shown; nothing while the window is closed. A new error
-- (`fromError`) leaves the report alone and keeps the error being read in view.
function EL.Refresh(fromError)
    if not w:IsShown() or (fromError and mode == "report") then return end
    switch:SetText(mode == "report" and "Errors" or "Stutters")
    if mode == "report" then
        local t, s
        t, s, shown = EL.Report()
        title:SetText(t)
        sub:SetText(s)
        newer:Disable()
        older:Disable()
    else
        local errors, here = db.errors, 0
        if fromError and showing then -- a new one went in above it
            for i, e in ipairs(errors) do if e == showing then index = i end end
        end
        index = math.max(1, math.min(index, #errors))
        for _, e in ipairs(errors) do if e.lastSession == EL.session then here = here + 1 end end
        local e = errors[index]
        showing = e
        if e then
            e.seen = true
            title:SetText("Error " .. index .. " of " .. #errors .. "  |cffaaaaaa" .. e.addon .. "|r")
            sub:SetText(here .. " seen this session, newest first.")
            shown = Details(e)
        else
            title:SetText("No errors")
            sub:SetText(db.profile and "The stutter profiler is on: /lag off stops it." or "Nothing has gone wrong.")
            shown = ""
        end
        if index > 1 then newer:Enable() else newer:Disable() end
        if index < #errors then older:Enable() else older:Disable() end
    end
    text:SetText(shown)
    body:SetHeight(math.max(text:GetStringHeight(), 1))
    scroll:UpdateScrollChildRect()
    if not fromError then scroll:SetVerticalScroll(0) end
end

local function Open(page)
    mode, index = page, 1
    if page == "errors" then EL.SortErrors() end
    w:Show()
    EL.Changed() -- the unread count, and the page drawn
end
function EL.OpenErrors() Open("errors") end
function EL.OpenStutters() Open("report") end

switch = Button("Stutters", 80, function() Open(mode == "report" and "errors" or "report") end)
switch:SetPoint("TOPRIGHT", w, "TOPRIGHT", -34, -10)
local clear = Button("Clear", 70, function()
    if mode == "report" then EL.ClearStutters() else EL.ClearErrors() end
    EL.Refresh()
end)
clear:SetPoint("BOTTOMRIGHT", w, "BOTTOMRIGHT", -12, 12)
older = Button("Older >", 80, function() index = index + 1; EL.Changed() end)
older:SetPoint("RIGHT", clear, "LEFT", -12, 0)
newer = Button("< Newer", 80, function() index = index - 1; EL.Changed() end)
newer:SetPoint("RIGHT", older, "LEFT", -4, 0)
local copy = Button("Copy", 70, function()
    if shown ~= "" then EL.Print("copied " .. CopyToClipboard(title:GetText() .. "\n" .. shown, true) .. " bytes.") end
end)
copy:SetPoint("BOTTOMLEFT", w, "BOTTOMLEFT", 12, 12)
