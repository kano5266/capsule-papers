<h1 align="center"><img src="docs/images/icon.png" width="48" alt="" align="absmiddle"> Capsule Papers</h1>

<p align="center"><b>论文，不该被锁在软件里。</b><br>文献库就是普通文件夹，条目就是 BibTeX：和 Obsidian 一样，没有数据库。<br>为 LaTeX 写作而生：引用正式发表的版本，<code>.bib</code> 自动保持最新。<br>原生 Mac 应用，支持 Vim 按键，全程键盘操作。</p>

<p align="center"><a href="../../releases/latest"><b>下载</b></a></p>

<p align="center"><a href="README.md">English</a> · <a href="README.ja.md">日本語</a> · 简体中文</p>

<p align="center"><img src="docs/images/store-1-cited.jpg" width="820" alt="A paper read in a tab: a citation's reference shown where it is cited, with Add to Library, and the paper's note beside it."></p>

读过的、要引用的论文，都在一个地方，而且始终属于你。每条记录就是你将要引用的 BibTeX，写进论文时无需任何转换；每篇论文都是一个装着普通文件的文件夹，访达、任何 PDF 阅读器和你的备份都能直接使用。

- **让你沉浸在论文里的阅读器。** 指针停在引用、图表或公式上，内容就地显示；被引用的论文一键就能加入文献库。论文在标签页中打开。
- **批注写进 PDF，永久保留。** 浮动工具栏随手高亮、划线。所有批注都写进 PDF 本身，任何 PDF 阅读器都能看到，跟着文件走。
- **双手不离键盘。** ⌘P 直达任何论文或命令。阅读器支持 Vim 按键，笔记可开启 Vim 模式。按下 F，每个按钮都会标上字母，敲一下就能点按。
- **边写边显示的 Markdown 笔记。** 每篇论文旁都有一份笔记，公式边写边渲染，笔记以 Markdown 文件保存在 PDF 旁边。
- **参考文献，自动写好。** 把某个标签下的论文保存为 LaTeX 源文件旁的 `.bib`，之后添加或修正论文，它都会自动更新。
- **引用正式发表版，而不是预印本。** 网上复制来的 BibTeX 常常停留在预印本，或者把会议写错。Capsule Papers 会追溯每篇论文的来源，找到它正式发表的地方。
- **用标签整理，不用文件夹。** 一篇论文可以加任意多个标签，每个标签都能选颜色。把标签固定到边栏，用起来就像文件夹。
- **几秒钟收入新论文。** 粘贴 DOI、arXiv ID、标题或链接即可；在 Safari 或 Chrome 中一键保存，或整体导入 Zotero 文献库（集合会变成标签）。
- **就论文与 AI 对话。** 对话对象就是你平时在用的编程 Agent，比如 Claude Code 或 Codex。
- **`papers` 命令。** 在终端里或让编程 Agent 调用，查找论文、输出 BibTeX，或通过链接、DOI、标题添加论文。
- **精致，且与 Mac 浑然一体。** Liquid Glass 设计，七种颜色或透明可选；专为 Mac 用 Swift 编写，没有使用 Electron。

<p align="center"><img src="docs/images/store-2-marking.jpg" width="400" alt="Highlight and underline from a floating bar."> <img src="docs/images/store-3-keyboard.jpg" width="400" alt="Click with Keyboard: every button gets a letter."></p>

<p align="center"><img src="docs/images/store-4-noting.jpg" width="400" alt="A note in live Markdown with Vim, beside the paper."> <img src="docs/images/store-5-bibtex.jpg" width="400" alt="A paper's record and its BibTeX."></p>

<p align="center"><img src="docs/images/store-6-tagged.jpg" width="400" alt="Coloured tags, one pinned in the sidebar."> <img src="docs/images/store-7-adding.jpg" width="400" alt="Adding papers by DOI, arXiv ID or title."></p>

## 少，是有意为之

Capsule Papers 最初是作为 Zotero 的替代品，从做减法开始的。每减去一样东西，都换回了另一样好处。

| 舍弃的 | 换来的 |
|---|---|
| Windows、Linux 和手机 | 只为 Mac、用 Swift 写成的应用，外观和操作都与 macOS 一致。 |
| Word、Google 文档和数千种引用格式 | 只用 BibTeX。每条记录就是你引用的 BibTeX，写进论文时无需转换。 |
| 数据库 | 每篇论文一个普通文件夹。访达、Git、iCloud 云盘、备份和编程 Agent 都能直接读取文献库。 |
| 只存在于软件里的批注 | 高亮和笔记直接写进 PDF，任何 PDF 阅读器都能看到，并随文件一起走。 |
| 账户和同步服务 | 文献库只是一个文件夹，放在 iCloud 云盘或任何你喜欢的磁盘上都行。 |
| 自带的 AI | 直接用你已经在用、也已经付费的编程 Agent 对话，登录的是它自己的账户。 |

## 系统要求

搭载 Apple 芯片的 Mac，macOS 15（Sequoia）或更高版本。

## 安装

从[最新版本](../../releases/latest)下载 `Capsule-Papers.dmg`，打开后把 Capsule Papers 拖到“应用程序”文件夹。

也可以用 Homebrew 安装：

```sh
brew install --cask kano5266/tap/capsule-papers
```

第一次打开时，Capsule Papers 会问你把文献库放在哪里。要从 Safari 保存论文，请在 Safari 的“设置”›“扩展”中开启 Capsule Papers。

用 Homebrew 安装的话，`papers` 命令可以直接使用；如果是从磁盘映像安装的，请到“设置”›“文献库”的“命令行”中安装。在这里还可以设置 Claude Code、Codex 等 Agent 使用它。

## 你的文献库

文献库是你选定的一个文件夹，可以放在 iCloud 云盘或这台 Mac 上。每篇论文都是 `papers/` 里的一个文件夹：

```
papers/
  vaswani2017/
    vaswani2017.bib        BibTeX 记录，含标签
    vaswani2017.pdf        带有你的高亮和笔记的 PDF
    vaswani2017.orig.pdf   刚添加时的 PDF，开始批注时保留下来
    vaswani2017.md         你的笔记
```

没有任何数据库。即使不用 Capsule Papers，你也能读取、复制或备份文献库。

## 哪些内容会离开你的 Mac

- **查找论文。** 为补全记录，Capsule Papers 会就这篇论文询问 Crossref、arXiv、DBLP、OpenReview、Open Library 和 doi.org，也可能在后台打开出版社的论文页面。如果你在“设置”中填了电子邮件地址，会按 Crossref 和 Unpaywall 的要求发送给它们，Unpaywall 也会用来查找开放获取的 PDF。
- **对话。** 对话运行的是你 Mac 上安装的 Agent，使用它自己的账户登录。你的提问和所问的论文，会发送给该 Agent 的提供方。第一次打开时，Capsule Papers 会问你是否开启对话。
- 除此之外，什么都不发送。没有账户，没有统计分析，也没有我们的服务器。

## 致谢

图中的论文是 Rafailov 等人（NeurIPS 2023）的 [Direct Preference Optimization: Your Language Model is Secretly a Reward Model](https://arxiv.org/abs/2305.18290)，依据 [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) 展示。
