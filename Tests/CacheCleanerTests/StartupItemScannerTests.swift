import XCTest
@testable import CacheCleanerCore

/// 启动项扫描器测试：plist 解析 / 失效判定 / 系统红线 / 域分类 / 总扫描
final class StartupItemScannerTests: XCTestCase {

    private var tempRoot: URL!
    /// 三个域的临时目录（注入 scanAll 的 domainPaths，测试不碰真实系统目录）
    private var userAgentDir: URL!
    private var globalAgentDir: URL!
    private var daemonDir: URL!
    private var domainPaths: [StartupDomain: URL]!

    override func setUpWithError() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cc-startup-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempRoot = dir
        userAgentDir = dir.appendingPathComponent("LaunchAgents")
        globalAgentDir = dir.appendingPathComponent("GlobalLaunchAgents")
        daemonDir = dir.appendingPathComponent("LaunchDaemons")
        for url in [userAgentDir!, globalAgentDir!, daemonDir!] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        domainPaths = [
            .userAgents: userAgentDir,
            .globalAgents: globalAgentDir,
            .daemons: daemonDir,
        ]
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempRoot)
        try? FileManager.default.removeItem(at: URL(fileURLWithPath: "/tmp/cc-startup-fixture"))
        super.tearDown()
    }

    /// 写 XML plist；entries 为空时写一份损坏内容（解析失败）
    @discardableResult
    private func makePlist(
        _ dir: URL, name: String,
        label: String? = nil, program: String? = nil,
        programArguments: [String]? = nil,
        runAtLoad: Bool = false, keepAlive: Bool = false, disabled: Bool = false,
        corrupted: Bool = false
    ) throws -> URL {
        let url = dir.appendingPathComponent("\(name).plist")
        if corrupted {
            try "not a plist <<<".data(using: .utf8)!.write(to: url)
            return url
        }
        var entries = ""
        if let label { entries += "<key>Label</key><string>\(label)</string>" }
        if let program { entries += "<key>Program</key><string>\(program)</string>" }
        if let programArguments {
            entries += "<key>ProgramArguments</key><array>"
            entries += programArguments.map { "<string>\($0)</string>" }.joined()
            entries += "</array>"
        }
        if runAtLoad { entries += "<key>RunAtLoad</key><true/>" }
        if keepAlive { entries += "<key>KeepAlive</key><true/>" }
        if disabled { entries += "<key>Disabled</key><true/>" }
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>\(entries)</dict></plist>
        """
        try plist.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// 建一个存在（或不存在）的「可执行文件」占位
    private func makeProgram(_ path: String, exists: Bool = true) throws {
        guard exists else { return }
        let url = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh".utf8).write(to: url)
    }

    // MARK: - 解析

    func testParseFullFields() throws {
        try makeProgram("/tmp/cc-startup-fixture/foo")
        let url = try makePlist(userAgentDir, name: "com.foo.bar",
                                label: "com.foo.bar", program: "/tmp/cc-startup-fixture/foo",
                                runAtLoad: true, keepAlive: true, disabled: true)
        let info = StartupItemScanner.parsePlist(url)
        XCTAssertNotNil(info)
        XCTAssertEqual(info?.label, "com.foo.bar")
        XCTAssertEqual(info?.program, "/tmp/cc-startup-fixture/foo")
        XCTAssertEqual(info?.isRunAtLoad, true)
        XCTAssertEqual(info?.isKeepAlive, true)
        XCTAssertEqual(info?.isDisabled, true)
        XCTAssertFalse(info?.isMalformed ?? true)
    }

    func testProgramArgumentsFallback() throws {
        let dict: [String: Any] = ["ProgramArguments": ["-x", "/usr/local/bin/bar", "--flag"]]
        XCTAssertEqual(StartupItemScanner.programPath(in: dict), "/usr/local/bin/bar")
        // 优先 Program
        let withProgram: [String: Any] = ["Program": "/usr/bin/a", "ProgramArguments": ["/usr/bin/b"]]
        XCTAssertEqual(StartupItemScanner.programPath(in: withProgram), "/usr/bin/a")
        // 解析不出返回 nil（不猜）
        XCTAssertEqual(StartupItemScanner.programPath(in: ["WatchPaths": ["/tmp"]]), nil)
    }

    func testMalformedPlistIsBroken() throws {
        try makePlist(userAgentDir, name: "broken.item", corrupted: true)
        let result = StartupItemScanner.scanAll(domainPaths: domainPaths)
        let item = try XCTUnwrap(result.items.first)
        XCTAssertTrue(item.isBroken)
        // Label 缺失回落文件名
        XCTAssertEqual(item.label, "broken.item")
    }

    // MARK: - 失效判定

    func testBrokenWhenProgramMissing() throws {
        try makePlist(userAgentDir, name: "ghost.agent", label: "ghost.agent",
                      program: "/tmp/cc-startup-fixture/nonexistent-\(UUID().uuidString)")
        let result = StartupItemScanner.scanAll(domainPaths: domainPaths)
        let item = try XCTUnwrap(result.items.first)
        XCTAssertTrue(item.isBroken)
        XCTAssertNil(item.appName)
    }

    func testNotBrokenWhenProgramExists() throws {
        try makeProgram("/tmp/cc-startup-fixture/alive")
        try makePlist(userAgentDir, name: "alive.agent", label: "alive.agent",
                      program: "/tmp/cc-startup-fixture/alive")
        let result = StartupItemScanner.scanAll(domainPaths: domainPaths)
        let item = try XCTUnwrap(result.items.first)
        XCTAssertFalse(item.isBroken)
    }

    /// Program 与 ProgramArguments 都没有 → 不猜，不算失效
    func testNoProgramInfoIsNotBroken() throws {
        try makePlist(userAgentDir, name: "watchonly", label: "watchonly")
        let result = StartupItemScanner.scanAll(domainPaths: domainPaths)
        let item = try XCTUnwrap(result.items.first)
        XCTAssertFalse(item.isBroken)
        XCTAssertNil(item.program)
    }

    // MARK: - App 名反推

    func testAppNameFromAppBundlePath() {
        XCTAssertEqual(
            StartupItemScanner.appName(
                fromProgram: "/Applications/Foo Bar.app/Contents/MacOS/Foo Bar"),
            "Foo Bar")
        XCTAssertEqual(
            StartupItemScanner.appName(
                fromProgram: "/Applications/Nested/Vendor.app/Contents/MacOS/helper"),
            "Vendor")
    }

    func testAppNameNilForPlainPath() {
        XCTAssertEqual(StartupItemScanner.appName(fromProgram: "/usr/local/bin/redis-server"), nil)
        XCTAssertEqual(StartupItemScanner.appName(fromProgram: nil), nil)
    }

    // MARK: - 系统红线

    func testSystemLabelExcludedAndCounted() throws {
        try makeProgram("/tmp/cc-startup-fixture/apple-thing")
        try makePlist(userAgentDir, name: "com.apple.thing", label: "com.apple.thing",
                      program: "/tmp/cc-startup-fixture/apple-thing")
        try makePlist(userAgentDir, name: "com.foo.ok", label: "com.foo.ok",
                      program: "/tmp/cc-startup-fixture/nonexistent-\(UUID().uuidString)")
        let result = StartupItemScanner.scanAll(domainPaths: domainPaths)
        XCTAssertEqual(result.items.count, 1)
        XCTAssertEqual(result.items.first?.label, "com.foo.ok")
        XCTAssertEqual(result.systemCount, 1)
    }

    /// 文件名是 com.apple.*（Label 解析不出）同样被红线拦下
    func testSystemFilenameExcluded() throws {
        try makePlist(userAgentDir, name: "com.apple.legacy", corrupted: true)
        let result = StartupItemScanner.scanAll(domainPaths: domainPaths)
        XCTAssertTrue(result.items.isEmpty)
        XCTAssertEqual(result.systemCount, 1)
    }

    // MARK: - 域分类与排序

    func testDomainCautiousFlags() {
        XCTAssertFalse(StartupDomain.userAgents.isCautious)
        XCTAssertTrue(StartupDomain.globalAgents.isCautious)
        XCTAssertTrue(StartupDomain.daemons.isCautious)
    }

    func testDomainURLs() {
        let home = URL(fileURLWithPath: "/Users/someone")
        XCTAssertTrue(StartupDomain.url(for: .userAgents, home: home).path.hasSuffix("Library/LaunchAgents"))
        XCTAssertEqual(StartupDomain.url(for: .globalAgents).path, "/Library/LaunchAgents")
        XCTAssertEqual(StartupDomain.url(for: .daemons).path, "/Library/LaunchDaemons")
    }

    func testScanAllDiscoversAcrossDomainsAndSorts() throws {
        let missing = "/tmp/cc-startup-fixture/gone-\(UUID().uuidString)"
        try makePlist(userAgentDir, name: "b.agent", label: "b.agent", program: missing)
        try makePlist(userAgentDir, name: "a.agent", label: "a.agent", program: missing)
        try makePlist(globalAgentDir, name: "g.agent", label: "g.agent", program: missing)
        try makePlist(daemonDir, name: "d.daemon", label: "d.daemon", program: missing)
        // 非作业文件（目录 / 非 .plist）不收
        try Data([0x1]).write(to: userAgentDir.appendingPathComponent("notes.txt"))
        try FileManager.default.createDirectory(at: userAgentDir.appendingPathComponent("sub.plist"), withIntermediateDirectories: true)

        let result = StartupItemScanner.scanAll(domainPaths: domainPaths)
        XCTAssertEqual(result.items.count, 4)
        XCTAssertEqual(result.systemCount, 0)
        // 失效项全部在前；同域内按 Label 字典序；域按 userAgents → globalAgents → daemons
        XCTAssertEqual(result.items.map(\.label), ["a.agent", "b.agent", "g.agent", "d.daemon"])
        XCTAssertEqual(result.items[0].domain, .userAgents)
        XCTAssertEqual(result.items[2].domain, .globalAgents)
        XCTAssertEqual(result.items[3].domain, .daemons)
        // 域谨慎标记写进条目
        XCTAssertTrue(result.items[2].domain.isCautious)
    }

    func testScanAllCancellationStopsBetweenDomains() throws {
        try makePlist(userAgentDir, name: "u.agent", label: "u.agent", program: "/tmp/cc-startup-fixture/x")
        try makePlist(daemonDir, name: "d.daemon", label: "d.daemon", program: "/tmp/cc-startup-fixture/y")
        let flag = CancellationFlag()
        flag.cancel()
        let result = StartupItemScanner.scanAll(domainPaths: domainPaths, isCancelled: { flag.isCancelled })
        // 第一轮域检查即取消：不产出任何条目
        XCTAssertTrue(result.items.isEmpty)
    }

    // MARK: - 状态标记

    func testFlagsParsedIntoItem() throws {
        try makeProgram("/tmp/cc-startup-fixture/svc")
        try makePlist(daemonDir, name: "svc.daemon", label: "svc.daemon",
                      program: "/tmp/cc-startup-fixture/svc",
                      runAtLoad: true, keepAlive: true, disabled: true)
        let result = StartupItemScanner.scanAll(domainPaths: domainPaths)
        let item = try XCTUnwrap(result.items.first)
        XCTAssertTrue(item.isRunAtLoad)
        XCTAssertTrue(item.isKeepAlive)
        XCTAssertTrue(item.isDisabled)
        XCTAssertFalse(item.isBroken)
        // /var 是 /private/var 的符号链接，两侧都做 standardized 后按路径比较
        XCTAssertEqual(
            item.plistURL.standardizedFileURL.path,
            daemonDir.appendingPathComponent("svc.daemon.plist").standardizedFileURL.path)
    }
}
