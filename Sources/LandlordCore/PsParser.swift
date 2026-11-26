import Foundation

public struct ProcessInfoRecord: Equatable, Sendable {
    public let pid: Int32
    public let ppid: Int32
    public let pgid: Int32
    public let uid: UInt32
    public let elapsedRaw: String
    public let command: String

    public init(
        pid: Int32,
        ppid: Int32,
        pgid: Int32,
        uid: UInt32,
        elapsedRaw: String,
        command: String
    ) {
        self.pid = pid
        self.ppid = ppid
        self.pgid = pgid
        self.uid = uid
        self.elapsedRaw = elapsedRaw
        self.command = command
    }
}

public enum PsParser {
    /// Parses `/bin/ps -ww -o pid=,ppid=,pgid=,uid=,etime=,command= -p <pids>`.
    public static func parse(_ output: String) -> [Int32: ProcessInfoRecord] {
        var records: [Int32: ProcessInfoRecord] = [:]

        for rawLine in output.split(whereSeparator: \.isNewline) {
            guard let record = parseLine(String(rawLine)) else { continue }
            records[record.pid] = record
        }

        return records
    }

    public static func parseLine(_ line: String) -> ProcessInfoRecord? {
        var idx = line.startIndex
        let end = line.endIndex

        func nextToken() -> String? {
            while idx < end && line[idx].isWhitespace {
                idx = line.index(after: idx)
            }
            guard idx < end else { return nil }
            let start = idx
            while idx < end && !line[idx].isWhitespace {
                idx = line.index(after: idx)
            }
            return String(line[start..<idx])
        }

        guard let pidStr = nextToken(), let pid = Int32(pidStr),
              let ppidStr = nextToken(), let ppid = Int32(ppidStr),
              let pgidStr = nextToken(), let pgid = Int32(pgidStr),
              let uidStr = nextToken(), let uid = UInt32(uidStr),
              let etimeStr = nextToken() else {
            return nil
        }

        while idx < end && line[idx].isWhitespace {
            idx = line.index(after: idx)
        }

        let command = String(line[idx..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty else { return nil }

        return ProcessInfoRecord(
            pid: pid,
            ppid: ppid,
            pgid: pgid,
            uid: uid,
            elapsedRaw: etimeStr,
            command: command
        )
    }
}
