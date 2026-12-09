# Shield TV home screen: design options

Mock-ups for a replacement home screen (launcher) for the NVIDIA Shield TV, to live in the Shield
Bridge app. It shows three things only: Continue Watching, the owner's apps, and Search, plus a
clock and a quiet way into Settings.

**Status:** round 2. Round 1 (seven different layouts) was rejected by the owner. Round 2 uses one
layout, borrowed from the Apple TV home screen, in five styles. Waiting for a pick. Nothing here ships
in the APK yet.

**Layout (same in every style):** a top shelf of large Continue Watching cards; below it a dock row of
six app tiles on a plate, with further rows beneath; clock and date top-right. Search is the first tile
and Settings the last. App tiles are the apps' own 16:9 banners in full colour, and only the focused
tile shows its name.

| | Name | Style | Sheet |
|---|------|------|-------|
| A | Aluminium | All four inspirations blended, light | `shots/A_aluminium.jpg` |
| B | Smoked | All four blended, dark | `shots/B_smoked.jpg` |
| C | Mono | Nothing-led | `shots/C_mono.jpg` |
| D | Tray | Dieter Rams + Teenage Engineering | `shots/D_braun.jpg` |
| E | Sky | Frutiger Aero-led | `shots/E_aero.jpg` |

Each sheet has the default view on top and three focus states below. Posters and app art are
placeholders; no brand logos.

## What the pictures are

Real Android views drawn at 1920 x 1080 (960 x 540 dp), rendered headlessly with Robolectric's native
graphics. The code in `src/` follows the constraints for the real build: Kotlin, plain framework, no
XML, no AndroidX, no font or bitmap assets, API 28+, nothing that needs API 31 blur.

- `UiHomeModel.kt`: the small contract each option implements (`HomeScreen.build(ctx, model, actions)`).
- `HomeKit.kt`: shared drawing kit (dp-scaled canvas, `Tile` focusable control, dot-matrix type, placeholder art).
- `ShelfHome.kt`: the layout, plus `ShelfThemes` (one `ShelfTheme` of colours and switches per style).
- `RenderTest.kt`: the screenshot harness. It also walks the D-pad focus graph; see `shots/focus-audit.txt`
  (every control is reachable in all five).
- `harness-build.patch`: the Gradle changes the harness needs. Apply to a scratch copy, not to the app.

## Rendering again

1. Copy `shield-bridge/` somewhere scratch and apply `src/harness-build.patch`.
2. Put `ShelfHome.kt`, `HomeKit.kt` and `UiHomeModel.kt` in `app/src/main/kotlin/dev/shieldbridge/home/`
   and `RenderTest.kt` in `app/src/test/kotlin/dev/shieldbridge/home/`.
3. Install the Android SDK (`platforms;android-34`, `build-tools;34.0.0`) and set `ANDROID_HOME`.
4. Run `gradle :app:testDebugUnitTest -Dshots=/abs/output/dir` (add `-Donly=A,D` to render a subset).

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
