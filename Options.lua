-- Options: Esc -> Options -> AddOns -> Thehellest's QoL Tweaks
--   main page: the general toggles
--   one sub page per class: every reagent for that class and how many to keep
-- Amounts are saved for every class, but a vendor only ever uses the list of
-- the class you are logged in on.
local _, TQT = ...
local function W(action, fn) return TQT:Wrap(action, fn) end

local CLASS_ORDER = { "DRUID", "HUNTER", "MAGE", "PALADIN", "PRIEST", "ROGUE", "SHAMAN", "WARLOCK", "WARRIOR" }
local CLASS_NAMES = {
    DRUID = "Druid", HUNTER = "Hunter", MAGE = "Mage", PALADIN = "Paladin", PRIEST = "Priest",
    ROGUE = "Rogue", SHAMAN = "Shaman", WARLOCK = "Warlock", WARRIOR = "Warrior",
}
local MAX_AMOUNT = 9999

local function ClassText(class, text)
    local c = RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
    if not c then return text end
    return ("|cff%02x%02x%02x%s|r"):format(c.r * 255, c.g * 255, c.b * 255, text)
end

---------------------------------------------------------------------------
-- Small widget helpers
---------------------------------------------------------------------------

local function NewPage(name)
    local page = CreateFrame("Frame")
    page.name = name
    page.refreshers = {}
    page:Hide()
    page:SetScript("OnShow", W("opening the " .. name .. " options page", function(self)
        for _, r in ipairs(self.refreshers) do r() end
    end))
    return page
end

local function Title(page, text)
    local t = page:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    t:SetPoint("TOPLEFT", 16, -16)
    t:SetText(text)
    return t
end

local function Note(page, anchor, text, yOff)
    local n = page:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    n:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, yOff or -8)
    n:SetWidth(520)
    n:SetJustifyH("LEFT")
    n:SetText(text)
    return n
end

