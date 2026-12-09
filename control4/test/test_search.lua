-- Run from the repository root:  lua5.1 control4/test/test_search.lua
-- Exercises the in-Control4 search (Streaming Availability API) against a
-- fake C4 runtime. Fixtures follow the API's OpenAPI v4 field names.

package.path = 'control4/test/?.lua;' .. package.path
local stub = require('c4stub')

Properties = {
	['Bridge Address'] = '192.168.1.50',
	['API Key'] = '',
	['Wake on Select'] = 'Off',
	['Select Room Source'] = 'Never',
	['Launch Delay (ms)'] = '0',
	['After Launch'] = 'Go to Now Playing',
	['Rows'] = 'Continue + Up Next + New',
	['Max Items'] = '40',
	['Refresh Interval (s)'] = '0',
	['Debug Mode'] = 'Off',
	['Search API Key'] = '',
	['Search API Service'] = 'Movie of the Night',
	['Search Country'] = 'us',
	['Search Includes'] = 'Subscription and free',
	['Show Titles Not On Shield'] = 'Yes',
	['Series In Search'] = 'Open the show',   -- the episode lists are tested on their own below
	['Search Status'] = '',
}
stub.properties = Properties
dofile('control4/shield_bridge/driver.lua')
PersistData.powerSafeApplied = true

local passed, failed = 0, 0
local function check(cond, msg)
	if (cond) then passed = passed + 1 else failed = failed + 1 print('FAIL: ' .. msg) end
end
local function eq(a, b, msg)
	check(a == b, msg .. ' (got ' .. tostring(a) .. ', want ' .. tostring(b) .. ')')
end
local function find(s, pat, msg)
	check(type(s) == 'string' and s:find(pat, 1, true) ~= nil, msg .. ' (missing "' .. pat .. '" in ' .. tostring(s):sub(1, 300) .. ')')
end
local function lacks(s, pat, msg)
	check(type(s) == 'string' and s:find(pat, 1, true) == nil, msg .. ' (unexpected "' .. pat .. '")')
end
local DOT = ' \194\183 '

-- complete the first outstanding request whose URL contains `pat`
local function respondTo(pat, code, body, err)
	for i, r in ipairs(stub.urlRequests) do
		if (r.url:find(pat, 1, true)) then
			table.remove(stub.urlRequests, i)
			r.callback(1, body, code, { ['Content-Type'] = 'application/json' }, err)
			return r
		end
	end
	return nil
end
local function pending(pat)
	local n = 0
	for _, r in ipairs(stub.urlRequests) do if (r.url:find(pat, 1, true)) then n = n + 1 end end
	return n
