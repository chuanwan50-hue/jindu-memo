import AppKit
import Foundation

// 同一个可执行文件：带 --cli 时当命令跑，否则开窗口。
// build.sh 另编一份只链 CLI 的 jindu，两边都用 Store.swift。

if CommandLine.arguments.contains("--quit") {
    let running = NSRunningApplication.runningApplications(withBundleIdentifier: "com.jindu.memo")
    for app in running { app.terminate() }
    exit(0)
} else if CommandLine.arguments.contains("--cli") {
    cliMain()
} else {
    appMain()
}
