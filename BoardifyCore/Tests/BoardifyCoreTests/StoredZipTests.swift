import Foundation
import Testing
@testable import BoardifyCore

struct StoredZipTests {
    // MARK: - CRC-32

    @Test("CRC-32 matches the standard check value")
    func crc32MatchesCheckValue() {
        #expect(CRC32.checksum(Data("123456789".utf8)) == 0xCBF4_3926)
        #expect(CRC32.checksum(Data()) == 0)
    }

    // MARK: - Roundtrip

    @Test("an archive without entries reads back empty")
    func emptyArchiveRoundtrips() throws {
        let url = try writeArchive([])
        let reader = try StoredZipReader(url: url, limits: .testing)
        #expect(reader.entries.isEmpty)
    }

    @Test("entries read back with identical names and bytes in write order")
    func entriesRoundtrip() throws {
        let files: [(String, Data)] = [
            ("manifest.json", Data("{}".utf8)),
            ("data.json", Data(#"{"projects":[]}"#.utf8)),
            ("attachments/empty.bin", Data()),
            ("attachments/äöü.txt", Data("Grüße".utf8)),
        ]
        let url = try writeArchive(files)
        let reader = try StoredZipReader(url: url, limits: .testing)

        #expect(reader.entries.map(\.name) == files.map(\.0))
        for (entry, file) in zip(reader.entries, files) {
            #expect(entry.size == Int64(file.1.count))
            #expect(try reader.data(for: entry) == file.1)
        }
    }

    @Test("an entry exactly at the size limit is accepted")
    func entryAtLimitIsAccepted() throws {
        let limits = StoredZipLimits(maximumEntryCount: 10, maximumEntrySize: 1024)
        let url = try writeArchive([("big.bin", Data(repeating: 7, count: 1024))])
        let reader = try StoredZipReader(url: url, limits: limits)
        #expect(try reader.data(for: reader.entries[0]).count == 1024)
    }

    @Test("the writer refuses unsafe or duplicate names")
    func writerRefusesUnsafeNames() throws {
        let url = temporaryURL()
        let writer = try StoredZipWriter(url: url)
        try writer.add(name: "a.txt", data: Data("a".utf8))
        #expect(throws: StoredZipError.duplicateEntry("a.txt")) {
            try writer.add(name: "a.txt", data: Data())
        }
        for name in ["../evil", "/abs", "dir/../x", "back\\slash", "", "dir/", "./x"] {
            #expect(throws: StoredZipError.unsafePath(name)) {
                try writer.add(name: name, data: Data())
            }
        }
    }

    // MARK: - Rejection

