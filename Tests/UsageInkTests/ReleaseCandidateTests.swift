import Foundation
import XCTest
@testable import UsageInk

final class ReleaseCandidateTests: XCTestCase {
    private var root: URL { RepoRoot.url() }

    func testFixtureVersionIsPinned() {
        XCTAssertEqual(SyntheticFixtureVersion.current, "v1")
        let env = try! String(contentsOf: root.appendingPathComponent("scripts/xcode-env.sh"), encoding: .utf8)
        XCTAssertTrue(env.contains("USAGEINK_FIXTURE_VERSION="))
        XCTAssertTrue(env.contains("v1"))
    }

    func testEveryTestClassBelongsToExactlyOneCISuite() throws {
        let mapped = try suiteMap()
        XCTAssertEqual(
            Set(mapped.keys),
            ["app-server", "local-ingestion", "rendering", "ble-encoding", "state-machine", "privacy", "package"]
        )
        var seen: [String: String] = [:]
        for (suite, classes) in mapped {
            XCTAssertFalse(classes.isEmpty, suite)
            for name in classes {
                if let previous = seen[name] {
                    XCTFail("\(name) mapped to both \(previous) and \(suite)")
                }
                seen[name] = suite
            }
        }
        let discovered = try discoverTestClasses()
        XCTAssertEqual(Set(seen.keys), discovered)
    }

    func testCIWorkflowRunsSyntheticSuitesWithoutReleaseReadyClaim() throws {
        let workflow = try read(".github/workflows/ci.yml")
        let ci = try read("scripts/ci.sh")
        XCTAssertTrue(workflow.contains("scripts/ci.sh"))
        XCTAssertTrue(workflow.contains("does not claim Release Ready"))
        XCTAssertTrue(ci.contains("build-for-testing"))
        XCTAssertTrue(ci.contains("test-without-building"))
        for suite in ["app-server", "local-ingestion", "rendering", "ble-encoding", "state-machine", "privacy", "package"] {
            XCTAssertTrue(ci.contains(suite), suite)
        }
        XCTAssertTrue(ci.contains("USAGEINK_XCODE_FLAGS"))
        XCTAssertTrue(ci.contains("only-testing:UsageInkTests/"))
        XCTAssertTrue(ci.contains("Release Ready is not claimed") || ci.contains("releaseReady=false"))
        XCTAssertFalse(ci.contains("codex app-server --stdio"))
        XCTAssertFalse(workflow.contains("xattr"))
        XCTAssertTrue(workflow.contains("lockf"))
    }

    func testReleaseWorkflowPreparesDraftAssetsAndPostPublishVerification() throws {
        let workflow = try read(".github/workflows/release.yml")
        XCTAssertTrue(workflow.contains("scripts/package-release.sh"))
        XCTAssertTrue(workflow.contains("scripts/render-evidence-manifest.sh"))
        XCTAssertTrue(workflow.contains("verify-published"))
        XCTAssertTrue(workflow.contains("scripts/verify-published-release.sh"))
        XCTAssertTrue(workflow.contains("--draft"))
        XCTAssertTrue(workflow.contains("0.1.0-rc.*"))
                XCTAssertFalse(workflow.contains("verify-asset 0.1.0 source"))
        XCTAssertFalse(workflow.contains(".tar.gz"))
        let verify = try read("scripts/verify-published-release.sh")
        XCTAssertTrue(verify.contains("gh release verify"))
        XCTAssertTrue(verify.contains("gh release verify-asset"))
        XCTAssertTrue(verify.contains("*.tar.gz"))
        XCTAssertTrue(verify.contains("skipping GitHub-generated source archive"))
    }

    func testPrepareRCRequiresCleanAnnotatedPreReleaseTag() throws {
        let script = try read("scripts/prepare-rc.sh")
        XCTAssertTrue(script.contains("git tag -a"))
        XCTAssertTrue(script.contains("0.1.0-rc."))
        XCTAssertTrue(script.contains("refusing to tag a dirty worktree"))
        XCTAssertTrue(script.contains("does not claim Release Ready"))
        XCTAssertFalse(script.contains("git tag 0.1.0"))
        XCTAssertTrue(script.contains("not pushed"))
    }

