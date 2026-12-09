-- Run from the repository root:  lua5.1 control4/test/test_driver.lua
-- Loads driver.lua under a fake C4 runtime and walks through the main flows.

package.path = 'control4/test/?.lua;' .. package.path
local stub = require('c4stub')

Properties = {
	['Bridge Address'] = '192.168.1.50',
	['API Key'] = 'ABC123',
	['Shield MAC Address'] = '00:04:4b:aa:bb:cc',
	['Wake on Select'] = 'On',
	['Launch Delay (ms)'] = '0',
	['Select Room Source'] = 'Select Shield Bridge',
	['Rows'] = 'Continue + Up Next + New',
	['Max Items'] = '40',
	['Forward Remote Commands'] = 'To device on Video In',
	['After Launch'] = 'Go to Now Playing',
	['Refresh Interval (s)'] = '60',
	['Debug Mode'] = 'Off',
	['Bridge Status'] = '',
	['Driver Version'] = '',
}
stub.properties = Properties

dofile('control4/shield_bridge/driver.lua')
PersistData.powerSafeApplied = true

local passed, failed = 0, 0
local function check(cond, msg)
	if (cond) then passed = passed + 1 else failed = failed + 1 print('FAIL: ' .. msg) end
end
local function eq(a, b, msg)
	check(a == b, msg .. ' (got ' .. tostring(a) .. ', want ' .. tostring(b) .. ')')
end
local function find(s, pat, msg)
	check(type(s) == 'string' and s:find(pat, 1, true) ~= nil, msg .. ' (missing "' .. pat .. '" in ' .. tostring(s):sub(1, 200) .. ')')
end

