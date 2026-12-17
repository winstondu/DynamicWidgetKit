# Layout reference (kit version 6)

Component signatures, argument rules, formatting functions and frame sizes. Read this before writing or editing `layout.openui`.

Use kit version 6 positional arguments. Read `Tests/DynamicWidgetCoreTests/Fixtures/kit-library.json` for the exact signatures and choices, and `README.md` for the widget restrictions. Skip an optional argument with `null`.

```text
Widget(children, gap?, align?, background?, scheme?)
Col(children, gap?, align?)
Row(children, gap?, align?, justify?, wrap?)
Box(children?, direction?, gap?, padding?, background?, radius?, border?, width?, height?, flex?, align?, justify?, wrap?)
Card(children, variant?, gap?, padding?)
Divider()
Spacer()
Layers(children, align?)
Title(text, size?, color?)
Text(text, size?, color?, weight?, italic?, lineThrough?, tabularNums?, maxLines?)
Caption(text, color?)
Label(text)
Badge(text, color?, icon?)
Icon(name, size?, color?)
Chart(type, data, x?, series?, format?, stacked?, height?)
Time(at, format?, size?, color?)
Progress(value, color?)
Button(label, action, variant?, color?, size?, icon?, disabled?, block?)
IconButton(icon, action, label?, variant?)
Pressable(children, action, selected?, padding?, background?, radius?)
Checkbox(checked, label, lineThrough?, rules?)
RadioGroup(value, options, label?, variant?, rules?)
SegmentedControl(value, options, block?)
```

- Make `root` a `Widget`. Every statement must be reachable from `root`. Leave `background` and `scheme` unset unless the design needs a fixed fill; if you set a background, set `scheme` too so text stays readable in both appearances.
- `gap` and `padding` count 4-point steps. Use `start`, `center`, `end` or `stretch` for `align`. The **seventh** `Box` argument is the boolean border, before the width and height. A fixed-size, centered cell is `Box([child], "row", 0, 0, fill, "full", false, 22, 22, null, "center", "center")`.
- Sizes: `Text` and `Time` take `xs`, `sm`, `md`, `lg`; `Title` takes `sm` to `3xl`; `Icon` takes `sm` to `xl`; `Button` takes `sm`, `md`, `lg`. There are no style objects, SF Symbols or `minScale` auto-shrink, so pick sizes per family and shorten long labels.
- Colors: `ink`, `muted`, `faint`, `surface`, `info`, `success`, `warning`, `danger`, `purple`, `pink`, `chart1` to `chart6`, or a hex color for a fixed fill. Tokens adapt to light and dark (`warning` is brown on light and yellow on dark). `Badge` takes `neutral` and the status names; `Button` takes `primary`, `danger`, `success`. An unknown color name is not reported.
- Icons are Lucide names (`Icon("id-card")`, `circle-check`). A name the catalog lacks draws a fallback (a dot in a circle, or the icon named by a prefix) without an error; `validate` warns about it. The names are the `names` keys of `.build/checkouts/openui/packages/libraries/intelligent-ui-swift/Sources/OpenUIIntelligentUI/Lucide/catalog.json`.
- Supply an action on every `Button`, `IconButton` and `Pressable`. Use `IconButton("plus", @Set($count, $count + 1), "Add one", "solid")` for a compact action. Bind `Checkbox($passport, "Passport", true)` to a Boolean and `RadioGroup` or `SegmentedControl` to a string. Use declared state variables for bindings.
- Keep links out of labels and text. Validation rejects inline links. Cap segmented options, chart categories and legends to fit the frame. Scrolling and “Show more” are unavailable.
- `@Format(value, kind?, decimals?, currency?)` and `@FormatDate(date, style?)` use en-US. `Time` follows the device locale and updates between entries. Both `Time.at` and the read-only entry date `$now` use Unix milliseconds. For seconds from a feed, use `Time($updated * 1000, "relative")` and `@Ceil((train.at * 1000 - $now) / 60000)` for minutes until arrival.
- Use `$now` in the layout and do random sampling in the script. The kit excludes `@Now`, `@Today`, `@Random`, `@Pick` and `@Shuffle`. Layouts cannot run queries or mutations.

