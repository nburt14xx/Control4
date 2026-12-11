# Shield Bridge handoff

Written 9 December 2026, at driver 0.8.3 (commit `de95ffd`, release `build-72`).
Branch: `claude/control4-roku-shield-integration-y0555d`.

Read this first if you are picking the project up, whether you're a person or a
new Claude session. It explains what we are building, how it got to where it is,
what works, what doesn't and why, what we learned, and where it goes next.

---

## 1. The short version

**What it is.** Two pieces that give a Control4 system a real streaming
experience on an NVIDIA Shield:

- **Shield Bridge app** (Android TV, Kotlin) runs on the Shield and serves a
  small HTTP API on port 8765. It reads the Shield's cross-app *Continue
  Watching* row (Watch Next), launches shows straight into the right app,
  reports what is actually playing (title, app, poster), and wakes the Shield.
- **Shield Bridge driver** (Control4 DriverWorks, Lua) shows that row in
  Navigator with posters, resumes a show with one press, searches every
  streaming service with posters (including single episodes), shows live Now
  Playing with the poster, and lets you add a show to Room Favorites.

**Where it stands.**

- Driver **0.8.3** is installed in the showroom.
- The Shield runs an **older app** (0.2.1 or earlier), not 0.2.2. **Keep it that
  way for now:** 0.2.2 has a confirmed regression where Wake does nothing while
  the screensaver runs (section 8).

**The problem with 0.8.x.** Since 0.8.0, launching a show (from search, an
episode or Continue Watching) puts the room on the second device, **Shield
Bridge Remote**. That device uses Control4's *media player* proxy. It gives the
native touch-screen D-pad, but Control4 draws **no poster** for it and Room
Favorites live on the main device. So the two features that matter most, the
Now Playing thumbnail and favoriting a show to a room, disappear the moment you
launch something.

**The decision (yours, 9 Dec).**

- Take Shield Bridge Remote out of the picture.
- Go back to what 0.7.1 did: the main Shield Bridge device is the room's source,
  and your **Halo remote's hard buttons control the Shield** through the
  driver's relay to the SHIELD TV driver. No touch-screen D-pad was fine.
- Then explore a **touch-screen D-pad as a web page**: an HTML remote built for
  phones, opened by Control4's built-in web view. Shield only; not Roku, not
  Apple TV.

**The key finding for that next step.** Control4's web view belongs to one
proxy only, the **UI Button** proxy (an "Experience button"). Three things
follow:

- A web view shows up as **its own button** on the room's Watch menu, next to
  Shield Bridge.
- It does not appear as a tab *inside* the Shield Bridge screens. The Media
  Service proxy that Shield Bridge is built on has no documented way to show a
  web page. I checked every Media Service, media player and UI Button doc
  section we have.
- So the realistic "Control tab" is a **"Shield Control" button** beside Shield
  Bridge on the Watch menu. It opens the D-pad page, and its key presses go
  down the same path your Halo's buttons use today. Section 10 has the plan.

---

## 2. Your system

| Item | Value |
|---|---|
| Shield | NVIDIA Shield, IP 192.168.1.47, MAC 3C:6D:66:0E:48:73, Android 11 |
| Shield's own Control4 driver | "SHIELD TV". The Shield Bridge property **Shield Control Device ID = 1285** (your screenshot); with it, the Halo's buttons work. An earlier note said 1284, so if keys ever stop, check that number first |
| Room | Media Room, room id 14 |
| Display chain | BenQ LK952 projector on an IR **power toggle**, plus an AVR. Discrete IR codes exist (NEC address 0x30, on 0x4F, off 0x4E) but you chose no power commands |
| Remotes and screens | Halo remote; Control4 touch screens and the Control4 app |
| Also owned | Roku Ultra (Roku Bridge 0.4.0 exists, but the Roku is shelved; see 7.5) |
| Installed now | Driver 0.8.3 (`shield_bridge.c4z`), app 0.2.1 or earlier |

---

## 3. Ground rules you set (keep these)

1. **No power or room commands you didn't ask for.** "Just don't give it power
   commands, I'll just keep the Shield on." Selecting a source that is already
   selected re-runs Control4's power-on, and on an IR *toggle* that turns the
   projector **off**. The driver must never select a source or send power on
   its own initiative.
2. **The Now Playing poster is key.** "That will remove the thumbnail, that's
   key!" Any design that loses it is out.
