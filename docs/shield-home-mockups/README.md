# Shield TV home screen: seven design options

Mock-ups for a replacement home screen (launcher) for the NVIDIA Shield TV, to live in the Shield
Bridge app. It shows three things only: Continue Watching, the owner's apps, and Search, plus a
clock and a quiet way into Settings. Style brief: Teenage Engineering, Nothing, Dieter Rams and
Frutiger Aero, blended; each option leads with a different one.

**Status:** seven options rendered. Waiting for the owner to pick one. Nothing here ships in the APK yet.

| # | Name | Lead | Sheet |
|---|------|------|-------|
| 1 | Glyph | Nothing | `shots/1_glyph.jpg` |
| 2 | Dial | Dieter Rams | `shots/2_braun.jpg` |
| 3 | Field | Teenage Engineering | `shots/3_field.jpg` |
| 4 | Shelf | Frutiger Aero | `shots/4_aero.jpg` |
| 5 | Split | Nothing x Aero | `shots/5_split.jpg` |
| 6 | Index | Rams x TE | `shots/6_index.jpg` |
| 7 | Dock | Aero x Nothing | `shots/7_dock.jpg` |

`shots/0_overview.jpg` shows all seven side by side. Each sheet has the default view on top and three
focus states below (fourth show, third app, Search). Posters and app art are placeholders; no brand logos.

## What the pictures are

Real Android views drawn at 1920 x 1080 (960 x 540 dp), rendered headlessly with Robolectric's native
graphics. The code in `src/` follows the constraints for the real build: Kotlin, plain framework, no
XML, no AndroidX, no font or bitmap assets, API 28+, nothing that needs API 31 blur.

- `UiHomeModel.kt`: the small contract each option implements (`HomeScreen.build(ctx, model, actions)`).
- `HomeKit.kt`: shared drawing kit (dp-scaled canvas, `Tile` focusable control, dot-matrix type, placeholder art).
- `Option1Glyph.kt` ... `Option7Dock.kt`: one file per option.
- `RenderTest.kt`: the screenshot harness. It also walks the D-pad focus graph; see `shots/focus-audit.txt`
  (every control is reachable in all seven).
- `harness-build.patch`: the Gradle changes the harness needs. Apply to a scratch copy, not to the app.

## Rendering again

1. Copy `shield-bridge/` somewhere scratch and apply `src/harness-build.patch`.
2. Put the `Option*.kt`, `HomeKit.kt` and `UiHomeModel.kt` files in `app/src/main/kotlin/dev/shieldbridge/home/`
   and `RenderTest.kt` in `app/src/test/kotlin/dev/shieldbridge/home/`.
3. Install the Android SDK (`platforms;android-34`, `build-tools;34.0.0`) and set `ANDROID_HOME`.
4. Run `gradle :app:testDebugUnitTest -Dshots=/abs/output/dir` (add `-Donly=3,6` to render a subset).

## Known gaps to close in the real build

- D-pad routes come from Android's default focus search. All controls are reachable, but a few moves are
  odd (for example Up from the Index strip lands in the app list). Wire `nextFocus*` explicitly.
- Shaders and paths are allocated while drawing. Cache them per view before this runs on the Shield.
- Real posters come in several aspect ratios; the cards assume 16:9 and should centre-crop.
- Options 2, 3, 4 and 7 show apps as round or square icons. TV apps always have a 16:9 banner but not
  always a good icon, so those options need an icon-with-banner-fallback rule.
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
