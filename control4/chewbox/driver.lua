--[[
  Chew Box — Control4 driver for the Chew Box (a Modulus M2 running the Chew Box UI).

  Design (after Kaleidescape's player driver): one media_player proxy, the box
  draws its own on-screen UI, and Control4 sends it remote keys. The remote's
  d-pad and the touchscreen's d-pad both arrive here as proxy commands and go
  to the box as keystrokes, so navigation works in the Chew Box UI and MythTV.
  Inside a streaming app the box itself also acts on some keys: Left/Right
  (and Scan) do the app's Back/Forward too (history back, or a click on the
  app's seek button), Page Up/Down zoom the page. So in apps those keys are
  sent once per press, never repeated while held, and Guide/Favorites (Chrome
  shortcuts there) are not sent at all.

  Transport: HTTP POST to the box's API on port 6555, body cmd=api://<request>.
  That API passes its arguments to a shell, so this driver only ever sends
  requests on the whitelist in Allowed() below, with every argument checked.

  Extra keys (Record, Guide, *, #, colors, channel, DVR) are bound to actions
  through properties, separately for "while playing" and "in menus". The Record
  key is the one that will change when one-button recording is finished: edit
  its property, or ACTIONS["Stream Record"] here.
]]

DRIVER_VERSION = "1.5.0"

local PROXY_BINDING = 5002
local NET_BINDING = 6001
local REQUEST_TIMEOUT_MS = 6000
local LAUNCH_RELEASE_MS = 500     -- app launches: stop waiting for an answer after this
local LAUNCH_REPEAT_MS = 5000     -- the same app asked for again this soon is one launch (a second one restarts it)
local TAP_GUARD_MS = 300          -- START_x and plain x this close together are one press
local CTL_EVERY_N_POLLS = 6       -- re-read the helper status every Nth poll
local MAX_QUEUE = 16
local OFFLINE_AFTER_FAILURES = 3
local HOLD_REPEAT_MS = 220
local HOLD_FIRST_DELAY_MS = 450
local HOLD_MAX_MS = 8000
local DEBUG_AUTO_OFF_MS = 2 * 60 * 60 * 1000
-- While a streaming app is open the box answers Left/Right (and Page Up/Down)
-- itself a moment later with Alt+Left/Right (Ctrl+plus/minus). A key sent in
-- that moment arrives with Alt held: Alt+6 restarts the box. So the next key
-- waits this long after those.
local KEY_GAP_MS = 500
-- Mouse Mode (see "Mouse Mode" below)
local MOUSE_REPEAT_MS = 120       -- a held arrow moves the pointer this often
local MOUSE_STREAK_MS = 300       -- plain arrow presses this close together count as one held key
local MOUSE_SHOWN_MS = 700        -- the box shows the pointer this long after a move (it hides it after 1 s)
local MOUSE_GLIDE_DELAY_MS = 300  -- a held arrow glides (helper 1.4.1 and later) once held this long

CB = CB or {}   -- driver internals, global so the test harness can reach them

------------------------------------------------------------------------------
-- Logging
------------------------------------------------------------------------------
local function dbg(...)
  local mode = (Properties and Properties["Debug"]) or "Off"
  if mode == "Off" then return end
  local parts = {}
  for i = 1, select("#", ...) do parts[#parts + 1] = tostring(select(i, ...)) end
  local line = "[Chew Box] " .. table.concat(parts, " ")
  if mode == "Print" or mode == "Print and log" then print(line) end
  if (mode == "Log" or mode == "Print and log") and C4.ErrorLog then C4:ErrorLog(line) end
end
CB.dbg = dbg

------------------------------------------------------------------------------
-- What the box accepts. Keep this list exact: anything else is refused.
------------------------------------------------------------------------------
local function set(list)
  local t = {}
  for _, v in ipairs(list) do t[v] = true end
  return t
end

-- api://key.<name> names, as the box's API defines them.
local KEYS = set({
  "left", "right", "up", "down", "menu", "enter", "exit", "home", "info", "guide",
  "play", "pause", "playpause", "stop", "forward", "backward", "comskip", "comskipback",
  "pgup", "pgdn", "subtitles", "streamrecord", "timesave", "appexit", "tab", "delete",
  "chanfav", "chan+", "chan-", "mute", "vol+", "vol-",
  "0", "1", "2", "3", "4", "5", "6", "7", "8", "9",
})

-- Requests with no argument.
local FIXED = set({
  "state.playback", "get.apps:video", "sys.svrversion",
  "jump.browseweb", "jump.dvr.recorded", "search.global.UI",
  "play.stop", "sys.restart.MFE",
})

-- Chew Box settings helper (chew-box/scripts/chewbox-ctl.sh). The box's server
-- runs these as plain shell commands, so only these exact strings are sent.
-- It lives in our own folder: /home/mythtv/bin is the box's /opt/System/bin.
local CTL_PATH = "/home/mythtv/chewbox/bin/chewbox-ctl.sh"
local CTL = set({ "ctl:status", "ctl:upscale on", "ctl:upscale off", "ctl:upscale toggle", "ctl:front", "ctl:rec",
  "ctl:mythtv", "ctl:stop", "ctl:player stop", "ctl:player play", "ctl:player pause", "ctl:glide up", "ctl:glide down",
  "ctl:glide left", "ctl:glide right", "ctl:glide stop" })
-- "ctl:open <library id>": the helper plays a library item (the Chew Box player,
-- or the box's own when that is switched off). Its answer is "open=<id>".
local function ctlOpen(req)
  local id = type(req) == "string" and req:match("^ctl:open (%d+)$")
  return id ~= nil and #id <= 9
end
-- helper commands whose answer is not the status list
local CTL_NO_STATUS = set({ "ctl:front", "ctl:mythtv", "ctl:stop", "ctl:player stop", "ctl:player play",
  "ctl:player pause", "ctl:glide up", "ctl:glide down", "ctl:glide left", "ctl:glide right", "ctl:glide stop" })

-- The box's pointer (Mouse Mode): mouse.<direction> moves it 10 px, with
-- 2x/4x/8x 20/40/80 px; mouse.click clicks the left button where it is;
-- mouse.setxy?X,Y puts it at X,Y. Only these exact strings are sent.
local MOUSE = set({ "mouse.click", "mouse.setxy?960,540" })
for _, d in ipairs({ "up", "down", "left", "right" }) do
  for _, sp in ipairs({ "", "2x", "4x", "8x" }) do MOUSE["mouse." .. d .. sp] = true end
end

local function Allowed(req)
  if type(req) ~= "string" or #req > 80 then return false end
  if FIXED[req] or CTL[req] or MOUSE[req] then return true end
  if ctlOpen(req) then return true end
  local k = req:match("^key%.(.+)$")
  if k then return KEYS[k] == true end
  local app = req:match("^play%.app:(.+)$")
  if app then return app:match("^%w+$") ~= nil and #app <= 40 and app ~= "stop" end
  local id = req:match("^play%.movies:(.+)$")
  if id then return id:match("^%d+$") ~= nil and #id <= 9 end
  return false
end
CB.Allowed = Allowed

------------------------------------------------------------------------------
-- Action catalog for bindable keys and the "Run Action" command.
-- Names must match the LIST items in driver.xml (tools/gen_chewbox_xml.py).
------------------------------------------------------------------------------
local MOUSE_TOGGLE = "mouse mode"   -- the Mouse Mode action: handled by the driver, never sent
CB.LOCAL_ACTIONS = { [MOUSE_TOGGLE] = true }
local ACTIONS = {
  ["No action"]         = false,
  ["Stream Record"]     = "key.streamrecord",   -- TODO(record): one-button Record lands here
  ["Time Save"]         = "key.timesave",
  ["Home"]              = "key.home",
  ["Back"]              = "key.exit",
  ["Menu"]              = "key.menu",
  ["OK"]                = "key.enter",
  ["Info"]              = "key.info",
  ["Guide"]             = "key.guide",
  ["Subtitles"]         = "key.subtitles",
  ["Page Up"]           = "key.pgup",
  ["Page Down"]         = "key.pgdn",
  ["Skip Ahead"]        = "key.comskip",
  ["Skip Back"]         = "key.comskipback",
  ["Play/Pause"]        = "key.playpause",
  ["Stop"]              = "key.stop",
  ["Exit App"]          = "key.appexit",
  ["Web Browser"]       = "jump.browseweb",
  ["MythTV Search"]     = "search.global.UI",
  ["MythTV Recordings"] = "jump.dvr.recorded",
  ["Favorites"]         = "key.chanfav",
  ["Delete"]            = "key.delete",
  ["Tab"]               = "key.tab",
  ["Toggle Upscaler"]   = "ctl:upscale toggle",
  ["Mouse Mode"]        = MOUSE_TOGGLE,
}
CB.ACTIONS = ACTIONS

-- Keys that do harm inside a streaming app (its Chrome window has focus):
-- Ctrl+G opens Chrome's find bar, which then swallows the arrow keys;
-- Ctrl+N opens a second browser window over the app.
local NOT_IN_APPS = set({ "key.guide", "key.chanfav" })
-- Keys the box answers itself while an app is open (see KEY_GAP_MS).
local GAP_AFTER = set({ "key.left", "key.right", "key.backward", "key.forward", "key.pgup", "key.pgdn" })
-- Held keys that repeat, except inside an app: there the box turns every
-- press into Back/Forward or a zoom step (its own remote sends one per hold).
local ONCE_IN_APPS = set({ "LEFT", "RIGHT", "SCAN_FWD", "SCAN_REV", "PAGE_UP", "PAGE_DOWN" })
-- While an app that is being recorded is in front these would act on the
-- recording: Left/Right/Scan/Page become the box's Back/Forward/zoom there,
-- Play/Pause/Stop pause the recorded stream, and Skip sends End/Home (a web
-- player's jump to the end or start). They are not sent then, from a button or
-- from an action bound to one. Up/Down/OK/Back and digits still are (to answer
-- an app's "Are you still watching?", say). Normally the box hides the app
-- behind MythTV once its recording starts: then these reach MythTV and are sent.
local NOT_WHILE_RECORDING = set({ "LEFT", "RIGHT", "SCAN_FWD", "SCAN_REV", "PAGE_UP", "PAGE_DOWN",
  "PLAY", "PAUSE", "STOP", "PLAYPAUSE", "PLAY_PAUSE", "SKIP_FWD", "SKIP_REV" })
local REC_UNSAFE = set({ "key.left", "key.right", "key.forward", "key.backward", "key.pgup", "key.pgdn",
  "key.play", "key.pause", "key.playpause", "key.comskip", "key.comskipback" })

-- Proxy command -> bindable key label (property "Playing: <label> key" / "Menus: <label> key").
local BOUND_KEYS = {
  RECORD = "Record",
  GUIDE = "Guide",
  INFO = "Info",
  STAR = "*",
  POUND = "#",
  PROGRAM_A = "Red",
  PROGRAM_B = "Green",
  PROGRAM_C = "Yellow",
  PROGRAM_D = "Blue",
  PULSE_CH_UP = "Channel Up",
  CH_UP = "Channel Up",
  PULSE_CH_DOWN = "Channel Down",
  CH_DOWN = "Channel Down",
  DVR = "DVR",
  PVR = "DVR",          -- the name the remote's DVR button arrives under
}
CB.BOUND_KEYS = BOUND_KEYS

-- Proxy commands with a fixed meaning.
local FIXED_KEYS = {
  UP = "key.up", DOWN = "key.down", LEFT = "key.left", RIGHT = "key.right",
  ENTER = "key.enter", OK = "key.enter", SELECT = "key.enter",
  CANCEL = "key.exit", BACK = "key.exit", EXIT = "key.exit",
  MENU = "key.menu",
  STOP = "key.stop",
  PLAYPAUSE = "key.playpause", PLAY_PAUSE = "key.playpause",
  SKIP_FWD = "key.comskip", SKIP_REV = "key.comskipback",
  SCAN_FWD = "key.forward", SCAN_REV = "key.backward",
  PAGE_UP = "key.pgup", PAGE_DOWN = "key.pgdn",
}
for i = 0, 9 do FIXED_KEYS["NUMBER_" .. i] = "key." .. i end
CB.FIXED_KEYS = FIXED_KEYS

-- Keys that repeat while a touchscreen button is held (START_x ... STOP_x).
local HOLDABLE = set({ "UP", "DOWN", "LEFT", "RIGHT", "SCAN_FWD", "SCAN_REV", "PAGE_UP", "PAGE_DOWN" })

------------------------------------------------------------------------------
-- State
------------------------------------------------------------------------------
local S = {
  power = false,
  online = nil,           -- nil until the first answer or failure streak
  failures = 0,
  playback = "unknown",   -- playing | paused | stopped | app | unknown
  engine = "",            -- MFE | MAV | Mpv | music | app | CB (the Chew Box player) | ""
  app = "",
  recording = false,
  recApp = "",
  recByHelper = false,    -- true once chewbox-ctl.sh reports recordings (it reads the process list)
  altPlay = false,        -- the helper's last "altplay=": a library video plays in the box's Mpv
                          -- or the Chew Box player
  cbPlay = "",            -- the helper's last "cbplay=": playing | paused | busy (getting ready,
                          -- or saving after) | "" (the Chew Box player not running)
  appOpen = false,        -- the helper's last "appopen=": an app window is open
  front = nil,            -- the helper's "front=" (app | mythtv | home | player | other) from
                          -- this poll round; nil when not asked or no answer (see CB.InApp)
  statusText = "",
  apps = {},
  appsFallback = false, -- apps is the standard list: the box listed none
  mouse = false,        -- Mouse Mode: the arrows move the box's pointer, OK clicks
  ctlVersion = nil,     -- the helper's "version=" ("1.4.1"); nil until it answers
}
CB.S = S

local queue, busy = {}, false
local pending = {}        -- ticket -> finish fn (for ReceivedAsync delivery)
local pollTimer, pollInFlight = nil, false
local pollWaiters, pollCount = {}, 0
local recFails = 0        -- helper answers (ctl:rec) missed in a row, while polling
local pollAgain = false   -- a key's refresh came while a poll was still out: one more after it
local keySent, keySeq = 0, 0   -- Play/Pause keys sent / answered by the box
local hold = nil          -- { cmd=, req=, timer=, started= }
local debugTimer = nil

------------------------------------------------------------------------------
-- Timers (C4:SetTimer on OS 3; wrapped so tests can drive them)
------------------------------------------------------------------------------
local function startTimer(ms, fn, rpt)
  if C4.SetTimer then return C4:SetTimer(ms, fn, rpt or false) end
  return nil
end
local function stopTimer(t)
  if t and t.Cancel then t:Cancel() end
  return nil
end

------------------------------------------------------------------------------
-- Address
------------------------------------------------------------------------------
local function ValidHost(h)
  if type(h) ~= "string" or h == "" or #h > 253 then return false end
  return h:match("^[%w%.%-]+$") ~= nil
end
CB.ValidHost = ValidHost

function CB.Host()
  local ip = Properties and Properties["IP Address"] or ""
  ip = (ip or ""):gsub("^%s+", ""):gsub("%s+$", "")
  if ValidHost(ip) then return ip end
  if C4.GetBindingAddress then
    local b = C4:GetBindingAddress(NET_BINDING)
    if ValidHost(b) then return b end
  end
  return nil
end

function CB.BaseURL()
  local host = CB.Host()
  if not host then return nil end
  local port = tonumber(Properties and Properties["API Port"]) or 6555
  if port < 1 or port > 65535 then port = 6555 end
  return "http://" .. host .. ":" .. math.floor(port) .. "/"
end

------------------------------------------------------------------------------
-- HTTP
------------------------------------------------------------------------------
local function urlencode(s)
  return (s:gsub("[^%w%-%._~]", function(c) return string.format("%%%02X", c:byte()) end))
end
CB.urlencode = urlencode

-- Post one whitelisted request; cb(ok, body) runs exactly once.
function CB.Post(req, cb)
  cb = cb or function() end
  if not Allowed(req) then
    dbg("refused request", req)
    cb(false, "refused")
    return false
  end
  local url = CB.BaseURL()
  if not url then
    CB.SetStatus("Set the IP Address property")
    cb(false, "no address")
    return false
  end

  local done, watchdog, ticket = false, nil, nil
  local function finish(ok, body)
    if done then return end
    done = true
    watchdog = stopTimer(watchdog)
    if ticket then pending[ticket] = nil end
    CB.NoteResult(ok)
    if ok and CTL[req] and not CTL_NO_STATUS[req] then
      if req ~= "ctl:rec" then CB.ApplyCtl(body) end
      CB.ApplyRec(body)
    end
    cb(ok, body or "")
  end

  -- play.app and the web browser only answer when the app is closed again,
  -- so those count as sent after a short wait and never hold up the keys.
  local launches = req:match("^play%.app:") ~= nil or req == "jump.browseweb"
  if launches then
    watchdog = startTimer(LAUNCH_RELEASE_MS, function()
      if done then return end
      done = true
      watchdog = nil
      if ticket then pending[ticket] = nil end
      cb(true, "sent")
    end)
  else
    watchdog = startTimer(REQUEST_TIMEOUT_MS, function() dbg("timeout", req) finish(false, "timeout") end)
  end
  dbg("->", req)
  local cmdText = (CTL[req] or ctlOpen(req)) and (CTL_PATH .. " " .. req:sub(5)) or ("api://" .. req)
  local body = "cmd=" .. urlencode(cmdText)
  local headers = { ["Content-Type"] = "application/x-www-form-urlencoded" }
  local ok, ret = pcall(function()
    return C4:urlPost(url, body, headers, true, function(_ticket, data, code, _hdrs, err)
      finish(code == 200 and (err == nil or err == ""), data)
    end)
  end)
  if not ok then
    dbg("urlPost error", ret)
    finish(false, "error")
    return false
  end
  if type(ret) == "number" and not done then
    ticket = ret
    pending[ticket] = function(data, code, err) finish(code == 200 and (err == nil or err == ""), data) end
  end
  return true
end

-- Older OS versions deliver async answers here instead of to the callback.
function ReceivedAsync(ticketId, strData, responseCode, tHeaders, strError)
  local f = pending[ticketId]
  if f then f(strData, responseCode, strError) end
end

-- Ordered send for keys and actions: one in flight at a time so a fast run
-- of d-pad presses reaches the box in the order it was pressed.
function CB.Send(req, cb)
  if not Allowed(req) then
    dbg("refused request", req)
    return false
  end
  if #queue >= MAX_QUEUE then table.remove(queue, 1) end
  queue[#queue + 1] = { req = req, cb = cb }
  CB.Pump()
  return true
end

function CB.Pump()
  if busy or #queue == 0 then return end
  busy = true
  local item = table.remove(queue, 1)
  CB.Post(item.req, function(ok, body)
    if item.cb then item.cb(ok, body) end
    if GAP_AFTER[item.req] and CB.InApp()
       and startTimer(KEY_GAP_MS, function() busy = false CB.Pump() end) then
      return
    end
    busy = false
    CB.Pump()
  end)
end

function CB.QueueLength() return #queue + (busy and 1 or 0) end

------------------------------------------------------------------------------
-- Status, variables, events
------------------------------------------------------------------------------
local function setVar(name, value)
  if C4.SetVariable then C4:SetVariable(name, value) end
end
local function fire(name)
  dbg("event", name)
  if C4.FireEvent then C4:FireEvent(name) end
end
CB.Fire = fire

function CB.SetStatus(text)
  if S.statusText == text then return end
  S.statusText = text
  if C4.UpdateProperty then C4:UpdateProperty("Status", text) end
end

function CB.NoteResult(ok)
  if ok then
    S.failures = 0
    if S.online ~= true then
      local was = S.online
      S.online = true
      setVar("ONLINE", "1")
      if was == false then fire("Chew Box Online") end
      CB.RefreshStatusText()
    end
  else
    S.failures = S.failures + 1
    if S.failures >= OFFLINE_AFTER_FAILURES and S.online ~= false then
      local was = S.online
      S.online = false
      setVar("ONLINE", "0")
      if was == true then fire("Chew Box Offline") end
      CB.SetStatus("Offline: not answering at " .. (CB.BaseURL() or "no address"))
    end
  end
end

function CB.RefreshStatusText()
  if S.online == false then return end
  local t = "Online"
  if S.app ~= "" then t = t .. ", " .. S.app .. " open"
  elseif S.playback == "playing" then t = t .. ", playing"
  elseif S.playback == "paused" then t = t .. ", paused" end
  if S.recording then t = t .. ", recording" .. (S.recApp ~= "" and (" " .. S.recApp) or "") end
  if S.mouse then t = t .. ", Mouse Mode" end
  CB.SetStatus(t)
end

------------------------------------------------------------------------------
-- Playback status. The box answers state.playback with one line, e.g.
--   "Video Playback is active (MFE)"            "Video Playback is paused (MFE)"
--   "Video Playback is active (App open: Netflix:0)"
--   "Video Playback is stopped (App open: Hulu:0, App Recording: Hulu:0)"
--   "Music Playback is active (playing: Album/Song.mp3)"
--   "Playback is stopped"
-- An app that records always reads "stopped" with "App open" and "App
-- Recording": when its recording starts the box brings MythTV to the front (at
-- its list of apps) and moves the app behind it, where it records. So that
-- app is not on screen and the remote's keys reach MythTV, not the app (seen
-- on the box). It is reported as no app, stopped, recording.
------------------------------------------------------------------------------
function CB.ParsePlayback(txt)
  txt = (txt or ""):gsub("^%s+", ""):gsub("%s+$", "")
  local r = { playback = "unknown", engine = "", app = "", recording = false, recApp = "" }
  local word = txt:match(" is (%a+)")
  if word == "active" then r.playback = "playing"
  elseif word == "paused" then r.playback = "paused"
  elseif word == "stopped" then r.playback = "stopped" end

  local app = txt:match("App open: ([^,%)]+)")
  local rec = txt:match("App Recording: ([^,%)]+)")
  -- the box prints the app as "Netflix:0" (name:window index)
  local function clean(n) return (n:gsub("%s+$", ""):gsub(":%d+$", "")) end
  if app then r.app = clean(app) end
  if rec then r.recording = true; r.recApp = clean(rec) end

  if txt:find("(MFE)", 1, true) then r.engine = "MFE"
  elseif txt:find("(MAV)", 1, true) then r.engine = "MAV"
  elseif txt:find("(Mpv)", 1, true) then r.engine = "Mpv"
  elseif txt:find("playing: ", 1, true) then r.engine = "music"
  elseif r.app ~= "" then r.engine = "app" end

  if r.app ~= "" and word == "stopped" then
    r.app, r.engine = "", ""       -- recording behind MythTV (see above)
  elseif r.app ~= "" then
    r.playback = "app"
  end
  return r
end

-- The box's status script leaves mpv out, so a film in the Chew Box player
-- reads "Playback is stopped" there. The helper's "cbplay=" says whether it
-- plays or is paused: then that is the state (engine CB), so PLAYBACK_STATE,
-- the Playback events, the status text and the "Playing:" keys follow it.
function CB.WithOurPlayer(r)
  if r.playback == "stopped" and r.app == "" and (S.cbPlay == "playing" or S.cbPlay == "paused") then
    r.playback, r.engine = S.cbPlay, "CB"
  end
  return r
end

-- (no CB: the Chew Box player brings the home screen back itself)
local VIDEO_ENGINE = { MFE = true, MAV = true, Mpv = true }
function CB.ApplyStatus(r)
  -- A line with no state word ("Video Playback is " while the video player
  -- starts or exits) says nothing new: keep what we knew.
  if r.playback == "unknown" then return end
  local prev = { playback = S.playback, app = S.app, recording = S.recording, engine = S.engine }
  local first = not S.seen      -- first answer since the driver started: no events
  S.seen = true
  S.playback, S.engine, S.app = r.playback, r.engine, r.app
  -- the helper's answer (process list) wins over the status line's "App Recording"
  if not S.recByHelper then S.recording, S.recApp = r.recording, r.recApp end

  if prev.playback ~= S.playback then
    setVar("PLAYBACK_STATE", S.playback)
    if not first then
      if S.playback == "playing" then fire("Playback Started")
      elseif S.playback == "paused" then fire("Playback Paused")
      elseif S.playback == "stopped" and (prev.playback == "playing" or prev.playback == "paused") then
        fire("Playback Stopped")
      end
    end
  end
  if prev.app ~= S.app then
    setVar("CURRENT_APP", S.app)
    if not first then
      if S.app ~= "" then fire("App Opened") else fire("App Closed") end
    end
    -- another window is in front now: the arrows go back to being keys
    if S.mouse then CB.SetMouseMode("off") end
  end
  if prev.recording ~= S.recording then CB.RecordingChanged(first) end
  -- When a video ends the box leaves its old MythTV menu in front: bring the
  -- Chew Box home screen back so the remote lands on it.
  if not first and S.power and VIDEO_ENGINE[prev.engine] and S.app == ""
     and (prev.playback == "playing" or prev.playback == "paused") and S.playback == "stopped" then
    CB.Post("ctl:front")
  end
  CB.RefreshStatusText()
end

function CB.RecordingChanged(quiet)
  setVar("RECORDING", S.recording and "1" or "0")
  setVar("RECORDING_APP", S.recApp)
  if not quiet then
    if S.recording then fire("Recording Started") else fire("Recording Stopped") end
  end
end

-- chewbox-ctl.sh (1.4.0 and later) lists running stream recordings from the
-- process list: "recording=Netflix:0,Hulu:1", empty when none. The box's own
-- status line can't be trusted for this: it keeps "App Recording" after a
-- recording ended, names one app only, and loses a recording whose app window
-- was closed. Returns nil when the answer has no such line (older helper).
-- The same answer has "altplay=1" while a library video plays in the box's
-- other player (Mpv) or the Chew Box player, which the box's status line
-- reports as stopped, and "cbplay=" (helper 1.5.0) for the Chew Box player's own
-- state.
function CB.ApplyRec(body)
  local alt = (body or ""):match("altplay=(%d)")
  if alt then S.altPlay = alt == "1" end
  local cp = (body or ""):match("cbplay=(%a*)")
  if cp then S.cbPlay = cp end
  local open = (body or ""):match("appopen=(%d)")
  if open then S.appOpen = open == "1" end
  local fr = (body or ""):match("front=(%a*)")
  if fr then S.front = fr ~= "" and fr or nil end
  local list = (body or ""):match("recording=([^\r\n]*)")
  if not list then return nil end
  list = list:gsub("%s+$", "")
  local first = list:match("^([^,]+)") or ""
  local rec, app = list ~= "", (first:gsub(":%d+$", ""))
  -- the first answer replaces what the status line said: no event for that
  local quiet = not S.recByHelper
  S.recByHelper = true
  if rec ~= S.recording or app ~= S.recApp then
    local changed = rec ~= S.recording
    S.recording, S.recApp = rec, app
    if changed then CB.RecordingChanged(quiet) else setVar("RECORDING_APP", app) end
    CB.RefreshStatusText()
  end
  return rec
end

-- chewbox-ctl.sh answers with key=value lines, e.g. "upscale=on".
function CB.ApplyCtl(body)
  local ver = (body or ""):match("version=(%d+%.%d+%.%d+)")
  if ver then S.ctlVersion = ver end
  local up = (body or ""):match("upscale=(%S+)")
  local shown
  if up == "on" then shown = "On"
  elseif up == "off" then shown = "Off"
  elseif up == "n/a" then shown = "Not available"
  else shown = "Unknown (install chewbox-ctl.sh on the box)" end
  if S.upscaler ~= shown then
    S.upscaler = shown
    if C4.UpdateProperty then C4:UpdateProperty("Upscaler", shown) end
    setVar("UPSCALER", up == "on" and "1" or "0")
  end
  return up
end

function CB.SetUpscaler(mode)
  local m = (mode or ""):lower()
  if m ~= "on" and m ~= "off" and m ~= "toggle" then dbg("bad upscaler mode", mode) return false end
  return CB.Send("ctl:upscale " .. m)
end

-- Is an app window in front (and so gets the remote's keys)? The helper says
-- which window has the keyboard ("front=", asked in the same poll round as the
-- status line). Without that answer the status line tells: an app in front
-- reads "active (App open: ...)"; an app that records reads "stopped", and is
-- behind MythTV (see CB.ParsePlayback). The helper is needed for the rare case
-- of a recorded app brought back in front: the box's line still says "stopped".
function CB.InApp()
  if S.front ~= nil then return S.front == "app" end
  return S.engine == "app"
end

-- (S.altPlay: the helper says a library video plays in the Chew Box player or
-- the box's Mpv, which the box's status line reports as stopped)
function CB.InPlaybackMode()
  return S.playback == "playing" or S.playback == "paused" or S.playback == "app" or CB.InApp() or S.altPlay
end

-- A stream recording runs, as the helper reads it from the process list.
-- Without the helper only the status line is left, and that keeps reporting
-- "App Recording" for an app that recorded once: so nothing is refused then.
local function recConfirmed() return S.recording and S.recByHelper end
local function recordingInApp() return recConfirmed() and CB.InApp() end

------------------------------------------------------------------------------
-- Polling
------------------------------------------------------------------------------
local POLL_MS = {
  ["Off"] = 0,
  ["Every 2 seconds"] = 2000,
  ["Every 5 seconds"] = 5000,
  ["Every 10 seconds"] = 10000,
  ["Every 30 seconds"] = 30000,
}

-- again: a refresh that must read the box after now (PollSoon, after a key): asked
-- while a poll is still out (its helper answer may have been read before the key),
-- one more poll follows that one.
function CB.PollOnce(cb, again)
  if pollInFlight then
    if cb then pollWaiters[#pollWaiters + 1] = cb
    elseif again then pollAgain = true end
    return
  end
  pollInFlight = true
  local seq, idle = keySent, keySent == keySeq
  local hadApp = S.app ~= "" or S.appOpen
  -- One poll at a time, up to its last answer (the helper's too): a poll that starts
  -- meanwhile waits for this one, so an older state is never applied after a newer.
  local function apply(r)
    -- only an answer asked for after the last Play/Pause was acknowledged counts
    if idle and seq == keySent then S.expect = nil end
    CB.ApplyStatus(r)
  end
  CB.Post("state.playback", function(ok, body)
    local function done()
      pollInFlight = false
      if cb then cb(ok) end
      local w = pollWaiters
      pollWaiters = {}
      for _, f in ipairs(w) do f(ok) end
      if pollAgain then pollAgain = false CB.PollOnce(nil, true) end
    end
    if ok then
      local r = CB.ParsePlayback(body)
      -- an older "front=" doesn't describe this status line: the helper's
      -- answer below (when asked) gives a fresh one
      S.front = nil
      -- recordings only start in an app, and outlive it until their timer ends;
      -- whoever waits for this poll (a command about to act) gets the helper's
      -- answer too. A failed answer leaves no stale "a video plays in Mpv".
      local waited = cb ~= nil or #pollWaiters > 0
      -- (the line's "App Recording" alone is not trusted, but worth asking about:
      -- a recording app is behind MythTV, so no app shows in front then)
      -- (and while it said a video plays in Mpv or the Chew Box player: until it ends)
      -- (and while the room is on and the line says nothing plays: a film in the
      -- Chew Box player, or in the box's Mpv, reads "stopped" there, also one
      -- started on the home screen, which Control4 hears nothing of)
      -- The line is applied with the helper's answer, so it counts our player too.
      -- A helper answer missed once (slow, or lost) keeps what it said last, so a film
      -- in the Chew Box player doesn't read stopped and then playing again; missed
      -- twice in a row, nothing of it is kept (no stale "a video plays in Mpv").
      if S.recByHelper and (waited or hadApp or r.app ~= "" or S.appOpen or S.recording or r.recording or S.altPlay
                            or (S.power and r.playback == "stopped")) then
        CB.Post("ctl:rec", function(okRec)
          if okRec then
            recFails = 0
          else
            recFails = recFails + 1
            if recFails >= 2 then S.altPlay, S.cbPlay = false, "" end
          end
          apply(CB.WithOurPlayer(r))
          done()
        end)
        return
      end
      apply(r)
    end
    done()
  end)
  -- the upscaler can also be switched on screen: re-read it now and then
  pollCount = pollCount + 1
  if pollCount % CTL_EVERY_N_POLLS == 0 then CB.Post("ctl:status") end
end

function CB.PollSoon(ms)
  startTimer(ms or 400, function() CB.PollOnce(nil, true) end)
end

function CB.StartPolling()
  pollTimer = stopTimer(pollTimer)
  local ms = POLL_MS[Properties["Status Polling"] or ""] or 5000
  if ms == 0 then return end
  if not S.power and ms < 30000 then ms = 30000 end   -- idle rooms poll slowly
  pollTimer = startTimer(ms, function() CB.PollOnce() end, true)
end

------------------------------------------------------------------------------
-- Apps
------------------------------------------------------------------------------
-- get.apps:video answers with JSON objects like {"type":"video","name":"Netflix","logofile":"..."}
-- inside a manifest that has a "name" of its own ("ModulusStreamApps"): only
-- names that follow a "type" are apps.
function CB.ParseApps(body)
  local names, seen = {}, {}
  for name in (body or ""):gmatch('"type"%s*:%s*"[^"]*"%s*,%s*"name"%s*:%s*"([^"]*)"') do
    if name:match("^[%w &+]+$") and name:match("%w") and #name <= 40 and not seen[name] then
      seen[name] = true
      names[#names + 1] = name
    end
  end
  table.sort(names, function(a, b) return a:lower() < b:lower() end)
  return names
end

-- On the real box (Dec 2026) get.apps:video answered with the manifest's own
-- name and no app in it. Then the names that found a launcher there stand in
-- (the home screen's tiles, plus YouTube TV), so Launch App still offers a
-- list; the box is asked again the next time Composer opens the list.
CB.FALLBACK_APPS = { "Amazon", "AppleTV", "Disney", "Hulu", "Max", "Netflix", "Paramount", "YouTube", "YouTubeTV" }

function CB.RefreshApps(cb)
  CB.Post("get.apps:video", function(ok, body)
    if ok then
      local list = CB.ParseApps(body)
      if #list > 0 then
        S.apps, S.appsFallback = list, false
        if C4.UpdateProperty then C4:UpdateProperty("Installed Apps", table.concat(list, ", ")) end
      elseif #S.apps == 0 or S.appsFallback then
        S.apps, S.appsFallback = {}, true
        for i, n in ipairs(CB.FALLBACK_APPS) do S.apps[i] = n end
        if C4.UpdateProperty then
          C4:UpdateProperty("Installed Apps", "(the box listed none; standard list) " .. table.concat(S.apps, ", "))
        end
      end
    end
    if cb then cb(ok) end
  end)
end

-- The box finds an app by its launcher FILE name (modulus-Disney+.sh), while
-- get.apps lists the name inside it ("Disneyplus", "YouTube TV"). Spaces go,
-- and a trailing "plus" goes, so the word matches the file name.
-- file name unlike the listed name; the box matches the word against the launcher's path, any case
local LAUNCH_AS = { playstationvue = "PSVue", sundancenow = "Sundance", ["at&ttvnow"] = "ATT" }
function CB.LaunchName(name)
  name = (name or ""):gsub("%s+", "")
  if LAUNCH_AS[name:lower()] then return LAUNCH_AS[name:lower()] end
  if not name:match("^%w+$") then return nil end
  if LAUNCH_AS[name:lower()] then return LAUNCH_AS[name:lower()] end
  local stem = name:match("^(%w-)[Pp][Ll][Uu][Ss]$")
  if stem and #stem >= 3 then name = stem end
  return name
end

-- Runs go() unless a stream recording runs, asking the helper fresh first
-- (recordings end on a timer). When refused, the event lets programming tell
-- the room why, and refused() (if given) undoes what the caller set up.
-- Without the helper nothing is refused (see recConfirmed).
-- The Chew Box player plays in front of everything (mpv, on top), and the box's
-- app launcher and MythTV's screens don't end it: before those, it is ended
-- through the helper (which saves its place), in the order of the requests.
-- With nothing of ours playing the helper does nothing.
function CB.StopOurPlayer()
  if S.recByHelper then CB.Send("ctl:player stop") end
end

local function unlessRecording(what, go, refused)
  local function check()
    if recConfirmed() then
      dbg("not " .. what .. " - recording", S.recApp)
      fire("Refused While Recording")
      if refused then refused() end
      return
    end
    go()
  end
  if S.recByHelper then CB.Post("ctl:rec", check) else check() end
end

-- Opening an app first closes the open one (the box's "app -k"), and on this
-- box that happens even while it is being recorded. So no launch while a
-- stream recording runs.
local lastLaunch = { name = nil, timer = nil }
function CB.LaunchApp(name)
  local launch = CB.LaunchName(name)
  if not launch then dbg("bad app name", name) return false end
  if lastLaunch.name == launch then dbg("already opening", launch) return true end
  -- a second press while the helper is still asked is the same launch
  lastLaunch.name = launch
  lastLaunch.timer = stopTimer(lastLaunch.timer)
  lastLaunch.timer = startTimer(LAUNCH_REPEAT_MS, function() lastLaunch.name = nil end)
  unlessRecording("opening " .. launch, function()
    CB.StopOurPlayer()
    CB.Send("play.app:" .. launch, function(ok)
      if ok then CB.PollSoon(4000) end   -- the box tells us when the app is really open
    end)
  end, function()
    lastLaunch.timer = stopTimer(lastLaunch.timer)
    lastLaunch.name = nil
  end)
  return true
end

-- The web browser is the box's app launcher too (a second app window over the
-- one in front). What starting and closing it does to a running recording is
-- not known, so it is not opened while one runs either.
function CB.OpenBrowser()
  unlessRecording("opening the web browser", function() CB.StopOurPlayer() CB.Send("jump.browseweb") end)
  return true
end

-- Library items. Every play by the box's player starts with "app -k", which
-- closes the open app window (the home screen is not one, it stays); the Chew
-- Box player closes it too. During a stream recording that window is the one
-- being recorded, and its recorder would go on recording a closed window: so
-- not while a recording runs. With the helper the item goes through it
-- ("open"): it plays in the Chew Box player (mpv: sound through PipeWire, the
-- screen at the film's own rate, the box's bookmarks), the way the home screen
-- plays it, or in the box's player if that is what the box is set to.
-- The helper not heard from yet (the box was still starting when the driver
-- did): it is asked first ("rec": no database, quick), so the item still goes
-- to the Chew Box player. The box's player gets it only when the box answers
-- with no helper there; with no answer at all nothing is sent (the box is busy
-- or stuck, and the box's player would only wait on it too).
function CB.PlayItem(id)
  CB.PollOnce(function()
    local function go()
      if recConfirmed() then
        dbg("not playing item", id, "- recording", S.recApp)
        fire("Refused While Recording")
        return
      end
      if S.recByHelper then
        CB.Send("ctl:open " .. id, function(ok, body)
          -- a video plays from now on (the "Playing:" keys apply), until the helper says otherwise
          if ok and (body or ""):match("open=%d") then S.altPlay = true CB.PollSoon(3000) end
        end)
      else
        CB.Send("play.movies:" .. id)
      end
    end
    if S.recByHelper then go() return end
    CB.Post("ctl:rec", function(ok)
      if ok or S.recByHelper then go() else dbg("not playing item", id, "- no answer from the box") end
    end)
  end)
  return true
end

-- "Stop Playback" closes an open app at once, with no question asked. During a
-- stream recording that leaves the recorder running on a dead window, so it is
-- refused then. (The box offers no early stop either: its launcher, which would
-- ask before Exit App ends a recording, exits once the recording has started.
-- A recording ends on its timer.)
function CB.StopPlayback()
  CB.PollOnce(function()
    if recConfirmed() then
      dbg("Stop Playback refused: recording", S.recApp)
      fire("Refused While Recording")
      return
    end
    CB.StopOurPlayer()
    CB.Send("play.stop")
  end)
  return true
end

------------------------------------------------------------------------------
-- Keys
------------------------------------------------------------------------------
function CB.BindingFor(label)
  local mode = CB.InPlaybackMode() and "Playing" or "Menus"
  return Properties[mode .. ": " .. label .. " key"] or "No action"
end

-- The box's Stop (key.stop) ends MythTV and its video player, not its other
-- player (Mpv), which plays files the first can't index: a stream recording
-- still being written or not yet indexed, or one that was cut off, nor the
-- Chew Box player. The helper ends either (Mpv the box's own way, movie-play
-- -k; ours keeping the position) when one plays, and does nothing otherwise.
function CB.SendStop()
  if S.recByHelper then CB.Post("ctl:stop") end
  return CB.Send("key.stop")
end

-- Home ends whatever plays (the box's Home script kills the players). The Chew
-- Box player is ended through the helper first, the same way as Stop: it saves
-- its place and puts the screen back itself, and a play still getting ready
-- (no mpv yet for Home to kill) is called off rather than starting over the
-- home screen a moment later. With nothing of ours playing the helper does
-- nothing.
function CB.SendHome()
  if S.recByHelper then CB.Post("ctl:stop") end
  return CB.Send("key.home")
end

function CB.RunAction(name)
  local req = ACTIONS[name]
  if req == nil then dbg("unknown action", name) return false end
  if req == false then return true end
  if req == MOUSE_TOGGLE then return CB.SetMouseMode("toggle") end
  if NOT_IN_APPS[req] and CB.InApp() then dbg("not sent inside an app:", req) return false end
  if REC_UNSAFE[req] and recordingInApp() then dbg("not sent while the app is recording:", req) return true end
  if req == "key.stop" then return CB.SendStop() end
  if req == "key.home" then return CB.SendHome() end
  if req == "jump.browseweb" then return CB.OpenBrowser() end
  if req == "jump.dvr.recorded" or req == "search.global.UI" then CB.StopOurPlayer() end
  -- MythTV changes screen through its network port without coming forward:
  -- bring its window in front of the home screen first
  if req == "jump.dvr.recorded" then CB.Send("ctl:mythtv") end
  return CB.SendKey(req)
end

-- PLAY and PAUSE both send the box's play/pause toggle. When the box says
-- MythTV is already in the asked-for state, don't toggle it back out.
-- Only MythTV and the video player report "paused"; apps and music don't, so
-- there the toggle is always sent. S.expect is what we think the last Play or
-- Pause did, until the box's own answer replaces it.
-- The Chew Box player is set playing or paused outright through the helper,
-- whatever OK or the box's toggle did to it since the last poll.
local REPORTS_PAUSE = { MFE = true, MAV = true }
local function sendTransport(req, want)
  if S.engine == "CB" and S.recByHelper then
    S.expect = nil
    return CB.Send(want == "playing" and "ctl:player play" or "ctl:player pause", function(ok)
      if ok then CB.PollSoon(600) end
    end)
  end
  if REPORTS_PAUSE[S.engine] then
    local now = S.expect or S.playback
    if now == want then return true end
    if now == "playing" or now == "paused" then S.expect = want end
  end
  keySent = keySent + 1
  local sent = CB.Send(req, function(ok)
    keySeq = keySeq + 1
    if ok then CB.PollSoon(600) elseif S.expect == want then S.expect = nil end
  end)
  if not sent then keySeq = keySeq + 1 end
  return sent
end
function CB.Play() return sendTransport("key.play", "playing") end
function CB.Pause() return sendTransport("key.pause", "paused") end

-- In the Chew Box player OK and the box's Play/Pause key pause or resume (a
-- toggle): the box is asked soon after, so PLAYBACK_STATE and the events follow.
local PAUSE_TOGGLES = set({ "key.enter", "key.playpause", "key.play", "key.pause" })
function CB.SendKey(req)
  if S.engine == "CB" and PAUSE_TOGGLES[req] then
    return CB.Send(req, function(ok) if ok then CB.PollSoon(800) end end)
  end
  return CB.Send(req)
end

local function stopHold()
  local h = hold
  hold = nil
  if not h then return end
  h.timer = stopTimer(h.timer)
  if h.glide then
    CB.Send("ctl:glide stop")
    if CB.MouseMoved then CB.MouseMoved() end
  end
end

-- Some navigators send both START_UP and a plain UP for one tap. Whichever
-- comes second within a moment is the same press, not a new one.
local tap = { start = nil, plain = nil }
local tapTimer = {}
local function noteTap(kind, cmd)
  tap[kind] = cmd
  tapTimer[kind] = stopTimer(tapTimer[kind])
  tapTimer[kind] = startTimer(TAP_GUARD_MS, function() tap[kind] = nil end)
end

local function startHold(cmd)
  stopHold()
  local req = FIXED_KEYS[cmd]
  if not req then return end
  if tap.plain == cmd then tap.plain = nil else CB.Send(req) end
  noteTap("start", cmd)
  if CB.InApp() and ONCE_IN_APPS[cmd] then return end
  local h = { cmd = cmd, req = req, elapsed = 0 }
  hold = h
  h.timer = startTimer(HOLD_FIRST_DELAY_MS, function()
    if hold ~= h then return end
    h.timer = startTimer(HOLD_REPEAT_MS, function()
      if hold ~= h then return end
      h.elapsed = h.elapsed + HOLD_REPEAT_MS
      if h.elapsed >= HOLD_MAX_MS then stopHold() return end   -- lost STOP_x
      if CB.QueueLength() == 0 then CB.Send(h.req) end          -- never pile up
    end, true)
  end)
end
CB.StopHold = stopHold
function CB.Holding() return hold and hold.cmd or nil end

------------------------------------------------------------------------------
-- Mouse Mode. Some pages in the streaming apps only answer a click: the
-- arrow keys scroll them but never reach their buttons. While Mouse Mode is
-- on the remote works the box's pointer through its API: the arrows move it
-- (a tap 20 px, faster while held), OK clicks, and Back ends Mouse Mode (so
-- does the Mouse Mode action again). Every other key works as usual. It also
-- ends when the room turns off or the window in front changes (an app opens
-- or closes), and it is not started, and ends, while the app in front is the
-- one being recorded: a pointer over it, or a click, would be in the recording.
-- The box hides a pointer that has not moved for a second (unclutter), and a
-- move shows it again: so a click after a pause first nudges the pointer
-- (right and back), which shows where it lands and moves the hider's window
-- out of the way of the click.
------------------------------------------------------------------------------
local MOUSE_DIR = { UP = "up", DOWN = "down", LEFT = "left", RIGHT = "right" }
local MOUSE_CLICK = set({ "ENTER", "OK", "SELECT" })
local MOUSE_END = set({ "CANCEL", "BACK", "EXIT" })
-- the middle of the screen: apps run at 1920x1080 (the box's stswitch4k=n)
local MOUSE_CENTER = "mouse.setxy?960,540"

local mouseShown, mouseShownTimer = false, nil
local function mouseMoved()
  mouseShown = true
  mouseShownTimer = stopTimer(mouseShownTimer)
  mouseShownTimer = startTimer(MOUSE_SHOWN_MS, function() mouseShown = false end)
end
CB.MouseMoved = mouseMoved
local function mouseSend(req)
  CB.Send(req)
  mouseMoved()
end

-- A held arrow glides: the helper (1.4.1 and later) moves the pointer a few
-- pixels about 60 times a second, faster the longer it is held, until the
-- arrow is let go ("ctl:glide stop"). Older helpers don't know "glide": the
-- pointer then steps (the box's mouse.<direction>4x / 8x, one request at a time).
function CB.CanGlide()
  local a, b, c = tostring(S.ctlVersion or ""):match("^(%d+)%.(%d+)%.(%d+)$")
  if not a then return false end
  a, b, c = tonumber(a), tonumber(b), tonumber(c)
  if a ~= 1 then return a > 1 end
  if b ~= 4 then return b > 4 end
  return c >= 1
end

-- A run of plain presses close together (a remote that repeats a held key
-- that way) speeds up like a held key does.
local streak = { cmd = nil, n = 0, timer = nil }
local function mouseStep(cmd)
  if streak.cmd ~= cmd then streak.cmd, streak.n = cmd, 0 end
  streak.n = streak.n + 1
  streak.timer = stopTimer(streak.timer)
  streak.timer = startTimer(MOUSE_STREAK_MS, function() streak.cmd, streak.n = nil, 0 end)
  if CB.QueueLength() >= 3 then dbg("mouse: step skipped, the box is behind") return end
  local speed = streak.n <= 3 and "2x" or (streak.n <= 8 and "4x" or "8x")
  mouseSend("mouse." .. MOUSE_DIR[cmd] .. speed)
end

local function mouseClick()
  if not mouseShown then
    mouseSend("mouse.right")
    mouseSend("mouse.left")
  end
  CB.Send("mouse.click")
end

local function startMouseHold(cmd)
  stopHold()
  if tap.plain == cmd then tap.plain = nil else mouseStep(cmd) end
  noteTap("start", cmd)
  local h = { cmd = cmd, elapsed = 0, n = 0 }
  hold = h
  if CB.CanGlide() then
    h.timer = startTimer(MOUSE_GLIDE_DELAY_MS, function()
      if hold ~= h then return end
      h.glide = true
      CB.Send("ctl:glide " .. MOUSE_DIR[cmd])
      mouseMoved()
      -- a lost STOP_x: the helper's glide ends by itself after 6 s, and this lets go
      h.timer = startTimer(HOLD_MAX_MS, function() if hold == h then stopHold() end end)
    end)
    return
  end
  h.timer = startTimer(HOLD_FIRST_DELAY_MS, function()
    if hold ~= h then return end
    h.timer = startTimer(MOUSE_REPEAT_MS, function()
      if hold ~= h then return end
      h.elapsed = h.elapsed + MOUSE_REPEAT_MS
      if h.elapsed >= HOLD_MAX_MS then stopHold() return end   -- lost STOP_x
      if CB.QueueLength() == 0 then                             -- never pile up
        h.n = h.n + 1
        mouseSend("mouse." .. MOUSE_DIR[cmd] .. (h.n <= 4 and "4x" or "8x"))
      end
    end, true)
  end)
end

-- mode: "On", "Off" or "Toggle" (any case)
function CB.SetMouseMode(mode)
  local m = tostring(mode or ""):lower()
  local on
  if m == "on" then on = true
  elseif m == "off" then on = false
  elseif m == "toggle" then on = not S.mouse
  else dbg("bad mouse mode", mode) return false end
  if on == S.mouse then return true end
  stopHold()
  if on and recordingInApp() then
    dbg("no Mouse Mode while the app in front records", S.recApp)
    fire("Refused While Recording")
    return true
  end
  S.mouse = on
  streak.cmd, streak.n = nil, 0
  setVar("MOUSE_MODE", on and "1" or "0")
  fire(on and "Mouse Mode On" or "Mouse Mode Off")
  if on then
    -- to the middle of the screen, and shown there
    CB.Send(MOUSE_CENTER)
    mouseSend("mouse.right")
    mouseSend("mouse.left")
  end
  CB.RefreshStatusText()
  return true
end

-- A proxy command while Mouse Mode is on: true when handled here, nil when
-- it goes on as usual.
function CB.MouseCommand(cmd)
  local base, stopped = cmd:match("^START_(.+)$"), cmd:match("^STOP_(.+)$")
  local key = base or stopped or cmd
  if not (MOUSE_DIR[key] or MOUSE_CLICK[key] or MOUSE_END[key]) then return nil end
  if stopped then
    if hold and hold.cmd == stopped then stopHold() end
    return true
  end
  if recordingInApp() then
    dbg("Mouse Mode ends: the app in front records", S.recApp)
    CB.SetMouseMode("off")
    fire("Refused While Recording")
    return true
  end
  if base then
    if MOUSE_DIR[base] then startMouseHold(base) end
    return true                      -- START_ENTER and the like: the plain command follows
  end
  if MOUSE_END[cmd] then return CB.SetMouseMode("off") end
  if MOUSE_CLICK[cmd] then mouseClick() return true end
  if tap.start == cmd then tap.start = nil return true end   -- START_x already moved it
  noteTap("plain", cmd)
  mouseStep(cmd)
  return true
end

------------------------------------------------------------------------------
-- Power
------------------------------------------------------------------------------
function CB.PowerOn()
  local wasOn = S.power
  S.power = true
  setVar("POWER_STATE", "1")
  if not wasOn then fire("Power On") end
  local mode = Properties["When Selected"] or ""
  CB.StartPolling()
  if mode == "Always show home screen" then
    CB.SendHome()
    CB.PollOnce()
  elseif mode ~= "Do nothing" then
    -- Home closes whatever is playing, so ask the box first and only show
    -- home when it answers that nothing is playing, open or recording. With
    -- the helper that answer includes its own (fresh): the box can report a
    -- video in its other player (Mpv), or an open app, as stopped.
    CB.PollOnce(function(ok)
      if not (ok and S.power and S.playback == "stopped" and S.app == "" and not S.recording) then return end
      if CB.InApp() or S.altPlay then return end
      CB.Send("key.home")
    end)
  else
    CB.PollOnce()
  end
  CB.Post("ctl:status")
end

function CB.PowerOff()
  local wasOn = S.power
  S.power = false
  setVar("POWER_STATE", "0")
  stopHold()
  CB.SetMouseMode("off")
  if wasOn then fire("Power Off") end
  local mode = Properties["When Room Turns Off"] or ""
  if mode ~= "Leave Chew Box as is" then
    local function stop()
      if S.power then return end    -- the room came back on meanwhile
      if S.recording then
        dbg("room off: recording in progress, leaving playback alone")
      elseif CB.InApp() or S.appOpen then
        -- closes the streaming app, back to the menu; also one left open behind
        -- MythTV after its recording ended (the box normally closes that itself)
        CB.Send("play.stop")
      elseif CB.InPlaybackMode() or S.altPlay then
        CB.SendStop()               -- MythTV / video player stop (and Mpv)
      end
    end
    -- a recording may have ended on its timer since the last poll (the box
    -- then closes its app itself): ask the box, don't trust an old answer
    if S.recByHelper then CB.Post("ctl:rec", stop) else stop() end
  end
  CB.StartPolling()
end

------------------------------------------------------------------------------
-- Proxy commands (remote, touchscreen d-pad, transport)
------------------------------------------------------------------------------
function CB.HandleProxyCommand(cmd, params)
  params = params or {}
  if cmd == "PASSTHROUGH" then cmd = params.PASSTHROUGH_COMMAND or "" end
  dbg("proxy", cmd)

  if cmd == "ON" then CB.PowerOn() return true end
  if cmd == "OFF" then CB.PowerOff() return true end
  if S.mouse then
    local handled = CB.MouseCommand(cmd)
    if handled ~= nil then return handled end
  end
  if recordingInApp() and NOT_WHILE_RECORDING[cmd:match("^START_(.+)$") or cmd] then
    dbg("not sent while the app is recording:", cmd)
    return true
  end
  if cmd == "PLAY" then return CB.Play() end
  if cmd == "PAUSE" then return CB.Pause() end
  -- Streaming apps have no "stop": the transport's Stop button sends the
  -- play/pause toggle there (the box has one key for Play, Pause and Stop in
  -- apps; a second Stop resumes). MythTV and the video player get a real stop.
  if cmd == "STOP" and CB.InApp() then return CB.Send("key.pause") end

  local base = cmd:match("^START_(.+)$")
  if base and HOLDABLE[base] then startHold(base) return true end
  local stopped = cmd:match("^STOP_(.+)$")
  if stopped and HOLDABLE[stopped] then
    if hold and hold.cmd == stopped then stopHold() end
    return true
  end
  if base or stopped then
    -- Ramp start/stop for a key that doesn't repeat: the plain command
    -- (e.g. RECORD) also arrives, so acting here would press it twice.
    dbg("ignored ramp", cmd)
    return false
  end

  if FIXED_KEYS[cmd] then
    if HOLDABLE[cmd] then
      if tap.start == cmd then tap.start = nil return true end   -- START_x already pressed it
      noteTap("plain", cmd)
    end
    if FIXED_KEYS[cmd] == "key.stop" then return CB.SendStop() end
    return CB.SendKey(FIXED_KEYS[cmd])
  end
  local label = BOUND_KEYS[cmd]
  if label then return CB.RunAction(CB.BindingFor(label)) end

  dbg("ignored proxy command", cmd)
  return false
end

function ReceivedFromProxy(idBinding, strCommand, tParams)
  if idBinding ~= PROXY_BINDING then return end
  CB.HandleProxyCommand(strCommand or "", tParams)
end

------------------------------------------------------------------------------
-- Composer programming commands and actions
------------------------------------------------------------------------------
function CB.HandleCommand(cmd, params)
  params = params or {}
  if cmd == "LUA_ACTION" then
    local a = params.ACTION
    if a == "TEST_CONNECTION" then
      CB.Post("sys.svrversion", function(ok, body)
        local v = (body or ""):gsub("%s+$", "")
        if ok and C4.UpdateProperty then C4:UpdateProperty("Chew Box API Version", v) end
        print("[Chew Box] test connection: " .. (ok and ("OK " .. v) or ("FAILED (" .. v .. ")")))
      end)
      CB.Post("ctl:status")
    elseif a == "REFRESH_APPS" then
      CB.RefreshApps(function(ok) print("[Chew Box] apps: " .. (ok and table.concat(S.apps, ", ") or "refresh failed")) end)
    elseif a == "PRINT_STATUS" then
      print(string.format("[Chew Box] url=%s online=%s power=%s playback=%s engine=%s app=%s recording=%s%s mouse=%s queue=%d",
        tostring(CB.BaseURL()), tostring(S.online), tostring(S.power), S.playback, S.engine, S.app,
        tostring(S.recording), S.recByHelper and " (from helper)" or "", tostring(S.mouse), CB.QueueLength()))
    end
    return true
  end
  if cmd == "Launch App" then return CB.LaunchApp(params["App"]) end
  if cmd == "Play Library Item" then
    local id = tostring(params["Item ID"] or ""):gsub("%s+", "")
    if not id:match("^%d+$") then dbg("bad item id", id) return false end
    return CB.PlayItem(id)
  end
  if cmd == "Run Action" then return CB.RunAction(params["Action"]) end
  if cmd == "Go Home" then return CB.SendHome() end
  if cmd == "Stop Playback" then return CB.StopPlayback() end
  if cmd == "Stream Record" then return CB.RunAction("Stream Record") end
  if cmd == "Set Upscaler" then return CB.SetUpscaler(params["Mode"]) end
  if cmd == "Set Mouse Mode" then return CB.SetMouseMode(params["Mode"]) end
  if cmd == "Restart MythTV Frontend" then CB.StopOurPlayer() return CB.Send("sys.restart.MFE") end
  dbg("unknown command", cmd)
  return false
end

function ExecuteCommand(strCommand, tParams)
  CB.HandleCommand(strCommand, tParams)
end

function GetCommandParamList(commandName, paramName)
  if commandName == "Launch App" and paramName == "App" then
    if #S.apps == 0 or S.appsFallback then CB.RefreshApps() end
    return S.apps
  end
  return {}
end

------------------------------------------------------------------------------
-- Properties and lifecycle
------------------------------------------------------------------------------
function OnPropertyChanged(strProperty)
  local v = Properties[strProperty]
  if strProperty == "Debug" then
    debugTimer = stopTimer(debugTimer)
    if v ~= "Off" then
      debugTimer = startTimer(DEBUG_AUTO_OFF_MS, function()
        if C4.UpdateProperty then C4:UpdateProperty("Debug", "Off") end
        Properties["Debug"] = "Off"
      end)
    end
  elseif strProperty == "IP Address" or strProperty == "API Port" then
    S.online, S.failures = nil, 0
    if CB.BaseURL() then
      CB.SetStatus("Connecting to " .. CB.BaseURL())
      CB.PollOnce()
      CB.RefreshApps()
    else
      CB.SetStatus("Set the IP Address property")
    end
  elseif strProperty == "Status Polling" then
    CB.StartPolling()
  end
end

function OnNetworkBindingChanged(idBinding, bIsBound)
  if idBinding == NET_BINDING then OnPropertyChanged("IP Address") end
end

function OnDriverInit()
  if C4.AddVariable then
    C4:AddVariable("POWER_STATE", "0", "BOOL")
    C4:AddVariable("ONLINE", "0", "BOOL")
    C4:AddVariable("PLAYBACK_STATE", "unknown", "STRING")
    C4:AddVariable("CURRENT_APP", "", "STRING")
    C4:AddVariable("RECORDING", "0", "BOOL")
    C4:AddVariable("RECORDING_APP", "", "STRING")
    C4:AddVariable("UPSCALER", "0", "BOOL")
    C4:AddVariable("MOUSE_MODE", "0", "BOOL")
  end
end

function OnDriverLateInit()
  if C4.UpdateProperty then C4:UpdateProperty("Driver Version", DRIVER_VERSION) end
  for name in pairs(Properties) do
    if name == "Debug" or name == "Status Polling" then OnPropertyChanged(name) end
  end
  if CB.BaseURL() then
    CB.SetStatus("Connecting to " .. CB.BaseURL())
    CB.Post("sys.svrversion", function(ok, body)
      local v = (body or ""):gsub("%s+$", "")
      if ok and C4.UpdateProperty then C4:UpdateProperty("Chew Box API Version", v) end
    end)
    CB.PollOnce()
    CB.RefreshApps()
    CB.Post("ctl:status")
  else
    CB.SetStatus("Set the IP Address property")
  end
  CB.StartPolling()
end

function OnDriverDestroyed()
  pollTimer = stopTimer(pollTimer)
  debugTimer = stopTimer(debugTimer)
  stopHold()
end
