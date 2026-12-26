# The look: Pop

Spending has its own look, not the Hub's or Calendar's: loud color, thick black outlines, hard shadows, blocky headings. Money is shown as pictures first, and every picture carries its name and amount.

The Overview in [light](look/overview-light.png) and [dark](look/overview-dark.png) is the reference. [`look/overview.html`](look/overview.html) is the same page with every size and shape in it, to measure from rather than ship. Its numbers are made up.

## Rules for every screen

- Surfaces are flat color with a 3px outline, square corners and a hard shadow (7px right, 7px down, no blur). No gradients, glows or soft shadows.
- Controls have a 2.5px outline, square corners and are at least 44px high. The current page is a filled block in the navigation.
- A Category always has the same color and icon, everywhere. There are more Categories than colors, so the icon and name always come with the color.
- Color never carries meaning alone. "Over" is also written in words.
- Text on any of the seven Category colors uses `cink`. Every text and background pair used here reaches 4.5:1 in both modes; keep it so.
- Dark mode is its own palette (cobalt page, white outlines), not an inversion. It follows the browser, and the User can switch it.
- The navigation has Overview, Transactions, Budgets, Bills, Goals, Forecast, Net Worth and Reports, then icons for sync, search, dark mode, keyboard shortcuts and Settings. What belongs to one of them, such as To Review and Categories to Transactions, is a line of links under it, with the current one underlined.
- The longest names and amounts take more lines rather than leave their panel.
- Motion is short and stops when the browser asks for reduced motion.

## Narrow screens

- One set of pages fits every width from 320 to 3840 CSS pixels, chosen by the room the page has and never by detecting a device.
- Where the top bar does not fit on one line, its navigation and tools move behind a menu button that opens a framed panel; the current page stays marked in `acc`, and in landscape on a phone the bar leaves at least two thirds of the height to the page.
- Multi-column rows stack into one column, and margins, panel padding and hard shadows (4px instead of 7px) tighten below 700px so outlines stay clear without crowding.
- Wide tables, charts and timelines scroll inside their own frame; the page never scrolls sideways.
- Text inside the month circle scales with the circle so Left to Spend stays inside the disc and readable even at 320px with the largest amounts.

## Type

Headings and large amounts: Dela Gothic One, 400. Everything else: Archivo, 400 to 700, with tabular figures. Both ship inside the image (`@fontsource/dela-gothic-one` and `@fontsource-variable/archivo`, both OFL-1.1), Latin files first. Nothing loads from a font service.

## Colors

| Name | Light | Dark | Used for |
| --- | --- | --- | --- |
| `bg` | `#ffdf3d` | `#2a1fd0` | Page |
| `panel` | `#ffffff` | `#15123f` | Panels |
| `ink` | `#111111` | `#ffffff` | Text, outlines |
| `ink2` | `#444444` | `#cfcdf2` | Quieter text |
| `disc` | `#ffffff` | `#ffdf3d` | Middle of the month circle |
| `dink` | `#111111` | `#111111` | Text in the middle of the circle |
| `acc` | `#ff95d2` | `#ffdf3d` | Current page |
| `on` | `#111111` | `#111111` | Text on `acc` |
| `ok` | `#3a62ff` | `#45cdfa` | Day within the daily amount |
| `over` | `#ff3b30` | `#ff5a45` | Day over it, Budget over its limit |
| `fut` | `#ffffff` | `#15123f` | Days to come |
| `in` | `#7fe062` | `#7fe062` | Money in |
| `pos` | `#0f6b2f` | `#7fe062` | Positive amounts as text |
| `bad` | `#c3190f` | `#ff9a8c` | Over-limit amounts as text |
| `track` | `#e8e8e8` | `#3a3678` | Empty part of a ring, neutral blocks |
| `warn` | `#111111` | `#ffdf3d` | Alert strip |
| `wink` | `#ffffff` | `#111111` | Text on the Alert strip |
| `c1` | `#ff7a50` | `#ff7a50` | Category color 1 |
| `c2` | `#45cdfa` | `#45cdfa` | Category color 2 |
| `c3` | `#ff95d2` | `#ff95d2` | Category color 3 |
| `c4` | `#ffd21f` | `#ffd21f` | Category color 4 |
| `c5` | `#7fe062` | `#7fe062` | Category color 5 |
| `c6` | `#bb9dff` | `#bb9dff` | Category color 6 |
| `c7` | `#ffb46b` | `#ffb46b` | Category color 7 |
| `cink` | `#111111` | `#111111` | Text on a Category color |

The hard shadow is `#111111` in light and `#0a0826` in dark.

## The Overview's pictures

- **Month circle.** One bar per day of the User's month, clockwise from the top, with Left to Spend in the middle. A past day's bar is its everyday spending, without Transfers or Recurring Transactions, and is `ok` up to the daily amount and `over` above it. The dotted ring marks the daily amount. Days to come are `fut` bars as long as the daily amount. Icons outside the bars mark bills. Bar length is proportional to the amount; a day too large to fit is cut off at the edge and shows its amount.
- **Category bubbles.** Area, not width, is proportional to the amount spent. The smallest ones join "Other" so that every bubble can hold its icon, name and amount.
- **Coming up.** The next bills and paychecks in date order along a dotted path. Paychecks are filled with `in`.
- **Budget rings.** Filled by the share spent, in the Category's color, and `over` once past the limit.
- **Account cards.** One color each, with the balance. Net Worth is the last card.
- **Net.** Money in and money out as two bars on one scale, with what was moved between the User's own Accounts written below.
- **Charts.** An amount over time is an `ok` line with an `ink` outline, on thin `track` lines at round amounts; zero is an `ink` line. The last day has a dot. Pointing at a day shows its amount in an outlined box. An estimate is a broken line, and what it would be otherwise a thin `ink2` line. Its text form is a table under it that anyone can open.
- **Reports.** Money by month is two bars side by side, `in` and `over`, with what was moved between the User's own Accounts on top in `track`. Money flow is bands with an `ink` outline, from where it came on the left to where it went on the right, as thick as the amount; what is left over has the panel's color. Categories and merchants are bars on one scale, and what they were before is a `track` bar under each. A Category always has its color, icon and name together, as some of the colors look alike to some people. A PDF has the same bars, in light.

Each picture has a text form for screen readers, and opens the Transactions behind it.
