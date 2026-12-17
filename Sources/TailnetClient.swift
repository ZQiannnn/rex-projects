import Foundation

// Rex owns the terminal sessions. Only one process may own the tsnet state.
// Serialize toggles and automatic restoration, including the legacy handoff.
enum TailnetClient {
    private static let lock = NSLock()
    private static let executable = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/rex-tailnet").path
    static var available:Bool { FileManager.default.isExecutableFile(atPath:executable) }

    private static func call(_ args:[String]) throws -> NetworkNode {
        let data = try Command.run(executable,args,timeout:15)
        let node = try JSONDecoder().decode(NetworkNode.self,from:data)
        TailnetRoutes.shared.setProxy(node.proxy)
        return node
    }

    static func network(_ action:[String], rex:Rex) throws -> NetworkNode {
        try lock.withLock {
            let managed = try call(["status"])
            if managed.state != "disabled" {
                if action.isEmpty || action.first == "on" { return managed }
                return try call(action)
            }
            let original = try rex.serverNetwork()
            if action.isEmpty { return original }
            guard action.first == "on" else { return try rex.serverNetwork(action) }
            guard let name = action.last, NetworkNode.validName(name) else { throw Problem(L("主机名无效")) }
            let previous = original.pairingAddress
            if original.state != "disabled" {
                guard original.state == "running", previous != nil,
                      original.allow_tailnet_members != true,
                      original.dns_name?.lowercased().hasPrefix(name.lowercased()+".") == true else { return original }
                guard try rex.serverNetwork(["off"]).state == "disabled" else { throw Problem(L("连接失败")) }
            }
            do {
                var result = try call(["on",name])
                if let previous {
                    for _ in 0..<50 {
                        if result.pairingAddress != nil { break }
                        if result.state == "needs_login" || result.state == "disabled" { break }
                        Thread.sleep(forTimeInterval:0.3)
                        result = try call(["status"])
                    }
                    guard result.pairingAddress == previous else { throw Problem(L("连接失败")) }
                }
                return result
            } catch {
                if previous != nil {
                    guard try call(["off"]).state == "disabled" else { throw Problem(L("连接失败")) }
                    _ = try rex.serverNetwork(["on","--hostname",name])
                }
                throw error
            }
        }
    }
}
