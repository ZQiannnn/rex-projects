import Foundation

// One login action starts the menu, which starts or reuses the detached server.
enum LoginItem {
    static let label = "local.zqian.rex-projects.login.route"

    private struct Job: Codable {
        let Label:String
        let ProgramArguments:[String]
        let RunAtLoad:Bool
        let LimitLoadToSessionType:String
    }

    private static func file(_ home:URL) -> URL {
        home.appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    static func arguments(_ bundle:URL) -> [String] {
        ["/usr/bin/open","-g",bundle.path,"--args","--menu-only"]
    }

    private static func job(_ home:URL) throws -> Job {
        try PropertyListDecoder().decode(Job.self,from:Data(contentsOf:file(home)))
    }

    static func isEnabled(home:URL = Catalog.home, bundle:URL = Bundle.main.bundleURL) -> Bool {
        guard let item = try? job(home) else { return false }
        return item.Label == label && item.ProgramArguments == arguments(bundle)
            && item.RunAtLoad && item.LimitLoadToSessionType == "Aqua"
    }

    // launchd reads these files on the next login. Do not start another copy
    // of the current GUI or terminate any running server when editing them.
    static func setEnabled(_ enable:Bool,home:URL = Catalog.home,bundle:URL = Bundle.main.bundleURL) throws {
        let url = file(home)
        let fm = FileManager.default
        if fm.fileExists(atPath:url.path) {
            guard try url.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile == true,
                  try job(home).Label == label else { throw Problem(L("登录项文件冲突，已保留原文件。")) }
            if !enable { try fm.removeItem(at:url); return }
        }
        guard enable else { return }
        guard fm.isExecutableFile(atPath:bundle.appendingPathComponent("Contents/MacOS/RexProjects").path),
              !bundle.path.hasPrefix("/Volumes/"), !bundle.path.contains("/AppTranslocation/") else {
            throw Problem(L("请先将 Rex Projects 移入应用程序目录。"))
        }
        try fm.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .xml
        let value = Job(Label:label,ProgramArguments:arguments(bundle),RunAtLoad:true,LimitLoadToSessionType:"Aqua")
        try encoder.encode(value).write(to:url,options:.atomic)
    }

    static func startServer(defaults:UserDefaults = .standard) throws {
        let rex = Rex()
        let host = defaults.string(forKey:"tailName") ?? ""
        let tail = defaults.bool(forKey:"tailEnabled") && NetworkNode.validName(host)
        let options = tail ? ["--tailscale","--tailscale-hostname",host] : []
        try rex.run(["server","start"] + options)
        // Another client can start the server first. Restore only a disabled node.
        if tail, try rex.network().state == "disabled" {
            _ = try rex.network(["on","--hostname",host])
        }
    }
}
