<h1 align="center"><img src="docs/images/icon.png" width="48" alt="" align="absmiddle"> Capsule Papers</h1>

<p align="center"><b>論文を、アプリに閉じ込めない。</b><br>ライブラリはただのフォルダ、記録はそのまま BibTeX。Obsidian と同じく、データベースはありません。<br>LaTeX で書く人のために。引用はきちんと出版版で、<code>.bib</code> はいつも最新。<br>Mac ネイティブで、Vim キーにも対応。操作はすべてキーボードで完結します。</p>

<p align="center"><a href="../../releases/latest"><b>ダウンロード</b></a></p>

<p align="center"><a href="README.md">English</a> · 日本語 · <a href="README.zh-Hans.md">简体中文</a></p>

<p align="center"><img src="docs/images/store-1-cited.jpg" width="820" alt="A paper read in a tab: a citation's reference shown where it is cited, with Add to Library, and the paper's note beside it."></p>

Capsule Papers は、読む論文も引用する論文も、ひとつにまとめておくためのアプリです。記録はすべて BibTeX なので、論文を書くときに変換の手間はありません。論文は 1 本ずつ、ふつうのファイルが入ったフォルダに。Finder でも、ほかの PDF リーダーでも、バックアップでも、そのまま使えます。

- **読む流れを止めないリーダー。** 引用・図・数式は、ポインタを置くだけでその場に表示。引用先の論文も、クリックひとつでライブラリに追加できます。論文はタブで開けます。
- **書き込みは、PDF にずっと残る。** ハイライトも下線も、浮かぶツールバーからすぐに。書き込みは PDF そのものに保存されるので、どの PDF リーダーでも見られ、ファイルと一緒に持ち運べます。
- **手はキーボードの上に置いたまま。** ⌘P で論文もコマンドもすぐ呼び出せます。リーダーは Vim のキーで移動し、ノートは Vim モードで編集。F を押せば、すべてのボタンに文字が付き、キーひとつで押せます。
- **書いたそばから描かれる Markdown ノート。** 論文ごとのノートがすぐ隣に。数式は入力したそばから表示され、ノートは PDF の隣に Markdown ファイルとして残ります。
- **参考文献リストは、勝手にそろう。** タグの論文を、LaTeX のソースの隣に `.bib` ファイルとして置いておけば、論文を追加したり直したりするたびに自動で更新されます。
- **引用するのは、プレプリントではなく出版版。** ウェブからコピーした BibTeX は、プレプリントのままだったり、会議名が違っていたりしがち。Capsule Papers は論文ごとに出どころまでたどり、どこで出版されたかを確かめます。
- **フォルダではなく、タグで整理。** タグは 1 本の論文にいくつでも付けられ、色も選べます。サイドバーにピンで固定すれば、フォルダのようにも使えます。
- **新しい論文も、数秒で。** DOI、arXiv ID、タイトル、リンクを貼るだけ。Safari や Chrome からワンクリックで保存でき、Zotero のライブラリもまるごと読み込めます（コレクションはタグになります）。
- **論文のことを、チャットで聞ける。** 相手は Claude Code や Codex など、いつも使っているコーディングエージェントです。
- **`papers` コマンド。** ターミナルやコーディングエージェントから、論文を探したり、BibTeX を書き出したり、リンク・DOI・タイトルで追加したりできます。
- **美しく、Mac にしっくりなじむ。** 7 色とクリアから選べる Liquid Glass のデザイン。Mac のために Swift で書いていて、Electron は使っていません。

<p align="center"><img src="docs/images/store-2-marking.jpg" width="400" alt="Highlight and underline from a floating bar."> <img src="docs/images/store-3-keyboard.jpg" width="400" alt="Click with Keyboard: every button gets a letter."></p>

<p align="center"><img src="docs/images/store-4-noting.jpg" width="400" alt="A note in live Markdown with Vim, beside the paper."> <img src="docs/images/store-5-bibtex.jpg" width="400" alt="A paper's record and its BibTeX."></p>

