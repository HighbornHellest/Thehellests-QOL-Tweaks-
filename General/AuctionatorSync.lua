-- Guild price sync for Auctionator: shares Auctionator's auction prices with
-- guild members who also run this addon.
--   * After you scan (full scan, incremental scan or normal searches), the
--     prices you just saw go out to the whole guild in one batch.
--   * At login you ask the guild for newer data; the guildie with the freshest
--     data whispers you what you missed (up to the last 3 days).
-- Received data is merged straight into Auctionator's price table without
-- ever overwriting newer local prices. Does nothing without Auctionator.
-- Setting: TQT.db.general.auctionatorSync. Status: TQT.db.sync. /tqt sync.

local _, TQT = ...
local function W(action, fn) return TQT:Wrap(action, fn) end

local PREFIX = "TQTSync"
local VERSION = 1
local CHUNK = 220            -- payload characters per message (limit is 255 with header)
local SEND_INTERVAL = 0.25   -- seconds between queued messages
local THROTTLE_BACKOFF = 2   -- seconds to wait when the game says we're throttled
local PUSH_DELAY = 20        -- seconds after the last new price before pushing
local CATCHUP_DAYS = 3       -- at most this many days of data in a catch-up
local REASSEMBLY_TIMEOUT = 120
local MAX_KEYS = 25000
local MAX_PRICE = 1e10

local Enc = C_EncodingUtil
local db               -- TQT.db.sync
local hooked = false
local dirty, dirtyCount = {}, 0
local pushTimer

local function Enabled()
    return TQT.db and TQT.db.general.auctionatorSync and Auctionator and Auctionator.Database ~= nil
end

local function HasEncoding()
    return Enc and Enc.SerializeCBOR and Enc.DeserializeCBOR and Enc.CompressString
        and Enc.DecompressString and Enc.EncodeBase64 and Enc.DecodeBase64
end

local function Today()
    return math.floor((time() - Auctionator.Constants.SCAN_DAY_0) / 86400)
end

local function HistoryDays()
    local ok, days = pcall(Auctionator.Config.Get, Auctionator.Config.Options.PRICE_HISTORY_DAYS)
    return (ok and tonumber(days)) or 21
end

local function Realm()
    return Auctionator.State and Auctionator.State.CurrentRealm
end

local function Me()
    return UnitName("player")
end

-- Realm names compared without spaces, dashes or case ("Nyfang", "Ny-fang" ...)
local function NormRealm(r)
    return (r or ""):gsub("[%s%-']", ""):lower()
end

-- Our own guild broadcasts come back to us. The sender may or may not carry
-- "-Realm" (depends on the client and server), so compare the name part, and
-- the realm part only when there is one.
local function IsMe(sender)
    sender = sender or ""
    local name, realm = sender:match("^([^%-]+)%-(.+)$")
    name = name or sender
    if name ~= Me() then return false end
    if not realm then return true end
    local mine = (GetNormalizedRealmName and GetNormalizedRealmName()) or GetRealmName() or ""
    return NormRealm(realm) == NormRealm(mine) or NormRealm(realm) == NormRealm(GetRealmName())
end

local function NewestDay(entry)
    local newest
    for day in pairs(entry.h or {}) do
        local d = tonumber(day)
        if d and (not newest or d > newest) then newest = d end
    end
    return newest
end

local function Debug(msg)
    if db and db.debug then TQT:Print("|cff888888sync:|r " .. msg) end
end

---------------------------------------------------------------------------
-- Send queue: chunks go out at a steady pace, with back-off when throttled.
---------------------------------------------------------------------------

local queue, qHead, qTail = {}, 1, 0 -- items qHead..qTail are waiting
local sending = false
local MAX_TRIES = 15

-- Newer clients return a result code, older ones true/false
local function Throttled(result)
    if result == false then return true end
    if type(result) == "number" and Enum and Enum.SendAddonMessageResult then
        local r = Enum.SendAddonMessageResult
        return result == r.AddonMessageThrottle or result == r.ChannelThrottle
    end
    return false
