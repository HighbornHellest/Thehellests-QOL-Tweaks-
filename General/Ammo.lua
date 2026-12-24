-- Ammo (formerly the AmmoCount addon, now for every class): shows the ammo
-- and your class reagents (Reagents.lua) you carry in one movable window
-- (click ammo to equip it; each part only shows while you carry some) and tops ammo up at
-- vendors. It only buys when you have
--   * a bow, gun or crossbow equipped,
--   * room for it (a matching quiver / ammo pouch is used when you have one,
--     otherwise free space in your normal bags), and
--   * less ammo than the amount you set (or room left, with "fill ammo bag" on).
-- Settings live in TQT.db.ammo; slash commands are /ammo.

local _, TQT = ...
local function W(action, fn) return TQT:Wrap(action, fn) end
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
local GetNumFreeSlots = (C_Container and C_Container.GetContainerNumFreeSlots) or GetContainerNumFreeSlots
local ContainerToInventoryID = (C_Container and C_Container.ContainerIDToInventoryID) or ContainerIDToInventoryID

local RANGED_SLOT = INVSLOT_RANGED or 18
local WEAPON_CLASS = (Enum and Enum.ItemClass and Enum.ItemClass.Weapon) or 2
local WEAPON_TO_AMMO = { [2] = 2, [18] = 2, [3] = 3 } -- bow/crossbow -> arrow, gun -> bullet
local AMMO_BAG_FAMILY = { [2] = 1, [3] = 2 }          -- arrow -> quiver, bullet -> ammo pouch

