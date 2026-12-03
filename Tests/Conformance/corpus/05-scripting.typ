#set page(width: 400pt, height: 300pt)
= Scripting
#let fib(n) = if n < 2 { n } else { fib(n - 1) + fib(n - 2) }
#for i in range(8) [
  fib(#i) = #fib(i) \
]
#let data = (name: "Typst", year: 2023)
#data.name since #data.year.
