# Setup

Two things to install: the **Shield Bridge** app on the NVIDIA Shield, and the
**Shield Bridge** driver in Composer Pro.

## 1. Build or download

- Every push builds both pieces in GitHub Actions. Open the latest run under
  *Actions* and download the `shield-bridge-apk` and `shield_bridge-c4z` artifacts.
- Or build locally:
  - driver: `python3 control4/tools/build_c4z.py` writes `dist/shield_bridge.c4z`
  - app: open `shield-bridge/` in Android Studio and run *Build > Build APK*, or
    `cd shield-bridge && ./gradlew assembleDebug` with the Android SDK installed.

## 2. Shield

1. On the Shield, enable **Settings > Device Preferences > About > Build** (tap
   seven times) then **Developer options > Network debugging**. From a PC:

   ```
   adb connect <shield-ip>:5555
   adb install -r app-debug.apk
   ```

   Any sideloading method works; adb is just the quickest.

2. Open **Shield Bridge** from the apps row. The service starts automatically.
3. Press **Grant 'TV listings' permission** and accept the dialog.
4. Press **Allow 'Display over other apps'** and switch it on for Shield Bridge.
5. If either screen does not appear on your firmware, grant from the PC instead:

   ```
   adb shell pm grant dev.shieldbridge android.permission.READ_TV_LISTINGS
   adb shell appops set dev.shieldbridge SYSTEM_ALERT_WINDOW allow
   ```

6. Press **Allow 'Notification access'** and turn on *Shield Bridge: what's
   playing*. This lets Control4's Now Playing show whatever is playing, even a
   show started with the Shield remote. The app never reads notifications;
   Android only shares other apps' "now playing" info with apps that have this
   access. From a PC instead:

   ```
   adb shell cmd notification allow_listener dev.shieldbridge/dev.shieldbridge.MediaListener
   ```

7. Press **Test: read Continue Watching**. It lists what has been watched on the
   box. If it is empty, play something in Netflix for a minute, back out, and
   try again.
8. Note the address on screen, e.g. `http://192.168.1.50:8765`, and give the
   Shield a DHCP reservation so it does not change.

Check from a browser on the LAN: `http://192.168.1.50:8765/api/status` should
show both permissions `true`.

## 3. Composer Pro

1. **Driver > Add or Update Driver or Agent**, pick `shield_bridge.c4z`. The
   file must have exactly that name: Control4 serves the driver's icons from a
   path named after the file, so a copy saved as `shield_bridge (1).c4z` or
   with a version in its name shows "?" on the Now Playing buttons and a
   generic device icon. The read-only *Driver File* property shows the
   installed name.
2. Add *Shield Bridge* (under NVIDIA) to the room that has the Shield.
3. **Connections**. The driver adds two devices: **Shield Bridge Remote**, the
   room's Shield source with Control4's standard D-pad remote screen, and
   **Shield Bridge**, the lists (Continue Watching, Apps, Search). The real
   Shield driver is only used behind the scenes for remote keys:
   - Move the Shield's own driver to a room nobody uses (a "Equipment" room),
     and disconnect its HDMI and audio outputs from the TV or AVR.
   - Bind Shield Bridge **Video Out** and **Audio Out** to the TV or AVR input
     the Shield is physically plugged into. Shield Bridge Remote needs no
     wiring; it feeds Shield Bridge internally.
   - The main room now lists Shield Bridge Remote and Shield Bridge under
     Watch. Rename them in Composer if you like (for example "Shield" and
     "Shield Shows").
4. **Properties**:
   - *Bridge Address*: `192.168.1.50` (port 8765 assumed) or `host:port`.
   - *Shield Control Device ID*: the device ID of the Shield's own driver
     (hover over it in the project tree to see it). Arrow, OK, back and
     transport buttons pressed on Shield Bridge are relayed to it.
   - *Shield MAC Address*: only if you want Wake-on-LAN (*Wake on Select* = On).
   - *API Key*: only if you turned it on in the app.
5. **Actions > Test Connection**, then read the Lua output tab. It prints the
   app version and the two permission states.
6. Refresh Navigators.

## Optional: search with posters inside Control4

The streaming apps expose no search, so results come from the Streaming
Availability API (Movie of the Night), a database of what streams where in 66
countries. It has a free plan that needs no payment details.

1. Get a key: follow the Authentication guide at
   `docs.movieofthenight.com` (or subscribe on RapidAPI and set
   *Search API Service* to RapidAPI).
2. In Composer, Shield Bridge properties: paste it into **Search API Key**, and
   set **Search Country** to your two-letter code (`us` by default).
3. **Actions > Test Search**, then read the Lua tab. Expect a line such as
   `Shield Bridge search OK: 5 results for "Severance" in US` followed by each
   title and the installed apps that carry it.
