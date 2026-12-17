import AppKit

@main @MainActor struct InstallDev {
    static func main() async {
        do { try await install() }
        catch {
            print(error.localizedDescription)
            exit(1)
        }
    }

    static func install() async throws {
        let fm = FileManager.default
        let target = URL(fileURLWithPath:"/Applications/Rex Projects.app",isDirectory:true)
        let source = URL(fileURLWithPath:".build/Rex Projects.app",isDirectory:true)
        guard try target.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink == false,
              try AppRelease.info(source)["RexDevelopmentBuild"] as? Bool == true else {
            throw UpdateError.location
        }
        let old = NSRunningApplication.runningApplications(withBundleIdentifier:"local.zqian.rex-projects")
            .filter { $0.bundleURL?.path == target.path }
        let swap = try StagedUpdate(target:target,preserveBundle:true)
        do {
            _ = try Command.run("/usr/bin/ditto",[source.path,swap.staged.path],timeout:90)
            _ = try Command.run("/usr/bin/codesign",["--verify","--strict","--deep",swap.staged.path],timeout:60)
            let info = try AppRelease.info(target)
            if info["RexDevelopmentBuild"] as? Bool != true {
                let backups = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Rex Projects/Backups")
                try fm.createDirectory(at:backups,withIntermediateDirectories:true)
                let dir = backups.appendingPathComponent("pre-dev-" + UUID().uuidString)
                try fm.createDirectory(at:dir,withIntermediateDirectories:false)
                let backup = dir.appendingPathComponent("Rex Projects.app")
                _ = try Command.run("/usr/bin/ditto",[target.path,backup.path],timeout:90)
                _ = try Command.run("/usr/bin/codesign",["--verify","--strict","--deep",backup.path],timeout:60)
                print("已备份",backup.path)
            }
            // Two simultaneous GUI instances at the same path leave the running
            // indicator on a second Dock tile. Leave the detached server alone.
            for app in old where !app.isTerminated { app.terminate() }
            for _ in 0..<50 {
                if old.allSatisfy({ $0.isTerminated }) { break }
                try await Task.sleep(for:.milliseconds(100))
            }
            guard old.allSatisfy({ $0.isTerminated }) else {
                throw Problem("旧版 Rex Projects 尚未退出，已保留原安装。请保存并退出后重试。")
            }
        } catch {
            swap.discard()
            throw error
        }
        do {
            try await swap.install { url in
                let next = try await NSWorkspace.shared.openApplication(at:url,configuration:.init())
                guard next.bundleURL?.path == url.path else { throw UpdateError.launch }
                for _ in 0..<150 {
                    if next.isFinishedLaunching || next.isTerminated { break }
                    try await Task.sleep(for:.milliseconds(100))
                }
                guard next.isFinishedLaunching && !next.isTerminated else {
                    next.terminate()
                    throw UpdateError.launch
                }
                print("已启动开发版",next.processIdentifier)
            }
        } catch UpdateError.launch {
            // StagedUpdate has already restored the previous bundle.
            if !old.isEmpty {
                _ = try? await NSWorkspace.shared.openApplication(at:target,configuration:.init())
            }
            throw UpdateError.launch
        }
    }
}
