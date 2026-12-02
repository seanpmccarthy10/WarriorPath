# Offline checks for QuestData's quest rules against a fake QuestieDB (shapes copied from QuestieDB_Forever):
#  * too high: hold anything 3+ levels above you (hostile monster levels for kill/loot, quest level otherwise)
#  * not offered: quests a giver doesn't actually offer you are hidden until you level / finish a prerequisite
#  * open in Questie: plain click opens Questie's Quest Details window
# Run: python tests/quest_rules.py   (also run by tests/run.py)
import os, sys
from lupa import lua51
ADDON = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'WarriorPath')
L = lua51.LuaRuntime(unpack_returned_tuples=True)
fails = []
def check(name, cond, info=None):
    print(('PASS ' if cond else 'FAIL ') + name)
    if not cond:
        fails.append(name)
        if info is not None: print('   ', info)

L.execute(r'''
handlers = {}
printed = {}
WP = { On = function(e, f) handlers[e] = handlers[e] or {}; table.insert(handlers[e], f) end,
  Print = function(fmt, ...) table.insert(printed, string.format(fmt, ...)) end, Debug = function() end,
  Usable = function(v) return v ~= nil end, RequestRefresh = function() end, Opt = function() return true end,
  sessionSkip = {}, DungeonForArea = function() return nil end, ZoneOf = function(m) return m end,
  PlayerPos = function() end, MaybeYield = function() end,
  StartJob = function(_, fn, onDone) fn(); if onDone then onDone() end end }
WarriorPathCharDB = { history = {}, learned = {} }; WarriorPathDB = {}
time = os.time
C_Timer = { After = function(_, f) f() end, NewTicker = function() return { Cancel = function() end } end }
function GetTime() return 0 end
function wipe(t) for k in pairs(t) do t[k] = nil end return t end
function strsplit(sep, s) local t = {} for p in (s .. sep):gmatch("(.-)%" .. sep) do t[#t + 1] = p end return unpack(t) end
level = 50
function UnitLevel() return level end
function UnitRace() return "Human", "Human", 1 end
function UnitClass() return "Warrior", "WARRIOR", 1 end
function UnitQuestTrivialLevelRange() return 8 end
function UnitGUID() return "Creature-0-1-2-3-10840-0000" end
function UnitName() return "Argent Officer Pureheart" end
function GetQuestsCompleted() return {} end
C_QuestLog = { GetNumQuestLogEntries = function() return 0 end }
-- quests (fields as in QuestieDB_Forever)
Q = {
  [5097] = { name = "All Along the Watchtowers", requiredLevel = 50, questLevel = 56, startedBy = { { 10838 } },
             objectives = { { { 10902, nil, 1 }, { 10903, nil, 1 } } } },          -- tower "credit" NPCs
  [900] = { name = "Zombie Cull", questLevel = 52, startedBy = { { 10838 } }, objectives = { { { 4475, nil, 10 } } } },
  [901] = { name = "Ghost Hunt", questLevel = 55, startedBy = { { 10838 } }, objectives = { { { 4472, nil, 10 } } } },
  [902] = { name = "A Letter", questLevel = 58, startedBy = { { 10838 } } },      -- delivery: no objectives
  [903] = { name = "Zombie Bits", questLevel = 52, startedBy = { { 10838 } }, objectives = { nil, nil, { { 777, nil, 5 } } } },
  [92842] = { name = "A Cousin Abroad", questLevel = 55, startedBy = { { 10840 } } },  -- no requiredLevel in the data
  [500] = { name = "Argent Dawn Commission", requiredLevel = 48, questLevel = 52, startedBy = { { 10840 } } },
}
N = {
  [10902] = { name = "Andorhal Tower One", minLevel = 1, friendlyToFaction = "AH" },
  [10903] = { name = "Andorhal Tower Two", minLevel = 1, friendlyToFaction = "AH" },
  [4475] = { name = "Blighted Zombie", minLevel = 52 }, [4472] = { name = "Haunting Vision", minLevel = 57 },
  [10838] = { name = "Commander Ashlam Valorfist", minLevel = 61, friendlyToFaction = "A" },
  [10840] = { name = "Argent Officer Pureheart", minLevel = 60, friendlyToFaction = "AH" },
}
local function getter(t, f) return function(id) return t[id] and t[id][f] end end
QuestDB = { GetAllIds = function() local ids = {} for id in pairs(Q) do ids[#ids + 1] = id end table.sort(ids) return ids end }
for _, f in ipairs { "name", "requiredLevel", "questLevel", "requiredRaces", "requiredClasses", "requiredSkill", "requiredMinRep",
  "requiredMaxRep", "requiredSpell", "requiredSourceItems", "specialFlags", "startedBy", "zoneOrSort", "preQuestGroup",
  "preQuestSingle", "exclusiveTo", "breadcrumbForQuestId", "requiredMaxLevel", "availableUntilCompleted", "objectives",
  "triggerEnd", "finishedBy" } do QuestDB[f] = getter(Q, f) end
NpcDB = {}
for _, f in ipairs { "name", "minLevel", "friendlyToFaction", "spawns", "subName" } do NpcDB[f] = getter(N, f) end
ItemDB = { name = function() return "Zombie Bit" end, npcDrops = function(i) if i == 777 then return { 4475 } end end,
  objectDrops = function() return {} end }
ObjectDB = {}
LibQuestieDB = { RequireContract = function() return true end, Quest = QuestDB, Npc = NpcDB, Item = ItemDB, Object = ObjectDB }
''')
src = open(os.path.join(ADDON, 'QuestData.lua'), encoding='utf-8').read()
L.execute(src.replace('local _, WP = ...', 'local WP = WP'))
L.execute('QD = WP.QuestData; local ok, e = pcall(QD.Init); INIT_ERR = (not ok) and tostring(e) or nil; QD.IsDone = function() return false end')
check('QuestData initialises with the fake QuestieDB', L.eval('INIT_ERR') is None, L.eval('INIT_ERR'))

