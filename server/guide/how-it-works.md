# How the server works

The server keeps the key of PRIM, the train data service of Île-de-France Mobilités, out of the app, and shares one daily quota of PRIM calls among all riders.
This page is for a developer who changes it: what it answers, how it spends the quota, and what it keeps; [server/README.md](../README.md) shows how to run and test it.

## The API

Each address answers `GET` and `HEAD` only, but the start of a Live Activity, which answers `POST` only; the tokens go in the header `Authorization: Bearer <token>`.

| Request | Token | Answer |
|---|---|---|
| `GET /health` | none | `{"status":"ok"}` |
| `GET /v1/stops/{stopRef}/departures` | an app token of the server's list: each build of the app holds one, and a new token joins the list without cutting off the builds that hold an older one ([Change the app token](deploy.md#change-the-app-token)) | The PRIM answer of that stop, as PRIM gave it, so that the app keeps its own PRIM parser; `Last-Modified` is the time when PRIM gave it. |
| `POST /v1/stations/{stationId}/live-activity` | an app token | Starts the Live Activity of the station on the iPhone whose start token is in the body, `{"startToken":"<hex>"}` ([The start of a Live Activity](#the-start-of-a-live-activity)). |
| `GET /v1/owner/counts` | the owner token, which only the maintainer holds | The counts of the server ([Read the counts](deploy.md#read-the-counts)). |
| `GET /metrics` | the owner token | The same totals in the Prometheus text format ([Send the totals to your Prometheus](deploy.md#send-the-totals-to-your-prometheus)). |

`{stopRef}` is `STIF:StopArea:SP:<number>:` or `STIF:StopPoint:Q:<number>:`.
A wrong or missing token gets `401`, and another stop reference gets `400`.
[`contracts/api/`](../../contracts/api/) holds an example of each answer of the departures route and of the start of a Live Activity.

When the server cannot ask PRIM, it gives the answer that it holds for the stop, if that answer is less than 5 minutes old.
Otherwise it answers `503`, with `{"status":"out","reason":...,"retryAt":...}` and `Retry-After`:

| `reason` | Why | `retryAt` |
|---|---|---|
| `budget` | The calls of this hour are spent. | The next hour that has calls left, or the next Paris day. |
| `prim-limit` | PRIM answered `429`. | 1 hour later. |
| `prim-failure` | PRIM failed for this stop. | 60 seconds later. |

It never gives an older answer, or a failed one, as times.
After `budget` or `prim-limit`, it adds 0 to 59 seconds to `retryAt`, from the stop, so that the apps of different stops do not all ask at the same second.

## The promise to the builds in the field

A rider updates the app when they choose, so a build can call the server for years after its upload, and it never changes.
So a server change keeps every build that riders may hold working: the server adds what a new build needs next to what the older ones read, and never swaps it.
The builds that riders may hold are the rows of a table in the [release guide](../../docs/src/content/docs/en/maintain/release-on-the-app-store.mdx), section "The builds that riders may hold".

Each of them has a recorded set of promises in [`contracts/builds/`](../../contracts/builds/), one folder per set, written at its upload from the app code at its tag.
Its `promises.json` holds the request that the build sends (the path, the shapes of stop reference, the headers and the token scheme), how it reads each answer, how long it waits for one answer and how often it asks.
From 1.0.0 (4), the first build that asks the server to start the Live Activity, it also holds that start under `liveActivityStart`: the request, the shapes of station and start token, how long the build waits, and which answers it reads as the start and which as no start.
Its `prim/` folder holds its own copy of the PRIM answers that the server passes through, so that a new recording elsewhere changes nothing for it.

`make server-check` judges the server against every set, as the build reads each answer, in [`build-promises.test.ts`](../test/cloudflare/build-promises.test.ts):

- The PRIM answer must come back byte for byte, since the build parses it itself.
- Everything else is judged by what the build reads: the class of the status (any `2xx` is times), the headers that it reads and their exact form, the keys and values of the `out` answer, and the reasons that it knows.
  So a change that the build reads the same way passes: another retry time, another age of a held answer, another status that is not `2xx` for `out`.
- The start of the Live Activity is judged by what the build reads too: status 200 with the result `started` or `already-started` is the start, and any other status is no start, whatever the body says (1.0.0 (4) then sends its arrival notification; later builds send none).
  From 1.0.0 (5), a build also drops its start token when the answer is status 502 with the result `refused` and the reason `BadDeviceToken` or `Unregistered`, so the server gives these reasons only when Apple says them of the token.
  Its situations are in [`start-promises.ts`](../test/cloudflare/start-promises.ts), and most of them run with a push key of Apple made for the run, in [`build-promises-with-push-key.test.ts`](../test/cloudflare/build-promises-with-push-key.test.ts), which also fails on a set of a build from 1.0.0 (4) with no `liveActivityStart`.
- The longest wait of the server for PRIM, with room for the wake of a server object and for the phone, stays under the shortest wait of a build ([`wait-of-the-builds.test.ts`](../test/core/relay/wait-of-the-builds.test.ts)).
- The longest start of a Live Activity, with PRIM and Apple as late as their timeouts, and with the same room, stays under the shortest wait of a build for that answer ([`wait-of-the-start.test.ts`](../test/core/live-activity/wait-of-the-start.test.ts)).

A set is never edited: [`build-promises-check.ts`](../scripts/build-promises-check.ts) compares each of its files with the version that git first recorded, and fails on any change or deletion.
Only a retirement frees a set: when every build of the set has the status **Retired on `<date>`: `<reason>`** in the table, its folder may change or go.
The check also fails when a build in the field has no set, or two.
Why: a set that a server change could edit to match itself would protect no rider, and editing the example to match the server is the easiest mistake to make.

When the check fails, change the server by adding: a new path, header or field next to the old one, which only the new builds read.
A situation that a set names and the test cannot yet bring about gets its scenario in `build-promises.test.ts` (in `start-promises.ts` for the start of the Live Activity), never an edit of the set.

## Unreadable PRIM answers

Each build parses the PRIM answer itself, so a change of PRIM's format can make the builds in the field show no train while trains run, and the server still sends times.
To see it the same day, the server counts each PRIM answer with a `2xx` status that lacks the shape that the builds read ([`build-shape.ts`](../src/core/relay/build-shape.ts)):

- it has no service delivery (`Siri.ServiceDelivery`);
- it has no list of deliveries, or a delivery with no list of visits (`MonitoredStopVisit`) that is not an error of PRIM for the stop: the builds would show no train at every stop, while an empty list only says that no train comes;
- a field that the builds read has another type, so they cannot read the whole answer;
- it has visits, and none of them gives a line, a time and a destination.

One visit with no time or no destination is normal PRIM data, so it does not count.
A change of a value that keeps the shape, for example a new form of line id, does not count either: only riders' reports show it.
The count is a number for each hour, with no stop and no answer: `unreadableAnswers` in the counts, `trome_unreadable_answers_total` and `trome_unreadable_answers_previous_day` in `/metrics`, and a line under the table of `make server-counts` for each day that has some.

When it is not 0:

1. Watch it for an hour: one unreadable answer can be a short fault of PRIM, but a count that grows with the PRIM calls is a change of format.
2. Ask PRIM for the answer of Abbesses, the stop of a recorded answer, with [your own key](../../ios/README.md#the-train-data-key-prim).
   From the root of your clone, run:

   ```sh
   sed -n 's/^PRIM_API_KEY *= *\([^ ]*\).*/apikey: \1/p' ios/Config/Secrets.xcconfig \
     | curl -sS --get -H @- -H "accept: application/json" --data-urlencode "MonitoringRef=STIF:StopArea:SP:42155:" \
       -o /tmp/prim-answer.json -w "%{http_code}\n" https://prim.iledefrance-mobilites.fr/marketplace/stop-monitoring
   ```

   `sed` reads the key from the key file, and `curl` reads the header from its input, so the key is never in the command, the shell history or the output.
   The command prints the HTTP status: `200` is an answer, `401` a wrong key.
   It spends one call of the key's day ([The day of the PRIM key](#the-day-of-the-prim-key)).
   Another stop works too: each `promises.json` of [`contracts/builds/`](../../contracts/builds/) names a stop and its recorded answer.
3. List the fields of the recorded answer and of the new one, and compare them:

   ```sh
   fields() { node -e 'const walk = (v, at) => v !== null && typeof v === "object" ? Object.entries(v).flatMap(([key, child]) => walk(child, Array.isArray(v) ? `${at}[]` : `${at}.${key}`)) : [`${at}: ${v === null ? "null" : typeof v}`]; console.log([...new Set(walk(JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")), ""))].sort().join("\n"))' "$1"; }
   diff <(fields contracts/prim/stop-monitoring-abbesses-stop-area.json) <(fields /tmp/prim-answer.json)
   ```

   Each line is a field and its type.
   Some fields come and go with the trains, such as `ArrivalStatus` or `JourneyNote`: look for a field that the builds read that has gone, has a new name or has a new type: `LineRef`, `DestinationName`, `DestinationDisplay`, and the times of `MonitoredCall`.
4. Record the new answer in `contracts/prim/`, with a name that says its new format and a `Source` field that says where it comes from, and fix the parser of the app for it in a new build: the app tests read the answers there.
   `make server-check` then fails on the new answer.
   A failing test that expects every recorded answer to have the shape that the builds read: make it expect this answer to count, as the builds in the field cannot read it.
   A failing test that expects the server to relay every recorded answer as times: the server answers `503` `out` for the new format, to the new build too, so change the server to relay it.
   The builds in the field keep their parser: until their riders update, only a server change can help them, and it changes by adding, as [the promise to the builds in the field](#the-promise-to-the-builds-in-the-field) says.

## How the server shares the PRIM quota

A PRIM key has a quota of 1,000 calls a day, from 00:00 UTC.
The server caps its calls lower, with `PRIM_DAILY_CAP` in `server/wrangler.jsonc`: 800 each Paris day for `trome-server`, and 60 for `trome-server-staging`, so that a test there cannot spend the calls of the riders.
The 1,000 calls are those of your PRIM key, and the staging Worker and an app built with the key (`make run LIVE=1`) use the same key: keep the caps within their shares of [the day of the PRIM key](#the-day-of-the-prim-key), not one of them at 990.
The server counts each call before it makes it, failed calls too, in its storage, so a restart does not reset it.
For each stop, one PRIM answer serves every rider, and the requests that come while a PRIM call is in flight wait for that one call.

The cap is shared among the 24 Paris hours, so that the morning peak cannot spend the calls of the evening, and what an hour does not spend goes to the next one.
The share of each hour, the day shape, follows when Paris rail riders enter a station: it is `dayShapePercents` in [`relay-settings.ts`](../src/core/config/relay-settings.ts), and [NOTICE.md](../../NOTICE.md#the-servers-day-shape) gives its source and its licence.
`make server-check` fails when an hour gets less than 0.5% (a lone rider at 03:00 must still get times), or when the hours from 00:00 to 02:00 get more than 5% or could push one PRIM day over 1,000 calls (the cap can then be at most 990).
With the staging cap, the hours before 06:00 in Paris have 2 calls in all, so test the staging Worker later in the day.

The other settings are in `relaySettings`, in the same file:

| Setting | Value | What it does |
|---|---|---|
| `freshAge` | 60 seconds | Every rider of a stop shares its answer, with no new PRIM call, until it is this old. |
| `agedAnswers` | 2 and 5 minutes | The age of that answer once the hour has spent over 70% and over 90% of its share. |
| `startAge`, `startReserve` | 10 minutes, 5% | The last 5% of each hour go to the stops with no answer younger than 10 minutes: a rider who starts has nothing yet. |
| `heldAge` | 5 minutes | The oldest answer that the server gives when it cannot ask PRIM. |
| `pauseAfterLimit` | 1 hour | No PRIM call for any stop after a `429`. |
| `pauseAfterFailure` | 60 seconds | No PRIM call for a stop after PRIM failed for it. |
| `retrySpread` | 60 seconds | The spread of `retryAt`. |
| `primTimeout` | 10 seconds | How long the server waits for PRIM. |

When you change a setting, change this page in the same commit; when you change the day shape, change its section in NOTICE.md too.

The cap of 800 serves about 50 to 60 riders who each start two Live Activities of about 10 minutes a day: [`relay-whole-day.test.ts`](../test/core/relay/relay-whole-day.test.ts) checks that 50 of them get times for more than 95 in 100 of their Live Activities.
The day shape counts every rider of the rail network: after two weeks of real use, replace it with the share of each hour in the app calls of `make server-counts FULL=1`, on days with few `out` answers, since an app that gets one asks again.

## The day of the PRIM key

The day of the PRIM key: the key has 1,000 calls a day, and PRIM counts its day in UTC.
Each user of the key has a share, and the shares add up to 990 at most.
When the key reaches 1,000 calls, PRIM answers 429, and the production server makes no PRIM call for 1 hour: every rider reads "Times unavailable".

| Who calls PRIM with the key | Calls a day | Who counts them |
|---|---|---|
| The production Worker | 800 | The production Worker (`PRIM_DAILY_CAP`; `make server-counts`) |
| The staging Worker | 60 | The staging Worker (its own `PRIM_DAILY_CAP`) |
| The Debug builds that hold the key (`make run LIVE=1`, your own tests on the Simulator and on your iPhone) | about 130, together | Nothing in the repo: they call PRIM directly. Only your account on the PRIM site shows the calls of the day, and it shows the calls of all the rows together. |
| Total of the shares | 990 at most | |
| Margin, up to the 1,000 calls of the key | 10 | The production Worker: its calls from 00:00 to 02:00 in Paris fall in the PRIM day before, and its day shape keeps them at 8 at most |

When you change a cap, change this table in the same commit, and keep the total of the shares at 990 or less.

## The start of a Live Activity

An app that is not open cannot start a Live Activity, but Apple's push service can, with the start token that ActivityKit gives the app (push to start).
So the app, woken near a station, sends the station and that token, and the server sends the start to Apple.

| Answer | Status | What happened | What the app does |
|---|---|---|---|
| `{"result":"started"}` | `200` | Apple took the start. | Nothing more. |
| `{"result":"already-started"}` | `200` | The same token asked for the same station less than 45 minutes ago, and the server sent nothing. | Nothing more. |
| `{"result":"refused","reason":"<reason>"}` | `502` | Apple refused the start with this reason (`BadDeviceToken`, `Unregistered`, `TooManyRequests`, ...), `no-answer` when Apple did not answer in time, or `server-error` on a fault of the server. | Its own way to start. |
| `{"result":"not-set-up"}` | `503` | The server has no key of Apple's push service ([the secrets](deploy.md#the-secrets)), and did nothing else. | Its own way to start. |

`{stationId}` is the id of a station of the app's list, such as `IDFM:22059`; another id gets `400`, and a body with no start token gets `400`.

- **The content.** The first content of the Live Activity is the one that the app would show: the server asks the departures of each stop of the station and of the other stations of its place as the app asks them, so it uses the same held answers and the same quota, and builds the content with the same rules.
  [`contracts/live-activity/`](../../contracts/live-activity/) holds cases of PRIM answers and the content that the app builds from each; a test of the app and a test of the server both check them, and the server reads the stations and the line data from the files of the app.
- **An answer within 6 seconds.** The app waits 10 seconds for the answer, its wait for the start token included, then shows its own way to start; a Live Activity that came later would come on top of it.
  So the server answers within 6 seconds, which leaves the rest to the phone and to the wake of the server object.
  It waits at most 3 seconds for the trains: a stop that has not answered by then counts as failed, as when PRIM fails, and the first update, 30 seconds later, brings its trains.
  When the 6 seconds are over, it answers `no-answer`, and drops a start to Apple that has not left yet.
- **One start in 45 minutes.** iOS can give the app the same event twice, and each start is an alert on the iPhone: so the same token and station within 45 minutes, the longest outing, get `already-started`.
  The server knows it without keeping the token: it keeps only a keyed hash of the token and the station, in memory, with a key made at random in memory.
  It keeps the server object awake for those 45 minutes, with timers of at most 10 minutes: about 340 GB-s for a lone start, and an object awake all day stays under the daily limit (see below).
  A sleep or a deploy forgets it, and a second ask then sends a second start.
- **Production, then development.** Apple gives the token of a TestFlight or App Store build to its production push service, and the token of a build that Xcode installs to its development one; the token does not say which.
  So the server sends the start to production first, and to development when production answers `BadDeviceToken`, the answer for a token of the other service.
  It uses only a service whose key is set.
- **The channel of the station.** The started Live Activity listens to a broadcast channel of its station, on which its updates come.
  The server makes the channel at the first start of the station in each service, and deletes it 45 minutes after the last start; it holds the channel id in memory only, so a sleep or a deploy leaves the channel on Apple's side, where an app may have 10,000.
- **The alert.** The start shows the name of the station and its lines (`M12`, `RER A`), with no sound.
- **The updates.** The app moves the minutes only while iOS lets it run, so the server sends the new content of the station on its channel, with no alert, until 20 minutes after the last start at the station: a wait at a station, with a missed train on most lines.
  A later start at the station makes the window longer, and sends an update at once, from the answers that the start has just read.
  Each push, the start included, has a stale date at the latest at the end of the window: when the updates stop, the lock screen of a rider who is still there reads old, never current.
  It asks as the app in the background asks: 5 seconds after the first train of the content leaves, but at least 30 seconds and at most 2 minutes after the last ask, and, when the server is out for every stop, at the time when it asks PRIM again.
  It keeps an RER train at the platform past its time by the app's rule, and sends one more update at the end of its 60 seconds, from the answers it holds, with no ask.
  Each ask goes through the same held answers and the same quota as an app, so a stop costs at most one PRIM call a minute, and none while its answer is younger than 60 seconds.
  The content follows the app's rules for a failed call: the times shown stay, and are marked stale once their first train has left; "No trains" becomes "Times unavailable"; a stop that does not answer keeps the trains of its last answer.
  It is the same for every rider of the station, so it shows the first page, and carries the trains of the other pages, in the order of the app, as many as fit: each lock screen draws the page that its rider tapped to, when the update carries it, and the first page when it does not.
  Two limits of Apple hold: 5,120 bytes for the body of a push on a channel, and 4 KB for the content of a Live Activity, whatever the push; an iPhone refuses a bigger content and keeps its old minutes.
  So the content stays under 4,032 bytes on the biggest page that it carries, since the app sends it again on the page that a rider taps to; the 64 bytes left are for the longer digits that the iPhone may write for a date.
  The start carries the pages too, within Apple's 4,096 bytes for a push to one iPhone, so that a tap before the first update shows the next line.
  With the recorded answers, Magenta, Gare de Lyon and La Défense carry every page, and Châtelet - Les Halles its first 5 of 8; at their busiest (8 trains a side on every line), 57 of the 85 stations with several lines carry every page, 21 carry their first 2 to 4 pages, and 7 only the first (for example Opéra, Duroc and Invalides).
  An update whose first page alone is over the limit is not sent, and the log line `live-activity-update` says `too-large`; a test checks that the first page of every station of the list, at its busiest, stays under 4,096 bytes.
  The updates go at priority 5, which Apple does not count against a budget per hour, and may group when the iPhone saves power.
  They run in a storage alarm of the server object, which holds only a time: each alarm is a new invocation, with its own limit of 50 subrequests on the Free plan, where a chain of timers could share the limit of the request that started it.
- **The count of the answers.** The server counts each answer in its hour, by a short name: `started`, `already-started`, `refused:<reason>` (Apple's reason, or `no-answer`, `server-error`), `not-set-up`, and `bad-request` for each `400` of an ask with the right app token.
  So the owner tells where a start stopped: no answer at all means that no ask arrived (the app was not woken, or had no start token); `started` means that Apple took the start, so a rider who saw nothing lost it on the iPhone; a `refused` answer means that the app fell back to its own way.
  The name is a word of a fixed list: a reason that Apple does not document counts as `refused:other`, and its log line gives it.
  The count holds no station, no token, no hash of a token and no time finer than the hour; it is kept 30 days, through a restart, as the other counts ([Read the counts](deploy.md#read-the-counts)).
- **The cost of the updates.** Each started Live Activity costs PRIM calls for 20 minutes, not for the few minutes of an app on screen: in the model of [`relay-whole-day.test.ts`](../test/core/relay/relay-whole-day.test.ts), 15 riders with two starts a day make 522 to 633 calls of the 800 of the cap, and at most 2 in 100 answers are "out".
  Updates for 45 minutes would make 1,130 to 1,400 calls with no cap, and 15 to 30 in 100 answers would read "Times unavailable" under the cap.

## What the server keeps about riders

Nothing.
A request holds only a stop and the app token, and the server reads nothing else of it: no position, no device or account identifier, no push token, no IP address, no user agent, no body.
The one exception is the start of a Live Activity: it reads a station and the start token of the iPhone, and passes the token to Apple; after the call, the token is in no storage, no log line and no memory, which keeps only a keyed hash of the token and the station for 45 minutes, and a test checks the three.
Its storage keeps only the count of the answers by hour, a number for each name of a fixed list, with no station and no token.
A test sends all of these, and checks that none is stored or logged.
After the request, the server keeps no stop in its storage or its log lines: the counts and the error lines have none.
Only its memory holds a stop, and only to serve the next requests: the stop of a PRIM call in flight, the latest answer of a stop for 10 minutes, a stop whose PRIM call failed for its 60 s pause, the channel of a station for 45 minutes after its last start, and the last content and trains sent on it for 20 minutes.
An answer never goes to storage, even for a minute: Cloudflare keeps every write to the storage of a server object restorable for 30 days, so the stops written would stay as a history of the stops asked for.
Cloudflare puts an idle server object to sleep about 10 seconds after its last request when no timer of it waits, and the sleep empties its memory.
So the server keeps a timer while it holds an answer younger than 5 minutes, the oldest age at which it gives one, and while a failed stop is in its pause: the refresh of a lone rider 30 seconds later gets the held answer, with no PRIM call.
A pending timer also keeps Cloudflare from evicting the object, for up to 15 minutes from its start, and each timer of the server ends at most 5 minutes after its latest PRIM answer: with no rider, the object still sleeps.
Each second awake counts against the 13,000 GB-s that the Free plan allows each day to all the server objects of the account, staging included, and an object awake all day uses about 11,000 (128 MB for 86,400 seconds): so each timer ends as soon as what it keeps is of no more use.
The server drops each stop at its first request or timer after its time, or when it sleeps.