------------------------------------------------------------------ JSON
do
	local v = JSON.decode('{"a":1,"b":[1,2,{"c":"x\\"y\\u00e9\\ud83d\\ude00"}],"d":true,"e":null,"f":-1.5e2,"g":""}')
	eq(v.a, 1, 'json number')
	eq(#v.b, 3, 'json array len')
	eq(v.b[3].c, 'x"y\195\169\240\159\152\128', 'json string escapes + utf8')
	eq(v.d, true, 'json true')
	eq(v.e, nil, 'json null dropped')
	eq(v.f, -150, 'json exp number')
	eq(v.g, '', 'json empty string')
	local bad, err = JSON.decode('{"a":')
	check(bad == nil and err ~= nil, 'json error reported')
	eq(JSON.encode({ id = 5, url = 'a"b', ok = true }), '{"id":5,"ok":true,"url":"a\\"b"}', 'json encode object sorted keys')
	eq(JSON.encode({ 1, 'two', false }), '[1,"two",false]', 'json encode array')
	eq(JSON.encode({}), '{}', 'json encode empty')
	local ws = JSON.decode('  \n{ "k" : [ ] , "m" : { } }  ')
	check(type(ws.k) == 'table' and #ws.k == 0 and type(ws.m) == 'table', 'json whitespace tolerant')
end

------------------------------------------------------------------ helpers
eq(BridgeBaseUrl(), 'http://192.168.1.50:8765', 'base url adds default port')
Properties['Bridge Address'] = 'http://shield.local:9000/'
eq(BridgeBaseUrl(), 'http://shield.local:9000', 'base url strips scheme and slash')
Properties['Bridge Address'] = '192.168.1.50'
eq(ShieldMac(), '00044baabbcc', 'mac normalised')
eq(FormatSeconds(3725), '1h 02m', 'format hours')
eq(FormatSeconds(300), '5m', 'format minutes')
eq(XMLEncode('a<b&"c"'), 'a&lt;b&amp;&quot;c&quot;', 'xml encode')
eq(BridgeHeaders()['X-Api-Key'], 'ABC123', 'api key header')

------------------------------------------------------------------ init
OnDriverLateInit()
check(stub.variables['BRIDGE_ONLINE'] == 'false', 'variables added')
eq(Properties['Driver Version'], DRIVER_VERSION, 'version property written')
check(#stub.urlRequests >= 1, 'status probe sent on init')
-- answer the status probe and the property-triggered fetches
while (#stub.urlRequests > 0) do
	stub.respond(200, '{"ok":true,"items":[],"apps":[]}')
end
eq(Bridge.online, true, 'bridge online after status')
check(stub.events[#stub.events] == 'Bridge Online', 'Bridge Online event fired')

------------------------------------------------------------------ continue list
local sampleContinue = [[
{"ok":true,"generatedAt":1,"total":3,"items":[
 {"id":101,"package":"com.netflix.ninja","app":"Netflix","title":"Severance","episodeTitle":"Hide and Seek","season":"2","episode":"4",
  "type":"TV_EPISODE","watchNextType":"CONTINUE","positionMs":1200000,"durationMs":3300000,"progress":36,"lastEngagementMs":5,
  "art":"http://192.168.1.50:8765/api/art/101","artWidth":200,"artHeight":300,"intentUri":"intent://www.netflix.com/title/81233755#Intent;scheme=https;end","browsable":true},
 {"id":102,"package":"com.disney.disneyplus","app":"Disney+","title":"Andor","season":"1","episode":"7",
  "type":"TV_EPISODE","watchNextType":"NEXT","positionMs":0,"durationMs":2400000,"progress":0,"lastEngagementMs":4,
  "art":"http://192.168.1.50:8765/api/art/102","artWidth":300,"artHeight":169,"intentUri":"https://www.disneyplus.com/video/abc","browsable":true},
 {"id":103,"package":"com.amazon.amazonvideo.livingroom","app":"Prime Video","title":"Reacher & Friends <S3>",
  "type":"TV_SERIES","watchNextType":"CONTINUE","positionMs":600000,"durationMs":3000000,"progress":20,"lastEngagementMs":3,
  "art":"","intentUri":"","browsable":true}
]}]]

local sampleApps = '{"ok":true,"apps":[{"package":"com.netflix.ninja","label":"Netflix","icon":"http://192.168.1.50:8765/api/icon/com.netflix.ninja"}]}'
-- Answer every outstanding request the way the real bridge would.
local function drain()
	while (#stub.urlRequests > 0) do
		local r = stub.urlRequests[1]
		if (r.url:find('/api/continue', 1, true)) then stub.respond(200, sampleContinue)
		elseif (r.url:find('/api/apps', 1, true)) then stub.respond(200, sampleApps)
		else stub.respond(200, '{"ok":true,"message":"launched"}') end
	end
end

-- Answer the oldest outstanding request whose URL contains pat.
local function respondTo(pat, code, body, err)
	for i, r in ipairs(stub.urlRequests) do
		if (r.url:find(pat, 1, true)) then
			table.remove(stub.urlRequests, i)
			r.callback(1, body, code, {}, err)
			return r
		end
	end
	return nil
end
local IDLE = '{"ok":true,"active":false}'   -- /api/nowplaying with nothing playing

ReceivedFromProxy(5001, 'GetContinue', { NAVID = 'nav1', SEQ = '7', ROOMID = '12',
	ARGS = '<params><param name="screenId">ContinueScreen</param><param name="tabId">Continue</param></params>' })
local req = stub.urlRequests[#stub.urlRequests]
find(req.url, '/api/continue?limit=40&types=CONTINUE,NEXT,NEW', 'continue request url')
eq(req.headers['X-Api-Key'], 'ABC123', 'continue request carries api key')
check(respondTo('/api/nowplaying', 200, IDLE) ~= nil, 'the list also asks what is playing')
respondTo('/api/continue', 200, sampleContinue)
local msg = stub.proxyMessages[#stub.proxyMessages]
eq(msg.command, 'DATA_RECEIVED', 'list returned via DATA_RECEIVED')
eq(msg.params.NAVID, 'nav1', 'navid echoed')
eq(msg.params.SEQ, '7', 'seq echoed')
local xml = msg.params.DATA
find(xml, '<List>', 'list xml root')
find(xml, '<title>Continue Watching</title><isHeader>true</isHeader>', 'continue header')
find(xml, '<title>Up Next</title><isHeader>true</isHeader>', 'next header')
find(xml, '<id>101</id>', 'item id')
find(xml, '<title>Severance</title>', 'item title')
find(xml, 'Netflix \194\183 S2 E4 \194\183 Hide and Seek \194\183 36% watched', 'item subtitle')
find(xml, '<duration>35m left</duration>', 'remaining time')
find(xml, '<image_list width="200" height="300">http://192.168.1.50:8765/api/art/101</image_list>', 'poster image')
find(xml, '<default_action>LaunchItem</default_action>', 'default action')
find(xml, '<title>Reacher &amp; Friends &lt;S3&gt;</title>', 'title xml-escaped')
check(not xml:find('api/art/103', 1, true), 'no image tag when art empty')
-- order: Severance (CONTINUE) before Reacher (CONTINUE), and Andor under Up Next after both
local p1, p2, p3 = xml:find('Severance', 1, true), xml:find('Reacher', 1, true), xml:find('Andor', 1, true)
check(p1 < p2 and p2 < p3, 'grouping order')
eq(#Bridge.items, 3, 'items cached')
check(Bridge.itemsById['101'] ~= nil, 'items indexed by id')

------------------------------------------------------------------ launch item
local before = #stub.deviceMessages
ReceivedFromProxy(5001, 'LaunchItem', { NAVID = 'nav1', SEQ = '8', ROOMID = '12',
	ARGS = '<params><param name="id">101</param><param name="title">Severance</param></params>' })
local sel = stub.deviceMessages[before + 1]
check(sel and sel.device == 12 and sel.command == 'SELECT_VIDEO_DEVICE' and sel.params.deviceid == 780, 'room is put on the D-pad device, the main source')
local selectsForLaunch = 0
for i = before + 1, #stub.deviceMessages do
	if (stub.deviceMessages[i].command == 'SELECT_VIDEO_DEVICE') then selectsForLaunch = selectsForLaunch + 1 end
end
eq(selectsForLaunch, 1, 'one launch sends exactly one room select')
eq(stub.wol[#stub.wol], '00044baabbcc', 'WOL sent')
local wakeReq, launchReq
for _, r in ipairs(stub.urlRequests) do
	if (r.url:find('/api/wake', 1, true)) then wakeReq = r end
	if (r.url:find('/api/launch', 1, true)) then launchReq = r end
end
check(wakeReq ~= nil, 'wake request sent')
-- a body here was left unread by the app and broke the launch that followed
check(wakeReq and wakeReq.method == 'GET' and wakeReq.data == nil, 'wake is a GET with no body')
for _, r in ipairs(stub.urlRequests) do
	if (r.method == 'POST') then check(r.url:find('/api/launch', 1, true) ~= nil, 'the only request with a body is the launch (' .. r.url .. ')') end
end
check(launchReq ~= nil and launchReq.method == 'POST', 'launch request posted')
eq(launchReq and launchReq.data, '{"id":101}', 'launch body carries row id')
eq(launchReq and launchReq.headers['Content-Type'], 'application/json', 'launch content type')
local reply = stub.proxyMessages[#stub.proxyMessages]
eq(reply.command, 'DATA_RECEIVED', 'launch acknowledged')
eq(reply.params.DATA, '<NextScreen>#nowplaying</NextScreen>', 'navigator moves to now playing')
eq(stub.variables['LAST_LAUNCHED_TITLE'], 'Severance', 'last title variable')
eq(stub.variables['LAST_LAUNCHED_APP'], 'Netflix', 'last app variable')
check(stub.events[#stub.events] == 'Item Launched', 'Item Launched event')
local sawMedia, sawQueue, sawDash = false, false, false
for _, m in ipairs(stub.proxyMessages) do
	if (m.command == 'UPDATE_MEDIA_INFO' and m.params.TITLE == 'Severance') then sawMedia = true end
	if (m.command == 'SEND_EVENT' and m.params.NAME == 'QueueChanged') then sawQueue = true end
	if (m.command == 'SEND_EVENT' and m.params.NAME == 'DashboardChanged') then sawDash = true end
end
check(sawMedia and sawQueue and sawDash, 'now playing updated')
drain()

-- launch delay path
Properties['Launch Delay (ms)'] = '1500'
ReceivedFromProxy(5001, 'LaunchItem', { NAVID = 'nav1', SEQ = '9', ROOMID = '12', ARGS = '<params><param name="id">102</param></params>' })
local pendingLaunch = false
for _, r in ipairs(stub.urlRequests) do if (r.url:find('/api/launch', 1, true)) then pendingLaunch = true end end
check(not pendingLaunch, 'launch deferred while delay timer runs')
check(Timer.launch ~= nil, 'launch timer armed')
stub.fireTimers()
pendingLaunch = false
for _, r in ipairs(stub.urlRequests) do if (r.url:find('/api/launch', 1, true)) then pendingLaunch = true end end
check(pendingLaunch, 'launch sent after delay')
drain()
Properties['Launch Delay (ms)'] = '0'

------------------------------------------------------------------ launch fallback to package on failure
ReceivedFromProxy(5001, 'GetContinue', { NAVID = 'navF', SEQ = '30', ROOMID = '12' })
respondTo('/api/nowplaying', 200, IDLE)
respondTo('/api/continue', 200, sampleContinue)
Bridge.lastWakeAt, Bridge.lastLaunchAt = nil, nil
local evBefore, wolBefore, wakeSeen = #stub.events, #stub.wol, 0
ReceivedFromProxy(5001, 'LaunchItem', { NAVID = 'navF', SEQ = '31', ROOMID = '12', ARGS = '<params><param name="id">103</param></params>' })
local launchBodies, launchUrls, guard = {}, {}, 0
while (#stub.urlRequests > 0 and guard < 60) do
	guard = guard + 1
	local r = stub.urlRequests[1]
	if (r.url:find('/api/launch', 1, true)) then
		table.insert(launchBodies, r.data or '')
		table.insert(launchUrls, r.url)
		if ((r.data or ''):find('\"id\"', 1, true)) then
			stub.respond(400, '{"ok":false,"message":"no app can handle resume"}')
		else
			stub.respond(200, '{"ok":true}')
		end
	elseif (r.url:find('/api/continue', 1, true)) then
		stub.respond(200, sampleContinue)
	else
		if (r.url:find('/api/wake', 1, true)) then wakeSeen = wakeSeen + 1 end
		stub.respond(200, '{"ok":true}')
	end
end
eq(#stub.events - evBefore, 1, 'a retried launch is announced once')
eq(#stub.wol - wolBefore, 1, 'and wakes the Shield once')
eq(wakeSeen, 1, 'with one wake request')
local sawId, sawPkg, sawQuery = false, false, false
for _, b in ipairs(launchBodies) do
	if (b:find('\"id\":103', 1, true)) then sawId = true end
	if (b:find('\"package\":\"com.amazon.amazonvideo.livingroom\"', 1, true)) then sawPkg = true end
end
for _, u in ipairs(launchUrls) do
	if (u:find('/api/launch?id=103', 1, true)) then sawQuery = true end
end
check(sawId, 'resume attempted by id first')
check(sawQuery, 'launch id is also carried in the query string')
check(sawPkg, 'falls back to opening the app when the resume link is refused')
eq(#launchBodies, 2, 'two attempts: the resume link, then the app')

------------------------------------------------------------------ apps
ReceivedFromProxy(5001, 'GetApps', { NAVID = 'nav1', SEQ = '10', ROOMID = '12', ARGS = '' })
stub.respond(200, sampleApps)
local appsXml = stub.proxyMessages[#stub.proxyMessages].params.DATA
find(appsXml, '<id>com.netflix.ninja</id>', 'app id')
find(appsXml, '<default_action>LaunchApp</default_action>', 'app action')
ReceivedFromProxy(5001, 'LaunchApp', { NAVID = 'nav1', SEQ = '11', ROOMID = '12', ARGS = '<params><param name="id">com.netflix.ninja</param></params>' })
local lastPost
for _, r in ipairs(stub.urlRequests) do if (r.method == 'POST' and r.url:find('/api/launch', 1, true)) then lastPost = r end end
eq(lastPost and lastPost.data, '{"package":"com.netflix.ninja"}', 'app launch body')
drain()

------------------------------------------------------------------ favorites
ReceivedFromProxy(5001, 'FavoriteToRoom', { NAVID = 'nav1', SEQ = '12', ROOMID = '12',
	ARGS = '<params><param name="screenId">ContinueScreen</param><param name="id">101</param></params>' })
local favXml = stub.proxyMessages[#stub.proxyMessages].params.DATA
find(favXml, '<FavoriteResponse><Title>Severance</Title>', 'favorite response title')
local favId = favXml:match('<favoriteId>(.-)</favoriteId>')
check(favId ~= nil, 'favorite id present')
check(PersistData.favorites[favId].intentUri == 'intent://www.netflix.com/title/81233755#Intent;scheme=https;end', 'favorite stores deep link')
-- the row disappears from Watch Next; the favorite must still launch
Bridge.items = {}
Bridge.itemsById = {}
ReceivedFromProxy(5001, 'jumpToFavorite', { NAVID = 'navFav', SEQ = '13', ROOMID = '12', ARGS = '<params><param name="id">' .. favId .. '</param></params>' })
lastPost = nil
for _, r in ipairs(stub.urlRequests) do if (r.method == 'POST' and r.url:find('/api/launch', 1, true)) then lastPost = r end end
find(lastPost and lastPost.data or '', '"intentUri":"intent://www.netflix.com/title/81233755', 'favorite launches by deep link')
local favReply = stub.proxyMessages[#stub.proxyMessages]
check(favReply.command == 'DATA_RECEIVED' and favReply.params.SEQ == '13' and favReply.params.DATA == '' and favReply.params.ERROR == nil,
	'a favorite answers the Navigator')
drain()
ReceivedFromProxy(5001, 'jumpToFavorite', { NAVID = 'navFav', SEQ = '14', ROOMID = '12', ARGS = '<params><param name="id">gone</param></params>' })
favReply = stub.proxyMessages[#stub.proxyMessages]
check(favReply.params.SEQ == '14' and favReply.params.ERROR == 'That favorite is no longer available', 'a deleted favorite says so')
eq(#stub.urlRequests, 0, 'and launches nothing')

------------------------------------------------------------------ relay to the Shield Control Device
-- nothing chosen: keys go nowhere and nothing is sent
Properties['Shield Control Device'] = ''
Properties['Shield Control Device ID'] = ''
before = #stub.deviceMessages
ReceivedFromProxy(5001, 'PAUSE', { ROOMID = '12', NAVID = 'nav1' })
eq(#stub.deviceMessages, before, 'no relay when no control device is chosen')
-- chosen through the picker; it can be in any room, no binding involved
Properties['Shield Control Device'] = '4242'
ReceivedFromProxy(5001, 'PAUSE', { ROOMID = '12', NAVID = 'nav1' })
local fwd = stub.deviceMessages[#stub.deviceMessages]
check(#stub.deviceMessages == before + 1 and fwd.device == 4242 and fwd.command == 'PAUSE', 'PAUSE relayed to the chosen Shield driver')
check(fwd.params.NAVID == nil, 'navigator params stripped when relaying')
ReceivedFromProxy(5001, 'START_UP', { BEGIN = 'true' })
check(stub.deviceMessages[#stub.deviceMessages].command == 'START_UP', 'held keys relayed')
ReceivedFromProxy(5001, 'SCAN_FWD', {})
check(stub.deviceMessages[#stub.deviceMessages].command == 'SCAN_FWD', 'fast forward relayed')
-- the typed ID overrides the picker
Properties['Shield Control Device ID'] = '5151'
ReceivedFromProxy(5001, 'PLAY', {})
eq(stub.deviceMessages[#stub.deviceMessages].device, 5151, 'typed device ID overrides the picker')
Properties['Shield Control Device ID'] = ''
-- never relay to ourselves
Properties['Shield Control Device'] = tostring(stub.proxyDeviceId)
before = #stub.deviceMessages
ReceivedFromProxy(5001, 'PLAY', {})
eq(#stub.deviceMessages, before, 'refuses to relay to itself')
Properties['Shield Control Device'] = '4242'
Properties['Forward Remote Commands'] = 'Off'
before = #stub.deviceMessages
ReceivedFromProxy(5001, 'PLAY', {})
eq(#stub.deviceMessages, before, 'relaying can be disabled')
Properties['Forward Remote Commands'] = 'To device on Video In'   -- legacy value still means on
ReceivedFromProxy(5001, 'PLAY', {})
eq(#stub.deviceMessages, before + 1, 'legacy setting value still relays')
Properties['Forward Remote Commands'] = 'On'

------------------------------------------------------------------ Remote tab
ReceivedFromProxy(5001, 'GetRemote', { NAVID = 'navR', SEQ = '60' })
local rx = stub.proxyMessages[#stub.proxyMessages].params.DATA
find(rx, '<id>UP</id><title>Up</title>', 'remote lists Up')
find(rx, '<id>SCAN_REV</id><title>Rewind</title>', 'remote lists Rewind')
find(rx, 'icons/nav_ff/nav_ff_140.png', 'remote keys carry icons')
find(rx, '<default_action>RemoteKey</default_action>', 'remote keys are tappable')
before = #stub.deviceMessages
ReceivedFromProxy(5001, 'RemoteKey', { NAVID = 'navR', SEQ = '61', ARGS = '<params><param name="id">ENTER</param></params>' })
fwd = stub.deviceMessages[#stub.deviceMessages]
check(#stub.deviceMessages == before + 1 and fwd.device == 4242 and fwd.command == 'ENTER', 'tapping OK relays ENTER')
eq(stub.proxyMessages[#stub.proxyMessages].params.DATA, '', 'remote stays on screen after a press')
-- Home goes through the bridge app, not the control device
before = #stub.deviceMessages
ReceivedFromProxy(5001, 'RemoteKey', { NAVID = 'navR', SEQ = '62', ARGS = '<params><param name="id">HOME</param></params>' })
eq(#stub.deviceMessages, before, 'Home is not relayed to the control device')
local hreq
for _, r in ipairs(stub.urlRequests) do if (r.url:find('category.HOME', 1, true)) then hreq = r end end
check(hreq ~= nil, 'Home asks the bridge app for the launcher')
drain()
-- unknown key ids are ignored
before = #stub.deviceMessages
ReceivedFromProxy(5001, 'RemoteKey', { NAVID = 'navR', SEQ = '63', ARGS = '<params><param name="id">SELF_DESTRUCT</param></params>' })
eq(#stub.deviceMessages, before, 'unknown remote key ignored')
Properties['Shield Control Device'] = ''
ReceivedFromProxy(5001, 'GetRemote', { NAVID = 'navR', SEQ = '64' })
find(stub.proxyMessages[#stub.proxyMessages].params.DATA, 'Set Shield Control Device ID in Composer', 'remote explains when no control device is set')
Properties['Shield Control Device'] = '4242'

------------------------------------------------------------------ bridge offline
-- repopulate the cache (the favorites test emptied it) so the offline fallback has data
ReceivedFromProxy(5001, 'GetContinue', { NAVID = 'nav2', SEQ = '19', ROOMID = '12' })
drain()
ReceivedFromProxy(5001, 'GetContinue', { NAVID = 'nav2', SEQ = '20', ROOMID = '12' })
respondTo('/api/nowplaying', 0, '', 'connection refused')
respondTo('/api/continue', 0, '', 'connection refused')
local off = stub.proxyMessages[#stub.proxyMessages]
eq(off.params.ERROR, nil, 'cached list shown instead of error when cache exists')
find(off.params.DATA, 'Bridge offline, showing last known list', 'offline notice header')
eq(Bridge.online, false, 'bridge marked offline')
check(stub.events[#stub.events] == 'Bridge Offline', 'Bridge Offline event')
Bridge.items = {}
ReceivedFromProxy(5001, 'GetContinue', { NAVID = 'nav2', SEQ = '21', ROOMID = '12' })
respondTo('/api/nowplaying', 0, '', 'connection refused')
respondTo('/api/continue', 0, '', 'connection refused')
off = stub.proxyMessages[#stub.proxyMessages]
find(off.params.ERROR or '', 'Shield Bridge unreachable', 'error surfaced when no cache')

------------------------------------------------------------------ programming
ExecuteCommand('Resume Latest', { Room = '12' })
stub.respond(200, sampleContinue)
lastPost = nil
for _, r in ipairs(stub.urlRequests) do if (r.method == 'POST' and r.url:find('/api/launch', 1, true)) then lastPost = r end end
eq(lastPost and lastPost.data, '{"id":101}', 'Resume Latest picks newest CONTINUE row')
drain()
ExecuteCommand('LUA_ACTION', { ACTION = 'Launch URL', URL = 'https://www.youtube.com/watch?v=abc' })
lastPost = nil
for _, r in ipairs(stub.urlRequests) do if (r.method == 'POST' and r.url:find('/api/launch', 1, true)) then lastPost = r end end
eq(lastPost and lastPost.data, '{"url":"https://www.youtube.com/watch?v=abc"}', 'Launch URL body')
drain()
local sel1 = ContinueSelect()
check(#sel1 == 3 and sel1[1].value == '101' and sel1[1].text:find('Severance', 1, true), 'custom select lists items')
local sel2 = AppSelect()
check(#sel2 == 1 and sel2[1].value == 'com.netflix.ninja', 'custom select lists apps')

------------------------------------------------------------------ room source selection
local function selectsSent()
	local n = 0
	for _, m in ipairs(stub.deviceMessages) do if (m.command == 'SELECT_VIDEO_DEVICE') then n = n + 1 end end
	return n
end
local function lastSelect()
	for i = #stub.deviceMessages, 1, -1 do
		if (stub.deviceMessages[i].command == 'SELECT_VIDEO_DEVICE') then return stub.deviceMessages[i] end
	end
end
-- One launch from a touch screen in room 12. Returns how many room selects it caused.
local function navLaunch(seq)
	local n = selectsSent()
	ReceivedFromProxy(5001, 'LaunchApp', { NAVID = 'navS', SEQ = seq, ROOMID = '12', ARGS = '<params><param name="id">com.netflix.ninja</param></params>' })
	drain()
	return selectsSent() - n
end
-- One launch from programming (keypad, scene) with room 12.
local function progLaunch()
	local n = selectsSent()
	ExecuteCommand('Launch App', { App = 'com.netflix.ninja', Room = '12' })
	drain()
	return selectsSent() - n
end
-- Room 12 on the given device, with no recent select on record.
local function room(deviceId)
	RoomSelects = {}
	stub.roomDevice[12] = deviceId
end
Properties['Wake on Select'] = 'Off'

-- Never: no room command from anywhere, whatever After Launch says
Properties['Select Room Source'] = 'Never (no room commands)'
for _, after in ipairs({ 'Go to Now Playing', 'Stay on list', 'Switch to Remote' }) do
	Properties['After Launch'] = after
	room(555)
	eq(navLaunch('200'), 0, 'Never + ' .. after .. ': a touch-screen launch sends no room command')
	room(nil)
	eq(navLaunch('201'), 0, 'Never + ' .. after .. ': not even when the room is off')
	eq(progLaunch(), 0, 'Never + ' .. after .. ': a programmed launch sends no room command')
end
Properties['After Launch'] = 'Go to Now Playing'
-- a value this version does not know is treated as Never
for _, old in ipairs({ 'Select Shield', 'Never', '' }) do
	Properties['Select Room Source'] = old
	room(555)
	eq(navLaunch('202'), 0, 'setting value "' .. old .. '" sends nothing')
	eq(progLaunch(), 0, 'setting value "' .. old .. '": programmed launches send nothing')
end
Properties['Select Room Source'] = nil
room(555)
eq(navLaunch('202'), 0, 'a missing setting sends nothing')

-- From touch screens: the room the launch came from is put on the D-pad device
Properties['Select Room Source'] = 'From touch screens'
room(555)
eq(navLaunch('203'), 1, 'From touch screens: one select when the room is on another source')
check(lastSelect().device == 12 and lastSelect().params.deviceid == 780, 'it selects the D-pad device (Shield Bridge Remote) in that room')
room(nil)
eq(navLaunch('204'), 1, 'one select when the room is off')
room(777)
eq(navLaunch('205'), 1, 'a room still on the browse device is moved')
eq(lastSelect().params.deviceid, 780, 'to the D-pad device')
room(780)
eq(navLaunch('206'), 0, 'no room command when the room is already on the D-pad device')
room(778)
eq(navLaunch('207'), 0, 'nor when the room reports the driver itself as its source')
room(555)
eq(progLaunch(), 0, 'From touch screens: a programmed launch leaves the room alone')
-- the room variable lags behind a select: a launch straight after must not repeat it
room(555)
eq(navLaunch('208'), 1, 'first launch selects')
eq(navLaunch('209'), 0, 'a second launch seconds later does not select again')
RoomSelects[12] = os.time() - SELECT_HOLD_SECS - 1
eq(navLaunch('210'), 1, 'after the hold time a room that is still elsewhere is selected again')
-- nothing to select without a room
room(555)
local nNoRoom = selectsSent()
eq(AfterLaunchScreen(nil), '<NextScreen>#nowplaying</NextScreen>', 'no room id: only the next screen')
eq(AfterLaunchScreen('0'), '<NextScreen>#nowplaying</NextScreen>', 'room 0: only the next screen')
eq(selectsSent(), nNoRoom, 'and no room command')
-- the D-pad device cannot be found: nothing is selected, least of all the browse device
do
	local real = C4.GetBoundConsumerDevices
	C4.GetBoundConsumerDevices = function(self, dev, binding)
		if (tonumber(binding) == 5002) then return {} end
		return real(self, dev, binding)
	end
	ProxyIds = {}
	room(555)
	eq(navLaunch('211'), 0, 'D-pad device id unknown: no room command')
	C4.GetBoundConsumerDevices = real
	ProxyIds = {}
	eq(ProxyIdFor(5002), 780, 'D-pad device id found again')
end
-- the room's source cannot be read: not knowing is not a reason to select
do
	local real = C4.GetDeviceVariable
	for _, bad in ipairs({ 'error', 'nil', 'empty', 'text' }) do
		C4.GetDeviceVariable = function()
			if (bad == 'error') then error('no such variable') end
			if (bad == 'nil') then return nil end
			if (bad == 'empty') then return '' end
			return 'abc'
		end
		RoomSelects = {}
		eq(navLaunch('212'), 0, 'room source unreadable (' .. bad .. '): no room command')
	end
	find(DescribeRoom(12), 'is on a source that cannot be read. Starting a show from a touch screen there sends no room command.', 'room report says so')
	C4.GetDeviceVariable = function() return '780' end
	RoomSelects = {}
	eq(navLaunch('213'), 0, 'the room variable as text is still recognised as the D-pad device')
	C4.GetDeviceVariable = real
end

-- From touch screens and programming
Properties['Select Room Source'] = 'From touch screens and programming'
room(555)
eq(navLaunch('214'), 1, 'and programming: a touch-screen launch still sends exactly one select')
room(555)
eq(progLaunch(), 1, 'and programming: a programmed launch selects too')
check(lastSelect().device == 12 and lastSelect().params.deviceid == 780, 'the D-pad device again')
room(780)
eq(progLaunch(), 0, 'but not when the room is already there')
-- the name this mode had before 0.8.2
Properties['Select Room Source'] = 'Select Shield Bridge'
room(555)
eq(navLaunch('215'), 1, 'older Select Shield Bridge value: one select per launch')
room(555)
eq(progLaunch(), 1, 'older Select Shield Bridge value: programmed launches select')
-- a link the app refuses, retried as the app: still one launch
Properties['Wake on Select'] = 'On'
room(555)
Bridge.lastWakeAt, Bridge.lastLaunchAt = nil, nil
do
	local n, ev, wol = selectsSent(), #stub.events, #stub.wol
	ReceivedFromProxy(5001, 'LaunchItem', { NAVID = 'navS', SEQ = '216', ROOMID = '12', ARGS = '<params><param name="id">103</param></params>' })
	check(respondTo('/api/launch', 400, '{"ok":false,"message":"no app can handle resume"}') ~= nil, 'resume link refused')
	local retry = respondTo('/api/launch', 200, '{"ok":true,"message":"launched"}')
	eq(retry and retry.data, '{"package":"com.amazon.amazonvideo.livingroom"}', 'retried as the app')
	drain()
	eq(selectsSent() - n, 1, 'a retried launch sends one room select')
	eq(#stub.events - ev, 1, 'one Item Launched event')
	eq(#stub.wol - wol, 1, 'and one wake')
end
Properties['Wake on Select'] = 'Off'
-- Test Connection says what each room is on and what a launch there would do, without sending anything
do
	Properties['Select Room Source'] = 'From touch screens'
	local n = selectsSent()
	room(780)
	find(DescribeRoom(12), 'Room 12 is on Shield Bridge Remote (device 780). Starting a show from a touch screen there sends no room command.', 'room report: on the D-pad device')
	room(nil)
	find(DescribeRoom(12), 'is on nothing (off). Starting a show from a touch screen there turns the room on with Shield Bridge Remote.', 'room report: off')
	room(777)
	find(DescribeRoom(12), 'is on Shield Bridge, the lists (device 777). Starting a show from a touch screen there moves the room to Shield Bridge Remote.', 'room report: on the lists device')
	room(555)
	find(DescribeRoom(12), 'is on another source (device 555). Starting a show from a touch screen there switches the room to Shield Bridge Remote.', 'room report: on another source')
	Properties['Select Room Source'] = 'Never (no room commands)'
	find(DescribeRoom(12), 'is on another source (device 555). Starting a show from a touch screen there sends no room command.', 'room report: Never')
	eq(selectsSent(), n, 'describing a room sends no room command')
	check(PersistData.rooms and PersistData.rooms['12'] == true, 'rooms that used the lists are remembered for the report')
	local printed = {}
	local realPrint = print
	print = function(...) table.insert(printed, table.concat({ ... }, ' ')) end
	local okTc = pcall(ExecuteCommand, 'LUA_ACTION', { ACTION = 'Test Connection' })
	print = realPrint
	drain()
	check(okTc, 'Test Connection runs')
	local report = table.concat(printed, '\n')
	find(report, 'Devices: Shield Bridge Remote (D-pad, the room source) = 780, Shield Bridge (lists) = 777. Select Room Source = Never (no room commands)', 'Test Connection names both devices and the setting')
	find(report, 'Room 12 is on another source (device 555).', 'and reports each room')
	eq(selectsSent(), n, 'Test Connection sends no room command')
end
-- a room favorite tapped on a touch screen is a launch from that room
for _, case in ipairs({ { 'From touch screens', 1 }, { 'From touch screens and programming', 1 }, { 'Never (no room commands)', 0 } }) do
	Properties['Select Room Source'] = case[1]
	room(555)
	local n = selectsSent()
	ReceivedFromProxy(5001, 'jumpToFavorite', { NAVID = 'navS', SEQ = '217', ROOMID = '12', ARGS = '<params><param name="id">' .. favId .. '</param></params>' })
	drain()
	eq(selectsSent() - n, case[2], case[1] .. ': a favorite tapped in a room sends ' .. case[2] .. ' room select(s)')
end
Properties['Select Room Source'] = 'Never'
room(nil)
do
	local fh = assert(io.open('control4/shield_bridge/driver.xml'))
	local xml = fh:read('*a')
	fh:close()
	find(xml, '<ui_selects_device>False</ui_selects_device>', 'opening the lists never makes the browse device the room source')
end

------------------------------------------------------------------ every way of starting something follows the same rule
do
	local function navItem(seq) ReceivedFromProxy(5001, 'LaunchItem', { NAVID = 'navM', SEQ = seq, ROOMID = '12', ARGS = '<params><param name="id">101</param></params>' }) end
	local function navApp(seq) ReceivedFromProxy(5001, 'LaunchApp', { NAVID = 'navM', SEQ = seq, ROOMID = '12', ARGS = '<params><param name="id">com.netflix.ninja</param></params>' }) end
	local function navFavorite(seq) ReceivedFromProxy(5001, 'jumpToFavorite', { NAVID = 'navM', SEQ = seq, ROOMID = '12', ARGS = '<params><param name="id">' .. favId .. '</param></params>' }) end
	local fromTouchScreen = { { 'a Continue Watching row', navItem }, { 'an app', navApp }, { 'a room favorite', navFavorite } }
	local fromProgramming = {
		{ 'Resume Latest', function() ExecuteCommand('Resume Latest', { Room = '12' }) end },
		{ 'Launch Item', function() ExecuteCommand('Launch Item', { Item = '101', Room = '12' }) end },
		{ 'Launch App', function() ExecuteCommand('Launch App', { App = 'com.netflix.ninja', Room = '12' }) end },
		{ 'Launch URL', function() ExecuteCommand('Launch URL', { URL = 'https://www.youtube.com/watch?v=abc', Room = '12' }) end },
	}
	-- none of these starts a show in a room; they must never move one
	local neverMoves = {
		{ 'Home', function() ReceivedFromProxy(5001, 'HOME', { NAVID = 'navM', SEQ = '1', ROOMID = '12' }) end },
		{ 'Home on the D-pad screen', function() ReceivedFromProxy(5002, 'HOME', { ROOMID = '12' }) end },
		{ 'the Now playing row', function() ReceivedFromProxy(5001, 'ShowNowPlaying', { NAVID = 'navM', SEQ = '2', ROOMID = '12' }) end },
		{ 'Search on TV (Search tab)', function() PersistData.searchQuery = 'the bear' ReceivedFromProxy(5001, 'SearchGo', { NAVID = 'navM', SEQ = '3', ROOMID = '12' }) end },
		{ 'Search on TV (results list)', function() PersistData.searchQuery = 'the bear' ReceivedFromProxy(5001, 'SearchOnTv', { NAVID = 'navM', SEQ = '4', ROOMID = '12' }) end },
		{ 'the Search command', function() ExecuteCommand('Search', { Query = 'the bear', Room = '12' }) end },
		{ 'a Remote tab key', function() ReceivedFromProxy(5001, 'RemoteKey', { NAVID = 'navM', SEQ = '5', ROOMID = '12', ARGS = '<params><param name="id">ENTER</param></params>' }) end },
		{ 'a D-pad key', function() ReceivedFromProxy(5002, 'UP', { ROOMID = '12' }) end },
		{ 'opening the list', function() ReceivedFromProxy(5001, 'GetContinue', { NAVID = 'navM', SEQ = '6', ROOMID = '12' }) end },
		{ 'opening Apps', function() ReceivedFromProxy(5001, 'GetApps', { NAVID = 'navM', SEQ = '7', ROOMID = '12' }) end },
		{ 'the Wake Shield command', function() ExecuteCommand('Wake Shield', {}) end },
		{ 'Test Connection', function() local p = print print = function() end pcall(ExecuteCommand, 'LUA_ACTION', { ACTION = 'Test Connection' }) print = p end },
	}
	-- room 12 on another source, nothing on record; returns the room selects one action caused
	local function selectsFor(fn)
		RoomSelects = {}
		stub.roomDevice[12] = 555
		local n = selectsSent()
		fn('400')
		drain()
		return selectsSent() - n
	end
	for _, mode in ipairs({
		{ 'From touch screens', 1, 0 },
		{ 'From touch screens and programming', 1, 1 },
		{ 'Never (no room commands)', 0, 0 },
	}) do
		Properties['Select Room Source'] = mode[1]
		for _, c in ipairs(fromTouchScreen) do
			eq(selectsFor(c[2]), mode[2], mode[1] .. ': ' .. c[1] .. ' from a touch screen sends ' .. mode[2] .. ' room select(s)')
			if (mode[2] == 1) then
				check(lastSelect().device == 12 and lastSelect().params.deviceid == 780, mode[1] .. ': ' .. c[1] .. ' selects the D-pad device in that room')
			end
		end
		for _, c in ipairs(fromProgramming) do
			eq(selectsFor(c[2]), mode[3], mode[1] .. ': ' .. c[1] .. ' from programming sends ' .. mode[3] .. ' room select(s)')
		end
		for _, c in ipairs(neverMoves) do
			eq(selectsFor(c[2]), 0, mode[1] .. ': ' .. c[1] .. ' never moves a room')
		end
	end
	Properties['Select Room Source'] = 'Never (no room commands)'
	RoomSelects = {}
	stub.roomDevice[12] = nil
end

------------------------------------------------------------------ one launch, with Control4 reporting the selection back
-- Director answers a room select by telling the selected device it is on. That
-- must not wake the Shield a second time: a wake after the launch covers the
-- app that was just started.
do
	local queue = {}
	stub.onSendToDevice = function(deviceId, cmd, params)
		if (cmd == 'SELECT_VIDEO_DEVICE') then table.insert(queue, { room = deviceId, device = params.deviceid }) end
	end
	-- what the system sends once the driver's handler has returned
	local function director()
		while (#queue > 0) do
			local e = table.remove(queue, 1)
			stub.roomDevice[e.room] = e.device
			if (e.device == 780) then
				ReceivedFromProxy(5002, 'ON', {})
				ReceivedFromProxy(5002, 'DEVICE_SELECTED', {})
			end
		end
	end
	local function requestOrder()
		local order = {}
		for _, r in ipairs(stub.urlRequests) do
			if (r.url:find('/api/wake', 1, true)) then table.insert(order, 'wake') end
			if (r.url:find('/api/launch', 1, true)) then table.insert(order, 'launch') end
		end
		return table.concat(order, ' ')
	end
	Properties['Wake on Select'] = 'On'
	Properties['Launch Delay (ms)'] = '0'
	for _, mode in ipairs({ 'From touch screens', 'From touch screens and programming' }) do
		Properties['Select Room Source'] = mode
		RoomSelects = {}
		stub.roomDevice[12] = 555
		Bridge.lastWakeAt, Bridge.lastLaunchAt = nil, nil
		stub.urlRequests = {}
		local wol, n = #stub.wol, selectsSent()
		ReceivedFromProxy(5001, 'LaunchApp', { NAVID = 'navD', SEQ = '300', ROOMID = '12', ARGS = '<params><param name="id">com.netflix.ninja</param></params>' })
		director()
		eq(requestOrder(), 'wake launch', mode .. ': one wake, before the launch, none after the room reports the selection')
		eq(#stub.wol - wol, 1, mode .. ': one Wake-on-LAN packet for the whole launch')
		eq(selectsSent() - n, 1, mode .. ': one room select')
		eq(stub.roomDevice[12], 780, mode .. ': the room ends up on the D-pad device')
		drain()
		-- the room is now on the D-pad device: the next launch there sends no room command
		RoomSelects = {}
		n = selectsSent()
		ReceivedFromProxy(5001, 'LaunchApp', { NAVID = 'navD', SEQ = '301', ROOMID = '12', ARGS = '<params><param name="id">com.netflix.ninja</param></params>' })
		director()
		drain()
		eq(selectsSent() - n, 0, mode .. ': the next launch in that room sends no room command')
		ReceivedFromProxy(5002, 'OFF', {})
	end
	-- a launch whose own wake was dropped (one was sent seconds earlier) still holds off the wake on select
	Properties['Select Room Source'] = 'From touch screens'
	RoomSelects = {}
	stub.roomDevice[12] = 555
	Bridge.lastLaunchAt = nil
	Bridge.lastWakeAt = os.time() - 5
	stub.urlRequests = {}
	local wolHeld = #stub.wol
	ReceivedFromProxy(5001, 'LaunchApp', { NAVID = 'navD', SEQ = '302', ROOMID = '12', ARGS = '<params><param name="id">com.netflix.ninja</param></params>' })
	Bridge.lastWakeAt = os.time() - WAKE_HOLD_SECS - 1   -- time passes before the room reports back
	director()
	eq(requestOrder(), 'launch', 'no wake lands after the launch, even when the launch itself did not need to wake')
	eq(#stub.wol - wolHeld, 0, 'and no Wake-on-LAN packet')
	drain()
	ReceivedFromProxy(5002, 'OFF', {})
	-- choosing the D-pad device under Watch (no launch) wakes once
	Bridge.lastWakeAt, Bridge.lastLaunchAt = nil, nil
	stub.urlRequests = {}
	local wol = #stub.wol
	table.insert(queue, { room = 12, device = 780 })
	director()
	eq(requestOrder(), 'wake', 'choosing the D-pad device under Watch wakes the Shield once')
	eq(#stub.wol - wol, 1, 'with one Wake-on-LAN packet')
	ReceivedFromProxy(5002, 'OFF', {})
	stub.onSendToDevice = nil
	stub.urlRequests = {}
	Properties['Wake on Select'] = 'Off'
	Properties['Select Room Source'] = 'Never (no room commands)'
	RoomSelects = {}
	stub.roomDevice[12] = nil
	Bridge.lastWakeAt, Bridge.lastLaunchAt = nil, nil
end

------------------------------------------------------------------ rows property
Properties['Rows'] = 'Continue Watching only'
eq(RowTypesParam(), 'CONTINUE', 'rows: continue only')
Properties['Rows'] = 'Everything'
eq(RowTypesParam(), '', 'rows: everything')

------------------------------------------------------------------ unknown command still answers navigator
before = #stub.proxyMessages
ReceivedFromProxy(5001, 'SomethingNew', { NAVID = 'nav1', SEQ = '99' })
eq(stub.proxyMessages[#stub.proxyMessages].params.SEQ, '99', 'unknown nav command gets an empty reply')

------------------------------------------------------------------ Home opens the Shield UI with no room command
local selBefore = 0
for _, m in ipairs(stub.deviceMessages) do if (m.command == 'SELECT_VIDEO_DEVICE') then selBefore = selBefore + 1 end end
ReceivedFromProxy(5001, 'HOME', { NAVID = 'navH', SEQ = '40', ROOMID = '12' })
local homeReq
for _, r in ipairs(stub.urlRequests) do if (r.url:find('/api/launch', 1, true) and r.url:find('category.HOME', 1, true)) then homeReq = r end end
check(homeReq ~= nil, 'Home posts a launcher intent to the bridge')
local selAfter = 0
for _, m in ipairs(stub.deviceMessages) do if (m.command == 'SELECT_VIDEO_DEVICE') then selAfter = selAfter + 1 end end
eq(selAfter, selBefore, 'Home sends no room select / power command')
drain()

------------------------------------------------------------------ settings from older versions
local function startWith(value, moved)
	PersistData.roomSelectMoved = moved
	Properties['Select Room Source'] = value
	OnDriverLateInit()
	drain()
	return Properties['Select Room Source']
end
Properties['Wake on Select'] = 'On'
-- before 0.8.2 "Never" was the default, and opening the lists selected the source for it
eq(startWith('Never', nil), 'From touch screens', 'a Never from before 0.8.2 becomes From touch screens')
eq(Properties['Wake on Select'], 'On', 'Wake on Select is left as the installer set it')
check(PersistData.roomSelectMoved == true, 'the move is recorded')
eq(startWith('From touch screens', true), 'From touch screens', 'and stays put on later starts')
-- a Never chosen in 0.8.2, after that move, is a choice: it keeps its meaning
eq(startWith('Never', true), 'Never (no room commands)', 'a Never chosen in 0.8.2 is kept as Never')
eq(RoomSelectMode(), 'never', 'and still means no room commands')
-- from 0.8.3 on, Never is spelled so that it can never be mistaken for the old default
eq(startWith('Never (no room commands)', true), 'Never (no room commands)', 'Never is kept')
eq(startWith('Never (no room commands)', nil), 'Never (no room commands)', 'Never is kept even if the saved driver state is lost')
-- the older opt-in keeps its meaning under its new name
eq(startWith('Select Shield Bridge', nil), 'From touch screens and programming', 'Select Shield Bridge becomes From touch screens and programming')
eq(startWith('Select Shield Bridge', true), 'From touch screens and programming', 'whenever it is seen')
-- a value no version offers any more is left alone, and means no room commands
eq(startWith('Select Shield', nil), 'Select Shield', 'an unknown value is not rewritten')
eq(RoomSelectMode(), 'never', 'and is read as no room commands')
-- a new install keeps its default
eq(startWith('From touch screens', nil), 'From touch screens', 'a new install keeps the default')
Properties['Select Room Source'] = 'Never (no room commands)'
Properties['Wake on Select'] = 'Off'

------------------------------------------------------------------ search
-- global search: type a query into the SearchScreen, then press Go
ReceivedFromProxy(5001, 'SettingChanged', { ARGS = '<params><param name="ScreenId">SearchScreen</param><param name="PropertyName">SearchQuery</param><param name="Value">the bear</param></params>' })
eq(PersistData.searchQuery, 'the bear', 'search query stored from the text field')
ReceivedFromProxy(5001, 'SettingChanged', { ARGS = '<params><param name="ScreenId">SearchScreen</param><param name="PropertyName">SearchTarget</param><param name="Value">global</param></params>' })
eq(PersistData.searchTarget, 'global', 'search target stored from the combo box')
-- GetSearch returns the stored values so the field persists
ReceivedFromProxy(5001, 'GetSearch', { NAVID = 'navS', SEQ = '50' })
find(stub.proxyMessages[#stub.proxyMessages].params.DATA, '<SearchQuery>the bear</SearchQuery>', 'GetSearch echoes the stored query')
-- Go: fires a global-search intent via the launch endpoint, no room select
local selBefore = 0
for _, m in ipairs(stub.deviceMessages) do if (m.command == 'SELECT_VIDEO_DEVICE') then selBefore = selBefore + 1 end end
ReceivedFromProxy(5001, 'SearchGo', { NAVID = 'navS', SEQ = '51', ROOMID = '12' })
local sreq
for _, r in ipairs(stub.urlRequests) do if (r.url:find('/api/launch', 1, true) and r.url:find('GLOBAL_SEARCH', 1, true)) then sreq = r end end
check(sreq ~= nil, 'global search posts a GLOBAL_SEARCH intent')
find(sreq and sreq.url or '', 'S.query', 'search intent carries the query extra')
local selAfter = 0
for _, m in ipairs(stub.deviceMessages) do if (m.command == 'SELECT_VIDEO_DEVICE') then selAfter = selAfter + 1 end end
eq(selAfter, selBefore, 'search sends no room select / power command')
drain()

-- per-app search builds that app's results URL
local nf = BuildSearchTarget('severance', 'netflix')
eq(nf.url, 'https://www.netflix.com/search?q=severance', 'netflix search url')
local yt = BuildSearchTarget('lofi beats', 'youtube')
eq(yt.url, 'https://www.youtube.com/results?search_query=lofi%20beats', 'youtube search url encodes spaces')
local g = BuildSearchTarget('dune part two', 'All apps')
find(g.intentUri, 'action=android.search.action.GLOBAL_SEARCH', 'All apps maps to global search')
find(g.intentUri, 'S.query=dune%20part%20two', 'global search encodes spaces in the intent')
check(BuildSearchTarget('', 'global') == nil, 'empty query yields no target')

-- programming command
ExecuteCommand('Search', { Query = 'andor', Target = 'Netflix' })
local pnf
for _, r in ipairs(stub.urlRequests) do if (r.method == 'POST' and r.url:find('/api/launch', 1, true) and (r.data or ''):find('netflix.com/search', 1, true)) then pnf = r end end
check(pnf ~= nil, 'Search command launches a Netflix search')
drain()

------------------------------------------------------------------ standard remote screen (media_player proxy 5002)
Properties['Shield Control Device'] = '4242'
Properties['Shield Control Device ID'] = ''
Properties['Forward Remote Commands'] = 'On'
local nd = #stub.deviceMessages
ReceivedFromProxy(5002, 'UP', {})
local rk = stub.deviceMessages[#stub.deviceMessages]
check(#stub.deviceMessages == nd + 1 and rk.device == 4242 and rk.command == 'UP', 'remote screen UP relayed to the Shield driver')
ReceivedFromProxy(5002, 'START_SCAN_FWD', {})
eq(stub.deviceMessages[#stub.deviceMessages].command, 'START_SCAN_FWD', 'held fast-forward relayed from the remote screen')
ReceivedFromProxy(5002, 'NUMBER_4', {})
eq(stub.deviceMessages[#stub.deviceMessages].command, 'NUMBER_4', 'number keys relayed from the remote screen')
-- selecting the remote screen sends no room or power command; wake only if enabled
Properties['Wake on Select'] = 'Off'
nd = #stub.deviceMessages
local nw = #stub.wol
ReceivedFromProxy(5002, 'DEVICE_SELECTED', {})
ReceivedFromProxy(5002, 'ON', {})
ReceivedFromProxy(5002, 'OFF', {})
eq(#stub.deviceMessages, nd, 'remote screen selection sends nothing to the room or the Shield driver')
eq(#stub.wol, nw, 'no wake when Wake on Select is off')
Properties['Wake on Select'] = 'On'
Bridge.lastWakeAt, Bridge.lastLaunchAt = nil, nil
ReceivedFromProxy(5002, 'DEVICE_SELECTED', {})
ReceivedFromProxy(5002, 'ON', {})
eq(#stub.wol, nw + 1, 'selecting the D-pad device wakes the Shield once, though ON and DEVICE_SELECTED both arrive')
Bridge.lastWakeAt = os.time() - WAKE_HOLD_SECS - 1
Bridge.lastLaunchAt = os.time()
ReceivedFromProxy(5002, 'ON', {})
eq(#stub.wol, nw + 1, 'no wake when the selection follows a launch a moment ago')
Bridge.lastLaunchAt = os.time() - WAKE_HOLD_SECS - 1
ReceivedFromProxy(5002, 'ON', {})
eq(#stub.wol, nw + 2, 'a selection well after the last launch wakes again')
ExecuteCommand('Wake Shield', {})
eq(#stub.wol, nw + 3, 'the Wake Shield command always wakes')
drain()
Properties['Wake on Select'] = 'Off'
-- the remote screen proxy is never a relay target
Properties['Shield Control Device'] = '780'
nd = #stub.deviceMessages
ReceivedFromProxy(5002, 'UP', {})
eq(#stub.deviceMessages, nd, 'refuses to relay to its own remote screen')
Properties['Shield Control Device'] = '4242'
-- unknown remote-screen commands are ignored
nd = #stub.deviceMessages
local npx = #stub.proxyMessages
ReceivedFromProxy(5002, 'SOMETHING_NEW', {})
eq(#stub.deviceMessages, nd, 'unknown remote-screen command is not relayed')
eq(#stub.proxyMessages, npx, 'and sends nothing back')

------------------------------------------------------------------ After Launch
Properties['Select Room Source'] = 'From touch screens'
for _, case in ipairs({
	{ 'Go to Now Playing', '<NextScreen>#nowplaying</NextScreen>' },
	{ 'Stay on list', '' },
	{ 'Switch to Remote', '' },   -- value from versions before 0.8.2
}) do
	Properties['After Launch'] = case[1]
	RoomSelects = {}
	stub.roomDevice[12] = 555
	local n = selectsSent()
	ReceivedFromProxy(5001, 'LaunchApp', { NAVID = 'navX', SEQ = '90', ROOMID = '12', ARGS = '<params><param name="id">com.netflix.ninja</param></params>' })
	eq(stub.proxyMessages[#stub.proxyMessages].params.DATA, case[2], 'After Launch = ' .. case[1] .. ': next screen')
	eq(selectsSent() - n, 1, 'After Launch = ' .. case[1] .. ': the room select is the same single one')
	drain()
end
Properties['After Launch'] = 'Go to Now Playing'
Properties['Select Room Source'] = 'Never'
RoomSelects = {}
stub.roomDevice[12] = nil
eq(ProxyIdFor(5001), 777, 'browse screen proxy id from its binding')
eq(ProxyIdFor(5002), 780, 'remote screen proxy id from its binding')

------------------------------------------------------------------ transport bar layout
ReceivedFromProxy(5001, 'GetDashboard', { NAVID = 'navD', SEQ = '95' })
local dash
for i = #stub.proxyMessages, 1, -1 do local m = stub.proxyMessages[i] if (m.command == 'SEND_EVENT' and m.params.NAME == 'DashboardChanged') then dash = m.params.EVTARGS break end end
eq(dash, '<Items>Ok Play Pause SkipFwd Menu DpadOn</Items>', 'transport bar: OK left, Menu right, D-pad toggle last')
Properties['Shield Control Device'] = '4242'
ReceivedFromProxy(5001, 'ENTER', {})
eq(stub.deviceMessages[#stub.deviceMessages].command, 'ENTER', 'transport OK relays ENTER')
ReceivedFromProxy(5001, 'MENU', {})
eq(stub.deviceMessages[#stub.deviceMessages].command, 'MENU', 'transport Menu relays MENU')

------------------------------------------------------------------ transport bar D-pad mode
local function lastDash()
	for i = #stub.proxyMessages, 1, -1 do
		local m = stub.proxyMessages[i]
		if (m.command == 'SEND_EVENT' and m.params.NAME == 'DashboardChanged') then return m.params end
	end
end
local PLAYBACK = '<Items>Ok Play Pause SkipFwd Menu DpadOn</Items>'
local DPAD = '<Items>Back Left Up Ok Down Right DpadOff</Items>'
ReceivedFromProxy(5001, 'DpadMode', { NAVID = 'navA', ROOMID = '14', SEQ = '96' })
local d = lastDash()
eq(d.EVTARGS, DPAD, 'D-pad button swaps the bar to arrows')
eq(d.NAVID, 'navA', 'only the navigator that pressed it changes')
eq(stub.proxyMessages[#stub.proxyMessages].command, 'DATA_RECEIVED', 'D-pad press is answered')
ReceivedFromProxy(5001, 'GetDashboard', { NAVID = 'navA', SEQ = '97' })
eq(lastDash().EVTARGS, DPAD, 'navigator keeps D-pad mode when it asks again')
ReceivedFromProxy(5001, 'GetDashboard', { NAVID = 'navB', SEQ = '98' })
eq(lastDash().EVTARGS, PLAYBACK, 'other navigators stay on playback')
before = #stub.deviceMessages
for _, k in ipairs({ 'LEFT', 'UP', 'DOWN', 'RIGHT', 'CANCEL' }) do ReceivedFromProxy(5001, k, { NAVID = 'navA', ROOMID = '14' }) end
eq(#stub.deviceMessages, before + 5, 'arrow and back buttons relay')
eq(stub.deviceMessages[before + 1].command, 'LEFT', 'left arrow relays LEFT')
eq(stub.deviceMessages[before + 5].command, 'CANCEL', 'back relays CANCEL')
eq(stub.deviceMessages[before + 5].device, 4242, 'arrows go to the Shield Control Device')
ReceivedFromProxy(5001, 'PlaybackMode', { NAVID = 'navA', ROOMID = '14', SEQ = '99' })
eq(lastDash().EVTARGS, PLAYBACK, 'playback button swaps back')
-- a press without a navigator id flips the whole room
ReceivedFromProxy(5001, 'DpadMode', { ROOMID = '14' })
d = lastDash()
check(d.EVTARGS == DPAD and d.NAVID == nil and d.ROOMS == '14', 'D-pad press without NAVID goes to the room')
ReceivedFromProxy(5001, 'GetDashboard', { NAVID = 'navC', SEQ = '100' })
eq(lastDash().EVTARGS, DPAD, 'room-wide D-pad mode answers any navigator')
ReceivedFromProxy(5001, 'PlaybackMode', { NAVID = 'navC', SEQ = '101' })
ReceivedFromProxy(5001, 'GetDashboard', { NAVID = 'navC', SEQ = '102' })
eq(lastDash().EVTARGS, PLAYBACK, 'a navigator can leave room-wide D-pad mode')
-- selecting the source (a broadcast) resets everyone to playback
ReceivedFromProxy(5001, 'DpadMode', { NAVID = 'navA', SEQ = '103' })
ReceivedFromProxy(5001, 'DEVICE_SELECTED', {})
drain()
ReceivedFromProxy(5001, 'GetDashboard', { NAVID = 'navA', SEQ = '104' })
eq(lastDash().EVTARGS, PLAYBACK, 'selecting the source resets D-pad mode')
ReceivedFromProxy(5001, 'DpadMode', { NAVID = 'navA', SEQ = '105' })
ReceivedFromProxy(5001, 'DESTROY_NAVIGATOR', { NAVID = 'navA' })
eq(DashMode['navA'], nil, 'closed navigator forgets its mode')

-- every button the driver asks for exists in driver.xml with an icon group
do
	local fh = assert(io.open('control4/shield_bridge/driver.xml'))
	local xml = fh:read('*a')
	fh:close()
	local dashXml = xml:match('<Dashboard>(.-)</Dashboard>')
	local transports = {}
	for t in dashXml:gmatch('<Transport>(.-)</Transport>') do
		transports[t:match('<Id>(.-)</Id>')] = t
	end
	for _, set in ipairs({ DASH_PLAYBACK, DASH_DPAD }) do
		for id in set:gmatch('%S+') do
			local t = transports[id]
			check(t ~= nil, 'transport ' .. id .. ' is defined in driver.xml')
			local icon = t and t:match('<IconId>(.-)</IconId>')
			if (icon) then
				find(xml, '<IconGroup id="' .. icon .. '">', 'icon group for ' .. id)
				find(xml, 'controller://driver/shield_bridge/icons/' .. icon .. '/' .. icon .. '_70.png', 'icon file path for ' .. id)
				local f = io.open('control4/shield_bridge/icons/' .. icon .. '/' .. icon .. '_70.png', 'rb')
				check(f ~= nil, 'icon file exists for ' .. id)
				if (f) then f:close() end
			end
		end
	end
	for path in xml:gmatch('controller://driver/([^<"]+)') do
		if (not path:find('^shield_bridge/')) then check(false, 'icon path names the installed file: ' .. path) end
	end
end

------------------------------------------------------------------ installed file name
stub.driverFileName = 'shield_bridge.c4z'
eq(DriverAsset('icons/x.png'), 'controller://driver/shield_bridge/icons/x.png', 'asset path from the canonical file name')
eq(CheckDriverFile(), true, 'canonical file name passes')
eq(Properties['Driver File'], 'shield_bridge.c4z', 'Driver File property shows the installed name')
stub.driverFileName = 'shield_bridge (1).c4z'
eq(DriverAsset('icons/x.png'), 'controller://driver/shield_bridge%20(1)/icons/x.png', 'asset path follows a renamed file')
ReceivedFromProxy(5001, 'GetRemote', { NAVID = 'navR', SEQ = '106' })
find(stub.proxyMessages[#stub.proxyMessages].params.DATA, 'controller://driver/shield_bridge%20(1)/icons/nav_up/nav_up_140.png', 'remote tab icons follow the installed name')
eq(CheckDriverFile(), false, 'other file names are flagged')
find(Properties['Driver File'], 'rename to shield_bridge.c4z', 'Driver File property says what to do')
stub.driverFileName = nil
eq(DriverAsset('icons/x.png'), 'controller://driver/shield_bridge/icons/x.png', 'asset path falls back to the canonical name')

------------------------------------------------------------------ live Now Playing (media sessions)
local function lastMedia()
	for i = #stub.proxyMessages, 1, -1 do
		local m = stub.proxyMessages[i]
		if (m.command == 'UPDATE_MEDIA_INFO') then return m.params, i end
	end
end
local function countMedia()
	local n = 0
	for _, m in ipairs(stub.proxyMessages) do if (m.command == 'UPDATE_MEDIA_INFO') then n = n + 1 end end
	return n
end
local function lastEvent(name)
	for i = #stub.proxyMessages, 1, -1 do
		local m = stub.proxyMessages[i]
		if (m.command == 'SEND_EVENT' and m.params.NAME == name) then return m.params end
	end
end
-- the bar sent to one navigator since message index `from`
local function dashFor(navId, from)
	for i = #stub.proxyMessages, (from or 1), -1 do
		local m = stub.proxyMessages[i]
		if (m.command == 'SEND_EVENT' and m.params.NAME == 'DashboardChanged' and m.params.NAVID == navId) then return m.params.EVTARGS end
	end
end
local NP_PLAYING = '{"ok":true,"active":true,"package":"com.netflix.ninja","app":"Netflix","state":"playing",' ..
	'"title":"Hide and Seek","subtitle":"Severance","artist":"","album":"","durationMs":3300000,"positionMs":1200000,' ..
	'"artKey":"ab12","art":"http://192.168.1.50:8765/api/nowplaying/art?v=ab12"}'
drain()
stub.urlRequests = {}
KillTimer('np')
Bridge.selected = {}
Bridge.lastLaunched = { title = 'Severance', subtitle = 'S2 E4', app = 'Netflix', art = 'http://192.168.1.50:8765/api/art/101',
	id = 101, package = 'com.netflix.ninja', launchedAt = os.time() - 600 }
Properties['Now Playing Refresh (s)'] = '5'
ReceivedFromProxy(5001, 'DEVICE_SELECTED', { ROOMID = '14' })
check(Timer.np ~= nil, 'selecting the source starts the Now Playing check')
check(respondTo('/api/nowplaying', 200, NP_PLAYING) ~= nil, 'asks the app what is playing straight away')
local m = lastMedia()
eq(m.TITLE, 'Hide and Seek', 'Now Playing shows the playing title')
eq(m.ALBUM, 'Severance', 'and its show')
eq(m.ARTIST, 'Netflix', 'and the app')
eq(m.IMAGEURL, C4:Base64Encode('http://192.168.1.50:8765/api/nowplaying/art?v=ab12'), 'with the artwork of what is playing')
eq(lastEvent('ProgressChanged').EVTARGS, '<length>3300</length><offset>1200</offset><label>20:00 / 55:00</label>', 'progress bar')
ReceivedFromProxy(5001, 'GetDashboard', { NAVID = 'navP', ROOMID = '14', SEQ = '700' })
eq(lastEvent('DashboardChanged').EVTARGS, '<Items>Ok Pause SkipFwd Menu DpadOn</Items>', 'playing: only Pause shows')
-- the same report again changes nothing
local before = countMedia()
FetchNowPlaying()
respondTo('/api/nowplaying', 200, NP_PLAYING)
eq(countMedia(), before, 'unchanged report sends no update')
-- paused: the bar follows, per navigator
local paused = NP_PLAYING:gsub('"state":"playing"', '"state":"paused"')
local mark = #stub.proxyMessages
FetchNowPlaying()
respondTo('/api/nowplaying', 200, paused)
eq(dashFor('navP', mark + 1), '<Items>Ok Play SkipFwd Menu DpadOn</Items>', 'paused: only Play shows, sent to that navigator')
ReceivedFromProxy(5001, 'DpadMode', { NAVID = 'navP', ROOMID = '14', SEQ = '701' })
mark = #stub.proxyMessages
FetchNowPlaying()
respondTo('/api/nowplaying', 200, NP_PLAYING)
eq(dashFor('navP', mark + 1), '<Items>Back Left Up Ok Down Right DpadOff</Items>', 'a navigator in D-pad mode keeps its arrows when play state changes')
ReceivedFromProxy(5001, 'PlaybackMode', { NAVID = 'navP', ROOMID = '14', SEQ = '702' })
-- no artwork from the app: the launched poster for the same show, else the app icon
FetchNowPlaying()
respondTo('/api/nowplaying', 200, (NP_PLAYING:gsub('"art":"[^"]*"', '"art":""')))
eq(lastMedia().IMAGEURL, C4:Base64Encode('http://192.168.1.50:8765/api/art/101'), 'same show as the launch: its poster')
local yt = '{"ok":true,"active":true,"package":"com.google.android.youtube.tv","app":"YouTube","state":"playing",' ..
	'"title":"Cat video","subtitle":"","artist":"Cats Inc","album":"","durationMs":0,"positionMs":0,"artKey":"x","art":""}'
FetchNowPlaying()
respondTo('/api/nowplaying', 200, yt)
m = lastMedia()
eq(m.TITLE, 'Cat video', 'something started with the Shield remote shows too')
eq(m.ALBUM, 'Cats Inc', 'artist fills the second line when there is no subtitle')
eq(m.IMAGEURL, C4:Base64Encode('http://192.168.1.50:8765/api/icon/com.google.android.youtube.tv'), 'no artwork: the app icon')
-- nothing playing, or no permission: back to the last launch
FetchNowPlaying()
respondTo('/api/nowplaying', 200, '{"ok":true,"active":false}')
eq(lastMedia().TITLE, 'Severance', 'nothing playing: last launch')
eq(Bridge.playState, nil, 'no play state when nothing plays')
FetchNowPlaying()
respondTo('/api/nowplaying', 200, (NP_PLAYING:gsub('"state":"playing"', '"state":"stopped"')))
eq(lastMedia().TITLE, 'Severance', 'a stopped session does not count')
FetchNowPlaying()
respondTo('/api/nowplaying', 403, '{"ok":false,"error":"notification access not granted; open the Shield Bridge app on the TV"}')
eq(lastMedia().TITLE, 'Severance', 'no notification access: last launch')
find(Bridge.nowPlayingNote or '', 'allow Notification access', 'says how to turn it on')
FetchNowPlaying()
respondTo('/api/nowplaying', 404, '{"ok":false,"error":"unknown path /api/nowplaying"}')
find(Bridge.nowPlayingNote or '', 'update the Shield Bridge app', 'older app: says to update it')
-- right after a launch, the previous app's lingering session does not override it
ReceivedFromProxy(5001, 'LaunchItem', { NAVID = 'navP', SEQ = '703', ROOMID = '14', ARGS = '<params><param name="id">101</param></params>' })
check(Timer.nplaunch1 ~= nil and Timer.nplaunch2 ~= nil, 'checks again soon after a launch')
drain()
Bridge.lastLaunched.package = 'com.netflix.ninja'
FetchNowPlaying()
respondTo('/api/nowplaying', 200, yt)
eq(lastMedia().TITLE, 'Severance', 'old app still reporting right after a launch: launched title kept')
Bridge.lastLaunched.launchedAt = os.time() - LAUNCH_SETTLE_SECS - 1
FetchNowPlaying()
respondTo('/api/nowplaying', 200, (yt:gsub('Cat video', 'Dog video')))
eq(lastMedia().TITLE, 'Dog video', 'after the settle time the live report wins')
-- the Now Playing list leads with what is playing
UpdateQueue('navP', '14')
find(lastEvent('QueueChanged').EVTARGS, '<title>Dog video</title>', 'queue shows the live title first')
-- play/pause presses get a quick re-check
KillTimer('npquick')
ReceivedFromProxy(5001, 'PAUSE', { NAVID = 'navP', ROOMID = '14' })
check(Timer.npquick ~= nil, 'pause press re-checks soon')
KillTimer('npquick')
HandleRemoteProxy('PLAY', {})
check(Timer.npquick ~= nil, 'remote screen play press re-checks soon')
-- polling follows selection across both screens
ReceivedFromProxy(5002, 'DEVICE_SELECTED', { ROOMID = '14' })
ReceivedFromProxy(5001, 'DEVICE_DESELECTED', { ROOMID = '14' })
check(Timer.np ~= nil, 'still checking while the remote screen is selected')
ReceivedFromProxy(5002, 'DEVICE_DESELECTED', {})
check(Timer.np == nil, 'stops when neither screen is selected')
stub.urlRequests = {}
ReceivedFromProxy(5001, 'GetDashboard', { NAVID = 'navQ', SEQ = '704' })
check(Timer.npview ~= nil, 'opening Now Playing while not selected checks once')
KillTimer('npview')
Properties['Now Playing Refresh (s)'] = '0'
ReceivedFromProxy(5001, 'DEVICE_SELECTED', { ROOMID = '14' })
check(Timer.np == nil, 'refresh 0: no repeating check')
ReceivedFromProxy(5001, 'DEVICE_DESELECTED', { ROOMID = '14' })
Properties['Now Playing Refresh (s)'] = '5'
stub.urlRequests = {}

------------------------------------------------------------------ Bridge Status after launches
stub.urlRequests = {}
LaunchOnShield({ package = 'com.netflix.ninja' }, nil, nil)
respondTo('/api/launch', 400, 'BAD REQUEST: Syntax error. Usage: GET /example/file.html')
find(Properties['Bridge Status'], 'Launch failed: HTTP 400: BAD REQUEST: Syntax error', 'a plain-text refusal is shown, not just the code')
LaunchOnShield({ package = 'com.netflix.ninja' }, nil, nil)
respondTo('/api/launch', 400, '{"ok":false,"message":"no watch next row 7 (list may have changed; refresh)","launched":""}')
find(Properties['Bridge Status'], 'no watch next row 7', 'the app\'s reason is shown')
LaunchOnShield({ package = 'com.netflix.ninja' }, nil, nil)
respondTo('/api/launch', 200, '{"ok":true,"message":"launched"}')
eq(Properties['Bridge Status'], 'Online', 'a successful launch clears the old failure')
stub.urlRequests = {}

------------------------------------------------------------------ live "Now playing" row on the Continue Watching list
stub.urlRequests = {}
Bridge.lastLaunched = nil
Bridge.nowPlaying = nil
ReceivedFromProxy(5001, 'GetContinue', { NAVID = 'navL', SEQ = '800', ROOMID = '14' })
respondTo('/api/continue', 200, sampleContinue)
eq(stub.proxyMessages[#stub.proxyMessages].params.SEQ ~= '800', true, 'the list waits for the now-playing answer')
respondTo('/api/nowplaying', 200, NP_PLAYING)
local listMsg = stub.proxyMessages[#stub.proxyMessages]
check(listMsg.command == 'DATA_RECEIVED' and listMsg.params.SEQ == '800', 'list sent once both answers are in')
local lx = listMsg.params.DATA
find(lx, '<List><item><title>Now playing</title><isHeader>true</isHeader></item><item><id>nowplaying</id><title>Hide and Seek</title>', 'the list leads with what is playing')
find(lx, '<subtitle>Severance \194\183 Netflix \194\183 Playing 20:00 / 55:00</subtitle>', 'with the show, app, state and position')
find(lx, '<image_list width="300" height="169">http://192.168.1.50:8765/api/nowplaying/art?v=ab12</image_list>', 'and the live thumbnail')
find(lx, '<default_action>ShowNowPlaying</default_action>', 'tapping it asks for Now Playing')
check(lx:find('<title>Continue Watching</title>', 1, true) > lx:find('<id>nowplaying</id>', 1, true), 'Continue Watching follows it')
ReceivedFromProxy(5001, 'ShowNowPlaying', { NAVID = 'navL', SEQ = '801', ARGS = '<params><param name="id">nowplaying</param></params>' })
eq(stub.proxyMessages[#stub.proxyMessages].params.DATA, '<NextScreen>#nowplaying</NextScreen>', 'Now playing row opens Now Playing')
eq(#stub.urlRequests, 0, 'and launches nothing')
-- nothing playing: no row
ReceivedFromProxy(5001, 'GetContinue', { NAVID = 'navL', SEQ = '802', ROOMID = '14' })
respondTo('/api/nowplaying', 200, IDLE)
respondTo('/api/continue', 200, sampleContinue)
lx = stub.proxyMessages[#stub.proxyMessages].params.DATA
check(lx:find('Now playing', 1, true) == nil and lx:find('<id>nowplaying</id>', 1, true) == nil, 'no row when nothing is playing')
find(lx, '<List><item><title>Continue Watching</title>', 'list starts with Continue Watching again')
-- an app without notification access: the list still loads
ReceivedFromProxy(5001, 'GetContinue', { NAVID = 'navL', SEQ = '803', ROOMID = '14' })
respondTo('/api/nowplaying', 403, '{"ok":false,"error":"notification access not granted"}')
respondTo('/api/continue', 200, sampleContinue)
find(stub.proxyMessages[#stub.proxyMessages].params.DATA, '<id>101</id>', 'list loads when what-is-playing is unavailable')
-- the Shield reports nothing, but a show was started from Control4: its poster leads the list
Bridge.lastLaunched = { title = 'Severance', subtitle = 'Netflix \194\183 S2 E4', app = 'Netflix', art = 'http://192.168.1.50:8765/api/art/101',
	id = 101, package = 'com.netflix.ninja', launchedAt = os.time() - 600 }
for _, case in ipairs({ { 200, IDLE, 'nothing playing' }, { 403, '{"ok":false,"error":"notification access not granted"}', 'no notification access' } }) do
	ReceivedFromProxy(5001, 'GetContinue', { NAVID = 'navL', SEQ = '804', ROOMID = '14' })
	respondTo('/api/nowplaying', case[1], case[2])
	respondTo('/api/continue', 200, sampleContinue)
	lx = stub.proxyMessages[#stub.proxyMessages].params.DATA
	find(lx, '<List><item><title>Last started</title><isHeader>true</isHeader></item><item><id>nowplaying</id><title>Severance</title>' ..
		'<subtitle>Netflix \194\183 S2 E4</subtitle><image_list width="300" height="169">http://192.168.1.50:8765/api/art/101</image_list>',
		case[3] .. ': the last show started leads the list, with its poster and no play state')
	check(lx:find('Now playing', 1, true) == nil, case[3] .. ': it is not called Now playing')
end
-- just launched, while the previous app's session still lingers: no state or clock from that other app
Bridge.lastLaunched.launchedAt = os.time()
ReceivedFromProxy(5001, 'GetContinue', { NAVID = 'navL', SEQ = '805', ROOMID = '14' })
respondTo('/api/nowplaying', 200, '{"ok":true,"active":true,"package":"com.google.android.youtube.tv","app":"YouTube","state":"playing",' ..
	'"title":"Cat video","subtitle":"","artist":"","album":"","durationMs":600000,"positionMs":120000,"artKey":"y","art":""}')
respondTo('/api/continue', 200, sampleContinue)
lx = stub.proxyMessages[#stub.proxyMessages].params.DATA
find(lx, '<title>Now playing</title><isHeader>true</isHeader></item><item><id>nowplaying</id><title>Severance</title><subtitle>Netflix \194\183 S2 E4</subtitle>',
	'just launched: the launched show, without the other app\'s state or position')
check(lx:find('2:00 / 10:00', 1, true) == nil and lx:find('YouTube', 1, true) == nil, 'nothing from the previous app under the launched poster')
-- a TV search, a raw link or a launch that failed is not a "last started" show
Bridge.lastLaunched, Bridge.nowPlaying = nil, nil
local function leadRow()
	ReceivedFromProxy(5001, 'GetContinue', { NAVID = 'navL', SEQ = '806', ROOMID = '14' })
	respondTo('/api/nowplaying', 200, IDLE)
	respondTo('/api/continue', 200, sampleContinue)
	return stub.proxyMessages[#stub.proxyMessages].params.DATA
end
ExecuteCommand('Search', { Query = 'the bear' })
drain()
check(leadRow():find('<id>nowplaying</id>', 1, true) == nil, 'a TV search is not listed as Last started')
ExecuteCommand('Launch URL', { URL = 'https://www.youtube.com/watch?v=abc' })
drain()
check(leadRow():find('<id>nowplaying</id>', 1, true) == nil, 'a raw link is not listed as Last started')
ReceivedFromProxy(5001, 'LaunchApp', { NAVID = 'navL', SEQ = '807', ROOMID = '14', ARGS = '<params><param name="id">com.netflix.ninja</param></params>' })
respondTo('/api/launch', 0, '', 'connection refused')
drain()
check(leadRow():find('<id>nowplaying</id>', 1, true) == nil, 'a launch that failed is not listed as Last started')
ReceivedFromProxy(5001, 'LaunchApp', { NAVID = 'navL', SEQ = '808', ROOMID = '14', ARGS = '<params><param name="id">com.netflix.ninja</param></params>' })
drain()
find(leadRow(), '<title>Last started</title><isHeader>true</isHeader></item><item><id>nowplaying</id><title>Netflix</title>', 'an app that did start is')
-- only the app refusing a link is a reason to try another target
Bridge.items = JSON.decode(sampleContinue).items
Bridge.itemsById = {}
for _, it in ipairs(Bridge.items) do Bridge.itemsById[tostring(it.id)] = it end
for _, case in ipairs({ { 401, '{"ok":false,"error":"missing or wrong api key"}', nil, 0 }, { 0, '', 'connection refused', 0 }, { 400, '{"ok":false,"message":"no app can handle it"}', nil, 1 } }) do
	stub.urlRequests = {}
	ReceivedFromProxy(5001, 'LaunchItem', { NAVID = 'navL', SEQ = '809', ROOMID = '14', ARGS = '<params><param name="id">103</param></params>' })
	respondTo('/api/launch', case[1], case[2], case[3])
	local retries = 0
	for _, r in ipairs(stub.urlRequests) do if (r.url:find('/api/launch', 1, true)) then retries = retries + 1 end end
	eq(retries, case[4], 'HTTP ' .. case[1] .. ' on a launch: ' .. case[4] .. ' retry with another target')
	if (case[1] == 401) then find(Properties['Bridge Status'], 'HTTP 401: missing or wrong api key', 'a wrong API key is reported as such') end
	drain()
end
Bridge.lastLaunched = nil
Bridge.nowPlaying = nil

------------------------------------------------------------------ the D-pad device gets the artwork too
local function remoteNotes(from)
	local out = {}
	for i = (from or 1), #stub.proxyMessages do
		local m = stub.proxyMessages[i]
		if (m.binding == 5002) then table.insert(out, m) end
	end
	return out
end
local LIVE_ART = 'http://192.168.1.50:8765/api/nowplaying/art?v=ab12'
Bridge.remoteArt = nil
Bridge.nowPlaying = nil
local mark = #stub.proxyMessages + 1
FetchNowPlaying()
respondTo('/api/nowplaying', 200, NP_PLAYING)
local notes = remoteNotes(mark)
eq(#notes, 1, 'one notification to the D-pad device')
check(notes[1].command == 'COVERART_PATH_CHANGED' and notes[1].message == 'NOTIFY' and
	notes[1].params.image_path == LIVE_ART, 'cover art path sent as a notification')
mark = #stub.proxyMessages + 1
FetchNowPlaying()
respondTo('/api/nowplaying', 200, NP_PLAYING)
UpdateMediaInfo()
eq(#remoteNotes(mark), 0, 'nothing re-sent while the picture is unchanged')
mark = #stub.proxyMessages + 1
ReceivedFromProxy(5002, 'GET_COVERART', {})
notes = remoteNotes(mark)
check(#notes == 1 and notes[1].params.image_path == LIVE_ART, 'the art is sent again when the D-pad device asks for it')
-- selecting the D-pad device shows the current picture straight away
KillTimer('np')
Bridge.selected = {}
stub.urlRequests = {}
mark = #stub.proxyMessages + 1
ReceivedFromProxy(5002, 'ON', {})
notes = remoteNotes(mark)
check(#notes == 1 and notes[1].command == 'COVERART_PATH_CHANGED' and notes[1].params.image_path == LIVE_ART,
	'selecting the D-pad device sends the current picture')
check(Timer.np ~= nil, 'and starts the Now Playing check')
ReceivedFromProxy(5002, 'OFF', {})
check(Timer.np == nil, 'which stops when it is deselected')
stub.urlRequests = {}
-- nothing playing and nothing launched: nothing to send
Bridge.lastLaunched = nil
mark = #stub.proxyMessages + 1
FetchNowPlaying()
respondTo('/api/nowplaying', 200, IDLE)
eq(#remoteNotes(mark), 0, 'no picture to send when nothing is playing')
for _, m in ipairs(stub.proxyMessages) do
	if (m.binding == 5002) then check(m.command == 'COVERART_PATH_CHANGED', 'only documented notifications go to the D-pad device (' .. tostring(m.command) .. ')') end
end

------------------------------------------------------------------ Back from either screen
before = #stub.deviceMessages
ReceivedFromProxy(5002, 'BACK', {})
ReceivedFromProxy(5001, 'BACK', {})
check(#stub.deviceMessages == before + 2 and stub.deviceMessages[before + 1].command == 'BACK' and
	stub.deviceMessages[before + 2].device == 4242, 'BACK is relayed like CANCEL')
stub.urlRequests = {}

------------------------------------------------------------------ driver.lua and driver.xml agree
do
	local fh = assert(io.open('control4/shield_bridge/driver.xml'))
	local xml = fh:read('*a')
	fh:close()
	fh = assert(io.open('control4/shield_bridge/driver.lua'))
	local lua = fh:read('*a')
	fh:close()
	local ui = xml:match('<UI .-</UI>')
	check(ui ~= nil, 'driver.xml has the UI block')
	local actions, screens = {}, {}
	for body in ui:match('<Actions>(.-)</Actions>'):gmatch('<Action>(.-)</Action>') do
		actions[body:match('<Id>(.-)</Id>')] = body:match('<Command>%s*<Name>(.-)</Name>')
	end
	for id in ui:gmatch('<Screen[^>]*>%s*<Id>(.-)</Id>') do screens[id] = true end
	local named = 0
	local function action(id, where)
		named = named + 1
		check(actions[id] ~= nil, where .. ' names action ' .. id .. ', which driver.xml defines')
		if (actions[id]) then
			check(type(RFP[actions[id]]) == 'function', 'action ' .. id .. ' sends ' .. actions[id] .. ', which the driver handles')
		end
	end
	for id in lua:gmatch('<default_action>(%w+)</default_action>') do action(id, 'driver.lua default_action') end
	for list in lua:gmatch('<actions_list>([%w ]+)</actions_list>') do
		for id in list:gmatch('%w+') do action(id, 'driver.lua actions_list') end
	end
	for id in xml:gmatch('<DefaultAction>(%w+)</DefaultAction>') do action(id, 'driver.xml DefaultAction') end
	check(named >= 12, 'the action check looked at the item actions (' .. named .. ')')
	local nexts = 0
	for id in lua:gmatch('<NextScreen>([%w#]+)</NextScreen>') do
		nexts = nexts + 1
		check(id == '#nowplaying' or screens[id], 'NextScreen ' .. id .. ' is a screen in driver.xml')
	end
	check(nexts >= 4, 'the screen check looked at the NextScreen replies (' .. nexts .. ')')
	for _, cmd in ipairs({ 'GetEpisodes', 'GetWhereToWatch', 'GetContinue', 'GetApps', 'GetRemote' }) do
		find(ui, '<Name>' .. cmd .. '</Name>', 'a screen asks for ' .. cmd)
		check(type(RFP[cmd]) == 'function', 'and the driver answers ' .. cmd)
	end
	-- setting values the Lua compares against are the ones Composer offers
	local function offered(property, value)
		local block = xml:match('<name>' .. property:gsub('%p', '%%%0') .. '</name>(.-)</property>') or ''
		find(block, '<item>' .. value .. '</item>', property .. ' offers "' .. value .. '"')
	end
	offered('Select Room Source', ROOM_SELECT_NAV)
	offered('Select Room Source', ROOM_SELECT_ALL)
	offered('Select Room Source', ROOM_SELECT_NEVER)
	offered('After Launch', 'Go to Now Playing')
	offered('After Launch', 'Stay on list')
	offered('Series In Search', 'Show episodes')
	offered('Series In Search', 'Open the show')
	find(xml:match('<name>Select Room Source</name>(.-)</property>') or '', '<default>' .. ROOM_SELECT_NAV .. '</default>', 'a new install starts on From touch screens')
	-- the episode list can be favorited: FavoriteToRoom is told which screen it came from
	local favAction = ui:match('<Id>FavoriteToRoom</Id>(.-)</Action>') or ''
	find(favAction, '<Value>screenId</Value>', 'FavoriteToRoom carries the screen id')
end

print(string.format('%d passed, %d failed', passed, failed))
if (failed > 0) then os.exit(1) end
