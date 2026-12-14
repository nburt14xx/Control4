# Shield Bridge HTTP API

The app listens on every interface of the Shield, port `8765` by default. All
responses are JSON except the two image endpoints. If an API key is enabled in
the app, every request must carry it as an `X-Api-Key` header or `?key=` query
parameter; otherwise the server answers `401`.

Try it from any browser on the LAN: `http://<shield-ip>:8765/api/status`.

## GET /api/status

```json
{
  "ok": true,
  "app": "shield-bridge",
  "version": "0.1.0",
  "device": "NVIDIA SHIELD Android TV",
  "android": 30,
  "port": 8765,
  "addresses": ["192.168.1.50"],
  "apiKeyRequired": false,
  "permissions": { "readTvListings": true, "displayOverOtherApps": true, "notificationAccess": true },
  "watchNextCount": 14,
  "watchNextError": "",
  "uptimeMs": 123456
}
```

Both permissions must be `true` for the integration to work: the first to read
the list, the second to start another app from the background.

## GET /api/continue

Query parameters:

| name | meaning |
| --- | --- |
| `limit` | max rows, default 50 |
| `types` | comma list of `CONTINUE,NEXT,NEW,WATCHLIST`; default all |
| `package` | only rows from this app package |
| `all=1` | include rows the user hid (`browsable=false`) |

Rows are ordered newest engagement first.

```json
{
  "ok": true,
  "generatedAt": 1763500000000,
  "total": 14,
  "items": [
    {
      "id": 101,
      "package": "com.netflix.ninja",
      "app": "Netflix",
      "title": "Severance",
      "episodeTitle": "Hide and Seek",
      "season": "2",
      "episode": "4",
      "type": "TV_EPISODE",
      "watchNextType": "CONTINUE",
      "positionMs": 1200000,
      "durationMs": 3300000,
      "progress": 36,
      "lastEngagementMs": 1763499000000,
      "art": "http://192.168.1.50:8765/api/art/101",
      "artSource": "https://.../poster.jpg",
      "artWidth": 200,
      "artHeight": 300,
      "intentUri": "intent://www.netflix.com/title/81233755#Intent;scheme=https;...;end",
      "contentId": "81233755",
      "description": "",
      "browsable": true
    }
  ]
}
```

`watchNextType` meanings, from Android's Watch Next contract:

- `CONTINUE`: stopped part-way; launching resumes at the saved position.
- `NEXT`: the next episode after one that was finished.
- `NEW`: a new episode of a followed series.
- `WATCHLIST`: added to a watchlist, not started.

## GET /api/art/{id}

The row's poster, fetched once by the Shield and cached on its disk. Use this
rather than `artSource` so touch screens never talk to a CDN.

## GET /api/apps

```json
{ "ok": true, "apps": [ { "package": "com.netflix.ninja", "label": "Netflix", "icon": "http://192.168.1.50:8765/api/icon/com.netflix.ninja" } ] }
```

## GET /api/icon/{package}

PNG of the app's TV banner (or icon).

## POST /api/launch

Body (JSON) or query string with exactly one of:

| field | effect |
| --- | --- |
| `id` | launch the Watch Next row's own intent, which resumes playback |
| `intentUri` | launch an `intent://...` string or plain URL |
| `url` | open a deep link such as `https://www.netflix.com/title/80057281?source=30` |
| `package` | open an app's TV launcher activity |

```
curl -X POST http://192.168.1.50:8765/api/launch -H 'Content-Type: application/json' -d '{"id":101}'
curl 'http://192.168.1.50:8765/api/launch?url=https://www.youtube.com/watch?v=dQw4w9WgXcQ'
```

Response `{"ok":true,"message":"launched","launched":"..."}`, or `400` with
`"ok":false` and the reason in `message` when the app could not open what was
asked. The message carries a warning when 'Display over other apps' is not
granted, because Android then silently drops background launches.

## GET /api/nowplaying