end

local function Pump()
    local item = queue[qHead]
    if not item then
        queue, qHead, qTail, sending = {}, 1, 0, false
        return
    end
    local result = C_ChatInfo.SendAddonMessage(PREFIX, item.msg, item.channel, item.target)
    if Throttled(result) then
        item.tries = (item.tries or 0) + 1
        if item.tries < MAX_TRIES then
            C_Timer.After(THROTTLE_BACKOFF, W("sending guild price data", Pump))
            return
        end
        -- Give up on this message; the receiver drops the incomplete batch
    end
    queue[qHead] = nil
    qHead = qHead + 1
    C_Timer.After(SEND_INTERVAL, W("sending guild price data", Pump))
end

local function Send(msg, channel, target)
    qTail = qTail + 1
    queue[qTail] = { msg = msg, channel = channel, target = target }
    if not sending then
        sending = true
        Pump()
    end
end

local function QueuedCount() return qTail - qHead + 1 end

-- Control messages: "H|day|time" hello, "V|day|time|count" have, "R|day" request.
-- Data messages:    "D|id|seq|total|chunk".
local nextID = 0
local function SendPayload(payload, channel, target)
    local encoded = Enc.EncodeBase64(Enc.CompressString(Enc.SerializeCBOR(payload)))
    nextID = (nextID + 1) % 100000
    local id = ("%x%x"):format(math.random(0, 4095), nextID)
    local total = math.ceil(#encoded / CHUNK)
    for seq = 1, total do
        local part = encoded:sub((seq - 1) * CHUNK + 1, seq * CHUNK)
        Send(("D|%s|%d|%d|%s"):format(id, seq, total, part), channel, target)
    end
    Debug(("queued %d messages (%d bytes) to %s"):format(total, #encoded, target or channel))
    return total
end

---------------------------------------------------------------------------
-- Building payloads from Auctionator's price table
---------------------------------------------------------------------------

-- Copies one item's data, keeping only days >= fromDay.
local function CopyEntry(entry, fromDay)
    local out = { m = entry.m, h = {}, l = {}, a = {} }
    local any = false
    for day, v in pairs(entry.h or {}) do
        if tonumber(day) >= fromDay then out.h[day] = v; any = true end
    end
    if not any then return end
    for day, v in pairs(entry.l or {}) do
        if tonumber(day) >= fromDay then out.l[day] = v end
    end
    for day, v in pairs(entry.a or {}) do
        if tonumber(day) >= fromDay then out.a[day] = v end
    end
    return out
end

local function BuildPayload(keys, fromDay)
    local items, count = {}, 0
    local data = Auctionator.Database.db
    local function add(key)
        local entry = data[key]
        if type(entry) == "table" and count < MAX_KEYS then
            local copy = CopyEntry(entry, fromDay)
            if copy then items[key] = copy; count = count + 1 end
        end
    end
    if keys then
        for key in pairs(keys) do add(key) end
    else
        for key in pairs(data) do add(key) end
    end
    return { v = VERSION, realm = Realm(), t = db.lastTime or time(), items = items }, count
end

---------------------------------------------------------------------------
-- Merging received data
---------------------------------------------------------------------------

local function ValidKey(key)
    return type(key) == "string" and #key <= 64
        and (key:match("^%d+$") or key:match("^p:%d+$") or key:match("^gr?:[%w:%-]+$")) ~= nil
end

local function ValidNumber(v)
    return type(v) == "number" and v >= 1 and v <= MAX_PRICE and v == math.floor(v)
end

-- Cleans one incoming day table: valid day keys within the history window.
local function CleanDays(t, minDay, maxDay, allowZero)
    local out = {}
    if type(t) ~= "table" then return out end
    for day, v in pairs(t) do
        local d = tonumber(day)
        if d and d >= minDay and d <= maxDay and (ValidNumber(v) or (allowZero and v == 0)) then
            out[tostring(d)] = v
        end
    end
    return out
end

local function Merge(payload, sender)
    if type(payload) ~= "table" or payload.v ~= VERSION or type(payload.items) ~= "table" then
        return Debug("ignored data from " .. sender .. ": unknown format")
    end
    if payload.realm ~= Realm() then
        return Debug("ignored data from " .. sender .. ": other realm " .. tostring(payload.realm))
    end

    local data = Auctionator.Database.db
    local today = Today()
    local minDay, maxDay = today - HistoryDays(), today + 1
    local merged, seen = 0, 0

    for key, inc in pairs(payload.items) do
        seen = seen + 1
        if seen > MAX_KEYS then break end
        if ValidKey(key) and type(inc) == "table" and ValidNumber(inc.m) then
            local h = CleanDays(inc.h, minDay, maxDay)
            if next(h) then
                local l = CleanDays(inc.l, minDay, maxDay)
                local a = CleanDays(inc.a, minDay, maxDay, true)
                local entry = data[key]
                if type(entry) ~= "table" then
                    entry = { l = {}, h = {}, a = {}, m = 0 }
                    data[key] = entry
                end
                entry.h, entry.l = entry.h or {}, entry.l or {}
                entry.a = entry.a or {}
                local localNewest = NewestDay(entry)
                local incNewest = NewestDay({ h = h })

                for day, v in pairs(h) do
                    if not entry.h[day] or v > entry.h[day] then entry.h[day] = v end
                end
                for day, v in pairs(l) do
                    if not entry.l[day] or v < entry.l[day] then entry.l[day] = v end
                end
                for day, v in pairs(a) do
                    if not entry.a[day] or v > entry.a[day] then entry.a[day] = v end
                end
                -- Last seen price: only from data at least as new as ours
                if not localNewest or (incNewest and incNewest >= localNewest) or (entry.m or 0) == 0 then
                    entry.m = inc.m
                end
                merged = merged + 1
            end
        end
    end

    if type(payload.t) == "number" and payload.t <= time() + 300 then
        db.lastTime = math.max(db.lastTime or 0, payload.t)
    end
    db.lastFrom, db.lastCount, db.lastReceived = Ambiguate(sender, "none"), merged, time()
    if merged > 0 then
        TQT:Print(("received %s Auctionator prices from %s."):format(
            BreakUpLargeNumbers and BreakUpLargeNumbers(merged) or merged, Ambiguate(sender, "none")))
    end
end

---------------------------------------------------------------------------
-- Receiving data chunks
---------------------------------------------------------------------------

local partial = {} -- [sender .. id] = { parts = {}, got = n, total = n, started = time }
local expectFrom    -- catch-up responder we whispered a request to

local function OnData(sender, channel, id, seq, total, part)
    seq, total = tonumber(seq), tonumber(total)
    if not seq or not total or total < 1 or total > 5000 or seq < 1 or seq > total then return end
    -- Whispered data is only accepted from the guildie we asked for it
    if channel == "WHISPER" and (not expectFrom or Ambiguate(sender, "none") ~= expectFrom) then return end

    local key = sender .. "|" .. id
    local p = partial[key]
    if not p then
        p = { parts = {}, got = 0, total = total, started = time() }
        partial[key] = p
    end
    if p.total ~= total or p.parts[seq] then return end
    p.parts[seq] = part
    p.got = p.got + 1
    if p.got < total then return end

    partial[key] = nil
    local ok, payload = pcall(function()
        return Enc.DeserializeCBOR(Enc.DecompressString(Enc.DecodeBase64(table.concat(p.parts))))
    end)
    if not ok then return Debug("could not decode data from " .. sender) end
    TQT:Run("merging guild prices from " .. sender, Merge, payload, sender)
end

-- Drops half-received batches that stopped arriving
C_Timer.NewTicker(30, W("cleaning up guild price data", function()
    local now = time()
    for key, p in pairs(partial) do
        if now - p.started > REASSEMBLY_TIMEOUT then partial[key] = nil end
    end
end))

---------------------------------------------------------------------------
-- Push after a scan
---------------------------------------------------------------------------

local function PushDirty(manual)
    pushTimer = nil
    if not Enabled() or not IsInGuild() then
        if manual then TQT:Print("guild price sync: not in a guild, or sync is off.") end
        return
    end
    local keys = dirty
    if dirtyCount == 0 then
        if manual then TQT:Print("guild price sync: nothing new to share since your last push.") end
        return
    end
    dirty, dirtyCount = {}, 0
    local payload, count = BuildPayload(keys, Today())
    if count == 0 then return end
    SendPayload(payload, "GUILD")
    db.lastSent, db.lastSentCount = time(), count
    TQT:Print(("sharing %s Auctionator prices with your guild."):format(
        BreakUpLargeNumbers and BreakUpLargeNumbers(count) or count))
end

local function OnSetPrice(_, dbKey)
    if not Enabled() then return end
    if not dirty[dbKey] then
        dirty[dbKey] = true
        dirtyCount = dirtyCount + 1
    end
    db.lastTime = time()
    db.lastDay = Today()
    if pushTimer then pushTimer:Cancel() end
    pushTimer = C_Timer.NewTimer(PUSH_DELAY, W("sharing prices with the guild", function() PushDirty(false) end))
end

---------------------------------------------------------------------------
-- Catch-up at login
---------------------------------------------------------------------------

local offers = {}         -- replies to our hello: { name, time, count }
local helloFrom = {}      -- [name] = time we saw their hello (we may answer their request)

local function LocalCount()
    local n = 0
    for _ in pairs(Auctionator.Database.db) do n = n + 1 end
    return n
end

local function PickOffer()
    local best
    for _, o in ipairs(offers) do
        if not best or o.time > best.time or (o.time == best.time and o.count > best.count) then best = o end
    end
    offers = {}
    if not best then return Debug("nobody in the guild has newer prices") end
    expectFrom = best.name
    -- Ask from the day of our newest data (inclusive), capped to the last few days
    local since = math.max(db.lastDay or 0, Today() - CATCHUP_DAYS + 1)
    Send(("R|%d"):format(since), "WHISPER", best.name)
    Debug(("asked %s for prices since day %d"):format(best.name, since))
    C_Timer.After(600, function() if expectFrom == best.name then expectFrom = nil end end)
end

local function Hello()
    if not Enabled() or not IsInGuild() then return end
    offers = {}
    Send(("H|%d|%d"):format(db.lastDay or 0, db.lastTime or 0), "GUILD")
    C_Timer.After(6, W("choosing a guildie to sync prices from", PickOffer))
end

local function OnControl(kind, sender, channel, a1, a2, a3)
    local name = Ambiguate(sender, "none")
    if kind == "H" and channel == "GUILD" then
        -- Someone logged in: offer our data if it's newer than theirs
        helloFrom[name] = time()
        local theirTime = tonumber(a2) or 0
        if (db.lastTime or 0) > theirTime and QueuedCount() < 200 then
            -- small random delay so not everyone answers in the same instant
            C_Timer.After(math.random() * 2, function()
                Send(("V|%d|%d|%d"):format(db.lastDay or 0, db.lastTime or 0, LocalCount()), "WHISPER", sender)
            end)
        end
    elseif kind == "V" and channel == "WHISPER" then
        offers[#offers + 1] = { name = name, time = tonumber(a2) or 0, count = tonumber(a3) or 0 }
    elseif kind == "R" and channel == "WHISPER" then
        -- Only answer requests from guildies whose hello we saw recently
        if not helloFrom[name] or time() - helloFrom[name] > 120 then return end
        helloFrom[name] = nil
        local since = math.max(tonumber(a1) or 0, Today() - CATCHUP_DAYS + 1)
        local payload, count = BuildPayload(nil, since)
        if count == 0 then return end
        SendPayload(payload, "WHISPER", sender)
        Debug(("sending %d prices to %s"):format(count, name))
    end
end

---------------------------------------------------------------------------
-- Events and setup
---------------------------------------------------------------------------

local frame = CreateFrame("Frame")
frame:RegisterEvent("CHAT_MSG_ADDON")
frame:SetScript("OnEvent", TQT:Wrap("handling a guild price sync message", function(_, _, prefix, msg, channel, sender)
    if prefix ~= PREFIX or not Enabled() or IsMe(sender) then return end
    if channel ~= "GUILD" and channel ~= "WHISPER" then return end
    local kind, rest = msg:match("^(%a)|(.*)$")
    if kind == "D" then
        local id, seq, total, part = rest:match("^(%w+)|(%d+)|(%d+)|(.+)$")
        if id then OnData(sender, channel, id, seq, total, part) end
    elseif kind then
        local a1, a2, a3 = strsplit("|", rest)
        OnControl(kind, sender, channel, a1, a2, a3)
    end
end))

local function TryHook()
    if hooked then return true end
    if not (Auctionator and Auctionator.Database and Auctionator.Database.SetPrice) then return false end
    hooksecurefunc(Auctionator.Database, "SetPrice", function(...)
        TQT:Run("noting a new Auctionator price", OnSetPrice, ...)
    end)
    hooked = true
    return true
end

-- Newest scan day in Auctionator's data (used once when no sync status exists yet)
local function InitStatusFromData()
    if db.lastDay then return end
    local newest = 0
    for _, entry in pairs(Auctionator.Database.db) do
        if type(entry) == "table" then
            local d = NewestDay(entry)
            if d and d > newest then newest = d end
        end
    end
    db.lastDay = newest
    db.lastTime = Auctionator.Constants.SCAN_DAY_0 + newest * 86400
end

local function Start(attempt)
    if not (Auctionator and Auctionator.Constants) then return end -- Auctionator not installed
    if not HasEncoding() then
        return TQT:ReportError("starting guild price sync",
            "this client lacks C_EncodingUtil compression, so guild price sync is off")
    end
    if not TryHook() then
        -- Auctionator creates its database during its own startup; try again shortly
        if attempt < 10 then C_Timer.After(3, W("starting guild price sync", function() Start(attempt + 1) end)) end
        return
    end
    InitStatusFromData()
    C_Timer.After(20, W("asking the guild for newer prices", Hello))
end

TQT:OnReady(function()
    TQT.db.sync = TQT.db.sync or {}
    db = TQT.db.sync
    C_ChatInfo.RegisterAddonMessagePrefix(PREFIX)
    Start(0)
end, "guild price sync")

---------------------------------------------------------------------------
-- /tqt sync [status|debug]
---------------------------------------------------------------------------

function TQT:AuctionatorSyncAvailable()
    return Auctionator ~= nil and Auctionator.Constants ~= nil
end

function TQT:AuctionatorSyncCommand(arg)
    if not (Auctionator and Auctionator.Database) then
        return TQT:Print("guild price sync needs Auctionator.")
    end
    if not TQT.db.general.auctionatorSync then
        return TQT:Print("guild price sync is off (Options, or /tqt pricesync).")
    end
    if arg == "status" then
        local function ago(t) return t and (SecondsToTime and SecondsToTime(time() - t) .. " ago" or date("%c", t)) or "never" end
        TQT:Print("guild price sync status:")
        print(("  last received: %s from %s (%s prices)"):format(ago(db.lastReceived), db.lastFrom or "-", db.lastCount or 0))
        print(("  last shared: %s (%s prices)"):format(ago(db.lastSent), db.lastSentCount or 0))
        print(("  waiting to share: %d prices, messages queued: %d"):format(dirtyCount, math.max(QueuedCount(), 0)))
    elseif arg == "debug" then
        db.debug = not db.debug
        TQT:Print("guild price sync debug " .. (db.debug and "on" or "off"))
    else
        if pushTimer then pushTimer:Cancel() end
        PushDirty(true)
        Hello()
        TQT:Print("asked the guild for newer prices.")
    end
end
