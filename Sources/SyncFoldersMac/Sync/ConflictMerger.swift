import Foundation

enum ConflictMerger {
    static let maxFileSize = 2 * 1024 * 1024

    // 3-way merge using /usr/bin/diff3 -m.
    // Argument order for diff3 -m is (mine, base, yours); the output is "mine merged with yours
    // relative to base". Both edits must come from a common ancestor (the baseline).
    //
    // Returns:
    // - merged Data on a clean merge (diff3 exit 0)
    // - nil if any input is binary, too large, or diff3 reports overlapping conflicts (exit ≥ 1)
    static func merge(mine: Data, base: Data, yours: Data) -> Data? {
        guard mine.count <= maxFileSize,
              yours.count <= maxFileSize,
              base.count <= maxFileSize,
              isLikelyText(data: mine),
              isLikelyText(data: yours),
              isLikelyText(data: base)
        else { return nil }

        let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
        let id = UUID().uuidString.prefix(8)
        let mineURL = tmp.appendingPathComponent("merge-mine-\(id)")
        let baseURL = tmp.appendingPathComponent("merge-base-\(id)")
        let yoursURL = tmp.appendingPathComponent("merge-yours-\(id)")
        defer {
            try? FileManager.default.removeItem(at: mineURL)
            try? FileManager.default.removeItem(at: baseURL)
            try? FileManager.default.removeItem(at: yoursURL)
        }

        do {
            try mine.write(to: mineURL)
            try base.write(to: baseURL)
            try yours.write(to: yoursURL)
        } catch {
            return nil
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/diff3")
        proc.arguments = ["-m", mineURL.path, baseURL.path, yoursURL.path]
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        do {
            try proc.run()
        } catch {
            return nil
        }
        let merged = outPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()

        // diff3 -m exits 0 on a clean merge, 1 when any hunk has overlapping conflicts
        // (and inserts <<<<<<< markers in the output), ≥2 on internal errors. We only
        // accept clean merges — anything else falls back to the conflict-file path.
        guard proc.terminationStatus == 0 else { return nil }

        // diff3 has a known hazard: when edits look structurally ambiguous (classic case is
        // JSON where one peer adds an entry near the top and another adds one near the
        // bottom), it can exit 0 yet silently drop unchanged lines from the middle. Reject
        // any merge where lines that should have been preserved (unchanged in all three
        // inputs) or newly introduced by either side are missing from the output.
        guard preservesAllExpectedLines(mine: mine, base: base, yours: yours, merged: merged) else {
            return nil
        }
        return merged
    }

    private static func preservesAllExpectedLines(mine: Data, base: Data, yours: Data, merged: Data) -> Bool {
        let baseLines = lineSet(base)
        let mineLines = lineSet(mine)
        let yoursLines = lineSet(yours)
        let mergedLines = lineSet(merged)
        let preserved = baseLines.intersection(mineLines).intersection(yoursLines)
        let mineAdded = mineLines.subtracting(baseLines)
        let yoursAdded = yoursLines.subtracting(baseLines)
        let mustSurvive = preserved.union(mineAdded).union(yoursAdded)
        return mustSurvive.isSubset(of: mergedLines)
    }

    private static func lineSet(_ data: Data) -> Set<String> {
        guard let str = String(data: data, encoding: .utf8) else { return [] }
        return Set(str.split(separator: "\n", omittingEmptySubsequences: false).map(String.init))
    }

    static func isLikelyText(url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let chunk = (try? handle.read(upToCount: 8192)) ?? Data()
        return isLikelyText(data: chunk)
    }

    static func isLikelyText(data: Data) -> Bool {
        // NUL bytes never appear in legitimate UTF-8/ASCII text — strong binary signal.
        !data.contains(0)
    }
}
