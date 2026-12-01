//
//  GitWire.swift
//  Page Workshop
//
//  // REM: Just enough of git to read and save a GitHub wiki. A wiki is its own git repository
//  // REM: (<repo>.wiki.git) that the REST API can't reach, so the app speaks git's smart HTTP
//  // REM: protocol itself: fetch the newest commit (depth 1), read its tree, and push ONE new
//  // REM: commit. No libgit2 and no git command — iOS has neither (design notes 2026-11-29).
//  // REM: zlib is part of the OS on Mac and iPhone, so nothing third-party is added.
//  // REM: Format references: git's Documentation/gitprotocol-pack.txt, gitformat-pack.txt.
//

import Foundation
import CryptoKit
import zlib

nonisolated enum GitObjectType: Int, Sendable {
    case commit = 1, tree = 2, blob = 3, tag = 4

    var name: String {
        switch self {
        case .commit: "commit"
        case .tree: "tree"
        case .blob: "blob"
        case .tag: "tag"
        }
    }
}

nonisolated struct GitObject: Sendable {
    let type: GitObjectType
    let data: Data

    /// The object's id: SHA-1 of "<type> <size>\0<data>".
    var sha: String { Self.sha(type: type, data: data) }

    static func sha(type: GitObjectType, data: Data) -> String {
        var hasher = Insecure.SHA1()
        hasher.update(data: Data("\(type.name) \(data.count)\0".utf8))
        hasher.update(data: data)
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

nonisolated struct GitTreeEntry: Sendable, Equatable {
    var mode: String
    var name: String
    var sha: String

    var isTree: Bool { mode == "40000" }
}

nonisolated enum GitWireError: LocalizedError {
    case badResponse(String)

    var errorDescription: String? {
        switch self {
        case .badResponse(let detail): "GitHub's wiki sent something Page Workshop couldn't read (\(detail))."
        }
    }
}

// MARK: - pkt-line

nonisolated enum PktLine {
    static func line(_ text: String) -> Data {
        let payload = Data(text.utf8)
        return Data(String(format: "%04x", payload.count + 4).utf8) + payload
    }

    static let flush = Data("0000".utf8)

    /// Reads pkt-lines from the start of `data`. Stops at the first line whose payload isn't a
    /// pkt-line (the pack), or at the end. Returns the payloads (nil = flush) and where it stopped.
    static func read(_ data: Data, stopAfter stop: (String) -> Bool = { _ in false }) -> (lines: [String?], end: Int) {
        var lines: [String?] = []
        var index = data.startIndex
        while index + 4 <= data.endIndex {
            guard let header = String(data: data[index..<index + 4], encoding: .ascii),
                  let length = Int(header, radix: 16) else { break }
            if length == 0 {
                lines.append(nil)
                index += 4
                continue
            }
            guard length >= 4, index + length <= data.endIndex else { break }
            let text = String(decoding: data[index + 4..<index + length], as: UTF8.self)
            lines.append(text)
            index += length
            if stop(text) { break }
        }
        return (lines, index - data.startIndex)
    }
}

// MARK: - zlib

nonisolated enum Zlib {
    /// Inflates one zlib stream at the start of `data`. Returns the bytes and how many input
    /// bytes the stream used, because pack entries sit back to back with no length in front.
    static func inflate(_ input: UnsafeRawBufferPointer, expectedSize: Int) throws -> (Data, consumed: Int) {
        var stream = z_stream()
        guard inflateInit_(&stream, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw GitWireError.badResponse("zlib")
        }
        defer { inflateEnd(&stream) }
        var output = Data(count: max(expectedSize, 1))
        var status: Int32 = Z_OK
        stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: Bytef.self).baseAddress)
        stream.avail_in = uInt(input.count)
        while status == Z_OK {
            if Int(stream.total_out) >= output.count { output.count *= 2 }
            let produced = Int(stream.total_out)
            status = output.withUnsafeMutableBytes { (outBuffer: UnsafeMutableRawBufferPointer) in
                stream.next_out = outBuffer.bindMemory(to: Bytef.self).baseAddress! + produced
                stream.avail_out = uInt(outBuffer.count - produced)
                return zlib.inflate(&stream, Z_NO_FLUSH)
            }
        }
        guard status == Z_STREAM_END else { throw GitWireError.badResponse("zlib \(status)") }
        output.count = Int(stream.total_out)
        return (output, Int(stream.total_in))
    }

    static func deflate(_ data: Data) throws -> Data {
        var length = compressBound(uLong(data.count))
        var output = Data(count: Int(length))
        let status = output.withUnsafeMutableBytes { (outBuffer: UnsafeMutableRawBufferPointer) in
            data.withUnsafeBytes { (inBuffer: UnsafeRawBufferPointer) in
                compress2(outBuffer.bindMemory(to: Bytef.self).baseAddress!, &length,
                          inBuffer.bindMemory(to: Bytef.self).baseAddress, uLong(data.count), Z_DEFAULT_COMPRESSION)
            }
        }
        guard status == Z_OK else { throw GitWireError.badResponse("compress \(status)") }
        output.count = Int(length)
        return output
    }
}