def ready(qid):
    r = L.eval('function(id) return QD.ReadyLevel(id) end')(qid)
    return r[0] if isinstance(r, tuple) else r
def high(qid, lvl=50):
    r = L.eval('function(id, l) return QD.TooHigh(id, nil, l) end')(qid, lvl)
    return r if isinstance(r, tuple) else (r,)

# too high
check('towers quest (level 56, friendly credit NPCs) held until 54', ready(5097) == 54, ready(5097))
check('towers quest held at 50', high(5097)[0] is True and 'ready at level 54' in (high(5097)[1] or ''), high(5097))
check('towers quest fine at 54', high(5097, 54)[0] is False)
check('level 52 zombies: fine at 50', high(900)[0] is False, ready(900))
check('level 57 ghosts: held at 50, ready at 55', high(901)[0] is True and ready(901) == 55, ready(901))
check('delivery quest (no objectives): never held', ready(902) is None and high(902)[0] is False)
check('item dropped by level 52 zombies: fine at 50', high(903)[0] is False, ready(903))
done_entry = L.eval('{ id = 5097, level = 56, objectives = { { text = "Andorhal Tower One marked: 1/1", finished = true }, '
                    '{ text = "Andorhal Tower Two marked: 1/1", finished = true } } }')
r = L.eval('function(e) return QD.ReadyLevel(5097, e) end')(done_entry)
check('finished objectives no longer hold a quest', (r[0] if isinstance(r, tuple) else r) is None, r)

