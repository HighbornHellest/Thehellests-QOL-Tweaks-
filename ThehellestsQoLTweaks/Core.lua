-- Core: shared namespace, saved variables, merchant event dispatcher, /tqt command.
local ADDON, TQT = ...

TQT.name = "Thehellest's QoL Tweaks"

local PREFIX = "|cff33ff99TQT|r: "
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

-- A failing module must not stop the others, so every callback is wrapped.
local function Run(fn)
    local ok, err = pcall(fn)
    if not ok then geterrorhandler()(err) end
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
    },
    reagents = {}, -- [itemID] = buy amount you set in the options menu (0 = off)
    hunter = {},   -- AmmoCount keeps its own settings in here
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
function TQT:OnReady(fn)
    if self.ready then Run(fn) else readyQueue[#readyQueue + 1] = fn end
end

---------------------------------------------------------------------------
-- Merchant dispatcher: one MERCHANT_SHOW listener, handlers run in load order.
-- delay > 0 waits a moment (lets sold junk pay out / the vendor list fill in).
---------------------------------------------------------------------------

local merchantHandlers = {}
function TQT:OnMerchantShow(fn, delay)
    merchantHandlers[#merchantHandlers + 1] = { fn = fn, delay = delay or 0 }
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("MERCHANT_SHOW")
frame:RegisterEvent("MERCHANT_CLOSED")

frame:SetScript("OnEvent", function(self, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 ~= ADDON then return end
        ThehellestsQoLTweaksDB = ThehellestsQoLTweaksDB or {}
        ApplyDefaults(ThehellestsQoLTweaksDB, DEFAULTS)
        TQT.db = ThehellestsQoLTweaksDB
        TQT.ready = true
        self:UnregisterEvent("ADDON_LOADED")
        for _, fn in ipairs(readyQueue) do Run(fn) end
        readyQueue = {}
    elseif event == "MERCHANT_SHOW" then
        TQT.merchantOpen = true
        if not TQT.ready then return end
        for _, h in ipairs(merchantHandlers) do
            if h.delay > 0 then
                C_Timer.After(h.delay, function()
                    if TQT.merchantOpen then Run(h.fn) end
                end)
            else
                Run(h.fn)
            end
        end
    elseif event == "MERCHANT_CLOSED" then
        TQT.merchantOpen = false
    end
end)

---------------------------------------------------------------------------
-- /tqt
---------------------------------------------------------------------------

local TOGGLES = {
    junk     = { key = "sellJunk",    label = "auto sell junk" },
    repair   = { key = "repair",      label = "auto repair" },
    guild    = { key = "repairGuild", label = "repair with guild funds first" },
    reagents = { key = "reagents",    label = "auto buy class reagents" },
}
local TOGGLE_ORDER = { "junk", "repair", "guild", "reagents" }

local function OnOff(v) return v and "|cff00ff00on|r" or "|cffff4444off|r" end

SLASH_TQT1 = "/tqt"
SlashCmdList.TQT = function(msg)
    msg = msg or ""
    local cmd = msg:match("^%s*(%S*)"):lower()
    local g = TQT.db and TQT.db.general
    if not g then return end

    local toggle = TOGGLES[cmd]
    if toggle then
        g[toggle.key] = not g[toggle.key]
        TQT:Print(toggle.label .. " " .. OnOff(g[toggle.key]))
    elseif cmd == "config" or cmd == "options" then
        TQT:OpenOptions()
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
        print("  /tqt id <shift-click item> - print an item's ID")
        if TQT:IsClass("HUNTER") then
            print("  /ammo - hunter ammo window commands")
        end
    end
end
