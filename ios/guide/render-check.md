# Find a Live Activity that is too tall or cut, with make live-activity-render

`make live-activity-render` draws the Live Activity for every station and page, and reports the drawings that are too tall and the texts that are cut.
Run it before and after a change to the views or to the data that they draw, and compare the two reports.
On a real lock screen, iOS cuts a Live Activity that is too tall, and a rider never sees what it cut, so the check finds these cases before a rider does.
It draws fake trains, so it needs no train data key.
It is a report for a person to read: it is not part of `make check` or `make e2e`, and it fails only when it cannot run or when an accessibility text size draws otherwise than XXXL, never on a cut text.
It prints a summary and saves its images and lists in `ios/.build/live-activity-render/`.

## Run it

```sh
make live-activity-render
make live-activity-render ENGLISH=1
```

The first command draws in French, the main language of the app, in `ios/.build/live-activity-render/fr/`.
The second draws in French, then in English, in `.../en/`: use it only when your change touches an English text of the Live Activity, because the French texts are longer, and the English run costs about 2 more minutes.
The check is a Simulator job: it builds, then waits for the [shared Simulator](../README.md#one-simulator-for-all-your-clones), draws, and frees it.
The French drawing takes about 3 minutes of Simulator time, and the text recognition on your Mac about a minute more for each language.
It leaves its small host app on the Simulator, and the next job removes it.

## What it draws

| | |
|---|---|
| **Views** | `LockScreenView` at the width of an iPhone 17 (373 points) and an iPhone SE (355 points), and `ExpandedIslandBottomRegion` (338 points), the bottom region of the expanded Dynamic Island, which holds its whole page |
| **Text sizes** | Large (the default) and XXXL, the largest size that the views draw: `LiveActivityAccessibilitySizesCheck` draws AX1 and AX5 at three stations, and fails when they differ from XXXL |
| **States** | Fresh, and stale (the "Open the app" state) |
| **Data** | The fake trains, for each station of the list with the stations of its place, and for every page of its lines |
| **Made-up pages** | From page 90, each state of a wait on one station: the metro strips at Lamarck - Caulaincourt, the fork group at Liège, the RER rows at Auber and Invalides. The words "Times unavailable" (the server of the app is out) are drawn as page 110 of Saint-Lazare (a hub page), page 111 of Lamarck - Caulaincourt (metro strips), page 112 of Auber (RER rows) and page 113 of Abbesses (no times at all): the stale images show them in place of "Open the app". Page 120 of Abbesses draws "Loading…", and page 121 the same station with no times while the server is up. Pages 130 to 132 of Saint-Lazare draw lines 3, 13 and E when their stops did not answer while the other stops of the place did: their boxes are empty. Pages 150 to 153 of Lamarck - Caulaincourt draw a metro train that has left while the app is suspended, at its time, then 30, 60 and 120 seconds after it: its waits read "0", never a number that goes up. |
| **Images** | A PNG at 3x for every station that has a hub, and for the stations of `imageStations` in `ios/RenderCheck/LiveActivityRenderCheck.swift` (the longest names, the biggest hubs, forks, RER branches); the other stations are only measured, and their header read for a cut station name |

The views are drawn with `ImageRenderer` in a unit test bundle, so there is no lock screen.
The bundle runs in a small host app, `ios/RenderCheck/Host/`, that holds the String Catalog of the widget as the widget extension does, so the texts are those that a rider reads.
The test fails when the texts are not in the language that it draws.
An image is named `<station>-p<page>[-stale]-<surface>-<size>.png`, with `_` for each space: `lock17`, `lockSE` or `island17`, then `L` or `XXXL`.

## What it reports

For each language, in its folder, and in a summary that the command prints:

| File | It holds |
|---|---|
| `heights.csv` | The height of each drawing, in points, drawn at 3x as on the iPhone, so a multiple of a third of a point |
| `too-tall.csv` | The drawings taller than their limit, with their count by surface and size in the summary |
| `cut-texts.txt` | Each text of the images that ends with "…" (the text recognition of macOS reads it as "..."). A person reads it and the images: it does not decide if a cut is a bug |
| `breaches.csv` | The breaches of the cut rules below, with their station, page, surface, size and image |
| `cut-station-names.csv` | Each drawing whose header cuts the station name, for every station, also those with no image: how many characters it shows, and how many tell the station apart from every other one ([below](#a-cut-station-name)) |
| `texts.json` | The texts that the drawings hold, which the breach check compares with what it reads in the images |

| Surface | Limit at Large | Limit at XXXL |
|---|---|---|
| Lock screen | 160 points: iOS cuts a Live Activity there | 195 points, the tallest that was seen whole, not a proven limit |
| Bottom of the Dynamic Island | 105.3 points: the island is at most 160 points tall, less 36.67 points for the band of the camera above its bottom region and 18 points of margin under it | 123.3 points: the island grows with the text, but iOS still cuts its page 160 points under its top, less the band of the camera (seen on an island of 193.3 points) |

At XXXL, the check lists the strip pages of the Dynamic Island in `too-tall.csv`: they draw at 129.0 points, about 6 points over the 123.3 of the limit.
Each row of `too-tall.csv` at XXXL is an island drawing (`island17-XXXL` in the image name) of a strip page at 129.0 points.
On the Simulator, iOS cuts the last plate flat at its bottom, so it loses about 6 points: its round bottom corners go, and no text.
Accept these rows, and do not report them as a defect, until a phone or a rider shows a cut number or name.
Report a row of another surface or size, or of another height: it is not this case.

## The cut rules

When a row is too narrow, the rider needs first the line and the direction, then the time, then where to walk.
So the text size of a station label gives way first, then the text size of a destination, then the end of a destination.
The check lists a text that cuts more than that, in four kinds of breach:

| Breach | The rule | Why |
|---|---|---|
| Time cut | A time is never cut, for example "dans 3…". A shorter spelling that is whole, "3 min", is not a breach | A cut time loses its number or its unit |
| Destination under 6 | A destination shows at least 6 characters before its "…", or the whole word when it is shorter ("Na…" is a breach) | The first words tell which way the train goes |
| Two directions the same | The two directions of one line never show the same text, for example "Mairie d'…" twice | The rider cannot tell them apart |
| Label cut | The station name of a label, a line of another station of the place, is never cut | It tells the rider where to walk |

It finds them in two steps.
The render test records SwiftUI's own layout of each text (`Text.LayoutKey`): where it is, whether it is cut, and how many characters show.
Then, on the Mac, text recognition reads each cut text in its part of the image, and the command compares it with the texts of the drawn state to know whether it is a time, a destination, a label or the station name.
When the text recognition fails, the report still gives the too tall drawings of each language, lists no cut text and no breach, and ends with an error: an empty reading would count as a destination cut to nothing.
It fails on GitHub's Mac, so the workflow **Release checks** draws every view and counts the too tall ones there, and the cut texts and the breaches are read only with `make live-activity-render` on your own Mac.
Cut texts that are none of these, for example "Horaires indisponibles", are counted as other cut texts, and a person reads them.
It looks at the images only, so at the stations that have one, and the summary says how many stations that is.

A breach is a defect: do not hide it, and say it in your pull request.

## A cut station name

The header gives its station name all the room that the badge and "+N >" leave, and shrinks it before it cuts it ([what the header shows](live-activity.md)).
A name that is still too long ends with "…", and stays clear only while no other station starts with what it shows: "Avenue du Président Kennedy Maison de…" is clear, as no other station starts with "Avenue d".
So the summary counts the drawings that cut a station name, by surface and size, then lists those that show fewer characters than the station needs, which is a defect.
`StationCatalog.charactersThatTellApart` gives that count, and its unit tests hold it for the longest names, so a new station that shares their first words fails `make test`.
The header is the top row of a drawing, and its station name the one text of that row that can be cut; the Dynamic Island draws the same header as the lock screen, so its drawings count too.

## When to run it

Run it before and after a change to `ios/Widget/`, to `LinesPage`, `ContentState` or `DynamicIslandWait`.
Write in your pull request, for the two runs, the number of drawings that are too tall, the count of each kind of breach for each language, phone, surface and size, the cut texts that changed, and the images that matter.
Look at each image once.

## What it cannot see

- **The real limits.**
  The heights and widths above were measured on the iOS 27.0 Simulator, with a UI test that opened the real Live Activity and read its frames.
  After a new iOS version, or a new layout of the regions of the Dynamic Island, measure them again and change `surfaces` in `LiveActivityRenderCheck.swift`.
- **What iOS draws around the views**: the round corner of the Dynamic Island, which clips the bottom corners of the last plate of a page a little, and the bands of the island around its bottom region.
- **A text that iOS cuts while there is room.**
  The render measures and draws each text in one process, so a text that fits is always drawn whole.
  On a real Live Activity, iOS can give a one-line text a frame a fraction of a point narrower than it needs, and the text ends with "…" ("Opéra" became "Opé…" at XXXL).
  So give every one-line text that can be shown at exactly its own width a `minimumScaleFactor`, and check the tight texts of your change on a real Live Activity at XXXL.
  A text that is whole in the render is not a proof that it is whole there.
- **A state that nobody drew.**
  Each made-up page is a state written in `LiveActivityRenderCheck+StripStates.swift`, `+ForkGroupStates.swift` or `+RERStates.swift`: add one for a new state of a wait.

## Change the check

- The test, the made-up states and the host app are in `ios/RenderCheck/`; the report is in `ios/scripts/live-activity-render.sh`, `live-activity-render-ocr.swift` and `live-activity-render-breaches.swift`, and `make test-scripts` tests the script.
- Keep `LockScreenView(state:isStale:)` and `ExpandedIslandBottomRegion(state:isStale:)` in `ios/Widget/StationLiveActivity.swift` internal, with these parameters: the check draws them.
  A redesign may change what is inside.
- A new String Catalog of the widget goes in the host app too: add it in `ios/project.yml`.
- To see what a page looks like, and why a rule gives these drawings, read [what the lock screen and the Dynamic Island show](live-activity.md).