<p align="center"><img src="docs/images/store-6-tagged.jpg" width="400" alt="Coloured tags, one pinned in the sidebar."> <img src="docs/images/store-7-adding.jpg" width="400" alt="Adding papers by DOI, arXiv ID or title."></p>

## あえて、少なく。

Capsule Papers は、Zotero の代わりを目指して、機能を削るところから始まりました。削ったものの一つひとつが、代わりに別のよさを連れてきています。

| 削ったもの | 代わりに手に入るもの |
|---|---|
| Windows、Linux、スマートフォン | Mac のためだけに Swift で書いたアプリ。見た目も手ざわりも、macOS そのものです。 |
| Word、Google ドキュメント、数千の引用スタイル | BibTeX だけ。記録は引用する BibTeX そのもので、変換はいっさい入りません。 |
| データベース | 論文ごとに、ふつうのファイルが入ったフォルダ。Finder、Git、iCloud Drive、バックアップ、コーディングエージェントのどれからでも、ライブラリをそのまま読めます。 |
| アプリの中にしかない注釈 | ハイライトもメモも PDF に直接書き込むので、どの PDF リーダーでも見え、ファイルと一緒に持ち運べます。 |
| アカウントと同期サービス | ライブラリはただのフォルダ。iCloud Drive にも、好きなディスクにも置けます。 |
| アプリ独自の AI | いつも使っていて、料金も払っているコーディングエージェントと、そのアカウントのままチャットできます。 |

## 動作環境

Apple シリコン搭載の Mac と、macOS 15（Sequoia）以降。

## インストール

[最新リリース](../../releases/latest)から `Capsule-Papers.dmg` をダウンロードして開き、Capsule Papers を「アプリケーション」フォルダにドラッグしてください。

Homebrew でも入れられます。

```sh
brew install --cask kano5266/tap/capsule-papers
```

初めて開くと、ライブラリを置く場所を聞かれます。Safari から論文を保存するには、Safari の「設定」›「機能拡張」で Capsule Papers をオンにしてください。

Homebrew で入れた場合は、`papers` コマンドもすぐ使えます。ディスクイメージから入れた場合は、「設定」›「ライブラリ」の「コマンドライン」からインストールできます。Claude Code や Codex などのエージェントから使えるようにする設定も、ここにあります。

## ライブラリの中身

ライブラリは、iCloud Drive やこの Mac の、好きなフォルダに置けます。論文は 1 本ずつ、`papers/` の中のフォルダになります。

```
papers/
  vaswani2017/
    vaswani2017.bib        BibTeX の記録とタグ
    vaswani2017.pdf        ハイライトとメモの入った PDF
    vaswani2017.orig.pdf   追加したときのままの PDF（書き込みを始めたときに残す）
    vaswani2017.md         ノート
```

データベースはありません。Capsule Papers がなくても、ライブラリはそのまま読めて、コピーもバックアップもできます。

## Mac の外に出るもの

- **論文の照会。** 記録を埋めるために、Capsule Papers はその論文について Crossref、arXiv、DBLP、OpenReview、Open Library、doi.org に問い合わせ、出版社の論文ページを裏で開くことがあります。「設定」でメールアドレスを入れた場合は、Crossref と Unpaywall の求めに応じてそれらに送られ、Unpaywall はオープンアクセスの PDF 探しにも使われます。
- **チャット。** チャットは、この Mac に入っているエージェントを、そのエージェント自身のアカウントで動かします。質問と、質問した論文は、そのエージェントの提供元に送られます。初めて開いたときに、チャットをオンにするかどうかを聞かれます。
- それ以外は何も送りません。アカウントも、利用状況の分析も、私たちのサーバーもありません。

## クレジット

画像の論文は、Rafailov ほか（NeurIPS 2023）の [Direct Preference Optimization: Your Language Model is Secretly a Reward Model](https://arxiv.org/abs/2305.18290) で、[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) のもとで掲載しています。
