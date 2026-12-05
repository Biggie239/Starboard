import Foundation

/// Minimal ZIP support for Boardify's own backup archives.
///
/// Only uncompressed ("stored") entries without encryption, data descriptors,
/// extra fields, ZIP64 or multiple disks are written and accepted. Anything
/// else is rejected before a byte of entry data is trusted.
public enum StoredZipError: Error, Equatable, Sendable {
    case notAZipArchive
    case malformedArchive
    case unsupportedFeature
    case unsafePath(String)
    case duplicateEntry(String)
    case tooManyEntries
    case entryTooLarge(String)
    case checksumMismatch(String)
    case writerFinished
    case nameTooLong(String)
    case directoryTooLarge
    case destinationExists
}

public struct StoredZipLimits: Equatable, Sendable {
    public static let defaultMaximumNameBytes = 1024

    public let maximumEntryCount: Int
    public let maximumEntrySize: Int64
    /// UTF-8 bytes per entry name; also bounds the central directory size.
    public let maximumNameBytes: Int

    public init(maximumEntryCount: Int, maximumEntrySize: Int64, maximumNameBytes: Int = Self.defaultMaximumNameBytes) {
        self.maximumEntryCount = maximumEntryCount
        self.maximumEntrySize = maximumEntrySize
        self.maximumNameBytes = maximumNameBytes
    }
}

public struct StoredZipEntry: Equatable, Sendable {
    public let name: String
    public let size: Int64
    let crc32: UInt32
    let flags: UInt16
    let localHeaderOffset: Int64
}

enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { index in
        (0..<8).reduce(UInt32(index)) { value, _ in
            value & 1 == 1 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1
        }
    }

    static func checksum(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }
}

enum StoredZipPath {
    static func isSafe(_ name: String) -> Bool {
        guard !name.isEmpty, !name.hasPrefix("/"), !name.hasSuffix("/"), !name.contains("\\") else {
            return false
        }
        guard !name.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else {
            return false
        }
        return name.split(separator: "/", omittingEmptySubsequences: false)
            .allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }
}

private enum Signature {
    static let localHeader: UInt32 = 0x0403_4B50
    static let centralHeader: UInt32 = 0x0201_4B50
    static let endOfCentralDirectory: UInt32 = 0x0605_4B50
}

private enum Layout {
    static let localHeaderSize = 30
    static let centralHeaderSize = 46
    static let endRecordSize = 22
    static let maximumCommentSize = 0xFFFF
    /// Bit 11: file name is UTF-8. The only general purpose flag Boardify uses.
    static let utf8Flag: UInt16 = 1 << 11
    static let versionMadeBy: UInt16 = 20
    static let versionNeeded: UInt16 = 10
    /// 1980-01-01, the earliest DOS date; keeps archives byte-for-byte reproducible.
    static let dosDate: UInt16 = 0x0021
    static let unixHost: UInt16 = 3
    static let fileTypeMask: UInt32 = 0o170000
    static let symbolicLinkType: UInt32 = 0o120000
}

// MARK: - Writer

public final class StoredZipWriter {
    private struct PendingEntry {
        let nameBytes: Data
        let crc32: UInt32
        let size: UInt32
        let offset: UInt32
    }

    private let handle: FileHandle
    private let maximumNameBytes: Int
    private var entries: [PendingEntry] = []
    private var names: Set<String> = []
    private var offset: UInt64 = 0
    private var isFinished = false

    /// New files are created owner-only (0600) because backups are unencrypted.
    /// With `replacingExistingFile: false` the file is created exclusively and an
    /// existing file at `url` is left untouched.
    public init(
        url: URL,
        replacingExistingFile: Bool = true,
        maximumNameBytes: Int = StoredZipLimits.defaultMaximumNameBytes
    ) throws {
        var flags = O_WRONLY | O_CREAT | O_CLOEXEC
        flags |= replacingExistingFile ? O_TRUNC : O_EXCL
        let descriptor = open(url.path, flags, 0o600)
        guard descriptor >= 0 else {
            if errno == EEXIST { throw StoredZipError.destinationExists }
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
        }
        handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        self.maximumNameBytes = min(maximumNameBytes, Int(UInt16.max))
    }

    deinit {
        try? handle.close()
    }

