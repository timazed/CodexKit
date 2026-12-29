@testable import CodexKit
@testable import CodexKitRealm
@testable import CodexKitSQLite
import XCTest

final class RuntimeAttachmentRecoveryTests: XCTestCase {
    func testIdenticalOrderedImagesShareDiskFileUntilLastReferenceIsDeleted() async throws {
        for name in ["runtime.sqlite", "runtime.realm"] {
            let fixture = try makeFixture(storeName: name)
            defer { try? FileManager.default.removeItem(at: fixture.directory) }
            func open() throws -> any RuntimeStateStoring {
                if name.hasSuffix("realm") { return try RealmRuntimeStateStore(url: fixture.storeURL) }
                return try SQLiteRuntimeStateStore(url: fixture.storeURL)
            }
            let data = Data("pixel-body-must-stay-out-of-the-database".utf8)
            let thread = AgentThread(id: "sharing")
            let parts: [AgentInputPart] = [.text("Before 🐝"), .image(.png(data, id: "one")),
                                           .text("After"), .image(.png(data, id: "two"))]
            let request = Request(parts: parts)
            let first = request.userMessage(in: thread.id)
            let second = Request(parts: [.image(.png(data, id: "three")), .text("again")]).userMessage(in: thread.id)
            let records = [first, second].enumerated().map { index, message in
                AgentHistoryRecord(id: message.id, sequenceNumber: index + 1,
                                   createdAt: message.createdAt, item: .message(message))
            }
            let store = try open()
            let imported = CodexResponsesProviderState(items: [WorkingHistoryItem.userMessage(first).jsonValue])
            let context = AgentThreadContextState(threadID: thread.id, effectiveMessages: [first],
                providerContext: imported.agentProviderContext)
            try await store.saveState(.init(threads: [thread], historyByThread: [thread.id: records],
                contextStateByThread: [thread.id: context]))
            let sidecar = RuntimeAttachmentStore(rootURL: fixture.attachmentRootURL)
            XCTAssertEqual(try storageKeyCount(in: sidecar), 1)
            let file = try Data(contentsOf: fixture.storeURL)
            XCTAssertNil(file.range(of: data))
            XCTAssertNil(file.range(of: Data(data.base64EncodedString().utf8)))
            let restored = try await open().loadState()
            guard case let .message(saved)? = restored.historyByThread[thread.id]?.first?.item else {
                return XCTFail("Missing restored message")
            }
            XCTAssertEqual(saved.parts, parts)
            let savedState = try XCTUnwrap(CodexResponsesProviderState(context: restored.contextStateByThread[thread.id]?.providerContext))
            XCTAssertNotEqual(savedState.items, imported.items)
            XCTAssertEqual(try CodexResponsesImageReferences.restore(savedState.items, using: saved.images), imported.items)
            try await store.apply([.redactHistoryItems(threadID: thread.id, itemIDs: [first.id], reason: nil)])
            XCTAssertEqual(try storageKeyCount(in: sidecar), 1)
            let remaining = try await open().loadState()
            guard case let .message(last)? = remaining.historyByThread[thread.id]?.last?.item else {
                return XCTFail("Missing retained message")
            }
            XCTAssertEqual(last.parts, second.parts)
            try await store.apply([.deleteThread(threadID: thread.id)])
            XCTAssertEqual(try storageKeyCount(in: sidecar), 0)
        }
    }

    func testSQLitePreparationRemovesPromotionThatNeverReachedTheDatabase() async throws {
        let fixture = try makeFixture(storeName: "runtime.sqlite")
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let databaseStore = try SQLiteRuntimeStateStore(url: fixture.storeURL)
        _ = try await databaseStore.prepare()
        let attachmentStore = RuntimeAttachmentStore(rootURL: fixture.attachmentRootURL)
        var batch = try attachmentStore.stageAttachments(in: attachmentState())
        try attachmentStore.promote(&batch)

        XCTAssertEqual(try storageKeyCount(in: attachmentStore), 1)
        XCTAssertEqual(try pendingPromotionKeyCount(in: attachmentStore), 1)

        _ = try await SQLiteRuntimeStateStore(url: fixture.storeURL).prepare()

        XCTAssertEqual(try storageKeyCount(in: attachmentStore), 0)
        XCTAssertEqual(try pendingPromotionKeyCount(in: attachmentStore), 0)
    }

