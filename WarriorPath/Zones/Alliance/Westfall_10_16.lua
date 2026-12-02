-- Alliance route: Westfall, levels 10-16.
-- Level range 8-24: Forever's Looking For Group tool (warcraft.wiki.gg/wiki/WoW_Forever, checked 2026-12-01).
-- Band 10-16: the route you chose. The section after it isn't built yet, so at 16 zones are ranked by
-- XP waiting until it is.
local _, WP = ...

WP.AddZone({
  area = 40, name = "Westfall", faction = "Alliance",
  min = 8, max = 24,
  band = { 10, 16 }, next = nil,
  hub = "Sentinel Hill",
  note = "Grab the Sentinel Hill flight path when you arrive.",
})
