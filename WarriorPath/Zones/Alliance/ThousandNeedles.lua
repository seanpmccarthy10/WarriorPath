-- Alliance zone section: Thousand Needles.
-- Level range 23-40: Forever's Looking For Group tool (warcraft.wiki.gg/wiki/WoW_Forever, checked 2026-12-01).
-- Hub: the Alliance flight master's name as in Classic; the addon matches it against the game's own
-- flight map and falls back to another Alliance flight path in the zone, or the best quest giver.
local _, WP = ...

WP.AddZone({
  area = 400, name = "Thousand Needles", faction = "Alliance",
  min = 23, max = 40,
  hub = nil,
  note = "No Alliance flight path here in Classic; the arrow uses the best quest giver's location.",
})
