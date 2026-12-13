-- General: things every class gets. Auto sell junk, auto repair, and the
-- reagent restocking engine that the class files feed.
local _, TQT = ...

local GetCount = (C_Item and C_Item.GetItemCount) or GetItemCount
local GetItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
local GetNumSlots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
local function W(action, fn) return TQT:Wrap(action, fn) end
local function Gold(n) return TQT:Money(n) end

---------------------------------------------------------------------------
-- Auto sell junk: uses the game's own "Sell All Junk" function.
---------------------------------------------------------------------------

-- Grey items in your bags and what the vendor will pay for them.
local function JunkValue()
    local total = 0
    for bag = 0, (NUM_BAG_SLOTS or 4) do
        for slot = 1, (GetNumSlots(bag) or 0) do
            local id, count, quality
            if C_Container and C_Container.GetContainerItemInfo then
                local info = C_Container.GetContainerItemInfo(bag, slot)
                if info then id, count, quality = info.itemID, info.stackCount, info.quality end
            else
                local _, c, _, q = GetContainerItemInfo(bag, slot)
                id, count, quality = GetContainerItemID(bag, slot), c, q
            end
            if id and quality == 0 then
                local _, _, _, _, _, _, _, _, _, _, sellPrice = GetItemInfo(id)
                total = total + (sellPrice or 0) * (count or 1)
            end
        end
    end
    return total
end

TQT:OnMerchantShow(function()
    if not TQT.db.general.sellJunk then return end
    local api = C_MerchantFrame
    if not (api and api.SellAllJunkItems) then
        return TQT:ReportError("selling junk", "C_MerchantFrame.SellAllJunkItems doesn't exist on this client")
    end
    if api.IsSellAllJunkEnabled and not api.IsSellAllJunkEnabled() then return end

    local n = api.GetNumJunkItems and api.GetNumJunkItems()
    if n and n == 0 then return end

    local value = JunkValue()
    api.SellAllJunkItems()

    local what = n and ("%d junk item%s"):format(n, n == 1 and "" or "s") or "junk"
    TQT:Print(value > 0 and ("sold %s for about %s."):format(what, Gold(value)) or ("sold %s."):format(what))
end, 0, "selling junk")

---------------------------------------------------------------------------
-- Auto repair: uses the game's own repair function and reports what it cost.
---------------------------------------------------------------------------

local function RepairCostLeft()
    local cost = GetRepairAllCost()
    return cost or 0
end

-- guildPaid / ownPaid are what each source actually paid; left is what is still broken.
local function ReportRepair(guildPaid, ownPaid, left)
    local total = guildPaid + ownPaid
    local msg
    if total <= 0 then
        msg = "repair didn't go through"
    elseif guildPaid > 0 and ownPaid > 0 then
        msg = ("repaired for %s (guild paid %s, you paid %s)"):format(Gold(total), Gold(guildPaid), Gold(ownPaid))
    elseif guildPaid > 0 then
        msg = ("repaired for %s (guild funds)"):format(Gold(total))
    else
        msg = ("repaired for %s"):format(Gold(total))
    end
    if left > 0 then msg = msg .. (", %s still unrepaired"):format(Gold(left)) end
    if total <= 0 and left > 0 then
        TQT:ReportError("repairing", ("repair didn't go through, %s still needs repairing"):format(Gold(left)))
    else
        TQT:Print(msg .. ".")
    end
end

local function RepairWithOwnGold(cost, guildPaid)
    if GetMoney() < cost then
        TQT:Print(("can't afford repairs (%s needed)%s."):format(Gold(cost),
            guildPaid > 0 and (", guild paid " .. Gold(guildPaid)) or ""))
        return
    end
    RepairAllItems()
    C_Timer.After(1, W("checking the repair result", function()
        local left = RepairCostLeft()
        ReportRepair(guildPaid, cost - left, left)
    end))
end

