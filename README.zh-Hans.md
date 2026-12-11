<p align="center"><img src="docs/images/icon.png" width="128" alt=""></p>

<h1 align="center">Capsule Papers</h1>

<p align="center"><b>为用 LaTeX 写论文的人打造的文献库。</b><br>Mac 原生应用，论文就是普通文件。</p>

<p align="center"><a href="../../releases/latest"><b>下载</b></a></p>

<p align="center"><a href="README.md">English</a> · <a href="README.ja.md">日本語</a> · 简体中文</p>

<p align="center"><img src="docs/images/library-light.png" width="800" alt="The library: papers listed with their authors, years, venues and tags, the tags in the sidebar, and the chosen paper's record, tags and details on the right."></p>

<p align="center"><img src="docs/images/reading-light.png" width="800" alt="A paper read in a tab: a sentence highlighted, a citation shown under the pointer, and the paper's note with its math beside it."></p>

Capsule Papers 用来存放你读过、要引用的论文。每条记录都是 BibTeX，从这里到你的论文，中间不做任何转换。每篇论文就是一个装着普通文件的文件夹，访达、任何 PDF 阅读器和你的备份都能直接使用。

- **用标签，不用文件夹。** 一篇论文想加几个标签都行。把标签固定到边栏，用起来就像文件夹。
- **每个项目一个 .bib。** 选一个标签，Capsule Papers 就把其中论文的 BibTeX 写进 .tex 旁边的 .bib，论文一有改动就随之更新。
- **找到正式发表的版本。** 从网上复制的 BibTeX，常常引用的还是预印本，或者会议名称不对。Capsule Papers 会到源头逐篇查找，找出论文最终发表在哪里。
- **自带阅读器。** 论文在标签页中打开。指针停在引用、图或公式上就能预览，高亮和笔记直接写进 PDF 本身。
- **每篇论文一份笔记**，用支持公式的 Markdown 来写，作为文件保存在 PDF 旁边。
- **和 Agent 聊论文**，用的就是你平时在用的编程 Agent，比如 Claude Code 或 Codex。
- **`papers` 命令**，在终端里用，也给你的编程 Agent 用：查找论文、输出 BibTeX，或按链接、DOI、标题添加论文。
- **在 Safari 中一键保存**，也能**从 Zotero 导入**，分类会变成标签。
- 用 Swift 为 Mac 编写，不用 Electron。

## 少，是刻意的

Capsule Papers 最初是作为 Zotero 的替代品，从做减法开始的。每去掉一样东西，都换回了一样好处。

| 去掉了 | 换来了 |
|---|---|
| Windows、Linux 和手机 | 只为 Mac 用 Swift 编写，外观和操作都和其他 macOS 应用一致。 |
| Word、Google 文档和成千上万种引用格式 | 只有 BibTeX。每条记录就是你要引用的 BibTeX，到论文里都不做任何转换。 |
| 数据库 | 每篇论文一个装着普通文件的文件夹。访达、Git、iCloud 云盘、你的备份，还有你的编程 Agent，都能直接读取文献库。 |
| 只存在应用里的批注 | 高亮和笔记直接写进 PDF，任何 PDF 阅读器都看得到，跟着文件走。 |
| 账户和同步服务 | 文献库就是一个文件夹，放在 iCloud 云盘或你喜欢的任何磁盘上都可以。 |
| 应用自带的 AI | 直接和你已经在用、已经付费的编程 Agent 对话，登录的还是它自己的账户。 |

## 系统要求

搭载 Apple 芯片的 Mac，macOS 27（Golden Gate）或更高版本。

## 安装

从[最新版本](../../releases/latest)下载 `Capsule-Papers.dmg`，打开后把 Capsule Papers 拖到“应用程序”文件夹。

也可以用 Homebrew 安装：

```sh
brew install --cask kano5266/tap/capsule-papers
```

第一次打开时，Capsule Papers 会问你把文献库放在哪里。要从 Safari 保存论文，请在 Safari 的“设置”>“扩展”中打开 Capsule Papers。

用 Homebrew 安装时，`papers` 命令也会一并装好。如果是从磁盘映像安装的，可以在“设置”›“文献库”的“命令行”中安装它。也可以在这里设置 Claude Code、Codex 等 Agent 来使用它。

## 你的文献库

文献库就是你选定的一个文件夹，放在 iCloud 云盘或这台 Mac 上都可以。每篇论文是 `papers/` 里的一个文件夹：

```
papers/
  vaswani2017/
    vaswani2017.bib        BibTeX 记录，含标签
    vaswani2017.pdf        带有你的高亮和笔记的 PDF
    vaswani2017.orig.pdf   刚添加时的 PDF，开始批注时保留下来
    vaswani2017.md         你的笔记
```

没有任何数据库。即使没有 Capsule Papers，你也能读取、复制或备份文献库。

## 哪些内容会离开你的 Mac

- **查找论文。** 为了补全记录，Capsule Papers 会就这篇论文向 Crossref、arXiv、DBLP、OpenReview、Open Library 和 doi.org 查询，也可能在后台打开出版社的论文页面。如果你在“设置”中填写了电子邮件地址，它会按照 Crossref 和 Unpaywall 的要求发给它们，Unpaywall 还会用来查找开放获取的 PDF。
- **对话。** 对话运行的是你 Mac 上安装的 Agent，登录的是它自己的账户。你的提问和所问的论文，会发送给该 Agent 的提供方。第一次打开时，Capsule Papers 会问你是否开启对话。
- 除此之外，什么都不发送。没有账户，没有统计分析，也没有我们自己的服务器。

## 致谢

截图中的论文是 Rafailov 等人（NeurIPS 2023）的 [Direct Preference Optimization: Your Language Model is Secretly a Reward Model](https://arxiv.org/abs/2305.18290)，依照 [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/deed.zh-hans) 许可使用。