local function Checkbox(page, anchor, label, tooltip, get, set)
    local cb = CreateFrame("CheckButton", nil, page, "UICheckButtonTemplate")
    cb:SetSize(26, 26)
    cb:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -6)
    local text = cb.Text or cb.text or cb:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    text:ClearAllPoints()
    text:SetPoint("LEFT", cb, "RIGHT", 2, 1)
    text:SetFontObject("GameFontHighlight")
    text:SetText(label)
    cb:SetScript("OnClick", W("changing the " .. label .. " setting", function(self)
        set(self:GetChecked() and true or false)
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
    page.refreshers[#page.refreshers + 1] = function() cb:SetChecked(get() and true or false) end
    return cb
end

local function Header(page, anchor, text)
    local h = page:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    h:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -20)
    h:SetText(text)
    return h
end

-- "Label [ 10 ] suffix". Returns the label, which sits 4px right of anchor.
local function NumberBox(page, anchor, label, suffix, tooltip, get, set)
    local text = page:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    text:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 4, -12)
    text:SetText(label)

    local eb = CreateFrame("EditBox", nil, page, "InputBoxTemplate")
    eb:SetSize(50, 20)
    eb:SetPoint("LEFT", text, "RIGHT", 12, 0)
    eb:SetAutoFocus(false)
    eb:SetNumeric(true)
    eb:SetMaxLetters(3)
    if suffix then
        local s = page:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
        s:SetPoint("LEFT", eb, "RIGHT", 4, 0)
        s:SetText(suffix)
    end
    local function commit(self)
        local n = tonumber(self:GetText())
        if n then set(math.floor(n)) end
        self:SetText(tostring(get()))
    end
    local action = "setting " .. label:lower()
    eb:SetScript("OnEnterPressed", W(action, function(self) commit(self); self:ClearFocus() end))
    eb:SetScript("OnEditFocusLost", W(action, commit))
    eb:SetScript("OnEscapePressed", W(action, function(self)
        self:SetText(tostring(get()))
        self:ClearFocus()
    end))
    if tooltip then
        eb:SetScript("OnEnter", W("showing a tooltip", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(label, 1, 1, 1)
            GameTooltip:AddLine(tooltip, nil, nil, nil, true)
            GameTooltip:Show()
        end))
        eb:SetScript("OnLeave", GameTooltip_Hide)
    end
    page.refreshers[#page.refreshers + 1] = function() eb:SetText(tostring(get())) end
    return text
end

local function ScaleSlider(page, anchor, get, set)
    local label = page:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    label:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -14)

    local s = CreateFrame("Slider", nil, page, BackdropTemplateMixin and "BackdropTemplate" or nil)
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
    s:SetScript("OnValueChanged", W("changing the window scale", function(self, v)
        v = math.floor(v * 20 + 0.5) / 20
        setLabel(v)
        if not self.refreshing then set(v) end
    end))
    page.refreshers[#page.refreshers + 1] = function()
        s.refreshing = true
        local v = get()
        s:SetValue(v)
        setLabel(v)
        s.refreshing = false
    end
    return s
end

-- One reagent row: "Flash Powder .......... [ 20 ]"
local function ReagentRow(page, anchor, reagent)
    local label = page:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    label:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -14)
    label:SetWidth(240)
    label:SetJustifyH("LEFT")
    label:SetText(reagent.name)

    local eb = CreateFrame("EditBox", nil, page, "InputBoxTemplate")
    eb:SetSize(60, 20)
    eb:SetPoint("LEFT", label, "LEFT", 256, 0)
    eb:SetAutoFocus(false)
    eb:SetNumeric(true)
    eb:SetMaxLetters(4)

    local function current()
        return TQT.db.reagents[reagent.id] or reagent.target
    end
    local function commit(self)
        local n = tonumber(self:GetText())
        if n then TQT.db.reagents[reagent.id] = math.min(math.max(math.floor(n), 0), MAX_AMOUNT) end
        if TQT.RefreshReagentWindow then TQT:RefreshReagentWindow() end
        self:SetText(tostring(current()))
    end
    local action = "setting the " .. reagent.name .. " amount"
    eb:SetScript("OnEnterPressed", W(action, function(self) commit(self); self:ClearFocus() end))
    eb:SetScript("OnEditFocusLost", W(action, commit))
    eb:SetScript("OnEscapePressed", W(action, function(self)
        self:SetText(tostring(current()))
        self:ClearFocus()
    end))
    eb:SetScript("OnEnter", W("showing a tooltip", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(reagent.name, 1, 1, 1)
        GameTooltip:AddLine(("Item ID %d. Default %d. Set 0 to stop buying it."):format(reagent.id, reagent.target),
            nil, nil, nil, true)
        GameTooltip:Show()
    end))
    eb:SetScript("OnLeave", GameTooltip_Hide)

    page.refreshers[#page.refreshers + 1] = function() eb:SetText(tostring(current())) end
    return label
end

---------------------------------------------------------------------------
-- Pages
---------------------------------------------------------------------------

local function BuildMainPage()
    local page = NewPage(TQT.name)
    local title = Title(page, TQT.name)
    local sub = Note(page, title, "Tweaks that run when you open a vendor, and the ammo & reagent window. Reagent amounts are on the class pages, ammo settings on the Ammo page.", -6)

    local g = TQT.db.general
    local cb = Checkbox(page, sub, "Auto sell junk",
        "Sells all grey items using the game's own Sell All Junk.",
        function() return g.sellJunk end, function(v) g.sellJunk = v end)
    cb = Checkbox(page, cb, "Auto repair",
        "Repairs all your gear when you open a vendor that can repair.",
        function() return g.repair end, function(v) g.repair = v end)
    cb = Checkbox(page, cb, "Repair with guild funds first",
        "Tries the guild bank first, then pays the rest with your own gold. Only matters if auto repair is on.",
        function() return g.repairGuild end, function(v) g.repairGuild = v end)
    cb = Checkbox(page, cb, "Auto buy class reagents",
        "Master switch for reagent buying. Each class page sets what and how much. Only your current class's reagents are ever bought.",
        function() return g.reagents end, function(v) g.reagents = v end)

    -- The ammo + reagent window. Its settings live in TQT.db.ammo (Ammo.lua owns the window).
    local a = TQT.db.ammo
    local win = TQT.itemWindow
    local function Refresh() if win then win.Update() end end

    -- Bag slot counter on the backpack button (BagSlots.lua)
    local function RefreshBags() if TQT.RefreshBagCounter then TQT:RefreshBagCounter() end end
    local bagHead = Header(page, cb, "Bags")
    cb = Checkbox(page, bagHead, "Bag slot counter on the backpack",
        "Shows free/total bag slots on the backpack button: green with plenty of room, yellow then orange when getting low, red when (nearly) full. Quivers, ammo pouches and other special bags are not counted.",
        function() return g.bagCounter end, function(v) g.bagCounter = v; RefreshBags() end)
    cb = Checkbox(page, cb, "Count used slots instead of free",
        "Show used/total instead of free/total. The color still follows how much room is left.",
        function() return g.bagCounterUsed end, function(v) g.bagCounterUsed = v; RefreshBags() end)

    -- Guild price sync (AuctionatorSync.lua)
    local syncHead = Header(page, cb, "Auctionator")
    cb = Checkbox(page, syncHead, "Guild price sync",
        "Shares your Auctionator prices with guild members who also run this addon: your scans go out to the guild, and at login you get newer scans you missed (last 3 days). Newer prices of your own are never overwritten. /tqt sync status shows the last sync.",
        function() return g.auctionatorSync end, function(v) g.auctionatorSync = v end)
    if not (TQT.AuctionatorSyncAvailable and TQT:AuctionatorSyncAvailable()) then
        cb:Disable()
        cb = Note(page, cb, "Auctionator is not loaded, so there is nothing to sync.", -2)
    end

    local head = Header(page, cb, "Ammo & reagent window")
    cb = Checkbox(page, head, "Show window",
        "One movable window with the ammo and class reagents you carry. Each part only shows while you carry something for it.",
        function() return not a.hidden end, function(v) a.hidden = not v; Refresh() end)
    cb = Checkbox(page, cb, "Show ammo",
        "Show the ammo you carry (click one to equip it). The low ammo warning is on the Ammo page.",
        function() return a.showAmmo ~= false end, function(v) a.showAmmo = v; Refresh() end)
    cb = Checkbox(page, cb, "Show reagents",
        "Show the reagents of your current class that you carry, next to the ammo.",
        function() return a.showReagents ~= false end, function(v) a.showReagents = v; Refresh() end)
    cb = Checkbox(page, cb, "Lock position", "Prevent the window from being dragged.",
        function() return a.locked end, function(v) a.locked = v end)
    local low = NumberBox(page, cb, "Low reagent warning below", "%",
        "A reagent's count turns red when you carry less than this percentage of its \"keep up to\" amount on your class page. 0 turns the warning off.",
        function() return g.lowReagentPct or 10 end,
        function(v) g.lowReagentPct = math.min(v, 100); Refresh() end)
    local slider = ScaleSlider(page, low, function() return a.scale or 1 end,
        function(v) a.scale = v; if win then win.SetScale(v) end end)

    local reset = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
    reset:SetSize(130, 22)
    reset:SetPoint("LEFT", slider, "RIGHT", 24, 0)
    reset:SetText("Reset position")
    reset:SetScript("OnClick", W("resetting the window position", function()
        if win then win.ResetPosition() end
        for _, r in ipairs(page.refreshers) do r() end
    end))
    return page
end

local function BuildClassPage(class)
    local page = NewPage(CLASS_NAMES[class])
    local title = Title(page, ClassText(class, CLASS_NAMES[class]))

    local mine = TQT:IsClass(class)
    local text = mine
        and "This is your class: these are bought whenever you open a vendor that sells them."
        or ("Only used when you are logged in on a %s. You can set amounts here ahead of time."):format(CLASS_NAMES[class])
    local anchor = Note(page, title, text .. " Set an amount to 0 to stop buying that item.", -6)

    local list = TQT.classReagents[class] or {}
    if class == "HUNTER" then
        anchor = Note(page, anchor, "Hunters have no reagents. Ammo buying and the ammo window are on the Ammo page, and work for any class with a bow, gun or crossbow.", -14)
    elseif #list == 0 then
        anchor = Note(page, anchor, "No reagents for this class yet.", -14)
    else
        local head = page:CreateFontString(nil, "ARTWORK", "GameFontNormal")
        head:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -16)
        head:SetText("Reagent")
        local head2 = page:CreateFontString(nil, "ARTWORK", "GameFontNormal")
        head2:SetPoint("LEFT", head, "LEFT", 256, 0)
        head2:SetText("Keep up to")
        anchor = head

        for _, reagent in ipairs(list) do
            anchor = ReagentRow(page, anchor, reagent)
        end

        local reset = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
        reset:SetSize(140, 22)
        reset:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -22)
        reset:SetText("Reset to defaults")
        reset:SetScript("OnClick", W("resetting " .. CLASS_NAMES[class] .. " reagent amounts", function()
            for _, reagent in ipairs(list) do TQT.db.reagents[reagent.id] = nil end
            if TQT.RefreshReagentWindow then TQT:RefreshReagentWindow() end
            for _, r in ipairs(page.refreshers) do r() end
        end))
    end
    return page
