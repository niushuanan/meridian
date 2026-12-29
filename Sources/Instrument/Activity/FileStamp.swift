import Foundation

package struct FileStamp: Codable, Equatable, Sendable {
    package let device: dev_t, inode: ino_t, size: Int64, seconds: Int, nanos: Int
    package init?(_ url: URL) {
        var s = stat()
        guard stat(url.path, &s) == 0 else { return nil }
        device = s.st_dev
        inode = s.st_ino
        size = s.st_size
        seconds = s.st_mtimespec.tv_sec
        nanos = s.st_mtimespec.tv_nsec
    }
}
