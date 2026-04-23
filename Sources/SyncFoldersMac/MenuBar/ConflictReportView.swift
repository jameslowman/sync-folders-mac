import SwiftUI
import AppKit

struct ConflictReportView: View {
    let coordinator: EngineCoordinator
    let onClose: () -> Void

    @State private var findings: [ConflictFinding] = []
    @State private var isScanning: Bool = false
    @State private var statusMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Conflict files")
                    .font(.title3.weight(.semibold))
                Spacer()
                Button {
                    runScan()
                } label: {
                    Label("Re-scan", systemImage: "arrow.clockwise")
                }
                .disabled(isScanning)
            }

            if isScanning {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Scanning…").font(.caption).foregroundStyle(.secondary)
                }
            }

            if let statusMessage {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if findings.isEmpty && !isScanning {
                emptyState
            } else {
                summaryBar
                Divider()
                findingsList
            }

            Spacer(minLength: 0)

            HStack {
                if trivialCount > 0 {
                    Button("Discard \(trivialCount) trivial conflict\(trivialCount == 1 ? "" : "s")") {
                        resolveAllTrivial()
                    }
                }
                Spacer()
                Button("Close") { onClose() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(18)
        .frame(minWidth: 720, minHeight: 460)
        .onAppear { runScan() }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "checkmark.seal").font(.largeTitle).foregroundStyle(.green)
            Text("No conflict files found across any sync group.")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 200)
    }

    private var summaryBar: some View {
        HStack(spacing: 16) {
            countBadge(label: "Trivial", count: trivialCount, color: .green)
            countBadge(label: "Needs review", count: needsReviewCount, color: .orange)
            countBadge(label: "Main missing", count: mainMissingCount, color: .yellow)
            Spacer()
        }
        .font(.caption)
    }

    private func countBadge(label: String, count: Int, color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text("\(label): \(count)")
        }
    }

    private var findingsList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(findings) { finding in
                    findingRow(finding)
                    Divider()
                }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor)))
    }

    private func findingRow(_ finding: ConflictFinding) -> some View {
        HStack(alignment: .top, spacing: 10) {
            classificationBadge(finding.classification)
                .frame(width: 110, alignment: .leading)

            VStack(alignment: .leading, spacing: 2) {
                Text(finding.conflictURL.lastPathComponent)
                    .font(.system(.callout, design: .monospaced))
                Text(finding.conflictURL.deletingLastPathComponent().path)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("group: \(finding.groupName)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()

            HStack(spacing: 8) {
                if finding.classification == .needsReview || finding.classification == .mainMissing {
                    Button("Compare…") { compare(finding) }
                        .controlSize(.small)
                }
                Button("Open") { open(finding.conflictURL) }
                    .controlSize(.small)
                if finding.classification == .identicalToMain || finding.classification == .subsetOfMain {
                    Button("Discard") { resolve(finding) }
                        .controlSize(.small)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func classificationBadge(_ c: ConflictFinding.Classification) -> some View {
        let (label, color): (String, Color) = {
            switch c {
            case .identicalToMain: return ("Identical", .green)
            case .subsetOfMain: return ("Subset", .green)
            case .mainMissing: return ("Main missing", .yellow)
            case .needsReview: return ("Needs review", .orange)
            }
        }()
        return Text(label)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.18))
            .foregroundStyle(color)
            .clipShape(Capsule())
    }

    // MARK: - Actions

    private func runScan() {
        isScanning = true
        statusMessage = nil
        Task {
            // Heavy work runs off the actor; coordinator method is non-isolated read of config.
            let results = coordinator.scanAllGroupsForConflicts()
            await MainActor.run {
                findings = results
                isScanning = false
            }
        }
    }

    private func resolve(_ finding: ConflictFinding) {
        do {
            try ConflictScanner.resolveTrivial(finding)
            findings.removeAll { $0.id == finding.id }
            statusMessage = "Discarded \(finding.conflictURL.lastPathComponent) (moved to in-app trash)."
        } catch {
            statusMessage = "Failed to discard: \(error.localizedDescription)"
        }
    }

    private func resolveAllTrivial() {
        var resolved = 0
        var failures = 0
        for finding in findings where finding.classification == .identicalToMain || finding.classification == .subsetOfMain {
            do {
                try ConflictScanner.resolveTrivial(finding)
                resolved += 1
            } catch {
                failures += 1
            }
        }
        runScan()
        statusMessage = "Discarded \(resolved) conflict file\(resolved == 1 ? "" : "s")"
            + (failures > 0 ? " (\(failures) failed)" : "")
            + ". Originals are in the in-app trash."
    }

    private func open(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    // Open a side-by-side diff between the conflict file (this peer's pre-conflict version)
    // and another peer's current main file (the winner that overwrote this peer). Labels show
    // the parent repo name so the panes are visibly tied to the source repos.
    private func compare(_ finding: ConflictFinding) {
        guard let group = coordinator.config.groups.first(where: { $0.id == finding.groupId }) else {
            statusMessage = "Group not found."
            return
        }
        let otherPeer = group.peerURLs.first { $0 != finding.peer }
        let rightURL: URL
        let rightLabel: String
        if let otherPeer {
            let rel = relativePath(of: finding.mainURL, from: finding.peer)
            let candidate = otherPeer.appendingPathComponent(rel)
            if FileManager.default.fileExists(atPath: candidate.path) {
                rightURL = candidate
                rightLabel = "\(repoLabel(otherPeer)) (current)"
            } else {
                rightURL = finding.mainURL
                rightLabel = "\(repoLabel(finding.peer)) main (current)"
            }
        } else {
            rightURL = finding.mainURL
            rightLabel = "\(repoLabel(finding.peer)) main (current)"
        }
        let leftLabel = "\(repoLabel(finding.peer)) (pre-conflict)"
        do {
            try DiffToolLauncher.compare(
                left: finding.conflictURL,
                right: rightURL,
                leftLabel: leftLabel,
                rightLabel: rightLabel
            )
            statusMessage = "Opened in diff tool. Edit the main file directly, then return here to discard the conflict copy."
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func repoLabel(_ peer: URL) -> String {
        // For /Users/james/Repos/starboard/.claude → "starboard/.claude" so the user sees
        // both the repo (starboard) and which subfolder is being synced.
        let parent = peer.deletingLastPathComponent().lastPathComponent
        let leaf = peer.lastPathComponent
        return parent.isEmpty || parent == "/" ? leaf : "\(parent)/\(leaf)"
    }

    private func relativePath(of url: URL, from root: URL) -> String {
        let rootPath = root.canonicalPath
        let urlPath = url.canonicalPath
        if urlPath.hasPrefix(rootPath + "/") {
            return String(urlPath.dropFirst(rootPath.count + 1))
        }
        return url.lastPathComponent
    }

    private var trivialCount: Int {
        findings.filter { $0.classification == .identicalToMain || $0.classification == .subsetOfMain }.count
    }
    private var needsReviewCount: Int {
        findings.filter { $0.classification == .needsReview }.count
    }
    private var mainMissingCount: Int {
        findings.filter { $0.classification == .mainMissing }.count
    }
}
