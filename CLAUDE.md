# WarriorPath - working rules

## The repo is the source of truth
- Every change is made in this repo, tested, committed and pushed to `main`. Never change only the installed
  copy in the game's AddOns folder.
- Sean's install: `C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\WarriorPath`.
  After pushing, copy the changed files there too (or Sean runs `git pull` if his AddOns folder is a clone),
  then he types `/reload` in game (a new .lua file in the TOC needs a full game restart instead).
- Before changing anything, compare the installed copy with the repo. If the installed copy has edits the
  repo doesn't, bring them into the repo first and tell Sean.

## Before every push
- `pip install lupa` then `python tests/run.py` - must end with `0 failures`. It also runs
  `tests/quest_rules.py` (quest rules against a fake QuestieDB).
- Add a test for every bug fixed and every new rule, and check the test fails on the old code.
- Bump `## Version` in `WarriorPath/WarriorPath.toc` and `WP.version` in `WarriorPath/Core.lua` for a release.
  Releases (the tag + Publish on GitHub) are Sean's step; the installer only downloads published releases
  (latest `main` while none exist).
- The repo is PUBLIC (since 2026-12-02): nothing personal, no third-party data, no secrets in it. Install command:
  `irm https://raw.githubusercontent.com/seanpmccarthy10/WarriorPath/main/install.ps1 | iex` (no GitHub account).

## Never in this repo
- `FlightTimes.lua` / `WarriorPath_FlightTimes/` (Leatrix-derived flight table, personal use only;
  blocked by .gitignore). The installed WarriorPath folder still has an old `FlightTimes.lua` - leave it out.
- `Zones/Alliance/ElwynnForest_01_10.lua` and `Westfall_10_16.lua` - old files left in the installed folder,
  not in the TOC.

## Sean's rules for the addon
- No guessing: every number is real game data, published Forever data or measured from his own play.
  Anything that can't be measured is shown as unknown/unranked, never estimated. Fixed thresholds are stated.
- No effect on game performance (zero skips): heavy work runs as background jobs (`WP.StartJob`,
  `WP.MaybeYield`, 2 ms per frame, Core.lua). New loops in a rebuild get a `yld()` / `WP.MaybeYield()`.
  Never yield inside `pcall` or a `table.sort` comparator (Lua 5.1). Check with `/wpath perf`.
- Too high = 3+ levels above you (`QD.TOO_HIGH`), held until ready, not hidden.
- Panel clicks: plain click changes nothing (quest rows: opens Questie's Quest Details), Ctrl+click = the
  row's action, Alt+click = skip/keep.
