#set page(width: 400pt, height: 300pt, margin: (top: 20pt, rest: 16pt))
#set par(justify: true)
= Layout
#grid(
  columns: (1fr, 1fr),
  gutter: 8pt,
  [Left column content], [Right column content],
)
#v(12pt)
#block(fill: blue.lighten(80%), inset: 8pt, radius: 4pt)[A block with fill.]
#columns(2)[#lorem(30)]
