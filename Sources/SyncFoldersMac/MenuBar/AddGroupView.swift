import SwiftUI
import AppKit

struct AddGroupView: View {
    let coordinator: EngineCoordinator
    let onClose: () -> Void

    @State private var name: String = ""
    @State private var paths: [URL] = []
    @State private var siblingSuggestions: [URL] = []
    @State private var errorMessage: String?
    @State private var isSaving: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add sync group")
                .font(.title3.weight(.semibold))

            TextField("Group name (e.g. knowledge-graph)", text: $name)
                .textFieldStyle(.roundedBorder)

            VStack(alignment: .leading, spacing: 6) {
                Text("Folders to keep in sync")
                    .font(.subheadline.weight(.medium))
                Text("Drag folders from Finder, or click + to pick one. Hidden folders like .claude are visible.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                pathList

                HStack {
                    Button {
                        addOneFolder()
                    } label: {
                        Label("Add folder…", systemImage: "plus")
                    }
                    Spacer()
                }
            }

            if !siblingSuggestions.isEmpty {
                suggestionBox
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            Spacer(minLength: 0)

            HStack {
                if isSaving {
                    ProgressView().controlSize(.small)
                    Text("Creating group and running initial sync…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel", role: .cancel) { onClose() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(isSaving)
                Button("Create") { create() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canCreate || isSaving)
            }
        }
        .padding(18)
        .frame(minWidth: 520, minHeight: 420)
    }

    private var canCreate: Bool {
        paths.count >= 2 && !name.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private var canonicalPathSet: Set<String> {
        Set(paths.map(\.path))
    }

    private var pathList: some View {
        ZStack(alignment: .center) {
            RoundedRectangle(cornerRadius: 6)
                .stroke(Color(nsColor: .separatorColor))
                .background(Color(nsColor: .textBackgroundColor).clipShape(RoundedRectangle(cornerRadius: 6)))

            if paths.isEmpty {
                Text("No folders yet — drag here or use the + button below")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(paths, id: \.self) { url in
                            HStack(spacing: 8) {
                                Image(systemName: "folder")
                                    .foregroundStyle(.secondary)
                                Text(url.path)
                                    .font(.system(.caption, design: .monospaced))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                                Button {
                                    paths.removeAll { $0 == url }
                                    refreshSiblings()
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.borderless)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            Divider()
                        }
                    }
                }
            }
        }
        .frame(minHeight: 140)
        .dropDestination(for: URL.self) { urls, _ in
            for url in urls { addPath(url) }
            return true
        }
    }

    private var suggestionBox: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "wand.and.stars")
                Text("Found the same subpath in sibling folders:")
                    .font(.caption.weight(.semibold))
                Spacer()
                if siblingSuggestions.count > 1 {
                    Button("Add all") {
                        paths.append(contentsOf: siblingSuggestions)
                        siblingSuggestions = []
                    }
                    .controlSize(.small)
                }
            }
            ForEach(siblingSuggestions, id: \.self) { sib in
                HStack {
                    Text(sib.path)
                        .font(.system(.caption, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("Add") {
                        paths.append(sib)
                        siblingSuggestions.removeAll { $0 == sib }
                    }
                    .controlSize(.small)
                }
            }
        }
        .padding(10)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func addOneFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.treatsFilePackagesAsDirectories = true
        panel.prompt = "Add"
        panel.message = "Pick a folder to sync. You can add more after."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        addPath(url)
    }

    private func addPath(_ url: URL) {
        let canonical = URL(fileURLWithPath: url.canonicalPath)
        guard !paths.contains(canonical) else { return }
        paths.append(canonical)
        if name.trimmingCharacters(in: .whitespaces).isEmpty {
            name = canonical.lastPathComponent
        }
        refreshSiblings()
    }

    private func refreshSiblings() {
        guard paths.count == 1 else {
            siblingSuggestions = []
            return
        }
        siblingSuggestions = SiblingFinder.find(for: paths[0])
            .filter { !paths.contains($0) }
    }

    private func create() {
        guard !isSaving else { return }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let proposed = canonicalPathSet
        if let dup = coordinator.config.groups.first(where: { Set($0.peerPaths) == proposed }) {
            errorMessage = "A group with these exact folders already exists: '\(dup.name)'."
            return
        }
        errorMessage = nil
        isSaving = true
        let group = SyncGroup(name: trimmed, peers: paths)
        Task {
            do {
                try await coordinator.addGroup(group)
                onClose()
            } catch {
                errorMessage = "Failed to create group: \(error.localizedDescription)"
                isSaving = false
            }
        }
    }
}
