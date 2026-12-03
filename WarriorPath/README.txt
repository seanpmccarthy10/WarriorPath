WarriorPath 2.4.5 - free 1-60 leveling guide for WoW Forever, any class (Alliance zones so far)

ZONE POOL + CLASSES (2.2)
- Zones live in Zones\<Faction>\, one file per zone (Zones\Zones.lua explains the fields).
  Alliance: every zone for levels 1-30 (Elwynn, Dun Morogh, Teldrassil, Westfall, Loch Modan,
  Darkshore, Redridge, Stonetalon, Wetlands, Duskwood, Hillsbrad, Ashenvale, Thousand Needles,
  Arathi, Alterac, Desolace, Stranglethorn) plus the 50-60 zones. Level ranges are Forever's
  Looking For Group ranges.
- Zone pool: every zone whose level range fits your level is in play. Its quests compete by XP
  against the real cost of doing them from where you are, so nearby quests win and quests that send
  you to another zone are followed there. It goes by where you are, not your race: a dwarf who
  starts in Elwynn is guided through Elwynn.
- Moving zones: when your zone has nothing ranked left and your log is done, you're sent to the zone
  with the most XP waiting per yard (or second, once your pace is learned) of travel to get there.
- Choose a zone: the "Zone v" button next to the tabs lists Auto (the best zone for your level), the zones
  that fit your level with the XP waiting there, then every other zone. Pick one to lock the guide there;
  pick Auto to unlock. Same as /wpath zone Duskwood and /wpath zone. /wpath zones lists the pool.
- Any class: class quests come from QuestieDB, and the trainer reminder looks for your own class's
  trainers. Classes\Warrior.lua keeps the warrior extras (Sunken Temple warrior chain note).
- XP per level covers 1-59 (Forever table).


HOW IT PICKS WHAT TO DO (1.2 - real data only, nothing guessed)
- XP: the game's own reward XP for quests in your log; otherwise QuestieDB's Forever XP table (real
  player data). If neither has it, the quest shows "XP unknown" and isn't ranked or filtered.
- Cost: real map distance (giver -> unfinished objectives -> turn-in). Once WarriorPath has learned
  YOUR pace (your speed, time per kill, per item looted, per object), cost becomes minutes at your pace.
  Until then it ranks by XP and distance only. Progress shows in the panel header and /wpath status.
- Dungeons are ranked once you've done a run: your own run time and XP are recorded when you leave.
- Steps it can't measure honestly (other continent, unknown XP, dungeons with no run data) are listed
  below the ranked ones, never guessed.
- Balanced filter: quests under 60% of the typical XP-per-cost available to you right now are skipped
  (needs 5+ quests with known values to judge). See them with reasons in the Skipped tab. Both the
  "typical" figure and the judgement use the whole trip from where you are (ride to the giver + the
  quest). A cost that leaves out a pace you haven't learned yet counts as unknown: not judged, not counted.
- Group (elite) quests while you're solo: listed at the bottom tagged "(needs a group)", never the arrow's
  target. Their pickup can still be done on the way or at a hub you're at, so it's ready when you group.
  In a group, or once the game colours the quest green or gray for you, they're ranked like any quest.
- Directions: hearth (if it lands you closer) -> flight -> Menethil/Theramore boat -> flight -> ride,
  using flight paths you've actually learned. Open any flight master's map once so it learns them.
- Quest rewards: when there's a choice, WarriorPath leaves it to you.

HUB SWEEPS, MAP PINS, STATS (1.4)
- Hub sweep: when worthwhile pickups/turn-ins are clustered around you (each within 150 yards of you
  or of another stop), they're done first, nearest-next, before you leave. Quests at the same NPC are
  one stop ("Muigin: turn in 1, pick up 2"). Rows show "hub 1/4". /wpath sweep toggles it.
- Map pins: your next stops are numbered pins on the world map and minimap (color = step type;
  hover for details). Turn them off in the options window. Needs Questie loaded (uses its HereBeDragons library).