# not offered
L.execute('''
QD.Rescan()
function AVAIL() local t = {} for _, r in ipairs(QD.Available()) do t[#t + 1] = r.id end table.sort(t) return table.concat(t, ",") end
function GOSSIP(list) C_GossipInfo = { GetAvailableQuests = function() local o = {} for _, id in ipairs(list) do o[#o + 1] = { questID = id } end return o end }
  for _, f in ipairs(handlers.GOSSIP_SHOW) do f() end end
''')
before = L.eval('AVAIL()')
check('Cousin Abroad (no required level in the data) is listed before talking to the giver', '92842' in before.split(','), before)
L.execute('GOSSIP({ 500 })')
after = L.eval('AVAIL()')
check('giver doesn\'t offer it -> hidden', '92842' not in after.split(',') and '500' in after.split(','), after)
check('a chat line says so', any('A Cousin Abroad' in s for s in L.eval('printed').values()))
L.execute('GOSSIP({ 500 })')
check('talking again doesn\'t repeat the chat line', len(list(L.eval('printed').values())) == 1)
L.execute('GOSSIP({ 500, 92842 })')
check('seen offered later -> back', '92842' in L.eval('AVAIL()').split(','))
L.execute('GOSSIP({ 500 }); level = 51; for _, f in ipairs(handlers.PLAYER_LEVEL_UP) do f(nil, 51) end; QD.Rescan()')
check('level up -> back', '92842' in L.eval('AVAIL()').split(','), L.eval('AVAIL()'))

# open in Questie
L.execute('''
opened = nil
Questie = { started = true }
QuestieLoader = { ImportModule = function(_, n) if n == "QuestieSearchResults" then
  return { GetDetailFrame = function(_, kind, id) opened = kind .. ":" .. id end } end end }
''')
r = L.eval('function() return QD.OpenInQuestie(5097) end')()
check('open in Questie: opens the quest details window', L.eval('opened') == 'quest:5097', r)
L.execute('Questie.started = false')
r = L.eval('function() return QD.OpenInQuestie(5097) end')()
check('open in Questie: says why while Questie is still loading', r[0] is False and 'loading' in r[1], r)

# /wpath why: counts per first reason
L.execute('level = 50; QD.Rescan()')
order = L.eval('function() local o, total, st = QD.WhyNot(); local t = {} for _, r in ipairs(o) do t[r.reason] = r.count end return t, total, st end')()
counts, total, st = order[0], order[1], order[2]
c = dict(counts.items())
check('why: every scanned quest is counted once', sum(c.values()) == total, (c, total))
check('why: scan state reported', st == 'done', st)
check('why: available quests are counted as AVAILABLE', c.get('AVAILABLE', 0) >= 1, c)
L.execute('WP.sessionSkip = { q500 = true }')
c2 = dict(L.eval('function() local o = QD.WhyNot(); local t = {} for _, r in ipairs(o) do t[r.reason] = r.count end return t end')().items())
check('why: a quest skipped this session is counted as skipped', c2.get('skipped this session', 0) == 1, c2)
L.execute('WP.sessionSkip = {}')

# Offered by the giver beats the race data and Questie's verdict
L.execute(r'''
level = 50
Q[600] = { name = "Orc-only by the data", requiredLevel = 48, questLevel = 52, requiredRaces = 2, startedBy = { { 10838 } } }
Q[601] = { name = "Questie says no", requiredLevel = 48, questLevel = 52, startedBy = { { 10838 } } }
Questie = { started = true, db = {} }
qdbmod = { IsDoable = function(id) return id ~= 601 end }
local searchmod = { GetDetailFrame = function(_, kind, id) opened = kind .. ":" .. id end }
QuestieLoader = { ImportModule = function(_, n)
  if n == "QuestieDB" then return qdbmod end
  if n == "QuestieSearchResults" then return searchmod end
end }
WarriorPathCharDB.notOffered = {}
QD.Rescan()
''')
def avail(): return set(L.eval('AVAIL()').split(','))
def explain(i):
    r = L.eval('function(id) return QD.Explain(id) end')(i)
    return r[0] if isinstance(r, tuple) else r
