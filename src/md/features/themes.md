# Themes and terminal colours

Compact, square controls leave room for the PTY grid. Hosts group sessions by weight and spacing.
Shell settings come first. The interface look never changes terminal metrics or ANSI colours.

ardoise ships two themes of its own before the toolkit's built-in list: `Terminal` (the default) and `Ardoise` (slate
and chalk, the original look kept as a selectable scheme). Both support dark and light modes, and the window sends the
active palette to the server (`theme.set`) so colour queries (OSC 10, 11, 4) and mode 2031 reports match what the screen
shows.

The window submits each changed palette to a worker. The worker updates the terminal screens and sends the palette
to Rex. The window invalidates a pane's colour cache when it next draws that pane.

The window uses Trame's prepared style variants. A cold lookup can still return the regular face.
The application pool resolves missing variants before measuring the grid. It drains before the window releases its fonts.
The terminal uses Trame's embedded Rysana Mono Variable by default. Its advances fit the grid without feature overrides.
For explicitly selected Paper Mono, the worker applies the fixed-cell features.
The terminal keeps its previous faces until all four variants are ready.
Before input, the window takes the latest host list. The frame uses this list to select the recipients of a palette change.

## Why `Terminal` is the default

A terminal's default ground must be neutral, not tinted, and its 16 ANSI colours must be balanced, traditional xterm
tones: neither washed-out pastel nor garish neon. `Terminal` uses `#0C0C0C` for dark panes (`R = G = B`, zero blue
cast) over subtle neutral dark chrome (`#141414` title bar, `#181818` panels, `#2C2C2C` borders), with `#DCDCDC`
foreground text and a neutral `#D8D8D8` cursor and active-tab underline. Its light version uses `#F8F8F8` paper with
`#1A1A1A` ink.

## Explicit ANSI 16 beside `ui.Theme_Def`

For generic themes, `term_colors` derives ANSI 0..15 from `ui.Theme_Colors` (`steps[4]`, `texts[0..3]`, `hues[1..6]`,
and bright hues blended 25% toward white on dark or 20% toward black on light). That derivation has two limits for a
calibrated terminal theme:

- UI `weak` text (`#9A9A9A`, needed to distinguish inactive tabs and descriptions from primary text) is dimmer than
  standard ANSI 7 white (`#CCCCCC`).
- Blending saturated hues 25% toward white shifts bright red, green, and blue toward pastel rather than crisp bright
  terminal tones.

`THEME_TERMINAL` keeps its 6 normal UI hues (`blue`, `purple`, `green`, `yellow`, `red`, `cyan`) identical to
ANSI 1..6 so theme cards and UI states match the panes, and `term_colors` supplies explicit calibrated ANSI 0..15 tables
for `THEME_TERMINAL`'s dark and light versions. Every visible normal and bright colour meets WCAG AA (>= 4.5:1) against
the pane background, including normal Blue (`#3B78D8`, 4.53:1 on `#0C0C0C`) so directory listings remain crisp.

The check matches the active `ui.Theme_Colors` struct against `THEME_TERMINAL.dark` or `THEME_TERMINAL.light` rather
than the theme name alone: if a user overrides `[Terminal]` in `themes.txt`, `term_colors` derives the palette from
their edited colours.

## Refused alternatives

- **Replacing `Ardoise` in place.** Users who want the slate-and-chalk theme must be able to pick it in Settings >
  Appearance without editing `themes.txt`.
- **Pure `#000000` / `#FFFFFF` with primary xterm hues (`#0000FF`, `#00FF00`).** Full-contrast white on pure black
  causes glare on modern displays, and pure `#0000FF` fails legibility on dark grounds.
- **A separate terminal palette preference.** Splitting pane colours from `appearance.theme` breaks coherence between
  chrome, underline tabs, and panes, and duplicates `themes.txt`.
