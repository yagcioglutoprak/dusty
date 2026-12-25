# Product pages

`dusty/` is the source of <https://toprak.sh/dusty/> and its four companion pages:
safety, and the comparisons with CleanMyMac, OnyX and Pearcleaner. Plain HTML with one
stylesheet and one small script, no build step.

- `dusty/og-card.png` is the picture shown when a link is shared. It is rendered from
  [`../social/card.html`](../social/card.html): open that file at 1280 x 640 and capture it.
- `dusty/demo.gif`, `home.webp` and `room.webp` come from the app itself, with
  `Dusty --render-snapshots <folder>` in a Debug build.
- `llms.txt` is the summary at <https://toprak.sh/llms.txt>. Keep it factual and short.

The site is a static deployment. The pages share their header, fonts and base styles with
the rest of toprak.sh, so they only look right there or next to a copy of that site.
