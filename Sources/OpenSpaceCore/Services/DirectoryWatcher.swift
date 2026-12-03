import Darwin
import Foundation

/// Watches a local directory for filesystem mutations and invokes a debounced callback.
public final class DirectoryWatcher: @unchecked Sendable {
    private let lock = NSLock()
    private var fileDescriptor: Int32 = -1
    private var source: DispatchSourceFileSystemObject?
    private var debounceWorkItem: DispatchWorkItem?
    private let queue = DispatchQueue(label: "com.openspace.directorywatcher", qos: .utility)

    public init() {}

    deinit {
        stop()
    }

    public func start(watching url: URL, debounceInterval: TimeInterval = 0.25, onChange: @escaping @Sendable () -> Void) {
        stop()

        let fd = Darwin.open(url.path, O_EVTONLY)
        guard fd >= 0 else { return }

        let dispatchSource = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .attrib, .extend],
            queue: queue
        )

        dispatchSource.setEventHandler { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.debounceWorkItem?.cancel()
            let item = DispatchWorkItem {
                onChange()
            }
            self.debounceWorkItem = item
            self.lock.unlock()
            self.queue.asyncAfter(deadline: .now() + debounceInterval, execute: item)
        }

        dispatchSource.setCancelHandler {
            Darwin.close(fd)
        }

        lock.lock()
        self.fileDescriptor = fd
        self.source = dispatchSource
        lock.unlock()

        dispatchSource.resume()
    }

    public func stop() {
        lock.lock()
        let activeSource = source
        let pending = debounceWorkItem
        source = nil
        debounceWorkItem = nil
        fileDescriptor = -1
        lock.unlock()

        pending?.cancel()
        activeSource?.cancel()
    }
}