- Blizzard waypoint: the current target is set as the game's own waypoint (WaypointUI shows it). If
  you placed a waypoint yourself, WarriorPath leaves it alone. /wpath waypoint toggles it.
- Stats tab / /wpath stats: XP to the next level and to 60, your XP per hour and the time both take at
  that rate, rested XP, this session's XP (quests vs kills), and active time per level.
  Your XP per hour comes from your play within 2 levels of your level, newest first, up to the last 5
  hours of it, and says how much play it's based on. Until there are 5 minutes of that with some XP,
  the game's /played time at this level is used (it counts idle time, so it runs low; it says so).
  Only active time counts: the clock stops after 2 minutes with no movement, fighting, casting, XP,
  looting or NPC window (or when the game marks you AFK), back-dated to your last action.

BOATS (1.5)
- WoW Forever's boats are part of the travel math: Stormwind Harbor <-> Auberdine, Menethil <-> Theramore,
  the Menethil -> Southshore -> Auberdine loop, Booty Bay <-> Ratchet, and Steamwheedle Port (Tanaris)
  <-> Powderfuse Port (Riverglades).
- Dock positions come from Questie's dock NPCs (Stormwind Harbor, Southshore, Ratchet, Booty Bay) and
  published coordinates (Steamwheedle, Powderfuse). Menethil, Auberdine and Theramore are learned the
  first time you ride from/to them.
- Every boat trip you take is timed (wait at the dock included). Once a route is timed, quests across
  the water get a real cost and are ranked alongside everything else. Before that they're listed with
  the boat to take, below the ranked steps.

PANEL
- Tabs: Next (every step, scroll with the mouse wheel), Plan 50-60 (projected route by zone and
  dungeon, with the level you'd reach), Drop (quests in your log worth abandoning, with reasons),
  Skipped (restore anything), Done (turn-in history), Stats (time to level and to 60).
- A quest on the Drop list is never recommended: it's shown at the bottom of Next as "(drop?)".
  Group quests in your log are held at the bottom while you're solo (see above).
- Drop suggestions: failed quests, gray quests (the game cuts their XP), dungeon quests you've
  out-levelled, and - once your pace is learned - quests under 30% of the
  typical XP-per-effort. A quest whose chain is worth finishing or leads to a dungeon quest isn't
  suggested. Ctrl+click opens the game's own Abandon confirmation; Alt+click = keep it.
- Drag the bottom-right corner to resize. Drag the arrow or the panel to move it.

WHAT IT DOES
- Arrow (top of screen) pointing at your next step, with distance. Green = you're facing it.
- Step list under the arrow: TURN IN / DO / PICK UP / DUNGEON / TRAIN / TRAVEL.
  Plain clicks change nothing (hover a step to read it). A plain click on a quest step
  (PICK UP, DO, TURN IN) opens Questie's Quest Details window for it, incl. Questie's "Doable" line.
  Pickups whose cost can't be measured ("unranked") are never slipped in on the way or in a hub sweep.
  When you talk to a quest giver, any quest QuestieDB says it starts that it doesn't actually offer you
  is hidden (a chat line tells you). If you already met its required level, it stays hidden until the giver
  offers it or you finish one of its prerequisites; otherwise it comes back when you level up.
  The opposite too: a quest a giver actually offers you (quest window or NPC list) is trusted from then on,
  even if QuestieDB's race data or Questie's "not available" check says otherwise.
  And when Questie's only reason for "not available" is your race while the quest's own race data includes
  your race, that "no" is ignored (WarriorPath still checks level, prerequisites and the rest itself).
  Ctrl+click a step to lock the arrow on it
  (Ctrl+click again to release). Alt+click to skip it: a PICK UP is saved on this character - if the
  data says you already meet its level it stays skipped until you restore it (Skipped tab), otherwise it
  comes back at your next level. Other steps stay skipped until you log out or /reload.
  Hover a step for details (dungeon prep quests, warrior chain, how to get there).
- Too high for you: a quest 3+ levels above you is held - listed at the bottom as "(too high)", never
  the arrow target or a detour, not counted in zone XP (but still listed for every zone that fits your
  level, even one with nothing doable yet), and back on its own once you reach the level
  shown ("ready at level N"). Kill/loot objectives are judged by the real level of the (hostile)
  monsters that can do them; objects, places and friendly markers (e.g. the Andorhal towers) by the
  quest's own level; deliveries and talk-to quests are never held. Finished objectives don't count.
- Step titles use the game's own quest difficulty colour (gray/green/yellow/orange/red).
- Party mode (automatic in a group): WarriorPath users in a group swap quest logs. A quest a partner has
  that you can pick up becomes a PICK UP step ("party: Sean has it"), in any zone; if you can't take it
  yet because you're missing a prerequisite, that prerequisite becomes the pickup ("unlocks X"). Your own
  quests show "party 1/2" and who's missing them and why (can pick it up, needs level N, needs X first,
  already done). Quests someone's missing are listed on top as PARTY rows: Ctrl+click shares the quest
  when the game allows it. Group members without WarriorPath: the game shows whether they have a quest
  that's in your log, but not why not. /wpath party lists it all in chat.
