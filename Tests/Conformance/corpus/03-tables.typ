#set page(width: 400pt, height: 300pt)
= Tables
#table(
  columns: (1fr, 2fr, 1fr),
  inset: 6pt,
  fill: (x, y) => if y == 0 { gray.lighten(60%) },
  [*A*], [*B*], [*C*],
  [1], [2], [3],
  [x], [y], [z],
)
