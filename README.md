<p align="center">
  <a href="https://llfne.github.io/PDF-Studio/"><img src="docs/cover.png" width="100%" alt="页边屿 MarginIsle 2.1 · 在 Mac、iPad 和 iPhone 上整理讲义，给 PDF 留出手写空间"></a>
</p>

<p align="center">
  <a href="https://llfne.github.io/PDF-Studio/?device=mac"><b>Mac</b></a>　·　<a href="https://llfne.github.io/PDF-Studio/?device=ipad"><b>iPad</b></a>　·　<a href="https://llfne.github.io/PDF-Studio/?device=iphone"><b>iPhone</b></a>　·　<a href="https://llfne.github.io/PDF-Studio/#paper">试用纸样</a>　·　<a href="#接入-mcp">接入 MCP</a>　·　<a href="GUIDE.md">使用指南</a>
</p>

# 页边屿 MarginIsle 2.1.0

给 PDF 留出一栏，边读边写。把 Word、PPT 和扫描件合成讲义，在原页旁加一栏方格纸，也可以插入整张笔记纸。文稿在本机处理，无需注册或另装插件。

**[看原稿 · 210 × 297 mm](docs/original.pdf)　→　[看笔记版 · 290 × 297 mm](docs/notebook.pdf)**

## 选择你的版本