## Expressions and functions

- Operators: `+ - * / %`, comparisons, `&& || !`, `a ? b : c`. `+` joins text. Values can be object and array literals (`$items = [{id: 1, name: "A"}]`, `{value: "" + i, label: x.code}`), with member access on any value (`item.name`, `first.name`). A statement can refer to one declared later.
- `null` as a child draws nothing: `cond ? Row([...]) : null`. `@Find` returns `null` when nothing matches, so guard with `h ? ... : null`.
- Lists: `@Each(list, "item", template)`, `@Filter`, `@Sort`, `@Find(list, field, value)`, `@Take(list, n)`, `@Slice(listOrText, start, end?)`, `@First`, `@Last`, `@Count`, `@Range(start, end)`, `@Chunk(list, size)`, `@Includes`, `@IndexOf`, `@Append`, `@Remove`, `@Update`, `@Toggle`, `@Join(list, sep?, field?)`, `@Sum`, `@Avg`, `@Min`, `@Max`.
- Numbers and text: `@Floor`, `@Ceil`, `@Round`, `@Abs`, `@Clamp`, `@Percent`, `@Pad(value, length, char?)`, `@Plural(n, word)`, `@Format`, `@Duration(seconds, style?)`, `@Upper`, `@Lower`, `@Replace`, `@Split`, `@Default(value, fallback)`. There is no text-length function; budget lengths in the script.
- Dates: `@FormatDate`, `@AddDays`, `@DaysBetween`, `@StartOf` work on calendar dates. None gives a local midnight or a time-zone offset in milliseconds; get those from the script.
- A template has no local variables. To derive per-item values, chain `@Each` calls that build object literals (`timed = @Each($items, "c", {name: c.name, hour: @Floor(c.minutes / 60)})`) and draw from the last list. `kit-library.json` lists every function under `functions`.

## Layout behaviour

- A `Row` does not shrink a plain `Text`. To let one text give way, wrap it in a `Box` with `flex` 1 (tenth argument) and set `maxLines`: `Box([Text(name, "sm", "ink", null, null, null, null, 1)], "col", 0, 0, null, null, false, null, null, 1)`.
- A fixed-width `Box` truncates a value wider than it; size it for the widest value or let it hug its content after a `flex` 1 neighbour.
- `Spacer()` fills free space in a `Row`, and in the root `Widget` column it pins what follows to the bottom. Content is otherwise top-aligned. With content near the full height, a root `Spacer` can cause an overflow.
- `Pressable` padding applies on all four sides, so in a narrow cell it costs width; use the row gap for vertical room. A `Pressable` has no label: assistive technology reads its children's text.
- `IconButton` has no `disabled`; use `Button(label, action, variant, color, size, icon, disabled)` for a control that turns off. Prefer disabling a control to removing it, so the row keeps its shape.
- Give a `SegmentedControl` its own row: four short options need the full medium width, and beside another control its labels truncate.
- `Checkbox`, `RadioGroup` and `SegmentedControl` bind a declared top-level `$key` only, not a field of a list item. For a checkbox per list item, use a `Pressable` around an `Icon` and text, with `@Execute`.

## Sizes

Rough sizes for budgeting; confirm in the snapshots.

| Item | Size |
| --- | --- |
| One character of `Text` | about 5.5 pt at `xs`, 6.5 pt at `sm`, 7.5 pt at `md`; wide letters and bold more |
| `Icon` | about 14 pt at `sm`, 18 pt at `md` |
| `gap` or `padding` 1 | 4 pt |
| `IconButton`, `SegmentedControl` | about 32 pt high |
| `Button` at `sm` | about 28 pt high |
| One line of `Text` at `sm` | about 18 pt high |

| Family | Preview frame | Content after 16 pt margin |
| --- | --- | --- |
| small | 158 × 158 | 126 × 126 |
| medium | 338 × 158 | 306 × 126 |
| large | 338 × 354 | 306 × 322 |

These are the smallest Home Screen frames, which the snapshots use; `report.txt` compares against the whole frame, margins included.

