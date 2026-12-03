import Foundation
import Testing
import zlib

@testable import TypstKit

/// Builds tar archives in-memory for exercising the extractor.
private enum TarBuilder {
    static func header(name: String, size: Int, type: UInt8 = UInt8(ascii: "0"), prefix: String = "") -> [UInt8] {
        var block = [UInt8](repeating: 0, count: 512)
        func write(_ string: String, at offset: Int, max length: Int) {
            for (i, byte) in string.utf8.prefix(length).enumerated() { block[offset + i] = byte }
        }
        write(name, at: 0, max: 100)
        write(String(format: "%07o", size), at: 124, max: 8)
        block[156] = type
        write("ustar", at: 257, max: 6)
        write(prefix, at: 345, max: 155)
        // Header checksum: spaces during computation, then octal.
        for i in 148..<156 { block[i] = UInt8(ascii: " ") }
        let sum = block.reduce(0) { $0 + Int($1) }
        write(String(format: "%06o", sum), at: 148, max: 6)
        block[154] = 0
        block[155] = UInt8(ascii: " ")
        return block
    }

    static func entry(name: String, body: [UInt8], type: UInt8 = UInt8(ascii: "0"), prefix: String = "") -> [UInt8] {
        var out = header(name: name, size: body.count, type: type, prefix: prefix)
        out.append(contentsOf: body)
        let remainder = body.count % 512
        if remainder != 0 { out.append(contentsOf: [UInt8](repeating: 0, count: 512 - remainder)) }
        return out
    }

    static func archive(_ entries: [[UInt8]]) -> Data {
        var out = entries.flatMap { $0 }
        out.append(contentsOf: [UInt8](repeating: 0, count: 1024))
        return Data(out)
    }

    static func gzip(_ data: Data) -> Data {
        var stream = z_stream()
        deflateInit2_(&stream, Z_BEST_SPEED, Z_DEFLATED, 15 + 16, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        defer { deflateEnd(&stream) }
        var output = Data()
        data.withUnsafeBytes { input in
            stream.next_in = UnsafeMutablePointer(mutating: input.baseAddress!.assumingMemoryBound(to: Bytef.self))
            stream.avail_in = uInt(data.count)
            let scratch = UnsafeMutablePointer<UInt8>.allocate(capacity: 256 * 1024)
            defer { scratch.deallocate() }
            repeat {
                stream.next_out = scratch
                stream.avail_out = uInt(256 * 1024)
                deflate(&stream, Z_FINISH)
                let produced = 256 * 1024 - Int(stream.avail_out)
                if produced > 0 { output.append(scratch, count: produced) }
            } while stream.avail_out == 0
        }
        return output
    }
}

@Suite("Archive security hardening")
struct ArchiveSecurityTests {
    @Test("Inflation beyond the cap is rejected (gzip bomb protection)")
    func inflationCap() throws {
        // 300 MB of zeros compresses to well under 1 MB — a classic bomb.
        let bomb = Data(repeating: 0, count: 300 * 1024 * 1024)
        let compressed = TarBuilder.gzip(bomb)
        #expect(compressed.count < 2 * 1024 * 1024)

        let previous = TarArchive.maxInflatedSize
        TarArchive.maxInflatedSize = 64 * 1024 * 1024
        defer { TarArchive.maxInflatedSize = previous }
        #expect(throws: ArchiveFormatError.self) {
            try TarArchive.gunzip(compressed)
        }
    }

    @Test("PAX extended-header path overrides the truncated header name")
    func paxPath() throws {
        let longName = "nested/" + String(repeating: "deep/", count: 30) + "file.typ"
        #expect(longName.count > 100)
        // PAX record: "<len> path=<name>\n"
        let record = " path=\(longName)\n"
        // Digit-width fixpoint: the length prefix counts its own digits.
        var length = String(record.count + 1).count + record.count
        while String(length).count + record.count != length {
            length = String(length).count + record.count
        }
        let paxBody = Array("\(length)\(record)".utf8)

        let paxEntry = TarBuilder.entry(name: "./PaxHeaders/x", body: paxBody, type: UInt8(ascii: "x"))
        // The file header carries a truncated name; PAX must win.
        let fileEntry = TarBuilder.entry(name: String(longName.prefix(99)), body: Array("content".utf8))
        let entries = TarArchive.extract(TarBuilder.archive([paxEntry, fileEntry]))
        #expect(entries.count == 1)
        #expect(entries[0].name == longName)
        #expect(entries[0].data == Data("content".utf8))
    }

    @Test("Path sanitization blocks traversal and absolute paths")
    func sanitization() {
        #expect(TarArchive.sanitizedPath("../evil") == "evil")
        #expect(TarArchive.sanitizedPath("../../etc/passwd") == "etc/passwd")
        #expect(TarArchive.sanitizedPath("/abs/path") == "abs/path")
        #expect(TarArchive.sanitizedPath("./ok/file.typ") == "ok/file.typ")
        #expect(TarArchive.sanitizedPath("a/../../b") == "a/b")  // filter semantics: contained, never escaping
        #expect(TarArchive.sanitizedPath("../") == nil)
        #expect(TarArchive.sanitizedPath("") == nil)
    }

    @Test("Non-regular entries (symlinks, devices) are not extracted")
    func nonRegularSkipped() {
        let symlink = TarBuilder.entry(name: "link", body: [], type: UInt8(ascii: "2"))
        let device = TarBuilder.entry(name: "dev", body: [], type: UInt8(ascii: "3"))
        let file = TarBuilder.entry(name: "real.typ", body: Array("x".utf8))
        let entries = TarArchive.extract(TarBuilder.archive([symlink, device, file]))
        #expect(entries.map(\.name) == ["real.typ"])
    }

    @Test("GNU long names survive round-trip")
    func gnuLongName() {
        let longName = String(repeating: "a", count: 150) + ".typ"
        let longEntry = TarBuilder.entry(name: "./@LongLink", body: Array(longName.utf8) + [0], type: UInt8(ascii: "L"))
        let fileEntry = TarBuilder.entry(name: "truncated", body: Array("body".utf8))
        let entries = TarArchive.extract(TarBuilder.archive([longEntry, fileEntry]))
        #expect(entries.first?.name == longName)
    }
}