TQT:OnMerchantShow(function()
    if not TQT.db.general.repair then return end
    if not (CanMerchantRepair and CanMerchantRepair()) then return end

    local cost, canRepair = GetRepairAllCost()
    if not canRepair or not cost or cost <= 0 then return end

    local useGuild = TQT.db.general.repairGuild and IsInGuild and IsInGuild()
        and CanGuildBankRepair and CanGuildBankRepair()
    if not useGuild then
        return RepairWithOwnGold(cost, 0)
    end

    -- Guild repair can fall short (empty guild bank, withdraw limit), so check
    -- again a moment later and cover the rest with your own gold.
    RepairAllItems(true)
    C_Timer.After(1, W("checking the guild repair result", function()
        local left = RepairCostLeft()
        local guildPaid = cost - left
        if left <= 0 then
            ReportRepair(guildPaid, 0, 0)
        elseif TQT.merchantOpen then
            RepairWithOwnGold(left, guildPaid)
        else
            ReportRepair(guildPaid, 0, left)
        end
    end))
end, 0, "repairing")

---------------------------------------------------------------------------
-- Reagent restocking. Every class file calls
--   TQT:DefineClass("ROGUE", { {id = 5140, name = "Flash Powder", target = 20} })
-- so the options menu can list them all, but at a vendor only the list of the
-- class you are logged in on is used. Amounts set in the options menu
-- (TQT.db.reagents[itemID]) override the defaults; 0 means don't buy.
---------------------------------------------------------------------------

TQT.classReagents = {}

function TQT:DefineClass(class, list)
    self.classReagents[class] = list
end

-- Returns price, bundle size, stock left (-1 = unlimited), hasExtendedCost.
-- The return list differs between clients, so both APIs are handled.
local function GetMerchantEntry(index)
    if C_MerchantFrame and C_MerchantFrame.GetItemInfo then
        local info = C_MerchantFrame.GetItemInfo(index)
        if not info then return end
        return info.price, info.stackCount, info.numAvailable, info.hasExtendedCost
    end
    local r = { GetMerchantItemInfo(index) }
    local n = select("#", GetMerchantItemInfo(index))
    return r[3], r[4], r[5], r[n] == true
end

local function MerchantItemID(index)
    if GetMerchantItemID then return GetMerchantItemID(index) end
    local link = GetMerchantItemLink(index)
    return link and tonumber(link:match("item:(%d+)"))
end

local function Restock(index, itemID, target)
    local have = GetCount(itemID) or 0
    local need = target - have
    if need <= 0 then return end

    local price, bundle, available, extendedCost = GetMerchantEntry(index)
    if not price then
        return TQT:ReportError("buying reagents", "the vendor gave no price info for item " .. itemID)
    end
    if extendedCost then return end
    bundle = (bundle and bundle > 0) and bundle or 1

    -- limited stock vendors
    if available and available >= 0 then
        need = math.min(need, available * bundle)
    end
    -- don't try to buy more than we can afford (a price of 0 means free)
    if price > 0 then
        need = math.min(need, math.floor(GetMoney() / price) * bundle)
    end
    if need <= 0 then return end

    local bought
    if bundle == 1 then
        local maxStack = GetMerchantItemMaxStack(index) or 20
        bought = 0
        while bought < need do
            local qty = math.min(maxStack, need - bought)
            BuyMerchantItem(index, qty)
            bought = bought + qty
        end
    else
        -- Whole vendor bundles, no quantity argument: its meaning (items vs
        -- bundles) differs between clients and can badly overbuy.
        local bundles = math.ceil(need / bundle)
        for _ = 1, bundles do BuyMerchantItem(index) end
        bought = bundles * bundle
    end

    local link = GetMerchantItemLink(index) or ("item " .. itemID)
    local cost = price > 0 and (" for " .. Gold(price * math.ceil(bought / bundle))) or ""
    TQT:Print(("bought %d x %s%s (now %d/%d)."):format(bought, link, cost, have + bought, target))
end

TQT:OnMerchantShow(function()
    if not TQT.db.general.reagents then return end
    local list = TQT.classReagents[TQT:GetClass()]
    if not list or #list == 0 then return end

    local byID = {}
    for i = 1, GetMerchantNumItems() do
        local id = MerchantItemID(i)
        if id then byID[id] = i end
    end
    for _, r in ipairs(list) do
        local target = TQT.db.reagents[r.id] or r.target
        local index = byID[r.id]
        if index and target > 0 then
            -- one failing reagent must not stop the others
            TQT:Run("buying " .. r.name, Restock, index, r.id, target)
        end
    end
end, 0.5, "buying reagents") -- after junk is sold, and once the vendor list has loaded