    func testSQLitePreparationKeepsPromotionCommittedBeforeJournalCleanup() async throws {
        let fixture = try makeFixture(storeName: "runtime.sqlite")
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let databaseStore = try SQLiteRuntimeStateStore(url: fixture.storeURL)
        _ = try await databaseStore.prepare()
        let state = attachmentState()
        let attachmentStore = RuntimeAttachmentStore(rootURL: fixture.attachmentRootURL)
        var interruptedBatch = try attachmentStore.stageAttachments(in: state)
        try attachmentStore.promote(&interruptedBatch)

        let thread = try XCTUnwrap(state.threads.first)
        let history = try XCTUnwrap(state.historyByThread[thread.id])
        try await databaseStore.apply([
            .upsertThread(thread),
            .appendHistoryItems(threadID: thread.id, items: history),
        ])
        XCTAssertGreaterThan(try pendingPromotionKeyCount(in: attachmentStore), 0)

        let reopened = try SQLiteRuntimeStateStore(url: fixture.storeURL)
        _ = try await reopened.prepare()
        let loaded = try await reopened.loadState()

        XCTAssertEqual(loaded.historyByThread[thread.id], history)
        XCTAssertEqual(try storageKeyCount(in: attachmentStore), 1)
        XCTAssertEqual(try pendingPromotionKeyCount(in: attachmentStore), 0)
    }

    func testRealmPreparationRemovesPromotionThatNeverReachedTheDatabase() async throws {
        let fixture = try makeFixture(storeName: "runtime.realm")
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let databaseStore = try RealmRuntimeStateStore(url: fixture.storeURL)
        _ = try await databaseStore.prepare()
        let attachmentStore = RuntimeAttachmentStore(rootURL: fixture.attachmentRootURL)
        var batch = try attachmentStore.stageAttachments(in: attachmentState())
        try attachmentStore.promote(&batch)

        XCTAssertEqual(try storageKeyCount(in: attachmentStore), 1)
        XCTAssertEqual(try pendingPromotionKeyCount(in: attachmentStore), 1)

        _ = try await RealmRuntimeStateStore(url: fixture.storeURL).prepare()

        XCTAssertEqual(try storageKeyCount(in: attachmentStore), 0)
        XCTAssertEqual(try pendingPromotionKeyCount(in: attachmentStore), 0)
    }

    func testCorruptedAttachmentFailsIntegrityCheckAndCanBeRepaired() throws {
        let fixture = try makeFixture(storeName: "runtime.sqlite")
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let store = RuntimeAttachmentStore(rootURL: fixture.attachmentRootURL)
        let original = AgentImageAttachment.png(
            Data("ORIGINAL_IMAGE_DATA".utf8),
            id: "repair-image"
        )
        let reference = try store.persist(
            original,
            threadID: "repair-thread",
            recordID: "repair-message",
            index: 0
        )
        let fileURL = fixture.attachmentRootURL.appendingPathComponent(reference.storageKey)
        try Data("CORRUPTED_IMAGE_DATA".utf8).write(to: fileURL, options: .atomic)

        XCTAssertThrowsError(try store.load(reference)) { error in
            XCTAssertEqual(
                error as? RuntimeAttachmentStoreError,
                .integrityCheckFailed(reference.storageKey)
            )
        }

        _ = try store.persist(
            original,
            threadID: "repair-thread",
            recordID: "repair-message",
            index: 0
        )
        XCTAssertEqual(try store.load(reference), original)
    }

    private func makeFixture(
        storeName: String
    ) throws -> (directory: URL, storeURL: URL, attachmentRootURL: URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CodexKitAttachmentRecovery-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let storeURL = directory.appendingPathComponent(storeName)
        let attachmentRootURL = directory
            .appendingPathComponent("\(storeName).codexkit-state", isDirectory: true)
            .appendingPathComponent("attachments", isDirectory: true)
        return (directory, storeURL, attachmentRootURL)
    }

    private func attachmentState() -> StoredRuntimeState {
        let thread = AgentThread(id: "recovery-thread")
        let message = AgentMessage(
            id: "recovery-message",
            threadID: thread.id,
            role: .user,
            text: "attachment",
            images: [.png(Data("RECOVERY_IMAGE".utf8), id: "recovery-image")]
        )
        return StoredRuntimeState(
            threads: [thread],
            historyByThread: [thread.id: [AgentHistoryRecord(
                sequenceNumber: 1,
                createdAt: message.createdAt,
                item: .message(message)
            )]]
        )
    }

    private func storageKeyCount(in store: RuntimeAttachmentStore) throws -> Int {
        try countKeys(using: store.makeStorageKeyIterator())
    }

    private func pendingPromotionKeyCount(in store: RuntimeAttachmentStore) throws -> Int {
        try countKeys(using: store.makePendingPromotionStorageKeyIterator())
    }

    private func countKeys(
        using iterator: RuntimeAttachmentStorageKeyIterator
    ) throws -> Int {
        var count = 0
        while true {
            let batch = try iterator.nextBatch()
            guard !batch.isEmpty else { return count }
            count += batch.count
        }
    }

    private func countKeys(
        using iterator: RuntimeAttachmentPromotionKeyIterator
    ) throws -> Int {
        var count = 0
        while true {
            let batch = try iterator.nextBatch()
            guard !batch.isEmpty else { return count }
            count += batch.count
        }
    }
}
