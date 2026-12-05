// Exit tests only exist on the Mac; the rest of the suite also runs in an iOS simulator, which
// is how queries are checked against the oldest supported system.
#if os(macOS)
import Darwin
import Foundation
import Testing
@testable import BoardifyCore

/// Checking a backup must hold about one attachment at a time, not the whole archive:
/// the restore of a 512 MB backup otherwise needs several GB on the device.
///
/// The footprint belongs to the whole process, so the check runs in a process of its own.
/// Measured in the shared test process, buffers of tests running in parallel counted as
/// growth and failed it now and then (B-006).
@MainActor
struct WorkspaceBackupMemoryTests {
    @Test("checking a backup keeps its memory growth near one attachment, not the archive size")
    func checkingKeepsMemoryBounded() async {
        await #expect(processExitsWith: .success) {
            try await WorkspaceBackupMemoryTests.checkRestoreGrowth()
        }
    }

    /// Runs in the child process: builds a backup of eight 25 MB attachments and checks it.
    private static func checkRestoreGrowth() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("BackupMemory-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let backupURL = directory.appendingPathComponent("Gross.zip")
        let attachmentCount = 8
        try writeBackup(to: backupURL, attachments: attachmentCount)
        let archiveBytes = Int64(attachmentCount * WorkspaceBackupLimits.maximumAttachmentSize)

        let harness = try BoardSessionTestHarness()
        let model = WorkspaceBackupModel(
            session: harness.session,
            appVersion: "1.0",
            stagingRoot: directory.appendingPathComponent("Staging", isDirectory: true),
            safetyBackupRoot: directory.appendingPathComponent("Safety", isDirectory: true)
        )
        let before = try physicalFootprint()

        await model.prepareRestore(from: backupURL)

        let after = try physicalFootprint()
        try #require(before > 0 && after > 0, "footprint samples must be real measurements")
        let growth = after - before
        #expect(model.restorePreview?.backup.attachments == attachmentCount)
        // Measured before any outer autorelease pool drains: chunks and entries that
        // stay alive until the step ends show up here.
        #expect(growth < archiveBytes / 2, "grew by \(growth / 1_048_576) MB for a \(archiveBytes / 1_048_576) MB archive")
        model.cancelRestore()
    }

    private static func writeBackup(to url: URL, attachments: Int) throws {
        let source = try BoardSessionTestHarness()
        let board = try source.createProject(title: "Gross")
        let task = try source.board.createTask(projectID: board.project.id, columnID: board.columns[0].id, title: "Anhänge", details: nil, priority: .none, dueOn: nil)
        for index in 1...attachments {
            try autoreleasepool {
                var data = Data(count: WorkspaceBackupLimits.maximumAttachmentSize)
                data[0] = UInt8(index)
                try source.board.addAttachment(to: .task(task.id), fileName: "Block-\(index).bin", mediaType: "application/octet-stream", data: data)
            }
        }
        try autoreleasepool {
            _ = try WorkspaceBackupExporter(container: source.board.container)
                .export(to: url, metadata: WorkspaceBackupMetadata(appVersion: "1.0", profileKind: .local, exportedAt: .distantPast))
        }
    }

    private struct FootprintUnavailable: Error {
        let result: kern_return_t
    }

    private static func physicalFootprint() throws -> Int64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { throw FootprintUnavailable(result: result) }
        return Int64(info.phys_footprint)
    }
}
#endif
