#!/bin/sh
# 口令速查解析器自测：校验未配置静默隐藏、示例表解析、搜索过滤、坏表报错不崩。
set -eu

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT

SDK="$(xcrun --show-sdk-path)"
ARCH="$(uname -m)"
TARGET="${ARCH}-apple-macosx14.0"

cat > "$WORKDIR/main.swift" <<'SWIFT'
import Foundation

@main
enum KoulingTest {
    static func fail(_ msg: String) -> Never {
        fputs("失败：\(msg)\n", stderr)
        exit(1)
    }

    static func expect(_ cond: Bool, _ msg: String) {
        if !cond { fail(msg) }
    }

    static func main() {
        let args = CommandLine.arguments
        guard args.count >= 3 else { fail("需要传入示例表路径和临时目录") }
        let examplePath = args[1]
        let tmpDir = args[2]

        // 1. 不存在的文件：静默隐藏、零报错
        let missing = loadKoulingSnapshot(from: tmpDir + "/not-exist.md")
        expect(!missing.isConfigured, "缺失文件时 isConfigured 应为 false")
        expect(missing.errorText == nil, "缺失文件时不应产生 errorText")
        expect(missing.pinned.isEmpty && missing.groups.isEmpty, "缺失文件时应为空")
        print("通过  未配置口令表时静默隐藏且不报错")

        // 2. 示例口令表完整解析
        let snap = loadKoulingSnapshot(from: examplePath)
        expect(snap.isConfigured, "示例表 isConfigured 应为 true")
        expect(snap.errorText == nil, "示例表不应报错：\(snap.errorText ?? "")")
        expect(snap.pinned.count == 4, "常驻词应为 4 条，实际 \(snap.pinned.count)")
        expect(snap.pinned[0].word == "深度复盘", "常驻首条应按原文顺序保留")
        expect(snap.pinned[1].exactOnly, "代码审查应识别只认启动词标记")
        expect(snap.groups.count == 2, "普通分组应为 2 组，实际 \(snap.groups.count)")
        expect(snap.uninstalled.count == 1 && snap.uninstalled[0].word == "自动发布", "带 ⚠️ 条目应归入暂未安装组")
        expect(snap.totalAvailableCount == 8, "可用词总数应为 8，实际 \(snap.totalAvailableCount)")
        print("通过  示例口令表解析（常驻/分组/暂未安装/只认启动词）")

        // 3. 别名与搜索匹配
        let rewrite = snap.groups.flatMap { $0.entries }.first { $0.word == "口语改写" }
        expect(rewrite != nil, "应解析出「口语改写」")
        expect(rewrite!.aliases == ["去AI味"], "应提取同义别名")
        expect(rewrite!.matches("去ai味"), "搜索应不区分大小写匹配别名")
        expect(rewrite!.matches("自然口语"), "搜索应匹配详情正文")
        print("通过  别名提取与关键词搜索匹配")

        // 4. 坏格式文件：不崩溃，返回明确错误提示
        let badPath = tmpDir + "/bad.md"
        try! "这里没有 Markdown 表格".write(toFile: badPath, atomically: true, encoding: .utf8)
        let bad = loadKoulingSnapshot(from: badPath)
        expect(bad.isConfigured, "已存在但格式异常的口令表 isConfigured 应为 true")
        expect(bad.errorText != nil, "坏表应给出错误提示")
        print("通过  异常格式文件不崩溃并提示错误")
    }
}
SWIFT

xcrun swiftc -sdk "$SDK" -target "$TARGET" -parse-as-library \
  -framework Foundation \
  "$ROOT/Sources/Kouling.swift" "$WORKDIR/main.swift" \
  -o "$WORKDIR/test_kouling"

"$WORKDIR/test_kouling" "$ROOT/examples/kouling.example.md" "$WORKDIR"
