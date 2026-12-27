<p align="center">
  <a href="https://llfne.github.io/PDF-Studio/"><img src="docs/cover.png" width="100%" alt="PDF Studio · 在 Mac 上给讲义扩边、整理 PDF，或用 MCP 交给智能体处理"></a>
</p>

<p align="center">
  <a href="https://github.com/llfne/PDF-Studio/releases/download/v1.8.0/PDF-Studio-1.8.0-arm64.dmg"><strong>↓ 下载 1.8.0 · DMG · 24.4 MB</strong></a>　 · 　<a href="https://llfne.github.io/PDF-Studio/">项目主页</a>　 · 　<a href="#接入-mcp">接入 MCP</a>　 · 　<a href="GUIDE.md">使用指南</a>　 · 　<a href="https://github.com/llfne/PDF-Studio/releases/tag/v1.8.0">更新日志</a>
</p>
<p align="center">Apple 芯片 Mac　 · 　macOS 13 起　 · 　本机处理　 · 　无需注册</p>

## 在讲义旁留出一栏笔记

在 PDF Studio 里把 A4 讲义的右边向外拖 80 毫米，选上方格纸。原稿不缩放，文字和矢量图仍然保留，右侧多出一栏可以写字的空间。

**[看原稿 · 210 × 297 mm](docs/original.pdf)　→　[看加宽后的 PDF · 290 × 297 mm](docs/notebook.pdf)**

1. **安装**　打开 [DMG](https://github.com/llfne/PDF-Studio/releases/download/v1.8.0/PDF-Studio-1.8.0-arm64.dmg)，把 PDF Studio 拖进「应用程序」，推出磁盘映像后启动。无需另装 Python、Xcode 或 Homebrew。
2. **试用**　选择「帮助 → 打开示例文档」，在「编辑」里拖动四边，或输入边距。在「笔记纸」里挑选 13 种纸样、14 种材质，还可以给四个方向分别选纸。
3. **另存**　切到「对比」查看效果，按 ⌘E 导出新 PDF。

> [!NOTE]
> 1.8.0 为本地签名的测试版，未经 Apple 公证，首次启动可能被系统拦截。最低部署目标为 macOS 13，尚未在该版本实机测试。[下载 SHA-256 校验文件](https://github.com/llfne/PDF-Studio/releases/download/v1.8.0/SHA256SUMS-1.8.0.txt) · [校验方法](GUIDE.md#安装与校验)

### 把 Word、PPT 和 PDF 放在一起

将 DOC、DOCX、PPT、PPTX 和 PDF 一起拖入窗口。Word 和幻灯片会在本机转成 PDF，接着就能调整边距、批注或合并。原文件保持不变。

首次转换时按提示安装独立的 LibreOffice 组件，已安装官方 LibreOffice 可直接使用。组件不随 DMG 分发。缺少原字体或版式复杂时，换行、分页、图表和公式可能有差异，导出前请检查预览。[Office 安装与排版说明 →](GUIDE.md#导入-word-和-ppt)

## 接入 MCP

PDF Studio 内置 **14 个 MCP 工具**。支持本机 stdio 的智能体客户端可以直接启动服务，读取文稿、预览页面、执行 OCR、添加页码、撤销修改和导出副本。

### 1　注册服务

**Codex CLI** 用户可在终端注册服务。已注册过的用户只需运行第二行检查配置。

```sh
codex mcp add pdf_studio -- "/Applications/PDF Studio.app/Contents/MacOS/PDFStudio" --mcp
codex mcp get pdf_studio
```

**其他客户端** 可用「智能体 → 复制 MCP 客户端配置」获取实际安装路径。如果客户端使用 `mcpServers` 格式，把 `pdf_studio` 这一项合并到已有配置中，保留其他服务。默认安装路径对应的配置如下。

```json
{
  "mcpServers": {
    "pdf_studio": {
      "command": "/Applications/PDF Studio.app/Contents/MacOS/PDFStudio",
      "args": ["--mcp"]
    }
  }
}
```

重新加载客户端，开一个新会话，请智能体「调用 `pdf_workspace`，告诉我当前工作区和文稿列表」。新连接会返回 `workspace: "private"` 和空的 `documents` 列表。看到这个结果就可以开始了。

### 2　用内置示例试一次

默认使用**独立工作区**，不必打开 PDF Studio 窗口。安装在「应用程序」后，可以直接把这句话发给智能体。

> 用 PDF Studio 导入 `/Applications/PDF Studio.app/Contents/Resources/山海手记.pdf`。给每页右边加 80 毫米方格纸，格距 6 毫米。先展示第一页预览和成品尺寸，等我确认再导出。

第一页应从 210 × 297 mm 变为 **290 × 297 mm**。确认后，提供现有目录下的新文件绝对路径，例如 `/Users/你的用户名/Downloads/山海手记-笔记版.pdf`。请替换用户名。已有文件不会被覆盖，连接结束前记得导出。

### 3　连接正在编辑的窗口

在 PDF Studio 里用「帮助 → 打开示例文档」打开《山海手记》，选择 **「智能体 → 开启 MCP 窗口控制…」** 并确认。再让智能体在窗口里定位一页。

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
| 无法导入 Word 或 PPT | 在「帮助 → Office 转换组件…」安装组件，再检查 `pdf_workspace` 中的 `officeInstalled`。MCP 不会自动下载。 |
| PDF 要求密码 | 在应用窗口中手动解锁，再连接窗口。无需把密码发给智能体。 |
| 保存失败 | 输出需使用现有目录中尚未占用的 `.pdf` 绝对路径。检查目录写入权限。 |

</details>

[查看全部 14 个工具、参数与调用示例 →](GUIDE.md#智能体与-mcp)

## 继续处理文稿

按 ⇧⌘T 打开工具箱。可以把结果应用到工作副本，接着处理下一步，最后再导出。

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

在装有完整 Xcode 的 Apple 芯片 Mac 上，先按[构建和测试指南](GUIDE.md#构建和测试)准备测试依赖。以下命令构建 1.8.0 并运行回归测试。

```sh
git clone --branch v1.8.0 https://github.com/llfne/PDF-Studio.git
cd PDF-Studio
bash Tests/test.sh
```

通过后运行 `bash build.sh --package-only` 封装已测的程序，用 `bash Tests/standalone.sh` 复测 DMG。开发时可选用[本机自动安装](GUIDE.md#封装后自动安装到本机)。

[1.8.0 验证记录](Tests/source-1.8.0.txt)　·　[发布审查](RELEASE_REVIEW.md)　·　[第三方组件](Vendor/README.md)　·　[许可文件](Resources/Licenses)　·　[反馈问题](https://github.com/llfne/PDF-Studio/issues)

This software is based in part on the work of the Independent JPEG Group.
