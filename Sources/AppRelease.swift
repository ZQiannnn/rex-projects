import Foundation
import CryptoKit
import Darwin

struct AppRelease: Equatable {
    static let site = "https://github.com/ZQiannnn/rex-projects/releases"
    // Same signing identity as .github/sign-release.zsh, independent of any local re-signing.
    private static let signer = #"certificate leaf = H"B10FAFC6E0C1787C5CF542B83965ED0B563A4599""#
    static let development = Bundle.main.object(forInfoDictionaryKey:"RexDevelopmentBuild") as? Bool == true
    static let current = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? ""
    #if arch(arm64)
    static let architecture = "arm64"
    private static let cpu = CPU_TYPE_ARM64
    #else
    static let architecture = "x86_64"
    private static let cpu = CPU_TYPE_X86_64
    #endif

    let version: String
    let checksum: String
    var filename: String { "Rex-Projects-\(version)-\(Self.architecture).dmg" }

    static func numbers(_ version:String) -> [Int]? {
        let parts = version.split(separator:".",omittingEmptySubsequences:false)
        guard parts.count == 3 else { return nil }
        let values = parts.compactMap { Int($0) }
        guard values.count == 3, values.allSatisfy({ $0 >= 0 }),
              values.map(String.init).joined(separator:".") == version else { return nil }
        return values
    }

    static func parse(_ manifest:String, current:String, arch:String = architecture) throws -> Self? {
        let prefix = "Rex-Projects-", suffix = "-\(arch).dmg"
        var result: Self?
        for line in manifest.split(whereSeparator:\.isNewline) {
            let fields = line.split(whereSeparator:\.isWhitespace)
            guard fields.count == 2, fields[1].hasPrefix(prefix), fields[1].hasSuffix(suffix) else { continue }
            let version = String(fields[1].dropFirst(prefix.count).dropLast(suffix.count))
            guard result == nil, numbers(version) != nil, fields[0].count == 64,
                  fields[0].allSatisfy({ $0.isASCII && $0.isHexDigit }) else { throw UpdateError.manifest }
            result = Self(version:version,checksum:fields[0].lowercased())
        }
        guard let result, let local = numbers(current), let remote = numbers(result.version) else {
            throw UpdateError.manifest
        }
        return local.lexicographicallyPrecedes(remote) ? result : nil
    }

    // Never take a download URL or a command from the manifest.
    private static func fetch(_ path:String, to file:URL? = nil) throws -> Data {
        let timeout = file == nil ? 20 : 240
        var args = ["-q","--fail","--silent","--show-error","--location","--max-redirs","5",
                    "--proto","=https","--proto-redir","=https","--connect-timeout","12",
                    "--max-time",String(timeout),"--max-filesize",file == nil ? "16384" : "268435456"]
        if let file { args += ["--output",file.path] }
        do {
            return try Command.run("/usr/bin/curl",args + [site + path],timeout:Double(timeout + 5))
        } catch { throw UpdateError.network }
    }

    static func latest(current:String = current) throws -> Self? {
        let data = try fetch("/latest/download/SHA256SUMS")
        return try parse(String(decoding:data,as:UTF8.self),current:current)
    }

    static func info(_ app:URL) throws -> [String:Any] {
        let data = try Data(contentsOf:app.appendingPathComponent("Contents/Info.plist"))
        guard let info = try PropertyListSerialization.propertyList(from:data,format:nil) as? [String:Any],
              info["CFBundleIdentifier"] as? String == "local.zqian.rex-projects",
              info["CFBundleExecutable"] as? String == "RexProjects" else { throw UpdateError.invalid }
        return info
    }

    func verifyApp(_ app:URL) throws {
        let requirement = "=identifier \"local.zqian.rex-projects\" and " + Self.signer
        guard try app.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink != true else {
            throw UpdateError.invalid
        }
        _ = try Command.run("/usr/bin/codesign",["--verify","--deep","--strict","-R",requirement,app.path],timeout:60)
        let info = try Self.info(app)
        guard info["CFBundleShortVersionString"] as? String == version else { throw UpdateError.invalid }
        if let minimum = info["LSMinimumSystemVersion"] as? String {
            let parts = minimum.split(separator:".").compactMap { Int($0) }
            guard (1...3).contains(parts.count) else { throw UpdateError.invalid }
            let os = OperatingSystemVersion(majorVersion:parts[0], minorVersion:parts.count > 1 ? parts[1] : 0,
                                            patchVersion:parts.count > 2 ? parts[2] : 0)
            guard ProcessInfo.processInfo.isOperatingSystemAtLeast(os) else { throw UpdateError.system }
        }
        guard Bundle(url:app)?.executableArchitectures?.contains(NSNumber(value:Self.cpu)) == true else {
            throw UpdateError.invalid
        }
    }

