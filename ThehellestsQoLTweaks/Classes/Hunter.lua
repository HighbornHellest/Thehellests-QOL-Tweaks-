-- Hunter: AmmoCount, integrated. Shows ammo types in your bags (click one to
-- equip it) and tops ammo up at vendors. Only runs on hunters.
-- Settings live in TQT.db.hunter; slash commands are still /ammo.

local _, TQT = ...
TQT:DefineClass("HUNTER", {}) -- no reagents; ammo is handled below
if not TQT:IsClass("HUNTER") then return end
local AMMO_SLOT = INVSLOT_AMMO or 0
local BUTTON_SIZE = 36
local SPACING = 4
local PADDING = 6
local LOW_AMMO = 200

-- API compatibility (C_Container / C_Item on newer clients, globals on older)
local GetNumSlots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
local GetSlotItemID = (C_Container and C_Container.GetContainerItemID) or GetContainerItemID
local GetItemInfoInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
local GetItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
local EquipItemByName = (C_Item and C_Item.EquipItemByName) or EquipItemByName
local PROJECTILE_CLASS = (Enum and Enum.ItemClass and Enum.ItemClass.Projectile) or 6
local NUM_BAGS = math.max(NUM_BAG_SLOTS or 4, 4)

-- Returns stack count and icon for a bag slot, whichever API is available.
local function GetSlotInfo(bag, slot)
    if C_Container and C_Container.GetContainerItemInfo then
        local info = C_Container.GetContainerItemInfo(bag, slot)
        if info then return info.stackCount or 1, info.iconFileID end
        return 0
    end
    local texture, count = GetContainerItemInfo(bag, slot)
    return count or 0, texture
end

local db
local buttons = {}

