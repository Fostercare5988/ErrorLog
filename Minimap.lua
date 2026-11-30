-- !ErrorLog: the minimap button. Click: the errors; right-click: the stutter
-- report; drag: round the minimap, the angle saved. The page's switch hides it.
-- AutoLazy's tray takes it in like any other minimap button.
local _, EL = ...
local db = EL.db
if not db then return end
local RADIUS = 80 -- UNVERIFIED with a square minimap (Tweaks): there the tray holds it

local button = CreateFrame("Button", "ErrorLog_Minimap", Minimap)

local function Place()
    local angle = math.rad(db.minimapAngle)
    button:ClearAllPoints()
    button:SetPoint("CENTER", Minimap, "CENTER", RADIUS * math.cos(angle), RADIUS * math.sin(angle))
end

-- While dragged only: the angle from the minimap's centre to the pointer.
local function Drag()
    local x, y = GetCursorPosition()
    local scale, cx, cy = Minimap:GetEffectiveScale(), Minimap:GetCenter()
    db.minimapAngle = math.floor(math.deg(math.atan2(y / scale - cy, x / scale - cx)) + 0.5)
    Place()
end

local function Tip()
    local n = EL.Unseen()
    GameTooltip:SetOwner(button, "ANCHOR_LEFT")
    GameTooltip:SetText("!ErrorLog")
    if n > 0 then
        GameTooltip:AddLine(n == 1 and "1 new error" or (n .. " new errors"), 1, 0.25, 0.25)
    else
        GameTooltip:AddLine("No new errors", 1, 0.62, 0.22)
    end
    if db.profile then GameTooltip:AddLine("The stutter profiler is on (/lag off stops it)", 1, 0.65, 0.15) end
    GameTooltip:AddLine("Click: errors. Right-click: stutter report. Drag: move.", 1, 1, 1)
    GameTooltip:Show()
end

button:SetSize(32, 32)
button:SetFrameStrata("MEDIUM")
button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
button:RegisterForDrag("LeftButton")
local icon = button:CreateTexture(nil, "BACKGROUND")
icon:SetSize(20, 20)
icon:SetPoint("CENTER", button, "CENTER", 0, 1)
icon:SetTexture("Interface\\AddOns\\!ErrorLog\\media\\ErrorLog-Icon") -- a warning sign
local border = button:CreateTexture(nil, "OVERLAY")
border:SetSize(54, 54)
border:SetPoint("TOPLEFT", button, "TOPLEFT", 0, 0)
border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
-- The button by GetMouseButtonClicked: ClassicAPI's chained OnClick may call the
-- handler with no arguments (seen in play, 2026-11-23).
button:SetScript("OnClick", function()
    GameTooltip:Hide()
    if GetMouseButtonClicked() == "RightButton" then EL.OpenStutters() else EL.OpenErrors() end
end)
button:SetScript("OnEnter", Tip)
button:SetScript("OnLeave", function() GameTooltip:Hide() end)
button:SetScript("OnDragStart", function() GameTooltip:Hide(); this:SetScript("OnUpdate", Drag) end)
button:SetScript("OnDragStop", function() this:SetScript("OnUpdate", nil) end)
button:SetScript("OnHide", function() this:SetScript("OnUpdate", nil) end)
Place()

function EL.MinimapButton() button:SetShown(db.minimap) end
EL.MinimapButton()
