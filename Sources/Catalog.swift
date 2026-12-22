import Foundation
import CryptoKit

struct Problem: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum Command {
    static func run(_ executable: String, _ args: [String], timeout: Double = 12, environment: [String:String] = [:]) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args
        process.environment = ProcessInfo.processInfo.environment.filter {
            !$0.key.hasPrefix("REX_") && !["GIT_DIR","GIT_WORK_TREE","GIT_INDEX_FILE"].contains($0.key)
        }
        process.environment?.merge(environment) { _,new in new }
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        let errorFile = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        guard FileManager.default.createFile(atPath: errorFile.path, contents: nil, attributes: [.posixPermissions:0o600]) else {
            throw Problem(L("无法创建命令诊断文件"))
        }
        defer { try? FileManager.default.removeItem(at: errorFile) }
        let errors = try FileHandle(forWritingTo: errorFile)
        defer { try? errors.close() }
        process.standardError = errors
        try process.run()
        let deadline = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: deadline)
        defer { deadline.cancel() }
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let message = (try? String(contentsOf: errorFile, encoding: .utf8)) ?? ""
            throw Problem(message.isEmpty ? L("命令超时或执行失败") : String(message.prefix(320)))
        }
        return output
    }
}

struct Project: Codable, Identifiable, Equatable {
    var path: String
    var name: String
    var parent: String?
    var color: String?
    var discovered = false
    var id: String { path }
    var isHome: Bool { path == Catalog.home.path }
    func usesHomeIcon(local:Bool) -> Bool {
        local ? isHome : name.lowercased() == "home"
    }
    var key: String { SHA256.hash(data: Data(path.utf8)).prefix(5).map { String(format: "%02x", $0) }.joined() }
    var suffix: String { " · " + key }
    // Derive a display color for unassigned gray without rewriting the catalog.
    private static let accents = [
        0xE79A83, 0x9991EC, 0xDF86A9, 0xE1AF65, 0x76A8EA, 0xB9C679,
        0x57C7B7, 0x7AC696, 0x63B9D6, 0xDF8B8B, 0xB692E2
    ]
    private var customRGB: Int? {
        guard let color else { return nil }
        let hex = color.hasPrefix("#") ? String(color.dropFirst()) : color
        guard hex.count == 6, hex.allSatisfy({ $0.isHexDigit }),
              let rgb = Int(hex,radix:16), rgb != 0x808080 else { return nil }
        return rgb
    }
    func displayRGB(in projects: [Project]) -> Int {
        if let customRGB { return customRGB }
        let root = parent.flatMap { path in projects.first { $0.path == path } } ?? self
        if let rgb = root.customRGB { return rgb }
        let index = (Int(root.key,radix:16) ?? 0) % Self.accents.count
        return Self.accents[index]
    }

    func label(in projects: [Project]) -> String {
        let prefix = projects.first(where: { $0.path == parent }).map { $0.name + " / " } ?? ""
        return String((prefix + name).prefix(80)) + suffix
    }
}

struct Catalog: Codable, Equatable {
    static let home = FileManager.default.homeDirectoryForCurrentUser
    static let relative = "Library/Application Support/Rex Projects/catalog.json"
    static let file = home.appendingPathComponent(relative)
    var projects: [Project] = []
    var hidden: Set<String> = []

    // Only the local catalog belongs to this account. A remote catalog must
    // never acquire the current Mac's home directory when it is decoded.
    mutating func pinHome() {
        let path = Self.home.path
        var entry = Project(path:path,name:"Home",color:"#12a594")
        if let index = projects.firstIndex(where:{ $0.isHome }) {
            entry = projects.remove(at:index)
            entry.parent = nil
            entry.discovered = false
            if entry.name == Self.home.lastPathComponent { entry.name = "Home" }
        }
        hidden.remove(path)
        projects.insert(entry,at:0)
    }

