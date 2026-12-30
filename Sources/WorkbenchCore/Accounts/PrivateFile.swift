import Foundation
import Instrument
import Darwin

package enum PrivateFile {
    static func directory(_ path: URL) throws {
        if mkdir(path.path,0o700) != 0 && errno != EEXIST { throw Problem("无法建立本地账号目录。") }
        var s = stat()
        guard lstat(path.path,&s) == 0, s.st_mode & S_IFMT == S_IFDIR, s.st_uid == getuid(),
              s.st_mode & 0o077 == 0 else { throw Problem("保管库目录必须属于当前用户，权限为 0700。") }
    }

    static func read(_ url: URL) throws -> Data {
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { throw Problem("未发现可读取的本地登录。") }
        let file = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        defer { try? file.close() }
        var s = stat()
        guard fstat(fd,&s) == 0, s.st_mode & S_IFMT == S_IFREG, s.st_uid == getuid(),
              s.st_mode & 0o777 == 0o600 else { throw Problem("登录文件需要当前用户独占的 0600 权限。") }
        return try file.readToEnd() ?? Data()
    }

    static func lock<T>(_ url: URL, wait: Bool = false, _ body: () throws -> T) throws -> T {
        let fd = open(url.path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC,0o600)
        guard fd >= 0 else { throw Problem("无法锁定本地文件，请检查目录权限。") }
        defer { close(fd) }
        guard flock(fd, wait ? LOCK_EX : LOCK_EX | LOCK_NB) == 0 else { throw Problem("文件正在更新，请稍后再试。") }
        defer { flock(fd,LOCK_UN) }
        return try body()
    }

    // The temporary lives alongside the destination, including on a separate volume.
    package static func replace(_ url: URL, with data: Data, expecting previous: Data? = nil) throws {
        let parent = url.deletingLastPathComponent()
        let temporary = parent.appending(path:".account-\(UUID().uuidString).tmp")
        let fd = open(temporary.path, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW | O_CLOEXEC,0o600)
        guard fd >= 0 else { throw Problem("无法建立私有临时文件。") }
        var opened = true
        defer {
            if opened { close(fd) }
            unlink(temporary.path)
        }
        try data.withUnsafeBytes { buffer in
            var written = 0
            while written < buffer.count {
                let n = Darwin.write(fd,buffer.baseAddress!.advanced(by:written),buffer.count-written)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw Problem("写入未完成，已保留原文件。") }
                written += n
            }
        }
        guard fchmod(fd,0o600) == 0, fsync(fd) == 0 else { throw Problem("无法将更改同步到磁盘。") }
        opened = false
        guard close(fd) == 0 else { throw Problem("临时文件未能正常关闭。") }
        if let previous, try read(url) != previous { throw Problem("另一进程已更新登录，未覆盖新的凭据。") }
        guard rename(temporary.path,url.path) == 0 else { throw Problem("替换未完成，已保留原文件。") }
        let directory = open(parent.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        if directory >= 0 { _ = fsync(directory); close(directory) }
    }
}
