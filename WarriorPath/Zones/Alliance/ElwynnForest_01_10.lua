-- Alliance route: Elwynn Forest, levels 1-10.
-- Level range 1-14: Forever's Looking For Group tool (warcraft.wiki.gg/wiki/WoW_Forever, checked 2026-12-01).
-- Band 1-10 and the move on to Westfall: the route you chose.
-- Elwynn has no flight master of its own (Stormwind's is in the city), so the arrow uses the best
-- quest giver's real location when it sends you here.
local _, WP = ...

WP.AddZone({
  area = 12, name = "Elwynn Forest", faction = "Alliance",
  min = 1, max = 14,
  band = { 1, 10 }, next = "Westfall",
  hub = nil,
  note = "Coming from another starting zone: set your hearthstone at the Lion's Pride Inn in Goldshire.",
})