    func unpack(_ image:URL, to staged:URL) throws {
        let digest = SHA256.hash(data:try Data(contentsOf:image,options:.mappedIfSafe))
        guard digest.map({ String(format:"%02x",$0) }).joined() == checksum else { throw UpdateError.invalid }
        // Authenticate the entire disk image before mounting it.
        _ = try Command.run("/usr/bin/codesign",["--verify","--strict","-R","=" + Self.signer,image.path],timeout:60)
        let mount = image.deletingLastPathComponent().appendingPathComponent("volume")
        try FileManager.default.createDirectory(at:mount,withIntermediateDirectories:false)
        defer {
            _ = try? Command.run("/usr/bin/hdiutil",["detach","-quiet",mount.path],timeout:30)
            _ = rmdir(mount.path)
        }
        _ = try Command.run("/usr/bin/hdiutil",["attach","-readonly","-nobrowse","-noautoopen","-quiet",
                                                 "-mountpoint",mount.path,image.path],timeout:90)
        let source = mount.appendingPathComponent("Rex Projects.app")
        try verifyApp(source)
        _ = try Command.run("/usr/bin/ditto",[source.path,staged.path],timeout:90)
        try verifyApp(staged)
    }

    func prepare(for target:URL, current:String = current, verifying:() -> Void) throws -> StagedUpdate {
        let fm = FileManager.default
        guard let local = Self.numbers(current), let remote = Self.numbers(version),
              local.lexicographicallyPrecedes(remote) else { throw UpdateError.invalid }
        let parent = target.deletingLastPathComponent()
        guard target.pathExtension == "app", !target.path.contains("/AppTranslocation/"),
              !target.path.hasPrefix("/Volumes/"), fm.isWritableFile(atPath:parent.path),
              try target.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink != true,
              case let info = try Self.info(target),
              info["RexDevelopmentBuild"] as? Bool != true,
              info["CFBundleShortVersionString"] as? String == current else {
            throw UpdateError.location
        }
        let work = fm.temporaryDirectory.appendingPathComponent("rex-download-" + UUID().uuidString)
        try fm.createDirectory(at:work,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        let image = work.appendingPathComponent(filename)
        defer {
            try? fm.removeItem(at:image)
            _ = rmdir(work.path) // Never recurse into a mount if detach failed.
        }
        let update = try StagedUpdate(target:target)
        do {
            _ = try Self.fetch("/download/v\(version)/\(filename)",to:image)
            verifying()
            try unpack(image,to:update.staged)
            return update
        } catch {
            update.discard()
            throw error as? UpdateError ?? .invalid
        }
    }
}

// Both bundles stay on the same volume. An unsuccessful swap leaves the original in place.
struct StagedUpdate {
    let target: URL
    let staged: URL
    private let original: UInt64
    private let preserveBundle: Bool

    // Keep the .app directory that Dock bookmarks across development installs.
    // Identify the installed version by Contents even for a concurrent full update.
    private static func identity(_ app:URL) throws -> UInt64 {
        let fm = FileManager.default
        let contents = app.appendingPathComponent("Contents")
        guard try fm.attributesOfItem(atPath:app.path)[.type] as? FileAttributeType == .typeDirectory,
              try fm.attributesOfItem(atPath:contents.path)[.type] as? FileAttributeType == .typeDirectory,
              let inode = try fm.attributesOfItem(atPath:contents.path)[.systemFileNumber] as? UInt64 else {
            throw UpdateError.location
        }
        return inode
    }

    init(target:URL, preserveBundle:Bool = false) throws {
        self.target = target
        self.preserveBundle = preserveBundle
        let fm = FileManager.default
        original = try Self.identity(target)
        let dir = target.deletingLastPathComponent().appendingPathComponent(".rex-update-" + UUID().uuidString)
        try fm.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        staged = dir.appendingPathComponent("Rex Projects.app")
    }

    func discard() {
        try? FileManager.default.removeItem(at:staged)
        _ = rmdir(staged.deletingLastPathComponent().path)
    }

    private func swap() throws {
        let from = preserveBundle ? target.appendingPathComponent("Contents") : target
        let to = preserveBundle ? staged.appendingPathComponent("Contents") : staged
        guard renamex_np(from.path,to.path,UInt32(RENAME_SWAP)) == 0 else { throw UpdateError.location }
    }

    @MainActor func install(relaunch: (URL) async throws -> Void) async throws {
        var cleanup = true
        defer { if cleanup { discard() } }
        guard try Self.identity(target) == original else {
            throw UpdateError.changed
        }
        if preserveBundle { _ = try Self.identity(staged) }
        try swap()
        do { try await relaunch(target) }
        catch {
            do { try swap() }
            catch { cleanup = false; throw UpdateError.rollback(staged) }
            throw UpdateError.launch
        }
    }
}

enum UpdateError: LocalizedError {
    case manifest, network, invalid, location, system, changed, launch, rollback(URL)
    var errorDescription: String? {
        switch self {
        case .manifest: return L("无法识别当前版本或此架构的更新清单。")
        case .network: return L("无法从 GitHub 下载更新，请检查网络后重试。")
        case .invalid: return L("更新包校验失败，已取消安装。")
        case .location: return L("无法替换应用。请将它移到可写的应用程序目录，或手动安装。")
        case .system: return L("新版需要更高版本的 macOS。")
        case .changed: return L("应用已被替换，请重新打开后再检查更新。")
        case .launch: return L("新版启动失败，已恢复原版本。")
        case .rollback(let url): return L("无法恢复原版本，旧应用保存在 %@。",url.path)
        }
    }
}
