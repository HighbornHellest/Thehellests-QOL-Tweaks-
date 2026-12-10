-- Reagent section of the ammo window: your current class's reagents (from the
-- class files) are shown to the right of the ammo, in the same window. Only
-- reagents you actually carry are shown. Counts turn red below the low reagent
-- warning: a % (main options page) of the "keep up to" amount on your class page.
-- Ammo.lua owns the window (position, scale, events) and calls
-- TQT.reagentSection.Layout while it refreshes.

local _, TQT = ...
local function W(action, fn) return TQT:Wrap(action, fn) end

local GetItemInfoInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
local GetItemCount = (C_Item and C_Item.GetItemCount) or GetItemCount

local buttons = {}

local function Target(r)
    return TQT.db.reagents[r.id] or r.target
end

-- Low = below the warning % (main options page) of the "keep up to" amount.
-- Reagents you don't auto-buy (amount 0) never warn.
local function IsLow(r, have)
    local pct = TQT.db.general.lowReagentPct or 10
    return have < Target(r) * pct / 100
end

local function Button_OnEnter(self)
    local r = self.reagent
    if not r then return end
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetItemByID(r.id)
    GameTooltip:AddLine(" ")
    local target = Target(r)
    if target > 0 then
        GameTooltip:AddLine(("Carrying %d, keeping up to %d"):format(self.have or 0, target), 1, 0.82, 0)
        if IsLow(r, self.have or 0) then
            GameTooltip:AddLine(("Below %d%% of that: running low"):format(TQT.db.general.lowReagentPct or 10), 1, 0.25, 0.25)
        end
    else
        GameTooltip:AddLine(("Carrying %d, not auto-bought"):format(self.have or 0), 1, 0.82, 0)
    end
    GameTooltip:Show()
end

-- parent: the window; size: button size; drag: { start = fn, stop = fn }
local function GetButton(i, parent, size, drag)
    local b = buttons[i]
    if b then return b end

    b = CreateFrame("Button", "TQTReagentButton" .. i, parent)
    b:SetSize(size, size)
    b:RegisterForDrag("LeftButton")
    b:SetScript("OnDragStart", W("moving the ammo window", drag.start))
    b:SetScript("OnDragStop", W("saving the ammo window position", drag.stop))
    b:SetScript("OnEnter", W("showing the reagent tooltip", Button_OnEnter))
    b:SetScript("OnLeave", GameTooltip_Hide)

    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetAllPoints()
    b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

    b.count = b:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
    b.count:SetPoint("BOTTOM", 0, 2)

    b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")

    buttons[i] = b
    return b
end

local function HideFrom(first)
    for i = first, #buttons do
        buttons[i]:Hide()
        buttons[i].reagent = nil
    end
end

TQT.reagentSection = {}

-- Places one button per carried reagent in parent, starting at x, spaced like
-- the ammo buttons. enabled = false hides them all. Returns how many it showed.
function TQT.reagentSection.Layout(parent, x, size, spacing, drag, enabled)
    if not enabled or not TQT.db then HideFrom(1); return 0 end
    local list = TQT.classReagents[TQT:GetClass()] or {}

    local n = 0
    for _, r in ipairs(list) do
        local have = GetItemCount(r.id) or 0
        if have > 0 then
            n = n + 1
            local b = GetButton(n, parent, size, drag)
            b.reagent, b.have = r, have
            b.icon:SetTexture(select(5, GetItemInfoInstant(r.id)) or "Interface\\Icons\\INV_Misc_QuestionMark")
            b.count:SetText(have)
            if IsLow(r, have) then
                b.count:SetTextColor(1, 0.25, 0.25)
            else
                b.count:SetTextColor(1, 1, 1)
            end
            b:ClearAllPoints()
            b:SetPoint("LEFT", parent, "LEFT", x + (n - 1) * (size + spacing), 0)
            b:Show()
        end
    end
    HideFrom(n + 1)
    return n
end