    static func load(_ url: URL) throws -> Catalog {
        let value = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url))
        let paths = Set(value.projects.map(\.path))
        guard paths.count == value.projects.count,
              paths.allSatisfy({ $0.hasPrefix("/") && !$0.contains("\0") }),
              value.projects.allSatisfy({ p in p.parent == nil || value.projects.contains { $0.path == p.parent && $0.parent == nil } })
        else { throw Problem(L("项目目录格式无效")) }
        return value
    }

    func save(to url: URL = file) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }

    mutating func add(_ url: URL) {
        let path = url.standardizedFileURL.path
        hidden.remove(path)
        guard !projects.contains(where: { $0.path == path }) else { return }
        projects.append(Project(path: path, name: url.lastPathComponent))
    }

    mutating func remove(_ p: Project) {
        guard !p.isHome else { return }
        if p.parent != nil { hidden.insert(p.path) }
        projects.removeAll { $0.path == p.path || $0.parent == p.path }
    }

    mutating func move(_ path: String, _ delta: Int) {
        guard let i = projects.firstIndex(where: { $0.path == path }) else { return }
        let siblings = projects.indices.filter { !projects[$0].isHome && projects[$0].parent == projects[i].parent }
        if let pos = siblings.firstIndex(of: i), siblings.indices.contains(pos + delta) {
            projects.swapAt(i, siblings[pos + delta])
        }
    }

    // /usr/bin/git may only be the developer-tools installer shim.
    static var gitPath: String? {
        if (try? Command.run("/usr/bin/xcode-select",["-p"])) != nil { return "/usr/bin/git" }
        return ["/opt/homebrew/bin/git","/usr/local/bin/git"].first { FileManager.default.isExecutableFile(atPath:$0) }
    }

    static func createTree(from root: Project, branch: String, in folder: URL) throws {
        guard root.parent == nil, !branch.isEmpty, !branch.hasPrefix("-"), branch != "HEAD",
              !FileManager.default.fileExists(atPath: folder.path) else {
            throw Problem(L("请输入有效的新分支名称，并选择未占用的目录。"))
        }
        guard let git = gitPath else { throw Problem(L("创建 Worktree 需要本机安装 Git。")) }
        _ = try Command.run(git, ["check-ref-format","refs/heads/" + branch])
        _ = try Command.run(git, ["-C",root.path,"worktree","add","-b",branch,folder.path,"HEAD"], timeout:120)
    }

    mutating func scan() {
        guard let git = Self.gitPath else { return }
        for root in projects.filter({ $0.parent == nil }) {
            guard FileManager.default.fileExists(atPath: root.path + "/.git"),
                  let data = try? Command.run(git, ["-C", root.path, "worktree", "list", "--porcelain", "-z"]) else { continue }
            let fields = String(decoding: data, as: UTF8.self).components(separatedBy: "\0\0")
            var found = Set<String>()
            for record in fields.dropFirst() {
                let lines = record.components(separatedBy: "\0")
                guard let first = lines.first, first.hasPrefix("worktree ") else { continue }
                let path = String(first.dropFirst(9))
                guard path != root.path, !hidden.contains(path), FileManager.default.fileExists(atPath: path + "/.git") else { continue }
                found.insert(path)
                if projects.contains(where: { $0.path == path }) { continue }
                let branch = lines.first { $0.hasPrefix("branch refs/heads/") }?.dropFirst("branch refs/heads/".count)
                projects.append(Project(path: path, name: branch.map(String.init) ?? URL(fileURLWithPath: path).lastPathComponent, parent: root.path, discovered: true))
            }
            projects.removeAll { $0.parent == root.path && $0.discovered && !found.contains($0.path) }
        }
    }
}


// The connected set is the startup allowlist. A saved host is not necessarily
// connected. Keep the expansion preference even while it is disconnected.
struct HostLayout {
    private let defaults:UserDefaults
    private var known:Set<String>
    init(_ defaults:UserDefaults = .standard) {
        self.defaults = defaults
        known = Set(defaults.stringArray(forKey:"hostLayouts") ?? defaults.stringArray(forKey:"connected") ?? [])
    }

    mutating func remember(_ host:String) -> Bool {
        guard !host.isEmpty, known.insert(host).inserted else { return false }
        return true
    }

    mutating func replace(_ old:String,with new:String?) {
        if known.remove(old) != nil, let new { known.insert(new) }
        persist()
    }

    func persist() { defaults.set(Array(known),forKey:"hostLayouts") }

    static func folding(_ hosts:[String], except expanded:String?, into collapsed:Set<String>) -> Set<String> {
        var result = collapsed.union(hosts)
        if let expanded { result.remove(expanded) }
        return result
    }
}

// Keep the parent row when a worktree is the only open terminal.
struct ProjectBranch: Identifiable {
    let root: Project
    let children: [Project]
    var id: String { root.path }

    static func tree(_ projects: [Project], showWorktrees: Bool, openPaths: Set<String>?,
                     revealing: String? = nil) -> [ProjectBranch] {
        let children = Dictionary(grouping: projects.filter {
            $0.parent != nil && (showWorktrees || $0.path == revealing) && (openPaths?.contains($0.path) ?? true)
        }, by: \.parent)
        return projects.compactMap { root in
            guard root.parent == nil else { return nil }
            let rows = children[root.path] ?? []
            guard rows.count > 0 || (openPaths?.contains(root.path) ?? true) else { return nil }
            return ProjectBranch(root: root, children: rows)
        }
    }
}
