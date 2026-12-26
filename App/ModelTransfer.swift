import Foundation

// Used when the Mac transfer was interrupted. Joining the file does not trust
// either part. QwenFile.install still checks the complete SHA-256 before use.
enum ModelTransfer {
    // A URL may cache the old file size after the tail is appended.
    static func length(_ url:URL) -> Int? {
        guard let info = try? FileManager.default.attributesOfItem(atPath:url.path),
              info[.type] as? FileAttributeType == .typeRegular else { return nil }
        return (info[.size] as? NSNumber)?.intValue
    }
    static func canResume(_ first:URL,_ rest:URL,size:Int) -> Bool {
        guard let offset = length(first), offset > 0, offset < size else { return false }
        return length(rest) == size-offset
    }
    // Foundation can otherwise retain temporary NSData objects across an
    // entire multi-GB copy followed by the verification pass.
    static func read(_ url:URL,consume:(Data) throws -> Void) throws {
        let input = try FileHandle(forReadingFrom:url)
        defer { try? input.close() }
        while true {
            try Task.checkCancellation()
            let eof = try autoreleasepool { () throws -> Bool in
                guard let chunk = try input.read(upToCount:4*1024*1024), !chunk.isEmpty else { return true }
                try consume(chunk)
                return false
            }
            if eof { return }
        }
    }
    // An interrupted transfer can leave a readable, system-owned prefix.
    // Write a new file and leave both original pieces intact on any error.
    static func join(_ first:URL,_ rest:URL,size:Int,install:(URL) throws -> Void) throws {
        guard canResume(first,rest,size:size) else { throw LiveIssue("The model transfer is incomplete.") }
        let temp = first.deletingLastPathComponent().appending(path:UUID().uuidString)
        let fm = FileManager.default
        try Data().write(to:temp,options:.withoutOverwriting)
        defer { try? fm.removeItem(at:temp) }
        do {
            let output = try FileHandle(forWritingTo:temp)
            defer { try? output.close() }
            for source in [first,rest] {
                try read(source) { try output.write(contentsOf:$0) }
            }
            try output.synchronize()
            guard try output.offset() == UInt64(size) else { throw LiveIssue("The model transfer changed.") }
        }
        try Task.checkCancellation()
        try install(temp)
        try? fm.removeItem(at:first)
        try? fm.removeItem(at:rest)
    }
}
