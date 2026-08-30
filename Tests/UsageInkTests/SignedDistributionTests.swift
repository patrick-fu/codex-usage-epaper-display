import Foundation
import XCTest

final class SignedDistributionTests: XCTestCase {
    private var root: URL { RepoRoot.url() }

    func testSignedScriptsRequireExplicitCredentialsAndForbidDeep() throws {
        let signed = try read("scripts/package-signed-release.sh")
        let sign = try read("scripts/sign-developer-id.sh")
        let verify = try read("scripts/verify-signed-app.sh")
        for (name, text) in [("package", signed), ("sign", sign), ("verify", verify)] {
            XCTAssertFalse(text.contains("codesign --deep"), name)
            XCTAssertFalse(text.contains(" --deep "), name)
            XCTAssertFalse(text.contains("find-identity"), name)
            XCTAssertFalse(text.contains("xattr -d"), name)
            XCTAssertFalse(text.contains("spctl --master-disable"), name)
            XCTAssertFalse(text.contains("${CODE_SIGN_IDENTITY:-"), name)
            XCTAssertFalse(text.contains("${DEVELOPMENT_TEAM:-"), name)
        }
        XCTAssertTrue(signed.contains("USAGEINK_CODE_SIGN_IDENTITY"))
        XCTAssertTrue(signed.contains("USAGEINK_DEVELOPMENT_TEAM"))
        XCTAssertTrue(signed.contains("USAGEINK_NOTARY_PROFILE") || signed.contains("--notary-profile"))
        XCTAssertTrue(signed.contains("PROVISIONING_PROFILE_SPECIFIER"))
        XCTAssertTrue(signed.contains("ENABLE_HARDENED_RUNTIME=YES"))
        XCTAssertTrue(signed.contains("ENABLE_TESTABILITY=NO"))
        XCTAssertTrue(signed.contains("ARCHS=\"arm64 x86_64\""))
        XCTAssertTrue(signed.contains("USAGEINK_XCODE_FLAGS"))
        XCTAssertTrue(signed.contains("release-ready=false"))
        XCTAssertTrue(sign.contains("--options runtime"))
        XCTAssertTrue(sign.contains("--timestamp"))
        XCTAssertTrue(verify.contains("Notarized Developer ID"))
        XCTAssertTrue(verify.contains("verify-universal-app.sh"))
        XCTAssertTrue(verify.contains("--verify --strict"))
    }

    func testCIAndReleaseWorkflowsStayUnsigned() throws {
        let ci = try read(".github/workflows/ci.yml")
        let release = try read(".github/workflows/release.yml")
        let ciScript = try read("scripts/ci.sh")
        for (name, text) in [("ci.yml", ci), ("release.yml", release), ("ci.sh", ciScript)] {
            XCTAssertFalse(text.contains("package-signed-release.sh"), name)
            XCTAssertFalse(text.contains("notarytool"), name)
            XCTAssertFalse(text.contains("Developer ID Application"), name)
            XCTAssertFalse(text.contains("stapler"), name)
        }
        XCTAssertTrue(ci.contains("does not claim Release Ready") || ci.contains("Synthetic fixtures only"))
        XCTAssertTrue(release.contains("scripts/package-release.sh"))
        XCTAssertTrue(ciScript.contains("package-release.sh"))
    }

    func testSignedPackageRefusesMissingIdentityTeamAndNotaryProfile() throws {
        let dist = uniqueTemp()
        let app = try makeAppBundle(architectures: ["arm64", "x86_64"])
        let fake = try installFakeAppleTools()
        var env = fake.env()
        env["USAGEINK_FAKE_APP"] = app.path
        env["CI"] = "true"

        let missing = try runSigned(["--version", "0.1.0-rc.1", "--output", dist.path, "--fake-app", app.path], extraEnv: env)
        XCTAssertNotEqual(missing.status, 0, missing.output)
        XCTAssertTrue(missing.output.contains("identity") || missing.output.contains("USAGEINK_CODE_SIGN_IDENTITY"), missing.output)

        env["USAGEINK_CODE_SIGN_IDENTITY"] = "Developer ID Application: UsageInk Test (ABCD123456)"
        let missingTeam = try runSigned(["--version", "0.1.0-rc.1", "--output", dist.path, "--fake-app", app.path], extraEnv: env)
        XCTAssertNotEqual(missingTeam.status, 0, missingTeam.output)
        XCTAssertTrue(missingTeam.output.contains("team") || missingTeam.output.contains("DEVELOPMENT_TEAM"), missingTeam.output)

        env["USAGEINK_DEVELOPMENT_TEAM"] = "ABCD123456"
        let missingNotary = try runSigned(["--version", "0.1.0-rc.1", "--output", dist.path, "--fake-app", app.path], extraEnv: env)
        XCTAssertNotEqual(missingNotary.status, 0, missingNotary.output)
        XCTAssertTrue(missingNotary.output.contains("notary"), missingNotary.output)
    }

