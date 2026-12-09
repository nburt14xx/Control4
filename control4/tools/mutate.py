"""Mutation check for the Shield Bridge tests.

Each mutant breaks one behaviour in control4/shield_bridge/driver.lua; the test
suites must notice (fail). A mutant that survives means a behaviour the tests
do not pin down. The mutants match driver.lua 0.8.3 text exactly, so after a
rewrite expect "SETUP ERROR" lines: update or replace those mutants.

Usage:  python3 control4/tools/mutate.py      (needs lua5.1 on PATH)
"""
import os, shutil, subprocess, sys, tempfile
REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
WORK = os.path.join(tempfile.mkdtemp(prefix='shield-mutants-'), 'work')
SRC = open(os.path.join(REPO, 'control4/shield_bridge/driver.lua')).read()

MUTANTS = [
 ('always select, even when the room is already on the D-pad device',
  "	if (current == remoteId or (current ~= nil and current == tonumber(C4:GetDeviceID()))) then",
  "	if (false) then"),
 ('no hold time between selects',
  "	if (last and (os.time() - last) < SELECT_HOLD_SECS) then",
  "	if (false) then"),
 ('programmed launches select in every mode',
  "	if (RoomSelectMode() == 'all') then PutRoomOnRemote(roomId) end\nend",
  "	PutRoomOnRemote(roomId)\nend"),
 ('touch-screen launches never select',
  "	if (RoomSelectMode() ~= 'never') then PutRoomOnRemote(roomId) end\n	if ((Properties['After Launch']",
  "	if ((Properties['After Launch']"),
 ('touch-screen launches select even on Never',
  "	if (RoomSelectMode() ~= 'never') then PutRoomOnRemote(roomId) end\n	if ((Properties['After Launch']",
  "	PutRoomOnRemote(roomId)\n	if ((Properties['After Launch']"),
 ('unknown setting value treated as touch screens',
  "	if (v == ROOM_SELECT_ALL or v == 'Select Shield Bridge') then return 'all' end\n	return 'never'",
  "	if (v == ROOM_SELECT_ALL or v == 'Select Shield Bridge') then return 'all' end\n	return 'nav'"),
 ('select goes to the browse device',
  "	C4:SendToDevice(roomId, 'SELECT_VIDEO_DEVICE', { deviceid = remoteId })",
  "	C4:SendToDevice(roomId, 'SELECT_VIDEO_DEVICE', { deviceid = ProxyIdFor(MSP_PROXY) })"),
 ('room reporting the driver itself is selected again',
  "(current ~= nil and current == tonumber(C4:GetDeviceID()))",
  "false"),
 ('unknown D-pad device id falls back to the browse device',
  "	local remoteId = ProxyIdFor(REMOTE_PROXY)\n	if (not remoteId) then",
  "	local remoteId = ProxyIdFor(REMOTE_PROXY) or ProxyIdFor(MSP_PROXY)\n	if (not remoteId) then"),
 ('unreadable room source selects anyway',
  "	if (current == nil) then\n		-- Not knowing is not a reason to select",
  "	if (false) then\n		-- Not knowing is not a reason to select"),
 ('wake is a POST with a body again',
  "	BridgeRequest('GET', '/api/wake', nil, nil)",
  "	BridgeRequest('POST', '/api/wake', {}, nil)"),
 ('a retry announces, wakes and selects again',
  "function RelaunchOnShield(target, display, onResult)\n	SendLaunch(target, onResult, display or Bridge.lastLaunched)\n	if (display) then SetLaunched(display, false) end\nend",
  "function RelaunchOnShield(target, display, onResult)\n	LaunchOnShield(target, display or Bridge.lastLaunched, nil, onResult)\nend"),
 ('favorite does not answer the Navigator',
  "	if (answer) then DataReceived(idBinding, tParams.NAVID, tParams.SEQ, '') end\nend",
  "end"),
 ('deleted favorite does not answer',
  "		if (answer) then DataReceivedError(idBinding, tParams.NAVID, tParams.SEQ, 'That favorite is no longer available') end",
  ""),
 ('favorite tapped in a room does not move the room',
  "	-- a favorite tapped in a room is a launch from that room's Navigator\n	if (RoomSelectMode() ~= 'never') then PutRoomOnRemote(tParams.ROOMID) end",
  ""),
 ('row shows state for a show that is not the live one',
  "	if (np and d.live) then\n		-- state and position belong",
  "	if (np) then\n		-- state and position belong"),
 ('no Last started fallback',
  "	local d = CurrentDisplay()\n	if (not d or trim(d.title) == '') then return nil end\n	-- \"Last started\" is for shows",
  "	local d = np and CurrentDisplay() or nil\n	if (not d or trim(d.title) == '') then return nil end\n	-- \"Last started\" is for shows"),
 ('episode cache ignores the country',
  "	local cacheKey = SearchCountry() .. '|' .. showId",
  "	local cacheKey = showId"),
 ('country change keeps the episode cache',
  "	Finder.episodeCache, Finder.episodeLists = {}, {}\nend",
  "end"),
 ('seasons grouped by parsed number',
  "			if (ep.seasonIndex ~= season) then\n				season = ep.seasonIndex",
  "			if (ep.season ~= season) then\n				season = ep.season"),
 ('unknown remote-screen commands are relayed',
  "	dbg('remote screen: unhandled ' .. strCommand)",
  "	ForwardToShield(strCommand, tParams)"),
 ('old Never is not moved to From touch screens',
  "			C4:UpdateProperty('Select Room Source', ROOM_SELECT_NAV)\n",
  ""),
 ('a Never chosen in 0.8.2 is turned back into From touch screens',
  "			C4:UpdateProperty('Select Room Source', ROOM_SELECT_NEVER)",
  "			C4:UpdateProperty('Select Room Source', ROOM_SELECT_NAV)"),
 ('the settings move is not recorded',
  "	PersistData.roomSelectMoved = true\nend",
  "end"),
 ('older Select Shield Bridge is not renamed',
  "		C4:UpdateProperty('Select Room Source', ROOM_SELECT_ALL)",
  ""),
 ('the new Never spelling is not recognised as a known value',
  "	elseif (v ~= ROOM_SELECT_NAV and v ~= ROOM_SELECT_ALL and v ~= ROOM_SELECT_NEVER) then",
  "	elseif (v ~= ROOM_SELECT_NAV and v ~= ROOM_SELECT_ALL) then\n		C4:UpdateProperty('Select Room Source', ROOM_SELECT_NAV)"),
 ('wake on select ignores a launch a moment ago',
  "	if (Bridge.lastLaunchAt and (os.time() - Bridge.lastLaunchAt) < WAKE_HOLD_SECS) then",
  "	if (false) then"),
 ('launches are not remembered for the wake rule',
  "	Bridge.lastLaunchAt = os.time()\n",
  ""),
 ('every select event wakes (no hold time)',
  "	if (not force and Bridge.lastWakeAt and (os.time() - Bridge.lastWakeAt) < WAKE_HOLD_SECS) then",
  "	if (false) then"),
 ('the Wake Shield command can be dropped by the hold time',
  "	WakeShield(true)",
  "	WakeShield()"),
 ('any failed launch is retried with another target',
  "	return (not ok) and tonumber(code) == 400",
  "	return (not ok)"),
 ('a refused launch is not retried',
  "	return (not ok) and tonumber(code) == 400",
  "	return false"),
 ('searches and raw links are listed as Last started',
  "	if (not np and (d.transient or d.failed)) then return nil end",
  "	if (not np and d.failed) then return nil end"),
 ('failed launches are listed as Last started',
  "	if (not np and (d.transient or d.failed)) then return nil end",
  "	if (not np and d.transient) then return nil end"),
 ('a retried title launch goes through the full launch again',
  "		RelaunchOnShield(target, display, refused)\n	else",
  "		LaunchOnShield(target, display, roomId, refused)\n	else"),
 ('an episode fallback is a new launch',
  "		LaunchShowOption(show, e, roomId, true)",
  "		LaunchShowOption(show, e, roomId)"),
 ('every title launch takes the retry path',
  "	if (isRetry) then\n		RelaunchOnShield(target, display, refused)",
  "	if (true) then\n		RelaunchOnShield(target, display, refused)"),
 ('country change keeps open episode lists',
  "	Finder.episodeCache, Finder.episodeLists = {}, {}\nend",
  "	Finder.episodeCache = {}\nend"),
 ('Home moves the room',
  "function RFP.HOME(tParams, args, idBinding)\n",
  "function RFP.HOME(tParams, args, idBinding)\n	PutRoomOnRemote(tParams.ROOMID)\n"),
 ('TV search moves the room',
  "	LaunchOnShield(t, { title = 'Search: ' .. query, app = 'Search', transient = true }, nil)",
  "	LaunchOnShield(t, { title = 'Search: ' .. query, app = 'Search', transient = true }, roomId)\n	PutRoomOnRemote(roomId)"),
 ('Launch Item from a touch screen skips the room rule',
  "	LaunchItemById(id, tParams.ROOMID)\n	DataReceived(idBinding, tParams.NAVID, tParams.SEQ, AfterLaunchScreen(tParams.ROOMID))",
  "	LaunchItemById(id, tParams.ROOMID)\n	DataReceived(idBinding, tParams.NAVID, tParams.SEQ, '<NextScreen>#nowplaying</NextScreen>')"),
 ('After Launch Stay on list still jumps',
  "	return ''   -- 'Stay on list'",
  "	return '<NextScreen>#nowplaying</NextScreen>'   -- 'Stay on list'"),
 ('cover art not re-sent on selection',
  "		-- a screen that has just opened has not seen the current picture\n		SendRemoteNowPlaying(CurrentDisplay(), true)",
  ""),
 ('BACK not relayed',
  "'ENTER', 'CANCEL', 'BACK', 'MENU'",
  "'ENTER', 'CANCEL', 'MENU'"),
 ('list does not wait for the now-playing answer',
  "	local waiting, listErr, listItems = 2, nil, nil",
  "	local waiting, listErr, listItems = 1, nil, nil"),
]

