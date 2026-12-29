import Darwin
import Foundation
@testable import Instrument

extension Core {
    // Opt-in. Start each minute at the same checkpoint, away from the live writer.
    func measureWrites() throws {
        func io() throws -> rusage_info_v4 {
            var info = rusage_info_v4()
            let rc = withUnsafeMutablePointer(to:&info) {
                proc_pid_rusage(getpid(),RUSAGE_INFO_V4,UnsafeMutableRawPointer($0).assumingMemoryBound(to:rusage_info_t?.self))
            }
            try require(rc == 0,"Cannot read process I/O")
            return info
        }
        let fm = FileManager.default, folder = Self.scratch.appending(path:UUID().uuidString)
        let index = folder.appending(path:"index.bin")
        let thread = UUID().uuidString, turn = UUID().uuidString
        let ms = UInt64(Date().timeIntervalSince1970*1000)
        let facts = (0..<30).map { i in
            Fact(thread:thread,id:UUID().uuidString,model:"gpt-6.3-astra",turn:turn,
                 ms:ms+UInt64(i*2000),usage:Usage(128,32,640))
        }
        func minute(eager:Bool) throws -> UInt64 {
            try fm.copyItem(at: Self.checkpoint, to: folder)
            try fm.setAttributes([.modificationDate:Date()],ofItemAtPath:index.path)
            let j = try Journal(folder)
            try j.materialize()
            let base = j.index.total, end = j.index.logEnd
            var indexBytes:UInt64 = 0, replacements = 0
            var prior = stat()
            try require(stat(index.path,&prior) == 0,"Missing index")
            let start = Date(), before = try io()
            for (i,f) in facts.enumerated() {
                let cursor = Cursor(path:"codex/"+thread,offset:UInt64(i+1)*1024,anchor:Data(count:64))
                try j.append([f],cursor)
                if eager { try j.materialize() }
                let deadline = try j.persistDue()
                var current = stat()
                try require(stat(index.path,&current) == 0,"Missing index")
                if prior.st_ino != current.st_ino {
                    replacements += 1
                    indexBytes += UInt64(current.st_size)
                    prior = current
                }
                let next = start.addingTimeInterval(Double(i+1)*2)
                if let deadline, deadline <= next {
                    Thread.sleep(until:deadline)
                    _ = try j.persistDue()
                }
                Thread.sleep(until:next)
            }
            try j.file.synchronize()
            let after = try io(), elapsed = Date().timeIntervalSince(start)
            let bytes = indexBytes+j.index.logEnd-end
            print(eager ? "eager":"deferred","seconds",elapsed,"replacements",replacements,"index",indexBytes,
                  "log",j.index.logEnd-end,"bytes",bytes,
                  "logical",after.ri_logical_writes-before.ri_logical_writes,
                  "diskio",after.ri_diskio_byteswritten-before.ri_diskio_byteswritten)
            equal(replacements,eager ? facts.count:0)
            equal(j.index.total,base+24000)
            try Check.replay(folder)
            try fm.removeItem(at:folder)
            return bytes
        }
        do {
            let old = try minute(eager:true), current = try minute(eager:false)
            print("file byte reduction",Double(old)/Double(current))
            try require(current < 200_000 && old > current*200,"Write budget exceeded")
        } catch {
            if folder.exists { try fm.removeItem(at:folder) }
            throw error
        }
    }
}
