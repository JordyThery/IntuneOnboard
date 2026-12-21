import Foundation

/// Root reads and removes `user.json` inside a user's home folder. The user
/// owns every folder on that path and could replace one with a symbolic
/// link to somewhere else, so each folder below the home folder is opened
/// with `O_NOFOLLOW` and the file is handled relative to the last one.
public struct UserHomeFile: Sendable {
    public let home: String
    /// Folders from the home folder down to the file's folder.
    public let folders: [String]
    public let fileName: String

    public init(
        home: String,
        folders: [String] = ["Library", "Application Support", "IntuneOnboard", "state"],
        fileName: String = "user.json"
    ) {
        self.home = home
        self.folders = folders
        self.fileName = fileName
    }

    /// The user's state file; nil when the account has no home folder.
    public static func userState(of user: String) -> UserHomeFile? {
        NSHomeDirectoryForUser(user).map { UserHomeFile(home: $0) }
    }

    public var path: String {
        ([home] + folders + [fileName]).joined(separator: "/")
    }

    public enum Outcome: Equatable, Sendable {
        case done
        case absent
        case refused(String)
    }

    /// The file's contents. nil when it is absent; `.refused` when a
    /// folder or the file itself is a symbolic link or not what it should be.
    public func read() -> (data: Data?, outcome: Outcome) {
        let folder: Int32
        switch openLastFolder() {
        case .success(let fd): folder = fd
        case .failure(let error): return (nil, error.outcome)
        }
        defer { close(folder) }
        let fd = openat(folder, fileName, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else {
            return (nil, errno == ENOENT ? .absent : .refused(errno == ELOOP ? "\(fileName) is a symbolic link" : "cannot open \(fileName)"))
        }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
            return (nil, .refused("\(fileName) is not a regular file"))
        }
        let data = (try? FileHandle(fileDescriptor: fd, closeOnDealloc: false).readToEnd()) ?? Data()
        return (data, .done)
    }

    /// Removes the file (a symbolic link named like it is removed itself,
    /// never its target).
    public func remove() -> Outcome {
        let folder: Int32
        switch openLastFolder() {
        case .success(let fd): folder = fd
        case .failure(let error): return error.outcome
        }
        defer { close(folder) }
        if unlinkat(folder, fileName, 0) == 0 { return .done }
        return errno == ENOENT ? .absent : .refused("cannot remove \(fileName): \(String(cString: strerror(errno)))")
    }

    private func openLastFolder() -> Result<Int32, OutcomeError> {
        var current = open(home, O_RDONLY | O_DIRECTORY)
        guard current >= 0 else { return .failure(OutcomeError(.absent)) }
        for name in folders {
            let next = openat(current, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
            let failure = errno
            close(current)
            guard next >= 0 else {
                switch failure {
                case ENOENT: return .failure(OutcomeError(.absent))
                case ELOOP, ENOTDIR: return .failure(OutcomeError(.refused("\(name) is a symbolic link or not a folder")))
                default: return .failure(OutcomeError(.refused("cannot open \(name)")))
                }
            }
            current = next
        }
        return .success(current)
    }
}

/// Carries an outcome through `Result`.
struct OutcomeError: Error {
    let outcome: UserHomeFile.Outcome
    init(_ outcome: UserHomeFile.Outcome) { self.outcome = outcome }
}