local frame = CreateFrame("Frame", "AmmoCountFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
frame:SetSize(BUTTON_SIZE + PADDING * 2, BUTTON_SIZE + PADDING * 2)
frame:SetPoint("CENTER", UIParent, "CENTER", 0, -200)
frame:SetClampedToScreen(true)
frame:SetMovable(true)
frame:EnableMouse(true)
frame:RegisterForDrag("LeftButton")
frame:SetFrameStrata("MEDIUM")
if frame.SetBackdrop then
    frame:SetBackdrop({
        bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 12,
        insets = { left = 3, right = 3, top = 3, bottom = 3 },
    })
    frame:SetBackdropColor(0, 0, 0, 0.25)
    frame:SetBackdropBorderColor(0.6, 0.6, 0.6, 0.35)
end

local emptyText = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
emptyText:SetPoint("CENTER")
emptyText:SetText("No ammo")

-- The game's own layout cache would also store a dragged frame's position and
-- restore it after login, fighting our saved position. Opt out of it.
local function NotUserPlaced()
    if frame.SetUserPlaced and frame:IsUserPlaced() then frame:SetUserPlaced(false) end
    if frame.SetDontSavePosition then frame:SetDontSavePosition(true) end
end

local function SavePosition()
    -- Store the window's center relative to the screen center, in UIParent units.
    -- Independent of anchor points, window width and scale.
    local cx, cy = frame:GetCenter()
    if not cx then return end
    local s = frame:GetEffectiveScale() / UIParent:GetEffectiveScale()
    local ux, uy = UIParent:GetCenter()
    db.point, db.relPoint = "CENTER", "CENTER"
    db.x, db.y = cx * s - ux, cy * s - uy
    db.posVersion = 2
end

local function DefaultPosition()
    frame:ClearAllPoints()
    frame:SetPoint("CENTER", UIParent, "CENTER", 0, -200)
end

local function RestorePosition()
    NotUserPlaced()
    if not db or not db.point then return DefaultPosition() end
    frame:ClearAllPoints()
    if db.posVersion == 2 then
        local s = frame:GetEffectiveScale() / UIParent:GetEffectiveScale()
        frame:SetPoint("CENTER", UIParent, "CENTER", db.x / s, db.y / s)
    else
        frame:SetPoint(db.point, UIParent, db.relPoint or db.point, db.x or 0, db.y or 0)
    end
end

-- Changes scale while keeping the window centered on the same screen spot.
local function SetWindowScale(v)
    frame:SetScale(v)
    if db and db.point then RestorePosition() end
end

-- Falls back to the default position if the window ended up off screen.
local function EnsureOnScreen()
    if not frame:IsShown() then return end
    local l, b, w, h = frame:GetRect()
    local s = frame:GetEffectiveScale() / UIParent:GetEffectiveScale()
    local sw, sh = UIParent:GetSize()
    if not l or (l + w) * s < 10 or l * s > sw - 10 or (b + h) * s < 10 or b * s > sh - 10 then
        DefaultPosition()
        if db then db.point, db.relPoint, db.x, db.y, db.posVersion = nil, nil, nil, nil, nil end
    end
end

local function StartMove()
    if not db.locked then frame:StartMoving() end
end

local function StopMove()
    frame:StopMovingOrSizing()
    NotUserPlaced()
    SavePosition()
end

frame:SetScript("OnDragStart", StartMove)
frame:SetScript("OnDragStop", StopMove)

local function IsAmmo(itemID)
    local _, _, _, equipLoc, _, classID = GetItemInfoInstant(itemID)
    if equipLoc == "INVTYPE_AMMO" or classID == PROJECTILE_CLASS then
        return true
    end
    -- Fallback for clients where instant info is incomplete
    local _, _, _, _, _, _, _, _, fullEquipLoc, _, _, fullClassID = GetItemInfo(itemID)
    return fullEquipLoc == "INVTYPE_AMMO" or fullClassID == PROJECTILE_CLASS
end

-- Scans every slot of every bag. Returns a sorted list of ammo item IDs,
-- the equipped ammo ID, and tables of total counts and icons per item ID.
local function ScanAmmo()
    local counts, icons, list = {}, {}, {}
    for bag = 0, NUM_BAGS do
        local slots = GetNumSlots(bag) or 0
        for slot = 1, slots do
            local id = GetSlotItemID(bag, slot)
            if id and IsAmmo(id) then
                local count, icon = GetSlotInfo(bag, slot)
                if not counts[id] then
                    counts[id] = 0
                    list[#list + 1] = id
                end
                counts[id] = counts[id] + count
                icons[id] = icons[id] or icon
            end
        end
    end

    local equipped = GetInventoryItemID("player", AMMO_SLOT)
    if equipped then
        if not counts[equipped] then
            counts[equipped] = 0
            list[#list + 1] = equipped
        end
        -- On some clients the equipped stack is held in the ammo slot itself
        local slotCount = GetInventoryItemCount("player", AMMO_SLOT) or 0
        counts[equipped] = math.max(counts[equipped], slotCount)
        icons[equipped] = icons[equipped] or GetInventoryItemTexture("player", AMMO_SLOT)
    end

    table.sort(list)
    return list, equipped, counts, icons
end

local function Button_OnClick(self)
    if not self.itemID then return end
    if self.itemID == GetInventoryItemID("player", AMMO_SLOT) then return end
    EquipItemByName(self.itemID)
end

local function Button_OnEnter(self)
    if not self.itemID then return end
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetItemByID(self.itemID)
    GameTooltip:AddLine(" ")
    if self.itemID == GetInventoryItemID("player", AMMO_SLOT) then
        GameTooltip:AddLine("Currently equipped", 0.2, 1, 0.2)
    else
        GameTooltip:AddLine("Click to equip", 1, 0.82, 0)
    end
    GameTooltip:Show()
end

local function GetButton(i)
    local b = buttons[i]
    if b then return b end

    b = CreateFrame("Button", "AmmoCountButton" .. i, frame)
    b:SetSize(BUTTON_SIZE, BUTTON_SIZE)
    b:RegisterForClicks("LeftButtonUp")
    b:RegisterForDrag("LeftButton")
    b:SetScript("OnDragStart", StartMove)
    b:SetScript("OnDragStop", StopMove)
    b:SetScript("OnClick", Button_OnClick)
    b:SetScript("OnEnter", Button_OnEnter)
    b:SetScript("OnLeave", GameTooltip_Hide)

    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetAllPoints()
    b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

    b.count = b:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
    b.count:SetPoint("BOTTOMRIGHT", -2, 2)

    b.equipped = b:CreateTexture(nil, "OVERLAY")
    b.equipped:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
    b.equipped:SetBlendMode("ADD")
    b.equipped:SetVertexColor(0.2, 1, 0.2)
    b.equipped:SetPoint("CENTER")
    b.equipped:SetSize(BUTTON_SIZE * 1.8, BUTTON_SIZE * 1.8)

    b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")

    buttons[i] = b
    return b
end

local function Update()
    local list, equipped, counts, icons = ScanAmmo()

    for i, itemID in ipairs(list) do
        local b = GetButton(i)
        b.itemID = itemID
        b.icon:SetTexture(icons[itemID] or select(5, GetItemInfoInstant(itemID)) or "Interface\\Icons\\INV_Misc_QuestionMark")

        local count = counts[itemID] or 0
        b.count:SetText(count)
        if count < ((db and db.lowAmmo) or LOW_AMMO) then
            b.count:SetTextColor(1, 0.25, 0.25)
        else
            b.count:SetTextColor(1, 1, 1)
        end

        b.equipped:SetShown(itemID == equipped)
        b.icon:SetDesaturated(itemID ~= equipped)
        b.icon:SetAlpha(itemID == equipped and 1 or 0.75)

        b:ClearAllPoints()
        b:SetPoint("LEFT", frame, "LEFT", PADDING + (i - 1) * (BUTTON_SIZE + SPACING), 0)
        b:Show()
    end
    for i = #list + 1, #buttons do
        buttons[i]:Hide()
        buttons[i].itemID = nil
    end

    local n = #list
    emptyText:SetShown(n == 0)
    local width = n > 0 and (n * BUTTON_SIZE + (n - 1) * SPACING + PADDING * 2) or 70
    frame:SetWidth(width)

    if db and db.hidden then
        frame:Hide()
    elseif db and db.hideWhenEmpty and n == 0 then
        frame:Hide()
    else
        frame:Show()
    end
end

-- Throttle updates: bag events can fire in bursts
local pending = false
local function QueueUpdate()
    if pending then return end
    pending = true
    C_Timer.After(0.1, function()
        pending = false
        Update()
    end)
end

---------------------------------------------------------------------------
-- Auto-buy: when a vendor is opened, find the best ammo it sells for your
-- ranged weapon and top it up to the configured target amount.
---------------------------------------------------------------------------

local RANGED_SLOT = INVSLOT_RANGED or 18
local WEAPON_TO_AMMO = { [2] = 2, [18] = 2, [3] = 3 } -- bow/crossbow -> arrow, gun -> bullet
local DEFAULT_TARGET = 1000

local function Print(msg)
    print("|cff33ff99AmmoCount|r: " .. msg)
end

-- Which projectile subclass (2 = arrow, 3 = bullet) the player needs.
local function GetNeededAmmoSubclass()
    local weapon = GetInventoryItemID("player", RANGED_SLOT)
    if weapon then
        local _, _, _, _, _, classID, subClassID = GetItemInfoInstant(weapon)
        if classID == 2 and WEAPON_TO_AMMO[subClassID] then
            return WEAPON_TO_AMMO[subClassID]
        end
    end
    local ammo = GetInventoryItemID("player", AMMO_SLOT)
    if ammo then
        local _, _, _, _, _, _, subClassID = GetItemInfoInstant(ammo)
        return subClassID
    end
end

local function GetMerchantEntry(index)
    if C_MerchantFrame and C_MerchantFrame.GetItemInfo then
        local info = C_MerchantFrame.GetItemInfo(index)
        if not info then return end
        return info.price, info.stackCount, info.numAvailable, info.isPurchasable, info.isUsable, info.hasExtendedCost
    end
    -- The return list differs between clients (some lack isPurchasable), so only
    -- trust the leading fields and detect extended cost from the last value.
    local r = { GetMerchantItemInfo(index) }
    local n = select("#", GetMerchantItemInfo(index))
    local price, quantity, numAvailable = r[3], r[4], r[5]
    local extendedCost = r[n] == true
    return price, quantity, numAvailable, nil, nil, extendedCost
end

-- Returns the merchant index and item ID of the best usable ammo, or nil.
-- "notCached" is true when some item data hasn't loaded yet.
local function FindBestMerchantAmmo(subClass)
    local playerLevel = UnitLevel("player")
    local bestIndex, bestID, bestLevel, notCached
    local numItems = GetMerchantNumItems() or 0
    if numItems == 0 then notCached = true end
    for i = 1, numItems do
        local id = GetMerchantItemID(i)
        if not id then
            notCached = true
        else
            local _, _, _, _, _, classID, subClassID = GetItemInfoInstant(id)
            if classID == PROJECTILE_CLASS and subClassID == subClass then
                local price, _, numAvailable, isPurchasable, isUsable, extendedCost = GetMerchantEntry(i)
                local _, _, _, itemLevel, minLevel = GetItemInfo(id)
                if not itemLevel then
                    notCached = true
                elseif price and price > 0 and not extendedCost and isPurchasable ~= false
                    and isUsable ~= false and numAvailable ~= 0
                    and (minLevel or 0) <= playerLevel
                    and (not bestLevel or itemLevel > bestLevel) then
                    bestIndex, bestID, bestLevel = i, id, itemLevel
                end
            end
        end
    end
    return bestIndex, bestID, notCached
end

local merchantOpen = false
local boughtThisVisit = false -- bag counts lag behind purchases; buy only once per visit

-- verbose: print the reason when nothing is bought (used by /ammo buy)
local function AutoBuy(attempt, verbose)
    local function Skip(msg) if verbose then Print(msg) end end
    if not verbose and not db.autobuy then return end
    if not merchantOpen then return Skip("open a vendor first.") end
    if boughtThisVisit then return Skip("already bought ammo at this vendor; reopen it to buy again.") end

    local subClass = GetNeededAmmoSubclass()
    if not subClass then return Skip("no ranged weapon or ammo equipped; don't know which ammo to buy.") end

    local index, itemID, notCached = FindBestMerchantAmmo(subClass)
    if notCached and (attempt or 0) < 5 then
        -- Merchant list or item data still loading from the server; try again shortly
        C_Timer.After(0.5, function() AutoBuy((attempt or 0) + 1, verbose) end)
        return
    end
    if not index then
        return Skip("this vendor sells no " .. (subClass == 2 and "arrows" or "bullets") .. " you can use.")
    end

    -- Find the highest usable tier (item level) of this ammo type you already carry.
    -- Ammo you're too low level for is ignored for both the tier and the count.
    local playerLevel = UnitLevel("player")
    local list, _, counts = ScanAmmo()
    local ownedLevel, ownedTotal = nil, 0
    for _, id in ipairs(list) do
        local _, _, _, _, _, _, subClassID = GetItemInfoInstant(id)
        local _, _, _, level, minLevel = GetItemInfo(id)
        if subClassID == subClass and level and (minLevel or 0) <= playerLevel then
            ownedTotal = ownedTotal + (counts[id] or 0)
            if (counts[id] or 0) > 0 and (not ownedLevel or level > ownedLevel) then
                ownedLevel = level
            end
        end
    end

    local _, _, _, vendorLevel = GetItemInfo(itemID)
    local isLowerTier = ownedLevel and vendorLevel and vendorLevel < ownedLevel
    local target = db.buyTarget or DEFAULT_TARGET

    if isLowerTier and not db.buyLower then
        Print("vendor only has lower tier ammo than yours; skipped. (/ammo lower to allow)")
        return
    end
    -- All usable ammo of this type (every tier) counts toward the target, so a
    -- new tier only tops up the total instead of buying a full target's worth.
    local have = ownedTotal
    if have >= target then
        return Skip(("you already have %d (target %d)."):format(have, target))
    end

    local price, stackCount, numAvailable = GetMerchantEntry(index)
    stackCount = (stackCount and stackCount > 0) and stackCount or 1

    -- Buy whole vendor bundles (e.g. 200 arrows) with BuyMerchantItem(index) and no
    -- quantity: the meaning of the quantity argument differs between clients
    -- (items vs. bundles), which can massively overbuy.
    local want = target - have
    local bundles = math.ceil(want / stackCount)
    local affordable = math.floor(GetMoney() / price)
    if numAvailable and numAvailable > 0 then
        affordable = math.min(affordable, numAvailable)
    end
    bundles = math.min(bundles, affordable)
    if bundles <= 0 then
        Print("not enough money to buy ammo.")
        return
    end

    boughtThisVisit = true
    for _ = 1, bundles do
        BuyMerchantItem(index)
    end

    local toBuy = bundles * stackCount
    local name = GetItemInfo(itemID) or ("item " .. itemID)
    Print(("had %d, bought %d x %s%s for %s (target %d)."):format(have, toBuy, name,
        isLowerTier and " (lower tier)" or "", GetCoinTextureString(price * bundles), target))

    -- Don't swap away from better ammo you're still carrying
    if db.autoequip and not isLowerTier and GetInventoryItemID("player", AMMO_SLOT) ~= itemID then
        C_Timer.After(1, function() EquipItemByName(itemID) end)
    end
end

---------------------------------------------------------------------------
-- Options panel (Game Menu -> Options -> AddOns -> AmmoCount)
---------------------------------------------------------------------------

local function ResetPosition()
    db.point, db.relPoint, db.x, db.y, db.scale, db.posVersion = nil, nil, nil, nil, nil, nil
    frame:SetScale(1)
    DefaultPosition()
end

local panel = CreateFrame("Frame", "AmmoCountOptionsPanel")
panel.name = "Hunter"
panel:Hide()
local refreshers = {}
local settingsCategory

local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
title:SetPoint("TOPLEFT", 16, -16)
title:SetText("AmmoCount")

local subtitle = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
subtitle:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -6)
subtitle:SetText("Shows carried ammo in a movable window and tops it up at vendors.")

local function Header(text, anchor, yOff)
    local h = panel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    h:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, yOff or -20)
    h:SetText(text)
    return h
end

local function Checkbox(label, tooltip, anchor, get, set)
    local cb = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
    cb:SetSize(26, 26)
    cb:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -4)
    local text = cb.Text or cb.text or cb:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    text:ClearAllPoints()
    text:SetPoint("LEFT", cb, "RIGHT", 2, 1)
    text:SetFontObject("GameFontHighlight")
    text:SetText(label)
    cb:SetScript("OnClick", function(self)
        set(self:GetChecked() and true or false)
        Update()
    end)
    if tooltip then
        cb:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(label, 1, 1, 1)
            GameTooltip:AddLine(tooltip, nil, nil, nil, true)
            GameTooltip:Show()
        end)
        cb:SetScript("OnLeave", GameTooltip_Hide)
    end
    refreshers[#refreshers + 1] = function() cb:SetChecked(get() and true or false) end
    return cb
end

local function NumberBox(label, anchor, get, set)
    local text = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    text:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 4, -12)
    text:SetText(label)

    local eb = CreateFrame("EditBox", nil, panel, "InputBoxTemplate")
    eb:SetSize(70, 20)
    eb:SetPoint("LEFT", text, "RIGHT", 12, 0)
    eb:SetAutoFocus(false)
    eb:SetNumeric(true)
    eb:SetMaxLetters(5)
    local function commit(self)
        local n = tonumber(self:GetText())
        if n then set(math.floor(n)) end
        self:SetText(tostring(get()))
        self:ClearFocus()
        Update()
    end
    eb:SetScript("OnEnterPressed", commit)
    eb:SetScript("OnEditFocusLost", function(self)
        local n = tonumber(self:GetText())
        if n then set(math.floor(n)); Update() end
        self:SetText(tostring(get()))
    end)
    eb:SetScript("OnEscapePressed", function(self)
        self:SetText(tostring(get()))
        self:ClearFocus()
    end)
    refreshers[#refreshers + 1] = function() eb:SetText(tostring(get())) end
    return text
end

local function ScaleSlider(anchor)
    local label = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    label:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 4, -14)

    local s = CreateFrame("Slider", nil, panel, BackdropTemplateMixin and "BackdropTemplate" or nil)
    s:SetOrientation("HORIZONTAL")
    s:SetSize(200, 16)
    s:SetPoint("TOPLEFT", label, "BOTTOMLEFT", 0, -8)
    s:SetMinMaxValues(0.5, 3)
    s:SetValueStep(0.05)
    if s.SetObeyStepOnDrag then s:SetObeyStepOnDrag(true) end
    s:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
    if s.SetBackdrop then
        s:SetBackdrop({
            bgFile = "Interface\\Buttons\\UI-SliderBar-Background",
            edgeFile = "Interface\\Buttons\\UI-SliderBar-Border",
            tile = true, tileSize = 8, edgeSize = 8,
            insets = { left = 3, right = 3, top = 6, bottom = 6 },
        })
    end
    local function setLabel(v) label:SetText(("Window scale: %.2f"):format(v)) end
    s:SetScript("OnValueChanged", function(self, v)
        v = math.floor(v * 20 + 0.5) / 20
        setLabel(v)
        if not db or self.refreshing then return end
        db.scale = v
        SetWindowScale(v)
    end)
    refreshers[#refreshers + 1] = function()
        s.refreshing = true
        local v = db.scale or 1
        s:SetValue(v)
        setLabel(v)
        s.refreshing = false
    end
    return s
end

local function BuildOptions()
    local winHeader = Header("Window", subtitle, -16)
    local cbShow = Checkbox("Show window", "Show the AmmoCount window.", winHeader,
        function() return not db.hidden end, function(v) db.hidden = not v end)
    local cbLock = Checkbox("Lock position", "Prevent the window from being dragged.", cbShow,
        function() return db.locked end, function(v) db.locked = v end)
    local cbEmpty = Checkbox("Hide when no ammo", "Hide the window while you carry no ammo.", cbLock,
        function() return db.hideWhenEmpty end, function(v) db.hideWhenEmpty = v end)
    local low = NumberBox("Low ammo warning below", cbEmpty,
        function() return db.lowAmmo or LOW_AMMO end, function(v) db.lowAmmo = v end)
    local slider = ScaleSlider(low)

    local reset = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    reset:SetSize(130, 22)
    reset:SetPoint("LEFT", slider, "RIGHT", 24, 0)
    reset:SetText("Reset position")
    reset:SetScript("OnClick", function()
        ResetPosition()
        for _, r in ipairs(refreshers) do r() end
    end)

    local buyHeader = Header("Vendor", slider, -24)
    local cbBuy = Checkbox("Auto-buy ammo at vendors",
        "When you open a vendor that sells ammo for your ranged weapon, top it up to the target amount.",
        buyHeader, function() return db.autobuy end, function(v) db.autobuy = v end)
    local target = NumberBox("Top ammo up to", cbBuy,
        function() return db.buyTarget or DEFAULT_TARGET end, function(v) db.buyTarget = v end)
    -- NumberBox anchors are offset by 4px; realign following checkboxes
    local spacer = CreateFrame("Frame", nil, panel)
    spacer:SetSize(1, 1)
    spacer:SetPoint("TOPLEFT", target, "BOTTOMLEFT", -4, -6)
    local cbLower = Checkbox("Buy lower tier ammo",
        "If the vendor only sells ammo worse than what you carry, buy it anyway to reach the target.",
        spacer, function() return db.buyLower end, function(v) db.buyLower = v end)
    Checkbox("Equip bought ammo", "Equip the ammo you just bought (never swaps away from better ammo).",
        cbLower, function() return db.autoequip end, function(v) db.autoequip = v end)
end

panel:SetScript("OnShow", function()
    if not db then return end
    if not panel.built then
        BuildOptions()
        panel.built = true
    end
    for _, r in ipairs(refreshers) do r() end
end)

-- Options.lua picks this panel up as the "Hunter" page of the main options menu
TQT.hunterPanel = panel

local function OpenOptions()
    TQT:OpenOptions(panel)
end

frame:RegisterEvent("MERCHANT_SHOW")
frame:RegisterEvent("MERCHANT_CLOSED")
frame:RegisterEvent("PLAYER_ENTERING_WORLD")
frame:RegisterEvent("BAG_UPDATE_DELAYED")
frame:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
frame:RegisterEvent("UNIT_INVENTORY_CHANGED")
frame:RegisterEvent("GET_ITEM_INFO_RECEIVED")

-- Runs once the shared saved variables are loaded
TQT:OnReady(function()
    db = TQT.db.hunter
    if db.scale then frame:SetScale(db.scale) end
    RestorePosition()
    if db.autobuy == nil then db.autobuy = true end
    if db.autoequip == nil then db.autoequip = true end
    db.buyTarget = db.buyTarget or DEFAULT_TARGET
end)

frame:SetScript("OnEvent", function(self, event, arg1)
    if event == "MERCHANT_SHOW" then
        merchantOpen = true
        boughtThisVisit = false
        -- Give the merchant list a moment to populate
        if db then C_Timer.After(0.3, function() AutoBuy() end) end
        return
    end
    if event == "MERCHANT_CLOSED" then
        merchantOpen = false
        return
    end
    if event == "UNIT_INVENTORY_CHANGED" and arg1 ~= "player" then return end
    if not db then return end
    if event == "PLAYER_ENTERING_WORLD" then
        -- Re-apply after the game's own layout restore, then sanity-check
        RestorePosition()
        C_Timer.After(1, function()
            RestorePosition()
            EnsureOnScreen()
        end)
    end
    QueueUpdate()
end)

SLASH_AMMOCOUNT1 = "/ammocount"
SLASH_AMMOCOUNT2 = "/ammo"
SlashCmdList.AMMOCOUNT = function(msg)
    msg = (msg or ""):lower():match("^%s*(.-)%s*$")
    local cmd, arg = msg:match("^(%S*)%s*(.-)$")
    if cmd == "lock" then
        db.locked = not db.locked
        print("|cff33ff99AmmoCount|r: window " .. (db.locked and "locked" or "unlocked"))
    elseif cmd == "toggle" or cmd == "show" or cmd == "hide" then
        if cmd == "toggle" then db.hidden = not db.hidden else db.hidden = (cmd == "hide") end
        Update()
    elseif cmd == "empty" then
        db.hideWhenEmpty = not db.hideWhenEmpty
        print("|cff33ff99AmmoCount|r: hide when no ammo " .. (db.hideWhenEmpty and "on" or "off"))
        Update()
    elseif cmd == "scale" and tonumber(arg) then
        db.scale = math.min(math.max(tonumber(arg), 0.5), 3)
        SetWindowScale(db.scale)
    elseif cmd == "autobuy" then
        db.autobuy = not db.autobuy
        Print("auto-buy " .. (db.autobuy and "on" or "off"))
    elseif cmd == "lower" then
        db.buyLower = not db.buyLower
        Print("buy lower tier ammo when vendor has nothing better " .. (db.buyLower and "on" or "off"))
    elseif cmd == "autoequip" then
        db.autoequip = not db.autoequip
        Print("equip bought ammo " .. (db.autoequip and "on" or "off"))
    elseif cmd == "target" then
        local n = tonumber(arg)
        if n and n >= 0 then
            db.buyTarget = math.floor(n)
            Print("auto-buy target set to " .. db.buyTarget)
        else
            Print("auto-buy target is " .. (db.buyTarget or DEFAULT_TARGET) .. ". Usage: /ammo target <number>")
        end
    elseif cmd == "debug" then
        print("|cff33ff99AmmoCount|r debug scan:")
        for bag = 0, NUM_BAGS do
            local slots = GetNumSlots(bag) or 0
            print(("  bag %d: %d slots"):format(bag, slots))
            for slot = 1, slots do
                local id = GetSlotItemID(bag, slot)
                if id then
                    local _, _, _, equipLoc, _, classID, subClassID = GetItemInfoInstant(id)
                    local count = GetSlotInfo(bag, slot)
                    print(("    [%d:%d] id=%d x%d class=%s/%s loc=%s ammo=%s"):format(
                        bag, slot, id, count, tostring(classID), tostring(subClassID),
                        tostring(equipLoc), tostring(IsAmmo(id))))
                end
            end
        end
        print("  equipped ammo slot: " .. tostring(GetInventoryItemID("player", AMMO_SLOT)))
        Update()
    elseif cmd == "reset" then
        ResetPosition()
    elseif cmd == "config" or cmd == "options" then
        OpenOptions()
    elseif cmd == "buy" then
        AutoBuy(0, true)
    else
        print("|cff33ff99AmmoCount|r commands:")
        print("  /ammo config - open the options panel")
        print("  /ammo buy - buy ammo now at the open vendor (reports why if it can't)")
        print("  /ammo lock - lock/unlock dragging")
        print("  /ammo toggle | show | hide - show or hide the window")
        print("  /ammo empty - toggle hiding the window when you carry no ammo")
        print("  /ammo scale <0.5-3> - set window scale")
        print("  /ammo reset - reset position and scale")
        print("  /ammo autobuy - toggle auto-buying ammo at vendors (" .. (db.autobuy and "on" or "off") .. ")")
        print("  /ammo target <n> - top ammo up to this amount (" .. (db.buyTarget or DEFAULT_TARGET) .. ")")
        print("  /ammo lower - allow buying lower tier ammo if vendor has nothing as good (" .. (db.buyLower and "on" or "off") .. ")")
        print("  /ammo autoequip - toggle equipping ammo after buying (" .. (db.autoequip and "on" or "off") .. ")")
        print("  /ammo debug - print every bag slot and whether it is detected as ammo")
    end
end
