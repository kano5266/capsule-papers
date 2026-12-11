# SwaTex, kept here

KaTeX-compatible math rendering in pure Swift, by Phrase and contributors, MIT (LICENSE). Taken from https://github.com/PhraseHQ/SwaTex at 2b38d0b9b9b9466ac1302ab93b37f3b90b8c74fc, its two modules' sources only, unchanged (the .docc folders left out). Capsule Papers draws a note's math with it.

`build.sh` compiles SwaTex and SwaTexRender into static libraries, with `SwaTexBundle.swift` standing in for the resource bundle Swift Package Manager would give SwaTexRender, and copies the KaTeX fonts into the app. The fonts are in `Resources/Fonts`, with their own notices, OFL.txt and FONT_NOTICE.txt.