    public func add(name: String, data: Data) throws {
        guard !isFinished else { throw StoredZipError.writerFinished }
        guard StoredZipPath.isSafe(name) else { throw StoredZipError.unsafePath(name) }
        guard !names.contains(name) else { throw StoredZipError.duplicateEntry(name) }
        guard name.utf8.count <= maximumNameBytes else { throw StoredZipError.nameTooLong(name) }
        guard entries.count < Int(UInt16.max),
              data.count < Int(UInt32.max),
              offset < UInt64(UInt32.max) else {
            throw StoredZipError.unsupportedFeature
        }

        let nameBytes = Data(name.utf8)
        let entry = PendingEntry(
            nameBytes: nameBytes,
            crc32: CRC32.checksum(data),
            size: UInt32(data.count),
            offset: UInt32(offset)
        )

        var header = Data()
        header.append(Signature.localHeader)
        header.append(Layout.versionNeeded)
        header.append(Layout.utf8Flag)
        header.append(UInt16(0))
        header.append(UInt16(0))
        header.append(Layout.dosDate)
        header.append(entry.crc32)
        header.append(entry.size)
        header.append(entry.size)
        header.append(UInt16(nameBytes.count))
        header.append(UInt16(0))
        header.append(nameBytes)

        try write(header)
        try write(data)
        entries.append(entry)
        names.insert(name)
    }

    public func finish() throws {
        guard !isFinished else { throw StoredZipError.writerFinished }
        guard offset < UInt64(UInt32.max) else { throw StoredZipError.unsupportedFeature }
        let directoryOffset = UInt32(offset)

        var directory = Data()
        for entry in entries {
            directory.append(Signature.centralHeader)
            directory.append(Layout.versionMadeBy)
            directory.append(Layout.versionNeeded)
            directory.append(Layout.utf8Flag)
            directory.append(UInt16(0))
            directory.append(UInt16(0))
            directory.append(Layout.dosDate)
            directory.append(entry.crc32)
            directory.append(entry.size)
            directory.append(entry.size)
            directory.append(UInt16(entry.nameBytes.count))
            directory.append(UInt16(0))
            directory.append(UInt16(0))
            directory.append(UInt16(0))
            directory.append(UInt16(0))
            directory.append(UInt32(0))
            directory.append(entry.offset)
            directory.append(entry.nameBytes)
        }
        guard directory.count < Int(UInt32.max) else { throw StoredZipError.unsupportedFeature }

        var end = Data()
        end.append(Signature.endOfCentralDirectory)
        end.append(UInt16(0))
        end.append(UInt16(0))
        end.append(UInt16(entries.count))
        end.append(UInt16(entries.count))
        end.append(UInt32(directory.count))
        end.append(directoryOffset)
        end.append(UInt16(0))

        try write(directory)
        try write(end)
        try handle.synchronize()
        try handle.close()
        isFinished = true
    }

    private func write(_ data: Data) throws {
        try handle.write(contentsOf: data)
        offset += UInt64(data.count)
    }
}

// MARK: - Reader

/// Reads one entry at a time: the check and the restore of a backup run on different
/// threads, never at once, and the lock keeps the shared file position safe either way.
public final class StoredZipReader: @unchecked Sendable {
    public let entries: [StoredZipEntry]
    private let handle: FileHandle
    private let readLock = NSLock()

    public init(url: URL, limits: StoredZipLimits) throws {
        let handle = try FileHandle(forReadingFrom: url)
        do {
            let fileSize = try handle.seekToEnd()
            let end = try Self.readEndRecord(handle: handle, fileSize: fileSize, limits: limits)
            let directory = try Self.readExactly(handle: handle, offset: UInt64(end.directoryOffset), count: Int(end.directorySize))
            entries = try Self.parseDirectory(
                directory,
                declaredCount: Int(end.entryCount),
                directoryOffset: Int64(end.directoryOffset),
                limits: limits
            )
            self.handle = handle
        } catch {
            try? handle.close()
            throw error
        }
    }

    deinit {
        try? handle.close()
    }

    /// Returns the entry bytes after checking the local header against the
    /// central directory and verifying the CRC-32.
    public func data(for entry: StoredZipEntry) throws -> Data {
        try readLock.withLock { try unlockedData(for: entry) }
    }

