import SwiftUI

extension Toolbox {
    @ViewBuilder var labTools: some View {
        switch tool {
        case .scanLab:
            Section("检查扫描件") {
                TextField("页码", text: $scanRange, prompt: Text("留空处理全部，例如 1-5"))
                HStack {
                    primary("去黑边", "检测紧贴边缘的黑色条带") {
                        let pages = Set(try indices(scanRange))
                        process("正在检测黑边…", review: true) { target in
                            let boxes = try file.blackBorders(pages, progress)
                            let n = boxes.filter { !$0.isEmpty }.count
                            guard n > 0 else { throw Problem("未发现连续黑边") }
                            _ = try file.changedCopy(boxes: boxes, options: [:], target: target)
                            return "已裁切 \(n) 页，请检查页边。"
                        }
                    }
                    primary("自动转正", "比较四个方向的文字识别结果") {
                        let pages = Set(try indices(scanRange))
                        process("正在判断文字方向…", review: true) { target in
                            let angles = try file.orient(pages, progress)
                            guard angles != file.pages.map(\.rotation) else { throw Problem("未发现需要旋转的页面") }
                            _ = try file.changedCopy(options: ["rotations": angles], target: target)
                            return "已按识别结果旋转，请核对文字方向。"
                        }
                    }
                    Button("检查全稿空白与重复页") {
                        run("正在检查…") {
                            let hits = try file.auditScans(progress)
                            awaitMain {
                                findings = hits
                                omitted = []
                            }
                            return "发现 \(hits.count) 个候选。请勾选需要移除的页面。"
                        }
                    }
                }
                Text("仅比较页面外观，批注和隐藏文字可能不同。自动转正适合横排文字，低置信度页保留。").foregroundStyle(.secondary)
                if !findings.isEmpty {
                    ForEach(findings) { hit in
                        Toggle(
                            "第 \(hit.id) 页 · " + hit.reason,
                            isOn: Binding(
                                get: { omitted.contains(hit.id) },
                                set: { yes in
                                    if yes { omitted.insert(hit.id) } else { omitted.remove(hit.id) }
                                }))
                    }
                    primary("预览移除所选页", "不会修改原稿") {
                        let order = (1...file.pages.count).filter { !omitted.contains($0) }
                        guard !order.isEmpty else { throw Problem("至少保留一页") }
                        process("正在整理…", review: true, origins: order.map { file.provenance($0 - 1) }) { target in
                            _ = try file.changedCopy(order: order, options: [:], target: target)
                            return "已保留 \(order.count) 页"
                        }
                    }.disabled(omitted.isEmpty)
                }
            }
            Section("全稿背景净化") {
                Slider(value: $contrast, in: 5...90, step: 5) { Text("提亮与对比度 \(Int(contrast))%") }
                Text("将整份文稿转为图像，适合纯扫描件。原文字层、批注、链接和附件会丢失。").foregroundStyle(.orange)
                primary("预览净化副本", "整份文稿生成图片") {
                    let level = contrast
                    process("正在净化…", review: true) { target in
                        try file.imageOnly(to: target, clean: level, progress: progress)
                        return "已重建图像副本，可继续 OCR。"
                    }
                }
            }
        case .privacy:
            Section("导出前检查") {
                Button("检查常见隐藏信息") {
                    run("正在检查…") {
                        try file.check()
                        let r = try Engine.call(["inputs": [file.input], "privacy": true])
                        return r.message ?? r.error ?? "未完成检查"
                    } finished: {
                        audit = $0
                    }
                }
                if !audit.isEmpty { Text(audit).textSelection(.enabled) }
                Text("报告仅覆盖常见入口。清理请用「清理与压缩」。需永久删除指定内容时用「阅读与批注 → 涂销」。").foregroundStyle(.secondary)
            }
            Section("密码保护 · AES-256") {
                SecureField("打开密码", text: $openKey)
                SecureField("重复打开密码", text: $confirmKey)
                SecureField("权限密码", text: $masterKey)
                SecureField("重复权限密码", text: $confirmMaster)
                Toggle("允许打印", isOn: $printing)
                Toggle("允许复制", isOn: $copying)
                Toggle("允许修改", isOn: $modifying)
                Text("权限密码需与打开密码不同。请妥善保存，权限限制取决于阅读器支持。已加密文稿请先另存解除保护的副本。").foregroundStyle(.secondary)
                primary("另存加密副本…", "密码不会写入预设") {
                    guard !file.encrypted else { throw Problem("请先用所有者密码解除保护") }
                    guard openKey == confirmKey, masterKey == confirmMaster else { throw Problem("两次输入的密码不一致") }
                    guard !openKey.isEmpty, !masterKey.isEmpty, openKey != masterKey, !openKey.contains("\0"),
                        !masterKey.contains("\0")
                    else { throw Problem("请设置两组不同的非空密码") }
                    let opt: [String: Any] = [
                        "user": openKey, "owner": masterKey, "print": printing, "copy": copying,
                        "modify": modifying,
                    ]
                    guard let dest = saveURL("加密") else { return }
                    openKey = ""
                    confirmKey = ""
                    masterKey = ""
                    confirmMaster = ""
                    run("正在加密…") {
                        _ = try file.changedCopy(options: ["protect": opt], target: dest)
                        return "已验证两组密码。"
                    } finished: { _ in
                        result = dest
                    }
                }
            }
        case .flow:
            Section("选择步骤 · 按顺序处理列表中的 \(all.count) 份文稿") {
                Toggle("自动转正", isOn: $flow.orient)
                Toggle("裁去黑边", isOn: $flow.borders)
                Toggle("扫描纠偏", isOn: $flow.deskew)
                Toggle("裁白边，保留 3 mm", isOn: $flow.trim)
                Toggle("本机 OCR，跳过已有文字页", isOn: $flow.ocr)
                Toggle("套用主窗口当前边距与纸张", isOn: $flow.paper)
                Toggle("无损压缩", isOn: $flow.compact)
                HStack {
                    Button("保存步骤") {
                        UserDefaults.standard.set(try? JSONEncoder().encode(flow), forKey: "workflow15")
                        status = "已保存步骤，纸张使用执行时的设置。"
                    }
                    Spacer()
                    primary("选择文件夹并开始…", "输出新文件，可中途停止") { batch(all) }.disabled(!flow.enabled)
                    if !retryIDs.isEmpty { Button("重试失败项") { batch(all.filter { retryIDs.contains($0.id) }) } }
                }
                Text("输出新文件，不覆盖已有文件。签名可能失效，自动检测可能有误，请先在单份样本上检查。").foregroundStyle(.secondary)
            }
            if !report.isEmpty { Section("任务记录") { Text(report).textSelection(.enabled) } }
        default: EmptyView()
        }
    }
    func batch(_ list: [Source]) {
        guard flow.enabled, let dest = folder() else { return }
        let plan = flow
        let style = design
        let variants = designs
        report = ""
        retryIDs = []
        run("正在启动队列…") {
            var ok = 0
            var failed = 0
            for (i, src) in list.enumerated() {
                try Task.checkCancellation()
                do {
                    let url = freshURL(dest, src.name + "_处理", "pdf")
                    try plan.run(src, recipe: variants[src.id] ?? style, to: url) { step in
                        awaitMain { status = "\(i+1) / \(list.count) · \(src.name) · " + step }
                    }
                    ok += 1
                    awaitMain { report += "完成 · " + url.lastPathComponent + "\n" }
                } catch is CancellationError { throw CancellationError() } catch {
                    failed += 1
                    awaitMain {
                        retryIDs.insert(src.id)
                        report += src.name + " · " + error.localizedDescription + "\n"
                    }
                }
            }
            return "完成 \(ok) 份，失败 \(failed) 份。"
        } finished: { _ in
            result = dest
        }
    }
}
