import Foundation

enum ZipError: LocalizedError {
    case tooLarge
    case cannotCreate

    var errorDescription: String? {
        switch self {
        case .tooLarge:
            return "文件夹过大，无法打包分享（超过 4 GB）。"
        case .cannotCreate:
            return "无法创建分享用的压缩包。"
        }
    }
}

enum ZipWriter {
    private struct CentralEntry {
        var name: Data
        var crc: UInt32
        var compressedSize: UInt32
        var uncompressedSize: UInt32
        var offset: UInt32
        var isDirectory: Bool
        var time: UInt16
        var date: UInt16
    }

    private enum CRC32 {
        static let table: [UInt32] = (0..<256).map { index in
            var value = UInt32(index)
            for _ in 0..<8 {
                value = (value & 1) != 0 ? (0xEDB8_8320 ^ (value >> 1)) : (value >> 1)
            }
            return value
        }

        static func update(_ crc: UInt32, _ data: Data) -> UInt32 {
            var value = crc ^ 0xFFFF_FFFF
            data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
                for byte in buffer {
                    value = table[Int((value ^ UInt32(byte)) & 0xFF)] ^ (value >> 8)
                }
            }
            return value ^ 0xFFFF_FFFF
        }
    }

    static func zip(directory root: URL, to destination: URL) throws {
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: destination)
        guard fileManager.createFile(atPath: destination.path, contents: nil) else {
            throw ZipError.cannotCreate
        }
        let handle = try FileHandle(forWritingTo: destination)
        defer { try? handle.close() }

        var offset: UInt64 = 0
        var central: [CentralEntry] = []
        let rootName = root.lastPathComponent

        let now = dosDateTime(Date())
        var rootEntry = CentralEntry(
            name: (rootName + "/").data(using: .utf8) ?? Data(),
            crc: 0,
            compressedSize: 0,
            uncompressedSize: 0,
            offset: 0,
            isDirectory: true,
            time: now.time,
            date: now.date
        )
        let rootWritten = try writeLocal(entry: rootEntry, handle: handle)
        rootEntry.offset = UInt32(offset)
        offset += rootWritten
        central.append(rootEntry)

        guard let enumerator = fileManager.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey],
            options: [],
            errorHandler: { _, _ in true }
        ) else {
            throw ZipError.cannotCreate
        }

        while let item = enumerator.nextObject() as? URL {
            let values = try? item.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey])
            if values?.isSymbolicLink == true { continue }
            let isDirectory = values?.isDirectory ?? false

            let suffix = item.path.hasPrefix(root.path) ? String(item.path.dropFirst(root.path.count)) : "/" + item.lastPathComponent
            var entryName = rootName + suffix
            if isDirectory { entryName += "/" }
            guard let nameData = entryName.data(using: .utf8) else { continue }
            let stamp = dosDateTime(values?.contentModificationDate ?? Date())

            if isDirectory {
                var entry = CentralEntry(
                    name: nameData,
                    crc: 0,
                    compressedSize: 0,
                    uncompressedSize: 0,
                    offset: UInt32(offset),
                    isDirectory: true,
                    time: stamp.time,
                    date: stamp.date
                )
                let written = try writeLocal(entry: entry, handle: handle)
                entry.offset = UInt32(offset)
                offset += written
                central.append(entry)
            } else {
                let fileHandle = try FileHandle(forReadingFrom: item)
                defer { try? fileHandle.close() }
                let fileSize = try fileSize(of: item)
                guard fileSize <= UInt64(UInt32.max) else { throw ZipError.tooLarge }

                var header = Data()
                header.append(contentsOf: [0x50, 0x4B, 0x03, 0x04])
                header.appendUInt16(20)
                header.appendUInt16(0x0800)
                header.appendUInt16(0)
                header.appendUInt16(stamp.time)
                header.appendUInt16(stamp.date)
                header.appendUInt32(0)
                header.appendUInt32(UInt32(fileSize))
                header.appendUInt32(UInt32(fileSize))
                header.appendUInt16(UInt16(nameData.count))
                header.appendUInt16(0)
                header.append(nameData)

                let localOffset = offset
                try handle.write(contentsOf: header)

                var crc: UInt32 = 0
                var written: UInt64 = 0
                while let chunk = try fileHandle.read(upToCount: 1 << 20), !chunk.isEmpty {
                    crc = CRC32.update(crc, chunk)
                    try handle.write(contentsOf: chunk)
                    written += UInt64(chunk.count)
                }

                try handle.seek(toOffset: localOffset + 14)
                var crcData = Data()
                crcData.appendUInt32(crc)
                try handle.write(contentsOf: crcData)
                try handle.seek(toOffset: localOffset + UInt64(header.count) + written)

                let entry = CentralEntry(
                    name: nameData,
                    crc: crc,
                    compressedSize: UInt32(written),
                    uncompressedSize: UInt32(written),
                    offset: UInt32(localOffset),
                    isDirectory: false,
                    time: stamp.time,
                    date: stamp.date
                )
                central.append(entry)
                offset = localOffset + UInt64(header.count) + written
            }

            guard offset <= UInt64(UInt32.max), central.count < Int(UInt16.max) else {
                throw ZipError.tooLarge
            }
        }

        let centralStart = offset
        for entry in central {
            offset += try writeCentral(entry: entry, handle: handle)
        }
        let centralSize = offset - centralStart

        var end = Data()
        end.append(contentsOf: [0x50, 0x4B, 0x05, 0x06])
        end.appendUInt16(0)
        end.appendUInt16(0)
        end.appendUInt16(UInt16(central.count))
        end.appendUInt16(UInt16(central.count))
        end.appendUInt32(UInt32(centralSize))
        end.appendUInt32(UInt32(centralStart))
        end.appendUInt16(0)
        try handle.write(contentsOf: end)
    }

    private static func fileSize(of url: URL) throws -> UInt64 {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes[.size] as? NSNumber)?.uint64Value ?? 0
    }

    private static func writeLocal(entry: CentralEntry, handle: FileHandle) throws -> UInt64 {
        var data = Data()
        data.append(contentsOf: [0x50, 0x4B, 0x03, 0x04])
        data.appendUInt16(20)
        data.appendUInt16(0x0800)
        data.appendUInt16(0)
        data.appendUInt16(entry.time)
        data.appendUInt16(entry.date)
        data.appendUInt32(entry.crc)
        data.appendUInt32(entry.compressedSize)
        data.appendUInt32(entry.uncompressedSize)
        data.appendUInt16(UInt16(entry.name.count))
        data.appendUInt16(0)
        data.append(entry.name)
        try handle.write(contentsOf: data)
        return UInt64(data.count)
    }

    private static func writeCentral(entry: CentralEntry, handle: FileHandle) throws -> UInt64 {
        var data = Data()
        data.append(contentsOf: [0x50, 0x4B, 0x01, 0x02])
        data.appendUInt16(20)
        data.appendUInt16(20)
        data.appendUInt16(0x0800)
        data.appendUInt16(0)
        data.appendUInt16(entry.time)
        data.appendUInt16(entry.date)
        data.appendUInt32(entry.crc)
        data.appendUInt32(entry.compressedSize)
        data.appendUInt32(entry.uncompressedSize)
        data.appendUInt16(UInt16(entry.name.count))
        data.appendUInt16(0)
        data.appendUInt16(0)
        data.appendUInt16(0)
        data.appendUInt16(0)
        data.appendUInt32(entry.isDirectory ? 0x10 : 0)
        data.appendUInt32(entry.offset)
        data.append(entry.name)
        try handle.write(contentsOf: data)
        return UInt64(data.count)
    }

    private static func dosDateTime(_ date: Date) -> (time: UInt16, date: UInt16) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        let components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = max(1980, components.year ?? 2000)
        let month = components.month ?? 1
        let day = components.day ?? 1
        let hour = components.hour ?? 0
        let minute = components.minute ?? 0
        let second = components.second ?? 0
        let time = UInt16(((hour & 0x1F) << 11) | ((minute & 0x3F) << 5) | ((second / 2) & 0x1F))
        let dayValue = UInt16((((year - 1980) & 0x7F) << 9) | ((month & 0x0F) << 5) | (day & 0x1F))
        return (time, dayValue)
    }
}

private extension Data {
    mutating func appendUInt16(_ value: UInt16) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
    }

    mutating func appendUInt32(_ value: UInt32) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
        append(UInt8((value >> 16) & 0xFF))
        append(UInt8((value >> 24) & 0xFF))
    }
}
