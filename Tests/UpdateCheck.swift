import Foundation

@main struct UpdateCheck {
    static func require(_ pass:Bool) {
        precondition(pass)
    }

    static func fixture(_ url:URL, _ version:String, development:Bool = false) throws {
        let contents = url.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at:contents,withIntermediateDirectories:true)
        let info: [String:Any] = ["RexDevelopmentBuild":development, "CFBundleIdentifier":"local.zqian.rex-projects","CFBundleExecutable":"RexProjects",
                    "CFBundleShortVersionString":version]
        try PropertyListSerialization.data(fromPropertyList:info,format:.xml,options:0)
            .write(to:contents.appendingPathComponent("Info.plist"))
    }

    @MainActor static func main() async throws {
        let a = String(repeating:"a",count:64), b = String(repeating:"b",count:64)
        let manifest = "\(a)  Rex-Projects-0.10.0-arm64.dmg\n\(b)  Rex-Projects-0.10.0-x86_64.dmg\n"
        require(try AppRelease.parse(manifest,current:"0.9.99",arch:"arm64")?.checksum == a)
        require(try AppRelease.parse(manifest,current:"0.9.9",arch:"x86_64")?.checksum == b)
        require(try AppRelease.parse(manifest,current:"0.10.0") == nil)
        require(try AppRelease.parse(manifest,current:"1.0.0") == nil)
        for input in ["",manifest + manifest,manifest.replacingOccurrences(of:"0.10.0",with:"../0.10.0"),
                      manifest.replacingOccurrences(of:"0.10.0",with:"0.10.0-beta"),
                      manifest.replacingOccurrences(of:"  Rex",with:"x  Rex")] {
            do {
                _ = try AppRelease.parse(input,current:"0.9.14")
                fatalError("Invalid manifest accepted")
            } catch UpdateError.manifest {}
        }

        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Update test " + UUID().uuidString)
        defer { try? fm.removeItem(at:root) }
        let app = root.appendingPathComponent("Rex Projects.app",isDirectory:true)
        try fixture(app,"0.0.0",development:true)
        do {
            _ = try AppRelease(version:"0.1.0",checksum:a).prepare(for:app,current:"0.0.0",verifying:{})
            fatalError("Development build accepted a release update")
        } catch UpdateError.location {}
        try fixture(app,"0.0.0")
        func version() throws -> String? { try AppRelease.info(app)["CFBundleShortVersionString"] as? String }

        let update: StagedUpdate
        let expected: String
        if CommandLine.arguments.contains("--live") {
            guard let release = try AppRelease.latest(current:"0.0.0") else { fatalError("No release") }
            expected = release.version
            print("Checking signed release",release.filename)
            update = try release.prepare(for:app,current:"0.0.0",verifying:{ print("Downloaded") })
        } else {
            expected = "0.1.0"
            update = try StagedUpdate(target:app)
            try fixture(update.staged,expected)
        }
        do {
            try await update.install { url in
                require(url == app)
                require(try version() == expected)
                throw UpdateError.launch
            }
            fatalError("Launch failure ignored")
        } catch UpdateError.launch {}
        require(try version() == "0.0.0")
        require(!fm.fileExists(atPath:update.staged.deletingLastPathComponent().path))

        let concurrent = try StagedUpdate(target:app)
        try fixture(concurrent.staged,"0.2.0")
        let pinned = try fm.attributesOfItem(atPath:app.path)[.systemFileNumber] as? UInt64
        let next = try StagedUpdate(target:app,preserveBundle:true)
        try fixture(next.staged,"0.1.0")
        try await next.install { _ in require(try version() == "0.1.0") }
        require(try fm.attributesOfItem(atPath:app.path)[.systemFileNumber] as? UInt64 == pinned && pinned != nil)
        do {
            try await concurrent.install { _ in fatalError("Replaced an unrelated bundle") }
            fatalError("Stale update accepted")
        } catch UpdateError.changed {}
        require(try version() == "0.1.0")
        require(try fm.contentsOfDirectory(atPath:root.path) == [app.lastPathComponent])
        print("PASS update manifests, version comparison, swap, rollback and concurrent replacement")
    }
}
