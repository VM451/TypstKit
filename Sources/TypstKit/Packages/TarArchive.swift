import Foundation
import zlib

struct ArchiveFormatError: Error {
    var detail: String
}

/// Minimal tar.gz extraction using the system zlib — no third-party
/// dependencies, no process spawning (FR: App Store safe).
///
/// Security posture: package archives are community content, so extraction
/// is treated as untrusted input. Inflation is capped (gzip-bomb
/// protection), entry counts are capped, only regular files are extracted
/// (no symlinks/devices/fifos), and the downloader sanitizes every entry
/// path before writing.
enum TarArchive {
    /// Default maximum decompressed archive size accepted, in bytes.
    /// Registry packages are typically a few hundred kilobytes; this is
    /// generous.
    static let defaultMaxInflatedSize = 256 * 1024 * 1024

    /// Maximum number of files extracted from one archive.
    static let maxEntries = 50_000

    /// Inflates gzip data using zlib's automatic gzip/zlib detection.
    /// Throws when the decompressed payload exceeds `maxInflatedSize`
    /// rather than exhausting host memory.
    static func gunzip(_ data: Data, maxInflatedSize: Int = defaultMaxInflatedSize) throws -> Data {
        var stream = z_stream()
        var status = withUnsafeMutablePointer(to: &stream) { ptr in
            inflateInit2_(ptr, 15 + 32, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        }
        guard status == Z_OK else { throw ArchiveFormatError(detail: "inflateInit failed") }
        defer { inflateEnd(&stream) }

        let chunkSize = 256 * 1024
        var output = Data()
        output.reserveCapacity(min(data.count * 3, maxInflatedSize))

        return try data.withUnsafeBytes { inputBytes in
            guard let inputBase = inputBytes.baseAddress else { return Data() }
            stream.next_in = UnsafeMutablePointer(mutating: inputBase.assumingMemoryBound(to: Bytef.self))
            stream.avail_in = uInt(data.count)

            let scratch = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
            defer { scratch.deallocate() }

            repeat {
                stream.next_out = scratch
                stream.avail_out = uInt(chunkSize)
                status = inflate(&stream, Z_NO_FLUSH)
                guard status == Z_OK || status == Z_STREAM_END || status == Z_BUF_ERROR else {
                    throw ArchiveFormatError(detail: "inflate error \(status)")
                }
                let produced = chunkSize - Int(stream.avail_out)
                if produced > 0 {
                    if output.count + produced > maxInflatedSize {
                        throw ArchiveFormatError(detail: "archive exceeds maximum inflated size")
                    }
                    output.append(scratch, count: produced)
                }
                if stream.avail_in == 0 && produced == 0 { break }
            } while status != Z_STREAM_END
            return output
        }
    }

    struct Entry {
        var name: String
        var data: Data
    }

    /// Extracts regular files from a tar archive (ustar/POSIX), including
    /// GNU long-name `L` entries and PAX extended-header `path` overrides.
    static func extract(_ tar: Data) -> [Entry] {
        var entries: [Entry] = []
        var offset = tar.startIndex
        var pendingLongName: String?
        var pendingPaxPath: String?

        while offset + 512 <= tar.endIndex, entries.count < maxEntries {
            let headerEnd = offset + 512
            // End-of-archive: zero block.
            if tar[offset..<headerEnd].allSatisfy({ $0 == 0 }) { break }

            let name = field(tar, offset, 0, 100)
            let size = octal(tar, offset, 124, 12) ?? 0
            let typeFlag = tar[offset + 156]
            let prefix = field(tar, offset, 345, 155)
            offset = headerEnd

            let blocks = (size + 511) / 512
            let dataEnd = offset + size
            guard dataEnd <= tar.endIndex else { break }
            let body = Data(tar[offset..<dataEnd])
            offset += blocks * 512

            switch typeFlag {
            case UInt8(ascii: "L"):  // GNU long name: body is the real name
                pendingLongName = String(decoding: body.split(separator: 0).first ?? [], as: UTF8.self)
            case UInt8(ascii: "x"):  // PAX extended header for the next entry
                if let path = paxPath(body) { pendingPaxPath = path }
            case UInt8(ascii: "g"):  // PAX global header: no file relevance
                break
            case UInt8(ascii: "0"), 0:  // regular file
                var full = name
                if !prefix.isEmpty { full = prefix + "/" + name }
                if let long = pendingLongName { full = long }
                if let pax = pendingPaxPath { full = pax }
                pendingLongName = nil
                pendingPaxPath = nil
                entries.append(Entry(name: full, data: body))
            default:
                pendingLongName = nil
                pendingPaxPath = nil
            }
        }
        return entries
    }

    /// Parses the `path` record out of a PAX extended-header body.
    /// Records are `<length> <key>=<value>\n` where length covers the
    /// whole record including the digits and newline.
    private static func paxPath(_ body: Data) -> String? {
        var index = body.startIndex
        while index < body.endIndex {
            guard let space = body[index...].firstIndex(of: UInt8(ascii: " ")),
                  let length = Int(String(decoding: body[index..<space], as: UTF8.self)),
                  length > 0, index + length <= body.endIndex else { break }
            let record = body[(space + 1)..<(index + length - 1)]  // strip trailing newline
            if record.starts(with: [UInt8(ascii: "p"), UInt8(ascii: "a"), UInt8(ascii: "t"), UInt8(ascii: "h"), UInt8(ascii: "=")]) {
                return String(decoding: record.dropFirst(5), as: UTF8.self)
            }
            index += length
        }
        return nil
    }

    private static func field(_ tar: Data, _ base: Data.Index, _ start: Int, _ length: Int) -> String {
        let slice = tar[(base + start)..<(base + start + length)]
        let trimmed = slice.prefix { $0 != 0 }
        return String(decoding: trimmed, as: UTF8.self)
    }

    private static func octal(_ tar: Data, _ base: Data.Index, _ start: Int, _ length: Int) -> Int? {
        let text = field(tar, base, start, length).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : Int(text, radix: 8)
    }

    /// Sanitizes an archive entry path for writing inside a destination
    /// directory: drops `.`/`..`/empty segments and leading slashes, so an
    /// entry cannot escape the destination or overwrite absolute paths.
    /// Returns nil when nothing safe remains.
    static func sanitizedPath(_ name: String) -> String? {
        let safe = name
            .split(separator: "/")
            .filter { $0 != ".." && $0 != "." && !$0.isEmpty }
            .joined(separator: "/")
        return safe.isEmpty ? nil : safe
    }
}
