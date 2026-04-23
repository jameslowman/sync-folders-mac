import Foundation

struct ConflictFinding: Identifiable, Hashable {
    let id = UUID()
    let groupName: String
    let groupId: UUID
    let peer: URL
    let conflictURL: URL
    let mainURL: URL
    let classification: Classification

    enum Classification: Hashable {
        case identicalToMain        // conflict file content == main → safe to discard
        case subsetOfMain           // every line in conflict appears in main, in order → safe to discard
        case mainMissing            // main was deleted but conflict copy remains → keep, user must decide
        case needsReview            // genuinely diverges from main, no baseline → user must merge by hand
    }
}

enum ConflictScanner {
    // Filename pattern from SyncEngine.makeConflictName: <stem>.conflict-<ts>[.<ext>]
    // Timestamp format from Trash.filenameTimestamp: yyyyMMdd-HHmmss-SSS
    private static let conflictRegex: NSRegularExpression = {
        // Matches `.conflict-<ts>` and captures everything before/after for reconstruction.
        try! NSRegularExpression(pattern: #"^(.+)\.conflict-(\d{8}-\d{6}-\d{3})(\..+)?$"#)
    }()

    static func scan(group: SyncGroup) -> [ConflictFinding] {
        var findings: [ConflictFinding] = []
        let fm = FileManager.default

        for peer in group.peerURLs {
            guard let enumerator = fm.enumerator(
                at: peer,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: []
            ) else { continue }

            while let next = enumerator.nextObject() {
                guard let url = next as? URL else { continue }
                let name = url.lastPathComponent
                guard let mainName = mainNameFor(conflictName: name) else { continue }
                let isFile = (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false
                if !isFile { continue }
                let mainURL = url.deletingLastPathComponent().appendingPathComponent(mainName)
                let classification = classify(conflictURL: url, mainURL: mainURL)
                findings.append(ConflictFinding(
                    groupName: group.name,
                    groupId: group.id,
                    peer: peer,
                    conflictURL: url,
                    mainURL: mainURL,
                    classification: classification
                ))
            }
        }
        return findings.sorted { $0.conflictURL.path < $1.conflictURL.path }
    }

    // Resolve a single trivial finding by sending the conflict file to the in-app trash
    // (never hard-delete — same safety guarantee as the rest of the engine).
    static func resolveTrivial(_ finding: ConflictFinding) throws {
        switch finding.classification {
        case .identicalToMain, .subsetOfMain:
            try Trash.move(
                file: finding.conflictURL,
                peerRoot: finding.peer,
                peerName: finding.peer.lastPathComponent,
                groupId: finding.groupId
            )
        case .mainMissing, .needsReview:
            return
        }
    }

    // MARK: - Internals

    private static func mainNameFor(conflictName: String) -> String? {
        let range = NSRange(conflictName.startIndex..., in: conflictName)
        guard let match = conflictRegex.firstMatch(in: conflictName, range: range) else { return nil }
        let stemRange = Range(match.range(at: 1), in: conflictName)!
        let extRange = Range(match.range(at: 3), in: conflictName)
        let stem = String(conflictName[stemRange])
        if let extRange { return stem + String(conflictName[extRange]) }
        return stem
    }

    private static func classify(conflictURL: URL, mainURL: URL) -> ConflictFinding.Classification {
        let fm = FileManager.default
        guard fm.fileExists(atPath: mainURL.path) else { return .mainMissing }

        guard let conflictData = try? Data(contentsOf: conflictURL),
              let mainData = try? Data(contentsOf: mainURL)
        else { return .needsReview }

        if conflictData == mainData { return .identicalToMain }

        // Subset check: only meaningful for text. For binary, just say needs-review.
        if !ConflictMerger.isLikelyText(data: conflictData) || !ConflictMerger.isLikelyText(data: mainData) {
            return .needsReview
        }
        if isOrderedLineSubset(of: mainData, contains: conflictData) {
            return .subsetOfMain
        }
        return .needsReview
    }

    // True iff every line of `conflict` appears in `main` in the same relative order.
    // This catches the common case where a "conflict" version was a strict-prefix snapshot
    // taken before more lines were appended — in that situation the conflict file is just
    // historical noise and safe to drop.
    private static func isOrderedLineSubset(of mainData: Data, contains conflictData: Data) -> Bool {
        guard let mainStr = String(data: mainData, encoding: .utf8),
              let conflictStr = String(data: conflictData, encoding: .utf8)
        else { return false }
        let mainLines = mainStr.split(separator: "\n", omittingEmptySubsequences: false)
        let conflictLines = conflictStr.split(separator: "\n", omittingEmptySubsequences: false)
        var mi = 0
        for cline in conflictLines {
            while mi < mainLines.count && mainLines[mi] != cline { mi += 1 }
            if mi == mainLines.count { return false }
            mi += 1
        }
        return true
    }
}
