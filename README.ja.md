<p align="center"><img src="docs/images/icon.png" width="128" alt=""></p>

<h1 align="center">Capsule Papers</h1>

<p align="center"><b>LaTeX で論文を書く人のための、論文ライブラリ。</b><br>Mac ネイティブ。論文は、ふつうのファイルのまま。</p>

<p align="center"><a href="../../releases/latest"><b>ダウンロード</b></a></p>

<p align="center"><a href="README.md">English</a> · 日本語 · <a href="README.zh-Hans.md">简体中文</a></p>

<p align="center"><img src="docs/images/library-light.png" width="800" alt="The library: papers listed with their authors, years, venues and tags, the tags in the sidebar, and the chosen paper's record, tags and details on the right."></p>

<p align="center"><img src="docs/images/reading-light.png" width="800" alt="A paper read in a tab: a sentence highlighted, a citation shown under the pointer, and the paper's note with its math beside it."></p>

Capsule Papers は、読んだ論文と引用する論文をしまっておく場所です。記録はすべて BibTeX なので、あなたの論文に届くまで何も変換されません。論文 1 本ごとに、ふつうのファイルが入ったフォルダがひとつ。Finder でも、ほかの PDF リーダーでも、バックアップでも、そのまま扱えます。

- **フォルダではなく、タグ。** 1 本の論文に、タグはいくつでも付けられます。タグをサイドバーにピンで固定すれば、フォルダのように使えます。
- **プロジェクトごとの .bib。** タグを選ぶと、そのタグの論文の BibTeX を .tex の隣の .bib に書き出し、論文を直すたびに更新します。
- **出版されたほうの情報。** ウェブからコピーした BibTeX は、プレプリントのままだったり、会議名が違っていたりしがちです。Capsule Papers は論文ごとに出どころを調べ、どこで出版されたかを突き止めます。
- **リーダーも内蔵。** 論文はタブで開きます。引用・図・数式はポインタを置くだけで表示され、ハイライトやメモは PDF そのものに書き込まれます。
- **論文ごとのノート。** 数式も書ける Markdown で、PDF の隣にファイルとして残ります。
- **論文についてチャット。** 相手は Claude Code や Codex など、ふだん使っているコーディングエージェントです。
- **`papers` コマンド。** ターミナルからも、コーディングエージェントからも、論文を探し、BibTeX を書き出し、リンク・DOI・タイトルで論文を追加できます。
- **Safari からワンクリックで保存**でき、**Zotero からの読み込み**にも対応。コレクションはタグになります。
- Swift で書いた Mac のためのアプリ。Electron は使っていません。

## あえて、少なく

Capsule Papers は Zotero の代わりとして、機能を削るところから始まりました。削ったものの一つひとつが、代わりに何かをもたらしています。

| 削ったもの | 代わりに得たもの |
|---|---|
| Windows、Linux、スマートフォン | Mac のためだけに Swift で書いたアプリ。見た目も操作も、ほかの macOS アプリと変わりません。 |
| Word、Google ドキュメント、数千の引用スタイル | BibTeX だけ。記録は引用する BibTeX そのもので、論文に届くまで何も変換されません。 |
| データベース | 論文 1 本ごとに、ふつうのファイルのフォルダ。Finder も Git も iCloud Drive も、バックアップもコーディングエージェントも、ライブラリをそのまま読めます。 |
| アプリの中にしかない注釈 | ハイライトもメモも PDF そのものに書き込むので、どの PDF リーダーでも見え、ファイルと一緒に持ち運べます。 |
| アカウントと同期サービス | ライブラリはただのフォルダ。iCloud Drive にも、好きなディスクにも置けます。 |
| 独自の AI | ふだん使い、料金も払っているコーディングエージェントと、そのアカウントのままチャットできます。 |

## 動作環境

Apple シリコンを搭載した Mac と、macOS 27（Golden Gate）以降。

## インストール

[最新のリリース](../../releases/latest)から `Capsule-Papers.dmg` をダウンロードして開き、Capsule Papers を「アプリケーション」フォルダにドラッグします。

Homebrew でもインストールできます。

```sh
brew install --cask kano5266/tap/capsule-papers
```

初めて開くと、Capsule Papers はライブラリを置く場所をたずねます。Safari から論文を保存するには、Safari の「設定」にある「機能拡張」で Capsule Papers をオンにしてください。

Homebrew でインストールすると、`papers` コマンドもそのまま使えます。ディスクイメージからインストールした場合は、「設定」›「ライブラリ」の「コマンドライン」でインストールしてください。Claude Code や Codex などのエージェントが使えるように設定するのも、ここからです。

## ライブラリ

ライブラリは、iCloud Drive やこの Mac の上の、好きなフォルダです。論文はそれぞれ `papers/` の中のフォルダになります。

```
papers/
  vaswani2017/
    vaswani2017.bib        BibTeX の記録とタグ
    vaswani2017.pdf        ハイライトとメモの入った PDF
    vaswani2017.orig.pdf   追加したときのままの PDF（書き込みを始めたときに残す）
    vaswani2017.md         ノート
```

データベースは使っていません。Capsule Papers がなくても、ライブラリを読むことも、コピーすることも、バックアップすることもできます。

## Mac の外に出るもの

- **論文の照会。** 記録を埋めるため、Capsule Papers はその論文について Crossref、arXiv、DBLP、OpenReview、Open Library、doi.org に問い合わせ、出版社の論文ページを見えないところで開くことがあります。「設定」でメールアドレスを入れると、Crossref と Unpaywall の求めに応じて両者に送られ、Unpaywall はオープンアクセスの PDF を探すのにも使われます。
- **チャット。** チャットは、Mac にインストールされているエージェントを、エージェント自身のアカウントで動かします。質問と、その対象の論文は、エージェントの提供元に送られます。チャットをオンにするかどうかは、初めて開いたときにたずねます。
- ほかには何も送りません。アカウントも、アクセス解析も、私たちのサーバーもありません。

## クレジット

画像に写っている論文は、Rafailov ら（NeurIPS 2023）の [Direct Preference Optimization: Your Language Model is Secretly a Reward Model](https://arxiv.org/abs/2305.18290) で、[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/deed.ja) のもとで掲載しています。
