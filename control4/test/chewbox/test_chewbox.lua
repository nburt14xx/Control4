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
  r = CB.ParsePlayback("Video Playback is stopped (App open: Hulu, App Recording: Hulu)")
  eq(r.app, "Hulu"); eq(r.recording, true); eq(r.recApp, "Hulu"); eq(r.playback, "app")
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
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is stopped (App open: Netflix, App Recording: Netflix)"))
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is active (App open: Netflix)"))
  CB.ApplyStatus(CB.ParsePlayback("Playback is stopped"))
  local want = { "Playback Paused", "Playback Started", "Playback Stopped", "App Opened",
    "Recording Started", "Recording Stopped", "App Closed" }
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
  CB.RefreshApps(); answer("get.apps:video", '{"name":"Max"},{"name":"AppleTV"}')
  eq(table.concat(GetCommandParamList("Launch App", "App"), ","), "AppleTV,Max")
  eq(fake.props["Installed Apps"], "AppleTV, Max")
  ExecuteCommand("Launch App", { App = "Max" })
  answer("play.app:Max")
  eq(CB.S.app, "", "state comes from the box, not from a guess")
  advance(4000)
  answer("state.playback", "Video Playback is active (App open: Max:0)")
  eq(fake.vars.CURRENT_APP, "Max")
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
  local apps = CB.ParseApps('{"name":"YouTube TV"},{"name":"Disneyplus"},{"name":" "},{"name":"a;b"}')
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
  ReceivedFromProxy(5002, "PVR", {}); answer("jump.dvr.recorded")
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
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is stopped (App open: Hulu:0, App Recording: Hulu:0)"))
  local n = #fake.events
  CB.ApplyStatus(CB.ParsePlayback("Video Playback is "))
  eq(#fake.events, n); eq(CB.S.app, "Hulu"); eq(CB.S.recording, true)
end)

test("the home screen comes back in front only after a video ends in a room that is on", function()
  ReceivedFromProxy(5002, "ON", {}); drain("Video Playback is active (MFE)")
  CB.ApplyStatus(CB.ParsePlayback("Playback is stopped"))
  answer("/home/mythtv/bin/chewbox-ctl.sh front", "front=ok")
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
  answer("/home/mythtv/bin/chewbox-ctl.sh status", "upscale=on\n")
  eq(fake.props["Upscaler"], "On")
end)

test("programming commands", function()
  ExecuteCommand("Play Library Item", { ["Item ID"] = " 1280 " }); answer("play.movies:1280")
  ExecuteCommand("Go Home", {}); answer("key.home")
  ExecuteCommand("Stop Playback", {}); answer("play.stop")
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
  eq(rawBody(fake.posts[1]), "/home/mythtv/bin/chewbox-ctl.sh upscale on")
  answer(nil, "version=1.1.0\nupscale=on\nperf=off\nthumbs=0\n")
  eq(fake.props.Upscaler, "On")
  eq(fake.vars.UPSCALER, "1")
  ExecuteCommand("Set Upscaler", { Mode = "Toggle" })
  eq(rawBody(fake.posts[2]), "/home/mythtv/bin/chewbox-ctl.sh upscale toggle")
  answer(nil, "upscale=off\n")
  eq(fake.props.Upscaler, "Off")
end)

test("Toggle Upscaler is a bindable key action", function()
  Properties["Menus: Blue key"] = "Toggle Upscaler"
  ReceivedFromProxy(5002, "PROGRAM_D", {})
  eq(rawBody(fake.posts[1]), "/home/mythtv/bin/chewbox-ctl.sh upscale toggle")
end)

test("helper not installed shows a hint, other modes refused", function()
  CB.Post("ctl:status"); answer(nil, "bash: /home/mythtv/bin/chewbox-ctl.sh: No such file or directory\n")
  assert(fake.props.Upscaler:find("install"), fake.props.Upscaler)
  eq(CB.SetUpscaler("max; reboot"), false)
  eq(CB.Allowed("ctl:perf on"), false)
  eq(CB.Allowed("ctl:upscale on; reboot"), false)
end)

test("late init reads the upscaler state", function()
  OnDriverLateInit()
  assert(has(sent(), "/home/mythtv/bin/chewbox-ctl.sh status"))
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
    if CB.ACTIONS[item] then assert(CB.Allowed(CB.ACTIONS[item]), "action not allowed: " .. item) end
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
    "App Opened", "App Closed", "Recording Started", "Recording Stopped", "Chew Box Online", "Chew Box Offline" }) do
    assert(xml:find("<name>" .. ev .. "</name>", 1, true), "event missing in xml: " .. ev)
  end
end)

print(("chewbox: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
