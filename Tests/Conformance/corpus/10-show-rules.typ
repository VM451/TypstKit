#set page(width: 400pt, height: 300pt)
#show "typst": [TYPST]
#show heading: it => smallcaps(it)
= Show Rules
This document mentions typst and typst again.
#let accented(body) = text(fill: red, body)
#accented[Red text via function.]