3. **Talk it through before building.** Big design changes are discussed first.
4. **The driver file is always named exactly `shield_bridge.c4z`.** Delete old
   copies from Downloads first, so the browser doesn't save it as
   `shield_bridge (1).c4z` (why: section 9.1).
5. Work and push only on branch `claude/control4-roku-shield-integration-y0555d`.
   No pull requests unless asked. Never paste API keys into chat.

---

## 4. How the pieces fit

```
 Touch screen / app / Halo
          |
      Director (controller)
          |
  Shield Bridge driver ── MSP proxy 5001 "Shield Bridge" (lists, search, Now Playing, favorites)
          |            └─ media player proxy 5002 "Shield Bridge Remote" (native D-pad screen; no posters)
          |
          |── HTTP :8765 ──> Shield Bridge app on the Shield
          |                    /api/status, /api/continue, /api/art/{id}, /api/apps, /api/icon/{pkg},
          |                    POST /api/launch, /api/nowplaying(+/art), GET|POST /api/wake
          |
          |── C4:SendToDevice(1285, 'UP' …) ──> SHIELD TV driver ──> Shield (arrow keys, OK, Back, transport)
          |
          └── HTTPS ──> Streaming Availability API (search titles, seasons, episodes, deep links)
```

- **Keys** (arrows, OK, Back, play and pause) never go through the bridge app.
  The driver relays the standard Control4 command to the SHIELD TV driver
  (`ForwardToShield` in `driver.lua`). That is how the Halo's buttons work.
- **Home** goes through the bridge app (a HOME intent) instead, so it works even
  with no SHIELD TV driver set.
- **Launching** a show is an Android intent sent to the bridge app, pinned to the
  streaming app's package, so it opens in that app rather than a browser.

Full setup is in [SETUP.md](SETUP.md); the app's API is in [API.md](API.md).

---

## 5. How we got here

| Commit | Version | What changed and why |
|---|---|---|
| `f8b81c7` | first | Android app plus driver: the Continue Watching row in Navigator, resume on the Shield |
| `9316021` | | CI: each build becomes a GitHub prerelease with the APK and c4z |
| `3d8a13e`, `7a95c40`, `e9a235b` | | Don't re-select a source the room is already on (it toggled the projector off). No room power by default. On-screen keys and Shield Home |
| `e4975e1`, `58bc9c7` | | Search tab, then poster search inside Control4, scoped to one country |
| `0ba1458` | | Shield Bridge becomes the room's only Shield source |
| `d7a00c5` | | Roku Bridge, a separate driver |
| `2135402`, `54d1fc2` | | Added the second proxy, **Shield Bridge Remote** (media player), for Control4's standard D-pad screen; transport bar keys |
| `4c919dc` | | Remote screen made the room's only source… |
| `1e3bdbc` | 0.5.1 | …and **rolled back** the same day: the poster disappeared |
| `d54c74d` | 0.6.0 | D-pad mode on the Now Playing bar (arrows on the transport bar), new icons, fixed "?" icons by fixing the file name |
| `f5211b2` … `b40ab3a` | Roku 0.2.0–0.4.0 | D-pad mode, room favorites, deep link channels, Roku search route |
| `3c6f7ee` | app 0.2.0 | **Live Now Playing**: the app reads the Shield's media sessions, so Now Playing shows what is really playing in any app |
| `a4f5862` | | Every APK signed with one fixed key, so updates install over the top |
| `1457e8a` | **0.7.1** | Bridge Status shows the latest launch. **Last version where the main device was the room's source** (`ui_selects_device` True). This is the baseline you liked: the Halo controls the Shield and the poster stays |
| `7387da6` | 0.8.0 | Tried again to get a touch D-pad: **the Remote device became the room's source**, plus episode lists, "Series In Search", a Now playing row and a BACK relay |
| `05e927d` | 0.8.1 | Cover art pushed to the Remote device (Control4 doesn't draw it there; see 7.1) |
| `0f5c945` | 0.8.2 | Fixed launches failing after a wake (HTTP 400, see 9.3); one guarded room select; app 0.2.1 |
| `de95ffd` | 0.8.3 | One wake per launch; fail closed if the room can't be read; review fixes; app 0.2.2 |

**Pattern to notice.** We put the media-player Remote device in charge of the
room twice: `4c919dc`, then 0.8.0. Both times the poster disappeared. The
native D-pad and the poster can't live on the same Control4 device, and the
poster wins.

---

## 6. What works, and why

| Feature | Status | Why it works |
|---|---|---|
| Continue Watching row with posters, one-press resume | Works | The app reads Android TV's **Watch Next** table (`READ_TV_LISTINGS`) that apps fill in, and launches each entry's own intent |
| Search every service, with posters | Works | **Streaming Availability API** (v4, "Movie of the Night"). Your key goes in a driver property; keys starting `motn-key-` call the API directly, RapidAPI keys go through RapidAPI. Country-scoped, so it only shows services you can get |
| Series → seasons → single episodes | Works (0.8.0+) | Same API with `series_granularity=episode`; results are cached per country |
| Launch into the right app | Works | `intent://…;package=<app>;…` pins the link to the app. The app can start activities from the background because it has `SYSTEM_ALERT_WINDOW` |
| Live Now Playing (title, app, poster) | Works with notification access turned on | With notification-listener access, Android's `MediaSessionManager` lets the app read other apps' media sessions |
| Now Playing poster on the touch screen | Works **while the main Shield Bridge device is the room's source** | The Media Service proxy accepts `UPDATE_MEDIA_INFO` with an image (Base64 `IMAGEURL`) |
| Room Favorites ("Add to Room Favorites") | Works on the main device | Media Service favorites (`FavoriteToRoom`, `jumpToFavorite`) |
| Halo hard buttons control the Shield | Works | Commands that reach the driver are relayed with `C4:SendToDevice` to the SHIELD TV driver (device 1285) |
| Wake before launch | Works since 0.8.2 | A plain GET to `/api/wake` (see 9.3) |
| Custom icons | Work | The file is named exactly `shield_bridge.c4z` (see 9.1) |
| App updates install over the old one | Work | A fixed signing key is committed (`shield-bridge/app/debug.keystore`, certificate SHA-256 begins `E9:88:B8`) |
| Tests | 542 + 202 driver tests, 266 Roku tests, 45 of 45 mutants killed | `control4/test/`, `control4/tools/mutate.py` |

---

## 7. What doesn't work, and why

### 7.1 0.8.x: launching moves the room to Shield Bridge Remote (your current complaint)

- **What happens:** after a launch from a touch screen, the driver selects
  **Shield Bridge Remote** as the room's video source (Select Room Source =
  "From touch screens", the default).