    @Test("a file that is not a ZIP archive is rejected")
    func nonZipIsRejected() throws {
        let url = temporaryURL()
        try Data("not a zip archive at all".utf8).write(to: url)
        #expect(throws: StoredZipError.notAZipArchive) {
            try StoredZipReader(url: url, limits: .testing)
        }
    }

    @Test("a truncated archive is rejected")
    func truncatedArchiveIsRejected() throws {
        let data = try archiveData([("a.txt", Data("hello".utf8))])
        let url = temporaryURL()
        try data.prefix(data.count - 10).write(to: url)
        #expect(throws: StoredZipError.self) {
            try StoredZipReader(url: url, limits: .testing)
        }
    }

    @Test("unsafe entry names in the archive are rejected")
    func unsafeNamesAreRejected() throws {
        for name in ["../x.txt", "/etc/pw", "a\\b.txt", "a/../../b", "dir/"] {
            let data = try archiveData([(placeholderName(length: name.utf8.count), Data("x".utf8))])
            let patched = replacingName(in: data, with: name)
            #expect(throws: StoredZipError.unsafePath(name)) {
                try StoredZipReader(url: write(patched), limits: .testing)
            }
        }
    }

    @Test("duplicate entry names in the archive are rejected")
    func duplicateNamesAreRejected() throws {
        let data = try archiveData([("a.txt", Data("1".utf8)), ("b.txt", Data("2".utf8))])
        let patched = replacingAll(in: data, of: Data("b.txt".utf8), with: Data("a.txt".utf8))
        #expect(throws: StoredZipError.duplicateEntry("a.txt")) {
            try StoredZipReader(url: write(patched), limits: .testing)
        }
    }

    @Test("a compressed entry is rejected as unsupported")
    func compressedEntryIsRejected() throws {
        var data = try archiveData([("a.txt", Data("hello".utf8))])
        let layout = try Layout(data)
        data.patchUInt16(8, at: layout.localHeader + 8)
        data.patchUInt16(8, at: layout.centralHeader + 10)
        #expect(throws: StoredZipError.unsupportedFeature) {
            try StoredZipReader(url: write(data), limits: .testing)
        }
    }

    @Test("an encrypted entry is rejected as unsupported")
    func encryptedEntryIsRejected() throws {
        var data = try archiveData([("a.txt", Data("hello".utf8))])
        let layout = try Layout(data)
        data.patchUInt16(1, at: layout.centralHeader + 8)
        #expect(throws: StoredZipError.unsupportedFeature) {
            try StoredZipReader(url: write(data), limits: .testing)
        }
    }

    @Test("an entry with a data descriptor is rejected as unsupported")
    func dataDescriptorIsRejected() throws {
        var data = try archiveData([("a.txt", Data("hello".utf8))])
        let layout = try Layout(data)
        data.patchUInt16(1 << 3, at: layout.centralHeader + 8)
        #expect(throws: StoredZipError.unsupportedFeature) {
            try StoredZipReader(url: write(data), limits: .testing)
        }
    }

    @Test("ZIP64 markers are rejected as unsupported")
    func zip64IsRejected() throws {
        var data = try archiveData([("a.txt", Data("hello".utf8))])
        let layout = try Layout(data)
        data.patchUInt32(0xFFFF_FFFF, at: layout.centralHeader + 20)
        #expect(throws: StoredZipError.unsupportedFeature) {
            try StoredZipReader(url: write(data), limits: .testing)
        }
    }

    @Test("a multi-disk archive is rejected as unsupported")
    func multiDiskIsRejected() throws {
        var data = try archiveData([("a.txt", Data("hello".utf8))])
        let layout = try Layout(data)
        data.patchUInt16(1, at: layout.endOfCentralDirectory + 4)
        #expect(throws: StoredZipError.unsupportedFeature) {
            try StoredZipReader(url: write(data), limits: .testing)
        }
    }

    @Test("a symbolic link entry is rejected")
    func symlinkIsRejected() throws {
        var data = try archiveData([("a.txt", Data("target".utf8))])
        let layout = try Layout(data)
        data.patchUInt16(3 << 8, at: layout.centralHeader + 4)
        data.patchUInt32(UInt32(0o120777) << 16, at: layout.centralHeader + 38)
        #expect(throws: StoredZipError.unsupportedFeature) {
            try StoredZipReader(url: write(data), limits: .testing)
        }
    }

    @Test("a wrong CRC-32 is detected when the entry is read")
    func wrongChecksumIsDetected() throws {
        var data = try archiveData([("a.txt", Data("hello".utf8))])
        let layout = try Layout(data)
        data[layout.localHeader + 30 + 5] ^= 0xFF
        let reader = try StoredZipReader(url: write(data), limits: .testing)
        #expect(throws: StoredZipError.checksumMismatch("a.txt")) {
            try reader.data(for: reader.entries[0])
        }
    }

    @Test("a local header that disagrees with the central directory is rejected")
    func headerMismatchIsRejected() throws {
        var data = try archiveData([("a.txt", Data("hello".utf8))])
        let layout = try Layout(data)
        data.patchUInt32(4, at: layout.localHeader + 22)
        let reader = try StoredZipReader(url: write(data), limits: .testing)
        #expect(throws: StoredZipError.malformedArchive) {
            try reader.data(for: reader.entries[0])
        }
    }

    @Test("sizes that disagree between compressed and uncompressed are rejected")
    func sizeDisagreementIsRejected() throws {
        var data = try archiveData([("a.txt", Data("hello".utf8))])
        let layout = try Layout(data)
        data.patchUInt32(4, at: layout.centralHeader + 20)
        #expect(throws: StoredZipError.malformedArchive) {
            try StoredZipReader(url: write(data), limits: .testing)
        }
    }

    @Test("an entry pointing outside the file is rejected")
    func outOfBoundsEntryIsRejected() throws {
        var data = try archiveData([("a.txt", Data("hello".utf8))])
        let layout = try Layout(data)
        data.patchUInt32(UInt32(data.count), at: layout.centralHeader + 42)
        #expect(throws: StoredZipError.malformedArchive) {
            try StoredZipReader(url: write(data), limits: .testing)
        }
    }

    @Test("overlapping entries are rejected")
    func overlappingEntriesAreRejected() throws {
        var data = try archiveData([("a.txt", Data("hello".utf8)), ("b.txt", Data("world".utf8))])
        let layout = try Layout(data)
        let secondCentral = layout.centralHeader + 46 + 5
        data.patchUInt32(0, at: secondCentral + 42)
        #expect(throws: StoredZipError.malformedArchive) {
            try StoredZipReader(url: write(data), limits: .testing)
        }
    }

    @Test("more entries than allowed are rejected")
    func tooManyEntriesAreRejected() throws {
        let limits = StoredZipLimits(maximumEntryCount: 2, maximumEntrySize: 1024)
        let url = try writeArchive([("a", Data()), ("b", Data()), ("c", Data())])
        #expect(throws: StoredZipError.tooManyEntries) {
            try StoredZipReader(url: url, limits: limits)
        }
    }

    @Test("an entry above the size limit is rejected")
    func oversizedEntryIsRejected() throws {
        let limits = StoredZipLimits(maximumEntryCount: 10, maximumEntrySize: 4)
        let url = try writeArchive([("a.txt", Data("hello".utf8))])
        #expect(throws: StoredZipError.entryTooLarge("a.txt")) {
            try StoredZipReader(url: url, limits: limits)
        }
    }

    #if os(macOS)
    @Test("an archive re-packed by the system archiver is rejected")
    func systemArchiveIsRejected() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("StoredZipTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(String(repeating: "Boardify ", count: 200).utf8)
            .write(to: folder.appendingPathComponent("data.json"))
        let archive = temporaryURL()

        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-c", "-k", folder.path, archive.path]
        try ditto.run()
        ditto.waitUntilExit()
        try #require(ditto.terminationStatus == 0)

        #expect(throws: StoredZipError.unsupportedFeature) {
            try StoredZipReader(url: archive, limits: .testing)
        }
    }
    #endif

    @Test("new archive files are readable and writable by the owner only")
    func newArchivesAreOwnerOnly() throws {
        for replacing in [true, false] {
            let url = temporaryURL()
            let writer = try StoredZipWriter(url: url, replacingExistingFile: replacing)
            try writer.finish()
            let mode = try #require(FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int)
            #expect(mode & 0o077 == 0)
        }
    }

    @Test("an exclusive writer never replaces an existing file")
    func exclusiveWriterKeepsExistingFile() throws {
        let url = temporaryURL()
        try Data("keep me".utf8).write(to: url)
        #expect(throws: StoredZipError.destinationExists) {
            try StoredZipWriter(url: url, replacingExistingFile: false)
        }
        #expect(try Data(contentsOf: url) == Data("keep me".utf8))
    }

    @Test("an oversized central directory declaration is rejected before it is read")
    func oversizedDirectoryIsRejected() throws {
        var data = try archiveData([("a.txt", Data("hello".utf8))])
        let layout = try Layout(data)
        data.patchUInt32(0x7FFF_0000, at: layout.endOfCentralDirectory + 12)
        #expect(throws: StoredZipError.directoryTooLarge) {
            try StoredZipReader(url: write(data), limits: .testing)
        }
    }

    @Test("a directory entry comment is rejected as unsupported")
    func directoryCommentIsRejected() throws {
        var data = try archiveData([("a.txt", Data("hello".utf8))])
        let layout = try Layout(data)
        data.patchUInt16(1, at: layout.centralHeader + 32)
        #expect(throws: StoredZipError.unsupportedFeature) {
            try StoredZipReader(url: write(data), limits: .testing)
        }
    }

    @Test("names up to the byte limit are written and longer names are refused")
    func writerNameLengthBoundary() throws {
        let writer = try StoredZipWriter(url: temporaryURL(), maximumNameBytes: 8)
        try writer.add(name: "abcd.txt", data: Data())
        #expect(throws: StoredZipError.nameTooLong("abcde.txt")) {
            try writer.add(name: "abcde.txt", data: Data())
        }
    }

    @Test("a name longer than 65 535 bytes is refused instead of trapping")
    func writerRefusesNameBeyondHeaderCapacity() throws {
        let writer = try StoredZipWriter(url: temporaryURL(), maximumNameBytes: 100_000)
        let name = String(repeating: "a", count: 70_000)
        #expect(throws: StoredZipError.nameTooLong(name)) {
            try writer.add(name: name, data: Data())
        }
    }

    @Test("the reader rejects names longer than its byte limit")
    func readerNameLengthLimit() throws {
        let limits = StoredZipLimits(maximumEntryCount: 10, maximumEntrySize: 1024, maximumNameBytes: 4)
        // A short neighbour keeps the directory within its size bound, so the name check itself fires.
        let url = try writeArchive([("a", Data()), ("abcde", Data())])
        #expect(throws: StoredZipError.nameTooLong("abcde")) {
            try StoredZipReader(url: url, limits: limits)
        }
    }

    @Test("a changed local version field is rejected")
    func localVersionMismatchIsRejected() throws {
        var data = try archiveData([("a.txt", Data("hello".utf8))])
        let layout = try Layout(data)
        data.patchUInt16(20, at: layout.localHeader + 4)
        let reader = try StoredZipReader(url: write(data), limits: .testing)
        #expect(throws: StoredZipError.malformedArchive) {
            try reader.data(for: reader.entries[0])
        }
    }

    @Test("a changed directory version field is rejected")
    func directoryVersionMismatchIsRejected() throws {
        var data = try archiveData([("a.txt", Data("hello".utf8))])
        let layout = try Layout(data)
        data.patchUInt16(45, at: layout.centralHeader + 6)
        #expect(throws: StoredZipError.unsupportedFeature) {
            try StoredZipReader(url: write(data), limits: .testing)
        }
    }

    @Test("a declared entry count that disagrees with the directory is rejected")
    func entryCountMismatchIsRejected() throws {
        var data = try archiveData([("a.txt", Data("hello".utf8))])
        let layout = try Layout(data)
        data.patchUInt16(2, at: layout.endOfCentralDirectory + 8)
        data.patchUInt16(2, at: layout.endOfCentralDirectory + 10)
        #expect(throws: StoredZipError.malformedArchive) {
            try StoredZipReader(url: write(data), limits: .testing)
        }
    }
}

