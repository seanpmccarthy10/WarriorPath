-- Alliance zone section: Hillsbrad Foothills.
-- Level range 18-34: Forever's Looking For Group tool (warcraft.wiki.gg/wiki/WoW_Forever, checked 2026-12-01).
-- Hub: the Alliance flight master's name as in Classic; the addon matches it against the game's own
-- flight map and falls back to another Alliance flight path in the zone, or the best quest giver.
local _, WP = ...

WP.AddZone({
  area = 267, name = "Hillsbrad Foothills", faction = "Alliance",
  min = 18, max = 34,
  hub = "Southshore",
})