// MARK: - Packs

nonisolated enum GitPack {
    /// Every object in a pack, deltas resolved, by id.
    static func read(_ pack: Data) throws -> [String: GitObject] {
        let bytes = [UInt8](pack)
        return try bytes.withUnsafeBytes { raw in try read(bytes, raw) }
    }

    private static func read(_ bytes: [UInt8], _ raw: UnsafeRawBufferPointer) throws -> [String: GitObject] {
        guard bytes.count >= 32, bytes[0..<4] == [0x50, 0x41, 0x43, 0x4B] else {
            throw GitWireError.badResponse("no pack")
        }
        let count = Int(bytes[8]) << 24 | Int(bytes[9]) << 16 | Int(bytes[10]) << 8 | Int(bytes[11])
        var index = 12
        var byOffset: [Int: GitObject] = [:]
        var bySHA: [String: GitObject] = [:]
        var pendingRef: [(offset: Int, base: String, delta: Data)] = []

        for _ in 0..<count {
            let start = index
            var byte = bytes[index]; index += 1
            let typeCode = Int(byte >> 4) & 7
            var size = Int(byte & 0x0F)
            var shift = 4
            while byte & 0x80 != 0 {
                byte = bytes[index]; index += 1
                size |= Int(byte & 0x7F) << shift
                shift += 7
            }
            switch typeCode {
            case 1, 2, 3, 4:
                let (data, used) = try Zlib.inflate(UnsafeRawBufferPointer(rebasing: raw[index...]), expectedSize: size)
                index += used
                let object = GitObject(type: GitObjectType(rawValue: typeCode)!, data: data)
                byOffset[start] = object
                bySHA[object.sha] = object
            case 6:  // OFS_DELTA: base is earlier in this pack
                byte = bytes[index]; index += 1
                var distance = Int(byte & 0x7F)
                while byte & 0x80 != 0 {
                    byte = bytes[index]; index += 1
                    distance = ((distance + 1) << 7) | Int(byte & 0x7F)
                }
                let (delta, used) = try Zlib.inflate(UnsafeRawBufferPointer(rebasing: raw[index...]), expectedSize: size)
                index += used
                guard let base = byOffset[start - distance] else { throw GitWireError.badResponse("delta base") }
                let object = GitObject(type: base.type, data: try applyDelta(delta, to: base.data))
                byOffset[start] = object
                bySHA[object.sha] = object
            case 7:  // REF_DELTA: base named by id
                let base = bytes[index..<index + 20].map { String(format: "%02x", $0) }.joined()
                index += 20
                let (delta, used) = try Zlib.inflate(UnsafeRawBufferPointer(rebasing: raw[index...]), expectedSize: size)
                index += used
                pendingRef.append((start, base, delta))
            default:
                throw GitWireError.badResponse("object type \(typeCode)")
            }
        }
        // REF_DELTAs can point at objects later in the pack; resolve until nothing changes.
        while !pendingRef.isEmpty {
            let before = pendingRef.count
            pendingRef = try pendingRef.filter { item in
                guard let base = bySHA[item.base] else { return true }
                let object = GitObject(type: base.type, data: try applyDelta(item.delta, to: base.data))
                byOffset[item.offset] = object
                bySHA[object.sha] = object
                return false
            }
            if pendingRef.count == before { throw GitWireError.badResponse("missing delta base") }
        }
        return bySHA
    }

    static func applyDelta(_ delta: Data, to base: Data) throws -> Data {
        let d = [UInt8](delta)
        let b = [UInt8](base)
        var i = 0
        func varint() -> Int {
            var value = 0, shift = 0
            while i < d.count {
                let byte = d[i]; i += 1
                value |= Int(byte & 0x7F) << shift
                shift += 7
                if byte & 0x80 == 0 { break }
            }
            return value
        }
        _ = varint()  // base size
        let resultSize = varint()
        var out = [UInt8]()
        out.reserveCapacity(resultSize)
        while i < d.count {
            let op = d[i]; i += 1
            if op & 0x80 != 0 {
                var offset = 0, size = 0
                for bit in 0..<4 where op & (1 << bit) != 0 { offset |= Int(d[i]) << (8 * bit); i += 1 }
                for bit in 0..<3 where op & (0x10 << bit) != 0 { size |= Int(d[i]) << (8 * bit); i += 1 }
                if size == 0 { size = 0x10000 }
                guard offset + size <= b.count else { throw GitWireError.badResponse("delta copy") }
                out.append(contentsOf: b[offset..<offset + size])
            } else if op > 0 {
                let n = Int(op)
                guard i + n <= d.count else { throw GitWireError.badResponse("delta insert") }
                out.append(contentsOf: d[i..<i + n])
                i += n
            } else {
                throw GitWireError.badResponse("delta op 0")
            }
        }
        guard out.count == resultSize else { throw GitWireError.badResponse("delta size") }
        return Data(out)
    }

    /// A pack of whole (non-delta) objects, for a push.
    static func write(_ objects: [GitObject]) throws -> Data {
        var pack = Data("PACK".utf8)
        for value in [UInt32(2), UInt32(objects.count)] {
            withUnsafeBytes(of: value.bigEndian) { pack.append(contentsOf: $0) }
        }
        for object in objects {
            var size = object.data.count
            var byte = UInt8(object.type.rawValue << 4) | UInt8(size & 0x0F)
            size >>= 4
            while size > 0 {
                pack.append(byte | 0x80)
                byte = UInt8(size & 0x7F)
                size >>= 7
            }
            pack.append(byte)
            pack.append(try Zlib.deflate(object.data))
        }
        pack.append(contentsOf: Insecure.SHA1.hash(data: pack))
        return pack
    }
}

