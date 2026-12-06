-- Tests for control4/chewbox/driver.lua. Run from the repo root:
--   lua5.1 control4/test/chewbox/test_chewbox.lua
-- Uses its own minimal fake of the Control4 runtime: HTTP posts are captured
-- and answered by the test, timers advance only when the test says so.

local ROOT = (arg and arg[0] or ""):match("^(.*)control4/test/chewbox/") or ""
local DRIVER = ROOT .. "control4/chewbox/driver.lua"
local XML = ROOT .. "control4/chewbox/driver.xml"

------------------------------------------------------------------------------
-- Fake runtime
------------------------------------------------------------------------------
local fake
local function reset()
  fake = { posts = {}, events = {}, vars = {}, props = {}, timers = {}, now = 0, nextTicket = 1, printed = {} }
  Properties = {
    ["Debug"] = "Off",
    ["IP Address"] = "192.168.1.72",
    ["API Port"] = "6555",
    ["Status Polling"] = "Every 5 seconds",
    ["When Selected"] = "Show home screen unless something is playing",
    ["When Room Turns Off"] = "Stop playback (never interrupts a recording)",
  }
  -- defaults for every key-binding property, read from driver.xml
  for name, default in io.open(XML):read("*a"):gmatch("<name>([^<]-key)</name>.-<default>([^<]*)</default>") do
    Properties[name] = default
  end
  C4 = {}
  function C4:urlPost(url, data, headers, async, cb)
    local t = fake.nextTicket
    fake.nextTicket = t + 1
    local req = data:match("^cmd=(.*)$"):gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end)
    fake.posts[#fake.posts + 1] = { url = url, req = req:gsub("^api://", ""), cb = cb, ticket = t, headers = headers }
    return t
  end
  function C4:SetTimer(ms, fn, rpt)
    local tm = { due = fake.now + ms, ms = ms, fn = fn, rpt = rpt, live = true }
    function tm:Cancel() self.live = false end
    fake.timers[#fake.timers + 1] = tm
    return tm
  end
  function C4:FireEvent(n) fake.events[#fake.events + 1] = n end
  function C4:SetVariable(n, v) fake.vars[n] = v end
  function C4:AddVariable(n, v) fake.vars[n] = v end
  function C4:UpdateProperty(n, v) fake.props[n] = v; Properties[n] = v end
  function C4:ErrorLog() end
  CB = nil
  dofile(DRIVER)
end

local function advance(ms)
  local target = fake.now + ms
  while true do
    local nextT
    for _, t in ipairs(fake.timers) do
      if t.live and t.due <= target and (not nextT or t.due < nextT.due) then nextT = t end
    end
    if not nextT then break end
    fake.now = nextT.due
    if nextT.rpt then nextT.due = nextT.due + nextT.ms else nextT.live = false end
    nextT.fn(nextT)
  end
  fake.now = target
end

-- Answer the oldest unanswered post (optionally checking its request).
local function answer(expectReq, body, code)
  for _, p in ipairs(fake.posts) do
    if not p.answered then
      if expectReq then assert(p.req == expectReq, ("expected request %q, got %q"):format(expectReq, p.req)) end
      p.answered = true
      p.cb(p.ticket, body or "", code or 200, {}, nil)
      return p
    end
  end
  error("no pending post to answer (wanted " .. tostring(expectReq) .. ")")
end

-- Answer the oldest unanswered post of this request (others stay pending).
local function answerThe(req, body, code)
  for _, p in ipairs(fake.posts) do
    if not p.answered and p.req == req then
      p.answered = true
      p.cb(p.ticket, body or "", code or 200, {}, nil)
      return p
    end
  end
  error("no pending " .. req)
end

local function unanswered()
  local out = {}
  for _, p in ipairs(fake.posts) do if not p.answered then out[#out + 1] = p.req end end
  return out
end

local function drain(body)
  while #unanswered() > 0 do answer(nil, body or "") end
end

local function sent()
  local out = {}
  for _, p in ipairs(fake.posts) do out[#out + 1] = p.req end
  return out
end

local function has(list, v)
  for _, x in ipairs(list) do if x == v then return true end end
  return false
end

------------------------------------------------------------------------------
-- Runner
------------------------------------------------------------------------------
local passed, failed = 0, 0
local function test(name, fn)
  reset()
  local ok, err = pcall(fn)
  if ok then passed = passed + 1 else failed = failed + 1; print("FAIL " .. name .. ": " .. tostring(err)) end
end
local function eq(a, b, msg)
  if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. ", got " .. tostring(a), 2) end
end

------------------------------------------------------------------------------
-- Whitelist
------------------------------------------------------------------------------
test("whitelist accepts the box's own requests", function()
  for _, r in ipairs({ "key.up", "key.enter", "key.streamrecord", "key.vol+", "key.7", "state.playback",
    "get.apps:video", "play.app:Netflix", "play.app:Paramountplus", "play.movies:1280", "play.stop" }) do
    assert(CB.Allowed(r), r)
  end
end)

test("whitelist refuses shell-shaped and unknown requests", function()
  for _, r in ipairs({ "play.app:Netflix; reboot", "play.app:", "play.app:stop", "play.app:a b",
    "play.movies:12;ls", "play.movies:abc", "key.foo", "key.up;id", "sys.shutdown", "sys.restart",
    "uptime", "mfe:jump pbb", "search.movies?x\"; rm -rf /", "keydn.up", "", ("key.up"):rep(20) }) do
    assert(not CB.Allowed(r), "should refuse: " .. r)
  end
end)

test("a refused request never reaches the network", function()
  eq(CB.Send("play.app:x|y"), false)
  eq(#fake.posts, 0)
  eq(CB.HandleCommand("Launch App", { App = "Netflix && reboot" }), false)
  eq(CB.HandleCommand("Play Library Item", { ["Item ID"] = "12 ; ls" }), false)
  eq(#fake.posts, 0)
end)

test("bad IP property is not used", function()
  Properties["IP Address"] = "1.2.3.4/evil"
  eq(CB.BaseURL(), nil)
  Properties["IP Address"] = " 192.168.1.72 "
  eq(CB.BaseURL(), "http://192.168.1.72:6555/")
end)

test("post body is form-encoded api:// request", function()
  CB.Send("key.vol+")
  eq(fake.posts[1].url, "http://192.168.1.72:6555/")
  eq(fake.posts[1].req, "key.vol+")
  eq(fake.posts[1].headers["Content-Type"], "application/x-www-form-urlencoded")
end)

------------------------------------------------------------------------------
-- Keys
------------------------------------------------------------------------------
test("d-pad and transport map to box keys", function()
  local map = { UP = "key.up", DOWN = "key.down", LEFT = "key.left", RIGHT = "key.right",
    ENTER = "key.enter", CANCEL = "key.exit", MENU = "key.menu", STOP = "key.stop",
    SKIP_FWD = "key.comskip", SKIP_REV = "key.comskipback", SCAN_FWD = "key.forward",
    SCAN_REV = "key.backward", PAGE_UP = "key.pgup", PAGE_DOWN = "key.pgdn", NUMBER_4 = "key.4" }
  for cmd, req in pairs(map) do
    reset()
    ReceivedFromProxy(5002, cmd, {})
    eq(fake.posts[1] and fake.posts[1].req, req, cmd)
  end
end)

test("proxy commands on other bindings are ignored", function()
  ReceivedFromProxy(6001, "UP", {})
  eq(#fake.posts, 0)
end)

test("keys go out one at a time, in order", function()
  for _, c in ipairs({ "DOWN", "DOWN", "RIGHT", "ENTER" }) do ReceivedFromProxy(5002, c, {}) end
  eq(#unanswered(), 1, "only one in flight")
  answer("key.down"); answer("key.down"); answer("key.right"); answer("key.enter")
  eq(#unanswered(), 0)
end)

test("a timed-out key does not block the queue", function()
  ReceivedFromProxy(5002, "UP", {})
  ReceivedFromProxy(5002, "DOWN", {})
  advance(6000)
  local u = unanswered()
  eq(u[#u], "key.down")
end)

test("queue is bounded", function()
  for _ = 1, 40 do ReceivedFromProxy(5002, "DOWN", {}) end
  assert(CB.QueueLength() <= 17, "queue " .. CB.QueueLength())
end)

test("Record key uses the Playing binding while an app is open", function()
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is active (App open: Netflix)"))
  ReceivedFromProxy(5002, "RECORD", {})
  eq(fake.posts[1].req, "key.streamrecord")
end)

test("key bindings follow the property, separately per mode", function()
  Properties["Playing: Record key"] = "Time Save"
  Properties["Menus: Record key"] = "No action"
  ReceivedFromProxy(5002, "RECORD", {})          -- unknown state = menus
  eq(#fake.posts, 0)
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is active (MFE)"))
  ReceivedFromProxy(5002, "RECORD", {})
  eq(fake.posts[1].req, "key.timesave")
end)

test("colored buttons and channel keys are bindable", function()
  ReceivedFromProxy(5002, "PROGRAM_A", {})        -- Red, menus default: Exit App
  answer("key.appexit")
  ReceivedFromProxy(5002, "PULSE_CH_UP", {})      -- menus default: Page Up
  answer("key.pgup")
end)

test("holding an arrow repeats until released, without piling up", function()
  ReceivedFromProxy(5002, "START_DOWN", {})
  answer("key.down")
  advance(450 + 220)
  eq(#fake.posts, 2, "first repeat")
  answer("key.down")
  advance(220)
  eq(#fake.posts, 3, "second repeat")
  -- an unanswered repeat must stop further sends
  local before = #fake.posts
  advance(220 * 5)
  eq(#fake.posts, before, "no pile-up while one is in flight")
  drain()
  ReceivedFromProxy(5002, "STOP_DOWN", {})
  local after = #fake.posts
  advance(5000)
  eq(#fake.posts, after, "stopped after release")
end)

test("a lost STOP_ ends the repeat by itself", function()
  ReceivedFromProxy(5002, "START_UP", {})
  for _ = 1, 60 do advance(220); drain() end
  eq(CB.Holding(), nil)
end)

test("ramp start/stop for non-repeating keys does not double-press", function()
  ReceivedFromProxy(5002, "START_RECORD", {})
  ReceivedFromProxy(5002, "STOP_RECORD", {})
  eq(#fake.posts, 0)
end)

test("PLAY does not toggle MythTV out of playing", function()
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is active (MFE)"))
  ReceivedFromProxy(5002, "PLAY", {})
  eq(#fake.posts, 0)
  ReceivedFromProxy(5002, "PAUSE", {})
  eq(fake.posts[1].req, "key.pause")
  ReceivedFromProxy(5002, "PAUSE", {})            -- now believed paused
  eq(#fake.posts, 1)
end)

test("Stop pauses in a streaming app, stops in MythTV", function()
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is active (App open: Netflix)"))
  ReceivedFromProxy(5002, "STOP", {}); answer("key.pause")
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is active (MFE)"))
  ReceivedFromProxy(5002, "STOP", {}); answer("key.stop")
  CB.ApplyStatus(CB.ParsePlayback("Playback is stopped"))
  eq(#unanswered(), 0, "room is off: the home screen is not pulled in front")
  ReceivedFromProxy(5002, "STOP", {}); answer("key.stop")
end)

test("PLAY/PAUSE always send in streaming apps", function()
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is active (App open: Hulu)"))
  ReceivedFromProxy(5002, "PLAY", {}); answer("key.play")
  ReceivedFromProxy(5002, "PLAY", {}); answer("key.play")
end)

------------------------------------------------------------------------------
-- Status parsing and events
------------------------------------------------------------------------------
test("parse playback lines", function()
  local r = CB.ParsePlayback("Video Playback is paused (MFE)\n")
  eq(r.playback, "paused"); eq(r.engine, "MFE")
  r = CB.ParsePlayback("Video Playback is active (App open: Netflix)")
  eq(r.playback, "app"); eq(r.app, "Netflix"); eq(r.recording, false)
  -- an app that records is behind MythTV (the box's line, seen on the box): no app in front
  r = CB.ParsePlayback("Video Playback is stopped (App open: Netflix:0, App Recording: Netflix:0)")
  eq(r.app, ""); eq(r.engine, ""); eq(r.recording, true); eq(r.recApp, "Netflix"); eq(r.playback, "stopped")
  r = CB.ParsePlayback("Video Playback is stopped (MFE)")      -- MythTV at one of its screens
  eq(r.playback, "stopped"); eq(r.engine, "MFE"); eq(r.app, "")
  r = CB.ParsePlayback("Video Playback is stopped (App Recording: Max)")
  eq(r.app, ""); eq(r.recording, true); eq(r.playback, "stopped")
  r = CB.ParsePlayback("Music Playback is active (playing: Album/Song.mp3)")
  eq(r.engine, "music"); eq(r.playback, "playing")
  r = CB.ParsePlayback("Playback is stopped")
  eq(r.playback, "stopped")
  eq(CB.ParsePlayback("garbage").playback, "unknown")
end)

test("events fire on changes, not on the first reading", function()
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is active (MFE)"))
  eq(#fake.events, 0)
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is paused (MFE)"))
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is active (MFE)"))
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is stopped (MFE)"))
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is active (App open: Netflix)"))
  -- the recording starts: the box puts MythTV in front, the app records behind it
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is stopped (App open: Netflix, App Recording: Netflix)"))
  -- its timer ends: the box closes the app (the line seen on the box then)
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is stopped (MFE)"))
  CB.ApplyStatus(CB.ParsePlayback("Playback is stopped"))
  local want = { "Playback Paused", "Playback Started", "Playback Stopped", "App Opened",
    "App Closed", "Recording Started", "Recording Stopped" }
  eq(table.concat(fake.events, ","), table.concat(want, ","))
  eq(fake.vars.CURRENT_APP, "")
  eq(fake.vars.RECORDING, "0")
end)

test("online/offline with a failure streak", function()
  CB.PollOnce(); answer("state.playback", "Playback is stopped")
  eq(fake.vars.ONLINE, "1")
  for _ = 1, 3 do CB.PollOnce(); answer("state.playback", "", 0) end
  eq(fake.vars.ONLINE, "0")
  assert(fake.props.Status:find("Offline"), fake.props.Status)
  CB.PollOnce(); answer("state.playback", "Playback is stopped")
  eq(table.concat(fake.events, ","), "Chew Box Offline,Chew Box Online")
end)

test("poll does not stack while one is in flight", function()
  CB.PollOnce(); CB.PollOnce(); CB.PollOnce()
  eq(#fake.posts, 1)
end)

test("polling runs on the property interval, slower when the room is off", function()
  OnDriverLateInit()
  drain("Playback is stopped")
  local base = #fake.posts
  advance(29000)
  eq(#fake.posts, base, "room off: no poll before 30 s")
  advance(1000)
  eq(#fake.posts, base + 1)
  drain("Playback is stopped")
  ReceivedFromProxy(5002, "ON", {})
  drain("Playback is stopped")
  local on = #fake.posts
  advance(5000)
  eq(#fake.posts, on + 1, "room on: 5 s poll")
end)

------------------------------------------------------------------------------
-- Power
------------------------------------------------------------------------------
test("ON asks the box first, then shows home when nothing is playing", function()
  ReceivedFromProxy(5002, "ON", {})
  eq(fake.vars.POWER_STATE, "1")
  eq(fake.events[1], "Power On")
  assert(not has(sent(), "key.home"), "no Home before the box has answered")
  answer("state.playback", "Playback is stopped")
  assert(has(sent(), "key.home"))
end)

test("ON with stale 'stopped' does not send Home over something playing", function()
  CB.ApplyStatus(CB.ParsePlayback("Playback is stopped"))
  ReceivedFromProxy(5002, "ON", {})
  answer("state.playback", "Video Playback is active (MFE)")
  drain()
  assert(not has(sent(), "key.home"))
end)

test("ON sends no Home when the box does not answer or is recording", function()
  ReceivedFromProxy(5002, "ON", {})
  answer("state.playback", "", 500)
  drain()
  assert(not has(sent(), "key.home"))
  reset()
  ReceivedFromProxy(5002, "ON", {})
  answer("state.playback", "Video Playback is stopped (App open: Hulu:0, App Recording: Hulu:0)")
  drain()
  assert(not has(sent(), "key.home"))
end)

test("ON leaves a playing app alone", function()
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is active (App open: Netflix)"))
  ReceivedFromProxy(5002, "ON", {})
  assert(not has(sent(), "key.home"))
end)

test("ON with Do nothing sends no key", function()
  Properties["When Selected"] = "Do nothing"
  ReceivedFromProxy(5002, "ON", {})
  assert(not has(sent(), "key.home"))
end)

test("OFF closes a streaming app", function()
  ReceivedFromProxy(5002, "ON", {}); drain()
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is active (App open: Netflix)"))
  ReceivedFromProxy(5002, "OFF", {})
  assert(has(unanswered(), "play.stop"))
  eq(fake.events[#fake.events], "Power Off")
end)

test("OFF stops MythTV playback with the stop key", function()
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is active (MFE)"))
  ReceivedFromProxy(5002, "OFF", {})
  assert(has(sent(), "key.stop"))
  assert(not has(sent(), "play.stop"))
end)

test("OFF never interrupts a recording", function()
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is stopped (App open: Hulu, App Recording: Hulu)"))
  ReceivedFromProxy(5002, "OFF", {})
  eq(#fake.posts, 0)
end)

test("OFF with Leave as is sends nothing", function()
  Properties["When Room Turns Off"] = "Leave Chew Box as is"
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is active (App open: Netflix)"))
  ReceivedFromProxy(5002, "OFF", {})
  eq(#fake.posts, 0)
end)

------------------------------------------------------------------------------
-- Commands
------------------------------------------------------------------------------
test("app list parse and Launch App", function()
  local apps = CB.ParseApps('[{"type":"video","name":"Netflix","logofile":"n.png"},'
    .. '{"type":"video","name":"Hulu","logofile":""},{"type":"video","name":"bad;name","logofile":""},'
    .. '{"type":"video","name":"Netflix","logofile":""}]')
  eq(table.concat(apps, ","), "Hulu,Netflix")
  CB.RefreshApps(); answer("get.apps:video", '{"name":"ModulusStreamApps","streaming_apps": [{"type":"video","name":"Max"},{"type":"video","name":"AppleTV"}]}')
  eq(table.concat(GetCommandParamList("Launch App", "App"), ","), "AppleTV,Max")
  eq(fake.props["Installed Apps"], "AppleTV, Max")
  ExecuteCommand("Launch App", { App = "Max" })
  answer("play.app:Max")
  eq(CB.S.app, "", "state comes from the box, not from a guess")
  advance(4000)
  answer("state.playback", "Video Playback is active (App open: Max:0)")
  eq(fake.vars.CURRENT_APP, "Max")
end)

test("when the box lists no apps, Launch App offers the standard list", function()
  CB.S.apps, CB.S.appsFallback = {}, false
  CB.RefreshApps(); answer("get.apps:video", '{"manifest_version":"1.0","name":"ModulusStreamApps","streaming_apps": []}')
  eq(table.concat(CB.S.apps, ","), "Amazon,AppleTV,Disney,Hulu,Max,Netflix,Paramount,YouTube,YouTubeTV")
  eq(fake.props["Installed Apps"]:find("listed none", 1, true) ~= nil, true, "the property says the box listed none")
  -- the list stands in, and Composer opening it asks the box again
  eq(#GetCommandParamList("Launch App", "App"), 9)
  answer("get.apps:video", '{"name":"ModulusStreamApps","streaming_apps": [{"type":"video","name":"Netflix"}]}')
  eq(table.concat(CB.S.apps, ","), "Netflix")
  eq(fake.props["Installed Apps"], "Netflix")
  -- a real list is kept when a later answer is empty or the box is away
  CB.RefreshApps(); answer("get.apps:video", '{"name":"ModulusStreamApps","streaming_apps": []}')
  eq(table.concat(CB.S.apps, ","), "Netflix")
  ExecuteCommand("Launch App", { App = "Paramount" }); answer("play.app:Paramount")
end)

test("app names are sent the way the box's launcher finds them", function()
  eq(CB.LaunchName("Disneyplus"), "Disney")
  eq(CB.LaunchName("Paramountplus"), "Paramount")
  eq(CB.LaunchName("ESPNplus"), "ESPN")
  eq(CB.LaunchName("YouTube TV"), "YouTubeTV")
  eq(CB.LaunchName("Netflix"), "Netflix")
  eq(CB.LaunchName("PlayStation Vue"), "PSVue"); eq(CB.LaunchName("SUNDANCE NOW"), "Sundance")
  eq(CB.LaunchName("Plus"), "Plus")
  eq(CB.LaunchName("bad;name"), nil)
  local apps = CB.ParseApps('{"type":"video","name":"YouTube TV"},{"type":"video","name":"Disneyplus"},'
    .. '{"type":"video","name":" "},{"type":"video","name":"a;b"}')
  eq(table.concat(apps, ","), "Disneyplus,YouTube TV")
  ExecuteCommand("Launch App", { App = "YouTube TV" }); answer("play.app:YouTubeTV")
  ExecuteCommand("Launch App", { App = "Disneyplus" }); answer("play.app:Disney")
end)

test("a launch that never answers does not hold up the keys or count as offline", function()
  CB.ApplyStatus(CB.ParsePlayback("Playback is stopped"))
  ExecuteCommand("Launch App", { App = "Netflix" })
  ReceivedFromProxy(5002, "UP", {})
  eq(#unanswered(), 1, "key waits behind the launch")
  advance(500)
  assert(has(unanswered(), "key.up"), "key released after the short wait")
  for _ = 1, 5 do ExecuteCommand("Launch App", { App = "Netflix" }); advance(600) end
  assert(fake.vars.ONLINE ~= "0")
end)

test("the DVR button arrives as PVR", function()
  Properties["Menus: DVR key"] = "MythTV Recordings"
  ReceivedFromProxy(5002, "PVR", {}); answer("/home/mythtv/chewbox/bin/chewbox-ctl.sh mythtv", "mythtv=ok"); answer("jump.dvr.recorded")
end)

test("START_x plus plain x for one tap is one key", function()
  ReceivedFromProxy(5002, "START_UP", {}); ReceivedFromProxy(5002, "UP", {}); ReceivedFromProxy(5002, "STOP_UP", {})
  drain()
  local n = 0
  for _, r in ipairs(sent()) do if r == "key.up" then n = n + 1 end end
  eq(n, 1)
  reset()
  ReceivedFromProxy(5002, "DOWN", {}); ReceivedFromProxy(5002, "START_DOWN", {}); ReceivedFromProxy(5002, "STOP_DOWN", {})
  drain()
  n = 0
  for _, r in ipairs(sent()) do if r == "key.down" then n = n + 1 end end
  eq(n, 1)
  reset()
  ReceivedFromProxy(5002, "UP", {}); drain(); advance(400)
  ReceivedFromProxy(5002, "UP", {}); drain()
  n = 0
  for _, r in ipairs(sent()) do if r == "key.up" then n = n + 1 end end
  eq(n, 2, "two separate taps stay two")
end)

test("Pause and Play from the remote fire events and update variables", function()
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is active (MFE)"))
  ReceivedFromProxy(5002, "PAUSE", {}); answer("key.pause")
  ReceivedFromProxy(5002, "PAUSE", {})
  eq(#unanswered(), 0, "second Pause is not sent: it would resume")
  advance(600); answer("state.playback", "Video Playback is paused (MFE)")
  eq(fake.vars.PLAYBACK_STATE, "paused")
  eq(fake.events[#fake.events], "Playback Paused")
  ReceivedFromProxy(5002, "PLAY", {}); answer("key.play")
  advance(600); answer("state.playback", "Video Playback is active (MFE)")
  eq(fake.events[#fake.events], "Playback Started")
end)

test("a status line with no state word keeps the last state", function()
  CB.ApplyStatus(CB.ParsePlayback("Playback is stopped"))
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is active (MAV)"))
  eq(fake.events[#fake.events], "Playback Started")
  local n = #fake.events
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is "))
  eq(CB.S.playback, "playing"); eq(#fake.events, n)
  assert(CB.InPlaybackMode())
end)

test("a blank status line does not close the app or stop the recording", function()
  CB.ApplyStatus(CB.ParsePlayback("Playback is stopped"))
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is active (App open: Hulu:0)"))
  local n = #fake.events
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is "))
  eq(#fake.events, n); eq(CB.S.app, "Hulu")
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is stopped (App open: Hulu:0, App Recording: Hulu:0)"))
  n = #fake.events
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is "))
  eq(#fake.events, n); eq(CB.S.recording, true)
end)

test("the home screen comes back in front only after a video ends in a room that is on", function()
  ReceivedFromProxy(5002, "ON", {}); drain("Video Playback is active (MFE)")
  CB.ApplyStatus(CB.ParsePlayback("Playback is stopped"))
  answer("/home/mythtv/chewbox/bin/chewbox-ctl.sh front", "front=ok")
  CB.ApplyStatus(CB.ParsePlayback("Music Playback is active (playing: a/b.mp3)"))
  CB.ApplyStatus(CB.ParsePlayback("Playback is stopped"))
  eq(#unanswered(), 0, "music ending leaves the screen alone")
end)

test("a status answer already on its way does not undo a Pause", function()
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is active (MFE)"))
  CB.PollOnce()
  ReceivedFromProxy(5002, "PAUSE", {})
  answer("state.playback", "Video Playback is active (MFE)")      -- asked before the Pause
  answer("key.pause")
  ReceivedFromProxy(5002, "PLAY", {})
  assert(has(unanswered(), "key.play"), "Play after Pause is sent")
end)

test("a Play that failed is not remembered as done", function()
  Properties["Status Polling"] = "Off"
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is paused (MFE)"))
  ReceivedFromProxy(5002, "PLAY", {}); answer("key.play", "", 500)
  ReceivedFromProxy(5002, "PLAY", {}); answer("key.play")
end)

test("app names lose the box's ':0' window suffix", function()
  local r = CB.ParsePlayback("Video Playback is active (App open: Netflix:0, App Recording: Netflix:0)")
  eq(r.app, "Netflix"); eq(r.recApp, "Netflix"); eq(r.playback, "app")
end)

test("the helper status is re-read so the upscaler stays in step with the screen", function()
  CB.ApplyStatus(CB.ParsePlayback("Playback is stopped"))
  for _ = 1, 6 do CB.PollOnce(); answer("state.playback", "Playback is stopped") end
  answer("/home/mythtv/chewbox/bin/chewbox-ctl.sh status", "upscale=on\n")
  eq(fake.props["Upscaler"], "On")
end)

test("programming commands", function()
  ExecuteCommand("Play Library Item", { ["Item ID"] = " 1280 " })
  answer("state.playback", "Playback is stopped")
  answer("/home/mythtv/chewbox/bin/chewbox-ctl.sh rec", "")      -- the helper is asked first: none here
  answer("play.movies:1280")
  ExecuteCommand("Go Home", {}); answer("key.home")
  ExecuteCommand("Stop Playback", {})
  answer("state.playback", "Playback is stopped"); answer("play.stop")
  ExecuteCommand("Stream Record", {}); answer("key.streamrecord")
  ExecuteCommand("Run Action", { Action = "Web Browser" }); answer("jump.browseweb")
  ExecuteCommand("Restart MythTV Frontend", {}); answer("sys.restart.MFE")
end)

test("actions tab", function()
  ExecuteCommand("LUA_ACTION", { ACTION = "TEST_CONNECTION" })
  answer("sys.svrversion", "7.7.5\n")
  eq(fake.props["Chew Box API Version"], "7.7.5")
end)

test("legacy ReceivedAsync delivery also completes a request", function()
  local got
  CB.Post("state.playback", function(ok, body) got = { ok, body } end)
  local p = fake.posts[1]
  p.answered = true
  ReceivedAsync(p.ticket, "Playback is stopped", 200, {}, nil)
  eq(got[1], true); eq(got[2], "Playback is stopped")
  p.cb(p.ticket, "again", 200, {}, nil)            -- a second delivery is ignored
  eq(got[2], "Playback is stopped")
end)

test("debug auto-turns off", function()
  Properties["Debug"] = "Print"
  OnPropertyChanged("Debug")
  advance(2 * 60 * 60 * 1000)
  eq(Properties["Debug"], "Off")
end)

------------------------------------------------------------------------------
-- Upscaler (chewbox-ctl.sh on the box)
------------------------------------------------------------------------------
local function rawBody(p) return p.req end   -- fake decodes the whole cmd= value

test("Set Upscaler sends the fixed helper command and shows the result", function()
  ExecuteCommand("Set Upscaler", { Mode = "On" })
  eq(rawBody(fake.posts[1]), "/home/mythtv/chewbox/bin/chewbox-ctl.sh upscale on")
  answer(nil, "version=1.1.0\nupscale=on\nperf=off\nthumbs=0\n")
  eq(fake.props.Upscaler, "On")
  eq(fake.vars.UPSCALER, "1")
  ExecuteCommand("Set Upscaler", { Mode = "Toggle" })
  eq(rawBody(fake.posts[2]), "/home/mythtv/chewbox/bin/chewbox-ctl.sh upscale toggle")
  answer(nil, "upscale=off\n")
  eq(fake.props.Upscaler, "Off")
end)

test("Toggle Upscaler is a bindable key action", function()
  Properties["Menus: Blue key"] = "Toggle Upscaler"
  ReceivedFromProxy(5002, "PROGRAM_D", {})
  eq(rawBody(fake.posts[1]), "/home/mythtv/chewbox/bin/chewbox-ctl.sh upscale toggle")
end)

test("helper not installed shows a hint, other modes refused", function()
  CB.Post("ctl:status"); answer(nil, "bash: /home/mythtv/chewbox/bin/chewbox-ctl.sh: No such file or directory\n")
  assert(fake.props.Upscaler:find("install"), fake.props.Upscaler)
  eq(CB.SetUpscaler("max; reboot"), false)
  eq(CB.Allowed("ctl:perf on"), false)
  eq(CB.Allowed("ctl:upscale on; reboot"), false)
end)

test("late init reads the upscaler state", function()
  OnDriverLateInit()
  assert(has(sent(), "/home/mythtv/chewbox/bin/chewbox-ctl.sh status"))
end)

------------------------------------------------------------------------------
-- 1.4.0: the box as the simulation showed it
------------------------------------------------------------------------------
local CTL = "/home/mythtv/chewbox/bin/chewbox-ctl.sh "
local REAL_APPS = '{\n"manifest_version":"1.0",\n"name":"ModulusStreamApps",\n"itemcount":"3",\n'
  .. '"streaming_apps": [{"type":"video","name":"AT&T TV NOW","logofile":"AT&T TV Now."},'
  .. '{"type":"video","name":"Netflix","logofile":"Netflix."},{"type":"video","name":"Disneyplus","logofile":"Disney+."}]}'

test("the app list leaves out the manifest's own name and keeps AT&T", function()
  eq(table.concat(CB.ParseApps(REAL_APPS), ","), "AT&T TV NOW,Disneyplus,Netflix")
  eq(CB.LaunchName("AT&T TV NOW"), "ATT")
  ExecuteCommand("Launch App", { App = "AT&T TV NOW" }); answer("play.app:ATT")
  eq(CB.Allowed("play.app:AT&T"), false, "the & itself never reaches the box")
end)

test("the helper's process list decides recording, not the status line", function()
  CB.ApplyStatus(CB.ParsePlayback("Playback is stopped"))
  CB.Post("ctl:status"); answer(CTL .. "status", "version=1.4.0\nupscale=off\nrecording=\n")
  eq(CB.S.recByHelper, true); eq(CB.S.recording, false)
  -- the box's line keeps "App Recording" after the recording ended: ignored
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is stopped (App open: Netflix:0, App Recording: Netflix:0)"))
  eq(CB.S.recording, false); eq(CB.S.app, "")
  local quietEvents = #fake.events
  -- a poll with an app open also asks the helper
  CB.PollOnce(); answer("state.playback", "Video Playback is active (App open: Netflix:0)")
  answer(CTL .. "rec", "rec=Netflix:0|5|60m|Show S01E02\nrecording=Netflix:0\n")
  eq(CB.S.recording, true); eq(CB.S.recApp, "Netflix"); eq(fake.vars.RECORDING, "1"); eq(fake.vars.RECORDING_APP, "Netflix")
  -- (the line is applied with the helper's answer, after it)
  eq(fake.events[#fake.events - 1], "Recording Started"); eq(fake.events[#fake.events], "App Opened")
  assert(fake.props.Status:find("recording Netflix"), fake.props.Status)
  -- two apps open: the line names only the last one and drops the recording; the helper still has it
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is active (App open: Hulu:0)"))
  eq(CB.S.recording, true, "no false Recording Stopped")
  assert(#fake.events == quietEvents + 3, "only Recording Started, App Opened (Netflix), App Opened (Hulu) so far")
  -- recorder gone (timer ended) while the app window stays
  CB.Post("ctl:rec"); answer(CTL .. "rec", "recording=\n")
  eq(CB.S.recording, false); eq(fake.events[#fake.events], "Recording Stopped")
end)

test("the first helper answer after start-up fires no event", function()
  CB.Post("ctl:status"); answer(CTL .. "status", "upscale=off\nrecording=Hulu:1\n")
  eq(CB.S.recording, true); eq(CB.S.recApp, "Hulu"); eq(#fake.events, 0)
end)

test("no app is opened while a stream recording runs", function()
  CB.Post("ctl:status"); answer(CTL .. "status", "recording=Netflix:0\n")
  ExecuteCommand("Launch App", { App = "Hulu" })
  answer(CTL .. "rec", "recording=Netflix:0\n")                    -- asks fresh first
  eq(#unanswered(), 0, "play.app not sent")
  eq(fake.events[#fake.events], "Refused While Recording")
  ExecuteCommand("Launch App", { App = "Hulu" })
  answer(CTL .. "rec", "recording=\n")                             -- ended meanwhile
  answer(CTL .. "player stop", "stop=none\n")                      -- the Chew Box player first
  answer("play.app:Hulu")
end)

test("a library item while an app is open plays at once (the box's player closes the app)", function()
  ExecuteCommand("Play Library Item", { ["Item ID"] = "12" })
  answer("state.playback", "Video Playback is active (App open: Netflix:0)")
  answer(CTL .. "rec", "")
  answer("play.movies:12")
end)

test("no library item and no Stop Playback while a stream recording runs", function()
  CB.Post("ctl:status"); answer(CTL .. "status", "recording=Netflix:0\n")
  ExecuteCommand("Play Library Item", { ["Item ID"] = "12" })
  answer("state.playback", "Video Playback is stopped (App open: Netflix:0, App Recording: Netflix:0)")
  answer(CTL .. "rec", "recording=Netflix:0\n")
  eq(#unanswered(), 0, "nothing played")
  eq(fake.events[#fake.events], "Refused While Recording")
  ExecuteCommand("Stop Playback", {})
  answer("state.playback", "Video Playback is stopped (App open: Netflix:0, App Recording: Netflix:0)")
  answer(CTL .. "rec", "recording=Netflix:0\n")
  eq(#unanswered(), 0, "app not closed")
  -- a recorder whose app window was closed still counts (the helper sees it)
  ExecuteCommand("Stop Playback", {})
  answer("state.playback", "Playback is stopped")
  answer(CTL .. "rec", "recording=Netflix:0\n")
  eq(#unanswered(), 0)
  -- once it has ended
  ExecuteCommand("Stop Playback", {})
  answer("state.playback", "Playback is stopped")
  answer(CTL .. "rec", "recording=\n")
  answer(CTL .. "player stop", "stop=none\n")
  answer("play.stop")
end)

test("room off asks the helper before closing an app", function()
  ReceivedFromProxy(5002, "ON", {}); drain("Playback is stopped")
  CB.Post("ctl:status"); answer(CTL .. "status", "recording=Netflix:0\n")
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is stopped (App open: Netflix:0, App Recording: Netflix:0)"))
  ReceivedFromProxy(5002, "OFF", {})
  -- the recording's timer ended, but its app is still open behind MythTV: it may close
  answer(CTL .. "rec", "recording=\nappopen=1\nfront=mythtv\n")
  answer("play.stop")
  reset()
  -- recording behind MythTV: leave it
  ReceivedFromProxy(5002, "ON", {}); drain("Playback is stopped")
  CB.Post("ctl:status"); answer(CTL .. "status", "recording=Netflix:0\n")
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is stopped (App open: Netflix:0, App Recording: Netflix:0)"))
  ReceivedFromProxy(5002, "OFF", {})
  answer(CTL .. "rec", "recording=Netflix:0\nappopen=1\nfront=mythtv\n")
  eq(#unanswered(), 0)
  -- the box closed the app at the timer: nothing to close
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is stopped (MFE)"))
  ReceivedFromProxy(5002, "ON", {}); drain("Video Playback is stopped (MFE)")
  ReceivedFromProxy(5002, "OFF", {})
  answer(CTL .. "rec", "recording=\nappopen=0\nfront=mythtv\n")
  eq(#unanswered(), 0)
  reset()
  ReceivedFromProxy(5002, "ON", {}); drain("Playback is stopped")
  CB.Post("ctl:status"); answer(CTL .. "status", "recording=\n")
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is active (App open: Netflix:0)"))
  ReceivedFromProxy(5002, "OFF", {})
  answer(CTL .. "rec", "recording=Netflix:0\n")    -- started just now: leave it
  eq(#unanswered(), 0)
  reset()
  CB.Post("ctl:status"); answer(CTL .. "status", "recording=\n")
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is active (App open: Netflix:0)"))
  ReceivedFromProxy(5002, "OFF", {})
  ReceivedFromProxy(5002, "ON", {})                  -- back on before the box answered
  answer(CTL .. "rec", "recording=\n")
  assert(not has(sent(), "play.stop"), "room is on again: nothing closed")
end)

test("in an app the key after Left/Right waits for the box's own Alt+arrow", function()
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is active (App open: YouTube:0)"))
  ReceivedFromProxy(5002, "LEFT", {}); ReceivedFromProxy(5002, "NUMBER_6", {})
  answer("key.left")
  eq(#unanswered(), 0, "key.6 held back")
  advance(499); eq(#unanswered(), 0)
  advance(1); answer("key.6")
  -- outside apps there is no wait
  reset()
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is active (MFE)"))
  ReceivedFromProxy(5002, "LEFT", {}); ReceivedFromProxy(5002, "NUMBER_6", {})
  answer("key.left"); answer("key.6")
end)

test("in an app a held Left, Scan or Page Up is one press (the box acts on each)", function()
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is active (App open: YouTube:0)"))
  for _, k in ipairs({ "LEFT", "SCAN_FWD", "PAGE_UP" }) do
    ReceivedFromProxy(5002, "START_" .. k, {}); ReceivedFromProxy(5002, k, {})
    drain(); advance(3000); drain()
    ReceivedFromProxy(5002, "STOP_" .. k, {})
  end
  local n = 0
  for _, r in ipairs(sent()) do if r ~= "state.playback" then n = n + 1 end end
  eq(n, 3, "one key each")
  -- Up/Down still repeat in apps, and Left repeats in menus
  reset()
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is active (App open: YouTube:0)"))
  ReceivedFromProxy(5002, "START_DOWN", {}); drain(); advance(450 + 220); drain()
  ReceivedFromProxy(5002, "STOP_DOWN", {})
  assert(#sent() >= 2, "Down repeats in an app")
  reset()
  ReceivedFromProxy(5002, "START_LEFT", {}); drain(); advance(450 + 220); drain()
  ReceivedFromProxy(5002, "STOP_LEFT", {})
  assert(#sent() >= 2, "Left repeats in menus")
end)

test("while the app in front records, keys that would act on the recording are not sent", function()
  CB.Post("ctl:status"); answer(CTL .. "status", "recording=Netflix:0\n")
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is stopped (App open: Netflix:0, App Recording: Netflix:0)"))
  -- the box hides a recording app behind MythTV; this one was brought back in front
  CB.Post("ctl:rec"); answer(CTL .. "rec", "recording=Netflix:0\nappopen=1\nfront=app\n")
  for _, k in ipairs({ "LEFT", "START_RIGHT", "SCAN_FWD", "PAGE_UP", "PLAY", "PAUSE", "STOP", "PLAYPAUSE" }) do
    ReceivedFromProxy(5002, k, {})
  end
  ReceivedFromProxy(5002, "STOP_RIGHT", {})
  eq(#unanswered(), 0, "none sent")
  ReceivedFromProxy(5002, "DOWN", {}); answer("key.down")
  ReceivedFromProxy(5002, "ENTER", {}); answer("key.enter")
  -- MythTV in front again: it gets every key
  CB.Post("ctl:rec"); answer(CTL .. "rec", "recording=Netflix:0\nappopen=1\nfront=mythtv\n")
  ReceivedFromProxy(5002, "LEFT", {}); answer("key.left")
end)

test("while a recording runs behind MythTV, the remote works MythTV", function()
  -- as seen on the box: MythTV in front at its list of apps, the app recording behind it
  local line = "Video Playback is stopped (App open: Netflix:0, App Recording: Netflix:0)"
  CB.Post("ctl:status"); answer(CTL .. "status", "upscale=off\nrecording=\n")   -- the helper is there
  CB.PollOnce(); answer("state.playback", line)
  answer(CTL .. "rec", "rec=Netflix:0|31|5m|Resident Alien\nrecording=Netflix:0\naltplay=0\nappopen=1\nfront=mythtv\n")
  eq(CB.S.recording, true); eq(CB.InApp(), false); eq(CB.InPlaybackMode(), false)
  eq(fake.vars.CURRENT_APP or "", ""); assert(fake.props.Status:find("recording Netflix"), fake.props.Status)
  for _, k in ipairs({ "LEFT", "RIGHT", "PAGE_UP", "PLAY", "PAUSE" }) do ReceivedFromProxy(5002, k, {}) end
  answer("key.left"); answer("key.right"); answer("key.pgup"); answer("key.play"); answer("key.pause")
  -- held Left repeats (MythTV menus), and no wait after it
  ReceivedFromProxy(5002, "START_LEFT", {}); drain(); advance(450 + 220); drain()
  ReceivedFromProxy(5002, "STOP_LEFT", {})
  local lefts = 0
  for _, r in ipairs(sent()) do if r == "key.left" then lefts = lefts + 1 end end
  assert(lefts >= 3, "Left repeats over MythTV")
  -- Stop is MythTV's stop, never the app's pause
  ReceivedFromProxy(5002, "STOP", {})
  local u = unanswered()
  assert(has(u, "key.stop") and not has(u, "key.pause"), table.concat(u, ","))
  drain()
  -- Guide reaches MythTV; the Menus bindings apply
  Properties["Menus: Guide key"] = "Guide"; Properties["Playing: Guide key"] = "No action"
  ReceivedFromProxy(5002, "GUIDE", {}); answer("key.guide")
  -- still nothing that would close the recorded app
  ExecuteCommand("Stop Playback", {})
  answer("state.playback", line); answer(CTL .. "rec", "recording=Netflix:0\nappopen=1\nfront=mythtv\n")
  eq(#unanswered(), 0)
  eq(fake.events[#fake.events], "Refused While Recording")
end)

test("without the helper's front= the status line says where keys go", function()
  CB.Post("ctl:status"); answer(CTL .. "status", "recording=Netflix:0\n")   -- an older helper: no front=
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is stopped (App open: Netflix:0, App Recording: Netflix:0)"))
  eq(CB.InApp(), false)
  ReceivedFromProxy(5002, "LEFT", {}); answer("key.left")
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is active (App open: Netflix:0)"))
  eq(CB.InApp(), true)
  -- a poll whose helper answer fails forgets an older front=
  CB.Post("ctl:rec"); answer(CTL .. "rec", "recording=\nappopen=1\nfront=mythtv\n")
  eq(CB.InApp(), false)
  CB.PollOnce(); answer("state.playback", "Video Playback is active (App open: Netflix:0)")
  answer(CTL .. "rec", "", 500)
  eq(CB.S.front, nil); eq(CB.InApp(), true)
end)

test("Guide and Favorites are not sent into a streaming app", function()
  Properties["Playing: Guide key"] = "Guide"
  Properties["Playing: Red key"] = "Favorites"
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is active (App open: Netflix:0)"))
  ReceivedFromProxy(5002, "GUIDE", {}); ReceivedFromProxy(5002, "PROGRAM_A", {})
  eq(#fake.posts, 0)
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is active (MFE)"))
  ReceivedFromProxy(5002, "GUIDE", {}); answer("key.guide")
  ReceivedFromProxy(5002, "PROGRAM_A", {}); answer("key.chanfav")
end)

test("MythTV Recordings brings MythTV in front first", function()
  ExecuteCommand("Run Action", { Action = "MythTV Recordings" })
  answer(CTL .. "mythtv", "mythtv=ok"); answer("jump.dvr.recorded")
  eq(fake.props.Upscaler, nil, "a window answer is not a status list")
end)

test("the same app asked for twice in a row opens once", function()
  ExecuteCommand("Launch App", { App = "Netflix" }); ExecuteCommand("Launch App", { App = "Netflix" })
  answer("play.app:Netflix"); advance(500)
  eq(#unanswered(), 0)
  advance(5000); answer("state.playback", "Playback is stopped")
  ExecuteCommand("Launch App", { App = "Netflix" }); answer("play.app:Netflix")
  ExecuteCommand("Launch App", { App = "Hulu" }); advance(500); answer("play.app:Hulu")
end)

test("key.chanprev is gone (the box sends a lone Alt for it)", function()
  eq(CB.Allowed("key.chanprev"), false)
end)

------------------------------------------------------------------------------
-- Mouse Mode: the remote works the box's pointer (pages that only answer a click)
------------------------------------------------------------------------------
local function count(list, v) local n = 0 for _, x in ipairs(list) do if x == v then n = n + 1 end end return n end
local function inApp() CB.ApplyStatus(CB.ParsePlayback("Video Playback is active (App open: Netflix:0)")) end

test("the pointer requests are on the whitelist, exactly", function()
  for _, r in ipairs({ "mouse.click", "mouse.up", "mouse.left2x", "mouse.down4x", "mouse.right8x", "mouse.setxy?960,540" }) do
    assert(CB.Allowed(r), r)
  end
  for _, r in ipairs({ "mouse.setxy?1,1", "mouse.setxy?960,540;id", "mouse.ul", "mouse.getxy", "mouse.up16x",
    "mouse.click2", "mouse.", "mouse mode" }) do
    assert(not CB.Allowed(r), "should refuse: " .. r)
  end
end)

test("Mouse Mode: a bound button turns it on, the pointer goes to the middle and shows", function()
  inApp()
  Properties["Playing: Blue key"] = "Mouse Mode"
  ReceivedFromProxy(5002, "PROGRAM_D", {})
  eq(CB.S.mouse, true); eq(fake.vars.MOUSE_MODE, "1"); eq(fake.events[#fake.events], "Mouse Mode On")
  answer("mouse.setxy?960,540"); answer("mouse.right"); answer("mouse.left")
  assert(fake.props.Status:find("Mouse Mode"), fake.props.Status)
  -- the arrows move the pointer, not the page, and Left is not the box's Back
  for _, k in ipairs({ "UP", "LEFT" }) do ReceivedFromProxy(5002, k, {}); drain(); advance(400) end
  eq(count(sent(), "mouse.up2x"), 1); eq(count(sent(), "mouse.left2x"), 1)
  eq(count(sent(), "key.up") + count(sent(), "key.left"), 0)
  -- OK clicks; right after a move no nudge first
  ReceivedFromProxy(5002, "ENTER", {}); answer("mouse.click")
  -- after a pause the pointer is nudged (shown, out of the hider's way) and then clicked
  advance(1000)
  ReceivedFromProxy(5002, "OK", {}); answer("mouse.right"); answer("mouse.left"); answer("mouse.click")
  -- other keys work as usual
  ReceivedFromProxy(5002, "PAUSE", {}); answer("key.pause")
  -- Back ends it and sends nothing; then the arrows are keys again
  ReceivedFromProxy(5002, "CANCEL", {})
  eq(CB.S.mouse, false); eq(fake.vars.MOUSE_MODE, "0"); eq(fake.events[#fake.events], "Mouse Mode Off")
  eq(#unanswered(), 0)
  assert(not fake.props.Status:find("Mouse"), fake.props.Status)
  ReceivedFromProxy(5002, "UP", {}); answer("key.up")
end)

test("Mouse Mode: the action again, Run Action and Set Mouse Mode", function()
  CB.RunAction("Mouse Mode"); eq(CB.S.mouse, true); drain()
  CB.RunAction("Mouse Mode"); eq(CB.S.mouse, false)
  ExecuteCommand("Set Mouse Mode", { Mode = "On" }); eq(CB.S.mouse, true); drain()
  ExecuteCommand("Set Mouse Mode", { Mode = "On" }); eq(#unanswered(), 0, "already on: nothing again")
  ExecuteCommand("Run Action", { Action = "Mouse Mode" }); eq(CB.S.mouse, false)
  ExecuteCommand("Set Mouse Mode", { Mode = "Toggle" }); eq(CB.S.mouse, true); drain()
  ExecuteCommand("Set Mouse Mode", { Mode = "Off" }); eq(CB.S.mouse, false)
  eq(CB.HandleCommand("Set Mouse Mode", { Mode = "sideways" }), false)
end)

test("Mouse Mode: a held arrow speeds up and stops on release, without piling up", function()
  CB.SetMouseMode("On"); drain()
  local before = #fake.posts
  ReceivedFromProxy(5002, "START_RIGHT", {}); answer("mouse.right2x")
  advance(450 + 120); answer("mouse.right4x")
  advance(120); answer("mouse.right4x")
  -- an unanswered step holds the next ones back
  advance(120); local waiting = #unanswered(); advance(120 * 5)
  eq(#unanswered(), waiting, "no pile-up")
  drain()
  for _ = 1, 6 do advance(120); drain() end
  assert(count(sent(), "mouse.right8x") >= 1, "faster after a while")
  ReceivedFromProxy(5002, "STOP_RIGHT", {})
  local after = #fake.posts
  advance(3000)
  eq(#fake.posts, after, "stopped on release")
  assert(after - before >= 6)
  -- START_x plus a plain x for one tap is one step
  ReceivedFromProxy(5002, "START_DOWN", {}); ReceivedFromProxy(5002, "DOWN", {}); ReceivedFromProxy(5002, "STOP_DOWN", {})
  drain()
  eq(count(sent(), "mouse.down2x"), 1)
  -- a lost STOP_ ends the repeat by itself
  ReceivedFromProxy(5002, "START_UP", {})
  for _ = 1, 80 do advance(120); drain() end
  eq(CB.Holding(), nil)
end)

local GLIDE = "/home/mythtv/chewbox/bin/chewbox-ctl.sh glide "

test("the glide requests are on the whitelist, exactly", function()
  for _, d in ipairs({ "up", "down", "left", "right", "stop" }) do assert(CB.Allowed("ctl:glide " .. d), d) end
  for _, r in ipairs({ "ctl:glide", "ctl:glide ul", "ctl:glide up;id", "ctl:glide up ", "ctl:glide UP" }) do
    assert(not CB.Allowed(r), "should refuse: " .. r)
  end
end)

test("the helper's version decides whether a held arrow glides", function()
  for v, want in pairs({ ["1.4.1"] = true, ["1.4.2"] = true, ["1.5.0"] = true, ["2.0.0"] = true,
                         ["1.4.0"] = false, ["1.3.9"] = false, ["0.9.9"] = false }) do
    CB.ApplyCtl("version=" .. v .. "\nupscale=off\n")
    eq(CB.CanGlide(), want, v)
  end
end)

test("Mouse Mode with helper 1.4.1: a held arrow glides and stops on release", function()
  CB.ApplyCtl("version=1.4.1\nupscale=off\n")
  CB.SetMouseMode("On"); drain()
  -- a tap: one step, no glide
  ReceivedFromProxy(5002, "START_RIGHT", {}); answer("mouse.right2x")
  advance(150); ReceivedFromProxy(5002, "STOP_RIGHT", {})
  advance(2000)
  eq(#unanswered(), 0); eq(count(sent(), GLIDE .. "right"), 0)
  -- held: one step at once, the glide after 300 ms, nothing more until let go
  local n = #fake.posts
  ReceivedFromProxy(5002, "START_RIGHT", {}); answer("mouse.right2x")
  advance(300); answer(GLIDE .. "right", "glide=right")
  advance(2000)
  eq(#fake.posts, n + 2, "no stepped moves while gliding")
  ReceivedFromProxy(5002, "STOP_RIGHT", {}); answer(GLIDE .. "stop", "glide=stop")
  eq(CB.Holding(), nil)
  -- right after a glide OK clicks at once (the pointer is showing)
  ReceivedFromProxy(5002, "ENTER", {}); answer("mouse.click")
  -- another arrow while one glides: the first stops, the new one starts
  ReceivedFromProxy(5002, "START_UP", {}); answer("mouse.up2x"); advance(300); answer(GLIDE .. "up")
  ReceivedFromProxy(5002, "START_LEFT", {}); answer(GLIDE .. "stop"); answer("mouse.left2x")
  advance(300); answer(GLIDE .. "left")
  -- Mouse Mode off (Back) during a glide stops it
  ReceivedFromProxy(5002, "CANCEL", {}); answer(GLIDE .. "stop")
  eq(CB.S.mouse, false)
  -- a lost STOP_x lets go after 8 s
  CB.SetMouseMode("On"); drain()
  ReceivedFromProxy(5002, "START_DOWN", {}); answer("mouse.down2x"); advance(300); answer(GLIDE .. "down")
  advance(8000); answer(GLIDE .. "stop")
  eq(CB.Holding(), nil)
  eq(#unanswered(), 0)
end)

test("Mouse Mode with an older helper: a held arrow steps as before", function()
  CB.ApplyCtl("version=1.4.0\nupscale=off\n")
  CB.SetMouseMode("On"); drain()
  ReceivedFromProxy(5002, "START_RIGHT", {}); answer("mouse.right2x")
  advance(450 + 120); answer("mouse.right4x")
  ReceivedFromProxy(5002, "STOP_RIGHT", {})
  advance(1000); drain()
  eq(count(sent(), GLIDE .. "right") + count(sent(), GLIDE .. "stop"), 0)
end)

test("Mouse Mode: plain presses close together (a repeating remote) speed up too", function()
  CB.SetMouseMode("On"); drain()
  for _ = 1, 10 do ReceivedFromProxy(5002, "DOWN", {}); drain(); advance(150) end
  eq(count(sent(), "mouse.down2x"), 3); eq(count(sent(), "mouse.down4x"), 5); eq(count(sent(), "mouse.down8x"), 2)
  -- a pause starts slow again
  advance(500)
  ReceivedFromProxy(5002, "DOWN", {}); drain()
  eq(count(sent(), "mouse.down2x"), 4)
  -- the box falling behind skips steps rather than queueing them
  local n = #fake.posts
  for _ = 1, 8 do ReceivedFromProxy(5002, "LEFT", {}) end
  assert(#fake.posts - n <= 1 and CB.QueueLength() <= 3, "queue " .. CB.QueueLength())
end)

test("Mouse Mode ends when the room turns off or the window in front changes", function()
  ReceivedFromProxy(5002, "ON", {}); drain("Playback is stopped")
  CB.SetMouseMode("On"); drain()
  ReceivedFromProxy(5002, "OFF", {}); drain()
  eq(CB.S.mouse, false)
  ReceivedFromProxy(5002, "ON", {}); drain("Playback is stopped")
  inApp()
  CB.SetMouseMode("On"); drain()
  CB.ApplyStatus(CB.ParsePlayback("Playback is stopped"))     -- the app closed: the home screen is in front
  eq(CB.S.mouse, false); eq(fake.events[#fake.events], "Mouse Mode Off")
  ReceivedFromProxy(5002, "DOWN", {}); answer("key.down")
end)

test("Mouse Mode is not started, and ends, while the app in front is being recorded", function()
  CB.Post("ctl:status"); answer(CTL .. "status", "recording=Netflix:0\n")
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is stopped (App open: Netflix:0, App Recording: Netflix:0)"))
  CB.Post("ctl:rec"); answer(CTL .. "rec", "recording=Netflix:0\nappopen=1\nfront=app\n")
  CB.SetMouseMode("On")
  eq(CB.S.mouse, false); eq(fake.events[#fake.events], "Refused While Recording"); eq(#unanswered(), 0)
  -- MythTV in front (the box's normal case): Mouse Mode works there
  CB.Post("ctl:rec"); answer(CTL .. "rec", "recording=Netflix:0\nappopen=1\nfront=mythtv\n")
  CB.SetMouseMode("On"); eq(CB.S.mouse, true); drain()
  -- the recorded app comes back in front: the next pointer key ends Mouse Mode instead of moving or clicking
  CB.Post("ctl:rec"); answer(CTL .. "rec", "recording=Netflix:0\nappopen=1\nfront=app\n")
  ReceivedFromProxy(5002, "ENTER", {})
  eq(CB.S.mouse, false); eq(#unanswered(), 0)
  eq(fake.events[#fake.events], "Refused While Recording")
end)

------------------------------------------------------------------------------
-- driver.xml and driver.lua agree
------------------------------------------------------------------------------
test("every action in driver.xml is known to the driver, and back", function()
  local xml = io.open(XML):read("*a")
  local runAction = xml:match("<name>Run Action</name>.-<items>(.-)</items>")
  local listed = {}
  for item in runAction:gmatch("<item>([^<]*)</item>") do
    item = item:gsub("&amp;", "&")
    listed[item] = true
    assert(CB.ACTIONS[item] ~= nil, "driver.lua lacks action " .. item)
    local req = CB.ACTIONS[item]
    if req then assert(CB.Allowed(req) or CB.LOCAL_ACTIONS[req], "action not allowed: " .. item) end
  end
  for name in pairs(CB.ACTIONS) do
    assert(listed[name] or name == "No action", "driver.xml lacks action " .. name)
  end
  for _, label in pairs(CB.BOUND_KEYS) do
    assert(xml:find("<name>Playing: " .. label .. " key</name>", 1, true), "missing Playing: " .. label)
    assert(xml:find("<name>Menus: " .. label .. " key</name>", 1, true), "missing Menus: " .. label)
  end
  for _, req in pairs(CB.FIXED_KEYS) do assert(CB.Allowed(req), req) end
  for _, ev in ipairs({ "Power On", "Power Off", "Playback Started", "Playback Paused", "Playback Stopped",
    "App Opened", "App Closed", "Recording Started", "Recording Stopped", "Refused While Recording",
    "Chew Box Online", "Chew Box Offline", "Mouse Mode On", "Mouse Mode Off" }) do
    assert(xml:find("<name>" .. ev .. "</name>", 1, true), "event missing in xml: " .. ev)
  end
end)

------------------------------------------------------------------------------
-- The box's other video player (Mpv): key.stop doesn't end it, and the box's
-- status line can call it stopped. The helper sees it and ends it.
------------------------------------------------------------------------------
local function withHelper() CB.Post("ctl:status"); answer(CTL .. "status", "upscale=off\nrecording=\n") end

test("Stop also has the helper end a video in the box's Mpv", function()
  withHelper()
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is active (MFE)"))
  ReceivedFromProxy(5002, "STOP", {})
  local u = unanswered()
  assert(has(u, CTL .. "stop") and has(u, "key.stop"), table.concat(u, ","))
  drain("stop=none")
  eq(fake.props["Upscaler"], "Off", "the stop answer is not read as the status list")
  -- the same from a button bound to the Stop action, even when the box says stopped
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is stopped (MFE)"))
  CB.RunAction("Stop")
  u = unanswered()
  assert(has(u, CTL .. "stop") and has(u, "key.stop"), table.concat(u, ","))
  drain()
  -- in an app Stop stays the play/pause toggle, and nothing else is asked
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is active (App open: Netflix:0)"))
  ReceivedFromProxy(5002, "STOP", {}); answer("key.pause")
  eq(#unanswered(), 0)
end)

test("Home has the helper end the Chew Box player first, then the box's Home", function()
  withHelper()
  CB.RunAction("Home")
  local u = unanswered()
  eq(table.concat(u, ","), CTL .. "stop,key.home", "the helper's stop goes first")
  drain("stop=chewbox")
  eq(fake.props["Upscaler"], "Off", "the stop answer is not read as the status list")
  ExecuteCommand("Go Home", {})
  eq(table.concat(unanswered(), ","), CTL .. "stop,key.home")
  drain()
end)

test("without the helper Home is the box's key alone", function()
  CB.RunAction("Home"); answer("key.home")
  ExecuteCommand("Go Home", {}); answer("key.home")
  eq(#unanswered(), 0)
end)

test("without the helper Stop is the box's key alone", function()
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is active (MFE)"))
  ReceivedFromProxy(5002, "STOP", {}); answer("key.stop")
  eq(#unanswered(), 0)
end)

test("room off stops a video in Mpv the box calls stopped", function()
  ReceivedFromProxy(5002, "ON", {}); drain("Playback is stopped")
  withHelper()
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is stopped (MFE)"))
  ReceivedFromProxy(5002, "OFF", {})
  answer(CTL .. "rec", "recording=\naltplay=1\n")
  local u = unanswered()
  assert(has(u, CTL .. "stop") and has(u, "key.stop"), table.concat(u, ","))
  drain()
  -- nothing in Mpv, nothing playing: nothing sent
  reset()
  ReceivedFromProxy(5002, "ON", {}); drain("Playback is stopped")
  withHelper()
  CB.ApplyStatus(CB.ParsePlayback("Playback is stopped"))
  ReceivedFromProxy(5002, "OFF", {})
  answer(CTL .. "rec", "recording=\naltplay=0\n")
  eq(#unanswered(), 0)
end)

test("room on sends no Home over a video in Mpv", function()
  withHelper()
  ReceivedFromProxy(5002, "ON", {})
  answer("state.playback", "Playback is stopped"); answer(CTL .. "status", "upscale=off\nrecording=\n")
  assert(not has(sent(), "key.home"), "asks the helper first")
  answer(CTL .. "rec", "recording=\naltplay=1\n")
  drain()
  assert(not has(sent(), "key.home"))
  -- once it has ended, Home again
  reset()
  withHelper()
  ReceivedFromProxy(5002, "ON", {})
  answer("state.playback", "Playback is stopped"); answer(CTL .. "status", "upscale=off\nrecording=\n")
  answer(CTL .. "rec", "recording=\naltplay=0\n")
  assert(has(unanswered(), "key.home"))
  -- the helper did not answer: as before, Home
  reset()
  withHelper()
  ReceivedFromProxy(5002, "ON", {})
  answer("state.playback", "Playback is stopped"); answer(CTL .. "status", "upscale=off\nrecording=\n")
  answer(CTL .. "rec", "", 500)
  assert(has(unanswered(), "key.home"))
  -- a recording the helper sees: no Home
  reset()
  withHelper()
  ReceivedFromProxy(5002, "ON", {})
  answer("state.playback", "Playback is stopped"); answer(CTL .. "status", "upscale=off\nrecording=\n")
  answer(CTL .. "rec", "recording=Netflix:0\naltplay=0\n")
  assert(not has(sent(), "key.home"))
end)

test("the web browser is not opened while a stream recording runs", function()
  CB.Post("ctl:status"); answer(CTL .. "status", "recording=Netflix:0\n")
  ExecuteCommand("Run Action", { Action = "Web Browser" })
  answer(CTL .. "rec", "recording=Netflix:0\n")                    -- asks fresh first
  eq(#unanswered(), 0, "jump.browseweb not sent")
  eq(fake.events[#fake.events], "Refused While Recording")
  ExecuteCommand("Run Action", { Action = "Web Browser" })
  answer(CTL .. "rec", "recording=\n")                             -- ended meanwhile
  answer(CTL .. "player stop", "stop=none\n")
  answer("jump.browseweb")
end)

------------------------------------------------------------------------------
-- Review fixes: what the status line hides, launches, no helper, skip keys
------------------------------------------------------------------------------
test("once MythTV's music has played, the helper says where the keys go", function()
  withHelper()
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is active (App open: Netflix:0)"))
  -- from now on the box's line calls a recording app "stopped (MFE)": the helper still sees it,
  -- behind MythTV, which gets the keys
  CB.PollOnce(); answer("state.playback", "Playback is stopped (MFE)")
  answer(CTL .. "rec", "recording=Netflix:0\naltplay=0\nappopen=1\nfront=mythtv\n")   -- asked: an app was open
  eq(CB.S.recording, true); eq(CB.InApp(), false)
  ReceivedFromProxy(5002, "LEFT", {}); answer("key.left")
  -- the recorded app brought back in front: keys that would act on the recording are held back
  CB.PollOnce(); answer("state.playback", "Playback is stopped (MFE)")
  answer(CTL .. "rec", "recording=Netflix:0\naltplay=0\nappopen=1\nfront=app\n")
  eq(CB.InApp(), true)
  for _, k in ipairs({ "LEFT", "SKIP_FWD", "PLAY", "STOP", "CH_UP" }) do ReceivedFromProxy(5002, k, {}) end
  eq(table.concat(unanswered(), ","), "", "keys that would act on the recording held back")
  -- every poll asks again while the app is open
  CB.PollOnce(); answer("state.playback", "Playback is stopped (MFE)")
  answer(CTL .. "rec", "recording=\naltplay=0\nappopen=1\nfront=app\n")
  eq(CB.S.recording, false); eq(CB.InApp(), true)
  Properties["Playing: Guide key"] = "Guide"; Properties["Menus: Guide key"] = "Guide"
  ReceivedFromProxy(5002, "GUIDE", {}); eq(#unanswered(), 0, "no Guide into the app")
  ReceivedFromProxy(5002, "STOP", {}); answer("key.pause")
  -- room on leaves it alone
  ReceivedFromProxy(5002, "ON", {})
  answer("state.playback", "Playback is stopped (MFE)"); answer(CTL .. "status", "upscale=off\nrecording=\n")
  answer(CTL .. "rec", "recording=\naltplay=0\nappopen=1\nfront=app\n")
  assert(not has(sent(), "key.home"), "no Home over an open app")
  -- room off closes it
  ReceivedFromProxy(5002, "OFF", {})
  answer(CTL .. "rec", "recording=\naltplay=0\nappopen=1\nfront=app\n")
  answer("play.stop")
  -- the app closed: polls stop asking once the helper has said so
  CB.PollOnce(); answer("state.playback", "Playback is stopped (MFE)")
  answer(CTL .. "rec", "recording=\naltplay=0\nappopen=0\nfront=mythtv\n")
  eq(CB.InApp(), false)
  CB.PollOnce(); answer("state.playback", "Playback is stopped (MFE)")
  assert(not has(unanswered(), CTL .. "rec"), "the helper is not asked again")   -- (a periodic ctl:status may be)
end)

test("a poll a command waits on always gets the helper's answer too", function()
  withHelper()
  ExecuteCommand("Play Library Item", { ["Item ID"] = "12" })
  answer("state.playback", "Playback is stopped (MFE)")
  answer(CTL .. "rec", "recording=Netflix:0\nappopen=0\n")       -- a recorder whose app was closed
  eq(#unanswered(), 0, "nothing played")
  eq(fake.events[#fake.events], "Refused While Recording")
end)

test("with the helper the same app asked for twice in a row opens once", function()
  withHelper()
  ExecuteCommand("Launch App", { App = "Netflix" }); ExecuteCommand("Launch App", { App = "Netflix" })
  eq(#unanswered(), 1, "the helper is asked once")
  answer(CTL .. "rec", "recording=\n"); answer(CTL .. "player stop", "stop=none\n"); answer("play.app:Netflix")
  eq(#unanswered(), 0)
end)

test("without the helper the status line's 'App Recording' refuses nothing", function()
  local line = "Video Playback is stopped (App open: Netflix:0, App Recording: Netflix:0)"
  CB.ApplyStatus(CB.ParsePlayback(line))
  eq(CB.S.recording, true)
  ExecuteCommand("Launch App", { App = "Hulu" }); answer("play.app:Hulu")
  ExecuteCommand("Run Action", { Action = "Web Browser" }); answer("jump.browseweb")
  ExecuteCommand("Stop Playback", {}); answer("state.playback", line); answer("play.stop")
  ExecuteCommand("Play Library Item", { ["Item ID"] = "12" }); answer("state.playback", line)
  answer(CTL .. "rec", ""); answer("play.movies:12")
  CB.ApplyStatus(CB.ParsePlayback(line))
  ReceivedFromProxy(5002, "PLAY", {}); answer("key.play")
end)

test("the helper's first answer replaces the status line's recording without an event", function()
  OnDriverLateInit()
  answer("sys.svrversion", "7.7.5")
  answer("state.playback", "Video Playback is stopped (App open: Netflix:0, App Recording: Netflix:0)")
  eq(CB.S.recording, true)
  answer("get.apps:video", REAL_APPS)
  answer(CTL .. "status", "upscale=off\nrecording=\n")
  eq(CB.S.recording, false)
  assert(not has(fake.events, "Recording Stopped"), "a recording that never was did not stop")
end)

test("while recording, Skip and the keys bound to Skip or Page are not sent into the app", function()
  CB.Post("ctl:status"); answer(CTL .. "status", "recording=Netflix:0\n")
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is stopped (App open: Netflix:0, App Recording: Netflix:0)"))
  CB.Post("ctl:rec"); answer(CTL .. "rec", "recording=Netflix:0\nappopen=1\nfront=app\n")   -- the app in front
  for _, k in ipairs({ "SKIP_FWD", "SKIP_REV", "CH_UP", "PULSE_CH_DOWN", "PROGRAM_C", "PROGRAM_D" }) do
    ReceivedFromProxy(5002, k, {})
  end
  ExecuteCommand("Run Action", { Action = "Play/Pause" })
  ExecuteCommand("Run Action", { Action = "Page Down" })
  eq(#unanswered(), 0, "none sent")
  ReceivedFromProxy(5002, "NUMBER_1", {}); answer("key.1")
  -- MythTV in front (where the box puts it while a recording runs): it gets them
  CB.Post("ctl:rec"); answer(CTL .. "rec", "recording=Netflix:0\nappopen=1\nfront=mythtv\n")
  ReceivedFromProxy(5002, "SKIP_FWD", {}); answer("key.comskip")
end)

-- 1.5.0: library items through the helper (the Chew Box player)
test("with the helper a library item plays through it (ctl:open)", function()
  withHelper()
  ExecuteCommand("Play Library Item", { ["Item ID"] = "12" })
  answer("state.playback", "Playback is stopped")
  answer(CTL .. "rec", "recording=\naltplay=0\n")
  answer(CTL .. "open 12", "open=12\n")
  eq(#unanswered(), 0, "nothing else sent")
  assert(not has(sent(), "play.movies:12"), "not the box's play.movies")
end)

test("ctl:open takes a library number only", function()
  assert(CB.Allowed("ctl:open 12"))
  assert(CB.Allowed("ctl:open 123456789"))
  for _, r in ipairs({ "ctl:open 1234567890", "ctl:open 12;ls", "ctl:open", "ctl:open -1", "ctl:open 1 2",
    "ctl:play 12", "ctl:player off", "ctl:player-run open 12 next resume x" }) do
    assert(not CB.Allowed(r), "should refuse: " .. r)
  end
end)

test("a video the helper says plays (altplay) counts as playing until it says it ended", function()
  withHelper()
  CB.ApplyStatus(CB.ParsePlayback("Playback is stopped"))
  eq(CB.InPlaybackMode(), false)
  CB.Post("ctl:rec"); answer(CTL .. "rec", "recording=\naltplay=1\n")
  eq(CB.InPlaybackMode(), true)
  -- the next poll asks the helper again, though the status line says stopped
  CB.PollOnce(); answer("state.playback", "Playback is stopped")
  answer(CTL .. "rec", "recording=\naltplay=0\n")
  eq(CB.InPlaybackMode(), false)
  -- then plain polls again
  CB.PollOnce(); answer("state.playback", "Playback is stopped")
  eq(#unanswered(), 0)
end)

-- 1.5.0: the Chew Box player as Control4 sees it (its films read "stopped" on the box's line)
local function roomOn()
  withHelper()
  ReceivedFromProxy(5002, "ON", {}); drain("Playback is stopped")
  fake.events = {}
end

test("with the room on every poll asks the helper, so a film started on the home screen is seen", function()
  roomOn()
  Properties["Playing: Channel Up key"] = "Skip Ahead"; Properties["Menus: Channel Up key"] = "Page Up"
  CB.PollOnce(); answer("state.playback", "Playback is stopped")
  answer(CTL .. "rec", "recording=\naltplay=1\ncbplay=playing\nappopen=0\nfront=player\n")
  eq(CB.S.playback, "playing"); eq(CB.S.engine, "CB"); eq(fake.vars.PLAYBACK_STATE, "playing")
  eq(fake.events[#fake.events], "Playback Started")
  eq(CB.BindingFor("Channel Up"), "Skip Ahead", "the Playing: keys")
  assert(fake.props.Status:find("playing"), fake.props.Status)
  -- paused, then playing again: one event each, none for a poll that changes nothing
  CB.PollOnce(); answer("state.playback", "Playback is stopped")
  answer(CTL .. "rec", "recording=\naltplay=1\ncbplay=paused\n")
  eq(fake.vars.PLAYBACK_STATE, "paused"); eq(fake.events[#fake.events], "Playback Paused")
  local n = #fake.events
  CB.PollOnce(); answer("state.playback", "Playback is stopped")
  answer(CTL .. "rec", "recording=\naltplay=1\ncbplay=paused\n")
  eq(#fake.events, n)
  -- it ends: Playback Stopped; the helper brings the home screen back itself
  CB.PollOnce(); answer("state.playback", "Playback is stopped")
  answer(CTL .. "rec", "recording=\naltplay=0\ncbplay=\n")
  eq(fake.vars.PLAYBACK_STATE, "stopped"); eq(fake.events[#fake.events], "Playback Stopped")
  eq(#unanswered(), 0, "no ctl:front from the driver")
  eq(CB.BindingFor("Channel Up"), "Page Up", "the Menus: keys again")
end)

test("a player still getting ready keeps the Playing: keys, but is not yet 'playing'", function()
  roomOn()
  CB.PollOnce(); answer("state.playback", "Playback is stopped")
  answer(CTL .. "rec", "recording=\naltplay=1\ncbplay=busy\n")
  eq(CB.S.playback, "stopped"); eq(CB.InPlaybackMode(), true)
end)

test("the helper missing one answer keeps its last; two in a row, nothing of it is kept", function()
  roomOn()
  Properties["Playing: Channel Up key"] = "Skip Ahead"; Properties["Menus: Channel Up key"] = "Page Up"
  CB.PollOnce(); answerThe("state.playback", "Playback is stopped")
  answerThe(CTL .. "rec", "recording=\naltplay=1\ncbplay=playing\n")
  fake.events = {}
  CB.PollOnce(); answerThe("state.playback", "Playback is stopped")
  answerThe(CTL .. "rec", "", 500)
  eq(CB.S.playback, "playing", "one miss"); eq(#fake.events, 0, "no Stopped, then Started")
  eq(CB.BindingFor("Channel Up"), "Skip Ahead", "still the Playing: keys")
  CB.PollOnce(); answerThe("state.playback", "Playback is stopped")
  answerThe(CTL .. "rec", "", 500)
  eq(CB.S.playback, "stopped"); eq(CB.S.cbPlay, ""); eq(CB.S.altPlay, false)
  eq(fake.events[#fake.events], "Playback Stopped")
  -- an answer in between starts the count again; a timeout is a miss too
  CB.PollOnce(); answerThe("state.playback", "Playback is stopped")
  answerThe(CTL .. "rec", "recording=\naltplay=1\ncbplay=playing\n")
  CB.PollOnce(); answerThe("state.playback", "Playback is stopped")
  answerThe(CTL .. "rec", "", 500)
  CB.PollOnce(); answerThe("state.playback", "Playback is stopped")
  answerThe(CTL .. "rec", "recording=\naltplay=1\ncbplay=playing\n")
  CB.PollOnce(); answerThe("state.playback", "Playback is stopped")
  answerThe(CTL .. "rec", "", 500)
  eq(CB.S.playback, "playing", "misses not in a row")
  CB.PollOnce(); answerThe("state.playback", "Playback is stopped")
  advance(6000)
  eq(CB.S.playback, "stopped", "the timeout was the second miss")
end)

test("MythTV playing is not asked about every poll", function()
  roomOn()
  CB.PollOnce(); answer("state.playback", "Video Playback is active (MFE)")
  eq(#unanswered(), 0)
  eq(CB.S.engine, "MFE")
end)

test("Play and Pause set the Chew Box player outright, whatever OK did meanwhile", function()
  roomOn()
  Properties["Status Polling"] = "Off"; OnPropertyChanged("Status Polling")
  CB.PollOnce(); answer("state.playback", "Playback is stopped")
  answer(CTL .. "rec", "recording=\naltplay=1\ncbplay=playing\n")
  ReceivedFromProxy(5002, "PAUSE", {}); answer(CTL .. "player pause", "pause=chewbox\n")
  advance(600); answer("state.playback", "Playback is stopped")
  answer(CTL .. "rec", "recording=\naltplay=1\ncbplay=paused\n")
  eq(fake.vars.PLAYBACK_STATE, "paused", "asked again soon after")
  -- OK resumes it (a toggle in the player): the box is asked again soon after
  ReceivedFromProxy(5002, "OK", {}); answer("key.enter")
  advance(800); answer("state.playback", "Playback is stopped")
  answer(CTL .. "rec", "recording=\naltplay=1\ncbplay=playing\n")
  eq(fake.vars.PLAYBACK_STATE, "playing")
  -- OK pauses it, and Play at once, before any answer: still sent, as "play"
  ReceivedFromProxy(5002, "OK", {}); answer("key.enter")
  ReceivedFromProxy(5002, "PLAY", {}); answer(CTL .. "player play", "play=chewbox\n")
  ReceivedFromProxy(5002, "PLAY", {}); answer(CTL .. "player play", "play=chewbox\n")
  assert(not has(sent(), "key.play") and not has(sent(), "key.pause"), "never the box's toggle")
  eq(CB.S.expect, nil)
end)

test("a key's refresh that comes while an older poll is out follows it, and reads the box after the key", function()
  roomOn()
  Properties["Status Polling"] = "Off"; OnPropertyChanged("Status Polling")
  CB.PollOnce(); answer("state.playback", "Playback is stopped")
  answer(CTL .. "rec", "recording=\naltplay=1\ncbplay=playing\n")
  CB.PollOnce(); answer("state.playback", "Playback is stopped")        -- its rec still out (a slow box)
  ReceivedFromProxy(5002, "PAUSE", {}); answerThe(CTL .. "player pause", "pause=chewbox\n")
  advance(600)                                                          -- the refresh: waits
  eq(table.concat(unanswered(), ","), CTL .. "rec")
  answer(CTL .. "rec", "recording=\naltplay=1\ncbplay=playing\n")    -- read before the key
  answer("state.playback", "Playback is stopped")                       -- then the refresh
  answer(CTL .. "rec", "recording=\naltplay=1\ncbplay=paused\n")
  eq(fake.vars.PLAYBACK_STATE, "paused"); eq(fake.events[#fake.events], "Playback Paused")
  eq(#unanswered(), 0, "one more, not a run of them")
  -- a timer poll meeting a poll in flight adds none
  CB.PollOnce(); answer("state.playback", "Playback is stopped")
  CB.PollOnce()
  answer(CTL .. "rec", "recording=\naltplay=1\ncbplay=paused\n")
  eq(#unanswered(), 0)
end)

test("Play/Pause pressed while a poll waits for the helper is judged on what that poll applies", function()
  withHelper()
  CB.ApplyRec("recording=Netflix:0\n")          -- a stream recording runs: every poll asks the helper
  CB.PollOnce(); answer("state.playback", "Video Playback is active (MFE)")
  answer(CTL .. "rec", "recording=Netflix:0\nfront=mythtv\n")
  eq(CB.S.playback, "playing")
  ReceivedFromProxy(5002, "PAUSE", {}); answer("key.pause")
  advance(600); answer("state.playback", "Video Playback is paused (MFE)")
  -- the helper's answer still to come: Play now is a change from the Pause asked for
  ReceivedFromProxy(5002, "PLAY", {})
  assert(has(unanswered(), "key.play"), table.concat(unanswered(), ","))
end)

test("one poll at a time, up to the helper's answer: an older state never lands after a newer", function()
  roomOn()
  CB.PollOnce(); answer("state.playback", "Playback is stopped")       -- asks the helper
  CB.PollOnce()                                                         -- (a timer, a key's poll)
  ExecuteCommand("Stop Playback", {})                                   -- (a command: it waits)
  eq(table.concat(unanswered(), ","), CTL .. "rec", "no second status line meanwhile")
  answer(CTL .. "rec", "recording=\naltplay=0\ncbplay=\n")
  answer(CTL .. "player stop", "stop=none\n"); answer("play.stop")
  CB.PollOnce(); answer("state.playback", "Video Playback is active (MFE)")
  eq(table.concat(fake.events, ","), "Playback Started", "and no Stopped after it")
  eq(#unanswered(), 0, "no ctl:front over MythTV")
end)

test("apps, the web browser and MythTV's screens end the Chew Box player first", function()
  roomOn()
  ExecuteCommand("Launch App", { App = "Netflix" })
  answer(CTL .. "rec", "recording=\naltplay=1\ncbplay=playing\n")
  eq(table.concat(unanswered(), ","), CTL .. "player stop", "the stop goes first, on its own")
  local up = fake.props["Upscaler"]
  answer(CTL .. "player stop", "stop=chewbox\n")
  answer("play.app:Netflix")
  eq(fake.props["Upscaler"], up, "the stop answer is not read as the status list")
  advance(5000); drain("Playback is stopped")
  ExecuteCommand("Run Action", { Action = "MythTV Recordings" })
  answer(CTL .. "player stop", "stop=none\n"); answer(CTL .. "mythtv", "mythtv=ok"); answer("jump.dvr.recorded")
  ExecuteCommand("Run Action", { Action = "MythTV Search" })
  answer(CTL .. "player stop", "stop=none\n"); answer("search.global.UI")
  ExecuteCommand("Restart MythTV Frontend", {})
  answer(CTL .. "player stop", "stop=none\n"); answer("sys.restart.MFE")
  ExecuteCommand("Stop Playback", {})
  answer("state.playback", "Playback is stopped"); answer(CTL .. "rec", "recording=\n")
  answer(CTL .. "player stop", "stop=none\n"); answer("play.stop")
end)

test("ctl:player stop, play and pause are on the whitelist, exactly", function()
  assert(CB.Allowed("ctl:player stop")); assert(CB.Allowed("ctl:player play")); assert(CB.Allowed("ctl:player pause"))
  for _, r in ipairs({ "ctl:player stop; reboot", "ctl:player stopp", "ctl:player", "ctl:player on",
                       "ctl:player play ", "ctl:player pause;", "ctl:player playpause" }) do
    assert(not CB.Allowed(r), "should refuse: " .. r)
  end
end)

test("a library item asked for before the helper has answered still goes through it", function()
  ExecuteCommand("Play Library Item", { ["Item ID"] = "12" })
  answer("state.playback", "Playback is stopped")
  answer(CTL .. "rec", "recording=\naltplay=0\ncbplay=\n")    -- asked with "rec": no database
  answer(CTL .. "open 12", "open=12\n")
  assert(not has(sent(), "play.movies:12"))
  eq(CB.S.altPlay, true, "a video plays from now on: the Playing: keys")
  -- ... and a recording it reports is still refused
  reset()
  ExecuteCommand("Play Library Item", { ["Item ID"] = "12" })
  answer("state.playback", "Playback is stopped")
  answer(CTL .. "rec", "recording=Netflix:0\n")
  eq(#unanswered(), 0, "nothing played")
  eq(fake.events[#fake.events], "Refused While Recording")
  -- ... and with no answer at all, nothing is handed to the box's player
  reset()
  ExecuteCommand("Play Library Item", { ["Item ID"] = "12" })
  answer("state.playback", "Playback is stopped")
  local n = #fake.posts
  advance(6000)                                   -- the helper's question times out
  eq(#fake.posts, n, "nothing sent: " .. table.concat(sent(), ","))
end)

test("a refused open (recording) is no play", function()
  withHelper()
  ExecuteCommand("Play Library Item", { ["Item ID"] = "12" })
  answer("state.playback", "Playback is stopped"); answer(CTL .. "rec", "recording=\naltplay=0\n")
  answer(CTL .. "open 12", "open=recording\n")
  eq(CB.S.altPlay, false)
end)

print(("chewbox: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