What is playing now, from Android's media sessions, whichever way it was
started (Control4, the Shield remote, inside the app). Needs the app's
notification listener enabled (*Notification access*); otherwise `403`.

```json
{ "ok": true, "active": true, "package": "com.netflix.ninja", "app": "Netflix",
  "state": "playing", "title": "Hide and Seek", "subtitle": "Severance",
  "artist": "", "album": "", "durationMs": 3300000, "positionMs": 1200000,
  "artKey": "1f3a9c", "art": "http://192.168.1.50:8765/api/nowplaying/art?v=1f3a9c" }
```

`state` is `playing`, `paused`, `buffering`, `seeking`, `stopped` or `other`.
`active` is `false` when nothing is playing or paused. Apps fill the text fields
differently: video apps usually put the episode or film in `title` and the
show in `subtitle` or `artist`. `art` is empty when the app published no
picture; `artKey` changes when the title or picture changes.

## GET /api/nowplaying/art

JPEG (at most 720 px) of the current session's artwork, or the image the app
linked to. `404` when there is none. The `v` query parameter is only for
cache busting.

## GET or POST /api/wake

Send it without a body. App versions up to 0.2.0 did not read a body sent
here, and the unread bytes broke the next request on the same connection
(`HTTP verb {}POST unhandled`). From 0.2.1 the app reads the body of every POST
and PUT, whatever the path; a body on any other method is still left unread.

Best-effort display wake: acquires a short wake lock and shows a transparent
activity that asks for the screen to turn on. From 0.2.2 it does nothing when
the Shield is already awake (`"message":"already awake"`), so a wake can no
longer cover or pause what is playing, and the wake activity runs in its own
task. Pair it with Wake-on-LAN from the Control4 side for a Shield in deep
standby.

## Playlists (app 0.2.7+)

Named lists of shows, episodes and movies, stored on the Shield in `filesDir/playlists.json`
(kept across app updates, lost on uninstall: use export/import). Every answer is JSON with `ok`.

An item: `{id, itemId (same), title, subtitle, app (label), package, art, intentUri, url, uri (whichever
link is set), durationMs, addedMs}`. `art` is a web URL; a poster the Shield can only read itself
comes back as `http://<shield>/api/playlists/{id}/art/{itemId}`.

| Call | Body / query | Answer |
|---|---|---|
| `GET /api/playlists` | | `playlists: [{id, name, count, art: [<=4], apps, shuffle, updatedMs}]`, `player` |
| `POST /api/playlists` | `name` | `id`, `playlist` (duplicate names get " 2") |
| `GET /api/playlists/{id}` | | `playlist` with `items` |
| `POST /api/playlists/{id}/rename` | `name` | `playlist` |
| `DELETE /api/playlists/{id}` or `POST .../delete` | | `deleted` |
| `POST /api/playlists/{id}/items` | `title, subtitle, app, package, art, uri\|intentUri\|url, durationMs, position`; or `fromId` = an id from `/api/continue` (negative for app rows) to copy that row's own link and poster | `item`, `playlist` |
| `DELETE /api/playlists/{id}/items/{itemId}` or `POST .../items/{itemId}/delete` | | `playlist` |
| `POST /api/playlists/{id}/move` | `itemId`, `to` (index) or `delta` (-1/+1) | `playlist` |
| `POST /api/playlists/{id}/play` | `from` (itemId or index), `shuffle`, `repeat`, `advance` = `credits` (default) \| `end` \| `manual` | player state |
| `GET /api/playlists/export` | | the whole file |
| `POST /api/playlists/import` | `data` (an export), `replace` | `imported` |
| `GET /api/player` | | player state |
| `POST /api/player/next` (= `POST /api/playlists/skip`), `/previous`, `/resume`, `/stop` | | player state |