- **Why it hurts:** that device is a *media player* proxy. Control4 draws no
  cover art for media player devices. Kaleidescape's own Control4 driver guide
  (Chowmain) says it plainly: "No cover art is provided to touch screens." The
  cover-art notifications we tried in 0.8.1 (`COVERART_PATH_CHANGED`) are legacy
  and are not drawn on OS 3. Room Favorites belong to the main Media Service
  device, so they aren't offered there either.
- **Why we did it:** Control4's native D-pad remote screen exists only for media
  player devices. 0.8.0 traded the poster for the D-pad. That trade was wrong
  for you.
- **Fix:** section 10.1. The main device becomes the source again and nothing
  ever selects the Remote device.

### 7.2 No native touch-screen D-pad on the main device

- **Why:** the Media Service proxy offers lists, grids, search, Now Playing and
  a transport bar; it has no D-pad screen.
- **What we have instead:** the 0.6.0 **D-pad mode** on the Now Playing
  transport bar (arrows and OK on the bar) and the **Remote** list (a list of
  keys). Both work, but neither feels like a remote.
- **Next idea:** a web-page D-pad (10.2).
- **Untested native lead:** Dynamic Transport Controls (10.5).

### 7.3 "Media Interrupted… limited resources"

You see this when the room switches between the two Shield Bridge devices.
They sit on the same audio/video path, and Control4 treats the switch as
moving between two sources that both need it. It goes away once only one of
them is ever the source.

### 7.4 Selecting the current source turns the projector off

The projector is on an IR power *toggle*. Any select of a source the room is
already on re-runs power-on, which flips the projector off. Every room command
in the driver is guarded:

- it checks the room's current video device first (room variable 1000);
- it holds off for a few seconds after a select;
- it **does nothing** if it can't read the room (0.8.3).

The real cure is discrete on/off IR codes, but you chose no power commands.

### 7.5 Roku (shelved)

- Roku's control protocol (ECP) deep links worked for Hulu, but not for
  Paramount+, Prime Video, HBO Max or Apple TV: they open the app's home screen.
