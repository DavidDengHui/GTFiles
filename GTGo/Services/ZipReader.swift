import Foundation
import Compression

/// 纯 Swift 的 ZIP 读取（中央目录解析 + 存储/Deflate 解压）。
/// 与 ZipWriter 对应，供「解压到此处」使用；不支持 ZIP64 与加密条目。
enum ZipReader {
    struct Entry {
        let name: String
        let isDirectory: Bool
        let method: UInt16
        let crc32: UInt32
        let compressedSize: Int
        let uncompressedSize: Int
        let localHeaderOffset: Int
        let unixMode: UInt16?
    }

    enum ZipError: LocalizedError {
        case invalidArchive
        case zip64Unsupported
        case entryCorrupted(String)
        case unsafeName(String)
        case decompressionFailed(String)

        var errorDescription: String? {
            switch self {
            case .invalidArchive: return "不是有效的 ZIP 文件"
            case .zip64Unsupported: return "暂不支持 ZIP64 格式"
            case .entryCorrupted(let name): return "条目损坏：\(name)"
            case .unsafeName(let name): return "条目路径不安全：\(name)"
            case .decompressionFailed(let name): return "解压失败：\(name)"
            }
        }
    }

    static func entries(in data: Data) throws -> [Entry] {
        guard let eocd = findEOCD(data) else { throw ZipError.invalidArchive }
        let entryCount = Int(read16(data, eocd + 10))
        let cdSize = Int(read32(data, eocd + 12))
        let cdOffset = Int(read32(data, eocd + 16))
        if entryCount == 0xFFFF || cdSize == 0xFFFFFFFF || cdOffset == 0xFFFFFFFF {
            throw ZipError.zip64Unsupported
        }
        guard cdOffset >= 0, cdSize >= 0, cdOffset + cdSize <= data.count else { throw ZipError.invalidArchive }

        var result: [Entry] = []
        var cursor = cdOffset
        for _ in 0..<entryCount {
            guard cursor + 46 <= data.count, read32(data, cursor) == 0x02014B50 else { throw ZipError.invalidArchive }
            let versionMadeBy = read16(data, cursor + 4)
            let flags = read16(data, cursor + 8)
            let method = read16(data, cursor + 10)
            let crc = read32(data, cursor + 16)
            let compressed = Int(read32(data, cursor + 20))
            let uncompressed = Int(read32(data, cursor + 24))
            let nameLen = Int(read16(data, cursor + 28))
            let extraLen = Int(read16(data, cursor + 30))
            let commentLen = Int(read16(data, cursor + 32))
            let externalAttrs = read32(data, cursor + 38)
            let localOffset = Int(read32(data, cursor + 42))
            guard cursor + 46 + nameLen + extraLen + commentLen <= data.count else { throw ZipError.invalidArchive }
            let nameData = data.subdata(in: (cursor + 46)..<(cursor + 46 + nameLen))
            let name = String(data: nameData, encoding: flags & 0x0800 != 0 ? .utf8 : .utf8)
                ?? String(decoding: nameData, as: UTF8.self)
            let mode: UInt16? = (versionMadeBy >> 8) == 3 ? UInt16((externalAttrs >> 16) & 0xFFFF) : nil
            result.append(Entry(
                name: name,
                isDirectory: name.hasSuffix("/"),
                method: method,
                crc32: crc,
                compressedSize: compressed,
                uncompressedSize: uncompressed,
                localHeaderOffset: localOffset,
                unixMode: mode
            ))
            cursor += 46 + nameLen + extraLen + commentLen
        }
        return result
    }

    /// 解压全部条目到 destination（调用方负责沙箱访问与清理）。
    static func extract(data: Data, entries: [Entry], to destination: URL) throws {
        let fm = FileManager.default
        let base = destination.standardizedFileURL.path
        for entry in entries {
            let safeComponents = entry.name
                .split(separator: "/", omittingEmptySubsequences: true)
                .filter { $0 != ".." && $0 != "." }
                .map(String.init)
            guard !safeComponents.isEmpty else { throw ZipError.unsafeName(entry.name) }
            if entry.name.hasPrefix("/") || entry.name.contains("\\") {
                throw ZipError.unsafeName(entry.name)
            }
            var target = destination
            for component in safeComponents {
                target.appendPathComponent(component)
            }
            guard target.standardizedFileURL.path.hasPrefix(base + "/") else {
                throw ZipError.unsafeName(entry.name)
            }

            if entry.isDirectory {
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
                continue
            }
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)

            let payload = try entryData(data: data, entry: entry)
            try payload.write(to: target, options: .atomic)
            if let mode = entry.unixMode {
                let perms = mode & 0o777
                if perms != 0 {
                    try? fm.setAttributes([.posixPermissions: NSNumber(value: perms)], ofItemAtPath: target.path)
                }
            }
        }
    }

    private static func entryData(data: Data, entry: Entry) throws -> Data {
        let offset = entry.localHeaderOffset
        guard offset >= 0, offset + 30 <= data.count, read32(data, offset) == 0x04034B50 else {
            throw ZipError.entryCorrupted(entry.name)
        }
        let nameLen = Int(read16(data, offset + 26))
        let extraLen = Int(read16(data, offset + 28))
        let start = offset + 30 + nameLen + extraLen
        let end = start + entry.compressedSize
        guard start >= 0, end <= data.count else { throw ZipError.entryCorrupted(entry.name) }
        let payload = data.subdata(in: start..<end)

        switch entry.method {
        case 0:
            return payload
        case 8:
            guard entry.uncompressedSize >= 0, entry.uncompressedSize <= 512 * 1024 * 1024 else {
                throw ZipError.entryCorrupted(entry.name)
            }
            var output = [UInt8](repeating: 0, count: entry.uncompressedSize)
            let written = payload.withUnsafeBytes { (input: UnsafeRawBufferPointer) -> Int in
                guard let inputBase = input.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(&output, output.count, inputBase, input.count, nil, COMPRESSION_ZLIB)
            }
            guard written == entry.uncompressedSize else { throw ZipError.decompressionFailed(entry.name) }
            return Data(output)
        default:
            throw ZipError.entryCorrupted(entry.name)
        }
    }

    private static func findEOCD(_ data: Data) -> Int? {
        let signature: UInt32 = 0x06054B50
        let count = data.count
        guard count >= 22 else { return nil }
        let lowerBound = max(0, count - 22 - 0xFFFF)
        var index = count - 22
        while index >= lowerBound {
            if read32(data, index) == signature { return index }
            index -= 1
        }
        return nil
    }

    private static func read16(_ data: Data, _ offset: Int) -> UInt16 {
        guard offset >= 0, offset + 2 <= data.count else { return 0 }
        return UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func read32(_ data: Data, _ offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= data.count else { return 0 }
        return UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }
}