-- Which projectile subclass (2 = arrow, 3 = bullet) your equipped ranged weapon
-- uses, or nil when no bow, gun or crossbow is equipped.
local function GetWeaponAmmoSubclass()
local weapon = GetInventoryItemID("player", RANGED_SLOT)
if not weapon then return end
    local _, _, _, _, _, classID, subClassID = GetItemInfoInstant(weapon)
    if classID == WEAPON_CLASS then return WEAPON_TO_AMMO[subClassID] end
        end

        -- Bag IDs of your equipped quivers / ammo pouches that hold this ammo type.
        local function FindAmmoBags(subClass)
        local family = AMMO_BAG_FAMILY[subClass]
        local bags = {}
        if not family then return bags end
            for bag = 1, NUM_BAGS do -- bag 0 is the backpack
                local _, bagType = GetNumFreeSlots(bag)
                if not bagType and ContainerToInventoryID then
                    -- API without the bag type: go by the bag item itself (class 11 = quiver/pouch)
                    local bagItem = GetInventoryItemID("player", ContainerToInventoryID(bag))
                    if bagItem then
                        local _, _, _, _, _, classID, subClassID = GetItemInfoInstant(bagItem)
                        if classID == 11 then bagType = (subClassID == 2 and 1) or (subClassID == 3 and 2) or nil end
                            end
                            end
                            if bagType and bit.band(bagType, family) ~= 0 then bags[#bags + 1] = bag end
                                end
                                return bags
                                end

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
                                        -- HIGH so the action bar art (gryphons, end caps) can't draw over the window
                                        frame:SetFrameStrata("HIGH")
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

                                                                                        frame:SetScript("OnDragStart", W("moving the ammo window", StartMove))
                                                                                        frame:SetScript("OnDragStop", W("saving the ammo window position", StopMove))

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

                        local PickupContainerItem = (C_Container and C_Container.PickupContainerItem) or PickupContainerItem

                        -- Equips ammo the way dragging it onto the ammo slot does: pick the stack up
                        -- from the bag and put it in the slot. EquipItemByName doesn't reliably
                        -- handle the ammo slot on every client, so it's only the fallback.
                        local function Dbg(...)
                        if db and db.debugEquip then TQT:Print("[equip] " .. strjoin(" ", tostringall(...))) end
                            end

                            local function EquipAmmo(itemID)
                            Dbg("want", itemID, "slot", AMMO_SLOT, "now", GetInventoryItemID("player", AMMO_SLOT))
                            if InCombatLockdown and InCombatLockdown() then
                                TQT:Print("can't change ammo in combat.")
                                return
                                end
                                for bag = 0, NUM_BAGS do
                                    for slot = 1, (GetNumSlots(bag) or 0) do
                                        if GetSlotItemID(bag, slot) == itemID then
                                            ClearCursor()
                                            PickupContainerItem(bag, slot)
                                            Dbg("picked up bag", bag, "slot", slot, "cursor", CursorHasItem())
                                            if CursorHasItem() then
                                                if EquipCursorItem then EquipCursorItem(AMMO_SLOT) end
                                                    Dbg("after EquipCursorItem, cursor", CursorHasItem())
                                                    if CursorHasItem() then PickupInventoryItem(AMMO_SLOT) end
                                                        Dbg("after PickupInventoryItem, cursor", CursorHasItem())
                                                        ClearCursor()
                                                        C_Timer.After(0.5, function() Dbg("ammo slot now", GetInventoryItemID("player", AMMO_SLOT)) end)
                                                        return
                                                        end
                                                        end
                                                        end
                                                        end
                                                        Dbg("no bag stack found, using EquipItemByName")
                                                        EquipItemByName(GetItemInfo(itemID) or itemID)
                                                        end

                                                        local function Button_OnClick(self)
                                                        Dbg("click", self:GetName(), "item", self.itemID, "equipped", GetInventoryItemID("player", AMMO_SLOT))
                                                        if not self.itemID then return end
                                                            if self.itemID == GetInventoryItemID("player", AMMO_SLOT) then return end
                                                                EquipAmmo(self.itemID)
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
                                                                                b:SetScript("OnDragStart", W("moving the ammo window", StartMove))
                                                                                b:SetScript("OnDragStop", W("saving the ammo window position", StopMove))
                                                                                b:SetScript("OnClick", W("equipping ammo", Button_OnClick))
                                                                                b:SetScript("OnEnter", W("showing the ammo tooltip", Button_OnEnter))
                                                                                b:SetScript("OnLeave", GameTooltip_Hide)

                                                                                b.icon = b:CreateTexture(nil, "ARTWORK")
                                                                                b.icon:SetAllPoints()
                                                                                b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

                                                                                b.count = b:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
                                                                                b.count:SetPoint("BOTTOM", 0, 2)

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

                                                                                -- Thin line between the ammo and the reagent section
                                                                                local divider = frame:CreateTexture(nil, "ARTWORK")
                                                                                divider:SetColorTexture(0.6, 0.6, 0.6, 0.5)
                                                                                divider:SetSize(1, BUTTON_SIZE - 6)
                                                                                divider:Hide()
                                                                                local GAP = 10 -- extra space around the divider

                                                                                local drag = { start = StartMove, stop = StopMove }

                                                                                local function Update()
                                                                                local list, equipped, counts, icons = ScanAmmo()
                                                                                local showAmmo = not db or db.showAmmo ~= false
                                                                                local showReagents = not db or db.showReagents ~= false
                                                                                if not showAmmo then list = {} end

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

                                                                                                    -- Reagent section right after the ammo (or at the start when there is none)
                                                                                                    local n = #list
                                                                                                    local ammoWidth = n > 0 and (n * BUTTON_SIZE + (n - 1) * SPACING) or 0
                                                                                                    local reagentX = PADDING + (n > 0 and (ammoWidth + GAP * 2) or 0)
                                                                                                    local r = TQT.reagentSection
                                                                                                    and TQT.reagentSection.Layout(frame, reagentX, BUTTON_SIZE, SPACING, drag, showReagents) or 0

                                                                                                    divider:ClearAllPoints()
                                                                                                    divider:SetPoint("LEFT", frame, "LEFT", PADDING + ammoWidth + GAP, 0)
                                                                                                    divider:SetShown(n > 0 and r > 0)

                                                                                                    local width = PADDING * 2
                                                                                                    if n > 0 then width = width + ammoWidth end
                                                                                                        if n > 0 and r > 0 then width = width + GAP * 2 end
                                                                                                            if r > 0 then width = width + r * BUTTON_SIZE + (r - 1) * SPACING end
                                                                                                                frame:SetWidth(width)

                                                                                                                -- Each section only shows while you carry something for it; nothing at all hides the window
                                                                                                                frame:SetShown(not (db and db.hidden) and (n + r) > 0)
                                                                                                                end

                                                                                                                -- Options.lua calls this after a reagent "keep up to" amount changes
                                                                                                                function TQT:RefreshReagentWindow() Update() end

                                                                                                                -- Throttle updates: bag events can fire in bursts
                                                                                                                local pending = false
                                                                                                                local function QueueUpdate()
                                                                                                                if pending then return end
                                                                                                                    pending = true
                                                                                                                    C_Timer.After(0.1, W("refreshing the ammo window", function()
                                                                                                                    pending = false
                                                                                                                    Update()
                                                                                                                    end))
                                                                                                                    end

                                                                                                                    ---------------------------------------------------------------------------
                                                                                                                    -- Auto-buy: when a vendor is opened, find the best ammo it sells for your
                                                                                                                    -- ranged weapon and top it up to the configured target amount.
                                                                                                                    ---------------------------------------------------------------------------

                                                                                                                    local DEFAULT_TARGET = 1000

                                                                                                                    local function Print(msg)
                                                                                                                    TQT:Print(msg)
                                                                                                                    end

                                                                                                                    -- Free room, in items, in the given ammo bags (empty slots plus partial stacks).
                                                                                                                    local function AmmoBagRoom(bags, stackSize)
                                                                                                                    local capacity, used = 0, 0
                                                                                                                    for _, bag in ipairs(bags) do
                                                                                                                        local slots = GetNumSlots(bag) or 0
                                                                                                                        capacity = capacity + slots * stackSize
                                                                                                                        for slot = 1, slots do
                                                                                                                            if GetSlotItemID(bag, slot) then used = used + (GetSlotInfo(bag, slot)) end
                                                                                                                                end
                                                                                                                                end
                                                                                                                                return capacity - used
                                                                                                                                end

                                                                                                                                -- Room, in items of this ammo, in your normal bags (no quiver/pouch): empty
                                                                                                                                -- slots plus what still fits on partial stacks of the same item.
                                                                                                                                local function NormalBagRoom(itemID, stackSize)
                                                                                                                                local room = 0
                                                                                                                                for bag = 0, NUM_BAGS do
                                                                                                                                    local slots = GetNumSlots(bag) or 0
                                                                                                                                    local _, bagType = GetNumFreeSlots(bag)
                                                                                                                                    if slots > 0 and (not bagType or bagType == 0) then
                                                                                                                                        for slot = 1, slots do
                                                                                                                                            local id = GetSlotItemID(bag, slot)
                                                                                                                                            if not id then
                                                                                                                                                room = room + stackSize
                                                                                                                                                elseif id == itemID then
                                                                                                                                                    room = room + math.max(0, stackSize - (GetSlotInfo(bag, slot)))
                                                                                                                                                    end
                                                                                                                                                    end
                                                                                                                                                    end
                                                                                                                                                    end
                                                                                                                                                    return room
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
                                                                                                                                                                    local id = GetMerchantItemID and GetMerchantItemID(i)
                                                                                                                                                                    if not id and GetMerchantItemLink then
                                                                                                                                                                        local link = GetMerchantItemLink(i)
                                                                                                                                                                        id = link and tonumber(link:match("item:(%d+)"))
                                                                                                                                                                        end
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

                                                                                                                                                                                            local boughtThisVisit = false -- bag counts lag behind purchases; buy only once per visit

                                                                                                                                                                                            -- verbose: print the reason when nothing is bought (used by /ammo buy)
                                                                                                                                                                                            local function AutoBuy(attempt, verbose)
                                                                                                                                                                                            local function Skip(msg) if verbose then Print(msg) end end
                                                                                                                                                                                            if not verbose and not db.autobuy then return end
                                                                                                                                                                                                if not TQT.merchantOpen then return Skip("open a vendor first.") end
                                                                                                                                                                                                    if boughtThisVisit then return Skip("already bought ammo at this vendor; reopen it to buy again.") end

                                                                                                                                                                                                        -- 1. You need a bow, gun or crossbow equipped.
                                                                                                                                                                                                        local subClass = GetWeaponAmmoSubclass()
                                                                                                                                                                                                        if not subClass then return Skip("no bow, gun or crossbow equipped; not buying ammo.") end
                                                                                                                                                                                                            local ammoName = subClass == 2 and "arrows" or "bullets"

                                                                                                                                                                                                            -- 2. A matching quiver / ammo pouch is used when you have one; without one
                                                                                                                                                                                                            --    the ammo goes into your normal bags.
                                                                                                                                                                                                            local bags = FindAmmoBags(subClass)

                                                                                                                                                                                                            local index, itemID, notCached = FindBestMerchantAmmo(subClass)
                                                                                                                                                                                                            if notCached and (attempt or 0) < 5 then
                                                                                                                                                                                                                -- Merchant list or item data still loading from the server; try again shortly
                                                                                                                                                                                                                C_Timer.After(0.5, W("buying ammo at the vendor", function() AutoBuy((attempt or 0) + 1, verbose) end))
                                                                                                                                                                                                                return
                                                                                                                                                                                                                end
                                                                                                                                                                                                                if not index then return Skip("this vendor sells no " .. ammoName .. " you can use.") end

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

                                                                                                                                                                                                                                local _, _, _, vendorLevel, _, _, _, stackSize = GetItemInfo(itemID)
                                                                                                                                                                                                                                local isLowerTier = ownedLevel and vendorLevel and vendorLevel < ownedLevel
                                                                                                                                                                                                                                local target = db.buyTarget or DEFAULT_TARGET

                                                                                                                                                                                                                                if isLowerTier and not db.buyLower then
                                                                                                                                                                                                                                    Print("vendor only has lower tier ammo than yours; skipped. (/ammo lower to allow)")
                                                                                                                                                                                                                                    return
                                                                                                                                                                                                                                    end

                                                                                                                                                                                                                                    -- 3. How much to buy.
                                                                                                                                                                                                                                    local have = ownedTotal
                                                                                                                                                                                                                                    local want
                                                                                                                                                                                                                                    if db.fillBag and #bags > 0 then
                                                                                                                                                                                                                                        -- Fill mode: top the quiver/pouch up completely, ignoring the amount you
                                                                                                                                                                                                                                        -- set and how big the bag is.
                                                                                                                                                                                                                                        want = AmmoBagRoom(bags, stackSize or 200)
                                                                                                                                                                                                                                        if want <= 0 then return Skip("your ammo bag is already full.") end
                                                                                                                                                                                                                                            else
                                                                                                                                                                                                                                                -- All usable ammo of this type (every tier) counts toward the target, so a
                                                                                                                                                                                                                                                -- new tier only tops up the total instead of buying a full target's worth.
                                                                                                                                                                                                                                                if have >= target then
                                                                                                                                                                                                                                                    return Skip(("you already have %d (target %d)."):format(have, target))
                                                                                                                                                                                                                                                    end
                                                                                                                                                                                                                                                    want = target - have
                                                                                                                                                                                                                                                    end

                                                                                                                                                                                                                                                    -- Without a quiver/pouch, never buy more than fits in your normal bags.
                                                                                                                                                                                                                                                    local room
                                                                                                                                                                                                                                                    if #bags == 0 then
                                                                                                                                                                                                                                                        room = NormalBagRoom(itemID, stackSize or 200)
                                                                                                                                                                                                                                                        if room <= 0 then return Skip("no room in your bags for " .. ammoName .. ".") end
                                                                                                                                                                                                                                                            want = math.min(want, room)
                                                                                                                                                                                                                                                            end

                                                                                                                                                                                                                                                            local price, stackCount, numAvailable = GetMerchantEntry(index)
                                                                                                                                                                                                                                                            if not price then
                                                                                                                                                                                                                                                                return TQT:ReportError("buying ammo", "the vendor gave no price info for item " .. itemID)
                                                                                                                                                                                                                                                                end
                                                                                                                                                                                                                                                                stackCount = (stackCount and stackCount > 0) and stackCount or 1

                                                                                                                                                                                                                                                                -- Buy whole vendor bundles (e.g. 200 arrows) with BuyMerchantItem(index) and no
                                                                                                                                                                                                                                                                -- quantity: the meaning of the quantity argument differs between clients
                                                                                                                                                                                                                                                                -- (items vs. bundles), which can massively overbuy.
                                                                                                                                                                                                                                                                local bundles = math.ceil(want / stackCount)
                                                                                                                                                                                                                                                                if room then
                                                                                                                                                                                                                                                                bundles = math.min(bundles, math.floor(room / stackCount))
                                                                                                                                                                                                                                                                if bundles <= 0 then return Skip("not enough bag room for a full vendor bundle of " .. ammoName .. ".") end
                                                                                                                                                                                                                                                                end
                                                                                                                                                                                                                                                                -- A price of 0 (free ammo) means money is no limit; never divide by it.
                                                                                                                                                                                                                                                                if price > 0 then bundles = math.min(bundles, math.floor(GetMoney() / price)) end
                                                                                                                                                                                                                                                                if numAvailable and numAvailable > 0 then bundles = math.min(bundles, numAvailable) end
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
                                                                                                                                                                                                                                                                local tier = isLowerTier and " (lower tier)" or ""
                                                                                                                                                                                                                                                                local cost = TQT:Money(price * bundles)
                                                                                                                                                                                                                                                                if db.fillBag and #bags > 0 then
                                                                                                                                                                                                                                                                Print(("filled your ammo bag: bought %d x %s%s for %s."):format(toBuy, name, tier, cost))
                                                                                                                                                                                                                                                                else
                                                                                                                                                                                                                                                                Print(("had %d, bought %d x %s%s for %s (target %d)."):format(have, toBuy, name, tier, cost, target))
                                                                                                                                                                                                                                                                end

                                                                                                                                                                                                                                                                -- Don't swap away from better ammo you're still carrying
                                                                                                                                                                                                                                                                if db.autoequip and not isLowerTier and GetInventoryItemID("player", AMMO_SLOT) ~= itemID then
                                                                                                                                                                                                                                                                C_Timer.After(1, W("equipping the bought ammo", function() EquipAmmo(itemID) end))
                                                                                                                                                                                                                                                                end
                                                                                                                                                                                                                                                                end

                                                                                                                                                                                                                                                                ---------------------------------------------------------------------------
                                                                                                                                                                                                                                                                -- Options panel (Game Menu -> Options -> AddOns -> Thehellest's QoL Tweaks -> Ammo)
                                                                                                                                                                                                                                                                ---------------------------------------------------------------------------

                                                                                                                                                                                                                                                                local function ResetPosition()
                                                                                                                                                                                                                                                                db.point, db.relPoint, db.x, db.y, db.scale, db.posVersion = nil, nil, nil, nil, nil, nil
                                                                                                                                                                                                                                                                frame:SetScale(1)
                                                                                                                                                                                                                                                                DefaultPosition()
                                                                                                                                                                                                                                                                end

                                                                                                                                                                                                                                                                local panel = CreateFrame("Frame", "AmmoCountOptionsPanel")
                                                                                                                                                                                                                                                                panel.name = "Ammo"
                                                                                                                                                                                                                                                                panel:Hide()
                                                                                                                                                                                                                                                                local refreshers = {}

                                                                                                                                                                                                                                                                local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
                                                                                                                                                                                                                                                                title:SetPoint("TOPLEFT", 16, -16)
                                                                                                                                                                                                                                                                title:SetText("Ammo")

                                                                                                                                                                                                                                                                local subtitle = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
                                                                                                                                                                                                                                                                subtitle:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -6)
                                                                                                                                                                                                                                                                subtitle:SetText("Ammo warning and ammo buying. The window itself (show, lock, scale) is on the main page.")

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
                                                                                                                                                                                                                                                                cb:SetScript("OnClick", W("changing an ammo setting", function(self)
                                                                                                                                                                                                                                                                set(self:GetChecked() and true or false)
                                                                                                                                                                                                                                                                Update()
                                                                                                                                                                                                                                                                end))
                                                                                                                                                                                                                                                                if tooltip then
                                                                                                                                                                                                                                                                cb:SetScript("OnEnter", W("showing a tooltip", function(self)
                                                                                                                                                                                                                                                                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                                                                                                                                                                                                                                                                GameTooltip:SetText(label, 1, 1, 1)
                                                                                                                                                                                                                                                                GameTooltip:AddLine(tooltip, nil, nil, nil, true)
                                                                                                                                                                                                                                                                GameTooltip:Show()
                                                                                                                                                                                                                                                                end))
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
                                                                                                                                                                                                                                                                eb:SetScript("OnEnterPressed", W("setting an ammo amount", commit))
                                                                                                                                                                                                                                                                eb:SetScript("OnEditFocusLost", W("setting an ammo amount", function(self)
                                                                                                                                                                                                                                                                local n = tonumber(self:GetText())
                                                                                                                                                                                                                                                                if n then set(math.floor(n)); Update() end
                                                                                                                                                                                                                                                                self:SetText(tostring(get()))
                                                                                                                                                                                                                                                                end))
                                                                                                                                                                                                                                                                eb:SetScript("OnEscapePressed", W("setting an ammo amount", function(self)
                                                                                                                                                                                                                                                                self:SetText(tostring(get()))
                                                                                                                                                                                                                                                                self:ClearFocus()
                                                                                                                                                                                                                                                                end))
                                                                                                                                                                                                                                                                refreshers[#refreshers + 1] = function() eb:SetText(tostring(get())) end
                                                                                                                                                                                                                                                                return text
                                                                                                                                                                                                                                                                end

                                                                                                                                                                                                                                                                local function BuildOptions()
                                                                                                                                                                                                                                                                local winHeader = Header("Warning", subtitle, -16)
                                                                                                                                                                                                                                                                local low = NumberBox("Low ammo warning below", winHeader,
                                                                                                                                                                                                                                                                function() return db.lowAmmo or LOW_AMMO end, function(v) db.lowAmmo = v end)

                                                                                                                                                                                                                                                                local buyHeader = Header("Vendor", low, -24)
                                                                                                                                                                                                                                                                local cbBuy = Checkbox("Auto-buy ammo at vendors",
                                                                                                                                                                                                                                                                "Needs a bow, gun or crossbow equipped. Uses your quiver or ammo pouch when you have one, otherwise free space in your normal bags. Tops ammo up to the amount below.",
                                                                                                                                                                                                                                                                buyHeader, function() return db.autobuy end, function(v) db.autobuy = v end)
                                                                                                                                                                                                                                                                local target = NumberBox("Top ammo up to", cbBuy,
                                                                                                                                                                                                                                                                function() return db.buyTarget or DEFAULT_TARGET end, function(v) db.buyTarget = v end)
                                                                                                                                                                                                                                                                -- NumberBox anchors are offset by 4px; realign following checkboxes
                                                                                                                                                                                                                                                                local spacer = CreateFrame("Frame", nil, panel)
                                                                                                                                                                                                                                                                spacer:SetSize(1, 1)
                                                                                                                                                                                                                                                                spacer:SetPoint("TOPLEFT", target, "BOTTOMLEFT", -4, -6)
                                                                                                                                                                                                                                                                local cbFill = Checkbox("Fill ammo bag completely",
                                                                                                                                                                                                                                                                "Buy until your quiver or ammo pouch is full, ignoring the amount above and how big the bag is. Without a quiver/pouch the amount above is used.",
                                                                                                                                                                                                                                                                spacer, function() return db.fillBag end, function(v) db.fillBag = v end)
                                                                                                                                                                                                                                                                local cbLower = Checkbox("Buy lower tier ammo",
                                                                                                                                                                                                                                                                "If the vendor only sells ammo worse than what you carry, buy it anyway to reach the target.",
                                                                                                                                                                                                                                                                cbFill, function() return db.buyLower end, function(v) db.buyLower = v end)
                                                                                                                                                                                                                                                                Checkbox("Equip bought ammo", "Equip the ammo you just bought (never swaps away from better ammo).",
                                                                                                                                                                                                                                                                cbLower, function() return db.autoequip end, function(v) db.autoequip = v end)
                                                                                                                                                                                                                                                                end

                                                                                                                                                                                                                                                                panel:SetScript("OnShow", W("opening the ammo options", function()
                                                                                                                                                                                                                                                                if not db then return end
                                                                                                                                                                                                                                                                if not panel.built then
                                                                                                                                                                                                                                                                BuildOptions()
                                                                                                                                                                                                                                                                panel.built = true
                                                                                                                                                                                                                                                                end
                                                                                                                                                                                                                                                                for _, r in ipairs(refreshers) do r() end
                                                                                                                                                                                                                                                                end))

                                                                                                                                                                                                                                                                -- The main options page drives the window through these (settings stay in TQT.db.ammo)
                                                                                                                                                                                                                                                                TQT.itemWindow = {
                                                                                                                                                                                                                                                                Update = function() Update() end,
                                                                                                                                                                                                                                                                SetScale = function(v) SetWindowScale(v) end,
                                                                                                                                                                                                                                                                ResetPosition = function() ResetPosition() end,
                                                                                                                                                                                                                                                                }

                                                                                                                                                                                                                                                                -- Options.lua picks this panel up as the "Ammo" page of the main options menu
                                                                                                                                                                                                                                                                TQT.ammoPanel = panel

                                                                                                                                                                                                                                                                local function OpenOptions()
                                                                                                                                                                                                                                                                TQT:OpenOptions(panel)
                                                                                                                                                                                                                                                                end

                                                                                                                                                                                                                                                                frame:RegisterEvent("PLAYER_ENTERING_WORLD")
                                                                                                                                                                                                                                                                frame:RegisterEvent("BAG_UPDATE_DELAYED")
                                                                                                                                                                                                                                                                frame:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
                                                                                                                                                                                                                                                                frame:RegisterEvent("UNIT_INVENTORY_CHANGED")
                                                                                                                                                                                                                                                                frame:RegisterEvent("GET_ITEM_INFO_RECEIVED")

                                                                                                                                                                                                                                                                -- Runs once the shared saved variables are loaded
                                                                                                                                                                                                                                                                TQT:OnReady(function()
                                                                                                                                                                                                                                                                -- Settings lived under "hunter" back when this was a hunter-only module
                                                                                                                                                                                                                                                                local root = TQT.db
                                                                                                                                                                                                                                                                if type(root.hunter) == "table" and next(root.ammo) == nil then
                                                                                                                                                                                                                                                                for k, v in pairs(root.hunter) do root.ammo[k] = v end
                                                                                                                                                                                                                                                                end
                                                                                                                                                                                                                                                                root.hunter = nil

                                                                                                                                                                                                                                                                db = root.ammo
                                                                                                                                                                                                                                                                if db.scale then frame:SetScale(db.scale) end
                                                                                                                                                                                                                                                                RestorePosition()
                                                                                                                                                                                                                                                                if db.autobuy == nil then db.autobuy = true end
                                                                                                                                                                                                                                                                if db.autoequip == nil then db.autoequip = true end
                                                                                                                                                                                                                                                                db.buyTarget = db.buyTarget or DEFAULT_TARGET
                                                                                                                                                                                                                                                                QueueUpdate()
                                                                                                                                                                                                                                                                end, "the ammo module")

                                                                                                                                                                                                                                                                TQT:OnMerchantShow(function() boughtThisVisit = false end, 0, "resetting the ammo purchase check")
                                                                                                                                                                                                                                                                TQT:OnMerchantShow(function() AutoBuy() end, 0.3, "buying ammo") -- the vendor list needs a moment to fill in

                                                                                                                                                                                                                                                                frame:SetScript("OnEvent", TQT:Wrap(
                                                                                                                                                                                                                                                                function(_, event) return "handling the " .. event .. " event for the ammo window" end,
                                                                                                                                                                                                                                                                function(self, event, arg1)
                                                                                                                                                                                                                                                                if event == "UNIT_INVENTORY_CHANGED" and arg1 ~= "player" then return end
                                                                                                                                                                                                                                                                if not db then return end
                                                                                                                                                                                                                                                                if event == "PLAYER_ENTERING_WORLD" then
                                                                                                                                                                                                                                                                -- Re-apply after the game's own layout restore, then sanity-check
                                                                                                                                                                                                                                                                RestorePosition()
                                                                                                                                                                                                                                                                C_Timer.After(1, W("placing the ammo window", function()
                                                                                                                                                                                                                                                                RestorePosition()
                                                                                                                                                                                                                                                                EnsureOnScreen()
                                                                                                                                                                                                                                                                end))
                                                                                                                                                                                                                                                                end
                                                                                                                                                                                                                                                                QueueUpdate()
                                                                                                                                                                                                                                                                end))

                                                                                                                                                                                                                                                                local function HandleSlash(msg)
                                                                                                                                                                                                                                                                if not db then
                                                                                                                                                                                                                                                                return Print("still loading, try again in a moment.")
                                                                                                                                                                                                                                                                end
                                                                                                                                                                                                                                                                msg = (msg or ""):lower():match("^%s*(.-)%s*$")
                                                                                                                                                                                                                                                                local cmd, arg = msg:match("^(%S*)%s*(.-)$")
                                                                                                                                                                                                                                                                if cmd == "lock" then
                                                                                                                                                                                                                                                                db.locked = not db.locked
                                                                                                                                                                                                                                                                Print("window " .. (db.locked and "locked" or "unlocked"))
                                                                                                                                                                                                                                                                elseif cmd == "toggle" or cmd == "show" or cmd == "hide" then
                                                                                                                                                                                                                                                                if cmd == "toggle" then db.hidden = not db.hidden else db.hidden = (cmd == "hide") end
                                                                                                                                                                                                                                                                Update()
                                                                                                                                                                                                                                                                elseif cmd == "showammo" then
                                                                                                                                                                                                                                                                db.showAmmo = db.showAmmo == false
                                                                                                                                                                                                                                                                Print("show ammo in the window " .. (db.showAmmo and "on" or "off"))
                                                                                                                                                                                                                                                                Update()
                                                                                                                                                                                                                                                                elseif cmd == "reagents" then
                                                                                                                                                                                                                                                                db.showReagents = db.showReagents == false
                                                                                                                                                                                                                                                                Print("show reagents in the window " .. (db.showReagents and "on" or "off"))
                                                                                                                                                                                                                                                                Update()
                                                                                                                                                                                                                                                                elseif cmd == "scale" and tonumber(arg) then
                                                                                                                                                                                                                                                                db.scale = math.min(math.max(tonumber(arg), 0.5), 3)
                                                                                                                                                                                                                                                                SetWindowScale(db.scale)
                                                                                                                                                                                                                                                                elseif cmd == "autobuy" then
                                                                                                                                                                                                                                                                db.autobuy = not db.autobuy
                                                                                                                                                                                                                                                                Print("auto-buy " .. (db.autobuy and "on" or "off"))
                                                                                                                                                                                                                                                                elseif cmd == "debugequip" then
                                                                                                                                                                                                                                                                db.debugEquip = not db.debugEquip
                                                                                                                                                                                                                                                                Print("equip debug output " .. (db.debugEquip and "on" or "off"))
                                                                                                                                                                                                                                                                elseif cmd == "fill" then
                                                                                                                                                                                                                                                                db.fillBag = not db.fillBag
                                                                                                                                                                                                                                                                Print("fill ammo bag completely " .. (db.fillBag and "on" or "off"))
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
                                                                                                                                                                                                                                                                Print("debug scan:")
                                                                                                                                                                                                                                                                for bag = 0, NUM_BAGS do
                                                                                                                                                                                                                                                                local slots = GetNumSlots(bag) or 0
                                                                                                                                                                                                                                                                local _, bagType = GetNumFreeSlots(bag)
                                                                                                                                                                                                                                                                print(("  bag %d: %d slots, bag type %s"):format(bag, slots, tostring(bagType)))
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
                                                                                                                                                                                                                                                                print("  ranged weapon ammo type: " .. tostring(GetWeaponAmmoSubclass()) .. " (2 = arrows, 3 = bullets)")
                                                                                                                                                                                                                                                                Update()
                                                                                                                                                                                                                                                                elseif cmd == "reset" then
                                                                                                                                                                                                                                                                ResetPosition()
                                                                                                                                                                                                                                                                elseif cmd == "config" or cmd == "options" then
                                                                                                                                                                                                                                                                OpenOptions()
                                                                                                                                                                                                                                                                elseif cmd == "buy" then
                                                                                                                                                                                                                                                                AutoBuy(0, true)
                                                                                                                                                                                                                                                                else
                                                                                                                                                                                                                                                                Print("ammo commands:")
                                                                                                                                                                                                                                                                print("  /ammo config - open the options panel")
                                                                                                                                                                                                                                                                print("  /ammo buy - buy ammo now at the open vendor (reports why if it can't)")
                                                                                                                                                                                                                                                                print("  /ammo lock - lock/unlock dragging")
                                                                                                                                                                                                                                                                print("  /ammo toggle | show | hide - show or hide the window")
                                                                                                                                                                                                                                                                print("  /ammo showammo - toggle the ammo part of the window (" .. (db.showAmmo ~= false and "on" or "off") .. ")")
                                                                                                                                                                                                                                                                print("  /ammo reagents - toggle the reagent part of the window (" .. (db.showReagents ~= false and "on" or "off") .. ")")
                                                                                                                                                                                                                                                                print("  /ammo scale <0.5-3> - set window scale")
                                                                                                                                                                                                                                                                print("  /ammo reset - reset position and scale")
                                                                                                                                                                                                                                                                print("  /ammo autobuy - toggle auto-buying ammo at vendors (" .. (db.autobuy and "on" or "off") .. ")")
                                                                                                                                                                                                                                                                print("  /ammo target <n> - top ammo up to this amount (" .. (db.buyTarget or DEFAULT_TARGET) .. ")")
                                                                                                                                                                                                                                                                print("  /ammo fill - fill the ammo bag completely instead of using the amount (" .. (db.fillBag and "on" or "off") .. ")")
                                                                                                                                                                                                                                                                print("  /ammo lower - allow buying lower tier ammo if vendor has nothing as good (" .. (db.buyLower and "on" or "off") .. ")")
                                                                                                                                                                                                                                                                print("  /ammo autoequip - toggle equipping ammo after buying (" .. (db.autoequip and "on" or "off") .. ")")
                                                                                                                                                                                                                                                                print("  /ammo debug - print every bag slot and whether it is detected as ammo")
                                                                                                                                                                                                                                                                print("  /ammo debugequip - toggle equip debug output")
                                                                                                                                                                                                                                                                end
                                                                                                                                                                                                                                                                end

                                                                                                                                                                                                                                                                SLASH_AMMOCOUNT1 = "/ammocount"
                                                                                                                                                                                                                                                                SLASH_AMMOCOUNT2 = "/ammo"
                                                                                                                                                                                                                                                                SlashCmdList.AMMOCOUNT = function(msg)
                                                                                                                                                                                                                                                                local cmd = (msg or ""):lower():match("^%s*(%S*)")
                                                                                                                                                                                                                                                                TQT:Run("running /ammo " .. cmd, HandleSlash, msg)
                                                                                                                                                                                                                                                                end