    private func unlockedData(for entry: StoredZipEntry) throws -> Data {
        let header = try Self.readExactly(handle: handle, offset: UInt64(entry.localHeaderOffset), count: Layout.localHeaderSize)
        let nameBytes = Data(entry.name.utf8)
        guard header.uint32(at: 0) == Signature.localHeader,
              header.uint16(at: 4) == Layout.versionNeeded,
              header.uint16(at: 6) == entry.flags,
              header.uint16(at: 8) == 0,
              header.uint32(at: 14) == entry.crc32,
              header.uint32(at: 18) == UInt32(entry.size),
              header.uint32(at: 22) == UInt32(entry.size),
              header.uint16(at: 26) == UInt16(nameBytes.count),
              header.uint16(at: 28) == 0 else {
            throw StoredZipError.malformedArchive
        }
        let nameOffset = UInt64(entry.localHeaderOffset) + UInt64(Layout.localHeaderSize)
        guard try Self.readExactly(handle: handle, offset: nameOffset, count: nameBytes.count) == nameBytes else {
            throw StoredZipError.malformedArchive
        }
        let data = try Self.readExactly(handle: handle, offset: nameOffset + UInt64(nameBytes.count), count: Int(entry.size))
        guard CRC32.checksum(data) == entry.crc32 else {
            throw StoredZipError.checksumMismatch(entry.name)
        }
        return data
    }

    private struct EndRecord {
        let entryCount: UInt16
        let directorySize: UInt32
        let directoryOffset: UInt32
    }

    private static func readEndRecord(handle: FileHandle, fileSize: UInt64, limits: StoredZipLimits) throws -> EndRecord {
        guard fileSize >= UInt64(Layout.endRecordSize) else { throw StoredZipError.notAZipArchive }
        let searchLength = Int(min(fileSize, UInt64(Layout.endRecordSize + Layout.maximumCommentSize)))
        let tail = try readExactly(handle: handle, offset: fileSize - UInt64(searchLength), count: searchLength)

        var candidate = tail.count - Layout.endRecordSize
        while candidate >= 0 {
            if tail.uint32(at: candidate) == Signature.endOfCentralDirectory,
               candidate + Layout.endRecordSize + Int(tail.uint16(at: candidate + 20)) == tail.count {
                return try endRecord(in: tail, at: candidate, fileOffset: fileSize - UInt64(searchLength) + UInt64(candidate), limits: limits)
            }
            candidate -= 1
        }
        throw StoredZipError.notAZipArchive
    }

    private static func endRecord(in tail: Data, at index: Int, fileOffset: UInt64, limits: StoredZipLimits) throws -> EndRecord {
        let diskNumber = tail.uint16(at: index + 4)
        let directoryDisk = tail.uint16(at: index + 6)
        let entriesOnDisk = tail.uint16(at: index + 8)
        let entryCount = tail.uint16(at: index + 10)
        let directorySize = tail.uint32(at: index + 12)
        let directoryOffset = tail.uint32(at: index + 16)

        guard entryCount != 0xFFFF, directorySize != 0xFFFF_FFFF, directoryOffset != 0xFFFF_FFFF else {
            throw StoredZipError.unsupportedFeature
        }
        guard diskNumber == 0, directoryDisk == 0, entriesOnDisk == entryCount else {
            throw StoredZipError.unsupportedFeature
        }
        guard Int(entryCount) <= limits.maximumEntryCount else { throw StoredZipError.tooManyEntries }
        // Checked before the directory is read, so a forged size cannot force a large allocation.
        let largestDirectory = Int(entryCount) * (Layout.centralHeaderSize + limits.maximumNameBytes)
        guard Int(directorySize) <= largestDirectory else { throw StoredZipError.directoryTooLarge }
        guard UInt64(directoryOffset) + UInt64(directorySize) == fileOffset else {
            throw StoredZipError.malformedArchive
        }
        return EndRecord(entryCount: entryCount, directorySize: directorySize, directoryOffset: directoryOffset)
    }

