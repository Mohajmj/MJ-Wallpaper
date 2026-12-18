import Foundation

final class FileOperationCoordinator {

    private struct OperationRecord {
        let kind: String
        let protectedPaths: Set<String>
    }

    private let lock = NSLock()
    private var activeOperations: [UUID: OperationRecord] = [:]
    private var activePendingIDs: Set<String> = []
    private var cleanupInProgress = false

    func beginOperation(
        kind: String,
        protectedURLs: [URL] = []
    ) -> OperationToken? {
        lock.lock()
        defer { lock.unlock() }

        guard !cleanupInProgress else { return nil }

        let id = UUID()
        let paths = Set(protectedURLs.map {
            $0.standardizedFileURL.path
        })

        activeOperations[id] = OperationRecord(
            kind: kind,
            protectedPaths: paths
        )

        return OperationToken(coordinator: self, id: id)
    }

    func beginPendingMutation(id: String) -> PendingMutationToken? {
        lock.lock()
        defer { lock.unlock() }

        guard !cleanupInProgress,
              !activePendingIDs.contains(id) else {
            return nil
        }

        activePendingIDs.insert(id)

        return PendingMutationToken(
            coordinator: self,
            pendingID: id
        )
    }

    func beginCleanup() -> CleanupToken? {
        lock.lock()
        defer { lock.unlock() }

        guard !cleanupInProgress,
              activeOperations.isEmpty,
              activePendingIDs.isEmpty else {
            return nil
        }

        cleanupInProgress = true
        return CleanupToken(coordinator: self)
    }

    func isProtected(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path

        lock.lock()
        defer { lock.unlock() }

        return activeOperations.values.contains {
            $0.protectedPaths.contains(path)
        }
    }

    func activeOperationCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return activeOperations.count
    }

    func activePendingMutationCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return activePendingIDs.count
    }

    fileprivate func endOperation(_ id: UUID) {
        lock.lock()
        defer { lock.unlock() }
        activeOperations.removeValue(forKey: id)
    }

    fileprivate func endPendingMutation(_ id: String) {
        lock.lock()
        defer { lock.unlock() }
        activePendingIDs.remove(id)
    }

    fileprivate func endCleanup() {
        lock.lock()
        defer { lock.unlock() }
        cleanupInProgress = false
    }
}

final class OperationToken {
    private weak var coordinator: FileOperationCoordinator?
    private let id: UUID
    private let finishLock = NSLock()
    private var finished = false

    fileprivate init(coordinator: FileOperationCoordinator, id: UUID) {
        self.coordinator = coordinator
        self.id = id
    }

    func finish() {
        finishLock.lock()
        guard !finished else {
            finishLock.unlock()
            return
        }
        finished = true
        finishLock.unlock()

        coordinator?.endOperation(id)
    }

    deinit {
        finish()
    }
}

final class PendingMutationToken {
    private weak var coordinator: FileOperationCoordinator?
    private let pendingID: String
    private let finishLock = NSLock()
    private var finished = false

    fileprivate init(
        coordinator: FileOperationCoordinator,
        pendingID: String
    ) {
        self.coordinator = coordinator
        self.pendingID = pendingID
    }

    func finish() {
        finishLock.lock()
        guard !finished else {
            finishLock.unlock()
            return
        }
        finished = true
        finishLock.unlock()

        coordinator?.endPendingMutation(pendingID)
    }

    deinit {
        finish()
    }
}

final class CleanupToken {

    private weak var coordinator: FileOperationCoordinator?

    private let finishLock = NSLock()

    private var finished = false

    fileprivate init(coordinator: FileOperationCoordinator) {

        self.coordinator = coordinator

    }

    func finish() {

        finishLock.lock()

        guard !finished else {

            finishLock.unlock()

            return

        }

        finished = true

        finishLock.unlock()

        coordinator?.endCleanup()

    }

    deinit {

        finish()

    }

}
