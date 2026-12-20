-- Bag slot counter on the backpack button: "free/total" (or "used/total"),
-- colored by how much room is left: green plenty, yellow and orange getting
-- low, red nearly full. Only normal bags count; quivers, ammo pouches and
-- other special bags can't hold regular items, so they're left out.
-- Settings: TQT.db.general.bagCounter / bagCounterUsed (main options page).

local _, TQT = ...
local function W(action, fn) return TQT:Wrap(action, fn) end

local GetNumSlots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
local GetNumFreeSlots = (C_Container and C_Container.GetContainerNumFreeSlots) or GetContainerNumFreeSlots
local NUM_BAGS = NUM_BAG_SLOTS or 4

-- Color by the share of slots still free
local function Color(free, total)
    if total == 0 then return 1, 1, 1 end
    local pct = free / total
    if pct > 0.30 then return 0.2, 1, 0.2 end    -- green: plenty of room
    if pct > 0.15 then return 1, 0.95, 0.2 end   -- yellow: getting low
    if pct > 0.05 and free > 2 then return 1, 0.55, 0.1 end -- orange: low
    return 1, 0.2, 0.2                           -- red: (nearly) full
end

local function Count()
    local free, total = 0, 0
    for bag = 0, NUM_BAGS do
        local slots = GetNumSlots(bag) or 0
        if slots > 0 then
            local bagFree, bagType = GetNumFreeSlots(bag)
            if not bagType or bagType == 0 then -- 0 = normal bag
                free = free + (bagFree or 0)
                total = total + slots
            end
        end
    end
    return free, total
end

local text -- created on the backpack button once it exists

local function Update()
    local g = TQT.db and TQT.db.general
    if not g then return end
    if not text then
        local button = MainMenuBarBackpackButton
        if not button then return end
        -- Own holder frame a few levels above the button, so the bar art and
        -- the button's own textures can't cover the text
        local holder = CreateFrame("Frame", nil, button)
        holder:SetAllPoints(button)
        holder:SetFrameLevel(button:GetFrameLevel() + 10)
        text = holder:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
        text:SetPoint("BOTTOM", button, "BOTTOM", 0, 2) -- same spot as the ammo counts
        local font, size = text:GetFont()
        if font then text:SetFont(font, size or 10, "OUTLINE") end
    end

    -- The game's own free-slot number sits in the same corner; fade it out
    -- while ours is on (alpha, because the game re-shows it on every update).
    local blizzCount = MainMenuBarBackpackButtonCount or (MainMenuBarBackpackButton and MainMenuBarBackpackButton.Count)
    if blizzCount then blizzCount:SetAlpha(g.bagCounter and 0 or 1) end

    if not g.bagCounter then
        text:Hide()
        return
    end
    local free, total = Count()
    local shown = g.bagCounterUsed and (total - free) or free
    text:SetText(("%d/%d"):format(shown, total))
    text:SetTextColor(Color(free, total))
    text:Show()
end

local pending = false
local function QueueUpdate()
    if pending then return end
    pending = true
    C_Timer.After(0.1, W("updating the bag slot counter", function()
        pending = false
        Update()
    end))
end

-- Options.lua calls this when a bag counter setting changes
function TQT:RefreshBagCounter() Update() end

local frame = CreateFrame("Frame")
frame:RegisterEvent("PLAYER_ENTERING_WORLD")
frame:RegisterEvent("BAG_UPDATE")
frame:RegisterEvent("BAG_UPDATE_DELAYED")
frame:SetScript("OnEvent", function() QueueUpdate() end)

TQT:OnReady(QueueUpdate, "the bag slot counter")
