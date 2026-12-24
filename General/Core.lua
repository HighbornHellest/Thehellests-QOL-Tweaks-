-- Core: shared namespace, saved variables, error reporting, merchant event
-- dispatcher and the /tqt command.
local ADDON, TQT = ...

TQT.name = "Thehellest's QoL Tweaks"

local PREFIX = "|cff33ff99Thehellests tweaks|r: "
function TQT:Print(msg)
    print(PREFIX .. msg)
end

function TQT:GetClass()
    if not self.playerClass then
        self.playerClass = select(2, UnitClass("player"))
    end
    return self.playerClass
end

function TQT:IsClass(class)
    return self:GetClass() == class
end

-- Gold/silver/copper text. The game function for this moved into C_CurrencyInfo
-- on newer clients, so try both and fall back to plain text.
function TQT:Money(copper)
    copper = math.floor(copper or 0)
    local fn = (C_CurrencyInfo and C_CurrencyInfo.GetCoinTextureString) or GetCoinTextureString
    if fn then return fn(copper) end
    return ("%dg %ds %dc"):format(math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100)
end

---------------------------------------------------------------------------
-- Error reporting. Nothing in this addon fails silently: every error is
-- printed to chat with what it was doing and the error text, kept in a log
-- (/tqt errors), and handed to the game's own error handler too, so the red
-- popup / BugSack still get the full stack.
---------------------------------------------------------------------------

local errorLog = {}
local lastPrinted = {} -- key -> { time, suppressed }
local REPEAT_WINDOW = 10 -- identical errors print at most once per this many seconds

local function ShortMessage(msg)
    msg = tostring(msg)
    return (msg:gsub("Interface[/\\]AddOns[/\\]" .. ADDON .. "[/\\]", ""))
end

