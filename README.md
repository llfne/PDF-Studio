<div align="center">
  <img src="docs/icon.png" width="104" alt="">
  <h1>PDF Studio</h1>
  <p><strong>给讲义留一栏笔记，给扫描件裁掉黑边。</strong></p>
  <p>macOS 13+　·　Apple Silicon　·　全程本机处理</p>
  <p>
    <a href="https://github.com/llfne/PDF-Studio/releases/download/v1.2.0/PDF-Studio-1.2.0-arm64.zip"><strong>↓ 下载 Mac 版 · 20.05 MiB</strong></a>　　<a href="https://llfne.github.io/PDF-Studio/">交互演示</a>　　<a href="GUIDE.md">使用指南</a>　　<a href="https://github.com/llfne/PDF-Studio/releases/tag/v1.2.0">版本说明</a>
  </p>
</div>

![在 PDF Studio 中给《山海手记》右侧加宽 70 mm。蓝色区域为新增的笔记栏，成品尺寸为 280 × 297 mm。](docs/workspace.png)

<div align="center">
  <a href="docs/original.pdf">查看原稿 · 210 × 297 mm</a>　→　<a href="docs/stillwater-70mm.pdf">查看成品 · 280 × 297 mm</a>
</div>

## 一页讲义，两种留白

右侧填入 `70`，每页都会多出一栏 70 mm 的空白。碰到横竖混排的课件，切换到「相对 · 倍数」，填入 `0.5`，每页就会按自己的宽度多出一半空间。

1. **导入**　按 ⌘O 选择 PDF 或图片，也可以拖入多份文稿。
2. **修改**　四边可独立设置。正数扩展，负数裁切。预览里蓝色是新增区域，红色是裁去区域。常用组合可以存为预设。
3. **导出**　按 ⌘E 另存副本。预览辅助线不会出现在文件里，原有文字仍可搜索，矢量图保持清晰。

## 用 ⌘⇧T 打开文稿工具箱

| 想做的事 | 可以这样操作 |
| --- | --- |
| 整理一学期的课件 | 批量统一页面大小，按顺序合并，添加上级书签，或按章节拆分。 |
| 把扫描书变成可搜索的 PDF | 先纠偏，再用本机 OCR 添加文字层。黑白扫描图可比较 JBIG2、CCITT G4 和 Flate 无损压缩结果。 |
| 提取文章里的插图 | 导出透明 PNG，过滤小图并去重，或保留独立 JPEG、JPEG 2000 的原始编码。 |
| 修复换电脑后缺字的文档 | 选择有授权的 TTF、OTF、TTC 或 OTC，嵌入字形子集。部分缺少映射的中文可恢复。 |
| 延续 PDFPatcher 的工作 | 导入信息 XML、简易书签 TXT 或 OCR XML，编辑多级目录、页码、链接和阅读设置。 |

## 安装与兼容性

仅适用于 Apple 芯片 Mac。解压后把整个 **PDF Studio.app** 放进「应用程序」。运行所需的 Python 和字体处理组件已打包，无需安装 Homebrew、Xcode 或命令行工具。

> [!IMPORTANT]
> v1.2.0 是本地签名的测试版，尚未经过 Apple 公证。macOS 可能阻止首次打开。最低部署目标为 macOS 13，尚未在该系统实机上完成验证。

扩边与裁切直接修改 PDF 的 MediaBox、CropBox 和必要的裁剪指令。原有内容流保留，页面不会转成一张图片。**裁切不能用来抹除隐私信息。** 修改带签名的文档可能使原签名失效。更多限制见[兼容性与发布审查](RELEASE_REVIEW.md)。

## 从源码构建

在装有完整 Xcode 的 Apple 芯片 Mac 上运行以下命令。常规构建不需要联网下载依赖。

```sh
git clone https://github.com/llfne/PDF-Studio.git
cd PDF-Studio
bash build.sh
bash Tests/standalone.sh
```

构建产物位于 `dist/`。完整测试所需依赖及验证方式见[构建和测试](GUIDE.md#构建和测试)。

[测试记录](Tests/last-run.txt)　·　[第三方组件](Vendor/README.md)　·　[许可文件](Resources/Licenses)　·　[反馈问题](https://github.com/llfne/PDF-Studio/issues)

This software is based in part on the work of the Independent JPEG Group.
