import SwiftUI
import TeleDriveCore
import UniformTypeIdentifiers

struct FileBrowserView: View {
    @EnvironmentObject private var model: AppModel
    @FocusState private var isSearchFocused: Bool
    @State private var isDropTargeted = false

    // Modal state for folders & files
    @State private var isShowingNewFolderSheet = false
    @State private var newFolderName = ""

    @State private var folderToRename: VirtualFolder?
    @State private var renameFolderText = ""

    @State private var fileToRename: DriveFile?
    @State private var renameFileText = ""

    @State private var filesToMove: [DriveFile] = []
    @State private var isShowingMoveSheet = false

    @State private var filesToDelete: [DriveFile] = []
    @State private var isShowingDeleteConfirmation = false

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                headerBar

                if model.isConnected && model.selectedSection == .allFiles {
                    breadcrumbAndControlsBar
                } else if model.isConnected {
                    filterControlsBar
                }

                if let errorBanner = model.errorBanner {
                    errorStrip(errorBanner)
                }

                if !model.selectedFiles.isEmpty {
                    bulkActionBar
                }

                if !model.folderUploadBatches.filter({ !$0.isFinished || $0.hasFailures }).isEmpty {
                    folderUploadBatchesStrip
                }

                if !model.activeUploads.isEmpty || !model.activeDownloads.isEmpty {
                    activeTransfersStrip
                }

                if !model.failedUploads.isEmpty {
                    failedUploadsStrip
                }