| 设备 | 下载 2.1.0 | 系统要求 | 安装方式 |
| --- | --- | --- | --- |
| Mac | [DMG · 350.4 MB](https://github.com/llfne/PDF-Studio/releases/download/v2.1.0/MarginIsle-2.1.0-arm64.dmg) | Apple 芯片 · macOS 13+ | [拖入「应用程序」](GUIDE.md#在-mac-上安装)，本地签名，未经 Apple 公证 |
| iPad | [未签名 IPA · 3.23 MB](https://github.com/llfne/PDF-Studio/releases/download/v2.1.0/MarginIsle-2.1.0-iOS-unsigned.ipa) | iPadOS 16+ | [自行签名或用 Xcode 运行](GUIDE.md#在-iphone-和-ipad-上安装) |
| iPhone | [未签名 IPA · 3.23 MB](https://github.com/llfne/PDF-Studio/releases/download/v2.1.0/MarginIsle-2.1.0-iOS-unsigned.ipa) | iOS 16+ | [自行签名或用 Xcode 运行](GUIDE.md#在-iphone-和-ipad-上安装) |

> [!IMPORTANT]
> Mac 首次启动可能被系统拦截。iPhone 和 iPad 使用同一个未签名 IPA，下载后不能直接安装。系统版本为最低部署目标，移动端验证使用 iOS 27.3 模拟器，尚未验证真机或 iOS 16。由 PDF Studio 升级时先备份重要文稿，保留原应用标识。Mac 使用 MCP 的用户请[更新应用路径](#接入-mcp)。

[2.1 发布说明](https://github.com/llfne/PDF-Studio/releases/tag/v2.1.0) · [版本记录](https://github.com/llfne/PDF-Studio/releases) · [SHA-256 清单](https://github.com/llfne/PDF-Studio/releases/download/v2.1.0/SHA256SUMS-2.1.0.txt) · [校验方法](GUIDE.md#安装与校验) · [验证范围](RELEASE_REVIEW.md)

## 手机和平板上的新功能

- **新建笔记**　从空白、横线或方格开始，也能在现有讲义中插入笔记纸。13 种纸样与 14 种纸张可组合，四边可分别设计，常用设置可保存为预设。
- **阅读长文稿**　资料库支持搜索、置顶和重命名。单页、双页和连续滚动可以切换。搜索正文或书签，直接跳到匹配页。
- **整理扫描件**　添加中英文 OCR 文字层，压缩图片、转灰度、加水印和页码。选 2、4、6、9 合 1 或小册子，预览后可以继续编辑副本。
- **交付副本**　按书签、来源或固定页数拆分，导出 PDF 或逐页 PNG。可为输出 PDF 设置密码与权限，或用隐私涂销生成整份图片版副本。

[移动端帮助](https://llfne.github.io/PDF-Studio/support.html) · [隐私政策](https://llfne.github.io/PDF-Studio/privacy.html) · [纸样在线体验](https://llfne.github.io/PDF-Studio/#paper)

## 大型 PDF 实测

用含 **1,080 页独立扫描图像、共 10.81 GB** 的测试文稿，在 Mac、iPhone 模拟器和 iPad 模拟器上走通导入、搜索、预览、扩边、导出与重新打开。移动端另测了旋转、调序、取消后重试、双拼和 ZIP64 拆分。普通扩边导出后，按各自的页序逐页比对了三份成品的图像摘要、文字和尺寸。

大型文件请先下载到本机，为项目副本、处理过程和成品预留空间。上述结果只覆盖测试样本。不同设备内存、单页分辨率、文件结构和阅读器都可能影响结果。[操作建议](GUIDE.md#处理大型-pdf) · [复现测试](Mobile/Stress/README.md)

## 在讲义旁留出一栏笔记

<p align="center">
  <img src="docs/ipad.png" width="68%" alt="iPad 上的讲义、缩略图和页面设计面板">
  <img src="docs/iphone.png" width="24%" alt="iPhone 上的 页边屿">
</p>

1. **打开讲义**　导入 PDF、图片或 Office 文件。也可打开内置示例《山海手记》。Mac 的入口在「帮助 → 打开示例文档」。
2. **留出边栏**　右侧填 80，纸样选「方格」，间距设为 6 毫米。双面打印可打开偶数页镜像，让笔记栏落在书的外侧。手机和平板的示例已预设好这组参数。
3. **批注和分享**　先核对成品尺寸，再进入「手写」。移动端可导出全部、当前页或所选页。在 Mac 上按 ⌘E 另存。跨设备传递请分享导出的 PDF，项目不会自动同步。

只想截取一页发给同学？Mac 按 **⇧⌘C**，手机和平板点「更多 → 复制本页图片」，就能把带留白和批注的成品页粘贴到聊天或笔记中。

[查看移动端操作和手写限制 →](GUIDE.md#在手机和平板上做笔记)

### 把 Word、PPT 和 PDF 放在一起

| 平台 | 可导入的格式 | 转换方式 |
| --- | --- | --- |
| Mac | DOC、DOCX、PPT、PPTX | 内置 LibreOffice 26.8.4，安装完成后即可离线转换。 |
| iPhone、iPad | DOCX、PPTX | 内置离线转换，导入后直接进入 PDF 工作区。旧版 DOC、PPT 请先在 Mac 转换。 |

转换在本机进行，原文件保持不变。移动端可处理常用段落、图片、表格和幻灯片，部分复杂对象会阻止导入。缺少原字体时，换行、分页和图形位置可能改变。对版面有严格要求时，请在 Word 或 PowerPoint 中先导出 PDF。[Office 排版与限制 →](GUIDE.md#导入-word-和-ppt)

## 接入 MCP

Mac 版内置 **14 个 MCP 工具**。iPhone 和 iPad 版不提供 MCP 服务。支持本机 stdio 的智能体客户端可以直接启动服务，读取文稿、预览页面、执行 OCR、添加页码、撤销修改和导出副本。

### 1　注册服务

**Codex CLI** 用户可在终端注册服务。已有 `pdf_studio` 配置时，先用第二行检查。若还指向旧版 `PDF Studio.app`，把 `command` 改成下方路径，保留 `--mcp` 并重启客户端。

```sh
codex mcp add pdf_studio -- "/Applications/页边屿.app/Contents/MacOS/PDFStudio" --mcp
codex mcp get pdf_studio
```

**其他客户端** 可用「智能体 → 复制 MCP 客户端配置」获取实际安装路径。如果客户端使用 `mcpServers` 格式，把 `pdf_studio` 这一项合并到已有配置中，保留其他服务。默认安装路径对应的配置如下。

```json
{
  "mcpServers": {
    "pdf_studio": {
      "command": "/Applications/页边屿.app/Contents/MacOS/PDFStudio",
      "args": ["--mcp"]
    }
  }
}
```

重新加载客户端，开一个新会话，请智能体「调用 `pdf_workspace`，告诉我当前工作区和文稿列表」。新连接会返回 `workspace: "private"` 和空的 `documents` 列表。看到这个结果就可以开始了。

### 2　用内置示例试一次

默认使用**独立工作区**，不必打开 页边屿 窗口。安装在「应用程序」后，可以直接把这句话发给智能体。

> 用 页边屿 导入 `/Applications/页边屿.app/Contents/Resources/山海手记.pdf`。给每页右边加 80 毫米方格纸，格距 6 毫米。先展示第一页预览和成品尺寸，等我确认再导出。

第一页应从 210 × 297 mm 变为 **290 × 297 mm**。确认后，提供现有目录下的新文件绝对路径，例如 `/Users/你的用户名/Downloads/山海手记-笔记版.pdf`。请替换用户名。已有文件不会被覆盖，连接结束前记得导出。

### 3　一次处理一组课件

在 Mac 上把下面的路径换成真实文件路径，发给智能体。

> 用 `pdf_import` 的 `paths` 按顺序导入 `/Users/你的用户名/Downloads/讲义.docx` 和 `/Users/你的用户名/Downloads/课件.pptx`。把返回的 `documentIds` 传给 `pdf_set_margins`，统一加上 60 毫米右侧方格纸。各预览第一页，列出页数和尺寸。等我确认后，用相同顺序的 `documentIds` 调用 `pdf_export`，合并到下载目录下的新文件「课堂笔记.pdf」。

批量导入中任何一份失败时，整批都不会加入工作区。批量设置边距可以一步撤销。[参数和完整示例 →](GUIDE.md#一次导入并合并多份文稿)

### 4　连接正在编辑的窗口

在 页边屿 里用「帮助 → 打开示例文档」打开《山海手记》，选择 **「智能体 → 开启 MCP 窗口控制…」** 并确认。再让智能体在窗口里定位一页。

> 调用 `pdf_connect_window`，参数用 `{"workspace":"window"}`。在当前文稿里搜索「Headlands」，跳到第一处匹配并显示预览。

窗口应跳到第 2 页。点顶部「关闭控制」或退出应用即可撤销授权。再次开启需要重新连接。传入 `{"workspace":"private"}` 可以让当前客户端切回独立工作区，窗口仍保持共享。

> [!IMPORTANT]
> 请只连接可信客户端。MCP 服务不监听网络端口，但能按路径读取进程有权访问的文稿。开启窗口控制期间，同一 macOS 用户下的其他本机程序也可连接。客户端可能将文件路径、文字和页面预览发送给模型。

<details>
<summary><strong>排查连接、文稿导入和导出问题</strong></summary>

| 遇到的情况 | 怎么处理 |
| --- | --- |
| 找不到 `pdf_studio` 或工具 | 核对版本、应用路径和 `--mcp` 参数。移动过应用时，从「智能体」菜单重新复制配置，更新客户端后重连。 |
| 窗口里有文稿，智能体看到空列表 | 先检查 `pdf_workspace`。若返回 `private`，请开启窗口控制并用 `pdf_connect_window` 连接 `window`。 |
| 无法导入 Word 或 PPT | 检查 `pdf_workspace` 中的 `officeInstalled`。若为 `false`，请从 DMG 重新安装完整应用。 |
| PDF 要求密码 | 在应用窗口中手动解锁，再连接窗口。无需把密码发给智能体。 |
| 保存失败 | 输出需使用现有目录中尚未占用的 `.pdf` 绝对路径。检查目录写入权限。 |

</details>

[查看全部 14 个工具、参数与调用示例 →](GUIDE.md#智能体与-mcp)

## Mac 工具箱

在 Mac 上按 ⇧⌘T 打开工具箱。可以把结果应用到工作副本，接着处理下一步，最后再导出。

| 要做的事 | 在应用里可以这样做 |
| --- | --- |
| 整理课件 | 拖动页卡排序、旋转和复制，合并多份文稿，按书签拆章，或排成小册子。 |
| 阅读和批注 | 连续或双页阅读，搜索文字，添加高亮、文字、画笔和手写签名。 |
| 处理扫描书 | 切分双页、自动转正、纠偏、裁边，检查空白页和重复页，再用本机 OCR 添加文字层。 |
| 批量交付 | 保存常用处理步骤，为多份文稿加水印、页眉页脚、页码或压缩体积。 |
| 检查隐私 | 检查元数据、附件和表单，设置密码与权限，另存涂销副本。 |
| 深入编辑 | 编辑书签和链接、提取图片、嵌入字体，或与 PDFPatcher 交换目录和 OCR 数据。 |

<details>
<summary><strong>查看工作区与工具截图</strong></summary>

![在工作区给讲义增加方格笔记栏](docs/workspace.png)
![调整页序](docs/pages.png)
![阅读与批注](docs/markup.png)
![页面拼版](docs/imposition.png)
![批量工作流](docs/workflows.png)
![首选项](docs/settings.png)

</details>

裁切和黑色批注仍可能保留原文。**涂销会把整份 PDF 重建为图像**，原有文字层、链接、表单及批注不会保留。请另存并逐页核对。手写签名是图形，修改已签名的文稿可能使数字签名失效。

## 从源码构建

```sh
git clone --branch v2.1.0 https://github.com/llfne/PDF-Studio.git
cd PDF-Studio
```

- **iPhone 和 iPad**　运行 `open "Mobile/PDF Studio.xcodeproj"`，选择 `PDF Studio` 方案和模拟器，按 ⌘R。运行到真机需配置签名。用 `bash Mobile/package.sh` 构建并校验通用未签名 IPA。
- **Mac**　按[构建和测试指南](GUIDE.md#构建和测试)准备依赖，运行 `bash Tests/test.sh`。通过后运行 `bash build.sh --package-only` 封装，再用 `bash Tests/standalone.sh` 复测 DMG。

[发布审查](RELEASE_REVIEW.md) · [Mac 第三方组件](Vendor/README.md) · [许可文件](Resources/Licenses) · [移动端 ZIPFoundation 许可](Mobile/Studio/ZIPFoundation-LICENSE.txt) · [移动端 qpdf 与 JPEG 许可](Mobile/Studio/PDFCore-LICENSE.txt) · [重建静态库](Mobile/Vendor/PDFCore/README.md) · [反馈问题](https://github.com/llfne/PDF-Studio/issues) · [在 GitHub 点个 🌟](https://github.com/llfne/PDF-Studio)

Mac 版随附的 LibreOffice 26.8.4.1 保留上游许可和签名。[对应版本源码](https://download.documentfoundation.org/libreoffice/src/26.8.4/) · [源代码标签](https://git.libreoffice.org/core/+/refs/tags/libreoffice-26.8.4.1)

This software is based in part on the work of the Independent JPEG Group.