    func testSignedPackageRefusesAdHocIdentity() throws {
        let dist = uniqueTemp()
        let app = try makeAppBundle(architectures: ["arm64", "x86_64"])
        let fake = try installFakeAppleTools()
        let result = try runSigned(
            ["--version", "0.1.0-rc.1", "--output", dist.path, "--fake-app", app.path, "--identity", "-", "--team", "ABCD123456", "--notary-profile", "usageink-test"],
            extraEnv: fake.env()
        )
        XCTAssertNotEqual(result.status, 0, result.output)
        XCTAssertTrue(result.output.contains("ad-hoc") || result.output.contains("identity"), result.output)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dist.appendingPathComponent("UsageInk-0.1.0-rc.1.app.zip").path))
    }

    func testSignedPackageHappyPathWithFakeToolsProducesZipAndChecksums() throws {
        let dist = uniqueTemp()
        let app = try makeAppBundle(architectures: ["arm64", "x86_64"])
        let fake = try installFakeAppleTools()
        let result = try runSigned(
            [
                "--version", "0.1.0-rc.1",
                "--output", dist.path,
                "--fake-app", app.path,
                "--identity", "Developer ID Application: UsageInk Test (ABCD123456)",
                "--team", "ABCD123456",
                "--notary-profile", "usageink-test",
            ],
            extraEnv: fake.env()
        )
        XCTAssertEqual(result.status, 0, result.output)
        XCTAssertTrue(result.output.contains("notarized=Accepted"), result.output)
        XCTAssertTrue(result.output.contains("release-ready=false"), result.output)
        let zip = dist.appendingPathComponent("UsageInk-0.1.0-rc.1.app.zip")
        let sums = dist.appendingPathComponent("SHA256SUMS")
        XCTAssertTrue(FileManager.default.fileExists(atPath: zip.path))
        let sumsText = try String(contentsOf: sums, encoding: .utf8)
        XCTAssertTrue(sumsText.contains("UsageInk-0.1.0-rc.1.app.zip"))
        XCTAssertFalse(sumsText.contains("/"))
        let log = fake.logText()
        XCTAssertTrue(log.contains("codesign "), log)
        XCTAssertTrue(log.contains("--options runtime"), log)
        XCTAssertTrue(log.contains("--timestamp"), log)
        XCTAssertTrue(log.contains("--sign Developer ID Application: UsageInk Test (ABCD123456)"), log)
        XCTAssertFalse(log.contains("--deep"), log)
        XCTAssertTrue(log.contains("notarytool submit"), log)
        XCTAssertTrue(log.contains("--keychain-profile usageink-test"), log)
        XCTAssertTrue(log.contains("stapler staple"), log)
        XCTAssertTrue(log.contains("stapler validate"), log)
        XCTAssertTrue(log.contains("spctl "), log)
        XCTAssertFalse(log.contains("find-identity"), log)
    }

    func testSignedPackageSignsNestedCodeWithoutDeep() throws {
        let dist = uniqueTemp()
        let app = try makeAppBundle(architectures: ["arm64", "x86_64"])
        let framework = app.appendingPathComponent("Contents/Frameworks/Helper.framework/Versions/A")
        try FileManager.default.createDirectory(at: framework, withIntermediateDirectories: true)
        try compileExecutable(to: framework.appendingPathComponent("Helper"), architectures: ["arm64", "x86_64"])
        let fake = try installFakeAppleTools()
        let result = try runSigned(
            [
                "--version", "0.1.0-rc.1",
                "--output", dist.path,
                "--fake-app", app.path,
                "--identity", "Developer ID Application: UsageInk Test (ABCD123456)",
                "--team", "ABCD123456",
                "--notary-profile", "usageink-test",
            ],
            extraEnv: fake.env()
        )
        XCTAssertEqual(result.status, 0, result.output)
        let log = fake.logText()
        XCTAssertTrue(log.contains("Helper"), log)
        XCTAssertFalse(log.contains("--deep"), log)
        XCTAssertTrue(log.contains("codesign --verify --strict"), log)
    }

    func testSignedPackageDoesNotOverwriteExistingAssetsOnFailure() throws {
        let dist = uniqueTemp()
        let zip = dist.appendingPathComponent("UsageInk-0.1.0-rc.1.app.zip")
        let sums = dist.appendingPathComponent("SHA256SUMS")
        try Data("old-zip".utf8).write(to: zip)
        try "old-sum  UsageInk-0.1.0-rc.1.app.zip\n".write(to: sums, atomically: true, encoding: .utf8)
        let app = try makeAppBundle(architectures: ["arm64", "x86_64"])
        let fake = try installFakeAppleTools()
        var env = fake.env()
        env["FAKE_NOTARY_STATUS"] = "Invalid"
        let result = try runSigned(
            [
                "--version", "0.1.0-rc.1",
                "--output", dist.path,
                "--fake-app", app.path,
                "--identity", "Developer ID Application: UsageInk Test (ABCD123456)",
                "--team", "ABCD123456",
                "--notary-profile", "usageink-test",
            ],
            extraEnv: env
        )
        XCTAssertNotEqual(result.status, 0, result.output)
        XCTAssertTrue(result.output.contains("Accepted"), result.output)
        XCTAssertEqual(try String(contentsOf: zip, encoding: .utf8), "old-zip")
        XCTAssertEqual(try String(contentsOf: sums, encoding: .utf8), "old-sum  UsageInk-0.1.0-rc.1.app.zip\n")
    }

    func testSignedPackageRefusesMissingHardenedRuntimeAndTimestamp() throws {
        let dist = uniqueTemp()
        let app = try makeAppBundle(architectures: ["arm64", "x86_64"])
        let fake = try installFakeAppleTools()
        var env = fake.env()
        env["FAKE_CODESIGN_RUNTIME"] = "0"
        var result = try runSigned(standardArgs(dist: dist, app: app), extraEnv: env)
        XCTAssertNotEqual(result.status, 0, result.output)
        XCTAssertTrue(result.output.contains("hardened runtime"), result.output)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dist.appendingPathComponent("UsageInk-0.1.0-rc.1.app.zip").path))

        env = fake.env()
        env["FAKE_CODESIGN_TIMESTAMP"] = "0"
        result = try runSigned(standardArgs(dist: dist, app: app), extraEnv: env)
        XCTAssertNotEqual(result.status, 0, result.output)
        XCTAssertTrue(result.output.contains("timestamp"), result.output)
    }

    func testSignedPackageRefusesUnnotarizedSpctlSource() throws {
        let dist = uniqueTemp()
        let app = try makeAppBundle(architectures: ["arm64", "x86_64"])
        let fake = try installFakeAppleTools()
        var env = fake.env()
        env["FAKE_SPCTL_ACCEPTED"] = "1"
        env["FAKE_SPCTL_SOURCE"] = "Developer ID"
        let result = try runSigned(standardArgs(dist: dist, app: app), extraEnv: env)
        XCTAssertNotEqual(result.status, 0, result.output)
        XCTAssertTrue(result.output.contains("Notarized Developer ID"), result.output)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dist.appendingPathComponent("UsageInk-0.1.0-rc.1.app.zip").path))
    }

    func testCISignedPackagingRequiresFakeTools() throws {
        let dist = uniqueTemp()
        let app = try makeAppBundle(architectures: ["arm64", "x86_64"])
        let result = try run(
            root.appendingPathComponent("scripts/package-signed-release.sh").path,
            standardArgs(dist: dist, app: app),
            extraEnv: [
                "CI": "true",
                "USAGEINK_CODE_SIGN_IDENTITY": "Developer ID Application: UsageInk Test (ABCD123456)",
                "USAGEINK_DEVELOPMENT_TEAM": "ABCD123456",
                "USAGEINK_NOTARY_PROFILE": "usageink-test",
            ]
        )
        XCTAssertNotEqual(result.status, 0, result.output)
        XCTAssertTrue(result.output.contains("fake Apple tools"), result.output)
    }

    func testSignedXcodebuildReceivesExplicitIdentityTeamAndProfile() throws {
        let dist = uniqueTemp()
        let derived = uniqueTemp()
        let built = try makeAppBundle(architectures: ["arm64", "x86_64"])
        let fake = try installFakeAppleTools()
        var env = fake.env()
        env["USAGEINK_PACKAGE_DERIVED"] = derived.path
        env["USAGEINK_ALLOW_DIRTY"] = "1"
        env["FAKE_XCODEBUILD_APP"] = built.path
        env["CI"] = "false"
        let result = try runSigned(
            [
                "--version", "0.1.0-rc.1",
                "--output", dist.path,
                "--allow-dirty",
                "--identity", "Developer ID Application: UsageInk Test (ABCD123456)",
                "--team", "ABCD123456",
                "--profile", "UsageInkDirect",
                "--notary-profile", "usageink-test",
            ],
            extraEnv: env
        )
        XCTAssertEqual(result.status, 0, result.output)
        let log = fake.logText()
        XCTAssertTrue(log.contains("xcodebuild "), log)
        XCTAssertTrue(log.contains("CODE_SIGN_IDENTITY=Developer ID Application: UsageInk Test (ABCD123456)"), log)
        XCTAssertTrue(log.contains("DEVELOPMENT_TEAM=ABCD123456"), log)
        XCTAssertTrue(log.contains("PROVISIONING_PROFILE_SPECIFIER=UsageInkDirect"), log)
        XCTAssertTrue(log.contains("ENABLE_HARDENED_RUNTIME=YES"), log)
        XCTAssertTrue(log.contains("-jobs 3"), log)
        XCTAssertTrue(log.contains("-parallel-testing-enabled NO"), log)
        XCTAssertFalse(log.contains("--deep"), log)
    }

    func testVerifySignedAppChecksSpctlSource() throws {
        let app = try makeAppBundle(architectures: ["arm64", "x86_64"])
        let fake = try installFakeAppleTools()
        var env = fake.env()
        env["USAGEINK_DEVELOPMENT_TEAM"] = "ABCD123456"
        let ok = try run(root.appendingPathComponent("scripts/verify-signed-app.sh").path, ["--app", app.path, "--team", "ABCD123456"], extraEnv: env)
        XCTAssertEqual(ok.status, 0, ok.output)
        XCTAssertTrue(ok.output.contains("Notarized Developer ID"), ok.output)

        env["FAKE_SPCTL_SOURCE"] = "Mac App Store"
        let rejected = try run(root.appendingPathComponent("scripts/verify-signed-app.sh").path, ["--app", app.path, "--team", "ABCD123456"], extraEnv: env)
        XCTAssertNotEqual(rejected.status, 0, rejected.output)
    }

    private func standardArgs(dist: URL, app: URL) -> [String] {
        [
            "--version", "0.1.0-rc.1",
            "--output", dist.path,
            "--fake-app", app.path,
            "--identity", "Developer ID Application: UsageInk Test (ABCD123456)",
            "--team", "ABCD123456",
            "--notary-profile", "usageink-test",
        ]
    }

    private func runSigned(_ arguments: [String], extraEnv: [String: String]) throws -> (status: Int32, output: String) {
        try run(root.appendingPathComponent("scripts/package-signed-release.sh").path, arguments, extraEnv: extraEnv)
    }

    private func read(_ relative: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent(relative), encoding: .utf8)
    }

    private func uniqueTemp() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("usageink-signed-\(UUID().uuidString)", isDirectory: true)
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
                "USAGEINK_XCODEBUILD": binDirectory.appendingPathComponent("xcodebuild").path,
                "FAKE_CODESIGN_TEAM": "ABCD123456",
                "CI": "true",
            ]
        }

        func logText() -> String {
            (try? String(contentsOf: logFile, encoding: .utf8)) ?? ""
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
            "xcodebuild": "fake-xcodebuild.sh",
        ]
        for (name, fixture) in mapping {
            let dest = dir.appendingPathComponent(name)
            try FileManager.default.copyItem(
                at: root.appendingPathComponent("Tests/UsageInkTests/fixtures/\(fixture)"),
                to: dest
            )
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dest.path)
        }
        return FakeApple(binDirectory: dir, logFile: log)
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
        env.removeValue(forKey: "CODE_SIGN_IDENTITY")
        env.removeValue(forKey: "DEVELOPMENT_TEAM")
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
}