Player state: `{active, phase (idle|launching|playing|paused|stopped|finished|interrupted|error), message,
playlistId, playlistName, index, count, shuffle, repeat, advance, current, next, positionMs, durationMs, watchedMs}`.
`GET /api/nowplaying` also carries it as `playlist`, plus `upNext: {playlistId, playlistName, index, count,
title, subtitle, app, art}` or null.

How the player decides an item is over (PlaylistRules.kt): it follows the item's app's media session every
2 s. It moves on when the position reaches the credits (3 % of an episode, 20 to 90 s; 4 % of a film over
75 min, 1 to 6 min), when the app rolls over to its own next episode, or when the session stops near the
end (or, if the app reports no length, after 15 minutes of watching). Stopping early or another app playing
sets `interrupted`; `POST /api/player/resume` reopens the item. If nothing plays 15 s after a launch it
clicks the focused button once through the text-entry accessibility service (a link that opened the
title's page), and gives up after 10 minutes.

## Shows (app 0.2.8+): the Simkl show tracker

App 0.2.9: `/api/shows/search` sends the user token when signed in (some Simkl client ids demand it on every request).

The library lives in the person's Simkl account (free, personal use). The app signs in with Simkl's device flow (a code to enter at simkl.com/pin), keeps a copy of the library in `filesDir/shows-library.json`, syncs it when `GET /sync/activities` says something changed (every 30 min and after each change made here), reads air dates from Simkl's public calendar file every 6 hours, and watches media sessions: a library show that plays to the credits (85 % of a known length, at least 3 min played) is marked watched when its title names the episode (`S2:E5`, `2x05`, `Season 2 Episode 5`); otherwise, or when `autoMark=ask`, a question is queued under `pending`.

| Route | What it does |
| - | - |
| `GET /api/shows` | `{configured, linked, user, link:{state,userCode,url,secondsLeft}, shows:[...], newCount, pending:[...], recent:[...], syncedMs, calendarMs, error, autoMark}`. `?refresh=1` asks for a sync first. |
| `GET /api/shows/summary` | `{linked, newCount, new:[{id,title,label,airedMs}], pendingCount}` for the driver's poll. |
| `POST /api/shows/config` | `clientId` (Simkl app, type "TV, devices & command line"; changing it signs out), `autoMark` = `auto`, `ask` or `off`. |
| `POST /api/shows/link`, `/link/cancel`, `/unlink` | Start the device code (answer carries `link.userCode`), stop waiting, or revoke the Simkl grant. |
| `POST /api/shows/sync` | Fetch the library again now. |
| `GET /api/shows/search?q=` | Simkl TV search: `[{id, title, year, poster, status}]` (`status` set when already in the library). |
| `POST /api/shows/add` | `simkl`, `imdb`, `tmdb` or `tvdb` id (plus `title`, `year` as a fallback), `to` = `watching` (default), `plantowatch`, `hold`, `completed`. |
| `POST /api/shows/{id}/watched` | `season`, `episode`; without them, the show's next episode. |
| `POST /api/shows/{id}/unwatched` | `season`, `episode`. |
| `POST /api/shows/{id}/status` | `to` = `watching`, `plantowatch`, `hold`, `dropped`, `completed`. |
| `POST /api/shows/{id}/remove` | Removes the show from the Simkl library. |
| `POST /api/shows/pending/{pid}/confirm` or `/dismiss` | Answers a "did you finish ...?" question. |

A show row: `{id, title, year, status, poster, url, imdb, tmdb, tvdb, watched, total, notAired, aired, lastWatchedMs, isNew, last:{season,episode,label}, next:{season,episode,label,title,airedMs}, upcoming:{season,episode,label,title,atMs}}`. `isNew` = an unwatched episode that aired in the last 7 days. Rows come sorted: new first, then shows with something to watch, then shows waiting for an airing, then the rest.

### Recommendations and ratings (app 0.2.10+)

| Route | What it does |
|---|---|
| `GET /api/shows/recs` | `recs`: shows picked from the library (for each seed show, Simkl's "people who liked this also liked" and "similar" lists, added up; seeds are the rated, finished and currently watched shows, recent first; a show rated 4 or lower counts against; the library itself is left out). `trending`: Simkl's weekly trending TV file minus the library. `seeds`: the seed titles. `building` is true until the first build after sign-in. Built again in the background when the library or a rating changes, and daily. |
| `POST /api/shows/recs/refresh` | Builds the lists again now and returns them. |
| `POST /api/shows/{id}/rate` | `rating` 1-10 on Simkl; 0 clears it. Library rows carry `rating`. |

Rec row: `{id, title, year, poster, url, imdb, tmdb, tvdb, score, because: [seed titles], overview, genres, rating, votes, network, status}` (overview, genres and ratings are filled for trending rows; the per-show lists give only title, year, poster and ids).

### Anime, movies and hidden recommendations (app 0.2.12+)

The library, calendar, search, writes and recommendations cover Simkl's three types. Every row, search result and recommendation carries `kind`: `show`, `anime` or `movie`. Anime episodes count straight through (`next.label` is "E13"); a movie has no episodes: `POST /api/shows/{id}/watched` marks it watched (status completed), `/unwatched` takes that back, and its calendar entry (`upcoming`, label "Release") is the release date. `POST /api/shows/add` takes `kind` (default show). Recommendations are one list across all three types, and so is `trending` (TV and movies taking turns, anime too when the library has anime).

| Route | What it does |
|---|---|
| `POST /api/shows/recs/{id}/hide` | Never suggest this title again (kept on the Shield; survives rebuilds). `/unhide` brings one back, `POST /api/shows/recs/unhide` all of them. `GET /api/shows/recs` reports `hiddenCount`. |

### Write queue and Simkl's allowance (app 0.2.13+)

Simkl allows 1 POST a second and, for a free account, about 500 counted calls a day per user (reset at midnight US Eastern; `GET /tv|anime|movies/{id}`, the calendar and trending files are free). So every change (mark, status, rating, add, remove) is queued on the Shield and answered at once; the queue sends one write a second and retries quietly on `429`/`RATE_LIMIT`. `GET /api/shows` reports `saving` (writes still queued), `quotaLeft` (Simkl's X-RateLimit-Remaining), `quotaUntilMs` (when the daily limit lifts, 0 when fine) and `error` (a refused write, or the limit). The library sync waits 20 s after the last edit, checks `/sync/activities` and fetches only the types that moved; the periodic check is every 45 min and pauses when fewer than 25 calls are left. Search is one call (`/search/all`).

### Internet Archive films (app 0.2.14+)

archive.org's free films, played in VLC. None of these calls touch Simkl.

- `GET /api/archive/search?q=<title>&rows=12` -> `{results:[{id, title, year, lengthSec, length ("1h 36m"), downloads, poster, description}]}`. archive.org advancedsearch, `mediatype:movies`, trailer collections left out, most downloaded first, cached 30 min.
- `GET /api/archive/<identifier>` -> the file that would play: `{title, year, url, file, format, width, height, sizeMb, lengthSec, mime, player, poster, vlc}` (`vlc`: whether VLC is installed). Best container first (mp4/m4v, then mkv/webm, then the rest), then the tallest picture, then the biggest file; names with "sample"/"trailer" lose.
- `POST /api/archive/play {id}` -> opens that file in VLC (`org.videolan.vlc`), or in whatever video player handles the file when VLC is missing. Same answer shape as `/api/launch`.
- `POST /api/launch {intentUri:"archive://<identifier>"}` does the same, so a playlist item with that `intentUri` (and `package` `org.videolan.vlc`) plays from the Archive. The driver builds search results, playlist items and recently played rows with it.
- The show tracker gets a hint of the film just started (clean title, year, length), so VLC reporting the file name still ends in "Did you finish <film>?" or an auto-mark when the film is in your Simkl movies.
