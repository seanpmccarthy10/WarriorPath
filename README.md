# WarriorPath

A free leveling guide addon for **WoW Forever**, in the style of RestedXP: an arrow that points to your next step, a step list telling you what to do, and automatic quest accept and turn-in.

- **Any class.** Class quests and trainer reminders follow your own class. Warriors get a few extras.
- **Zone pool.** Every Alliance zone for levels 1–30 plus the 50–60 zones (31–49 coming). Every zone whose level range fits yours is in play, and quests compete by XP against the real effort and travel from where you are. Nearby quests win, quests that lead to another zone are followed, and it goes by where you are, not your race. Lock a zone with the **Zone** button next to the panel tabs (or `/wpath zone Duskwood`).
- **Real data only, nothing guessed.** Quest locations and XP come from QuestieDB and the game itself. Travel times, kill times and flight times are learned from your own play. Anything that can't be measured is shown as unknown instead of estimated.
- **Plan tab:** a projected route to 60. Once your pace is learned, it also shows a time to 60.

## Requirements

- WoW Forever on Windows.
- The **QuestieDB** addon (the database Questie uses) for quest locations. Questie itself is optional; it adds map pins. Without QuestieDB, WarriorPath still runs from your quest log only.

## Install

No GitHub account needed. Close WoW, open **PowerShell** from the Start menu, and run:

```powershell
irm https://raw.githubusercontent.com/seanpmccarthy10/WarriorPath/main/install.ps1 | iex
```

It finds your `World of Warcraft\_forever_` folder and installs WarriorPath into `Interface\AddOns\WarriorPath` (the latest release, or the latest code if no release is published yet). Run the same command again later to update. Your settings and learned data are kept.

If your game is installed somewhere unusual, run this first and then the command above:

```powershell
$WarriorPathGame = "D:\Games\World of Warcraft"
```

If Windows says access is denied, open PowerShell with **Run as administrator** and try again.

> You can read [`install.ps1`](install.ps1) before running it. It only downloads this repo's release zip (or code) from GitHub and copies the `WarriorPath` folder into your AddOns folder.

### Manual

1. Download the latest `WarriorPath-vX.Y.Z.zip` from this repo's Releases page.
2. Unzip it into `World of Warcraft\_forever_\Interface\AddOns\`, so that you end up with `AddOns\WarriorPath\WarriorPath.toc`.
3. Restart the game.

## Use

Settings are in the **options window**: the gear button at the top right of the panel, `/wpath options`, or the game's Options → AddOns → WarriorPath. `/wpath help` lists the chat reports.

- **Plain click** on a quest step opens Questie's Quest Details for it; it changes nothing. Hover over a step for details.
- The **Zone** button next to the tabs picks a zone to stay in (Auto = the best zone for your level).
- **Party mode** is automatic in a group. If you both run WarriorPath, quests your partner has that you can pick up show as pickups ("party: Sean has it"), and missing prerequisites show as "unlocks …". **PARTY** rows at the top of the list show quests someone in the group doesn't have; Ctrl+click one to share it. `/wpath party` lists everything.
- **Ctrl+click** a step to lock the arrow on it.
- **Stats tab:** XP to 60, your XP per hour and the time to your next level and to 60. The rate comes from your play within 2 levels of you (newest first, up to 5 hours), and until there's 5 minutes of that, from the game's /played time at this level. Idle time stops the clock after 2 minutes.
- **Group (elite) quests** while you're solo are listed at the bottom tagged *(needs a group)* and never become the arrow's target; their pickup can still happen on the way. In a group, or once the quest is green or gray for you, they're ranked normally.
- **Alt+click** a step to skip it. A skipped PICK UP is saved on that character: if the quest data says you already meet its level (a quest the giver doesn't actually offer), it stays skipped until you restore it from the Skipped tab; otherwise it comes back at your next level. Other skips last until you log out or `/reload`.
- Hold **Shift** while talking to an NPC to pause auto accept and turn-in.

If Questie's or Leatrix Plus's own auto-accept is also turned on, turn one of them off to avoid doubled actions.

## Adding a zone section

Each zone is one file in `WarriorPath/Zones/<Faction>/`. See `WarriorPath/Zones/Zones.lua` for the fields, and add the new file to `WarriorPath.toc`. A section only holds zone-level facts: the area ID, the level range from the game's Looking For Group tool, and the flight-master hub. Which quests to do there is worked out live.

Class extras go in `WarriorPath/Classes/` (see `Warrior.lua`).

## Tests

```
pip install lupa
python tests/run.py
```

These are offline checks against a mock WoW API. They run on every push.

## Releasing (maintainer)

1. Bump `## Version` in `WarriorPath/WarriorPath.toc` and `WP.version` in `WarriorPath/Core.lua`, then push.
2. On GitHub: **Releases → Draft a new release**, create the tag (e.g. `v2.2.0`) and click **Publish**.

GitHub Actions runs the tests and attaches `WarriorPath-<tag>.zip` to the release. The installer downloads that zip.

## License

GPL-3.0 (see [LICENSE](LICENSE)). The zone map table and quest data come from QuestieDB, which is also GPL-3.0.
