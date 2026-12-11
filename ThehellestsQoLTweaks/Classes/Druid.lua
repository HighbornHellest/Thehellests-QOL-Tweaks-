-- Druid
-- Rebirth / Gift of the Wild reagents depend on your spell rank, so none are
-- listed yet. Find an ID with /tqt id <shift-click item>, then add a line:
--     { id = 00000, name = "Item name", target = 20 },

-- Item IDs can be double-checked in-game with /tqt id <shift-click item>.

local _, TQT = ...

TQT:DefineClass("DRUID", {
    { id = 17026, name = "Wild Thornroot", target = 20 },
    { id = 17038, name = "Ironwood Seed",  target = 20 },
})