end
local function lastReply() return stub.proxyMessages[#stub.proxyMessages].params end
local function drainLaunches(code, body)
	local seen = {}
	while (pending('/api/launch') > 0) do
		table.insert(seen, respondTo('/api/launch', code or 200, body or '{"ok":true,"message":"launched"}'))
	end
	return seen
end

local APPS = '{"ok":true,"apps":[' ..
	'{"package":"com.netflix.ninja","label":"Netflix","icon":""},' ..
	'{"package":"com.wbd.stream","label":"HBO Max","icon":""},' ..
	'{"package":"com.hulu.livingroomplus","label":"Hulu","icon":""},' ..
	'{"package":"com.disney.disneyplus","label":"Disney+","icon":""}]}'

local function svc(id, name)
	return '{"id":"' .. id .. '","name":"' .. name .. '","homePage":"https://example.com/","themeColorCode":"#000000",' ..
		'"imageSet":{"lightThemeImage":"x","darkThemeImage":"x","whiteImage":"x"}}'
end
local function poster(id)
	local b = 'https://cdn.movieofthenight.com/show/' .. id .. '/poster/vertical/en/'
	return '{"verticalPoster":{"w240":"' .. b .. '240.jpg","w360":"' .. b .. '360.jpg","w480":"' .. b .. '480.jpg","w600":"' .. b .. '600.jpg","w720":"' .. b .. '720.jpg"},' ..
		'"horizontalPoster":{"w360":"h","w480":"h","w720":"h","w1080":"h","w1440":"h"}}'
end
local function opt(service, otype, link, extra)
	return '{"service":' .. service .. ',"type":"' .. otype .. '","link":"' .. link .. '","audios":[],"subtitles":[],' ..
		'"expiresSoon":false,"availableSince":1700000000' .. (extra or '') .. '}'
end
local function show(id, stype, title, yearField, options)
	return '{"itemType":"show","showType":"' .. stype .. '","id":"' .. id .. '","imdbId":"tt' .. id .. '","tmdbId":"' .. stype .. '/' .. id .. '",' ..
		'"title":"' .. title .. '","overview":"o","' .. yearField .. ':2024,"originalTitle":"' .. title .. '","genres":[],"cast":[],"rating":80,' ..
		'"imageSet":' .. poster(id) .. ',"streamingOptions":' .. options .. '}'
end

local SEARCH_JSON = '[' ..
	-- movie: Max subscription (with a direct video link) + a 4K rental on Prime
	show('1001', 'movie', 'Dune: Part Two', 'releaseYear"', '{"us":[' ..
		opt(svc('hbo', 'Max'), 'subscription', 'https://play.max.com/movie/abc', ',"videoLink":"https://play.max.com/video/watch/abc/def","quality":"uhd"') .. ',' ..
		opt(svc('prime', 'Prime Video'), 'rent', 'https://www.amazon.com/gp/video/detail/B0X', ',"quality":"uhd","price":{"amount":"5.99","currency":"USD","formatted":"5.99 USD"}') ..
		']}') .. ',' ..
	-- series on two installed apps; Hulu listed twice (HD and 4K)
	show('1002', 'series', 'The Bear', 'firstAirYear"', '{"us":[' ..
		opt(svc('hulu', 'Hulu'), 'subscription', 'https://www.hulu.com/series/the-bear-05eb6a8e', ',"quality":"hd"') .. ',' ..
		opt(svc('disney', 'Disney+'), 'subscription', 'https://www.disneyplus.com/series/the-bear/1Gnd', ',"quality":"uhd","expiresSoon":true') .. ',' ..
		opt(svc('hulu', 'Hulu'), 'subscription', 'https://www.hulu.com/series/the-bear-05eb6a8e', ',"quality":"uhd"') ..
		']}') .. ',' ..
	-- only on a service whose app is not installed
	show('1003', 'series', 'Severance', 'firstAirYear"', '{"us":[' ..
		opt(svc('apple', 'Apple TV'), 'subscription', 'https://tv.apple.com/us/show/severance/umc.cmc.1srk', ',"quality":"uhd"') ..
		']}') .. ',' ..
	-- Netflix series offered in HD and 4K
	show('1004', 'series', 'Wednesday', 'firstAirYear"', '{"us":[' ..
		opt(svc('netflix', 'Netflix'), 'subscription', 'https://www.netflix.com/title/81231974/', ',"quality":"hd"') .. ',' ..
		opt(svc('netflix', 'Netflix'), 'subscription', 'https://www.netflix.com/title/81231974/', ',"quality":"uhd"') ..
		']}') .. ',' ..
	-- streams only in another country
	show('1005', 'series', 'Andor', 'firstAirYear"', '{"gb":[' ..
		opt(svc('disney', 'Disney+'), 'subscription', 'https://www.disneyplus.com/series/andor/x', ',"quality":"uhd"') ..
		']}') ..
	']'

local function search(navId, seq, query, filter)
	local argsXml = '<params><param name="search">' .. (query or '') .. '</param>' ..
		(filter and ('<param name="search_filter">' .. filter .. '</param>') or '') .. '</params>'
	ReceivedFromProxy(5001, 'SearchResults', { NAVID = navId, SEQ = seq, ROOMID = '12', ARGS = argsXml })
end

------------------------------------------------------------------ fixture sanity
local decoded = JSON.decode(SEARCH_JSON)
check(type(decoded) == 'table' and #decoded == 5, 'fixture decodes to five shows')

------------------------------------------------------------------ name matching
eq(NormName('Disney+'), 'disney', 'Disney+ normalises')
eq(NormName('Disney Plus'), 'disney', 'Disney Plus normalises')
eq(NormName('Paramount+'), 'paramount', 'Paramount+ normalises')
eq(NormName('HBO Max'), 'hbomax', 'HBO Max normalises')

------------------------------------------------------------------ no key: explain, offer TV search, call nothing
search('nav1', '1', 'the bear')
respondTo('/api/apps', 200, APPS)
eq(pending('movieofthenight'), 0, 'no API call without a key')
local data = lastReply().DATA
find(data, 'Add a Search API Key in Composer', 'no-key notice shown')
find(data, '<default_action>SearchOnTv</default_action>', 'TV search fallback offered')
eq(Properties['Search Status'], 'Add a Search API Key in Composer to see results here', 'status explains missing key')

------------------------------------------------------------------ search with a key
Properties['Search API Key'] = 'k-123'
OnPropertyChanged('Search API Key')
Bridge.apps, Bridge.appsByPackage = {}, {}
search('nav1', '2', 'the bear')
-- installed apps are fetched first when unknown
check(respondTo('/api/apps', 200, APPS) ~= nil, 'installed apps fetched before searching')
local apiReq = stub.urlRequests[#stub.urlRequests]
eq(apiReq.url, 'https://api.movieofthenight.com/v4/shows/search/title?title=the%20bear&country=us&series_granularity=show&output_language=en', 'search URL, scoped to the country')
eq(apiReq.headers['X-API-Key'], 'k-123', 'API key header')
respondTo('movieofthenight', 200, SEARCH_JSON)
data = lastReply().DATA
eq(lastReply().NAVID, 'nav1', 'reply routed to the asking navigator')
find(data, '<title>Dune: Part Two</title>', 'movie listed')
find(data, '<image_list width="240" height="360">https://cdn.movieofthenight.com/show/1001/poster/vertical/en/240.jpg</image_list>', 'poster attached')
find(data, '<subtitle>2024' .. DOT .. 'Movie' .. DOT .. 'HBO Max</subtitle>', 'movie subtitle names the installed app, rental hidden')
find(data, '<subtitle>2024' .. DOT .. 'Series' .. DOT .. 'Hulu, Disney+</subtitle>', 'series on two apps, Hulu deduplicated')
find(data, '<subtitle>2024' .. DOT .. 'Series' .. DOT .. 'Netflix</subtitle>', 'Netflix HD/4K offers collapse to one')
find(data, "<title>Not on your Shield&apos;s apps</title><isHeader>true</isHeader>", 'unavailable titles under their own heading')
find(data, '<subtitle>2024' .. DOT .. 'Series' .. DOT .. 'On Apple TV (app not on Shield)</subtitle>', 'explains which service carries it')
find(data, '<subtitle>2024' .. DOT .. 'Series' .. DOT .. 'Not streaming in US</subtitle>', 'other-country-only title marked')
local pBear, pSev = data:find('The Bear', 1, true), data:find('Severance', 1, true)
check(pBear < pSev, 'playable results listed before unavailable ones')
find(data, '<title>Search &quot;the bear&quot; on the TV</title>', 'TV search fallback at the bottom')
find(data, '<id>1002</id><title>The Bear</title>', 'show id carried for drill-down')
find(Properties['Search Status'], 'OK: 5 results for "the bear" in US', 'status reports the result count')

-- Navigator re-requests the list when returning to it: served from cache
search('nav1', '3', 'the bear')
eq(pending('movieofthenight'), 0, 'repeat search served from cache')
find(lastReply().DATA, '<title>Dune: Part Two</title>', 'cached results returned')

------------------------------------------------------------------ history
eq(PersistData.searchHistory[1], 'the bear', 'query saved to history')
ReceivedFromProxy(5001, 'GetSearchHistory', { NAVID = 'nav1', SEQ = '4' })
eq(lastReply().DATA, '<List><item><name>the bear</name></item></List>', 'history served to the search box')

------------------------------------------------------------------ one app: tap plays immediately
ReceivedFromProxy(5001, 'SearchPick', { NAVID = 'nav1', SEQ = '5', ROOMID = '12', ARGS = '<params><param name="id">1001</param></params>' })
eq(lastReply().DATA, '<NextScreen>#nowplaying</NextScreen>', 'single-app title plays without another screen')
local launches = drainLaunches()
eq(#launches, 1, 'one launch for a single-app title')
eq(launches[1].data, '{"intentUri":"intent://play.max.com/video/watch/abc/def#Intent;scheme=https;package=com.wbd.stream;action=android.intent.action.VIEW;end"}',
	'movie uses its direct video link, pinned to the Max app')
eq(stub.variables['LAST_LAUNCHED_TITLE'], 'Dune: Part Two', 'now playing title set')

------------------------------------------------------------------ Netflix title link gets source=30
ReceivedFromProxy(5001, 'SearchPick', { NAVID = 'nav1', SEQ = '6', ROOMID = '12', ARGS = '<params><param name="id">1004</param></params>' })
launches = drainLaunches()
eq(launches[1].data, '{"intentUri":"intent://www.netflix.com/title/81231974/?source=30#Intent;scheme=https;package=com.netflix.ninja;action=android.intent.action.VIEW;end"}',
	'Netflix title link gains source=30 and is pinned to the Netflix app')

------------------------------------------------------------------ already in Continue Watching: resume instead
Bridge.items = { { id = 900, package = 'com.netflix.ninja', app = 'Netflix', title = 'Wednesday', season = '2', episode = '3',
	watchNextType = 'CONTINUE', progress = 40, positionMs = 1000, durationMs = 3000 } }
Bridge.itemsById = { ['900'] = Bridge.items[1] }
ReceivedFromProxy(5001, 'SearchPick', { NAVID = 'nav1', SEQ = '7', ROOMID = '12', ARGS = '<params><param name="id">1004</param></params>' })
launches = drainLaunches()
eq(launches[1].data, '{"id":900}', 'in-progress title resumes from its Continue Watching row')

-- where-to-watch lists a Resume row first when one exists
ReceivedFromProxy(5001, 'GetWhereToWatch', { NAVID = 'nav1', SEQ = '8', ARGS = '<params><param name="id">1004</param></params>' })
data = lastReply().DATA
find(data, '<id>1004|r1</id><title>Resume in Netflix</title>', 'resume row offered')
find(data, 'S2 E3', 'resume row shows the episode')
find(data, '<id>1004|1</id><title>Netflix</title><subtitle>Included with subscription' .. DOT .. '4K</subtitle>', 'best quality kept for the plain option')
ReceivedFromProxy(5001, 'SearchPlay', { NAVID = 'nav1', SEQ = '9', ROOMID = '12', ARGS = '<params><param name="id">1004|1</param></params>' })
launches = drainLaunches()
find(launches[1].data, 'netflix.com/title/81231974', 'choosing the plain option opens the title, not the resume row')
Bridge.items, Bridge.itemsById = {}, {}

------------------------------------------------------------------ several apps: where-to-watch screen
ReceivedFromProxy(5001, 'SearchPick', { NAVID = 'nav1', SEQ = '10', ROOMID = '12', ARGS = '<params><param name="id">1002</param></params>' })
eq(lastReply().DATA, '<NextScreen>WhereToWatchScreen</NextScreen>', 'multi-app title opens the where-to-watch list')
eq(pending('/api/launch'), 0, 'nothing launched until a service is chosen')
-- Navigator may omit the id on the next screen: the driver remembers the pick
ReceivedFromProxy(5001, 'GetWhereToWatch', { NAVID = 'nav1', SEQ = '11', ARGS = '' })
data = lastReply().DATA
find(data, '<title>The Bear</title><isHeader>true</isHeader>', 'show title as header')
find(data, '<id>1002|1</id><title>Hulu</title><subtitle>Included with subscription' .. DOT .. '4K</subtitle>', 'Hulu option, best quality')
find(data, '<id>1002|2</id><title>Disney+</title><subtitle>Included with subscription' .. DOT .. '4K' .. DOT .. 'Leaving soon</subtitle>', 'Disney+ option flags expiry')

-- a refused deep link falls back to opening the app
ReceivedFromProxy(5001, 'SearchPlay', { NAVID = 'nav1', SEQ = '12', ROOMID = '12', ARGS = '<params><param name="id">1002|2</param></params>' })
eq(lastReply().DATA, '<NextScreen>#nowplaying</NextScreen>', 'choice plays and moves to Now Playing')
local first = respondTo('/api/launch', 400, '{"ok":false,"message":"no app can handle: https://www.disneyplus.com/series/the-bear/1Gnd"}')
find(first.data, 'package=com.disney.disneyplus', 'Disney+ link pinned to the Disney+ app')
local fallback = drainLaunches()
eq(#fallback, 1, 'one fallback launch')
eq(fallback[1] and fallback[1].data, '{"package":"com.disney.disneyplus"}', 'falls back to opening Disney+')

------------------------------------------------------------------ includes property
Properties['Search Includes'] = 'Everything (incl. rent/buy)'
local playable, missing = ShowOptions(Finder.shows['1001'])
eq(#playable, 1, 'rental on a non-installed app is not playable')
eq(#missing, 1, 'but is listed when rent/buy is included')
eq(OptionDescription(missing[1].opt), 'Rent 5.99 USD' .. DOT .. '4K', 'rental described with its price')
Properties['Search Includes'] = 'Subscription and free'
playable, missing = ShowOptions(Finder.shows['1001'])
eq(#missing, 0, 'rentals hidden by default')

------------------------------------------------------------------ TV search fallback uses the navigator's last query
ReceivedFromProxy(5001, 'SearchOnTv', { NAVID = 'nav1', SEQ = '13', ROOMID = '12' })
local tv = drainLaunches()
find(tv[1] and tv[1].data or '', 'GLOBAL_SEARCH', 'TV search fired')
find(tv[1] and tv[1].data or '', 'S.query=the%20bear', 'with the last query')

------------------------------------------------------------------ filters, country, RapidAPI
search('nav2', '20', 'dune', 'movie')
find(stub.urlRequests[#stub.urlRequests].url, '&show_type=movie', 'Movies filter narrows to movies')
respondTo('movieofthenight', 200, '[]')
find(lastReply().DATA, 'No matches for &quot;dune&quot;', 'empty result explained')

Properties['Search Country'] = 'CA'
OnPropertyChanged('Search Country')
eq(SearchCountry(), 'ca', 'country lower-cased')
Properties['Search Country'] = 'usa'
eq(SearchCountry(), 'us', 'invalid country falls back to us')
Properties['Search Country'] = 'us'

Properties['Search API Service'] = 'RapidAPI'
OnPropertyChanged('Search API Service')
search('nav2', '21', 'andor')
local rq = stub.urlRequests[#stub.urlRequests]
eq(rq.url, 'https://streaming-availability.p.rapidapi.com/shows/search/title?title=andor&country=us&series_granularity=show&output_language=en', 'RapidAPI host, no /v4')
eq(rq.headers['X-RapidAPI-Key'], 'k-123', 'RapidAPI key header')
eq(rq.headers['X-RapidAPI-Host'], 'streaming-availability.p.rapidapi.com', 'RapidAPI host header')
respondTo('rapidapi', 200, '[]')
Properties['Search API Service'] = 'Movie of the Night'
OnPropertyChanged('Search API Service')

------------------------------------------------------------------ errors
search('nav3', '30', 'severance')
respondTo('movieofthenight', 401, '{"message":"Invalid API key"}')
find(lastReply().DATA, 'rejected the API key', 'bad key explained in the list')
find(lastReply().DATA, 'SearchOnTv', 'TV search still offered on error')
eq(Properties['Search Status'], 'The search service rejected the API key; check it in Composer', 'status shows the key problem')
search('nav3', '31', 'severance')
respondTo('movieofthenight', 429, '{"message":"Too many requests"}')
find(lastReply().DATA, 'Search limit reached', 'quota explained')
search('nav3', '32', 'severance')
respondTo('movieofthenight', 0, '', 'Could not resolve host')
find(lastReply().DATA, 'search service unreachable', 'network failure explained')

------------------------------------------------------------------ expired pick
ReceivedFromProxy(5001, 'SearchPick', { NAVID = 'nav3', SEQ = '33', ROOMID = '12', ARGS = '<params><param name="id">nope</param></params>' })
eq(lastReply().ERROR, 'That result has expired; search again', 'unknown result id handled')

------------------------------------------------------------------ Search tab "Show results here"
PersistData.searchQuery = 'wednesday'
ReceivedFromProxy(5001, 'SearchHere', { NAVID = 'nav4', SEQ = '40' })
eq(lastReply().DATA, '<NextScreen>SearchResultsScreen</NextScreen>', 'button opens the results screen')
search('nav4', '41', '')
find(stub.urlRequests[#stub.urlRequests].url, 'title=wednesday', 'results screen uses the typed query')
respondTo('movieofthenight', 200, SEARCH_JSON)
find(lastReply().DATA, '<title>Wednesday</title>', 'typed-query results shown')

------------------------------------------------------------------ Composer Test Search action
ExecuteCommand('LUA_ACTION', { ACTION = 'Test Search' })
respondTo('/api/apps', 200, APPS)
-- "Severance" is not cached yet for this country/filter
respondTo('movieofthenight', 200, SEARCH_JSON)
find(Properties['Search Status'], 'OK: 5 results for "Severance" in US', 'Test Search reports into the status property')

------------------------------------------------------------------ series: episode lists
Properties['Series In Search'] = 'Show episodes'
stub.urlRequests = {}
RememberShows(JSON.decode(SEARCH_JSON))
Bridge.items, Bridge.itemsById = {}, {}
local NF = svc('netflix', 'Netflix')
local HULU = svc('hulu', 'Hulu')
local DIS = svc('disney', 'Disney+')
local function episode(title, year, options)
	return '{"itemType":"episode","title":"' .. title .. '","overview":"o","airYear":' .. year .. ',"streamingOptions":{"us":[' .. options .. ']}}'
end
local WEDNESDAY = '{"itemType":"show","showType":"series","id":"1004","title":"Wednesday","seasons":[' ..
	'{"itemType":"season","title":"Season 1","firstAirYear":2022,"lastAirYear":2022,"streamingOptions":{},"episodes":[' ..
		episode("Wednesday's Child Is Full of Woe", 2022, opt(NF, 'subscription', 'https://www.netflix.com/watch/81231991', '')) .. ',' ..
		episode('Woe Is the Loneliest Number', 2022, opt(NF, 'subscription', 'https://www.netflix.com/watch/81231992', '')) .. ']},' ..
	'{"itemType":"season","title":"Season 2","firstAirYear":2025,"lastAirYear":2025,"streamingOptions":{},"episodes":[' ..
		episode('Here We Woe Again', 2025, opt(NF, 'subscription', 'https://www.netflix.com/watch/81577001', '')) .. ',' ..
		episode('The Devil You Woe', 2025, opt(NF, 'subscription', 'https://www.netflix.com/watch/81577002', '')) .. ',' ..
		episode('Call of the Woe', 2025, opt(NF, 'subscription', 'https://www.netflix.com/watch/81577003', '')) .. ',' ..
		episode('Rent Only', 2025, opt(NF, 'rent', 'https://www.netflix.com/watch/1', '')) .. ']}' ..
	']}'
check(type(JSON.decode(WEDNESDAY)) == 'table', 'episode fixture decodes')

-- a series in the results is a link, even on one app
local rl = BuildSearchResultsList('wednesday', JSON.decode(SEARCH_JSON), nil)
local seriesItem = rl:match('<item><id>1004</id>(.-)</item>') or ''
find(seriesItem, '<isLink>true</isLink>', 'a series result is a link to its episodes')
local movieItem = rl:match('<item><id>1001</id>(.-)</item>') or ''
find(movieItem, '<default_action>SearchPick</default_action>', 'movie result is tappable')
check(movieItem:find('isLink', 1, true) == nil, 'a movie on one app still plays on tap')

-- one app: tapping the series opens its episode list instead of launching
ReceivedFromProxy(5001, 'SearchPick', { NAVID = 'navE', SEQ = '50', ROOMID = '12', ARGS = '<params><param name="id">1004</param></params>' })
eq(lastReply().DATA, '<NextScreen>EpisodesScreen</NextScreen>', 'series opens the episode list')
eq(pending('/api/launch'), 0, 'nothing launched yet')
-- Navigator may not pass the id to the next screen: the driver remembers it
ReceivedFromProxy(5001, 'GetEpisodes', { NAVID = 'navE', SEQ = '51', ARGS = '' })
eq(stub.urlRequests[#stub.urlRequests].url, 'https://api.movieofthenight.com/v4/shows/1004?country=us&series_granularity=episode&output_language=en', 'episodes requested for the country')
respondTo('movieofthenight', 200, WEDNESDAY)
data = lastReply().DATA
find(data, '<List><item><title>Wednesday on Netflix</title><isHeader>true</isHeader></item>', 'list names the show and app')
find(data, '<id>1004|1|show</id><title>Open the show in Netflix</title>', 'show page still offered')
check(data:find('|resume', 1, true) == nil, 'no Resume row when it is not in Continue Watching')
find(data, '<title>Season 1</title><isHeader>true</isHeader>', 'season headings')
find(data, '<id>1004|1|2</id><title>2. Woe Is the Loneliest Number</title><subtitle>2022</subtitle>', 'episodes numbered within the season, with the year')
find(data, '<id>1004|1|3</id><title>1. Here We Woe Again</title>', 'season 2 starts again at 1')
check(data:find('Rent Only', 1, true) == nil, 'episodes outside Search Includes are left out')
find(data, '<default_action>PlayEpisode</default_action><actions_list>PlayEpisode FavoriteToRoom</actions_list>', 'episodes play on tap and can be favorited')

-- playing an episode: its own link, pinned to the app
ReceivedFromProxy(5001, 'PlayEpisode', { NAVID = 'navE', SEQ = '52', ROOMID = '12', ARGS = '<params><param name="id">1004|1|4</param></params>' })
eq(lastReply().DATA, '<NextScreen>#nowplaying</NextScreen>', 'episode plays and follows After Launch')
launches = drainLaunches()
eq(#launches, 1, 'one launch for the episode')
eq(launches[1].data, '{"intentUri":"intent://www.netflix.com/watch/81577002?source=30#Intent;scheme=https;package=com.netflix.ninja;action=android.intent.action.VIEW;end"}',
	'episode link, with source=30, pinned to Netflix')
eq(Bridge.lastLaunched.title, 'Wednesday', 'Now Playing shows the series')
eq(Bridge.lastLaunched.subtitle, 'S2 E2' .. DOT .. 'The Devil You Woe', 'and which episode')
-- an episode link the app refuses falls back to the show page
ReceivedFromProxy(5001, 'PlayEpisode', { NAVID = 'navE', SEQ = '53', ROOMID = '12', ARGS = '<params><param name="id">1004|1|1</param></params>' })
respondTo('/api/launch', 400, '{"ok":false,"message":"no app can handle it"}')
local fb = drainLaunches()
check(#fb == 1 and fb[1].data:find('netflix.com/title/81231974', 1, true) ~= nil, 'a refused episode link opens the show instead')
-- the show page row
ReceivedFromProxy(5001, 'PlayEpisode', { NAVID = 'navE', SEQ = '54', ROOMID = '12', ARGS = '<params><param name="id">1004|1|show</param></params>' })
launches = drainLaunches()
find(launches[1].data, 'netflix.com/title/81231974/?source=30', 'Open the show opens the title page')
-- cached: opening the list again costs no search request
ReceivedFromProxy(5001, 'GetEpisodes', { NAVID = 'navE', SEQ = '55', ARGS = '<params><param name="id">1004</param></params>' })
eq(pending('movieofthenight'), 0, 'episode list served from cache')
find(lastReply().DATA, '<id>1004|1|5</id><title>3. Call of the Woe</title>', 'cached list complete')

-- in Continue Watching: Resume first, and the episode in progress is marked
Bridge.items = { { id = 900, package = 'com.netflix.ninja', app = 'Netflix', title = 'Wednesday', season = '2', episode = '3',
	watchNextType = 'CONTINUE', progress = 40, positionMs = 1000, durationMs = 3000 } }
Bridge.itemsById = { ['900'] = Bridge.items[1] }
ReceivedFromProxy(5001, 'GetEpisodes', { NAVID = 'navE', SEQ = '56', ARGS = '<params><param name="id">1004</param></params>' })
data = lastReply().DATA
find(data, '<id>1004|1|resume</id><title>Resume</title>', 'Resume leads the list')
find(data, 'S2 E3', 'Resume row names the episode')
check(data:find('|resume', 1, true) < data:find('|show', 1, true), 'Resume comes before the show page')
find(data, '<id>1004|1|5</id><title>3. Call of the Woe</title><subtitle>In progress</subtitle>', 'the episode in progress is marked')
ReceivedFromProxy(5001, 'PlayEpisode', { NAVID = 'navE', SEQ = '57', ROOMID = '12', ARGS = '<params><param name="id">1004|1|resume</param></params>' })
launches = drainLaunches()
eq(launches[1].data, '{"id":900}', 'Resume plays the Continue Watching row')
Bridge.items, Bridge.itemsById = {}, {}

-- favorite an episode: the link itself is kept
ReceivedFromProxy(5001, 'FavoriteToRoom', { NAVID = 'navE', SEQ = '58', ROOMID = '12',
	ARGS = '<params><param name="screenId">EpisodesScreen</param><param name="id">1004|1|2</param></params>' })
local favXml = lastReply().DATA
find(favXml, '<FavoriteResponse><Title>Wednesday S1 E2</Title>', 'episode favorite named with its number')
local favId = favXml:match('<favoriteId>(.-)</favoriteId>')
Finder.episodeLists, Finder.episodeCache = {}, {}
ReceivedFromProxy(5001, 'jumpToFavorite', { ROOMID = '12', ARGS = '<params><param name="id">' .. tostring(favId) .. '</param></params>' })
launches = drainLaunches()
find(launches[1] and launches[1].data or '', 'netflix.com/watch/81231992?source=30', 'episode favorite plays after the list expired')

-- two apps: pick the app, then its episodes only
local BEAR = '{"itemType":"show","showType":"series","id":"1002","title":"The Bear","seasons":[' ..
	'{"itemType":"season","title":"Season 1","episodes":[' ..
		episode('System', 2022, opt(HULU, 'subscription', 'https://www.hulu.com/watch/aaa', '') .. ',' ..
			opt(DIS, 'subscription', 'https://www.disneyplus.com/play/bbb', ',"videoLink":"https://www.disneyplus.com/video/bbb"')) .. ',' ..
		episode('Hands', 2022, opt(HULU, 'subscription', 'https://www.hulu.com/watch/ccc', '')) .. ']}' ..
	']}'
ReceivedFromProxy(5001, 'SearchPick', { NAVID = 'navE', SEQ = '60', ROOMID = '12', ARGS = '<params><param name="id">1002</param></params>' })
eq(lastReply().DATA, '<NextScreen>WhereToWatchScreen</NextScreen>', 'series on two apps asks which app first')
ReceivedFromProxy(5001, 'GetWhereToWatch', { NAVID = 'navE', SEQ = '61', ARGS = '' })
local disneyRow = lastReply().DATA:match('<item><id>1002|2</id>(.-)</item>') or ''
find(disneyRow, '<title>Disney+</title>', 'Disney+ row present')
find(disneyRow, '<isLink>true</isLink>', 'each app is a link to its episodes')
ReceivedFromProxy(5001, 'SearchPlay', { NAVID = 'navE', SEQ = '62', ROOMID = '12', ARGS = '<params><param name="id">1002|2</param></params>' })
eq(lastReply().DATA, '<NextScreen>EpisodesScreen</NextScreen>', 'choosing the app opens its episodes')
eq(pending('/api/launch'), 0, 'still nothing launched')
ReceivedFromProxy(5001, 'GetEpisodes', { NAVID = 'navE', SEQ = '63', ARGS = '' })
respondTo('movieofthenight', 200, BEAR)
data = lastReply().DATA
find(data, '<title>The Bear on Disney+</title>', 'episode list is for the chosen app')
find(data, '<id>1002|2|1</id><title>1. System</title>', 'the episode Disney+ carries')
check(data:find('Hands', 1, true) == nil, 'episodes only the other app carries are left out')
ReceivedFromProxy(5001, 'PlayEpisode', { NAVID = 'navE', SEQ = '64', ROOMID = '12', ARGS = '<params><param name="id">1002|2|1</param></params>' })
launches = drainLaunches()
find(launches[1].data, 'intent://www.disneyplus.com/video/bbb#Intent;scheme=https;package=com.disney.disneyplus', 'a direct video link is preferred, pinned to Disney+')

-- the search service cannot list episodes: the show page is still one tap away
Finder.episodeCache = {}
ReceivedFromProxy(5001, 'GetEpisodes', { NAVID = 'navE', SEQ = '65', ARGS = '<params><param name="id">1004</param></params>' })
respondTo('movieofthenight', 429, '{"message":"quota"}')
data = lastReply().DATA
find(data, 'Episode list unavailable: Search limit reached', 'the reason is shown')
find(data, '<id>1004|1|show</id>', 'show page offered when episodes cannot be listed')
ReceivedFromProxy(5001, 'GetEpisodes', { NAVID = 'navE', SEQ = '66', ARGS = '<params><param name="id">1004</param></params>' })
respondTo('movieofthenight', 200, '{"itemType":"show","showType":"series","id":"1004","title":"Wednesday"}')
find(lastReply().DATA, 'No episode list for Netflix', 'a show without season data says so')
-- stale ids
ReceivedFromProxy(5001, 'PlayEpisode', { NAVID = 'navE', SEQ = '67', ROOMID = '12', ARGS = '<params><param name="id">1004|1|99</param></params>' })
find(lastReply().ERROR or '', 'episode list has expired', 'unknown episode handled')
ReceivedFromProxy(5001, 'GetEpisodes', { NAVID = 'navZ', SEQ = '68', ARGS = '<params><param name="id">nope</param></params>' })
find(lastReply().ERROR or '', 'expired; search again', 'unknown show handled')
eq(pending('/api/launch'), 0, 'no stray launches')

-- the cache is per country: changing Search Country asks again
Finder.episodeCache, Finder.episodeLists = {}, {}
local got = 0
FetchEpisodes('1004', function(err, full) if (not err and full) then got = got + 1 end end)
check(respondTo('country=us', 200, WEDNESDAY) ~= nil, 'episodes requested for us')
FetchEpisodes('1004', function(err, full) if (not err and full) then got = got + 1 end end)
eq(pending('movieofthenight'), 0, 'the same country is served from cache')
Properties['Search Country'] = 'ca'
FetchEpisodes('1004', function(err, full) if (not err and full) then got = got + 1 end end)
check(respondTo('country=ca', 200, WEDNESDAY) ~= nil, 'another country fetches its own episode list')
eq(got, 3, 'all three lookups answered')
-- and changing the property drops what was cached, including lists already on a screen
Properties['Search Country'] = 'us'
ReceivedFromProxy(5001, 'GetEpisodes', { NAVID = 'navE', SEQ = '79', ARGS = '<params><param name="id">1004</param></params>' })
check(next(Finder.episodeCache) ~= nil and next(Finder.episodeLists) ~= nil, 'an open episode list is cached')
OnPropertyChanged('Search Country')
check(next(Finder.episodeCache) == nil and next(Finder.episodeLists) == nil, 'changing Search Country clears the episode cache and the open lists')
ReceivedFromProxy(5001, 'PlayEpisode', { NAVID = 'navE', SEQ = '79b', ROOMID = '12', ARGS = '<params><param name="id">1004|1|2</param></params>' })
find(lastReply().ERROR or '', 'episode list has expired', 'an episode from a cleared list is refused with a reply')
eq(pending('/api/launch'), 0, 'and launches nothing')
Properties['Search Country'] = 'us'
OnPropertyChanged('Search Country')
RememberShows(JSON.decode(SEARCH_JSON))

-- a season without a number keeps its own heading and does not borrow another season's
local SPECIALS = '{"itemType":"show","showType":"series","id":"1004","title":"Wednesday","seasons":[' ..
	'{"itemType":"season","title":"Specials","episodes":[' ..
		episode('Behind the Scenes', 2022, opt(NF, 'subscription', 'https://www.netflix.com/watch/900', '')) .. ']},' ..
	'{"itemType":"season","title":"Season 1","episodes":[' ..
		episode('Pilot', 2022, opt(NF, 'subscription', 'https://www.netflix.com/watch/901', '')) .. ']}' ..
	']}'
Bridge.items = { { id = 900, package = 'com.netflix.ninja', app = 'Netflix', title = 'Wednesday', season = '1', episode = '1',
	watchNextType = 'CONTINUE', progress = 40, positionMs = 1000, durationMs = 3000 } }
Bridge.itemsById = { ['900'] = Bridge.items[1] }
ReceivedFromProxy(5001, 'GetEpisodes', { NAVID = 'navE', SEQ = '82', ARGS = '<params><param name="id">1004</param></params>' })
respondTo('movieofthenight', 200, SPECIALS)
data = lastReply().DATA
local pSpecials, pSeason1 = data:find('<title>Specials</title><isHeader>true</isHeader>', 1, true), data:find('<title>Season 1</title><isHeader>true</isHeader>', 1, true)
check(pSpecials ~= nil and pSeason1 ~= nil and pSpecials < pSeason1, 'Specials and Season 1 each get their heading')
find(data, '<id>1004|1|1</id><title>1. Behind the Scenes</title><subtitle>2022</subtitle>', 'the special is not marked in progress')
find(data, '<id>1004|1|2</id><title>1. Pilot</title><subtitle>In progress</subtitle>', 'the real S1 E1 is')
ReceivedFromProxy(5001, 'PlayEpisode', { NAVID = 'navE', SEQ = '83', ROOMID = '12', ARGS = '<params><param name="id">1004|1|1</param></params>' })
drainLaunches()
eq(Bridge.lastLaunched.subtitle, 'Specials E1' .. DOT .. 'Behind the Scenes', 'a special is labelled by its season name')
Bridge.items, Bridge.itemsById = {}, {}
Finder.episodeCache, Finder.episodeLists = {}, {}

-- search launches follow the same room rule as everything else, and a refused link is still one launch
do
	local function selects()
		local n = 0
		for _, m in ipairs(stub.deviceMessages) do if (m.command == 'SELECT_VIDEO_DEVICE') then n = n + 1 end end
		return n
	end
	-- one action in room 12 (on another source); refuse the first `refusals` launch requests
	local function run(fn, refusals)
		RoomSelects = {}
		stub.roomDevice[12] = 555
		Bridge.lastWakeAt, Bridge.lastLaunchAt = nil, nil
		stub.urlRequests = {}
		local before = { selects = selects(), events = #stub.events, wol = #stub.wol }
		fn()
		local launches = 0
		while (pending('/api/launch') > 0) do
			launches = launches + 1
			if (launches <= (refusals or 0)) then
				respondTo('/api/launch', 400, '{"ok":false,"message":"no app can handle it"}')
			else
				respondTo('/api/launch', 200, '{"ok":true,"message":"launched"}')
			end
		end
		local wakes = 0
		for _, r in ipairs(stub.urlRequests) do if (r.url:find('/api/wake', 1, true)) then wakes = wakes + 1 end end
		stub.urlRequests = {}
		return { selects = selects() - before.selects, events = #stub.events - before.events, wol = #stub.wol - before.wol, wakes = wakes, launches = launches }
	end
	Finder.episodeCache, Finder.episodeLists = {}, {}
	RememberShows(JSON.decode(SEARCH_JSON))
	ReceivedFromProxy(5001, 'GetEpisodes', { NAVID = 'navE', SEQ = '84', ARGS = '<params><param name="id">1004</param></params>' })
	respondTo('movieofthenight', 200, WEDNESDAY)
	local actions = {
		{ 'a movie result', function() ReceivedFromProxy(5001, 'SearchPick', { NAVID = 'navE', SEQ = '85', ROOMID = '12', ARGS = '<params><param name="id">1001</param></params>' }) end, 2 },
		{ 'a Where to watch choice', function()
			Properties['Series In Search'] = 'Open the show'
			ReceivedFromProxy(5001, 'SearchPlay', { NAVID = 'navE', SEQ = '86', ROOMID = '12', ARGS = '<params><param name="id">1002|2</param></params>' })
			Properties['Series In Search'] = 'Show episodes'
		end, 2 },
		{ 'an episode', function() ReceivedFromProxy(5001, 'PlayEpisode', { NAVID = 'navE', SEQ = '87', ROOMID = '12', ARGS = '<params><param name="id">1004|1|2</param></params>' }) end, 3 },
		{ 'the show page row', function() ReceivedFromProxy(5001, 'PlayEpisode', { NAVID = 'navE', SEQ = '88', ROOMID = '12', ARGS = '<params><param name="id">1004|1|show</param></params>' }) end, 2 },
	}
	Properties['Wake on Select'] = 'On'
	Properties['Shield MAC Address'] = '00:04:4b:aa:bb:cc'   -- so Wake-on-LAN packets are counted too
	for _, mode in ipairs({ { 'From touch screens', 1 }, { 'From touch screens and programming', 1 }, { 'Never (no room commands)', 0 } }) do
		Properties['Select Room Source'] = mode[1]
		for _, a in ipairs(actions) do
			local r = run(a[2], 0)
			eq(r.selects, mode[2], mode[1] .. ': ' .. a[1] .. ' sends ' .. mode[2] .. ' room select(s)')
			eq(r.launches, 1, mode[1] .. ': ' .. a[1] .. ' is one launch request')
			check(r.events == 1 and r.wol == 1 and r.wakes == 1, mode[1] .. ': ' .. a[1] .. ' announces once and wakes once (events ' .. r.events .. ', wol ' .. r.wol .. ', wakes ' .. r.wakes .. ')')
			-- every link refused: each fallback is tried, and it is still one launch
			r = run(a[2], 9)
			eq(r.launches, a[3], mode[1] .. ': ' .. a[1] .. ' refused tries ' .. a[3] .. ' targets in all')
			eq(r.selects, mode[2], mode[1] .. ': ' .. a[1] .. ' refused still sends ' .. mode[2] .. ' room select(s)')
			check(r.events == 1 and r.wol == 1 and r.wakes == 1, mode[1] .. ': ' .. a[1] .. ' refused still announces once and wakes once (events ' .. r.events .. ', wol ' .. r.wol .. ', wakes ' .. r.wakes .. ')')
		end
	end
	Properties['Wake on Select'] = 'Off'
	Properties['Shield MAC Address'] = nil
	Properties['Select Room Source'] = 'Never (no room commands)'
	RoomSelects = {}
	stub.roomDevice[12] = nil
	Bridge.lastWakeAt, Bridge.lastLaunchAt = nil, nil
end

-- Open the show mode keeps the one-tap behaviour
Properties['Series In Search'] = 'Open the show'
ReceivedFromProxy(5001, 'SearchPick', { NAVID = 'navE', SEQ = '70', ROOMID = '12', ARGS = '<params><param name="id">1004</param></params>' })
eq(#drainLaunches(), 1, 'Open the show: a series on one app launches on tap')

print(string.format('%d passed, %d failed', passed, failed))
if (failed > 0) then os.exit(1) end
