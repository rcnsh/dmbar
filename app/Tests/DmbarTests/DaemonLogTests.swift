// dmbar — Instagram DMs in the macOS menu bar.
// Copyright (C) 2026 Jacob Wiltshire
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU Affero General Public License as published
// by the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version. See LICENSE.

import Foundation
import Testing

@testable import Dmbar

struct DaemonLogTests {
    @Test func `the tail keeps only the newest lines, oldest first`() {
        let log = DaemonLog()
        for i in 1...(DaemonLog.keep + 7) { log.record("line \(i)") }
        #expect(log.tail.count == DaemonLog.keep)
        #expect(log.tail.first == "line 8")
        #expect(log.tail.last == "line \(DaemonLog.keep + 7)")
    }

    @Test func `draining a pipe records every line before the task ends`() async throws {
        let log = DaemonLog(), pipe = Pipe()
        let done = log.drain(pipe)
        try pipe.fileHandleForWriting.write(contentsOf: Data("first\nsecond\nlast words".utf8))
        try pipe.fileHandleForWriting.close()
        await done.value
        #expect(log.tail == ["first", "second", "last words"])
    }
}
