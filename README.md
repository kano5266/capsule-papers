<h1 align="center"><img src="docs/images/icon.png" width="48" alt="" align="absmiddle"> Capsule Papers</h1>

<p align="center"><b>File over app, for your papers.</b><br>Your library is just files, your references just BibTeX: no database, like Obsidian.<br>Made for LaTeX: cite the published paper, and your <code>.bib</code> keeps itself up to date.<br>Native on the Mac, Vim keys included, and the keyboard reaches everything.</p>

<p align="center"><a href="../../releases/latest"><b>Download</b></a></p>

<p align="center">English · <a href="README.ja.md">日本語</a> · <a href="README.zh-Hans.md">简体中文</a></p>

<p align="center"><img src="docs/images/store-1-cited.jpg" width="820" alt="A paper read in a tab: a citation's reference shown where it is cited, with Add to Library, and the paper's note beside it."></p>

Every paper you read and cite, in one place, and still yours. Each record is the BibTeX you'll cite, so nothing is converted on the way to your paper, and each paper is a folder of ordinary files that the Finder, any PDF reader and your backups can use too.

- **A reader that keeps you in the paper.** Rest on a citation, a figure or an equation to see it where you are, and add a cited paper to your library in one click. Papers open in tabs.
- **Mark it up, keep it forever.** Highlight and underline from a floating bar. Every mark is written into the PDF itself, so any PDF reader shows it and it travels with the file.
- **Your hands never leave the keyboard.** ⌘P finds any paper or command. Vim keys move through the reader, and a Vim mode edits your notes. Press F and every button gets a letter to type.
- **Notes in live Markdown.** Each paper has a note beside it, its math drawn as you type, kept as a Markdown file next to the PDF.
- **Your bibliography writes itself.** Keep a tag's papers as a `.bib` file beside your LaTeX source, and it stays up to date as you add and correct papers.
- **Cite the published paper, not the preprint.** BibTeX copied from the web often cites the preprint, or gets the venue wrong. Capsule Papers looks each paper up at its source and finds where it was published.
- **Tags, not folders.** A paper can have as many tags as it needs, each in its own colour. Pin a tag to the sidebar and it works like a folder.
- **A new paper in seconds.** Paste a DOI, an arXiv ID, a title or a link, save with one click from Safari or Chrome, or import your Zotero library, its collections becoming tags.
- **Chat about a paper** with the coding agent you already use, such as Claude Code or Codex.
- **A `papers` command** for the terminal and your coding agent: find a paper, print its BibTeX, or add one by its link, DOI or title.
- **Beautiful, and at home on your Mac.** A Liquid Glass design in seven colours or clear, written in Swift for the Mac, with no Electron.

<p align="center"><img src="docs/images/store-2-marking.jpg" width="400" alt="Highlight and underline from a floating bar."> <img src="docs/images/store-3-keyboard.jpg" width="400" alt="Click with Keyboard: every button gets a letter."></p>

<p align="center"><img src="docs/images/store-4-noting.jpg" width="400" alt="A note in live Markdown with Vim, beside the paper."> <img src="docs/images/store-5-bibtex.jpg" width="400" alt="A paper's record and its BibTeX."></p>

<p align="center"><img src="docs/images/store-6-tagged.jpg" width="400" alt="Coloured tags, one pinned in the sidebar."> <img src="docs/images/store-7-adding.jpg" width="400" alt="Adding papers by DOI, arXiv ID or title."></p>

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

A Mac with Apple silicon and macOS 15 (Sequoia) or later.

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