- Roku removed ECP search in firmware 12.5.
- Typing into Roku search key by key failed on your Roku.
- A Roku can't report what is playing.
- You concluded the Shield is the better box. Roku Bridge 0.4.0 stays in the
  repo, unchanged.

### 7.6 Removing the Remote device in an update

- **Why it can't be done:** Control4 can't add or remove a proxy in an update
  of an installed driver. Snap One's minidriver guide warns that this corrupts
  the project.
- **What that means:**
  - 0.9.0 still *contains* Shield Bridge Remote; it just never selects it, and
    you hide it in Composer.
  - Removing it for good means a new driver file with a new name that you add
    fresh. That is a re-add: the audio/video bindings, room favorites and any
    programming that point at the old device must be redone.
- **Same rule for the web view:** adding a UI Button proxy to Shield Bridge for
  the Control button would also mean a new driver (10.2, option B).

---

## 8. Known bugs in 0.8.3 / app 0.2.2 (found by the 0.8.3 review, not yet fixed)

All seven were confirmed by an independent review pass.

| # | Where | Problem | Fix |
|---|---|---|---|
| 1 | **App 0.2.2** | `/api/wake` does nothing while the Shield's screensaver runs: Android reports the screen as "interactive" during the screensaver, so the app answers "already awake" and a launched show can stay hidden behind it. **This is why you should not install 0.2.2 yet** | Always take the wake lock; only skip starting the wake screen |
| 2 | Driver | If the controller's clock steps backwards, the wake and select hold-offs block until the clock catches up | Re-stamp holds that are in the future (`HoldAge` helper) |
| 3 | Docs and startup message | They say "versions before 0.8.2 relied on Control4 selecting the source", which is wrong for 0.8.0 and 0.8.1 | Fix the text |
| 4 | Driver | A failed launch can still be shown as "Now playing" while another app is really playing | Add `not last.failed` to `CurrentDisplay`'s rule, then refresh |
| 5 | Driver | A retry (`RelaunchOnShield`) marks the latest launch, not the one being retried | Skip the fallback if a newer launch replaced it |
| 6 | Tests | The "no wake when Wake on Select is off" test is masked by the launch hold | Run it outside the hold |
| 7 | Tests | The retry rule is tested only through `LaunchItem` | Cover the episode and favorite paths |

Items 2 to 7 belong in 0.9.0. Item 1 belongs in app 0.2.3, and it must ship
before anyone installs an app newer than 0.2.1.

---

## 9. What we learned

### 9.1 Control4

- **A driver's file name is part of its identity.** Paths like
  `controller://driver/<file name>/…` point into the installed `.c4z`. If the
  file is renamed (`shield_bridge (1).c4z`, `shield_bridge_0.8.3.c4z`), every
  icon shows "?" and Composer treats it as a different driver.
- **Proxies are fixed once a driver is in a project.** Change them only by
  shipping a new driver and re-adding it (7.6).
- **Every Navigator request that carries `NAVID` and `SEQ` must get a
  `DATA_RECEIVED` reply,** or the touch screen hangs on a spinner.
- **`ui_selects_device`:**
  - True means opening the device on a touch screen makes it the room's source
    (Control4 does this, not the driver).
  - False means the driver must select it itself, which is how 0.8.x ended up
    selecting the Remote device.
- **Room variable 1000** holds the room's current video device. Read it before
  any `SELECT_VIDEO_DEVICE`, and don't select if you can't read it.
- **Media Service vs media player:**
  - The Media Service proxy gives lists, search, Now Playing with art, and
    favorites.
  - The media player proxy gives Control4's own remote screen but no art.
  - Snap One's Roku Player driver ships both (plus an AV switch); the Chowmain
    Kaleidescape driver uses both as well.
  - You can't get art and the native D-pad on one device.
- **Generic media player notifications** (`COVERART_PATH_CHANGED`,
  `MEDIA_INFO_CHANGED`) come from older docs (iPort era) and are not drawn by
  OS 3 Navigators.
- **The web view is a UI Button proxy feature** (OS 2.10+; phone and tablet app
  since OS 3.0; JavaScript API since OS 3.1.3 and app 321.46). See 10.2.
- **Dynamic Transport Controls** (OS 3.2.3+) let a driver choose its transport
  buttons, including a `DPAD` group. Documented for "AV drivers"; untested on a
  Media Service device.

### 9.2 Android TV and Shield

