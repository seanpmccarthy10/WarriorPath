-- Alliance zone section: Dun Morogh.
-- Level range 1-14: Forever's Looking For Group tool (warcraft.wiki.gg/wiki/WoW_Forever, checked 2026-12-01).
-- Hub: the Alliance flight master's name as in Classic; the addon matches it against the game's own
-- flight map and falls back to another Alliance flight path in the zone, or the best quest giver.
local _, WP = ...

WP.AddZone({
  area = 1, name = "Dun Morogh", faction = "Alliance",
  min = 1, max = 14,
  hub = nil,
  note = "Dun Morogh has no flight master of its own (Ironforge's is in the city).",
})
