# Shield TV home screen: design options

Mock-ups for a replacement home screen (launcher) for the NVIDIA Shield TV, to live in the Shield
Bridge app. It shows three things only: Continue Watching, the owner's apps, and Search, plus a
clock and a quiet way into Settings.

**Status:** round 3. Round 1 (seven different layouts) and round 2 (five styles including Frutiger
Aero, tiles showing app names) were rejected by the owner. Round 3 keeps the Apple-TV-style layout,
drops Aero, and shows apps as logo tiles with no names. Waiting for a pick. Nothing here ships in the
APK yet.

**Layout:** a top shelf of Continue Watching; below it a dock row of six app tiles, with further rows
beneath; clock and date top-right. Search is the first tile and Settings the last. Tiles are logos only,
as on the Shield's own home screen; the focused tile grows and shows its name underneath. Options 2, 4
and 5 use a hero top shelf (one large picture, facts beside it, a queue of thumbnails); the rest use a
row of cards.

| # | Style | Sheet |
|---|------|-------|
| 1 | Nothing, black: one-colour logos that invert on focus | `shots/1_nothing_black.jpg` |
| 2 | Nothing, white: hero shelf, white tray | `shots/2_nothing_white.jpg` |
| 3 | Teenage Engineering, field grey: hairlines, lamps, orange brackets | `shots/3_te_field.jpg` |
| 4 | Teenage Engineering, charcoal: hero shelf, orange ring | `shots/4_te_charcoal.jpg` |
| 5 | Dieter Rams, light: hero shelf, orange bar under the focus | `shots/5_rams_light.jpg` |
| 6 | Dieter Rams, black: recessed tray, one yellow | `shots/6_rams_black.jpg` |
| 7 | All three: aluminium, dot-matrix clock, black brackets, one red | `shots/7_blend.jpg` |

`shots/0_overview.jpg` shows all seven. Each sheet has the default view on top and three focus states
below. The logo tiles are invented stand-in marks and the posters are drawn placeholders: on the Shield
every tile is the banner the app itself ships, and every card is the real artwork.

## What the pictures are

Real Android views drawn at 1920 x 1080 (960 x 540 dp), rendered headlessly with Robolectric's native
graphics. The code in `src/` follows the constraints for the real build: Kotlin, plain framework, no
XML, no AndroidX, no font or bitmap assets, API 28+, nothing that needs API 31 blur.

- `UiHomeModel.kt`: the small contract each option implements (`HomeScreen.build(ctx, model, actions)`).
- `HomeKit.kt`: shared drawing kit (dp-scaled canvas, `Tile` focusable control, dot-matrix type, placeholder art).
- `ShelfHome.kt`: the layout, plus `ShelfThemes` (one `ShelfTheme` of colours and switches per style).
- Option 1 shows logos in one colour. With real banners that means a greyscale filter, not true one-colour marks.
- `RenderTest.kt`: the screenshot harness. It also walks the D-pad focus graph; see `shots/focus-audit.txt`
  (every control is reachable in all seven).
- `harness-build.patch`: the Gradle changes the harness needs. Apply to a scratch copy, not to the app.

## Rendering again

1. Copy `shield-bridge/` somewhere scratch and apply `src/harness-build.patch`.
2. Put `ShelfHome.kt`, `HomeKit.kt` and `UiHomeModel.kt` in `app/src/main/kotlin/dev/shieldbridge/home/`
   and `RenderTest.kt` in `app/src/test/kotlin/dev/shieldbridge/home/`.
3. Install the Android SDK (`platforms;android-34`, `build-tools;34.0.0`) and set `ANDROID_HOME`.
4. Run `gradle :app:testDebugUnitTest -Dshots=/abs/output/dir` (add `-Donly=3,6` to render a subset).

## Known gaps to close in the real build

- D-pad routes come from Android's default focus search. All controls are reachable, but a few moves are
  odd (for example Down from Search skips to the end of the dock row). Wire `nextFocus*` explicitly.
- Shaders and paths are allocated while drawing. Cache them per view before this runs on the Shield.
- Real posters come in several aspect ratios; the cards assume 16:9 and should centre-crop.
- App reordering and hiding (hold OK on an app) is not drawn yet.

## After a pick

Build `HomeActivity` in `shield-bridge/` with the chosen option wired to real data: `WatchNextRepository.query()`,
`ArtCache`, the leanback app list and banners from `BridgeServer`, and `Launcher` for opening things. Intent
filter `MAIN` + `HOME` + `DEFAULT`, `singleTask`, Back does nothing at the root. Search tries
`android.search.action.GLOBAL_SEARCH`, then `ACTION_ASSIST`, then `ACTION_WEB_SEARCH`.

Making it the Home button is a one-time adb step, and it is reversible:

```sh
adb shell pm disable-user --user 0 com.google.android.tvlauncher
adb shell pm enable com.google.android.tvlauncher   # undo
```

A Shield firmware update can switch the stock launcher back on; run the first command again.