check('race data excludes you: not available', '600' not in avail() and explain(600) == 'race', explain(600))
check('Questie says no: not available', '601' not in avail() and explain(601) == 'questie', explain(601))
L.execute('GetQuestID = function() return 600 end; for _, f in ipairs(handlers.QUEST_DETAIL) do f() end')
L.execute('GetQuestID = function() return 601 end; for _, f in ipairs(handlers.QUEST_DETAIL) do f() end')
check('offered in the quest window -> available despite the race data', '600' in avail() and explain(600) == 'ok', explain(600))
check('offered -> available despite Questie', '601' in avail() and explain(601) == 'ok', explain(601))
check('remembered for this character', L.eval('WarriorPathCharDB.offered[600] == true and WarriorPathCharDB.offered[601] == true'))
L.execute('C_GossipInfo = nil')

# /wpath check: runs without errors, by ID and by name
L.execute('printed = {}')
r = L.eval('function() return pcall(QD.Check, "600") end')()
out = list(L.eval('printed').values())
check('check by ID runs', (r[0] if isinstance(r, tuple) else r) is True, r)
check('check shows the race check and quest', any('race check' in x for x in out) and any('Orc-only by the data' in x for x in out), out[:4])
L.execute('printed = {}')
r = L.eval('function() return pcall(QD.Check, "zombie cull") end')()
out = list(L.eval('printed').values())
check('check by part of the name finds it', any('Zombie Cull' in x for x in out), out[:3])

# Questie's wrong race verdict: ignored only when its reason is race/faction and the quest's own race data includes you
L.execute(r'''
Q[602] = { name = "Alliance-wide, Questie says faction", requiredLevel = 48, questLevel = 52, requiredRaces = 4294967373, startedBy = { { 10838 } } }
Q[603] = { name = "Alliance-wide, Questie says prerequisite", requiredLevel = 48, questLevel = 52, requiredRaces = 4294967373, startedBy = { { 10838 } } }
Q[604] = { name = "Orc-only, Questie says race", requiredLevel = 48, questLevel = 52, requiredRaces = 2, startedBy = { { 10838 } } }
qdbmod.IsDoable = function(id) if id == 602 or id == 603 or id == 604 or id == 601 then return false end return true end
qdbmod.IsDoableVerbose = function(id)
  if id == 602 then return "Unavailable: Faction requirement", true end
  if id == 604 then return "Unavailable: Race requirement", true end
  return "Unavailable: Prerequisite", true
end
WarriorPathCharDB.offered = {}
QD.Rescan()
''')
check('Questie says faction for an Alliance-wide quest a Human qualifies for -> kept', '602' in avail() and explain(602) == 'ok', explain(602))
check('Questie says something else -> still respected', '603' not in avail() and explain(603) == 'questie', explain(603))
check('Questie says race and the data agrees -> still left out', '604' not in avail(), explain(604))
check('counted for /wpath status', L.eval('QD.raceOverrides') >= 1)

# Not offered + you already met its level: stays hidden after a level-up (seen: An Apple Treat, level 7 quest at 11)
L.execute(r'''
level = 50
Q[605] = { name = "Never offered", requiredLevel = 40, questLevel = 50, startedBy = { { 10840 } } }
WarriorPathCharDB.notOffered = {}
WarriorPathCharDB.offered = {}
QD.Rescan()
GOSSIP({ 500 })
level = 51; for _, f in ipairs(handlers.PLAYER_LEVEL_UP) do f(nil, 51) end; QD.Rescan()
''')
a = avail()
check('not offered at 50 while meeting its level 40: still hidden at 51', '605' not in a, sorted(a))
check('...while one with no level in the data comes back', '92842' in a, sorted(a))
L.execute('GOSSIP({ 500, 605 })')
check('...and it comes back once the giver offers it', '605' in avail())

print('\n%d failures' % len(fails))
sys.exit(1 if fails else 0)