end

---------------------------------------------------------------------------
-- Registration (new Settings API, with the old InterfaceOptions as fallback)
---------------------------------------------------------------------------

function TQT:OpenOptions(page)
    page = page or self.mainPage
    if not page then return end
    if page.category and Settings and Settings.OpenToCategory then
        Settings.OpenToCategory(page.category:GetID())
    elseif InterfaceOptionsFrame_OpenToCategory then
        -- Called twice: the first call may not scroll to the entry
        InterfaceOptionsFrame_OpenToCategory(page)
        InterfaceOptionsFrame_OpenToCategory(page)
    end
end

TQT:OnReady(function()
    local main = BuildMainPage()
    TQT.mainPage = main

    local pages = {}
    if TQT.ammoPanel then pages[#pages + 1] = TQT.ammoPanel end
    for _, class in ipairs(CLASS_ORDER) do
        pages[#pages + 1] = BuildClassPage(class)
    end

    if Settings and Settings.RegisterCanvasLayoutCategory then
        main.category = Settings.RegisterCanvasLayoutCategory(main, main.name)
        for _, page in ipairs(pages) do
            page.category = Settings.RegisterCanvasLayoutSubcategory(main.category, page, page.name)
        end
        Settings.RegisterAddOnCategory(main.category)
    elseif InterfaceOptions_AddCategory then
        InterfaceOptions_AddCategory(main)
        for _, page in ipairs(pages) do
            page.parent = main.name
            InterfaceOptions_AddCategory(page)
        end
    end
end, "the options menu")
