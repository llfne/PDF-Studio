# 大型 PDF 回归测试

这些测试按需运行。普通测试没有输入时跳过，不随 App 分发样本。生成器把仓库自带的《山海手记》渲染成 1,080 张不同的 1536 × 2172 RGB 扫描图，在每一页写入可搜索的序号。图像实际占用文件空间，没有用稀疏空洞或附件凑体积。

2.1 的输入共 10,809,828,339 字节，超过 10 GiB。每页的图像内容、页序和尺寸均用独立程序复核。[发布记录与测量边界](../../Tests/source-2.1.0.txt)

## 生成输入

从仓库根目录运行。需要 Apple 芯片 Mac、完整 Xcode、可用的 iOS 模拟器和 Python 3。单台模拟器串行测建议预留至少 50 GB，扩展测试或多台并行请多留空间。建议使用专门的测试模拟器。生成器不会覆盖同名文件。

```sh
python3 -m venv build/stress-env
source build/stress-env/bin/activate
python -m pip install numpy Pillow pypdf pypdfium2
python Mobile/Stress/make_scans.py
xcrun simctl list devices available
```

生成器只用 PDFium 渲染小型原稿。大型输入及成品使用 pypdf 严格模式，从可定位的文件句柄读取。测试中 pypdfium2 5.13.0 在读取这个超大输入的后段时出现过载页失败。不同阅读器对大偏移量的支持可能不同。

## iPhone 和 iPad

对两台设备分别运行。把 `模拟器UDID` 换成对应标识符，先启动该模拟器。运行前请检查目标目录中没有自己的同名文件。

```sh
device='模拟器UDID'
bundle=app.llfne.pdfstudio.mobile
project='Mobile/PDF Studio.xcodeproj'
derived="$PWD/build/StressXcode"
dest="platform=iOS Simulator,id=$device"
xcodebuild -project "$project" -scheme 'PDF Studio' -derivedDataPath "$derived" \
  -destination "$dest" build-for-testing
xcrun simctl install "$device" "$derived/Build/Products/Debug-iphonesimulator/PDFStudioMobile.app"
docs="$(xcrun simctl get_app_container "$device" "$bundle" data)/Documents"
cp -cn build/large21/scans.pdf "$docs/Stress-10GiB.pdf"
```

同一 APFS 卷可用 `cp -c` 克隆。跨卷可用 `cp -n` 完整复制。若还要验证非克隆复制、整本双拼、水印、页码和 ZIP64，运行测试前执行 `touch "$docs/Stress-extended"`。扩展测试一次会累计写入超过 40 GB 数据，退出测试时移除自身的中间文件。

```sh
xcodebuild -project "$project" -scheme 'PDF Studio' -derivedDataPath "$derived" \
  -destination "$dest" -parallel-testing-enabled NO test-without-building \
  -only-testing:EngineTests/LargeWorkflowTests
```

常规大文件流程包括导入、预览、搜索最后一页、右边加 60 毫米方格、书签、旋转、调序、撤销和重做、保存重开、写入中取消、重新导出和回读。输出名见日志 `LARGE file` 行。用日志中的文件名替换下面的名称，再独立核对所有页面。

```sh
python Mobile/Stress/verify.py build/large21/scans.pdf "$docs/Stress-output-在此填入编号.pdf"
```

校验器逐页读取图像流计算 SHA-256，检查页码文字、旋转后的尺寸和新顺序，同时检查文件尾交叉引用流的偏移宽度。它只适用于这里规定的输入与处理步骤。多份移动端成品可依次作为位置参数传入。

## 大文稿界面测试

在已放入上述样本的测试模拟器上执行。下列脚本会创建一个新的置顶文稿。请确保 `Mobile/UITests/LargeReaderFlow.swift` 原先不存在，以免覆盖自己的测试。

```sh
python Mobile/Stress/seed_reader.py "$device"
cp -n Mobile/Stress/LargeReaderFlow.swift Mobile/UITests/
xcodebuild -project "$project" -scheme 'PDF Studio' -derivedDataPath "$derived" \
  -destination "$dest" -parallel-testing-enabled NO test \
  -only-testing:StudioUITests/LargeReaderFlow
```

测试打开置顶文稿，搜索并跳到末页，双页翻页、缩放、切回连续滚动，取消整份高级导出，再将单页送到分享面板。测完移除刚复制的测试源文件，在资料库删除以 `Stress Reader 1080` 命名的测试项目。用 simctl 重新获取容器路径，清理本次生成的 `Stress-10GiB.pdf`、`Stress-extended` 和日志中对应的输出。最后清理生成目录内的输入样本。请保留自己的文稿。

## Mac 与 MCP

```sh
python -m pip install mcp
python Tests/large_mcp.py /Applications/页边屿.app
```

测试通过 stdio 连接独立工作区，核对导入和回读的预览、搜索、60 毫米方格留白、文件索引、原始文件摘要，以及跨越 4 GiB 和 100 亿字节边界的页面。临时成品会在测试结束时清理。也可通过 MCP 单独导出原始页序、仅右侧加 60 毫米方格的成品，运行 `python Mobile/Stress/verify.py build/large21/scans.pdf --mac 成品.pdf` 验证全部页面。

模拟器与 Mac 共用宿主机的存储和内存。运行时间和测试进程峰值受文件系统、缓存、XCTest、并行任务影响，不能推断真机的峰值或承诺处理速度。此样本未覆盖任意损坏文件、单幅超高分辨率图像或整本 OCR、涂销和加密的内存上限。