def run(mutated_src):
    if os.path.exists(WORK): shutil.rmtree(WORK)
    shutil.copytree(os.path.join(REPO, 'control4'), os.path.join(WORK, 'control4'), ignore=shutil.ignore_patterns('icons'))
    for drv in ('shield_bridge', 'roku_bridge'):
        os.symlink(os.path.join(REPO, 'control4', drv, 'icons'), os.path.join(WORK, 'control4', drv, 'icons'))
    open(os.path.join(WORK, 'control4/shield_bridge/driver.lua'), 'w').write(mutated_src)
    fails = 0
    for t in ('test_driver', 'test_search'):
        r = subprocess.run(['lua5.1', 'control4/test/%s.lua' % t], cwd=WORK, capture_output=True, text=True, timeout=120)
        out = r.stdout + r.stderr
        if r.returncode != 0 or 'FAIL' in out or ' 0 failed' not in out:
            fails += 1
    return fails

base = run(SRC)
print('control (unmutated): %s' % ('passes' if base == 0 else 'FAILS'))
survived = 0
for name, old, new in MUTANTS:
    n = SRC.count(old)
    if n != 1:
        print('SETUP ERROR (%d matches): %s' % (n, name)); survived += 1; continue
    killed = run(SRC.replace(old, new)) > 0
    print('%-8s %s' % ('killed' if killed else 'SURVIVED', name))
    if not killed: survived += 1
print('%d mutants, %d survived' % (len(MUTANTS), survived))
sys.exit(1 if (survived or base) else 0)
