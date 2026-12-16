import Foundation

enum TerminalReplay {
    // The helper prefixes the initial VT screen with a big-endian byte count.
    // A pipe read may return a short chunk, even before EOF.
    static func read(from pipe:FileHandle) throws -> Data? {
        func exact(_ count:Int) throws -> Data? {
            var result = Data()
            while result.count < count {
                guard let bytes = try pipe.read(upToCount:min(65536,count - result.count)), !bytes.isEmpty else { return nil }
                result.append(bytes)
            }
            return result
        }
        guard let header = try exact(4) else { return nil }
        let length = header.reduce(0) { ($0 << 8) | Int($1) }
        guard length <= 64 * 1024 * 1024 else { return nil }
        return try exact(length)
    }
}