-- action: what the addon was trying to do ("buying ammo at the vendor")
-- err:    the error text (or a plain description for a problem that isn't an exception)
function TQT:ReportError(action, err, trace)
    local msg = ShortMessage(err)
    errorLog[#errorLog + 1] = { action = action, msg = msg, trace = trace, at = date and date("%H:%M:%S") or "" }
    if #errorLog > 30 then table.remove(errorLog, 1) end

    local key = action .. "\n" .. msg
    local now = GetTime and GetTime() or 0
    local last = lastPrinted[key]
    if last and now - last.time < REPEAT_WINDOW then
        last.suppressed = last.suppressed + 1
    else
        local extra = (last and last.suppressed > 0) and (" (+%d repeats)"):format(last.suppressed) or ""
        lastPrinted[key] = { time = now, suppressed = 0 }
        print(PREFIX .. "|cffff4444error while " .. action .. ":|r " .. msg .. extra)
    end

    local handler = geterrorhandler and geterrorhandler()
    if handler then
        handler(("%s: error while %s: %s"):format(ADDON, action, tostring(err)))
    end
end

local function CaptureError(e)
    return { msg = e, trace = debugstack and debugstack(3, 8, 0) or nil }
end

-- Runs fn(...) and reports any error. `action` is a string, or a function that
-- receives the same arguments and returns one (for things like event names).
function TQT:Run(action, fn, ...)
    local n = select("#", ...)
    local args = { ... }
    local ok, result = xpcall(function() return fn(unpack(args, 1, n)) end, CaptureError)
    if ok then return true, result end
    if type(action) == "function" then
        local good, name = pcall(action, unpack(args, 1, n))
        action = good and name or "running addon code"
    end
    self:ReportError(action, result.msg, result.trace)
    return false
end

-- Returns a function that runs fn through TQT:Run (for SetScript, timers, ...).
function TQT:Wrap(action, fn)
    return function(...) return TQT:Run(action, fn, ...) end
end

---------------------------------------------------------------------------
-- Saved variables
---------------------------------------------------------------------------

local DEFAULTS = {
    general = {
        sellJunk = true,
        repair = true,
        repairGuild = false, -- try guild funds first, then your own gold
        reagents = true,
        lowReagentPct = 10, -- reagent count turns red below this % of its "keep up to" amount
        bagCounter = true,      -- free/total slot counter on the backpack button
        bagCounterUsed = false, -- show used slots instead of free ones
        auctionatorSync = true, -- share Auctionator prices with guild members (AuctionatorSync.lua)
    },
    reagents = {}, -- [itemID] = buy amount you set in the options menu (0 = off)
    ammo = {},     -- Ammo.lua keeps its own settings in here
}

local function ApplyDefaults(dst, src)
    for k, v in pairs(src) do
        if type(v) == "table" then
            if type(dst[k]) ~= "table" then dst[k] = {} end
            ApplyDefaults(dst[k], v)
        elseif dst[k] == nil then
            dst[k] = v
        end
    end
end

-- Saved variables only exist once ADDON_LOADED fires, so modules queue their
-- setup here instead of touching TQT.db while their file loads.
local readyQueue = {}
function TQT:OnReady(fn, label)
    local action = "starting " .. (label or "a module")
    if self.ready then self:Run(action, fn) else readyQueue[#readyQueue + 1] = { fn = fn, action = action } end
end

---------------------------------------------------------------------------
-- Startup check. Some game functions moved into namespaces (C_Item, C_Container,
-- ...) on newer clients and some may be gone. Each entry lists every place the
-- function can live; one that exists nowhere is reported once at login, instead
-- of being found one error at a time while standing at a vendor.
---------------------------------------------------------------------------

local needed = {}
-- Need(name, where it may live, where else it may live, ...)
local function Need(name, ...)
    needed[#needed + 1] = { name = name, n = select("#", ...), ... }
end

Need("GetItemInfo",              C_Item and C_Item.GetItemInfo, GetItemInfo)
Need("GetItemInfoInstant",       C_Item and C_Item.GetItemInfoInstant, GetItemInfoInstant)
Need("GetItemCount",             C_Item and C_Item.GetItemCount, GetItemCount)
Need("EquipItemByName",          C_Item and C_Item.EquipItemByName, EquipItemByName)
Need("GetContainerNumSlots",     C_Container and C_Container.GetContainerNumSlots, GetContainerNumSlots)
Need("GetContainerNumFreeSlots", C_Container and C_Container.GetContainerNumFreeSlots, GetContainerNumFreeSlots)
Need("GetContainerItemID",       C_Container and C_Container.GetContainerItemID, GetContainerItemID)
Need("GetInventoryItemID",       GetInventoryItemID)
Need("BuyMerchantItem",          BuyMerchantItem)
Need("GetMerchantNumItems",      GetMerchantNumItems)
Need("GetMerchantItemLink",      GetMerchantItemLink)
Need("GetMerchantItemMaxStack",  GetMerchantItemMaxStack)
Need("GetMerchantItemInfo",      C_MerchantFrame and C_MerchantFrame.GetItemInfo, GetMerchantItemInfo)
Need("CanMerchantRepair",        CanMerchantRepair)
Need("GetRepairAllCost",         GetRepairAllCost)
Need("RepairAllItems",           RepairAllItems)

TQT:OnReady(function()
    for _, entry in ipairs(needed) do
        local found = false
        for i = 1, entry.n do
            if entry[i] then found = true end
        end
        if not found then
            TQT:ReportError("checking this client",
                entry.name .. " doesn't exist on this client, so features that use it won't work")
        end
    end
end, "the client compatibility check")

---------------------------------------------------------------------------
-- Merchant dispatcher: one MERCHANT_SHOW listener, handlers run in load order.
-- delay > 0 waits a moment (lets sold junk pay out / the vendor list fill in).
-- label names the job for error messages, e.g. "selling junk".
---------------------------------------------------------------------------

local merchantHandlers = {}
function TQT:OnMerchantShow(fn, delay, label)
    merchantHandlers[#merchantHandlers + 1] = {
        fn = fn, delay = delay or 0, action = (label or "a vendor task") .. " at the vendor",
    }
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("MERCHANT_SHOW")
frame:RegisterEvent("MERCHANT_CLOSED")

frame:SetScript("OnEvent", function(self, event, arg1)
    TQT:Run("handling the " .. event .. " event", function()
        if event == "ADDON_LOADED" then
            if arg1 ~= ADDON then return end
            ThehellestsQoLTweaksDB = ThehellestsQoLTweaksDB or {}
            ApplyDefaults(ThehellestsQoLTweaksDB, DEFAULTS)
            TQT.db = ThehellestsQoLTweaksDB
            TQT.ready = true
            self:UnregisterEvent("ADDON_LOADED")
            for _, job in ipairs(readyQueue) do TQT:Run(job.action, job.fn) end
            readyQueue = {}
        elseif event == "MERCHANT_SHOW" then
            TQT.merchantOpen = true
            if not TQT.ready then return end
            for _, h in ipairs(merchantHandlers) do
                if h.delay > 0 then
                    C_Timer.After(h.delay, function()
                        if TQT.merchantOpen then TQT:Run(h.action, h.fn) end
                    end)
                else
                    TQT:Run(h.action, h.fn)
                end
            end
        elseif event == "MERCHANT_CLOSED" then
            TQT.merchantOpen = false
        end
    end)
end)

---------------------------------------------------------------------------
-- /tqt
---------------------------------------------------------------------------

local TOGGLES = {
    junk     = { key = "sellJunk",    label = "auto sell junk" },
    repair   = { key = "repair",      label = "auto repair" },
    guild    = { key = "repairGuild", label = "repair with guild funds first" },
    reagents = { key = "reagents",    label = "auto buy class reagents" },
    bags     = { key = "bagCounter",  label = "bag slot counter on the backpack" },
    pricesync = { key = "auctionatorSync", label = "guild price sync (Auctionator)" },
}
local TOGGLE_ORDER = { "junk", "repair", "guild", "reagents", "bags", "pricesync" }

local function OnOff(v) return v and "|cff00ff00on|r" or "|cffff4444off|r" end

local function HandleSlash(msg)
    local cmd = msg:match("^%s*(%S*)"):lower()
    local g = TQT.db and TQT.db.general
    if not g then
        return TQT:Print("still loading, try again in a moment.")
    end

    local toggle = TOGGLES[cmd]
    if toggle then
        g[toggle.key] = not g[toggle.key]
        TQT:Print(toggle.label .. " " .. OnOff(g[toggle.key]))
        if toggle.key == "bagCounter" and TQT.RefreshBagCounter then TQT:RefreshBagCounter() end
    elseif cmd == "config" or cmd == "options" then
        TQT:OpenOptions()
    elseif cmd == "sync" then
        local arg = (msg:match("^%s*%S+%s+(%S+)") or ""):lower()
        if TQT.AuctionatorSyncCommand then TQT:AuctionatorSyncCommand(arg) end
    elseif cmd == "errors" then
        if #errorLog == 0 then return TQT:Print("no errors this session.") end
        TQT:Print(("%d error%s this session (newest last):"):format(#errorLog, #errorLog == 1 and "" or "s"))
        for i = math.max(1, #errorLog - 9), #errorLog do
            local e = errorLog[i]
            print(("  [%s] while %s: %s"):format(e.at, e.action, e.msg))
        end
        local last = errorLog[#errorLog]
        if last.trace then print("  stack of the newest:\n" .. last.trace) end
    elseif cmd == "id" then
        -- /tqt id [shift-click an item] -> prints its item ID (for reagent tables)
        local id = msg:match("item:(%d+)")
        TQT:Print(id and ("item ID " .. id) or "shift-click an item after /tqt id")
    else
        TQT:Print("commands:")
        for _, name in ipairs(TOGGLE_ORDER) do
            local t = TOGGLES[name]
            print(("  /tqt %s - %s (%s)"):format(name, t.label, OnOff(g[t.key])))
        end
        print("  /tqt config - open the options menu")
        print("  /tqt errors - show errors from this session")
        print("  /tqt id <shift-click item> - print an item's ID")
        print("  /tqt sync - share your Auctionator prices and ask the guild for newer ones")
        print("  /tqt sync status - when prices were last shared/received")
        print("  /ammo - ammo window and ammo buying (all classes)")
        print("  /ammo reagents - show/hide your reagents in the ammo window")
    end
end

SLASH_TQT1 = "/tqt"
SlashCmdList.TQT = function(msg)
    msg = msg or ""
    local cmd = msg:match("^%s*(%S*)"):lower()
    TQT:Run("running /tqt " .. cmd, HandleSlash, msg)
end