- No effect on the game's frame rate: all heavy work (rebuilding the list, reading QuestieDB, the Plan)
  runs in the background at most 2 ms per frame, spread over as many frames as it needs. The list is
  rebuilt when you've moved 20 yards (or every 30 s) and right away on quest, level, group and zone
  changes. /wpath perf shows the longest frame WarriorPath used and any skips (frames over 16.7 ms).
- /wpath why: for the quests around your level, how many are available and the first reason each other
  one isn't (in your log, done, needs a higher level, Questie says not available, prerequisite...), with
  examples; then why available ones aren't in the list (low for the effort, zone not in use, ...).
- It works out the next step from your real quest log, what you've completed, and QuestieDB's
  Forever quest data (givers, objectives, turn-ins, prerequisites). It is not a fixed script, so
  quests you've already done or skipped never show up.
- Plan tab time to 60 (1.8): once your pace is learned, adds up each quest's riding (giver -> objectives ->
  turn-in) at your speed + its kills/loot/objects at your measured times, riding between quests (under
  1000 yd), and your own dungeon run times. Flights, boats, dungeons you haven't run and quests with no
  timeable path are listed as "not counted yet" instead of guessed. Your XP/hour estimate is shown below it.
- Flight times: every flight you take is timed (take-off to landing) and kept per route; the Plan tab
  uses your own timings for flights between quests and zones. Until a route has been flown once, a trip
  that needs it is listed as "not counted yet". Frequent Flier = 20% faster. /wpath flights shows them.
- Zone plan: ranks the 50-60 zones by how many quests you can still pick up there.
- Dungeons: recommends one when you hold or can grab 2+ of its quests, tells you where to pick them up,
  and points to the entrance. Dungeon quests get priority (Forever gives dungeon quests big XP).
- Warrior: flags warrior class quests, and reminds you to visit a Warrior Trainer when you've levelled
  since your last visit.
- Auto accept + auto turn-in. Quests with a choice of rewards wait for you. Never auto-pays gold.
  Hold SHIFT when talking to an NPC to pause automation.
- Learns locations as you play (where you got / turned in / progressed a quest) for brand-new
  Forever quests QuestieDB doesn't know yet.

OPTIONS: the gear button at the top right of the panel, /wpath options, or the game's Options > AddOns >
  WarriorPath. Panel (show, step list, lock, rows, size, reset position), Quests (auto-accept, auto turn-in),
  Guide (map pins, waypoint, nearby steps in one pass), and Reset (restore skipped, rescan, restart stats, debug).
REPORTS: /wpath help lists them - steps, skipped, drop, stats, effort, zones, dungeons, flights, why, check,
  party, status, perf.

NOTES
- Needs QuestieDB (you have it) for quest locations. Without it, it still runs from your quest log.
- If Questie's or Leatrix Plus's own auto-accept is also on, turn one of them off to avoid doubled actions.
- Blackmaw Hold and Shaper's Terrace have no published entrance coordinates; the arrow uses the zone's flight master.
- Map table and quest data come from QuestieDB (GPL-3.0).
