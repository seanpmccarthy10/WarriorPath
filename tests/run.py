# Offline checks for WarriorPath: a mock WoW API + Lua 5.1 (pip install lupa). Run: python tests/run.py
import sys, os
from lupa import lua51
ADDON = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'WarriorPath')
files = [l.strip().replace('\\','/') for l in open(os.path.join(ADDON,'WarriorPath.toc')) if l.strip() and not l.startswith('#')]
L = lua51.LuaRuntime(unpack_returned_tuples=True)
fails = []
def check(name, cond):
    print(('PASS ' if cond else 'FAIL ') + name)
    if not cond: fails.append(name)

# 1) every file compiles
for f in files:
    src = open(os.path.join(ADDON, f), encoding='utf-8').read()
    ok = L.eval('function(s, n) local f, e = loadstring(s, n) return f ~= nil, e end')(src, f)
    check('compiles: ' + f, ok[0])
    if not ok[0]: print('   ', ok[1])

# 2) load everything in TOC order with a mock WoW API
HERE = os.path.dirname(os.path.abspath(__file__))
L.execute(open(os.path.join(HERE, 'mock.lua')).read())
for f in files:
    src = open(os.path.join(ADDON, f), encoding='utf-8').read()
    r = L.eval('function(s, n) local f, e = loadstring(s, n) if not f then return false, e end local ok, err = pcall(f, "WarriorPath", WP) return ok, err end')(src, f)
    check('loads: ' + f, r[0])
    if not r[0]: print('   ', r[1])

L.execute(open(os.path.join(HERE, 'cases.lua')).read())
for row in L.eval('RESULTS').values():
    name, ok, info = row[1], row[2], row[3]
    check(name, ok)
    if not ok and info: print('   ', info)
# 3) quest rules against a fake QuestieDB (too high, not offered, open in Questie)
import subprocess
r = subprocess.run([sys.executable, os.path.join(HERE, 'quest_rules.py')], capture_output=True, text=True)
for line in r.stdout.splitlines():
    if line.startswith('PASS ') or line.startswith('FAIL ') or line.startswith('    '):
        print(line)
        if line.startswith('FAIL '): fails.append(line[5:])
if r.returncode != 0 and not any(l.startswith('FAIL ') for l in r.stdout.splitlines()):
    print(r.stdout[-2000:], r.stderr[-2000:]); fails.append('quest_rules.py crashed')
print('\n%d failures' % len(fails))
sys.exit(1 if fails else 0)