    func testPackageRefusesDirtyWorktreeWithoutFakeApp() throws {
        let marker = root.appendingPathComponent("USAGEINK-DIRTY-MARKER-\(UUID().uuidString)")
        try "dirty".write(to: marker, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: marker) }
        let result = try run(
            root.appendingPathComponent("scripts/package-release.sh").path,
            ["--version", "0.1.0-rc.1", "--output", uniqueTemp().path]
        )
        XCTAssertNotEqual(result.status, 0)
        XCTAssertTrue(result.output.contains("dirty worktree"), result.output)
    }

    func testPackageProducesVersionedZipAndChecksumsForUniversalFakeApp() throws {
        let dist = uniqueTemp()
        let app = try makeAppBundle(architectures: ["arm64", "x86_64"])
        let result = try run(
            root.appendingPathComponent("scripts/package-release.sh").path,
            ["--version", "0.1.0-rc.1", "--output", dist.path, "--fake-app", app.path]
        )
        XCTAssertEqual(result.status, 0, result.output)
        XCTAssertTrue(result.output.contains("release-ready=false"), result.output)
        let zip = dist.appendingPathComponent("UsageInk-0.1.0-rc.1.app.zip")
        let sums = dist.appendingPathComponent("SHA256SUMS")
        XCTAssertTrue(FileManager.default.fileExists(atPath: zip.path))
        let sumsText = try String(contentsOf: sums, encoding: .utf8)
        XCTAssertTrue(sumsText.contains("UsageInk-0.1.0-rc.1.app.zip"))
        XCTAssertFalse(sumsText.contains("/"))
        let hash = try XCTUnwrap(sumsText.split(whereSeparator: \.isWhitespace).first.map(String.init))
        XCTAssertEqual(hash.count, 64)
        let unpacked = uniqueTemp()
        let unzip = try run("/usr/bin/ditto", ["-x", "-k", zip.path, unpacked.path])
        XCTAssertEqual(unzip.status, 0, unzip.output)
        let unpackedApp = unpacked.appendingPathComponent("UsageInk.app")
        let verify = try run(
            root.appendingPathComponent("scripts/verify-universal-app.sh").path,
            [unpackedApp.path]
        )
        XCTAssertEqual(verify.status, 0, verify.output)
    }

    func testUniversalVerifierRejectsThinOrEmptyBundles() throws {
        let thin = try makeAppBundle(architectures: ["arm64"])
        let thinResult = try run(
            root.appendingPathComponent("scripts/verify-universal-app.sh").path,
            [thin.path]
        )
        XCTAssertNotEqual(thinResult.status, 0)
        XCTAssertTrue(thinResult.output.contains("missing x86_64"), thinResult.output)

        let intel = try makeAppBundle(architectures: ["x86_64"])
        let intelResult = try run(
            root.appendingPathComponent("scripts/verify-universal-app.sh").path,
            [intel.path]
        )
        XCTAssertNotEqual(intelResult.status, 0)
        XCTAssertTrue(intelResult.output.contains("missing arm64"), intelResult.output)

        let empty = uniqueTemp().appendingPathComponent("UsageInk.app")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        let emptyResult = try run(
            root.appendingPathComponent("scripts/verify-universal-app.sh").path,
            [empty.path]
        )
        XCTAssertNotEqual(emptyResult.status, 0)
        XCTAssertTrue(emptyResult.output.contains("no bundled Mach-O"), emptyResult.output)
    }

    func testUniversalVerifierRejectsNestedThinCode() throws {
        let app = try makeAppBundle(architectures: ["arm64", "x86_64"])
        let framework = app.appendingPathComponent("Contents/Frameworks/Helper.framework/Versions/A")
        try FileManager.default.createDirectory(at: framework, withIntermediateDirectories: true)
        try compileExecutable(to: framework.appendingPathComponent("Helper"), architectures: ["arm64"])
        let result = try run(
            root.appendingPathComponent("scripts/verify-universal-app.sh").path,
            [app.path]
        )
        XCTAssertNotEqual(result.status, 0)
        XCTAssertTrue(result.output.contains("missing x86_64"), result.output)
    }

    func testDraftEvidenceStaysBoundedAndOmitsSecrets() throws {
        let dist = uniqueTemp()
        let app = try makeAppBundle(architectures: ["arm64", "x86_64"])
        let packed = try run(
            root.appendingPathComponent("scripts/package-release.sh").path,
            ["--version", "0.1.0-rc.1", "--output", dist.path, "--fake-app", app.path]
        )
        XCTAssertEqual(packed.status, 0, packed.output)
        let manifestPath = dist.appendingPathComponent("release-evidence-0.1.0-rc.1.md")
        let rendered = try run(
            root.appendingPathComponent("scripts/render-evidence-manifest.sh").path,
            [manifestPath.path],
            extraEnv: [
                "USAGEINK_VERSION": "0.1.0-rc.1",
                "USAGEINK_DIST": dist.path,
            ]
        )
        XCTAssertEqual(rendered.status, 0, rendered.output)
        let text = try String(contentsOf: manifestPath, encoding: .utf8)
        XCTAssertTrue(text.contains("does not claim Release Ready"))
        XCTAssertTrue(text.contains("dirty="))
        XCTAssertTrue(text.contains("scripts/package-release.sh --version 0.1.0-rc.1"))
        XCTAssertTrue(text.contains("fixture version") || text.contains("Fixture version"))
        XCTAssertTrue(text.contains("verify-published"))
        XCTAssertTrue(text.contains("Privacy scan"))
        XCTAssertFalse(text.contains("/Users/"))
        XCTAssertFalse(text.contains(NSHomeDirectory()))
        XCTAssertFalse(text.contains("Release Ready: yes"))
        XCTAssertFalse(text.contains("@gmail.com"))
        XCTAssertFalse(text.contains("Authorization:"))
        XCTAssertFalse(text.contains("raw BLE payload"))
        let template = try read("docs/release-evidence/TEMPLATE.md")
        XCTAssertTrue(template.contains("does not claim Release Ready"))
        XCTAssertTrue(template.lowercased().contains("operator role"))
        XCTAssertTrue(template.contains("Forbidden"))
    }

    func testReadmeFirstRunAboutAndReleaseNotesAreBilingualEquivalents() throws {
        let readme = try read("README.md")
        let notes = try read("docs/release-notes/TEMPLATE.md")
        let about = AboutCopy.bilingual(version: "0.1.0")
        let disclosure = FirstRunDisclosure.bilingualText
        XCTAssertEqual(disclosure, ReleaseDisclosures.bilingualText)
        XCTAssertTrue(about.hasPrefix("Version 0.1.0"))
        let englishURL = "https://support.apple.com/guide/mac-help/open-a-mac-app-from-an-unknown-developer-mh40616/mac"
        for (name, text) in [("README", readme), ("notes", notes), ("about", about), ("first-run", disclosure)] {
            XCTAssertTrue(text.contains("state.json"), name)
            XCTAssertTrue(text.contains("activity.sqlite"), name)
            XCTAssertTrue(text.contains("physically visible public output") || text.contains("Bound Display is physically visible public output"), name)
            XCTAssertTrue(text.contains("物理可见的公开输出"), name)
            XCTAssertTrue(text.contains("Open Anyway") || text.contains("first open"), name)
            XCTAssertTrue(text.contains("仍要打开") || text.contains("首次打开"), name)
            XCTAssertTrue(text.contains(englishURL), name)
            XCTAssertTrue(text.contains("SHA256SUMS"), name)
            XCTAssertTrue(text.contains("/Applications"), name)
            XCTAssertTrue(text.contains("Trash") || text.contains("Reset UsageInk Data"), name)
            XCTAssertTrue(text.contains("废纸篓") || text.contains("重置 UsageInk 数据"), name)
            XCTAssertTrue(text.contains("best effort"), name)
            XCTAssertTrue(text.contains("尽力而为"), name)
            XCTAssertTrue(text.contains("application-level ACK"), name)
            XCTAssertTrue(text.contains("应用层 ACK"), name)
            XCTAssertTrue(text.contains("output tokens per elapsed second"), name)
            XCTAssertTrue(text.contains("输出 token 除以经过秒数"), name)
            XCTAssertTrue(text.contains("sum(cachedInput) / sum(input)"), name)
            XCTAssertTrue(text.contains("UC8176"), name)
            XCTAssertTrue(text.contains("unsigned") && text.contains("not notarized") || text.contains("unsigned and not notarized"), name)
            XCTAssertTrue(text.contains("未签名") && text.contains("未公证"), name)
            XCTAssertTrue(text.contains("do not grant Full Disk Access") || text.contains("Do not grant Full Disk Access"), name)
            XCTAssertTrue(text.contains("不要授予完全磁盘访问权限"), name)
            XCTAssertTrue(text.contains("does not claim Release Ready") || text.contains("不宣称 Release Ready"), name)
            XCTAssertFalse(text.contains("xattr"), name)
            XCTAssertFalse(text.contains("spctl --master-disable"), name)
            XCTAssertFalse(text.contains("csrutil"), name)
            XCTAssertFalse(text.contains("Right-click"), name)
            XCTAssertFalse(text.contains("右键"), name)
                    }
        XCTAssertTrue(readme.contains("normal first open") || readme.contains("one normal first open"))
        XCTAssertTrue(readme.contains("普通首次打开"))
        XCTAssertTrue(readme.contains("English"))
        XCTAssertTrue(readme.contains("中文"))
    }

    func testScriptsKeepAdHocSigningAndThreeJobCap() throws {
        for path in [
            "scripts/xcode-env.sh",
            "scripts/ci.sh",
            "scripts/package-release.sh",
            "scripts/test-shell.sh",
        ] {
            let text = try read(path)
            XCTAssertTrue(text.contains("-jobs") || text.contains("USAGEINK_XCODE_FLAGS"), path)
            if path.hasSuffix("xcode-env.sh") {
                XCTAssertTrue(text.contains("USAGEINK_XCODE_JOBS:-3"))
                XCTAssertTrue(text.contains("CODE_SIGN_IDENTITY=-"))
                XCTAssertTrue(text.contains("ENABLE_HARDENED_RUNTIME=NO"))
            }
            XCTAssertFalse(text.contains("xattr -d"), path)
            XCTAssertFalse(text.contains("spctl --master-disable"), path)
        }
        let package = try read("scripts/package-release.sh")
        XCTAssertTrue(package.contains("ARCHS=\"arm64 x86_64\""))
        XCTAssertTrue(package.contains("ONLY_ACTIVE_ARCH=NO"))
        XCTAssertTrue(package.contains("UsageInk-${version}.app.zip") || package.contains("UsageInk-"))
        XCTAssertTrue(package.contains("SHA256SUMS"))
        XCTAssertTrue(package.contains("release-ready=false"))
    }

    func testProjectReleaseArchitectureSettingsAreUniversal() throws {
        let yaml = try read("project.yml")
        XCTAssertTrue(yaml.contains("ARCHS: arm64 x86_64"))
        XCTAssertTrue(yaml.contains("ONLY_ACTIVE_ARCH: NO"))
        let project = try read("UsageInk.xcodeproj/project.pbxproj")
        XCTAssertTrue(project.contains("ARCHS"))
        XCTAssertTrue(project.contains("arm64"))
        XCTAssertTrue(project.contains("x86_64"))
    }

    func testSyntheticSourcesDoNotCallNetworkOrRealCodexHome() throws {
        let files = try swiftFiles(in: root.appendingPathComponent("src"))
        XCTAssertFalse(files.isEmpty)
        let sessionToken = "URL" + "Session"
        let networkToken = "NW" + "Connection"
        let realCodexHome = "/Users/" + "patrickfu" + "/.codex"
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            XCTAssertFalse(text.contains(sessionToken), file.lastPathComponent)
            XCTAssertFalse(text.contains(networkToken), file.lastPathComponent)
            XCTAssertFalse(text.contains(realCodexHome), file.lastPathComponent)
        }
    }

    private func suiteMap() throws -> [String: [String]] {
        let lines = try read("scripts/ci-suites.txt").components(separatedBy: .newlines)
        var mapped: [String: [String]] = [:]
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                continue
            }
            let parts = trimmed.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            XCTAssertEqual(parts.count, 2, trimmed)
            mapped[parts[0], default: []].append(parts[1])
        }
        return mapped
    }

    private func discoverTestClasses() throws -> Set<String> {
        var names: Set<String> = []
        for file in try swiftFiles(in: root.appendingPathComponent("Tests/UsageInkTests")) {
            let text = try String(contentsOf: file, encoding: .utf8)
            for line in text.components(separatedBy: .newlines) {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard trimmed.hasPrefix("final class "), trimmed.contains(": XCTestCase") else {
                    continue
                }
                let name = trimmed
                    .dropFirst("final class ".count)
                    .prefix { $0 != ":" && $0 != " " }
                names.insert(String(name))
            }
        }
        return names
    }

    private func read(_ relative: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent(relative), encoding: .utf8)
    }

    private func uniqueTemp() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("usageink-rc-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func makeAppBundle(architectures: [String]) throws -> URL {
        let app = uniqueTemp().appendingPathComponent("UsageInk.app")
        let macos = app.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: macos, withIntermediateDirectories: true)
        try compileExecutable(to: macos.appendingPathComponent("UsageInk"), architectures: architectures)
        return app
    }

    private func compileExecutable(to url: URL, architectures: [String]) throws {
        let source = uniqueTemp().appendingPathComponent("main.c")
        try "int main(void) { return 0; }\n".write(to: source, atomically: true, encoding: .utf8)
        var args = ["-o", url.path, source.path]
        for arch in architectures {
            args.insert(contentsOf: ["-arch", arch], at: 0)
        }
        let result = try run("/usr/bin/clang", args)
        XCTAssertEqual(result.status, 0, result.output)
    }

    @discardableResult
    private func run(
        _ launchPath: String,
        _ arguments: [String],
        extraEnv: [String: String] = [:]
    ) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launchPath)
        process.arguments = arguments
        process.currentDirectoryURL = root
        var env = ProcessInfo.processInfo.environment
        for (key, value) in extraEnv {
            env[key] = value
        }
        process.environment = env
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        process.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let output = String(data: data, encoding: .utf8) ?? ""
        return (process.terminationStatus, output)
    }

    private func swiftFiles(in directory: URL) throws -> [URL] {
        guard let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil) else {
            return []
        }
        return enumerator.compactMap { item in
            guard let url = item as? URL, url.pathExtension == "swift" else {
                return nil
            }
            return url
        }
    }
}
