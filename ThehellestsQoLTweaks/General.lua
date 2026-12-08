-- General: things every class gets. Auto sell junk, auto repair, and the
-- reagent restocking engine that the class files feed.
local _, TQT = ...

local GetCount = (C_Item and C_Item.GetItemCount) or GetItemCount

---------------------------------------------------------------------------
-- Auto sell junk: uses the game's own "Sell All Junk" function.
---------------------------------------------------------------------------

TQT:OnMerchantShow(function()
    if not TQT.db.general.sellJunk then return end
    local api = C_MerchantFrame
    if not (api and api.SellAllJunkItems) then return end
    if api.IsSellAllJunkEnabled and not api.IsSellAllJunkEnabled() then return end

    local n = api.GetNumJunkItems and api.GetNumJunkItems()
    if n and n == 0 then return end

    api.SellAllJunkItems()
    TQT:Print(n and ("sold %d junk item%s."):format(n, n == 1 and "" or "s") or "sold junk.")
end)

---------------------------------------------------------------------------
-- Auto repair: uses the game's own repair function.
---------------------------------------------------------------------------

local function RepairWithOwnGold(cost)
    if GetMoney() < cost then
        TQT:Print("can't afford repairs (" .. GetCoinTextureString(cost) .. ").")
        return
    end
    RepairAllItems()
    TQT:Print("repaired for " .. GetCoinTextureString(cost) .. ".")
end

TQT:OnMerchantShow(function()
    if not TQT.db.general.repair then return end
    if not (CanMerchantRepair and CanMerchantRepair()) then return end

    local cost, canRepair = GetRepairAllCost()
    if not canRepair or not cost or cost <= 0 then return end

    local useGuild = TQT.db.general.repairGuild and IsInGuild()
        and CanGuildBankRepair and CanGuildBankRepair()
    if not useGuild then
        return RepairWithOwnGold(cost)
    end

    -- Guild repair can fall short (empty guild bank, withdraw limit), so check
    -- again a moment later and cover the rest with your own gold.
    RepairAllItems(true)
    C_Timer.After(1, function()
        local left = GetRepairAllCost()
        if not left or left <= 0 then
            TQT:Print("repaired with guild funds (" .. GetCoinTextureString(cost) .. ").")
        elseif TQT.merchantOpen then
            TQT:Print("guild funds fell short; paying the rest yourself.")
            RepairWithOwnGold(left)
        end
    end)
end)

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
    if extendedCost then return end
    bundle = (bundle and bundle > 0) and bundle or 1

    -- limited stock vendors
    if available and available >= 0 then
        need = math.min(need, available * bundle)
    end
    -- don't try to buy more than we can afford
    if price and price > 0 then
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
    TQT:Print(("bought %d x %s (now %d/%d)."):format(bought, link, have + bought, target))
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
        if index and target > 0 then Restock(index, r.id, target) end
    end
end, 0.5) -- after junk is sold, and once the vendor list has loaded
