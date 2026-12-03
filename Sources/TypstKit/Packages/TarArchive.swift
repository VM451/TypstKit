import Foundation
import zlib

struct ArchiveFormatError: Error {
    var detail: String
}

/// Minimal tar.gz extraction using the system zlib — no third-party
/// dependencies, no process spawning (FR: App Store safe).
enum TarArchive {
    /// Inflates gzip data using zlib's automatic gzip/zlib detection.
    static func gunzip(_ data: Data) throws -> Data {
        var stream = z_stream()
        var status = withUnsafeMutablePointer(to: &stream) { ptr in
            inflateInit2_(ptr, 15 + 32, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        }
        guard status == Z_OK else { throw ArchiveFormatError(detail: "inflateInit failed") }
        defer { inflateEnd(&stream) }

        let chunkSize = 256 * 1024
        var output = Data()
        output.reserveCapacity(data.count * 3)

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

    /// Extracts regular files from a tar archive (ustar/POSIX, including
    /// long-name `L` entries as produced by registry tarballs).
    static func extract(_ tar: Data) -> [Entry] {
        var entries: [Entry] = []
        var offset = 0
        var pendingLongName: String?
        let bytes = [UInt8](tar)
        while offset + 512 <= bytes.count {
            let header = bytes[offset..<offset + 512]
            // End-of-archive: zero block.
            if header.allSatisfy({ $0 == 0 }) { break }

            let name = field(header, 0, 100)
            let size = octal(header, 124, 12) ?? 0
            let typeFlag = header[header.startIndex + 156]
            let prefix = field(header, 345, 155)
            offset += 512

            let blocks = (size + 511) / 512
            let dataEnd = offset + size
            guard dataEnd <= bytes.count else { break }
            let body = Data(bytes[offset..<dataEnd])
            offset += blocks * 512

            switch typeFlag {
            case UInt8(ascii: "L"):  // GNU long name: body is the real name
                pendingLongName = String(decoding: body.split(separator: 0).first ?? [], as: UTF8.self)
            case UInt8(ascii: "0"), 0:  // regular file
                var full = name
                if !prefix.isEmpty { full = prefix + "/" + name }
                if let long = pendingLongName { full = long; pendingLongName = nil }
                entries.append(Entry(name: full, data: body))
            default:
                pendingLongName = nil
            }
        }
        return entries
    }

    private static func field(_ header: ArraySlice<UInt8>, _ start: Int, _ length: Int) -> String {
        let slice = header[header.startIndex + start..<header.startIndex + start + length]
        let trimmed = slice.prefix { $0 != 0 }
        return String(decoding: trimmed, as: UTF8.self)
    }

    private static func octal(_ header: ArraySlice<UInt8>, _ start: Int, _ length: Int) -> Int? {
        let text = field(header, start, length).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : Int(text, radix: 8)
    }
}
