# SyncTeX's parser

TeX Live's own SyncTeX parser, by Jérôme Laurens, version 1.21, copied unchanged from TeX Live's source (`texk/web2c/synctexdir` in github.com/TeX-Live/texlive-source, fetched 2026-12-03). Proof calls it from `SyncTeX.swift` in place of running the `synctex` command, as Skim, Sioyek and other viewers do, so that SyncTeX works whatever TeX distribution is installed, with no command to find. Its licence is the one at the head of `synctex_parser.c`: free to use, copy and modify, its notice kept.

To update it, copy the same six files from a newer TeX Live, the two `.c` files here and the four headers into `include/`, and run `swift test` in the package and `tools/proof-synctex.sh`.