                mainContent
            }
            .background(Color(nsColor: .windowBackgroundColor))

            if model.isShowingInspector, let inspected = model.inspectedFile {
                Divider()
                FileInspectorView(
                    file: inspected,
                    onRename: { beginRenameFile($0) },
                    onMove: { beginMoveFiles($0) },
                    onDelete: { beginDeleteFiles($0) }
                )
            }
        }
        .overlay {
            if isDropTargeted && model.isConnected {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                    .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                    .padding(16)
                    .overlay {
                        VStack(spacing: 8) {
                            Image(systemName: "arrow.up.doc.fill")
                                .font(.system(size: 32))
                                .foregroundStyle(Color.accentColor)
                            Text("Drop files to upload to \(model.storageDestination?.title ?? "Saved Messages")")
                                .font(.headline)
                        }
                    }
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleExternalFileDrop(providers: providers)
        }
        // Native Quick Look Spacebar shortcut & focus triggers
        .background {
            Button("") { model.previewSelectedFiles() }
                .keyboardShortcut(.space, modifiers: [])
                .hidden()
        }
        .onChange(of: model.focusSearchToken) { _, _ in
            isSearchFocused = true
        }
        .onChange(of: model.requestNewFolderToken) { _, _ in
            newFolderName = ""
            isShowingNewFolderSheet = true
        }
        .sheet(isPresented: $isShowingNewFolderSheet) {
            namePromptSheet(
                title: "New Virtual Folder",
                subtitle: "Organize Telegram files locally inside \(model.storageDestination?.title ?? "Saved Messages").",
                placeholder: "Folder name",
                text: $newFolderName,
                confirmLabel: "Create"
            ) {
                model.createFolder(name: newFolderName)
                isShowingNewFolderSheet = false
            }
        }
        .sheet(item: $folderToRename) { folder in
            namePromptSheet(
                title: "Rename Folder",
                subtitle: "Update the virtual folder name in local metadata.",
                placeholder: "Folder name",
                text: $renameFolderText,
                confirmLabel: "Rename"
            ) {
                model.renameFolder(folder, newName: renameFolderText)
                folderToRename = nil
            }
        }
        .sheet(item: $fileToRename) { file in
            namePromptSheet(
                title: "Rename Local Display Name",
                subtitle: "Changes the display name in TeleDrive only. Telegram's remote document filename (\(file.name)) remains unchanged.",
                placeholder: file.name,
                text: $renameFileText,
                confirmLabel: "Save"
            ) {
                model.renameFileLocally(file, newDisplayName: renameFileText)
                fileToRename = nil
            }
        }
        .sheet(isPresented: $isShowingMoveSheet) {
            moveFilesSheet
        }
        .confirmationDialog(
            "Delete \(filesToDelete.count) file(s) from Telegram?",
            isPresented: $isShowingDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("Delete Permanently from Telegram", role: .destructive) {
                let targets = filesToDelete
                filesToDelete = []
                Task { await model.deleteRemoteFiles(targets, confirmed: true) }
            }
            Button("Cancel", role: .cancel) { filesToDelete = [] }
        } message: {
            Text("This deletes the message(s) from Telegram as well as TeleDrive's local index. This cannot be undone.")
        }
    }

    // MARK: - Header & Controls

    private var headerBar: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(model.selectedSection.rawValue)
                        .font(.title.bold())
                    if model.isSyncing {
                        ProgressView().controlSize(.small)
                    }
                }
                Text(model.statusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Picker("Scope", selection: $model.searchScopeMode) {
                ForEach(SearchScopeMode.allCases) { scope in
                    Text(scope.rawValue).tag(scope)
                }
            }
            .pickerStyle(.menu)
            .frame(width: 125)

            TextField("Search name, extension, type…", text: $model.searchText)
                .textFieldStyle(.roundedBorder)
                .focused($isSearchFocused)
                .frame(width: 210)
                .accessibilityLabel("Search files")
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }

    private var breadcrumbAndControlsBar: some View {
        HStack(spacing: 10) {
            // Breadcrumbs
            HStack(spacing: 4) {
                Button {
                    model.openFolder(nil)
                } label: {
                    Label(model.storageDestination?.title ?? "Saved Messages", systemImage: "house")
                        .font(.caption.weight(model.currentFolderID == nil ? .semibold : .regular))
                }
                .buttonStyle(.plain)
                .onDrop(of: [.text], isTargeted: nil) { providers in
                    handleInternalFileDrop(providers: providers, targetFolderID: nil)
                }

                ForEach(model.breadcrumbs) { crumb in
                    Image(systemName: "chevron.right")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    Button {
                        model.openFolder(crumb.id)
                    } label: {
                        Text(crumb.name)
                            .font(.caption.weight(model.currentFolderID == crumb.id ? .semibold : .regular))
                    }
                    .buttonStyle(.plain)
                    .onDrop(of: [.text], isTargeted: nil) { providers in
                        handleInternalFileDrop(providers: providers, targetFolderID: crumb.id)
                    }
                }
            }

            Spacer()

            Button {
                model.presentUploadFolderPanel()
            } label: {
                Label("Upload Folder…", systemImage: "folder.badge.arrow.up")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Upload an entire folder preserving hierarchy (⌘⇧U)")

            Button {
                newFolderName = ""
                isShowingNewFolderSheet = true
            } label: {
                Label("New Folder", systemImage: "folder.badge.plus")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            sortAndFilterPickers
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 10)
    }

    private var filterControlsBar: some View {
        HStack {
            Spacer()
            sortAndFilterPickers
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 10)
    }

    private var sortAndFilterPickers: some View {
        HStack(spacing: 8) {
            Picker("Type", selection: $model.typeFilter) {
                Text("All Types").tag(FileTypeCategory?.none)
                ForEach(FileTypeCategory.allCases) { category in
                    Text(category.rawValue).tag(FileTypeCategory?.some(category))
                }
            }
            .pickerStyle(.menu)
            .controlSize(.small)
            .frame(width: 110)

            Picker("Sort", selection: $model.sortOption) {
                ForEach(FileSortOption.allCases) { option in
                    Text(option.rawValue).tag(option)
                }
            }
            .pickerStyle(.menu)
            .controlSize(.small)
            .frame(width: 155)

            Picker("View", selection: $model.viewMode) {
                ForEach(BrowserViewMode.allCases) { mode in
                    Image(systemName: mode.icon).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .controlSize(.small)
            .frame(width: 68)
        }
    }

    private var bulkActionBar: some View {
        HStack(spacing: 10) {
            Text("\(model.selectedFiles.count) selected")
                .font(.caption.weight(.semibold))
            Spacer()
            Button {
                model.previewSelectedFiles()
            } label: {
                Label("Quick Look", systemImage: "eye")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button {
                beginMoveFiles(model.selectedFiles)
            } label: {
                Label("Move…", systemImage: "folder")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button(role: .destructive) {
                beginDeleteFiles(model.selectedFiles)
            } label: {
                Label("Delete…", systemImage: "trash")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button("Clear") {
                model.selectedFileIDs.removeAll()
            }
            .buttonStyle(.plain)
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }

    // MARK: - Main Content (Grid & List)

    @ViewBuilder
    private var mainContent: some View {
        if !model.isConnected {
            ContentUnavailableView {
                Label("Connect Telegram", systemImage: "paperplane")
            } description: {
                Text("Sign in with your Telegram account to use Saved Messages and private channels as your macOS cloud storage.")
            } actions: {
                Button("Connect Telegram") { model.connect() }
                    .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.visibleFiles.isEmpty && model.visibleFolders.isEmpty {
            ContentUnavailableView {
                Label(model.searchText.isEmpty ? "No files here" : "No matching files", systemImage: "folder")
            } description: {
                Text(
                    model.searchText.isEmpty
                        ? "Drag and drop files here, create a virtual folder, or click Upload."
                        : "Try broadening your search scope or clearing filters."
                )
            } actions: {
                if model.searchText.isEmpty {
                    HStack {
                        Button("Upload Files…") { model.presentUploadPanel() }
                            .buttonStyle(.borderedProminent)
                        Button("Sync from Telegram") {
                            Task { await model.refreshFiles(fullReconcile: true) }
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.viewMode == .grid {
            gridView
        } else {
            listView
        }
    }

    private var gridView: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 190), spacing: 14)], spacing: 14) {
                ForEach(model.visibleFolders) { folder in
                    folderGridCard(folder)
                }
                ForEach(model.visibleFiles) { file in
                    fileGridCard(file)
                }
            }
            .padding(20)
        }
    }

    private func folderGridCard(_ folder: VirtualFolder) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "folder.fill")
                .font(.system(size: 42))
                .foregroundStyle(Color.accentColor)
                .frame(height: 64)
            Text(folder.name)
                .font(.callout.weight(.medium))
                .lineLimit(2)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 120)
        .padding(10)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .onTapGesture(count: 2) { model.openFolder(folder.id) }
        .onTapGesture(count: 1) { model.openFolder(folder.id) }
        .onDrop(of: [.text], isTargeted: nil) { providers in
            handleInternalFileDrop(providers: providers, targetFolderID: folder.id)
        }
        .contextMenu { folderContextMenu(folder) }
    }

    private func fileGridCard(_ file: DriveFile) -> some View {
        let isSelected = model.selectedFileIDs.contains(file.id)
        return VStack(spacing: 8) {
            FileThumbnailView(
                file: file,
                cachedURL: model.previewCache.existingCachedURL(for: file),
                size: 64
            )
            Text(file.effectiveName)
                .font(.callout.weight(.medium))
                .lineLimit(2)
                .multilineTextAlignment(.center)
            HStack(spacing: 4) {
                Text(file.formattedSize)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if file.isDuplicate {
                    Image(systemName: "doc.on.doc.fill")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 132)
        .padding(10)
        .background(
            isSelected ? Color.accentColor.opacity(0.15) : Color(nsColor: .controlBackgroundColor),
            in: RoundedRectangle(cornerRadius: 10)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 1.5)
        }
        .contentShape(Rectangle())
        .highPriorityGesture(
            TapGesture(count: 2).onEnded {
                model.selectedFileIDs = [file.id]
                model.previewFile(file)
            }
        )
        .onTapGesture(count: 1) {
            if NSEvent.modifierFlags.contains(.command) {
                if isSelected {
                    model.selectedFileIDs.remove(file.id)
                } else {
                    model.selectedFileIDs.insert(file.id)
                }
            } else {
                model.selectedFileIDs = [file.id]
            }
        }
        .onDrag {
            NSItemProvider(object: String(file.telegramMessageID) as NSString)
        }
        .contextMenu { fileContextMenu(file) }
    }

    private var listView: some View {
        VStack(spacing: 0) {
            if !model.visibleFolders.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(model.visibleFolders) { folder in
                            Button {
                                model.openFolder(folder.id)
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "folder.fill").foregroundStyle(Color.accentColor)
                                    Text(folder.name).font(.callout)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                            .onDrop(of: [.text], isTargeted: nil) { providers in
                                handleInternalFileDrop(providers: providers, targetFolderID: folder.id)
                            }
                            .contextMenu { folderContextMenu(folder) }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
                }
            }

            Table(model.visibleFiles, selection: $model.selectedFileIDs) {
                TableColumn("Name") { file in
                    HStack(spacing: 8) {
                        Image(systemName: file.symbol)
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 18)
                        Text(file.effectiveName)
                            .lineLimit(1)
                        if file.isDuplicate {
                            Text("Duplicate")
                                .font(.caption2)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.orange.opacity(0.15), in: Capsule())
                                .foregroundStyle(.orange)
                        }
                    }
                    .onDrag {
                        NSItemProvider(object: String(file.telegramMessageID) as NSString)
                    }
                }

                TableColumn("Type") { file in
                    Text(file.fileCategory.rawValue)
                        .foregroundStyle(.secondary)
                }
                .width(90)

                TableColumn("Size") { file in
                    Text(file.formattedSize)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .width(92)

                TableColumn("Modified") { file in
                    Text(file.modifiedAt.formatted(date: .abbreviated, time: .shortened))
                        .foregroundStyle(.secondary)
                }
                .width(155)

                TableColumn("Actions") { file in
                    HStack(spacing: 6) {
                        Button { model.previewFile(file) } label: {
                            Image(systemName: "eye")
                        }
                        .buttonStyle(.borderless)
                        .help("Quick Look (Space)")

                        Button { model.downloadToDownloadsFolder(file) } label: {
                            Image(systemName: "arrow.down.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("Download to ~/Downloads")

                        Button { model.presentSaveAsPanel(for: file) } label: {
                            Image(systemName: "square.and.arrow.down")
                        }
                        .buttonStyle(.borderless)
                        .help("Save As…")
                    }
                }
                .width(92)
            }
            .contextMenu(forSelectionType: DriveFile.ID.self) { selectedIDs in
                let matched = model.visibleFiles.filter { selectedIDs.contains($0.id) }
                if let primary = matched.first {
                    fileContextMenu(primary, overrideTargets: matched)
                }
            } primaryAction: { selectedIDs in
                if let firstID = selectedIDs.first,
                   let file = model.visibleFiles.first(where: { $0.id == firstID }) {
                    model.selectedFileIDs = selectedIDs
                    model.previewFile(file)
                }
            }
            .padding(.horizontal, 14)
        }
    }

    // MARK: - Context Menus

    @ViewBuilder
    private func folderContextMenu(_ folder: VirtualFolder) -> some View {
        Button("Open") { model.openFolder(folder.id) }
        Button(model.isPinnedFolder(folder) ? "Unpin Folder" : "Pin Folder to Sidebar") {
            model.togglePinFolder(folder)
        }
        Button("Rename Folder…") {
            renameFolderText = folder.name
            folderToRename = folder
        }
        Divider()
        Button("Delete Folder", role: .destructive) {
            model.deleteFolder(folder)
        }
    }

    @ViewBuilder
    private func fileContextMenu(_ file: DriveFile, overrideTargets: [DriveFile]? = nil) -> some View {
        let targets: [DriveFile] = {
            if let overrideTargets, !overrideTargets.isEmpty {
                return overrideTargets
            }
            return model.selectedFileIDs.contains(file.id) && model.selectedFiles.count > 1
                ? model.selectedFiles
                : [file]
        }()

        Button("Preview / Quick Look") { model.previewFile(file) }
        Button(model.isFavorite(file) ? "Remove from Favorites" : "Add to Favorites") {
            model.toggleFavorite(file)
        }
        Button("Download to Downloads") { model.downloadToDownloadsFolder(file) }
        Button("Save As…") { model.presentSaveAsPanel(for: file) }
        Divider()
        Button("Rename Display Name…") { beginRenameFile(file) }
        Button(targets.count > 1 ? "Move \(targets.count) Files to Folder…" : "Move to Folder…") {
            beginMoveFiles(targets)
        }
        Button("Inspect File") {
            model.selectedFileIDs = [file.id]
            model.isShowingInspector = true
        }
        Divider()
        Button(
            targets.count > 1 ? "Delete \(targets.count) Files from Telegram…" : "Delete from Telegram…",
            role: .destructive
        ) {
            beginDeleteFiles(targets)
        }
    }

    // MARK: - Strips & Sheets

    private var folderUploadBatchesStrip: some View {
        VStack(spacing: 6) {
            ForEach(model.folderUploadBatches.filter { !$0.isFinished || $0.hasFailures }) { batch in
                HStack(spacing: 10) {
                    Image(systemName: batch.hasFailures ? "exclamationmark.folder.fill" : "folder.fill.badge.plus")
                        .foregroundStyle(batch.hasFailures ? .orange : Color.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Folder Upload: \(batch.title)")
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                        Text("\(batch.completedFiles)/\(batch.totalFiles) completed\(batch.failedFiles > 0 ? " • \(batch.failedFiles) failed" : "")")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    ProgressView(value: batch.progress)
                        .frame(width: 140)
                    Text("\(Int(batch.progress * 100))%")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Spacer()
                    if batch.hasFailures {
                        Button("Retry Failed") {
                            model.retryFailedInFolderUpload(batchID: batch.batchID)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                    if !batch.isFinished {
                        Button("Cancel Folder Upload") {
                            model.cancelFolderUpload(batchID: batch.batchID)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(TeleDriveTheme.Colors.surface, in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }

    private func errorStrip(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
            Text(message).font(.caption).lineLimit(2)
            Spacer()
            Button { model.errorBanner = nil } label: {
                Image(systemName: "xmark").font(.caption)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }

    private var activeTransfersStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(model.activeUploads.prefix(2)) { task in
                HStack(spacing: 10) {
                    Image(systemName: "arrow.up.circle.fill").foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(task.fileName).font(.caption.weight(.medium)).lineLimit(1)
                            Spacer()
                            Text("\(Int(task.progress * 100))%").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        ProgressView(value: task.progress)
                    }
                    Button { model.cancelUpload(task) } label: {
                        Image(systemName: "xmark.circle").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            ForEach(model.activeDownloads.prefix(2)) { task in
                HStack(spacing: 10) {
                    Image(systemName: "arrow.down.circle.fill").foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(task.fileName).font(.caption.weight(.medium)).lineLimit(1)
                            Spacer()
                            Text("\(Int(task.progress * 100))%").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        ProgressView(value: task.progress)
                    }
                    Button { model.cancelDownload(task) } label: {
                        Image(systemName: "xmark.circle").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }

    private var failedUploadsStrip: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.up.circle.badge.exclamationmark").foregroundStyle(.orange)
            Text("\(model.failedUploads.count) upload(s) failed.").font(.caption.weight(.medium))
            Spacer()
            Button("View & Retry") { model.selectedSection = .transfers }
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }

    private func namePromptSheet(
        title: String,
        subtitle: String,
        placeholder: String,
        text: Binding<String>,
        confirmLabel: String,
        onConfirm: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.headline)
            Text(subtitle).font(.caption).foregroundStyle(.secondary)
            TextField(placeholder, text: text)
                .textFieldStyle(.roundedBorder)
                .onSubmit(onConfirm)
            HStack {
                Spacer()
                Button("Cancel") {
                    isShowingNewFolderSheet = false
                    folderToRename = nil
                    fileToRename = nil
                }
                .buttonStyle(.bordered)
                Button(confirmLabel, action: onConfirm)
                    .buttonStyle(.borderedProminent)
                    .disabled(text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 380)
    }

    private var moveFilesSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Move \(filesToMove.count) file(s)").font(.headline)
            Text("Choose a destination virtual folder in \(model.storageDestination?.title ?? "Saved Messages").")
                .font(.caption)
                .foregroundStyle(.secondary)

            List {
                Button {
                    model.moveFiles(filesToMove, toFolderID: nil)
                    isShowingMoveSheet = false
                } label: {
                    Label("Root (\(model.storageDestination?.title ?? "Saved Messages"))", systemImage: "house")
                }
                .buttonStyle(.plain)

                ForEach(model.allFoldersInDestination) { folder in
                    Button {
                        model.moveFiles(filesToMove, toFolderID: folder.id)
                        isShowingMoveSheet = false
                    } label: {
                        Label(folder.name, systemImage: "folder")
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(height: 220)

            HStack {
                Spacer()
                Button("Cancel") { isShowingMoveSheet = false }
                    .buttonStyle(.bordered)
            }
        }
        .padding(20)
        .frame(width: 380)
    }

    // MARK: - Helpers

    private func beginRenameFile(_ file: DriveFile) {
        renameFileText = file.effectiveName
        fileToRename = file
    }

    private func beginMoveFiles(_ targets: [DriveFile]) {
        filesToMove = targets
        isShowingMoveSheet = true
    }

    private func beginDeleteFiles(_ targets: [DriveFile]) {
        filesToDelete = targets
        isShowingDeleteConfirmation = true
    }

    private func handleExternalFileDrop(providers: [NSItemProvider]) -> Bool {
        guard model.isConnected else { return false }
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty else { return false }

        Task { @MainActor in
            var urls: [URL] = []
            for provider in fileProviders {
                if let url = await loadFileURL(from: provider) {
                    urls.append(url)
                }
            }
            if !urls.isEmpty {
                model.enqueueUploads(urls)
            }
        }
        return true
    }

    private func handleInternalFileDrop(providers: [NSItemProvider], targetFolderID: UUID?) -> Bool {
        guard let provider = providers.first else { return false }
        provider.loadObject(ofClass: NSString.self) { item, _ in
            guard let str = item as? String, let msgID = Int64(str) else { return }
            Task { @MainActor in
                if let file = model.files.first(where: { $0.telegramMessageID == msgID }) {
                    model.moveFiles([file], toFolderID: targetFolderID)
                }
            }
        }
        return true
    }

    private func loadFileURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    continuation.resume(returning: url)
                } else if let url = item as? URL {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}
