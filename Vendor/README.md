# PDF Studio 1.2.0 依赖记录

常规构建直接使用本目录和 Resources 中的已固定组件，应用启动和使用无需获取依赖。运行 bash build.sh 时对媒体动态库、内置字体运行时、映射表和 JBIG2 源文件核对 SHA-256。许可随应用存放在 Contents/Resources/Licenses。

| 组件 | 来源与用途 |
|---|---|
| [qpdf](https://github.com/qpdf/qpdf) 12.4.3、IJG JPEG 9f | 静态库及头文件。更新方法见 rebuild.sh |
| [PDFium](https://github.com/bblanchon/pdfium-binaries) 7999 | pypdfium2 5.13.0 的 macOS arm64 构建。用于图像提取与黑白图像校验 |
| libtiff、libjpeg-turbo、liblzma、zlib-ng | Pillow 13.0.0 的 macOS arm64 动态库。用于 G4 编码和配套依赖 |
| [jbig2enc](https://github.com/agl/jbig2enc) 0.30 | 仅编译 jbig2arith.cc 与对应头文件。归档 SHA-256 为 `4468442f666edc2cc4d38b11cde2123071a94edc3b403ebe60eb20ea3b2cc67b` |
| [CPython](https://github.com/python/cpython) 3.12.16 | 来自构建机的 arm64 Python 发行包。FontRuntime 含头文件、解释器库及所需扩展，Resources/stdlib.zip 提供标准库代码 |
| [FontTools](https://github.com/fonttools/fonttools) 4.63.0 | 纯 Python wheel 的 SHA-256 为 `445af2eab030a16b9171ea8bdda7ebf7d96bda2df88ee182a464252f6e05e20d`。FontTools.zip 配合 Engine/FontPlan.py 使用 |
| [pdfminer.six](https://github.com/pdfminer/pdfminer.six) 20251230 | 使用 Adobe CMap、字形名称和编码表。Resources/Maps/names.json 由 glyphlist.glyphname2unicode 与 encodingdb.EncodingDB.encodings 生成 |

prepare-media.sh 用于从已经审核的站点包目录复制媒体依赖和 CMap。更新时需另行核对 names.json、许可和版本，检查架构及最低系统标记，并重新计算 Fonts.sha256。此脚本不安装或升级 Python。静态库、动态库和映射表更新后需重跑完整回归及 ZIP 隔离检查。