4. Refresh Navigators. Tap the magnifier in Shield Bridge, or use the Search
   tab's **Show results here** button.

Behaviour worth knowing:

- Only what streams in your country is shown, and each result names the
  installed Shield app that plays it. *Search Includes* adds add-ons or
  rent/buy; the default is subscription and free only.
- Tapping a movie plays it. Tapping a series lists its seasons and episodes
  (*Series In Search* = Show episodes, the default): **Resume** first when the
  show is in Continue Watching, then **Open the show**, then every episode
  that app carries. Tapping an episode opens that episode in the app. Each
  episode list is one extra search-service request, cached for 30 minutes.
  *Series In Search* = Open the show skips the list and opens the show's page.
- If an app refuses the link, the driver opens the app instead.
- Results are cached for ten minutes per search to stretch the free quota.

## 4. Daily use

- **Watch > Shield Bridge Remote** is the room's Shield source: Control4's
  standard remote screen with the D-pad, transport, menu and number keys, as
  for a cable box or Kaleidescape. Its keys are relayed to the Shield Control
  Device.
- **Watch > Shield Bridge** opens the lists. Opening them never changes the
  room's source, so you can browse while something plays. Tap a show under
  **Continue Watching** and it resumes where it stopped. Starting a show, an
  app or a room favorite from a touch screen also puts that room on Shield
  Bridge Remote if it is not already there (*Select Room Source* = From touch
  screens, the default). A room that reports it is already on Shield Bridge
  Remote is not selected again, a room gets at most one select every ten
  seconds, and nothing is sent when the room's source cannot be read.
  *Select Room Source* = Never (no room commands) sends no room command at
  all: choose Shield Bridge Remote under Watch yourself.
- **Updating from a version before 0.8.2.** Those versions relied on Control4
  selecting the source when the lists were opened, and stored *Select Room
  Source* = Never by default. On the first start that Never becomes **From
  touch screens**, and the Lua output says so, because otherwise starting a
  show would no longer bring the room to the Shield. Choose **Never (no room
  commands)** afterwards if you want the driver to leave rooms alone; that
  choice is kept. An older *Select Shield Bridge* becomes *From touch screens
  and programming*.
- With *Wake on Select* = On the Shield is woken when Shield Bridge Remote is
  selected or something is launched, once: a launch that also switches the
  room does not wake it a second time.
- While something is playing or paused, the Continue Watching list starts with
  a **Now playing** row: the live thumbnail, title, app and position. When the
  Shield reports nothing (no Notification access, or an app that publishes
  nothing), the row is **Last started**: the last show started from Control4
  with its poster. This row is where the thumbnail lives; Control4's remote
  screen draws no artwork (the driver sends it there anyway, in case a screen
  shows it).
- Long-press (or use the item's action menu) > **Add to Room Favorites** to
  pin a show to the room's home screen for one-tap resume.
- **Apps** tab opens any installed TV app.
- The physical remote's arrows, OK, back and transport buttons work as usual:
  Shield Bridge relays them to the Shield Control Device.
- What is playing is read from the Shield itself, however the show was
  started. *Now Playing Refresh (s)* sets how often it checks while the source
  is selected (default 5).
- The **Remote** tab in the lists is an on-screen key list, for a quick press
  without leaving the lists.
- *After Launch* sets what the touch screen shows after you start something
  from the lists: **Go to Now Playing** asks Control4 for the Now Playing page
  (Control4 may only offer it while Shield Bridge itself is the room's
  source), **Stay on list** stays put. It sends no room command. The room's
  active-source button opens the D-pad screen at any time.

### One physical button

Program a keypad button or SR-260 custom button:

1. *Shield Bridge > Resume Latest* with *Room* set to the room.

The command resumes the most recently watched item on the Shield. For the
button to also turn the room on, set *Select Room Source* to **From touch
screens and programming** (the room is then put on Shield Bridge Remote unless
it is already there); otherwise add your own room command before it. It wakes
the Shield only with *Wake on Select* = On.

## 5. Troubleshooting

| symptom | check |
| --- | --- |
| *Bridge Status* is Offline | address, the app is open or its service running, controller can reach port 8765 |
| list empty | TV listings permission; something must have been watched since granting |
| tap does nothing on the TV | 'Display over other apps' not granted |
| show opens on its detail page | that app ignores Google's resume guideline; press Play once |
| images missing on touch screens | touch screen must reach the Shield's IP directly (same VLAN or routed) |
| Netflix asks "Who's watching?" | Netflix profile gate on cold start; pick once, later launches go straight in |
| "?" on Now Playing buttons, generic device icon | driver file not named exactly `shield_bridge.c4z`; see *Driver File* property |

Turn on *Debug Mode* in the driver to see every HTTP call in the Lua output.