// MARK: - Helpers

private extension StoredZipLimits {
    static let testing = StoredZipLimits(maximumEntryCount: 100, maximumEntrySize: 1 << 20)
}

private func temporaryURL() -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("StoredZipTests-\(UUID().uuidString).zip")
}

private func writeArchive(_ files: [(String, Data)]) throws -> URL {
    let url = temporaryURL()
    let writer = try StoredZipWriter(url: url)
    for (name, data) in files {
        try writer.add(name: name, data: data)
    }
    try writer.finish()
    return url
}

private func archiveData(_ files: [(String, Data)]) throws -> Data {
    try Data(contentsOf: writeArchive(files))
}

private func write(_ data: Data) throws -> URL {
    let url = temporaryURL()
    try data.write(to: url)
    return url
}

private func placeholderName(length: Int) -> String {
    String(repeating: "p", count: max(length, 1))
}

private func replacingName(in data: Data, with name: String) -> Data {
    let placeholder = Data(placeholderName(length: name.utf8.count).utf8)
    return replacingAll(in: data, of: placeholder, with: Data(name.utf8))
}

private func replacingAll(in data: Data, of target: Data, with replacement: Data) -> Data {
    precondition(target.count == replacement.count)
    var result = data
    var searchStart = result.startIndex
    while let range = result.range(of: target, in: searchStart..<result.endIndex) {
        result.replaceSubrange(range, with: replacement)
        searchStart = range.upperBound
    }
    return result
}

/// Offsets of the first local header, first central header and the end record.
private struct Layout {
    let localHeader: Int
    let centralHeader: Int
    let endOfCentralDirectory: Int

    init(_ data: Data) throws {
        let end = try #require(data.lastRange(of: Data([0x50, 0x4B, 0x05, 0x06])))
        endOfCentralDirectory = end.lowerBound
        localHeader = 0
        centralHeader = Int(data.readUInt32(at: end.lowerBound + 16))
    }
}

private extension Data {
    func lastRange(of pattern: Data) -> Range<Int>? {
        range(of: pattern, options: .backwards)
    }

    func readUInt32(at offset: Int) -> UInt32 {
        (0..<4).reduce(UInt32(0)) { $0 | UInt32(self[offset + $1]) << (8 * $1) }
    }

    mutating func patchUInt16(_ value: UInt16, at offset: Int) {
        self[offset] = UInt8(value & 0xFF)
        self[offset + 1] = UInt8(value >> 8)
    }

    mutating func patchUInt32(_ value: UInt32, at offset: Int) {
        for byte in 0..<4 {
            self[offset + byte] = UInt8((value >> (8 * byte)) & 0xFF)
        }
    }
}
