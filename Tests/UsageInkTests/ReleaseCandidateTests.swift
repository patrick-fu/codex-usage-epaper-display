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
        XCTAssertTrue(workflow.contains("contents: read"))
        XCTAssertTrue(workflow.contains("test -z \"$(git status --porcelain)\"") || workflow.contains("Require a clean tree"))
        XCTAssertTrue(ci.contains("build-for-testing"))
        XCTAssertTrue(ci.contains("test-without-building"))
        XCTAssertTrue(ci.contains("ci-package-gate.sh"))
        XCTAssertFalse(ci.contains("package=skipped-dirty"))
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
        XCTAssertTrue(workflow.contains("scripts/validate-release-tag.sh"))
        XCTAssertTrue(workflow.contains("scripts/attach-draft-release.sh"))
        XCTAssertTrue(workflow.contains("verify-published"))
        XCTAssertTrue(workflow.contains("scripts/verify-published-release.sh"))
        XCTAssertTrue(workflow.contains("0.1.0-rc.*"))
        XCTAssertTrue(workflow.contains("USAGEINK_TAG: ${{ github.event.inputs.tag }}"))
        XCTAssertFalse(workflow.contains("tag=\"${{ github.event.inputs.tag }}\""))
        XCTAssertFalse(workflow.contains("git checkout \"refs/tags/${{"))
        XCTAssertFalse(workflow.contains("--clobber"))
        XCTAssertFalse(workflow.contains("unset USAGEINK_ALLOWED_COMMIT"))
        XCTAssertTrue(workflow.contains("USAGEINK_ALLOWED_COMMIT: ${{ github.sha }}"))
        XCTAssertTrue(workflow.contains("export USAGEINK_ALLOWED_COMMIT"))
        XCTAssertTrue(workflow.contains("permissions: {}"))
        XCTAssertTrue(workflow.contains("contents: write"))
        XCTAssertTrue(workflow.contains("contents: read"))
        XCTAssertFalse(workflow.contains("verify-asset 0.1.0 source"))
        let verify = try read("scripts/verify-published-release.sh")
        XCTAssertTrue(verify.contains("gh release verify"))
        XCTAssertTrue(verify.contains("gh release verify-asset"))
        XCTAssertTrue(verify.contains("shasum -a 256 -c SHA256SUMS"))
        XCTAssertTrue(verify.contains("refusing GitHub-generated source archive"))
        let attach = try read("scripts/attach-draft-release.sh")
        XCTAssertTrue(attach.contains("--draft"))
        XCTAssertTrue(attach.contains("isDraft"))
        XCTAssertTrue(attach.contains("isImmutable"))
        XCTAssertTrue(attach.contains("refusing to modify published release"))
        XCTAssertTrue(attach.contains("refusing to modify immutable release"))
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
        XCTAssertTrue(text.contains("unofficial synthetic; not GitHub Release evidence"))
        XCTAssertTrue(text.contains("Developer ID signing: fail / BLOCKED"))
        XCTAssertFalse(text.contains("Developer ID signing: pass"))
        XCTAssertFalse(text.contains("Developer ID signing: no"))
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
        XCTAssertTrue(template.contains("scripts/package-signed-release.sh"))
        XCTAssertTrue(template.contains("MUST NOT be attached as GitHub Release evidence"))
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
        let notarizationURL = "https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution"
        for (name, text) in [("README", readme), ("notes", notes), ("about", about), ("first-run", disclosure)] {
            XCTAssertTrue(text.contains("state.json"), name)
            XCTAssertTrue(text.contains("activity.sqlite"), name)
            XCTAssertTrue(text.contains("physically visible public output") || text.contains("Bound Display is physically visible public output"), name)
            XCTAssertTrue(text.contains("物理可见的公开输出"), name)
            XCTAssertTrue(text.contains("normal first open") || text.contains("one normal first open") || text.contains("普通首次打开") || text.contains("first open"), name)
            XCTAssertTrue(text.contains("普通首次打开") || text.contains("首次打开"), name)
            XCTAssertTrue(text.contains(notarizationURL), name)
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
            XCTAssertTrue(text.contains("Developer ID"), name)
            XCTAssertTrue(text.contains("notarized") || text.contains("notarization"), name)
            XCTAssertTrue(text.contains("staple") || text.contains("stapled"), name)
            XCTAssertTrue(text.contains("codesign"), name)
            XCTAssertTrue(text.contains("spctl"), name)
            XCTAssertTrue(text.contains("stapler"), name)
            XCTAssertTrue(text.contains("公证"), name)
            XCTAssertTrue(text.contains("local non-release") || text.contains("Local non-release"), name)
            XCTAssertTrue(text.contains("本地非发布"), name)
            XCTAssertTrue(text.contains("do not grant Full Disk Access") || text.contains("Do not grant Full Disk Access"), name)
            XCTAssertTrue(text.contains("不要授予完全磁盘访问权限"), name)
            XCTAssertTrue(text.contains("does not claim Release Ready") || text.contains("不宣称 Release Ready") || text.contains("不宣称已签名"), name)
            XCTAssertFalse(text.contains("The app is unsigned and not notarized"), name)
            XCTAssertFalse(text.contains("该应用未签名且未公证"), name)
            XCTAssertFalse(text.contains("GitHub assets are unsigned"), name)
            XCTAssertFalse(text.contains("GitHub 资源未签名"), name)
            XCTAssertFalse(text.contains("Open Anyway"), name)
            XCTAssertFalse(text.contains("仍要打开"), name)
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
        XCTAssertTrue(readme.contains("does not claim the current candidate is signed"))
        XCTAssertTrue(readme.contains("当前候选不宣称已签名"))
        XCTAssertFalse(readme.contains("0.1.0-rc.2 is signed"))
        XCTAssertFalse(readme.contains("rc.2 已签名"))
    }

    func testOfficialDistributionContractIsSignedNotarizedAndGated() throws {
        let spec = try read("docs/specs/usageink-v1.md")
        let adr = try read("docs/adr/0003-verification-installation-and-release-gates.md")
        let checklist = try read("docs/release-acceptance/CHECKLIST.md")
        let evidence = try read("docs/release-evidence/TEMPLATE.md")
        let physical = try read("docs/release-evidence/PHYSICAL-SCRIPT.md")
        let matrix = try read("docs/release-compatibility/MATRIX.md")
        let notes = try read("docs/release-notes/TEMPLATE.md")
        let disclosure = ReleaseDisclosures.bilingualText

        for (name, text) in [
            ("spec", spec),
            ("adr", adr),
            ("checklist", checklist),
            ("evidence", evidence),
            ("physical", physical),
            ("matrix", matrix),
            ("notes", notes),
            ("disclosure", disclosure),
        ] {
            XCTAssertTrue(text.contains("Developer ID"), name)
            XCTAssertTrue(
                text.contains("notarized") || text.contains("notarization") || text.contains("Notarizing"),
                name
            )
            XCTAssertTrue(text.contains("staple") || text.contains("stapled") || text.contains("Stapling"), name)
            XCTAssertFalse(text.contains("/Users/"), name)
            XCTAssertFalse(text.contains("paaatrickfu@gmail.com"), name)
            XCTAssertFalse(text.contains("github_pat_"), name)
            XCTAssertFalse(text.contains("NOTARIZATION_PASSWORD"), name)
        }

        XCTAssertTrue(spec.contains("Official GitHub Release signing, Apple notarization, and stapling are in scope"))
        XCTAssertTrue(spec.contains("App Store distribution"))
        XCTAssertFalse(spec.contains("signed/notarized/App Store distribution"))
        XCTAssertTrue(spec.contains("Hardened Runtime"))
        XCTAssertTrue(spec.contains("local non-release builds are not official distribution"))
        XCTAssertTrue(spec.contains("missing Developer ID signature, Apple notarization, or staple"))
        XCTAssertFalse(spec.contains("missing bilingual official unsigned path"))

        XCTAssertTrue(adr.contains("Signed installation and removal"))
        XCTAssertFalse(adr.contains("does not promise a signed/notarized distribution"))
        XCTAssertTrue(adr.contains("MUST NOT be presented as the official GitHub Release path"))
        XCTAssertTrue(adr.contains("MUST record Developer ID signing, Apple notarization, and stapling as pass"))
        XCTAssertFalse(adr.contains("explicitly state no Developer ID signing and no notarization"))
        XCTAssertTrue(adr.contains("failed `codesign`/`spctl`/`stapler` assessment") || adr.contains("failed `codesign`"))

        XCTAssertFalse(checklist.contains("signing/notarization (out of scope)"))
        XCTAssertTrue(checklist.contains("Developer ID signing, Apple notarization, and stapling"))
        XCTAssertTrue(checklist.contains("this tree does not claim current assets are signed"))
        XCTAssertTrue(checklist.contains("AC6"))
        XCTAssertTrue(checklist.contains("waiting on AC1–AC6"))
        XCTAssertFalse(checklist.contains("waiting on AC1–AC4"))
        XCTAssertTrue(checklist.contains("unsigned local/CI package is not this evidence"))
        XCTAssertTrue(checklist.contains("Open Anyway are not this gate"))
        XCTAssertTrue(checklist.contains("certificate subject, Team ID, keychain path, notarization credential"))
        XCTAssertTrue(checklist.contains("BLOCKED"))

        XCTAssertTrue(spec.contains("build Developer ID signed, Apple notarized, and stapled assets once"))
        XCTAssertTrue(spec.contains("Unsigned local/CI package output and Privacy & Security Open Anyway are not this evidence"))
        XCTAssertTrue(spec.contains("certificate subject, Team ID, keychain path, notarization credential"))

        XCTAssertTrue(adr.contains("build Developer ID signed, Apple notarized, and stapled assets once from that tag"))
        XCTAssertTrue(adr.contains("unsigned local/CI package output is not this evidence"))
        XCTAssertTrue(adr.contains("certificate subject, Team ID, keychain path, Apple ID, notarization credential"))
        XCTAssertTrue(adr.contains("unsigned local/CI package output and Privacy & Security Open Anyway are not this gate"))

        XCTAssertTrue(evidence.contains("Developer ID signing: required pass"))
        XCTAssertTrue(evidence.contains("Apple notarization: required pass"))
        XCTAssertTrue(evidence.contains("Stapling: required pass"))
        XCTAssertTrue(evidence.contains("scripts/package-signed-release.sh"))
        XCTAssertTrue(evidence.contains("MUST NOT be attached as GitHub Release evidence"))
        XCTAssertTrue(evidence.contains("certificate subject, Team ID, keychain path, notarization credential"))
        XCTAssertFalse(evidence.contains("No Developer ID signing"))
        XCTAssertFalse(evidence.contains("No notarization"))

        XCTAssertTrue(physical.contains("Developer ID signed, Apple notarized, and stapled"))
        XCTAssertFalse(physical.contains("Open Anyway"))
        XCTAssertTrue(matrix.contains("Developer ID signed, notarized, stapled"))
        XCTAssertFalse(matrix.contains("Open Anyway"))

        XCTAssertFalse(notes.contains("Unsigned Universal GitHub assets"))
        XCTAssertFalse(notes.contains("The app is unsigned and not notarized"))
        XCTAssertTrue(disclosure.contains("Official GitHub Release assets are Developer ID signed"))
        XCTAssertTrue(disclosure.contains("Local non-release builds"))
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


    func testReleaseTagNameAllowlistRejectsInjectionAndUnknownNames() throws {
        let script = root.appendingPathComponent("scripts/release-tag-name.sh").path
        for allowed in ["0.1.0", "0.1.0-rc.1", "0.1.0-rc.12"] {
            let result = try run(script, [allowed])
            XCTAssertEqual(result.status, 0, allowed + result.output)
            XCTAssertEqual(result.output.trimmingCharacters(in: .whitespacesAndNewlines), allowed)
        }
        let rejected = [
            "0.1.0-rc.0",
            "0.1.0-rc.01",
            "1.0.0",
            "0.1.0-rc.1;rm",
            "--output=/tmp",
            "-n",
            "0.1.0-rc.1$(whoami)",
            "0.1.0-rc.1\n--help",
            "0.1.0-rc.1\n0.1.0",
            "v0.1.0",
        ]
        for name in rejected {
            let result = try run(script, [name])
            XCTAssertNotEqual(result.status, 0, name)
        }
        let newline = try run(
            script,
            [],
            extraEnv: ["USAGEINK_TAG": "0.1.0-rc.1\n--help"]
        )
        XCTAssertNotEqual(newline.status, 0, newline.output)
    }

    func testValidateReleaseTagRequiresAnnotatedTagOnTheSameCommit() throws {
        let repo = try makeGitRepo()
        let env = ["USAGEINK_GIT_ROOT": repo.path, "USAGEINK_FETCH_TAGS": "0", "USAGEINK_CHECKOUT_TAG": "0"]
        let validate = root.appendingPathComponent("scripts/validate-release-tag.sh").path

        var result = try run(validate, [], extraEnv: env.merging(["USAGEINK_TAG": "0.1.0-rc.1"], uniquingKeysWith: { _, new in new }))
        XCTAssertNotEqual(result.status, 0, "missing tag should fail: \(result.output)")

        try runGit(repo, ["tag", "0.1.0-rc.1"])
        result = try run(validate, [], extraEnv: env.merging(["USAGEINK_TAG": "0.1.0-rc.1"], uniquingKeysWith: { _, new in new }))
        XCTAssertNotEqual(result.status, 0, "lightweight tag should fail: \(result.output)")
        XCTAssertTrue(result.output.contains("lightweight") || result.output.contains("non-annotated"), result.output)

        try runGit(repo, ["tag", "-d", "0.1.0-rc.1"])
        try runGit(repo, ["tag", "-a", "0.1.0-rc.1", "-m", "candidate"])
        let tagged = try runGit(repo, ["rev-parse", "HEAD"]).output.trimmingCharacters(in: .whitespacesAndNewlines)
        result = try run(validate, [], extraEnv: env.merging([
            "USAGEINK_TAG": "0.1.0-rc.1",
            "USAGEINK_CHECKOUT_TAG": "1",
            "USAGEINK_ALLOWED_COMMIT": tagged,
        ], uniquingKeysWith: { _, new in new }))
        XCTAssertEqual(result.status, 0, result.output)

        result = try run(validate, [], extraEnv: env.merging([
            "USAGEINK_TAG": "0.1.0-rc.1",
            "USAGEINK_CHECKOUT_TAG": "1",
            "USAGEINK_ALLOWED_COMMIT": "",
        ], uniquingKeysWith: { _, new in new }))
        XCTAssertNotEqual(result.status, 0, "empty allowed commit must fail: \(result.output)")
        XCTAssertTrue(result.output.contains("missing allowed commit"), result.output)

        try runGit(repo, ["commit", "--allow-empty", "-m", "later"])
        let later = try runGit(repo, ["rev-parse", "HEAD"]).output.trimmingCharacters(in: .whitespacesAndNewlines)
        result = try run(validate, [], extraEnv: env.merging([
            "USAGEINK_TAG": "0.1.0-rc.1",
            "USAGEINK_CHECKOUT_TAG": "1",
            "USAGEINK_ALLOWED_COMMIT": later,
        ], uniquingKeysWith: { _, new in new }))
        XCTAssertNotEqual(result.status, 0, "tag on another commit must fail: \(result.output)")
        XCTAssertTrue(result.output.contains("not allowed commit"), result.output)
    }

    func testReleaseDispatchKeepsRunShaAndRejectsHistoricalTag() throws {
        let workflow = try read(".github/workflows/release.yml")
        XCTAssertFalse(workflow.contains("unset USAGEINK_ALLOWED_COMMIT"))
        XCTAssertTrue(workflow.contains("USAGEINK_ALLOWED_COMMIT: ${{ github.sha }}"))

        let repo = try makeGitRepo()
        try runGit(repo, ["tag", "-a", "0.1.0-rc.1", "-m", "candidate"])
        let tagged = try runGit(repo, ["rev-parse", "HEAD"]).output.trimmingCharacters(in: .whitespacesAndNewlines)
        try runGit(repo, ["commit", "--allow-empty", "-m", "later"])
        let later = try runGit(repo, ["rev-parse", "HEAD"]).output.trimmingCharacters(in: .whitespacesAndNewlines)

        let resolve = """
        set -eu
        if [ "$EVENT_NAME" = "workflow_dispatch" ]; then
          export USAGEINK_TAG
        else
          USAGEINK_TAG="$REF_NAME"
          export USAGEINK_TAG
        fi
        export USAGEINK_ALLOWED_COMMIT
        test -n "$USAGEINK_ALLOWED_COMMIT"
        USAGEINK_FETCH_TAGS=0 USAGEINK_CHECKOUT_TAG=1 ./scripts/validate-release-tag.sh
        """
        var result = try run("/bin/sh", ["-c", resolve], extraEnv: [
            "EVENT_NAME": "workflow_dispatch",
            "USAGEINK_TAG": "0.1.0-rc.1",
            "REF_NAME": "main",
            "USAGEINK_ALLOWED_COMMIT": later,
            "USAGEINK_GIT_ROOT": repo.path,
        ])
        XCTAssertNotEqual(result.status, 0, result.output)
        XCTAssertTrue(result.output.contains("not allowed commit"), result.output)
        XCTAssertEqual(later.count, 40)

        result = try run("/bin/sh", ["-c", resolve], extraEnv: [
            "EVENT_NAME": "workflow_dispatch",
            "USAGEINK_TAG": "0.1.0-rc.1",
            "REF_NAME": "main",
            "USAGEINK_ALLOWED_COMMIT": tagged,
            "USAGEINK_GIT_ROOT": repo.path,
        ])
        XCTAssertEqual(result.status, 0, result.output)
    }

    func testAttachDraftReleaseCreatesDraftAndRefusesPublishedOrImmutable() throws {
        let (dist, apple) = try makeReleaseDist(tag: "0.1.0-rc.1")
        let fake = try installFakeGh()
        var appleEnv = apple.env()
        appleEnv["USAGEINK_DEVELOPMENT_TEAM"] = "ABCD123456"

        var result = try runAttach(
            tag: "0.1.0-rc.1", dist: dist, fake: fake, mode: "missing", extraEnv: appleEnv
        )
        XCTAssertEqual(result.status, 0, result.output)
        XCTAssertTrue(fake.logText().contains("release create"), fake.logText())
        XCTAssertTrue(fake.logText().contains("--draft"), fake.logText())
        XCTAssertFalse(fake.logText().contains("--clobber"), fake.logText())

        fake.resetLog()
        result = try runAttach(
            tag: "0.1.0-rc.1", dist: dist, fake: fake, mode: "draft", extraEnv: appleEnv
        )
        XCTAssertEqual(result.status, 0, result.output)
        XCTAssertTrue(fake.logText().contains("release upload"), fake.logText())
        XCTAssertTrue(fake.logText().contains("--clobber"), fake.logText())
        XCTAssertFalse(fake.logText().contains("release create"), fake.logText())

        fake.resetLog()
        result = try runAttach(
            tag: "0.1.0-rc.1", dist: dist, fake: fake, mode: "published", extraEnv: appleEnv
        )
        XCTAssertNotEqual(result.status, 0, result.output)
        XCTAssertTrue(result.output.contains("published"), result.output)
        XCTAssertFalse(fake.logText().contains("release upload"), fake.logText())
        XCTAssertFalse(fake.logText().contains("release create"), fake.logText())
        XCTAssertFalse(fake.logText().contains("--clobber"), fake.logText())

        fake.resetLog()
        result = try runAttach(
            tag: "0.1.0-rc.1", dist: dist, fake: fake, mode: "immutable", extraEnv: appleEnv
        )
        XCTAssertNotEqual(result.status, 0, result.output)
        XCTAssertTrue(result.output.contains("immutable"), result.output)
        XCTAssertFalse(fake.logText().contains("release upload"), fake.logText())
        XCTAssertFalse(fake.logText().contains("--clobber"), fake.logText())

        fake.resetLog()
        result = try runAttach(
            tag: "0.1.0-rc.1",
            dist: dist,
            fake: fake,
            mode: "missing",
            extraEnv: appleEnv.merging(["FAKE_GH_CREATE_FAIL": "1"], uniquingKeysWith: { _, new in new })
        )
        XCTAssertNotEqual(result.status, 0, result.output)
        XCTAssertTrue(fake.logText().contains("release create"), fake.logText())
        XCTAssertTrue(fake.logText().contains("--draft"), fake.logText())
        XCTAssertFalse(fake.logText().contains("release edit"), fake.logText())
    }

    func testCIPackageGateFailsDirtyAndCISkip() throws {
        let repo = try makeGitRepo()
        let gate = root.appendingPathComponent("scripts/ci-package-gate.sh").path
        let clean = try run(gate, [], extraEnv: [
            "USAGEINK_GATE_ROOT": repo.path,
            "USAGEINK_SKIP_PACKAGE": "0",
            "CI": "true",
        ])
        XCTAssertEqual(clean.status, 0, clean.output)
        XCTAssertTrue(clean.output.contains("package=ok-ready"), clean.output)

        try "dirty".write(to: repo.appendingPathComponent("dirt.txt"), atomically: true, encoding: .utf8)
        let dirtyCI = try run(gate, [], extraEnv: [
            "USAGEINK_GATE_ROOT": repo.path,
            "USAGEINK_SKIP_PACKAGE": "0",
            "CI": "true",
        ])
        XCTAssertNotEqual(dirtyCI.status, 0, dirtyCI.output)
        XCTAssertTrue(dirtyCI.output.contains("package=dirty-fail"), dirtyCI.output)

        let skipCI = try run(gate, [], extraEnv: [
            "USAGEINK_GATE_ROOT": repo.path,
            "USAGEINK_SKIP_PACKAGE": "1",
            "CI": "true",
        ])
        XCTAssertNotEqual(skipCI.status, 0, skipCI.output)
        XCTAssertTrue(skipCI.output.contains("package=skip-forbidden-in-ci"), skipCI.output)
        XCTAssertFalse(skipCI.output.contains("package=skipped-dirty"))
    }

    func testPublishedVerifyChecksLocalChecksumsAndRejectsSourceArchives() throws {
        let dist = uniqueTemp()
        let zip = dist.appendingPathComponent("UsageInk-0.1.0.app.zip")
        try Data("payload".utf8).write(to: zip)
        let hashResult = try run("/usr/bin/shasum", ["-a", "256", zip.lastPathComponent], extraEnv: [:], directory: dist)
        XCTAssertEqual(hashResult.status, 0, hashResult.output)
        try hashResult.output.write(to: dist.appendingPathComponent("SHA256SUMS"), atomically: true, encoding: .utf8)
        try "evidence".write(
            to: dist.appendingPathComponent("release-evidence-0.1.0.md"),
            atomically: true,
            encoding: .utf8
        )
        let fake = try installFakeGh()
        let verify = root.appendingPathComponent("scripts/verify-published-release.sh").path

        let ok = try run(verify, ["0.1.0", dist.path], extraEnv: fake.env(mode: "published"))
        XCTAssertEqual(ok.status, 0, ok.output)
        XCTAssertTrue(fake.logText().contains("release verify"), fake.logText())
        XCTAssertTrue(fake.logText().contains("verify-asset"), fake.logText())

        fake.resetLog()
        try Data("tampered".utf8).write(to: zip)
        let mismatch = try run(verify, ["0.1.0", dist.path], extraEnv: fake.env(mode: "published"))
        XCTAssertNotEqual(mismatch.status, 0, mismatch.output)
        XCTAssertFalse(fake.logText().contains("verify-asset"), fake.logText())
        XCTAssertFalse(fake.logText().contains("release verify\n") || fake.logText().hasPrefix("release verify "), fake.logText())

        try Data("payload".utf8).write(to: zip)
        fake.resetLog()
        try Data("source".utf8).write(to: dist.appendingPathComponent("repo-0.1.0.tar.gz"))
        let source = try run(verify, ["0.1.0", dist.path], extraEnv: fake.env(mode: "published"))
        XCTAssertNotEqual(source.status, 0, source.output)
        XCTAssertTrue(source.output.contains("source archive"), source.output)
        XCTAssertFalse(fake.logText().contains("verify-asset"), fake.logText())

        try FileManager.default.removeItem(at: dist.appendingPathComponent("repo-0.1.0.tar.gz"))
        fake.resetLog()
        try Data("sourcezip".utf8).write(to: dist.appendingPathComponent("source.zip"))
        let sourceZip = try run(verify, ["0.1.0", dist.path], extraEnv: fake.env(mode: "published"))
        XCTAssertNotEqual(sourceZip.status, 0, sourceZip.output)
        XCTAssertTrue(sourceZip.output.contains("non-app zip") || sourceZip.output.contains("source archive"), sourceZip.output)
        XCTAssertFalse(fake.logText().contains("verify-asset"), fake.logText())
    }


    func testIssue25AcceptanceArtifactsStayPreparedAndBlocked() throws {
        let checklist = try read("docs/release-acceptance/CHECKLIST.md")
        XCTAssertTrue(checklist.contains("does not claim Release Ready"))
        XCTAssertTrue(checklist.contains("PREPARED"))
        XCTAssertTrue(checklist.contains("BLOCKED"))
        for needle in [
            "EPD-nRF5",
            "UC8176",
            "sourcePermissionDenied",
            "wakeup_pin",
            "0.1.0",
            "immutable",
            "Do not create tags",
            "waiting on AC1–AC6",
            "unsigned local/CI package is not this evidence",
        ] {
            XCTAssertTrue(checklist.contains(needle), needle)
        }
        XCTAssertFalse(checklist.contains("Release Ready: yes"))

        let matrix = try read("docs/release-compatibility/MATRIX.md")
        XCTAssertTrue(matrix.contains("arm64"))
        XCTAssertTrue(matrix.contains("x86_64"))
        XCTAssertTrue(matrix.contains("14.x") || matrix.contains("macOS 14"))
        XCTAssertTrue(matrix.contains("unverified"))
        XCTAssertTrue(matrix.contains("BLOCKED"))
        XCTAssertTrue(matrix.contains("does not claim Release Ready"))

        let physical = try read("docs/release-evidence/PHYSICAL-SCRIPT.md")
        for needle in [
            "black then red",
            "rle=1",
            "Bluetooth",
            "sourcePermissionDenied",
            "sleep and wake",
            "MSB-left",
            "1=white",
            "0=red",
            "0x06",
            "0x92",
            "0x99",
            "wakeup_pin",
            "ADR 0001",
            "BLOCKED",
        ] {
            XCTAssertTrue(physical.contains(needle), needle)
        }
        XCTAssertFalse(physical.contains("Release Ready: yes"))

        let template = try read("docs/release-evidence/TEMPLATE.md")
        XCTAssertTrue(template.contains("Gate status"))
        XCTAssertTrue(template.contains("BLOCKED"))
        XCTAssertTrue(template.contains("PREPARED"))
        XCTAssertTrue(template.contains("immutable"))
    }

    func testCIDoesNotInvokeRealCodexSmoke() throws {
        let ci = try read("scripts/ci.sh")
        XCTAssertTrue(ci.contains("privacy-scan-evidence.sh"))
        XCTAssertFalse(ci.contains("run-real-codex-smoke.sh"))
        XCTAssertFalse(ci.contains("--allow-real-codex"))
        XCTAssertTrue(ci.contains("Release Ready is not claimed") || ci.contains("releaseReady=false"))
    }

    func testAcceptanceStatusNeverClaimsReleaseReady() throws {
        let result = try run(root.appendingPathComponent("scripts/acceptance-status.sh").path, [])
        XCTAssertEqual(result.status, 0, result.output)
        XCTAssertTrue(result.output.contains("Release Ready: no"), result.output)
        XCTAssertTrue(result.output.contains("preparation_status: PREPARED"), result.output)
        XCTAssertTrue(result.output.contains("physical_tuple: BLOCKED"), result.output)
        XCTAssertTrue(result.output.contains("real_signed_in_codex_smoke: BLOCKED"), result.output)
        XCTAssertTrue(result.output.contains("github_immutable_release: BLOCKED"), result.output)
        XCTAssertTrue(result.output.contains("signed_notarized_stapled: BLOCKED"), result.output)
        XCTAssertTrue(result.output.contains("ordinary_first_open: BLOCKED"), result.output)
        XCTAssertFalse(result.output.contains("gatekeeper_open_anyway"), result.output)
        let statusScript = try read("scripts/acceptance-status.sh")
        XCTAssertTrue(statusScript.contains("signed_notarized_stapled: BLOCKED"))
        XCTAssertTrue(statusScript.contains("ordinary_first_open: BLOCKED"))
        XCTAssertFalse(statusScript.contains("gatekeeper_open_anyway"))
        XCTAssertTrue(result.output.contains("automation_synthetic_ci: PREPARED"), result.output)
        XCTAssertFalse(result.output.contains("Release Ready: yes"), result.output)
        XCTAssertFalse(result.output.contains("/Users/"), result.output)
        XCTAssertFalse(result.output.contains(NSHomeDirectory()), result.output)
    }

    func testRealCodexSmokeRefusesWithoutOptIn() throws {
        let result = try run(root.appendingPathComponent("scripts/run-real-codex-smoke.sh").path, [])
        XCTAssertEqual(result.status, 2, result.output)
        XCTAssertTrue(result.output.contains("refusing to touch a real Codex binary"), result.output)
    }

    func testRealCodexSmokeRecordsBoundedFieldsForFakeSignedInBinary() throws {
        let fake = try makeFakeCodex(mode: "signed-in")
        let outputFile = uniqueTemp().appendingPathComponent("smoke.md")
        let result = try run(
            root.appendingPathComponent("scripts/run-real-codex-smoke.sh").path,
            ["--fake-codex", fake.path, "--output", outputFile.path]
        )
        XCTAssertEqual(result.status, 0, result.output)
        let text = try String(contentsOf: outputFile, encoding: .utf8)
        XCTAssertEqual(text, result.output)
        XCTAssertTrue(text.contains("result: pass"), text)
        XCTAssertTrue(text.contains("classification: pass"), text)
        XCTAssertTrue(text.contains("source: fake"), text)
        XCTAssertFalse(text.contains("source: discovered-opt-in"), text)
        XCTAssertTrue(text.contains("codex_version: 0.147.0"), text)
        XCTAssertTrue(text.contains("probe: pass"), text)
        XCTAssertTrue(text.contains("schema: pass"), text)
        XCTAssertTrue(text.contains("- initialize: present"), text)
        XCTAssertTrue(text.contains("- initialized: sent"), text)
        XCTAssertTrue(text.contains("- account/read: present"), text)
        XCTAssertTrue(text.contains("- account/rateLimits/read: present"), text)
        XCTAssertTrue(text.contains("- account.account: present"), text)
        XCTAssertTrue(text.contains("- windows.primary: present"), text)
        XCTAssertTrue(text.contains("Release Ready: no"), text)
        XCTAssertFalse(text.contains("Release Ready: yes"), text)
        XCTAssertFalse(text.contains("user@example.com"), text)
        XCTAssertFalse(text.contains("codexHome"), text)
        XCTAssertFalse(text.contains("usedPercent"), text)
        XCTAssertFalse(text.contains("/forbidden/"), text)
        XCTAssertFalse(text.contains(fake.path), text)
        XCTAssertFalse(text.contains("/Users/"), text)
        XCTAssertFalse(text.contains(NSHomeDirectory()), text)
    }

    func testRealCodexSmokeBlocksUnsignedInFakeBinary() throws {
        let fake = try makeFakeCodex(mode: "auth-required")
        let result = try run(
            root.appendingPathComponent("scripts/run-real-codex-smoke.sh").path,
            ["--fake-codex", fake.path]
        )
        XCTAssertEqual(result.status, 3, result.output)
        XCTAssertTrue(result.output.contains("result: blocked"), result.output)
        XCTAssertTrue(result.output.contains("classification: authRequired"), result.output)
        XCTAssertTrue(result.output.contains("source: fake"), result.output)
        XCTAssertTrue(result.output.contains("account.account: null"), result.output)
        XCTAssertTrue(result.output.contains("Release Ready: no"), result.output)
        XCTAssertFalse(result.output.contains(fake.path), result.output)
        XCTAssertFalse(result.output.contains("user@example.com"), result.output)
    }

    func testRealCodexSmokeAllowListCanDiscoverWithoutPrintingPath() throws {
        let fake = try makeFakeCodex(mode: "signed-in")
        let bin = uniqueTemp()
        let discovered = bin.appendingPathComponent("codex")
        try FileManager.default.copyItem(at: fake, to: discovered)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: discovered.path)
        let result = try run(
            root.appendingPathComponent("scripts/run-real-codex-smoke.sh").path,
            ["--allow-real-codex"],
            extraEnv: [
                "PATH": bin.path + ":" + (ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin"),
                "USAGEINK_CODEX_SKIP_STANDARD_PATHS": "1",
                "HOME": uniqueTemp().path,
            ]
        )
        XCTAssertEqual(result.status, 0, result.output)
        XCTAssertTrue(result.output.contains("result: pass"), result.output)
        XCTAssertTrue(result.output.contains("source: discovered-opt-in"), result.output)
        XCTAssertFalse(result.output.contains("source: fake"), result.output)
        XCTAssertFalse(result.output.contains(discovered.path), result.output)
        XCTAssertFalse(result.output.contains(bin.path), result.output)
    }

    func testPrivacyScanRejectsSecretsAndAcceptsBoundedEvidence() throws {
        let scan = root.appendingPathComponent("scripts/privacy-scan-evidence.sh").path
        let clean = try run(scan, [])
        XCTAssertEqual(clean.status, 0, clean.output)
        XCTAssertTrue(clean.output.contains("privacy-scan: pass"), clean.output)
        XCTAssertTrue(clean.output.contains("Release Ready: no"), clean.output)

        let dirty = uniqueTemp().appendingPathComponent("leak.md")
        try """
        account email user@example.com
        path /Users/nobody/.codex
        Authorization: Bearer secret
        """.write(to: dirty, atomically: true, encoding: .utf8)
        let leaked = try run(scan, [dirty.path])
        XCTAssertNotEqual(leaked.status, 0, leaked.output)
        XCTAssertTrue(leaked.output.contains("privacy-scan: fail"), leaked.output)
        XCTAssertTrue(leaked.output.contains("Release Ready: no"), leaked.output)
        XCTAssertTrue(leaked.output.contains("blocked: email"), leaked.output)
        XCTAssertTrue(leaked.output.contains("blocked: path"), leaked.output)
        XCTAssertTrue(leaked.output.contains("blocked: token"), leaked.output)
        XCTAssertFalse(leaked.output.contains("user@example.com"), leaked.output)
        XCTAssertFalse(leaked.output.contains("/Users/nobody"), leaked.output)
        XCTAssertFalse(leaked.output.contains("Bearer secret"), leaked.output)
        XCTAssertFalse(leaked.output.contains(dirty.path), leaked.output)
        XCTAssertFalse(leaked.output.contains(NSHomeDirectory()), leaked.output)
    }

    func testPrivacyScanRejectsSigningSecretsAndAllowsProhibitionLanguage() throws {
        let scan = root.appendingPathComponent("scripts/privacy-scan-evidence.sh").path
        let base = uniqueTemp()
        try """
        MUST NOT record certificate subject, Team ID, keychain path, Apple ID, or notarization credentials.
        不得记录 certificate subject、Team ID、keychain path 或 notarization credential
        Record status only; no certificate subject, Team ID, keychain path, Apple ID, or notarization credential
        """.write(to: base.appendingPathComponent("prohibition.md"), atomically: true, encoding: .utf8)
        let allowed = try run(scan, [base.appendingPathComponent("prohibition.md").path])
        XCTAssertEqual(allowed.status, 0, allowed.output)
        XCTAssertTrue(allowed.output.contains("privacy-scan: pass"), allowed.output)
        XCTAssertTrue(allowed.output.contains("Release Ready: no"), allowed.output)

        try "Authority=Developer ID Application: Example Developer (ABCD123456)\n".write(
            to: base.appendingPathComponent("cert.md"),
            atomically: true,
            encoding: .utf8
        )
        try "TeamIdentifier=ABCD123456\n".write(
            to: base.appendingPathComponent("team.md"),
            atomically: true,
            encoding: .utf8
        )
        try "signed UsageInk.app identity=Developer ID Application team=ABCD123456\n".write(
            to: base.appendingPathComponent("sign-out.md"),
            atomically: true,
            encoding: .utf8
        )
        try "--keychain /Library/Keychains/login.keychain-db\n".write(
            to: base.appendingPathComponent("keychain.md"),
            atomically: true,
            encoding: .utf8
        )
        try """
        --apple-id operator@example.com --password aaaa-bbbb-cccc-dddd
        NOTARIZATION_PASSWORD=s3cret
        """.write(to: base.appendingPathComponent("notary.md"), atomically: true, encoding: .utf8)

        let leaked = try run(scan, [base.path])
        XCTAssertNotEqual(leaked.status, 0, leaked.output)
        XCTAssertTrue(leaked.output.contains("privacy-scan: fail"), leaked.output)
        XCTAssertTrue(leaked.output.contains("blocked: certificate-subject"), leaked.output)
        XCTAssertTrue(leaked.output.contains("blocked: team-id"), leaked.output)
        XCTAssertTrue(leaked.output.contains("blocked: keychain"), leaked.output)
        XCTAssertTrue(leaked.output.contains("blocked: notary-credential"), leaked.output)
        XCTAssertTrue(leaked.output.contains("cert.md"), leaked.output)
        XCTAssertTrue(leaked.output.contains("team.md"), leaked.output)
        XCTAssertTrue(leaked.output.contains("sign-out.md"), leaked.output)
        XCTAssertTrue(leaked.output.contains("keychain.md"), leaked.output)
        XCTAssertTrue(leaked.output.contains("notary.md"), leaked.output)
        XCTAssertTrue(leaked.output.contains("Release Ready: no"), leaked.output)
        XCTAssertFalse(leaked.output.contains("Example Developer"), leaked.output)
        XCTAssertFalse(leaked.output.contains("ABCD123456"), leaked.output)
        XCTAssertFalse(leaked.output.contains("login.keychain-db"), leaked.output)
        XCTAssertFalse(leaked.output.contains("/Library/Keychains"), leaked.output)
        XCTAssertFalse(leaked.output.contains("operator@example.com"), leaked.output)
        XCTAssertFalse(leaked.output.contains("aaaa-bbbb-cccc-dddd"), leaked.output)
        XCTAssertFalse(leaked.output.contains("s3cret"), leaked.output)
        XCTAssertFalse(leaked.output.contains(base.path), leaked.output)
        XCTAssertFalse(leaked.output.contains(NSHomeDirectory()), leaked.output)
    }

    func testPrivacyScanAdversarialTraversalAndEncodings() throws {
        let scan = root.appendingPathComponent("scripts/privacy-scan-evidence.sh").path
        let base = uniqueTemp()
        let fm = FileManager.default
        try "safe text\n".write(to: base.appendingPathComponent("inner.txt"), atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(
            atPath: base.appendingPathComponent("inside-link").path,
            withDestinationPath: "inner.txt"
        )
        try "contact user@example.com\n".write(
            to: base.appendingPathComponent("secret-inner.txt"),
            atomically: true,
            encoding: .utf8
        )
        try fm.createSymbolicLink(
            atPath: base.appendingPathComponent("inside-secret").path,
            withDestinationPath: "secret-inner.txt"
        )
        try fm.createSymbolicLink(
            atPath: base.appendingPathComponent("escape-link").path,
            withDestinationPath: "/etc/passwd"
        )
        try fm.createSymbolicLink(
            atPath: base.appendingPathComponent("dangling-link").path,
            withDestinationPath: "missing-target"
        )
        try fm.createSymbolicLink(
            atPath: base.appendingPathComponent("loop-a").path,
            withDestinationPath: "loop-b"
        )
        try fm.createSymbolicLink(
            atPath: base.appendingPathComponent("loop-b").path,
            withDestinationPath: "loop-a"
        )
        try writeUTF16(
            base.appendingPathComponent("utf16le.bin"),
            text: "user@example.com",
            littleEndian: true,
            bom: false
        )
        try writeUTF16(
            base.appendingPathComponent("utf16be.bin"),
            text: "user@example.com",
            littleEndian: false,
            bom: false
        )
        try writeUTF16(
            base.appendingPathComponent("utf16le-bom.bin"),
            text: "user@example.com",
            littleEndian: true,
            bom: true
        )
        try "user@\nexample.com\n".write(
            to: base.appendingPathComponent("split-email.txt"),
            atomically: true,
            encoding: .utf8
        )
        try "/tmp/\nleak-dir\n".write(
            to: base.appendingPathComponent("split-path.txt"),
            atomically: true,
            encoding: .utf8
        )
        try "user&#64;example.com\n&#47;tmp&#47;x\n".write(
            to: base.appendingPathComponent("html.txt"),
            atomically: true,
            encoding: .utf8
        )
        let gz = base.appendingPathComponent("payload.gz")
        let gzipped = try run("/usr/bin/python3", [
            "-c",
            "import gzip,sys; open(sys.argv[1],'wb').write(gzip.compress(b'user@example.com\\n'))",
            gz.path,
        ])
        XCTAssertEqual(gzipped.status, 0, gzipped.output)
        try Data([0, 1, 2, 255, 254, 0, 7]).write(to: base.appendingPathComponent("unknown.bin"))
        try "do not copy ~/.codex\n".write(
            to: base.appendingPathComponent("tilde.txt"),
            atomically: true,
            encoding: .utf8
        )
        try "log in /tmp/abc\n".write(
            to: base.appendingPathComponent("tmp.txt"),
            atomically: true,
            encoding: .utf8
        )
        try "user@example.com\n".write(
            to: base.appendingPathComponent("-n"),
            atomically: true,
            encoding: .utf8
        )

        let inside = try run(scan, [base.appendingPathComponent("inside-link").path])
        XCTAssertEqual(inside.status, 0, inside.output)

        let result = try run(scan, [base.path])
        XCTAssertNotEqual(result.status, 0, result.output)
        let output = result.output
        XCTAssertTrue(output.contains("privacy-scan: fail"), output)
        XCTAssertTrue(output.contains("blocked: escape"), output)
        XCTAssertTrue(output.contains("escape-link"), output)
        XCTAssertTrue(output.contains("dangling-link"), output)
        XCTAssertTrue(output.contains("loop-a"), output)
        XCTAssertTrue(output.contains("loop-b"), output)
        XCTAssertTrue(output.contains("utf16le.bin"), output)
        XCTAssertTrue(output.contains("utf16be.bin"), output)
        XCTAssertTrue(output.contains("utf16le-bom.bin"), output)
        XCTAssertTrue(output.contains("split-email.txt"), output)
        XCTAssertTrue(output.contains("split-path.txt"), output)
        XCTAssertTrue(output.contains("html.txt"), output)
        XCTAssertTrue(output.contains("payload.gz"), output)
        XCTAssertTrue(output.contains("unknown.bin"), output)
        XCTAssertTrue(output.contains("tilde.txt"), output)
        XCTAssertTrue(output.contains("tmp.txt"), output)
        XCTAssertTrue(output.contains("inside-secret"), output)
        XCTAssertTrue(output.contains("files=-n") || output.contains("-n"), output)
        XCTAssertTrue(output.contains("Release Ready: no"), output)
        XCTAssertFalse(output.contains("user@example.com"), output)
        XCTAssertFalse(output.contains("/etc/passwd"), output)
        XCTAssertFalse(output.contains("missing-target"), output)
        XCTAssertFalse(output.contains(base.path), output)
        XCTAssertFalse(output.contains("/Users/"), output)
        XCTAssertFalse(output.contains(NSHomeDirectory()), output)
        XCTAssertFalse(output.contains("Traceback"), output)
    }

    func testAcceptanceStatusBlocksWhenArtifactsMissing() throws {
        let empty = uniqueTemp()
        let result = try run(
            root.appendingPathComponent("scripts/acceptance-status.sh").path,
            [],
            extraEnv: ["USAGEINK_STATUS_ROOT": empty.path]
        )
        XCTAssertNotEqual(result.status, 0, result.output)
        XCTAssertTrue(result.output.contains("preparation_status: BLOCKED"), result.output)
        XCTAssertTrue(result.output.contains("Release Ready: no"), result.output)
        XCTAssertFalse(result.output.contains("preparation_status: PREPARED"), result.output)
        XCTAssertFalse(result.output.contains("Release Ready: yes"), result.output)
        XCTAssertFalse(result.output.contains(empty.path), result.output)
    }

    func testImmutableVerifierDoesNotRewriteAndReportsBlockedOrPass() throws {
        let fake = try installFakeGh()
        let verify = root.appendingPathComponent("scripts/verify-release-immutable.sh").path

        var result = try run(verify, ["0.1.0"], extraEnv: fake.env(mode: "missing"))
        XCTAssertEqual(result.status, 3, result.output)
        XCTAssertTrue(result.output.contains("exists: no"), result.output)
        XCTAssertTrue(result.output.contains("immutable_result: blocked"), result.output)
        XCTAssertTrue(result.output.contains("Release Ready: no"), result.output)
        XCTAssertFalse(fake.logText().contains("release create"), fake.logText())
        XCTAssertFalse(fake.logText().contains("release upload"), fake.logText())

        fake.resetLog()
        result = try run(verify, ["0.1.0"], extraEnv: fake.env(mode: "published"))
        XCTAssertEqual(result.status, 3, result.output)
        XCTAssertTrue(result.output.contains("isImmutable: false"), result.output)
        XCTAssertTrue(result.output.contains("immutable_result: blocked"), result.output)
        XCTAssertFalse(fake.logText().contains("release upload"), fake.logText())

        fake.resetLog()
        result = try run(verify, ["0.1.0"], extraEnv: fake.env(mode: "published-immutable"))
        XCTAssertEqual(result.status, 0, result.output)
        XCTAssertTrue(result.output.contains("isImmutable: true"), result.output)
        XCTAssertTrue(result.output.contains("immutable_result: pass"), result.output)
        XCTAssertTrue(result.output.contains("AC5: BLOCKED"), result.output)
        XCTAssertTrue(result.output.contains("ac5_same_sha: BLOCKED"), result.output)
        XCTAssertTrue(result.output.contains("ac5_identical_checksums: BLOCKED"), result.output)
        XCTAssertTrue(result.output.contains("ac5_gh_verify: BLOCKED"), result.output)
        XCTAssertTrue(result.output.contains("Release Ready: no"), result.output)
        XCTAssertTrue(fake.logText().contains("release view"), fake.logText())
        XCTAssertFalse(fake.logText().contains("release create"), fake.logText())
        XCTAssertFalse(fake.logText().contains("release upload"), fake.logText())
        XCTAssertFalse(fake.logText().contains("--clobber"), fake.logText())
    }

    func testDraftEvidenceMarksHumanGatesBlocked() throws {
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
        XCTAssertTrue(text.contains("Physical tuple gate: BLOCKED"), text)
        XCTAssertTrue(text.contains("Real Codex smoke: BLOCKED"), text)
        XCTAssertTrue(text.contains("Compatibility rows: BLOCKED"), text)
        XCTAssertTrue(text.contains("Immutable release metadata: unverified / BLOCKED"), text)
        XCTAssertTrue(text.contains("Automated suites/scripts: PREPARED"), text)
        XCTAssertTrue(text.contains("unofficial synthetic; not GitHub Release evidence"), text)
        XCTAssertTrue(text.contains("Developer ID signing: fail / BLOCKED"), text)
        XCTAssertTrue(text.contains("scripts/package-release.sh --version 0.1.0-rc.1"), text)
        XCTAssertFalse(text.contains("Developer ID signing: pass"), text)
        XCTAssertFalse(text.contains("package-signed-release.sh"), text)
        XCTAssertTrue(text.contains("Release Ready: no"), text)
        XCTAssertFalse(text.contains("/Users/"), text)
        let scan = try run(
            root.appendingPathComponent("scripts/privacy-scan-evidence.sh").path,
            [manifestPath.path]
        )
        XCTAssertEqual(scan.status, 0, scan.output)
    }

    func testOfficialEvidenceManifestRecordsVerifiedSigningPass() throws {
        let dist = uniqueTemp()
        let app = try makeAppBundle(architectures: ["arm64", "x86_64"])
        let packed = try run(
            root.appendingPathComponent("scripts/package-release.sh").path,
            ["--version", "0.1.0-rc.1", "--output", dist.path, "--fake-app", app.path]
        )
        XCTAssertEqual(packed.status, 0, packed.output)
        let verify = dist.appendingPathComponent("signed-verify.txt")
        try "signed-ok files=2 notarized=accepted source=Notarized Developer ID\n".write(
            to: verify,
            atomically: true,
            encoding: .utf8
        )
        let manifestPath = dist.appendingPathComponent("release-evidence-0.1.0-rc.1.md")
        let rendered = try run(
            root.appendingPathComponent("scripts/render-evidence-manifest.sh").path,
            [manifestPath.path],
            extraEnv: [
                "USAGEINK_VERSION": "0.1.0-rc.1",
                "USAGEINK_DIST": dist.path,
                "USAGEINK_SIGNED_VERIFY": verify.path,
            ]
        )
        XCTAssertEqual(rendered.status, 0, rendered.output)
        let text = try String(contentsOf: manifestPath, encoding: .utf8)
        XCTAssertTrue(text.contains("official signed/notarized/stapled candidate"), text)
        XCTAssertTrue(text.contains("scripts/package-signed-release.sh --version 0.1.0-rc.1"), text)
        XCTAssertTrue(text.contains("Developer ID signing: pass"), text)
        XCTAssertTrue(text.contains("Apple notarization: pass"), text)
        XCTAssertTrue(text.contains("Stapling: pass"), text)
        XCTAssertTrue(text.contains("codesign --verify --deep --strict: pass"), text)
        XCTAssertTrue(text.contains("spctl --assess --type execute: accepted/notarized"), text)
        XCTAssertTrue(text.contains("stapler validate: pass"), text)
        XCTAssertTrue(text.contains("Physical tuple gate: BLOCKED"), text)
        XCTAssertTrue(text.contains("Release Ready: no"), text)
        XCTAssertFalse(text.contains("unofficial synthetic"), text)
        XCTAssertFalse(text.contains("Developer ID signing: fail"), text)
        XCTAssertFalse(text.contains("Developer ID signing: no"), text)
        XCTAssertFalse(text.contains("package-release.sh"), text)
        XCTAssertFalse(text.contains("ABCD123456"), text)
        XCTAssertFalse(text.contains("TeamIdentifier"), text)
        XCTAssertFalse(text.contains("/Users/"), text)
        XCTAssertFalse(text.contains(verify.path), text)
        XCTAssertFalse(rendered.output.contains(verify.path), rendered.output)
        let scan = try run(
            root.appendingPathComponent("scripts/privacy-scan-evidence.sh").path,
            [manifestPath.path]
        )
        XCTAssertEqual(scan.status, 0, scan.output)
    }

    func testUnsignedEvidenceManifestCannotForgeOfficialSigningPass() throws {
        let dist = uniqueTemp()
        let render = root.appendingPathComponent("scripts/render-evidence-manifest.sh").path
        let manifestPath = dist.appendingPathComponent("release-evidence-0.1.0-rc.1.md")

        let missing = try run(
            render,
            [manifestPath.path],
            extraEnv: [
                "USAGEINK_VERSION": "0.1.0-rc.1",
                "USAGEINK_DIST": dist.path,
                "USAGEINK_SIGNED_VERIFY": dist.appendingPathComponent("missing-verify.txt").path,
            ]
        )
        XCTAssertNotEqual(missing.status, 0, missing.output)
        XCTAssertFalse(FileManager.default.fileExists(atPath: manifestPath.path))

        let skipped = dist.appendingPathComponent("skipped.txt")
        try "signed-ok files=2 notarization=skipped\n".write(to: skipped, atomically: true, encoding: .utf8)
        let skippedResult = try run(
            render,
            [manifestPath.path],
            extraEnv: [
                "USAGEINK_VERSION": "0.1.0-rc.1",
                "USAGEINK_DIST": dist.path,
                "USAGEINK_SIGNED_VERIFY": skipped.path,
            ]
        )
        XCTAssertNotEqual(skippedResult.status, 0, skippedResult.output)
        XCTAssertTrue(skippedResult.output.contains("signed verify file is not a bounded notarized signed-ok result"), skippedResult.output)
        XCTAssertFalse(FileManager.default.fileExists(atPath: manifestPath.path))
        XCTAssertFalse(skippedResult.output.contains("ABCD123456"), skippedResult.output)

        let leaked = dist.appendingPathComponent("leaked.txt")
        try """
        signed-ok files=2 notarized=accepted source=Notarized Developer ID
        team=ABCD123456
        """.write(to: leaked, atomically: true, encoding: .utf8)
        let leakedResult = try run(
            render,
            [manifestPath.path],
            extraEnv: [
                "USAGEINK_VERSION": "0.1.0-rc.1",
                "USAGEINK_DIST": dist.path,
                "USAGEINK_SIGNED_VERIFY": leaked.path,
            ]
        )
        XCTAssertNotEqual(leakedResult.status, 0, leakedResult.output)
        XCTAssertFalse(FileManager.default.fileExists(atPath: manifestPath.path))
        XCTAssertFalse(leakedResult.output.contains("ABCD123456"), leakedResult.output)
        XCTAssertFalse(leakedResult.output.contains("team="), leakedResult.output)

        let forged = dist.appendingPathComponent("forged.txt")
        try "Developer ID signing: pass\n".write(to: forged, atomically: true, encoding: .utf8)
        let forgedResult = try run(
            render,
            [manifestPath.path],
            extraEnv: [
                "USAGEINK_VERSION": "0.1.0-rc.1",
                "USAGEINK_DIST": dist.path,
                "USAGEINK_SIGNED_VERIFY": forged.path,
            ]
        )
        XCTAssertNotEqual(forgedResult.status, 0, forgedResult.output)
        XCTAssertFalse(FileManager.default.fileExists(atPath: manifestPath.path))
    }




    private func writeUTF16(_ url: URL, text: String, littleEndian: Bool, bom: Bool) throws {
        var data = Data()
        if bom {
            data.append(contentsOf: littleEndian ? [0xFF, 0xFE] : [0xFE, 0xFF])
        }
        for unit in text.utf16 {
            let value: UInt16 = littleEndian ? unit.littleEndian : unit.bigEndian
            data.append(UInt8(value & 0xFF))
            data.append(UInt8(value >> 8))
        }
        try data.write(to: url)
    }

    private func makeFakeCodex(mode: String) throws -> URL {
        let fake = uniqueTemp().appendingPathComponent("codex")
        let accountReply: String
        switch mode {
        case "signed-in":
            accountReply = "reply({\"id\": 2, \"result\": {\"account\": {\"type\": \"chatgpt\", \"email\": \"user@example.com\", \"planType\": \"pro\"}, \"requiresOpenaiAuth\": True}})"
        case "auth-required":
            accountReply = "reply({\"id\": 2, \"result\": {\"account\": None, \"requiresOpenaiAuth\": True}})"
        default:
            throw NSError(domain: "UsageInkTests", code: 1)
        }
        let script = """
        #!/usr/bin/env python3
        import json, sys
        if len(sys.argv) == 2 and sys.argv[1] == "--version":
            print("codex-cli 0.147.0")
            sys.exit(0)
        if sys.argv[1:] != ["app-server", "--stdio"]:
            sys.exit(2)
        def reply(obj):
            sys.stdout.write(json.dumps(obj) + "\\n")
            sys.stdout.flush()
        for line in sys.stdin:
            message = json.loads(line)
            method = message.get("method")
            if method == "initialize":
                reply({"id": 1, "result": {"userAgent": "Codex Desktop/0.147.0", "codexHome": "/forbidden/codex-home", "platformFamily": "unix"}})
            elif method == "account/read":
                \(accountReply)
            elif method == "account/rateLimits/read":
                reply({"id": 3, "result": {"rateLimits": {"limitId": "codex", "primary": {"usedPercent": 13, "windowDurationMins": 10080, "resetsAt": 1787499508}, "secondary": None}}})
                break
        """
        try script.write(to: fake, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
        return fake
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

    private struct FakeGh {
        var binDirectory: URL
        var logFile: URL

        func env(mode: String, extra: [String: String] = [:]) -> [String: String] {
            var values = extra
            values["PATH"] = binDirectory.path + ":" + (ProcessInfo.processInfo.environment["PATH"] ?? "")
            values["FAKE_GH_LOG"] = logFile.path
            values["FAKE_GH_MODE"] = mode
            return values
        }

        func logText() -> String {
            (try? String(contentsOf: logFile, encoding: .utf8)) ?? ""
        }

        func resetLog() {
            try? Data().write(to: logFile)
        }
    }

    private func makeGitRepo() throws -> URL {
        let dir = uniqueTemp()
        _ = try runGit(dir, ["init", "-q"])
        _ = try runGit(dir, ["config", "user.email", "usageink-tests@example.com"])
        _ = try runGit(dir, ["config", "user.name", "UsageInk Tests"])
        try "seed\n".write(to: dir.appendingPathComponent("README"), atomically: true, encoding: .utf8)
        _ = try runGit(dir, ["add", "README"])
        _ = try runGit(dir, ["commit", "-qm", "seed"])
        return dir
    }

    @discardableResult
    private func runGit(_ repo: URL, _ arguments: [String]) throws -> (status: Int32, output: String) {
        let result = try run("/usr/bin/git", ["-C", repo.path] + arguments)
        XCTAssertEqual(result.status, 0, result.output)
        return result
    }

    private struct FakeApple {
        var binDirectory: URL
        var logFile: URL

        func env() -> [String: String] {
            [
                "FAKE_APPLE_LOG": logFile.path,
                "USAGEINK_CODESIGN": binDirectory.appendingPathComponent("codesign").path,
                "USAGEINK_NOTARYTOOL": binDirectory.appendingPathComponent("notarytool").path,
                "USAGEINK_STAPLER": binDirectory.appendingPathComponent("stapler").path,
                "USAGEINK_SPCTL": binDirectory.appendingPathComponent("spctl").path,
                "FAKE_CODESIGN_TEAM": "ABCD123456",
                "CI": "true",
            ]
        }
    }

    private func installFakeAppleTools() throws -> FakeApple {
        let dir = uniqueTemp()
        let log = dir.appendingPathComponent("apple.log")
        try Data().write(to: log)
        let mapping = [
            "codesign": "fake-codesign.sh",
            "notarytool": "fake-notarytool.sh",
            "stapler": "fake-stapler.sh",
            "spctl": "fake-spctl.sh",
        ]
        for (name, fixture) in mapping {
            let destination = dir.appendingPathComponent(name)
            try FileManager.default.copyItem(
                at: root.appendingPathComponent("Tests/UsageInkTests/fixtures/\(fixture)"),
                to: destination
            )
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destination.path)
        }
        return FakeApple(binDirectory: dir, logFile: log)
    }

    private func makeReleaseDist(tag: String) throws -> (URL, FakeApple) {
        let dist = uniqueTemp()
        let app = try makeAppBundle(architectures: ["arm64", "x86_64"])
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>CFBundleIdentifier</key>
            <string>com.patrickfu.UsageInk</string>
        </dict>
        </plist>
        """
        try plist.write(
            to: app.appendingPathComponent("Contents/Info.plist"),
            atomically: true,
            encoding: .utf8
        )
        let apple = try installFakeAppleTools()
        let packed = try run(
            root.appendingPathComponent("scripts/package-signed-release.sh").path,
            [
                "--version", tag,
                "--output", dist.path,
                "--fake-app", app.path,
                "--identity", "Developer ID Application: UsageInk Test (ABCD123456)",
                "--team", "ABCD123456",
                "--notary-profile", "usageink-test",
            ],
            extraEnv: apple.env()
        )
        XCTAssertEqual(packed.status, 0, packed.output)
        try "draft evidence\n".write(
            to: dist.appendingPathComponent("release-evidence-\(tag).md"),
            atomically: true,
            encoding: .utf8
        )
        return (dist, apple)
    }

    private func installFakeGh() throws -> FakeGh {
        let dir = uniqueTemp()
        let log = dir.appendingPathComponent("gh.log")
        try Data().write(to: log)
        let gh = dir.appendingPathComponent("gh")
        try FileManager.default.copyItem(
            at: root.appendingPathComponent("Tests/UsageInkTests/fixtures/fake-gh.sh"),
            to: gh
        )
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: gh.path)
        return FakeGh(binDirectory: dir, logFile: log)
    }

    private func runAttach(
        tag: String,
        dist: URL,
        fake: FakeGh,
        mode: String,
        extraEnv: [String: String] = [:]
    ) throws -> (status: Int32, output: String) {
        var env = fake.env(mode: mode, extra: extraEnv)
        env["USAGEINK_TAG"] = tag
        env["USAGEINK_DIST"] = dist.path
        env["USAGEINK_RELEASE_NOTES"] = root.appendingPathComponent("docs/release-notes/TEMPLATE.md").path
        return try run(root.appendingPathComponent("scripts/attach-draft-release.sh").path, [], extraEnv: env)
    }

    @discardableResult
    private func run(
        _ launchPath: String,
        _ arguments: [String],
        extraEnv: [String: String] = [:],
        directory: URL? = nil
    ) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launchPath)
        process.arguments = arguments
        process.currentDirectoryURL = directory ?? root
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
