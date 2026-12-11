<p align="center"><img src="docs/images/icon.png" width="128" alt=""></p>

<h1 align="center">Capsule Papers</h1>

<p align="center"><b>A paper library for people who write in LaTeX.</b><br>Native on the Mac. Your papers kept as plain files.</p>

<p align="center"><a href="../../releases/latest"><b>Download</b></a></p>

<p align="center">English · <a href="README.ja.md">日本語</a> · <a href="README.zh-Hans.md">简体中文</a></p>

<p align="center"><img src="docs/images/library-light.png" width="800" alt="The library: papers listed with their authors, years, venues and tags, the tags in the sidebar, and the chosen paper's record, tags and details on the right."></p>

<p align="center"><img src="docs/images/reading-light.png" width="800" alt="A paper read in a tab: a sentence highlighted, a citation shown under the pointer, and the paper's note with its math beside it."></p>

Capsule Papers keeps the papers you read and cite. Every record is BibTeX, so nothing is converted on the way to your paper. Each paper is a folder of ordinary files, so the Finder, any PDF reader and your backups can use them too.

- **Tags, not folders.** A paper can have as many tags as it needs. Pin a tag to the sidebar and it works like a folder.
- **A .bib for each project.** Choose a tag, and Capsule Papers keeps its papers' BibTeX in a .bib beside your .tex, updated as you change them.
- **The published version.** BibTeX copied from the web often cites the preprint, or gets the venue wrong. Capsule Papers looks each paper up at its source and finds where it was published.
- **A reader built in.** Papers open in tabs. A citation, a figure or an equation shows under the pointer, and your highlights and notes are written into the PDF itself.
- **A note for each paper**, in Markdown with math, kept as a file beside the PDF.
- **Chat about a paper** with the coding agent you already use, such as Claude Code or Codex.
- **A `papers` command** for the terminal and your coding agent: find a paper, print its BibTeX, or add one by its link, DOI or title.
- **Save from Safari** with one click, and **import from Zotero**, its collections becoming tags.
- Written in Swift for the Mac, with no Electron.

## Less, on purpose

Capsule Papers began as a replacement for Zotero, made by taking things away. Each one left out buys something back.

| Left out | What you get |
|---|---|
| Windows, Linux and phones | An app written in Swift for the Mac alone, that looks and behaves like the rest of macOS. |
| Word, Google Docs and thousands of citation styles | BibTeX alone. Every record is the BibTeX you cite, with nothing converted on the way to your paper. |
| A database | Each paper a folder of plain files. The Finder, Git, iCloud Drive, your backups and your coding agent can all read the library. |
| Annotations kept inside the app | Highlights and notes written into the PDF itself, so every PDF reader shows them and they travel with the file. |
| Accounts and a sync service | A library that is just a folder. Keep it on iCloud Drive or any disk you like. |
| An AI of its own | Chat with the coding agent you already use and pay for, signed in with its own account. |

## Requirements

A Mac with Apple silicon and macOS 27 (Golden Gate) or later.

## Install

Download `Capsule-Papers.dmg` from the [latest release](../../releases/latest), open it and drag Capsule Papers to Applications.

Or with Homebrew:

```sh
brew install --cask kano5266/tap/capsule-papers
```

The first time it opens, Capsule Papers asks where to keep your library. To save papers from Safari, turn on Capsule Papers in Safari's Settings, under Extensions.

Homebrew also puts the `papers` command on your PATH. If you installed from the disk image, install it in Settings › Library, under Command line. There you can also set up Claude Code, Codex and other agents to use it.

## Your library

The library is a folder you choose, on iCloud Drive or on this Mac. Each paper is a folder inside `papers/`:

```
papers/
  vaswani2017/
    vaswani2017.bib        its record, in BibTeX, with its tags
    vaswani2017.pdf        the PDF, with your highlights and notes
    vaswani2017.orig.pdf   the PDF as you added it, kept once you mark it up
    vaswani2017.md         your note
```

Nothing is kept in a database. You can read, copy or back up the library without Capsule Papers.

## What leaves your Mac

- **Looking a paper up.** To fill in a record, Capsule Papers asks Crossref, arXiv, DBLP, OpenReview, Open Library and doi.org about that paper, and may open the paper's page at its publisher, out of view. If you give an email address in Settings, it is sent to Crossref and Unpaywall, as they ask, and Unpaywall is then used to find open-access PDFs.
- **Chat.** Chat runs the agent installed on your Mac, signed in with its own account. What you ask, and the paper you ask about, go to that agent's provider. The first time Capsule Papers opens, it asks whether to turn Chat on.
- Nothing else. There are no accounts, no analytics and no server of ours.

## Credits

The paper in the pictures is [Direct Preference Optimization: Your Language Model is Secretly a Reward Model](https://arxiv.org/abs/2305.18290) by Rafailov et al. (NeurIPS 2023), shown under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