- **Watch Next** (Android TV's Continue Watching row) is readable with
  `READ_TV_LISTINGS`; each entry carries a launch intent.
- **Starting apps from the background** on Android 10+ needs "Display over
  other apps" (`SYSTEM_ALERT_WINDOW`), granted once over ADB.
- **Reading other apps' playback** needs notification-listener access. With it,
  `MediaSessionManager.getActiveSessions` gives title, app and artwork.
- **Pressing D-pad keys from an app is not possible** without root, the Android
  TV Remote v2 pairing protocol, or an accessibility service. That is why keys
  go through the SHIELD TV driver, and why a web-page D-pad should use the same
  path.
- **Screensaver ("dream") counts as interactive.** `PowerManager.isInteractive`
  is true while the screensaver runs (this caused bug 8.1).
- **Fixed signing key:** debug builds signed with a random key can't update
  each other. Commit one key and sign every build with it.

### 9.3 The HTTP 400 "verb {}POST unhandled" bug

The driver POSTed `{}` to `/api/wake`, and the app (NanoHTTPD 2.3.1) never read
that body. On a reused connection, the leftover `{}` was parsed as the start of
the next request, so the launch that followed failed with HTTP 400.

- Fixed in the driver (0.8.2): wake is a GET with no body.
- Fixed in the app (0.2.1): every POST and PUT body is read.
- Lesson: with NanoHTTPD, always read the body.

### 9.4 Process

- **Mutation testing** found tests that passed no matter what the code did. The
  harness (`control4/tools/mutate.py`) breaks one behaviour at a time and checks
  that a test fails.
- **Independent review passes** caught real bugs in every release, including
  all of section 8.
- **Field logs beat guesses.** Your Lua log with the HTTP 400 found the wake
  bug in minutes. Debug Mode = On plus the Lua tab is the first thing to ask for.

---

## 10. Where to go next

The order matters. Step 1 brings back what you lost and needs no re-add. Step 2
is the web-page D-pad, built so it can be tried and thrown away without
touching Shield Bridge.

### 10.1 Step 1: Shield Bridge 0.9.0, the main device is the source again

An in-place update with the same file name, `shield_bridge.c4z`.

- `ui_selects_device` back to **True**, as in 0.7.1. Opening Shield Bridge on a
  touch screen makes it the room's source; that's Control4's own behaviour and
  it happens only when you tap it.
- **No room commands after a launch, ever.** Remove the launch-time selects
  (`PutRoomOnRemote`, `AfterLaunchScreen`'s select) and retire the Select Room
  Source setting.
- **Shield Bridge Remote stays in the file but goes dormant:**
  - nothing selects it, and the cover-art pushes to it stop;
  - you hide it in Composer (each room → Navigator → Watch → Shield Bridge
    Remote → Hidden);
  - its connections stay but nothing uses them.
- **Keep:** search, episodes, live Now Playing, the Now Playing poster,
  favorites, the wake fix, Halo relay, the D-pad mode bar and the Remote list
  (as stopgaps until step 2).
- Fix bugs 2 to 7 from section 8.
- **Watch for:** if tapping Shield Bridge while the room is already on it
  toggles the projector, that is Control4's own re-select. Note it, and we'll
  look at it then. 0.7.1 behaved fine for you.
- **App:** stay on 0.2.1 or earlier. If we touch the app, ship 0.2.3 with
  bug 1 fixed.

### 10.2 Step 2: "Shield Control", a web-page D-pad

**What Control4 gives us.** Verified in Snap One's docs, sections 103–110 of
`docs-driverworks-proxyprotocol`:

- **Proxy:** `uibutton`, a button you place on any room menu (Watch, Listen…)
  through Composer's Navigator settings.
- **`<web_view_url proxybindingid="…">`:** the page the button opens. It can
  live inside the driver as `controller://driver/<c4z file name>/…`, where the
  root is the driver's `www/` folder. The file-name rule from 9.1 applies here
  too.
- **`<mobile_web_view_enabled>true</mobile_web_view_enabled>`:** also show it in
  the Control4 app on phones and tablets.
- **JavaScript API** (OS 3.1.3+, app 321.46+). It only works for pages the
  driver itself serves; an external website can't use it.
  - `C4.sendCommand(name, paramsJson, async, toProtocol)` sends a command to
    the driver's Lua.
  - `C4.subscribeToDataToUi()` and `C4.subscribeToVariable(name)` subscribe to
    driver updates and variables.
  - Results arrive in `onDataToUi(json)`, `onVariable(json)` and
    `onSendCommandError(msg)`.
  - It runs over the app's normal connection, so it also works away from home.
- **`URL_CHANGED`:** the driver can change the page's address, but an open web
  view isn't reloaded.
- **Browsers:** T4 (OS 3.2.1+) is Firefox/Gecko 96 on Android 9; T3 on OS 3.1.3+
  is Gecko 96; T3 on 3.1.2 or older is an old Chrome 30.
- **In the app,** relative paths to CSS images break. Use full
  `controller://driver/<name>/…` paths, or simply put everything inline in one
  HTML file.
- **Debug console:** tap the page header four times.
- **Snap One's position:** web views are uncertified and "supplementary to the
  proxy interface"; the dealer supports them.

**Working examples to copy from:**

- **Snap One's `JavascriptAPIDemo.c4z`** (`docs-driverworks` repo, folder `JS
  Demo Driver`):
  - Its page calls `C4.sendCommand("SetState", "{'state':'Red'}", false, true)`.
  - The Lua handles that in **`ExecuteCommand`**, even though `async = false`
    is documented as a "UI Request", and its `UIRequest` has no handler for it.
  - So the new driver should accept the key command in **both**
    `ExecuteCommand` and `UIRequest`, and the right flags should be found on
    real hardware.
  - Also, the demo's parameter string isn't valid JSON; use `JSON.stringify`.
- **[Leighm0/WebView](https://github.com/Leighm0/WebView)** (the link you sent):
  - The smallest complete UI Button web view driver: one proxy,
    `web_view_url`, `mobile_web_view_enabled`, icons at 70/90/300 px, and
    `URL_CHANGED` sent three seconds after startup.
  - It's **GPL-3.0**, so read it for the pattern and write our own code rather
    than copying it into Shield Bridge.
- **corytron/c4-hue-driver:** one driver with an AV switch as the main device
  plus four UI Buttons; its research document has a handy table of which
  Control4 OS version added what.

**How a key press travels:**

```
Phone / touch screen
  page: C4.sendCommand('SHIELD_KEY', '{"key":"UP"}', …, true)
    -> Director -> Shield Control driver Lua: ExecuteCommand / UIRequest
      -> C4:SendToDevice(1285, 'UP', {})          <- same last hop the Halo uses today
        -> SHIELD TV driver -> Shield
  Home: through the bridge app's HOME intent, as Shield Bridge does now
```

No Android key injection and no new app work are needed for the keys.

**Page design notes:**

- **One HTML file**, CSS and JS inline: nothing breaks in the phone app.
- **Phone portrait first:**
  - a large round D-pad with OK in the middle;
  - Back, Home, Play/Pause, Rewind and Fast-forward within thumb reach.
- **Scales up:** the same page should fit a T4 in landscape.
- **Stay within what Firefox 96 can do:**
  - Fine: flexbox, grid, CSS variables, pointer events.
  - Avoid: `:has()`, container queries, CSS nesting and the newer `dvh` units.
- **Touch handling:**
  - `touch-action: manipulation` and `user-select: none`;
  - a viewport meta tag that stops zoom on double-tap.
- **Instant feedback:** show the press immediately; don't wait for the round
  trip.
- **Hold to repeat:**
  - repeat every ~150–200 ms while a finger stays down;
  - or try the `START_UP` / `STOP_UP` style commands, which the relay already
    forwards, if the SHIELD TV driver honours them.
- **Maybe later:**
  - a swipe area (swipe = arrows, tap = OK);
  - the Now Playing title on the page through `subscribeToDataToUi`. A poster
    from 192.168.1.47 won't load away from home.
- **Testable without Control4:** a stub `window.C4` that logs to the console, so
  the page can be checked in any browser (or with Playwright at phone sizes).

**Questions only your hardware can answer:**

1. Do the touch screens and the Control4 app open the page from
   `controller://driver/<name>/…`?
2. Which `sendCommand` flags reach the Lua, and through which entry point?
3. How long does a key press take, at home and away?
4. Does hold-to-repeat feel right, or does it overshoot?
5. Does the Halo remote's screen show web-view buttons at all? Unknown; the
   Halo's hard buttons keep working either way.
6. Opening the button must not change the room's source or power anything.
   A UI Button has no audio/video connections, so it shouldn't; confirm it.

**Where the web view should live.** Two options:

| | A. Separate "Shield Control" driver (`shield_control.c4z`) | B. Inside a new Shield Bridge driver file |
|---|---|---|
| What it is | Small driver: one UI Button proxy, the page in `www/`, a "Shield Control Device ID" property, and the relay | New file name; Media Service plus UI Button, without the media player Remote |
| Touches Shield Bridge? | **No.** Bindings, favorites and programming stay as they are | Yes: remove the old device, add the new one, redo bindings, favorites and programming |
| On the touch screen | Its own button on the Watch menu | **Also its own button.** A second proxy is a second device; it doesn't become a tab inside Shield Bridge |
| Risk | Try it, delete it if it isn't good | One-time migration |

**Recommendation:** build **A** first as a prototype. If the web-page D-pad
earns its place, do **B** once, at the same time as removing the Remote proxy
for good. That's one re-add instead of two.

### 10.3 Backlog: requested 11 Dec 2026, not started

**App search, install and configure, from the Apps screen.**
- **Wanted:** search for Android TV apps from Control4's Apps screen, install
  them, and set them up.
- **What Android allows:**
  - The bridge app can't install apps silently. That needs device-owner status
    or root.
  - It *can* open the app's Play Store page on the Shield
    (`market://details?id=<package>`), so one press of Install on the TV
    finishes it.
- **Search:** the Play Store has no public search API, so this needs a curated
  list, or package names typed in. Mark apps that are already installed (the
  app's `/api/apps` already lists them).
- **"Configure":** the bridge app can open the app itself, or its Android
  settings page (`Settings.ACTION_APPLICATION_DETAILS_SETTINGS`). It can't
  change settings inside another app.

**Keyboard: type text on the Shield from Control4.**
- **Wanted:** an on-screen keyboard in Control4 that types into whatever text
  field is open on the Shield (app search boxes, sign-ins).
- **Most promising route:** give the bridge app an Android **input method**
  (`InputMethodService`, its own keyboard).
  - You pick it once as the Shield's keyboard.
  - It takes text over the bridge's HTTP API (e.g. `POST /api/text`) and types
    it into the focused field (`commitText`).
  - No root needed.
- **Control4 side:** reuse the Navigator text entry the Search tab already
  uses.
- **To check:**
  - how the Shield behaves when its default keyboard is swapped;
  - Backspace and Enter handling;
  - whether apps that draw their own keyboard (some do) accept typed text.

**Netflix (and similar apps) in Now Playing.**
- **Problem:** Netflix reports "playing" with an empty title and picture.
- **Planned fix:** fill in from the newest Watch Next entry of the same app
  (details in the chat of 10 Dec).
- **Check first:** whether Netflix updates Watch Next during playback or only
  on pause or exit. While Netflix plays, compare `/api/continue?limit=5` with
  what's on screen.

### 10.4 Not doing

Roku and Apple TV are out of scope for this, at your request.

### 10.5 A cheap native experiment (optional, parallel to step 2)

**Dynamic Transport Controls** (OS 3.2.3+, proxy docs section 31.5) let a
driver declare `<transports><supported>…DPAD…</supported>`, plus its own button
bar and dashboard buttons. It's documented for "AV drivers". Nobody has shown
it working on a Media Service device. If it does, the Shield Bridge screen
itself could get D-pad buttons with no web page at all. It's a 30-minute test
in a 0.9.x build.

---

## 11. Resources found along the way

**Official Snap One / Control4 docs** (all public on GitHub):

- `snap-one/docs-driverworks-proxyprotocol`
  (site: snap-one.github.io/docs-driverworks-proxyprotocol). Covers:
  - Media Service proxy, media player proxy;
  - UI Button proxy and web view, **sections 103–110**;
  - Dynamic Transport Controls, **section 31.5**.
- `snap-one/docs-driverworks-proxyprotocol-mediaplayer`: the media player proxy
  in depth (cover art notifications 16.5.x).
- `snap-one/docs-driverworks-fundamentals`: proxies, connections, multi-proxy
  drivers.
- `snap-one/docs-driverworks-api`: the Lua API (`C4:SendToDevice`,
  `C4:UpdateProperty`, URL calls…).
- `snap-one/docs-driverworks-xml`: `driver.xml` reference.
- `snap-one/docs-driverworks` (the SDK):
  - sample drivers, including `uibutton_remote_icons`, `dynamic_lists`,
    `generic_http`, `websocket` and `oauth_example`;
  - **`JS Demo Driver/JavascriptAPIDemo.c4z`**;
  - `icon_templates/OS3` (icon sizes 70/90/300/512/1024).
- `snap-one/drivers-common-public`: Snap One's shared Lua libraries.
- `snap-one/iport`: where the legacy media player notifications came from.
- Snap One's minidriver guide: the warning that changing proxies in an update
  corrupts projects.

**Other drivers worth reading:**

| Repo | Why |
|---|---|
| [Leighm0/WebView](https://github.com/Leighm0/WebView) | Minimal UI Button web view driver (GPL-3.0) |
| corytron/c4-hue-driver | Multi-proxy driver with UI Buttons; OS-version table |
| Greg-MM/C4-AndroidTV | Android TV control from Control4 |
| HomelabEngineer/Control-Zank-Android-Remote | IP remote for Android boxes through the Zank Remote app; press-and-hold repeat |
| bmrowe/control4-apple-tv, 13mralex/c4-pyatv-remote | Apple TV control |
| hkaczmarek/control4-roku-streambar | Roku |
| bphillips09/Control4-HA-Media-Player, garrynewman/Control4.MceControllerDriver, zbaylin/c4-zidoox9s, jacobmoses10/Moonlight-Control4-Minidriver | More media drivers and minidriver patterns |
| Chowmain Kaleidescape driver + guide (your zip) | Uses both proxies; "no cover art to touch screens" |
| Snap One Roku Player driver | Media Service + media player + AV switch in one driver |

**APIs and platform docs:**

- Streaming Availability API v4 (Movie of the Night):
  - search: `/shows/search/title`;
  - episodes: `/shows/{id}?series_granularity=episode`.
- Android TV:
  - Watch Next / `TvContractCompat.WatchNextPrograms`;
  - `MediaSessionManager` with `NotificationListenerService`;
  - background activity starts with `SYSTEM_ALERT_WINDOW`;
  - `intent://` URIs.
- NanoHTTPD 2.3.1 (read every request body).
- Roku External Control Protocol (ECP).

---

## 12. Tools, tests and skills

**In the repo:**

| Command | What it does |
|---|---|
| `lua5.1 control4/test/test_driver.lua` | Driver behaviour tests (542), using the Control4 stub `control4/test/c4stub.lua` |
| `lua5.1 control4/test/test_search.lua` | Search and episode tests (202) |
| `lua5.1 control4/test/test_roku.lua` | Roku Bridge tests (266) |
| `python3 control4/tools/mutate.py` | Mutation check: 45 deliberate bugs, each must make a test fail. The mutants match 0.8.3's code, so expect to update them after 0.9.0 |
| `python3 control4/tools/build_c4z.py --driver shield_bridge` | Builds `dist/shield_bridge.c4z` and sanity-checks it |
| `python3 control4/tools/gen_icons.py` | Regenerates the icon sets |
| `cd shield-bridge && ./gradlew assembleDebug` | Builds the app, signed with the fixed key |

**CI:** `.github/workflows/build.yml` runs on every push to the branch:

- the tests;
- both c4z builds and the APK;
- a GitHub prerelease named `build-N` with the APK and the c4z attached.

**Claude Code skills and features that helped, or will:**

- **Multi-agent review and verification workflows:** independent reviewers,
  then a separate pass that confirms or rejects each finding. That's how
  section 8 was found.
- **Mutation testing** (above): the best check that tests mean something.
- **Playwright** (preinstalled in Claude's cloud sessions): screenshot the D-pad
  page at phone and T4 sizes before it goes near a controller.
- **`modern-web-guidance` skill:** useful for the page, but check every
  suggestion against Firefox 96. The touch screens are not modern browsers.
- **`/code-review`:** a quick correctness pass before each release.

---

## 13. Repo map

```
shield-bridge/                 Android TV app (Kotlin, NanoHTTPD, port 8765)
  app/debug.keystore           fixed signing key, so updates install in place
control4/shield_bridge/        the Shield Bridge driver: driver.xml, driver.lua, icons, www/documentation
control4/roku_bridge/          Roku Bridge 0.4.0 (shelved)
control4/test/                 Lua tests and the Control4 stub
control4/tools/                build_c4z.py, gen_icons.py, mutate.py
docs/SETUP.md                  install and Composer setup
docs/API.md                    the app's HTTP API
docs/ROKU.md                   Roku notes
docs/HANDOFF.md                this file
.github/workflows/build.yml    CI and releases
```

**Starting a new session:** point it at this file and the branch, and repeat
the ground rules in section 3.
