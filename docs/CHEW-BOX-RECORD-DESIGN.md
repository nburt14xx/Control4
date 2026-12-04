# Chew Box: one-press Record and "add app" (design note)

> **Correction (after the auto-record investigation):** on an M2 the apps run
> through `modbrowser`, whose recorder is `gpu-screen-recorder`, not the
> `srecord.sh` / SimpleScreenRecorder path described in sections 1-3 below.
> The idea is unchanged (the box has a no-dialog start), but the command is
> `modbrowser -n <App>:<n> rec "<title>" <season> <episode> <minutes>`, with
> the app already open and playing. Confirm on the box which recorder runs
> (`ps` during a recording) before building. See
> [`CHEW-BOX-AUTORECORD-DESIGN.md`](CHEW-BOX-AUTORECORD-DESIGN.md).

Status: **design only, nothing here is built yet.** The driver's Record key
still sends the box's own `key.streamrecord` (the interactive recorder).
Facts below come from reading the box's scripts in `/opt/System/bin`
(read-only copy); items marked *verify* need a test on the box.

## 1. How recording works today

- Remote Record → driver → `api://key.streamrecord` → the server presses
  `ctrl+r` → the box runs `srecord.sh` for the app on screen.
- `srecord.sh` asks, one dialog at a time:
  1. "Start playing video, then press OK to Begin Recording"
  2. Title (combo box: new title, last-used titles for this app)
  3. Movie or Season #, then Episode #
  4. Duration (1 min … 4:00)

  Then it calls `mod-record.sh load / run`, and SimpleScreenRecorder captures
  the Chrome window (OpenGL inject) plus audio to
  `$streamrec/<Title>/Season NN/<Title> SNNENN.mkv`.
- Five dialogs with a D-pad is the "clunky" part.

## 2. What the script already accepts

`srecord.sh` takes every answer as an argument, so the dialogs can be skipped:

| Argument | Skips |
|---|---|
| `-batch` | the "press OK to begin" dialog |
| `-title "<name>"` | the title dialog |
| `-se S01E03` | season / episode dialogs (omit = movie) |
| `-dur <minutes \| h:mm>` | the duration dialog |
| `-n <AppName>` | finding the app (must be running) |
| `stop`, `status`, `mon` | stop / ask / monitor a recording |

So one press can be:

```
srecord.sh -batch -n Netflix -title "The Bear" -se S01E03 -dur 0:35
```

The driver already reports `App Recording: X` from `state.playback`
(variables RECORDING / RECORDING_APP, events Recording Started/Stopped).

## 3. Proposed one-press flow

Press **Record** while an app is playing:

1. Braun shows a small sheet over the app (it stays running behind):
   **● Record from now** (focused) · **↺ Record from the beginning** · Cancel.
   Title is pre-filled from the last title used in this app
   (`/.t/.srecord.titlelist.<App>`), episode = last episode + 1,
   length = last length used. OK on the focused button = recording starts:
   two presses total (Record, OK).
2. Braun sends one fixed helper command
   `chewbox-ctl.sh record <app> <title-id> <SxE> <h:mm>`; the helper
   validates every field (letters/digits/space only, ≤ 60 chars) and runs
   `srecord.sh -batch …` in the background.
3. Press **Record** again while recording → "Stop recording?" (OK = `srecord.sh stop`).
4. **Edit** on the sheet opens the on-screen keyboard (same one as Search)
   for title / episode / length. Only needed when the guess is wrong.

"From the beginning": streaming apps give no generic "restart" command.
Plan: Braun sends the app's own restart keys before starting the recorder
(Netflix/Hulu/Max: hold ⏪ / press Home in the player; per-app table,
*verify each app*). Apps without a known sequence show only "Record from now".

Filing and cover art: the recorder already files under
`Title/Season NN/`; after it stops, the box's own `recorded-2-series.sh`
and metadata lookup run (*verify*), and the Braun library picks up the
new item at its next `state.movies` change.

Driver change when this lands: `ACTIONS["Stream Record"]` becomes
`"record:toggle"` (a new allowed helper request), keeping the
Kaleidescape-style key binding so the Record button needs no programming.

## 4. "App not installed → add it?"

- On this box apps aren't installed; each is a launcher script
  (`modulus-<App>.sh` or a custom service) and a row in the `streamapps`
  table. An app missing from the home screen is **hidden**
  (`streamapps.hide='1'`), not absent.
- `play.app:<name>` runs `app <name>`, which picks the first launcher whose
  name matches; if none matches it silently does nothing.
- Proposed flow:
  1. Search (or the driver's Launch App) asks for an app that isn't in
     `get.apps:video`.
  2. Braun checks the hidden list with a new helper command, `chewbox-ctl.sh apps-hidden`.
  3. If the app is there, Braun shows "Netflix isn't on your home screen. Add it?"
     with Add (focused) and Cancel.
  4. Add runs `chewbox-ctl.sh app-show <name>`. That sets `hide='0'` for that row and regenerates the menu XML with `add-stream-svc.sh -video -upd` (*verify* this rebuilds the menu without a dialog). The app is then launched.
  5. If it is not in the table at all, Braun says the app isn't available on this box. Adding brand-new custom apps (name + URL) stays in the box's own Settings.

## 5. To check on the box before building

- `srecord.sh -batch …` starts with no dialog while an app plays full screen.
- The title list file name and format (`/.t/.srecord.titlelist.<App>`).
- Per-app "restart from beginning" key sequences.
- `add-stream-svc.sh -video -upd` regenerates the menu without prompts.
- Whether `mythtv` may run these from the `:6555` server (it runs the same user's scripts today).
