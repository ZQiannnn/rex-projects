import CoreGraphics
import Foundation

// Observe Codex's positioned Kitty PNG transfers without modifying the VT stream.
// Keep only inline bytes. Ignore Kitty file transfer commands.
struct TerminalImages {
    struct Image {
        let id: UInt32
        let cells: CGRect
        let png: Data

        // A local, visible caption is an optional user-activated source. Never
        // interpret OSC links, remote paths or arbitrary scrollback as filenames.
        func originalPath(in viewport: String) -> String? {
            let lines = viewport.components(separatedBy:"\n")
            let row = Int(cells.maxY)
            for line in lines.dropFirst(row).prefix(2) {
                let path = line.trimmingCharacters(in:.whitespaces)
                if path.isEmpty { continue }
                guard path.hasPrefix(NSHomeDirectory()+"/"), path.lowercased().hasSuffix(".png"),
                      !path.contains("/../"), !path.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains)
                else { return nil }
                return path
            }
            return nil
        }
    }
    private struct Transfer {
        let id: UInt32
        let cells: CGRect
        var encoded = Data()
    }
    private enum Phase { case text, escape, csi, apc, graphics, end }
    private var phase = Phase.text
    private var buffer = Data()
    private var anchor: CGPoint?
    private var transfer: Transfer?
    private(set) var images: [Image] = []
    private var changed = false
    private static let limit = 8 * 1024 * 1024

    // Called exclusively on the pane's reader queue. A pipe read may split any
    // escape sequence, including the terminator between two base64 chunks.
    mutating func consume(_ bytes: Data) -> [Image]? {
        changed = false
        for byte in bytes {
            switch phase {
            case .text:
                if byte == 27 { phase = .escape }
                else {
                    anchor = nil
                    if byte == 10 && !images.isEmpty { clear() }
                }
            case .escape:
                switch byte {
                case 91: phase = .csi
                case 95: phase = .apc
                case 99: clear(); phase = .text
                default: anchor = nil; phase = .text
                }
            case .csi:
                if (64...126).contains(byte) {
                    control(byte)
                    buffer.removeAll(keepingCapacity:true)
                    phase = .text
                } else if buffer.count < 40 { buffer.append(byte) }
                else { buffer.removeAll(); anchor = nil; phase = .text }
            case .apc:
                phase = byte == 71 ? .graphics : .text
            case .graphics:
                if byte == 27 { phase = .end }
                else if buffer.count < 8192 { buffer.append(byte) }
                else { buffer.removeAll(); transfer = nil; phase = .text }
            case .end:
                if byte == 92 { packet() } else { transfer = nil }
                buffer.removeAll(keepingCapacity:true)
                phase = .text
            }
        }
        return changed ? images : nil
    }

    private mutating func control(_ final: UInt8) {
        anchor = nil
        if final == 72 || final == 102 { // CUP or HVP, one-based
            let pair = String(decoding:buffer,as:UTF8.self).split(separator:";",omittingEmptySubsequences:false)
            if pair.count == 2, let row = UInt16(pair[0]), let col = UInt16(pair[1]), row > 0, col > 0 {
                anchor = CGPoint(x:Int(col)-1,y:Int(row)-1)
            }
        } else if final == 74 && [50,51].contains(buffer.first) ||
                    (final == 104 || final == 108) && buffer.starts(with:"?1049".utf8) ||
                    [76,77,83,84].contains(final) {
            // A clear, screen switch or scroll invalidates absolute positions.
            clear()
        }
    }

    private mutating func clear() {
        anchor = nil
        transfer = nil
        if !images.isEmpty { images.removeAll(); changed = true }
    }

    private mutating func packet() {
        defer { anchor = nil }
        let separator = buffer.firstIndex(of:59) ?? buffer.endIndex
        guard separator <= 256 else { transfer = nil; return }
        var fields: [Substring:Substring] = [:]
        for part in String(decoding:buffer[..<separator],as:UTF8.self).split(separator:",") {
            let pair = part.split(separator:"=",maxSplits:1)
            if pair.count == 2 { fields[pair[0]] = pair[1] }
        }
        if fields["a"] == "d" {
            transfer = nil
            if let raw = fields["i"], let id = UInt32(raw) {
                images.removeAll { $0.id == id }
                changed = true
            } else { clear() }
            return
        }
        if fields["a"] != nil {
            transfer = nil
            guard fields["a"] == "T", fields["f"] == "100", fields["U"] != "1",
                  (fields["t"] ?? "d") == "d", let anchor,
                  let id = UInt32(fields["i"] ?? ""), let columns = UInt16(fields["c"] ?? ""),
                  let rows = UInt16(fields["r"] ?? ""), columns > 0, rows > 0 else { return }
            transfer = Transfer(id:id,cells:CGRect(origin:anchor,size:CGSize(width:Int(columns),height:Int(rows))))
        }
        guard let count = transfer?.encoded.count, separator < buffer.endIndex,
              count + buffer.count - separator - 1 <= Self.limit else { transfer = nil; return }
        transfer?.encoded.append(contentsOf:buffer[(separator+1)...])
        guard fields["m"] != "1", let finished = transfer else { return }
        transfer = nil
        guard let png = Data(base64Encoded:finished.encoded), png.starts(with:[137,80,78,71,13,10,26,10]) else { return }
        images.removeAll { $0.id == finished.id || $0.cells.intersects(finished.cells) }
        while images.count >= 16 || images.reduce(png.count,{ $0 + $1.png.count }) > Self.limit {
            images.removeFirst()
        }
        images.append(Image(id:finished.id,cells:finished.cells,png:png))
        changed = true
    }
}