    private static func parseDirectory(
        _ directory: Data,
        declaredCount: Int,
        directoryOffset: Int64,
        limits: StoredZipLimits
    ) throws -> [StoredZipEntry] {
        var entries: [StoredZipEntry] = []
        var names: Set<String> = []
        var cursor = 0
        while cursor < directory.count {
            guard entries.count < declaredCount,
                  cursor + Layout.centralHeaderSize <= directory.count,
                  directory.uint32(at: cursor) == Signature.centralHeader else {
                throw StoredZipError.malformedArchive
            }
            let versionMadeBy = directory.uint16(at: cursor + 4)
            let versionNeeded = directory.uint16(at: cursor + 6)
            let flags = directory.uint16(at: cursor + 8)
            let method = directory.uint16(at: cursor + 10)
            let crc = directory.uint32(at: cursor + 16)
            let compressedSize = directory.uint32(at: cursor + 20)
            let size = directory.uint32(at: cursor + 24)
            let nameLength = Int(directory.uint16(at: cursor + 28))
            let extraLength = directory.uint16(at: cursor + 30)
            let commentLength = Int(directory.uint16(at: cursor + 32))
            let startDisk = directory.uint16(at: cursor + 34)
            let externalAttributes = directory.uint32(at: cursor + 38)
            let localOffset = directory.uint32(at: cursor + 42)

            guard versionNeeded == Layout.versionNeeded,
                  flags & ~Layout.utf8Flag == 0,
                  method == 0,
                  extraLength == 0,
                  commentLength == 0,
                  startDisk == 0,
                  compressedSize != 0xFFFF_FFFF, size != 0xFFFF_FFFF, localOffset != 0xFFFF_FFFF else {
                throw StoredZipError.unsupportedFeature
            }
            if versionMadeBy >> 8 == Layout.unixHost,
               (externalAttributes >> 16) & Layout.fileTypeMask == Layout.symbolicLinkType {
                throw StoredZipError.unsupportedFeature
            }
            guard compressedSize == size else { throw StoredZipError.malformedArchive }

            let nameStart = cursor + Layout.centralHeaderSize
            let recordEnd = nameStart + nameLength + commentLength
            guard recordEnd <= directory.count,
                  let name = String(data: directory.subdata(in: nameStart..<nameStart + nameLength), encoding: .utf8) else {
                throw StoredZipError.malformedArchive
            }
            guard nameLength <= limits.maximumNameBytes else { throw StoredZipError.nameTooLong(name) }
            guard StoredZipPath.isSafe(name) else { throw StoredZipError.unsafePath(name) }
            guard names.insert(name).inserted else { throw StoredZipError.duplicateEntry(name) }
            guard Int64(size) <= limits.maximumEntrySize else { throw StoredZipError.entryTooLarge(name) }

            let entryEnd = Int64(localOffset) + Int64(Layout.localHeaderSize) + Int64(nameLength) + Int64(size)
            guard entryEnd <= directoryOffset else { throw StoredZipError.malformedArchive }

            entries.append(StoredZipEntry(
                name: name,
                size: Int64(size),
                crc32: crc,
                flags: flags,
                localHeaderOffset: Int64(localOffset)
            ))
            cursor = recordEnd
        }
        guard entries.count == declaredCount else { throw StoredZipError.malformedArchive }
        try rejectOverlaps(entries)
        return entries
    }

    private static func rejectOverlaps(_ entries: [StoredZipEntry]) throws {
        let ranges = entries
            .map { entry in
                entry.localHeaderOffset..<(entry.localHeaderOffset
                    + Int64(Layout.localHeaderSize)
                    + Int64(entry.name.utf8.count)
                    + entry.size)
            }
            .sorted { $0.lowerBound < $1.lowerBound }
        for (previous, next) in zip(ranges, ranges.dropFirst()) where next.lowerBound < previous.upperBound {
            throw StoredZipError.malformedArchive
        }
    }

    private static func readExactly(handle: FileHandle, offset: UInt64, count: Int) throws -> Data {
        guard count > 0 else { return Data() }
        try handle.seek(toOffset: offset)
        guard let data = try handle.read(upToCount: count), data.count == count else {
            throw StoredZipError.malformedArchive
        }
        return data
    }
}

// MARK: - Little-endian helpers

private extension Data {
    mutating func append(_ value: UInt16) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }

    mutating func append(_ value: UInt32) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }

    func uint16(at offset: Int) -> UInt16 {
        let start = startIndex + offset
        return UInt16(self[start]) | UInt16(self[start + 1]) << 8
    }

    func uint32(at offset: Int) -> UInt32 {
        let start = startIndex + offset
        return (0..<4).reduce(UInt32(0)) { $0 | UInt32(self[start + $1]) << (8 * $1) }
    }
}
