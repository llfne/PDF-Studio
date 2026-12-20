<div align="center">
  <img src="docs/icon.png" width="96" alt="">
  <h1>PDF Studio</h1>
  <p><strong>拖动四边，给讲义留出笔记空间。</strong></p>
  <p>Apple Silicon　·　macOS 13+　·　本机处理　·　无需账户</p>
  <p>
    <a href="https://github.com/llfne/PDF-Studio/releases/download/v1.6.0/PDF-Studio-1.6.0-arm64.dmg"><strong>↓ 下载 1.6.0 DMG 测试版</strong></a>　　<a href="https://llfne.github.io/PDF-Studio/">在线试纸</a>　　<a href="GUIDE.md">使用指南</a>　　<a href="https://github.com/llfne/PDF-Studio/releases/tag/v1.6.0">发布说明</a>
  </p>
</div>

![PDF Studio 页面设计，示例讲义右侧增加 80 mm 棉纸方格栏](docs/workspace.png)

## 把一页讲义变成笔记本

1. **导入**　把 PDF 或图片拖进窗口，或按 ⌘O。也可以直接打开内置的《山海手记》。
2. **选纸**　在「编辑」里直接拖动四边，或输入边距。点「笔记纸」挑选 13 种纸样、14 种材质，可为四个方向分别设计。
3. **导出**　在底栏比较原始和最终尺寸，切到「对比」拖动分界线，按 ⌘E 保存副本。扩边只在新增区域画纸样，原稿中的文字和矢量图继续保留。

[打开原稿 · 210 × 297 mm](docs/original.pdf)　→　[下载方格纸样本 · 290 × 297 mm](docs/notebook.pdf)

## 一个窗口，接着做下一步

按 ⌘, 调整设置。按 ⇧⌘T 打开工具箱，可以直接搜索、收藏工具和查阅离线帮助。每一步先看对比预览，选择「应用到工作副本」继续加工，最后再导出。侧栏可撤销及重做。⌘F 搜索当前文稿。

| 想完成的事 | 工作方式 |
| --- | --- |
| 整理讲义 | 拖动页卡排序，复制、旋转或插入空白页。按文件合并，按章节拆分，也能使用小册子、讲义笔记或自定义拼版。 |
| 处理扫描书 | 双页切分、自动转正、纠偏、裁边。检查空白页和重复页，再用本机 OCR 添加可校对的文字层。 |
| 阅读和批注 | 连续或双页阅读。用高亮、文字、画笔和手写签名标记内容，可保留批注或扁平化。 |
| 批量交付 | 保存处理步骤，在多份文稿上依次执行。另有水印、页眉页脚、页码和目标大小压缩。 |
| 保护副本 | 检查常见隐私入口，设置打开和权限密码。需要涂销时先核对选区，再导出图像副本。 |
| 深入编辑 | 书签、链接、图片提取、字体嵌入、PDF 结构探查，以及 PDFPatcher 信息、目录与 OCR 数据交换。 |

<details>
<summary>查看页面整理、批注和批量工作流界面</summary>

![页面整理](docs/pages.png)
![阅读与批注](docs/markup.png)
![页面拼版](docs/imposition.png)
![批量工作流](docs/workflows.png)
![首选项](docs/settings.png)

</details>

## 安装与限制

下载并打开 **DMG**，把 **PDF Studio.app** 拖到右侧「应用程序」，推出磁盘映像后从「应用程序」启动。运行时无需安装 Xcode、Python 或 Homebrew。当前只提供 Apple 芯片版本。

> [!IMPORTANT]
> 本版为本地签名的测试版，未经过 Apple 公证，macOS 可能阻止首次打开。最低部署目标为 macOS 13，尚未在 macOS 13 实机验证。

裁切、切分和普通黑色批注不能抹除隐私。**涂销会把整份 PDF 重建为图像**，原有文字层、链接、表单及批注不会保留。请另存并逐页检查。手写签名是图形，修改已签名文件可能使数字签名失效。

## 从源码验证与构建

在装有完整 Xcode 的 Apple 芯片 Mac 上，先按[构建与测试说明](GUIDE.md#构建和测试)准备 Python 测试依赖，然后运行以下命令。

```sh
git clone https://github.com/llfne/PDF-Studio.git
cd PDF-Studio
bash Tests/test.sh
```

回归通过后，使用 `bash build.sh --package-only` 封装已测的本地构建，再运行 `bash Tests/standalone.sh` 验证生成的 DMG。封装工具 dmgbuild 仅在构建机上使用，安装方法见指南。

[1.6.0 验证记录](Tests/source-1.6.0.txt)　·　[兼容性与发布审查](RELEASE_REVIEW.md)　·　[第三方组件](Vendor/README.md)　·　[许可文件](Resources/Licenses)　·　[反馈问题](https://github.com/llfne/PDF-Studio/issues)

This software is based in part on the work of the Independent JPEG Group.
