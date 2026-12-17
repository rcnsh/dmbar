// dmbar — Instagram DMs in the macOS menu bar.
// Copyright (C) 2026 Jacob Wiltshire
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU Affero General Public License as published
// by the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version. See LICENSE.

import Foundation
import os

/// Where `dmbard`'s stderr goes: each line to the unified log, which macOS
/// trims itself, and the last few kept in memory so a daemon that fails to
/// start can say why. Nothing is written to disk by dmbar.
///
/// Read it with `/usr/bin/log show --predicate 'subsystem == "sh.rcn.dmbar"' --last 1h`
/// (or `/usr/bin/log stream` with the same predicate).
nonisolated final class DaemonLog: Sendable {
    /// How many lines `tail` keeps.
    static let keep = 50

    private let logger = Logger(subsystem: "sh.rcn.dmbar", category: "dmbard")
    private let lines = OSAllocatedUnfairLock(initialState: [String]())

    /// The most recent lines, oldest first.
    var tail: [String] { lines.withLock { $0 } }

    func record(_ line: String) {
        // The daemon never logs cookies, the token or message text (the
        // repo's rules), so its lines are public in the unified log.
        logger.log("\(line, privacy: .public)")
        lines.withLock {
            $0.append(line)
            if $0.count > Self.keep { $0.removeFirst($0.count - Self.keep) }
        }
    }

    /// Reads `pipe` until it closes. The returned task ends then, so a caller
    /// can wait for every line of a daemon that has exited.
    func drain(_ pipe: Pipe) -> Task<Void, Never> {
        let handle = pipe.fileHandleForReading
        return Task.detached { [self] in
            do {
                for try await line in handle.bytes.lines { record(line) }
            } catch {}
        }
    }
}