// MARK: - Trees and commits

nonisolated enum GitTree {
    static func parse(_ data: Data) throws -> [GitTreeEntry] {
        let bytes = [UInt8](data)
        var entries: [GitTreeEntry] = []
        var i = 0
        while i < bytes.count {
            guard let space = bytes[i...].firstIndex(of: 0x20),
                  let nul = bytes[space...].firstIndex(of: 0), nul + 21 <= bytes.count else {
                throw GitWireError.badResponse("tree")
            }
            let mode = String(decoding: bytes[i..<space], as: UTF8.self)
            let name = String(decoding: bytes[(space + 1)..<nul], as: UTF8.self)
            let sha = bytes[(nul + 1)..<(nul + 21)].map { String(format: "%02x", $0) }.joined()
            entries.append(GitTreeEntry(mode: mode, name: name, sha: sha))
            i = nul + 21
        }
        return entries
    }

    static func serialize(_ entries: [GitTreeEntry]) -> Data {
        // Git's order: by name, with a folder compared as if it ended in "/".
        let sorted = entries.sorted {
            Array(($0.isTree ? $0.name + "/" : $0.name).utf8)
                .lexicographicallyPrecedes(Array(($1.isTree ? $1.name + "/" : $1.name).utf8))
        }
        var data = Data()
        for entry in sorted {
            data.append(Data("\(entry.mode) \(entry.name)\0".utf8))
            data.append(hexBytes(entry.sha))
        }
        return data
    }

    static func hexBytes(_ hex: String) -> Data {
        var data = Data()
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            data.append(UInt8(hex[index..<next], radix: 16) ?? 0)
            index = next
        }
        return data
    }
}

nonisolated enum GitCommit {
    static func treeSHA(of data: Data) throws -> String {
        let text = String(decoding: data, as: UTF8.self)
        guard let line = text.split(separator: "\n").first, line.hasPrefix("tree ") else {
            throw GitWireError.badResponse("commit")
        }
        return String(line.dropFirst(5))
    }

    static func make(tree: String, parent: String, author: String, email: String, message: String, date: Date = .now) -> GitObject {
        let stamp = "\(Int(date.timeIntervalSince1970)) +0000"
        let cleanName = author.replacingOccurrences(of: "<", with: "").replacingOccurrences(of: ">", with: "")
        let body = """
        tree \(tree)
        parent \(parent)
        author \(cleanName) <\(email)> \(stamp)
        committer \(cleanName) <\(email)> \(stamp)

        \(message.trimmingCharacters(in: .whitespacesAndNewlines))

        """
        return GitObject(type: .commit, data: Data(body.utf8))
    }
}
