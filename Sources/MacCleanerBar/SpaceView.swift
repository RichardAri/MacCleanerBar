import AppKit
import Foundation

/// Document view of the list. It is flipped, so the rows start at the top.
final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// Fourth tab: free disk space. Every group is a choice, and nothing is
/// deleted until the user presses the button.
final class SpaceViewController: NSViewController {
    private let summaryLabel = NSTextField(labelWithString: t("Leyendo disco…"))
    private let statusLabel = NSTextField(labelWithString: "")
    private let listStack = NSStackView()
    private let freeButton = NSButton(title: t("Liberar espacio"), target: nil, action: nil)
    private let spinner = NSProgressIndicator()
    /// Puts back what the last cleanup moved to the Trash.
    private let restoreButton = NSButton(title: t("Restaurar"), target: nil, action: nil)
    /// True while this tab keeps the panel open.
    private var busyHeld = false

    private var items: [SpaceItem] = []
    private var selected = Set<String>()
    /// Groups whose size is still being read.
    private var pending = Set<String>()
    private var isCleaning = false

    /// The user's own files of more than 100 MB.
    private var largeFiles: [LargeFile] = []
    private var selectedFiles = Set<String>()
    private var isScanningFiles = false

    /// The heavy folders directly inside the home folder.
    private var heavyFolders: [HeavyFolder] = []
    /// The marked folders, by path, with the size they showed.
    private var selectedFolders: [String: HeavyFolder] = [:]
    private var isScanningFolders = false

    /// The folders the user opened, from the home folder down.
    private var browseStack: [URL] = []
    /// What the open folder holds, heaviest first.
    private var browseItems: [HeavyFolder] = []
    private var isScanningBrowse = false

    private var isMeasuring: Bool { !pending.isEmpty }
    private var isRestoring = false

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 540))

        let title = NSTextField(labelWithString: t("Liberar espacio"))
        title.font = .systemFont(ofSize: 15, weight: .bold)

        let refreshButton = ClosureButton(symbol: "arrow.clockwise", tooltip: t("Volver a medir")) { [weak self] in
            self?.refresh(force: true)
        }

        let header = NSStackView(views: [title, NSView(), refreshButton])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 6

        summaryLabel.font = .systemFont(ofSize: 11)
        summaryLabel.textColor = .secondaryLabelColor
        summaryLabel.lineBreakMode = .byTruncatingTail

        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byWordWrapping
        statusLabel.maximumNumberOfLines = 2

        listStack.orientation = .vertical
        listStack.alignment = .leading
        listStack.spacing = 8
        listStack.translatesAutoresizingMaskIntoConstraints = false
        listStack.edgeInsets = NSEdgeInsets(top: 6, left: 6, bottom: 6, right: 6)

        let document = FlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(listStack)

        let scroll = NSScrollView()
        scroll.documentView = document
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.setAccessibilityLabel(t("Elementos que liberan espacio"))

        NSLayoutConstraint.activate([
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),

            listStack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            listStack.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            listStack.topAnchor.constraint(equalTo: document.topAnchor),
            listStack.bottomAnchor.constraint(equalTo: document.bottomAnchor)
        ])

        freeButton.target = self
        freeButton.action = #selector(freeSpace)
        freeButton.bezelStyle = .rounded
        freeButton.keyEquivalent = "\r"
        freeButton.isEnabled = false

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false

        restoreButton.target = self
        restoreButton.action = #selector(restoreLast)
        restoreButton.bezelStyle = .inline
        restoreButton.isBordered = false
        restoreButton.font = .systemFont(ofSize: 11, weight: .medium)
        restoreButton.toolTip = t("Devuelve a su lugar lo que se movió a la Papelera.")
        restoreButton.isHidden = true

        let footer = NSStackView(views: [freeButton, restoreButton, spinner, statusLabel])
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.spacing = 8

        let stack = NSStackView(views: [header, summaryLabel, scroll, footer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -10),

            header.widthAnchor.constraint(equalTo: stack.widthAnchor),
            summaryLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 360),
            footer.widthAnchor.constraint(equalTo: stack.widthAnchor),
            statusLabel.widthAnchor.constraint(lessThanOrEqualTo: footer.widthAnchor, constant: -140)
        ])

        view = root
        rebuild()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        if items.isEmpty { refresh() }
    }

    // MARK: - Measuring

    /// Shows the list at once and fills each size as it arrives, so a big
    /// folder never freezes the panel. `force` throws the saved scans away
    /// and reads the home folder again.
    func refresh(force: Bool = false) {
        guard !isMeasuring, !isCleaning else { return }
        if force { SpaceScanCache.clear() }
        // Every refresh rebuilds the list, so the folder the user left is gone.
        resetBrowsing()
        holdBusy()
        updateRestoreButton()
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let fresh = SpacePlanner.items(home: home)
        items = fresh
        pending = Set(fresh.map { $0.id })
        let ids = Set(fresh.map { $0.id })
        selected = selected.intersection(ids)
        if selected.isEmpty {
            selected = Set(fresh.filter { $0.defaultSelected }.map { $0.id })
        }
        spinner.startAnimation(nil)
        updateSummary(SpacePlanner.diskSpace())
        rebuild()

        for item in fresh {
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let measured = SpacePlanner.measure(item, home: home)
                DispatchQueue.main.async {
                    guard let self else { return }
                    if let index = self.items.firstIndex(where: { $0.id == item.id }) {
                        self.items[index] = measured
                    }
                    self.pending.remove(item.id)
                    if self.pending.isEmpty {
                        self.spinner.stopAnimation(nil)
                        self.updateSummary(SpacePlanner.diskSpace())
                    }
                    self.rebuild()
                    self.releaseBusy()
                }
            }
        }

        // Files and folders are independent, so they are read at the same
        // time and each section appears as soon as its scan ends.
        if let cached = SpaceScanCache.largeFiles() {
            largeFiles = cached
            isScanningFiles = false
            selectedFiles = selectedFiles.intersection(Set(cached.map { $0.url.path }))
        } else if !isScanningFiles {
            isScanningFiles = true
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let files = LargeFileScanner.scan(home: home)
                DispatchQueue.main.async {
                    guard let self else { return }
                    SpaceScanCache.store(largeFiles: files)
                    self.isScanningFiles = false
                    self.largeFiles = files
                    self.selectedFiles = self.selectedFiles.intersection(Set(files.map { $0.url.path }))
                    self.rebuild()
                    self.releaseBusy()
                }
            }
        }

        if let cached = SpaceScanCache.heavyFolders() {
            heavyFolders = cached
            isScanningFolders = false
            pruneSelectedFolders()
        } else if !isScanningFolders {
            isScanningFolders = true
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let folders = HeavyFolderScanner.scan(home: home)
                DispatchQueue.main.async {
                    guard let self else { return }
                    SpaceScanCache.store(heavyFolders: folders)
                    self.isScanningFolders = false
                    self.heavyFolders = folders
                    self.pruneSelectedFolders()
                    self.rebuild()
                    self.releaseBusy()
                }
            }
        }
    }

    /// Keeps the panel open while a scan runs, so a click outside does not cut it.
    private func holdBusy() {
        guard !busyHeld else { return }
        busyHeld = true
        PanelBusy.begin()
    }

    private func releaseBusy() {
        guard busyHeld, pending.isEmpty, !isScanningFiles, !isScanningFolders,
              !isScanningBrowse, !isCleaning else { return }
        busyHeld = false
        PanelBusy.end()
    }

    /// Shows the restore button only when the last cleanup left a trail.
    private func updateRestoreButton() {
        let count = TrashJournal.shared.lastBatch.count
        restoreButton.isHidden = count == 0
        restoreButton.title = count <= 1 ? t("Restaurar") : String(format: t("Restaurar (%d)"), count)
    }

    @objc private func restoreLast() {
        guard !isRestoring, TrashJournal.shared.lastBatch.count > 0 else { return }
        isRestoring = true
        restoreButton.isEnabled = false
        statusLabel.stringValue = t("Restaurando…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = TrashJournal.shared.restoreLast()
            DispatchQueue.main.async {
                guard let self else { return }
                self.isRestoring = false
                self.restoreButton.isEnabled = true
                var parts: [String] = []
                if result.restored == 1 {
                    parts.append(t("Volvió 1 elemento a su lugar."))
                } else if result.restored > 1 {
                    parts.append(String(format: t("Volvieron %d elementos a su lugar."), result.restored))
                }
                if !result.failed.isEmpty {
                    parts.append(String(format: t("No se pudieron restaurar %d."), result.failed.count))
                }
                if parts.isEmpty {
                    parts.append(t("No había nada que restaurar."))
                }
                self.statusLabel.stringValue = parts.joined(separator: " ")
                self.updateRestoreButton()
                // The files are back, so the saved scan is old.
                SpaceScanCache.clear()
                self.refresh()
            }
        }
    }

    private func updateSummary(_ disk: (free: UInt64, total: UInt64)) {
        let used = disk.total > 0 ? Double(disk.total - disk.free) / Double(disk.total) * 100 : 0
        summaryLabel.stringValue = String(
            format: t("Libre %@ de %@ · %d %% usado"),
            StartupItem.formatBytes(disk.free),
            StartupItem.formatBytes(disk.total),
            Int(used.rounded())
        )
        updateButton()
    }

    // MARK: - List

    private func rebuild() {
        for view in listStack.arrangedSubviews {
            listStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        guard !items.isEmpty else {
            let empty = NSTextField(labelWithString: t("Leyendo…"))
            empty.font = .systemFont(ofSize: 11)
            empty.textColor = .secondaryLabelColor
            listStack.addArrangedSubview(empty)
            return
        }

        for (index, item) in items.enumerated() {
            var title = item.title
            if pending.contains(item.id) {
                title += " · …"
            } else if item.size > 0 {
                title += " · " + StartupItem.formatBytes(item.size)
            }
            let check = NSButton(checkboxWithTitle: title, target: self, action: #selector(toggleItem(_:)))
            check.tag = index
            check.state = selected.contains(item.id) ? .on : .off
            check.font = .systemFont(ofSize: 11, weight: .medium)
            check.lineBreakMode = .byTruncatingMiddle

            let detail = NSTextField(labelWithString: item.detail)
            detail.font = .systemFont(ofSize: 10)
            detail.textColor = .secondaryLabelColor
            detail.lineBreakMode = .byWordWrapping
            detail.maximumNumberOfLines = 2
            detail.preferredMaxLayoutWidth = 350

            let row = NSStackView(views: [check, detail])
            row.orientation = .vertical
            row.alignment = .leading
            row.spacing = 2
            listStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: listStack.widthAnchor, constant: -12).isActive = true
            detail.widthAnchor.constraint(equalTo: row.widthAnchor, constant: -18).isActive = true
        }

        addLargeFilesSection()
        addHeavyFoldersSection()
        updateButton()
    }

    /// The heavy folders of the home, heaviest first. Nothing is marked. A
    /// folder opens, so the user can pick a heavy item inside it.
    private func addHeavyFoldersSection() {
        let heading = NSTextField(labelWithString: heavyHeading)
        heading.font = .systemFont(ofSize: 11, weight: .semibold)
        heading.lineBreakMode = .byTruncatingTail
        heading.toolTip = heavyHeading
        listStack.addArrangedSubview(heading)

        if browseStack.isEmpty {
            addFolderNote(t("Van enteras a la Papelera. Abre una con el triángulo para elegir lo de dentro. Library y Applications no aparecen."), lines: 3)
        } else {
            let back = NSButton(title: t("‹ Volver"), target: self, action: #selector(goBack))
            back.bezelStyle = .inline
            back.isBordered = false
            back.font = .systemFont(ofSize: 11, weight: .medium)
            back.toolTip = t("Vuelve a la carpeta anterior.")
            listStack.addArrangedSubview(back)
            addFolderNote(t("Elige lo que ocupa espacio. Lo que marques va a la Papelera."), lines: 2)
        }

        if isScanningBrowse {
            let busy = NSTextField(labelWithString: t("Midiendo lo que hay dentro…"))
            busy.font = .systemFont(ofSize: 11)
            busy.textColor = .secondaryLabelColor
            listStack.addArrangedSubview(busy)
            return
        }
        if browseStack.isEmpty && isScanningFolders {
            let busy = NSTextField(labelWithString: t("Midiendo carpetas…"))
            busy.font = .systemFont(ofSize: 11)
            busy.textColor = .secondaryLabelColor
            listStack.addArrangedSubview(busy)
            return
        }

        let shown = shownFolders
        guard !shown.isEmpty else {
            let empty = NSTextField(labelWithString: browseStack.isEmpty
                ? t("No hay carpetas de más de 100 MB.")
                : t("No hay nada de más de 1 MB aquí."))
            empty.font = .systemFont(ofSize: 11)
            empty.textColor = .secondaryLabelColor
            listStack.addArrangedSubview(empty)
            return
        }

        for (index, folder) in shown.enumerated() {
            let title = "\(folder.url.lastPathComponent) · \(StartupItem.formatBytes(folder.size))"
            let check = NSButton(checkboxWithTitle: title, target: self, action: #selector(toggleFolder(_:)))
            check.tag = index
            check.state = selectedFolders[folder.url.path] != nil ? .on : .off
            check.font = .systemFont(ofSize: 11)
            check.lineBreakMode = .byTruncatingMiddle
            check.toolTip = folder.url.path

            guard folder.isFolder else {
                listStack.addArrangedSubview(check)
                check.widthAnchor.constraint(equalTo: listStack.widthAnchor, constant: -12).isActive = true
                continue
            }
            // A folder is also a door: the triangle shows what it holds.
            let open = ClosureButton(symbol: "chevron.right", tooltip: t("Ver lo que hay dentro")) { [weak self] in
                self?.openFolder(folder.url)
            }
            let row = NSStackView(views: [check, open])
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 4
            listStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: listStack.widthAnchor, constant: -12).isActive = true
            check.widthAnchor.constraint(equalTo: row.widthAnchor, constant: -22).isActive = true
            open.widthAnchor.constraint(equalToConstant: 16).isActive = true
        }

        // A pick from a folder the user left is still marked: say so, or the
        // size in the button looks wrong.
        let outside = selectedFolders.values
            .filter { pick in !shown.contains { $0.url.path == pick.url.path } }
            .sorted { $0.size > $1.size }
        if !outside.isEmpty {
            let names = outside
                .map { "\(displayPath($0.url.path))\($0.isFolder ? "/" : "") · \(StartupItem.formatBytes($0.size))" }
                .joined(separator: ", ")
            addFolderNote(String(format: t("También marcado: %@"), names), lines: 3)
        }
    }

    private func addFolderNote(_ text: String, lines: Int) {
        let note = NSTextField(labelWithString: text)
        note.font = .systemFont(ofSize: 10)
        note.textColor = .secondaryLabelColor
        note.lineBreakMode = .byWordWrapping
        note.maximumNumberOfLines = lines
        note.preferredMaxLayoutWidth = 350
        listStack.addArrangedSubview(note)
    }

    /// Where the user is: the home folder, or a folder they opened.
    private var heavyHeading: String {
        guard let open = browseStack.last else {
            return t("Carpetas pesadas de tu carpeta personal")
        }
        return String(format: t("Carpetas pesadas › %@"), displayPath(open.path))
    }

    /// The path inside the home folder, so a deep folder is easy to read.
    private func displayPath(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return path.hasPrefix(home + "/") ? String(path.dropFirst(home.count + 1)) : path
    }

    /// The folders on screen: the home ones, or the open folder's items.
    private var shownFolders: [HeavyFolder] {
        browseStack.isEmpty ? heavyFolders : browseItems
    }

    @objc private func toggleFolder(_ sender: NSButton) {
        let shown = shownFolders
        guard sender.tag >= 0, sender.tag < shown.count else { return }
        let folder = shown[sender.tag]
        if sender.state == .on {
            selectedFolders[folder.url.path] = folder
        } else {
            selectedFolders.removeValue(forKey: folder.url.path)
        }
        updateButton()
    }

    private func openFolder(_ url: URL) {
        browseStack.append(url)
        loadBrowseItems()
    }

    @objc private func goBack() {
        guard !browseStack.isEmpty else { return }
        browseStack.removeLast()
        browseItems = []
        isScanningBrowse = false
        if browseStack.isEmpty {
            releaseBusy()
            rebuild()
        } else {
            loadBrowseItems()
        }
    }

    /// Reads what the open folder holds, off the main thread.
    private func loadBrowseItems() {
        guard let open = browseStack.last else { return }
        isScanningBrowse = true
        browseItems = []
        holdBusy()
        rebuild()
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let found = HeavyFolderScanner.children(of: open)
            DispatchQueue.main.async {
                // An answer for a folder the user already closed is dropped.
                guard let self, self.browseStack.last == open else { return }
                self.isScanningBrowse = false
                self.browseItems = found
                self.rebuild()
                self.releaseBusy()
            }
        }
    }

    private func resetBrowsing() {
        browseStack = []
        browseItems = []
        isScanningBrowse = false
    }

    /// Drops a marked folder that no longer exists, such as one already trashed.
    private func pruneSelectedFolders() {
        selectedFolders = selectedFolders.filter { FileManager.default.fileExists(atPath: $0.key) }
    }

    /// The user's own big files, below the groups. Nothing is marked: these
    /// are personal files, so each one is a choice.
    private func addLargeFilesSection() {
        let heading = NSTextField(labelWithString: t("Archivos grandes (más de 100 MB)"))
        heading.font = .systemFont(ofSize: 11, weight: .semibold)
        listStack.addArrangedSubview(heading)

        let note = NSTextField(labelWithString: t("Archivos tuyos fuera de Library. Los marcados van a la Papelera."))
        note.font = .systemFont(ofSize: 10)
        note.textColor = .secondaryLabelColor
        note.lineBreakMode = .byWordWrapping
        note.maximumNumberOfLines = 2
        note.preferredMaxLayoutWidth = 350
        listStack.addArrangedSubview(note)

        guard !isScanningFiles else {
            let busy = NSTextField(labelWithString: t("Buscando archivos grandes…"))
            busy.font = .systemFont(ofSize: 11)
            busy.textColor = .secondaryLabelColor
            listStack.addArrangedSubview(busy)
            return
        }
        guard !largeFiles.isEmpty else {
            let empty = NSTextField(labelWithString: t("No hay archivos de más de 100 MB."))
            empty.font = .systemFont(ofSize: 11)
            empty.textColor = .secondaryLabelColor
            listStack.addArrangedSubview(empty)
            return
        }

        for (index, file) in largeFiles.enumerated() {
            let title = "\(file.url.lastPathComponent) · \(StartupItem.formatBytes(file.size))"
            let check = NSButton(checkboxWithTitle: title, target: self, action: #selector(toggleFile(_:)))
            check.tag = index
            check.state = selectedFiles.contains(file.url.path) ? .on : .off
            check.font = .systemFont(ofSize: 11)
            check.lineBreakMode = .byTruncatingMiddle
            check.toolTip = file.url.path
            listStack.addArrangedSubview(check)
            check.widthAnchor.constraint(equalTo: listStack.widthAnchor, constant: -12).isActive = true
        }
    }

    @objc private func toggleFile(_ sender: NSButton) {
        guard sender.tag >= 0, sender.tag < largeFiles.count else { return }
        let path = largeFiles[sender.tag].url.path
        if sender.state == .on {
            selectedFiles.insert(path)
        } else {
            selectedFiles.remove(path)
        }
        updateButton()
    }

    @objc private func toggleItem(_ sender: NSButton) {
        guard sender.tag >= 0, sender.tag < items.count else { return }
        let id = items[sender.tag].id
        if sender.state == .on {
            selected.insert(id)
        } else {
            selected.remove(id)
        }
        updateButton()
    }

    private var chosenFiles: [LargeFile] {
        largeFiles.filter { selectedFiles.contains($0.url.path) }
    }

    /// The marked folders, without those already inside another marked one:
    /// a parent takes its children with it.
    private var chosenFolders: [HeavyFolder] {
        let all = Array(selectedFolders.values)
        return all.filter { pick in
            !all.contains { other in
                other.url.path != pick.url.path && pick.url.path.hasPrefix(other.url.path + "/")
            }
        }.sorted { $0.size > $1.size }
    }

    private func updateButton() {
        let chosen = items.filter { selected.contains($0.id) }
        let size = chosen.reduce(UInt64(0)) { $0 + $1.size }
            + chosenFiles.reduce(UInt64(0)) { $0 + $1.size }
            + chosenFolders.reduce(UInt64(0)) { $0 + $1.size }
        freeButton.isEnabled = (!chosen.isEmpty || !chosenFiles.isEmpty || !chosenFolders.isEmpty) && !isCleaning
        freeButton.title = size == 0
            ? t("Liberar espacio")
            : String(format: t("Liberar %@"), StartupItem.formatBytes(size))
    }

    // MARK: - Cleaning

    @objc private func freeSpace() {
        var chosen = items.filter { selected.contains($0.id) }
        let files = chosenFiles
        let folders = chosenFolders
        guard !chosen.isEmpty || !files.isEmpty || !folders.isEmpty, !isCleaning else { return }

        if !files.isEmpty {
            chosen.append(SpaceItem(
                id: "large-files",
                title: t("Archivos grandes"),
                detail: "",
                defaultSelected: false,
                action: .trashFiles(files.map { $0.url.path }),
                size: files.reduce(UInt64(0)) { $0 + $1.size }
            ))
        }
        if !folders.isEmpty {
            chosen.append(SpaceItem(
                id: "heavy-folders",
                title: t("Carpetas pesadas"),
                detail: "",
                defaultSelected: false,
                action: .trashFiles(folders.map { $0.url.path }),
                size: folders.reduce(UInt64(0)) { $0 + $1.size }
            ))
        }

        let size = chosen.reduce(UInt64(0)) { $0 + $1.size }
        var details = chosen.filter { $0.id != "large-files" && $0.id != "heavy-folders" }
            .map { "• " + $0.line }.joined(separator: "\n")
        if !files.isEmpty {
            if !details.isEmpty { details += "\n" }
            details += files.map { "• \($0.url.lastPathComponent) · \(StartupItem.formatBytes($0.size))" }
                .joined(separator: "\n")
        }
        if !folders.isEmpty {
            if !details.isEmpty { details += "\n" }
            details += folders.map { "• \(displayPath($0.url.path))\($0.isFolder ? "/" : "") · \(StartupItem.formatBytes($0.size))" }
                .joined(separator: "\n")
        }
        details += "\n\n" + t("Se borra lo que ya no hace falta. Los archivos que uses no se tocan.")
        if !files.isEmpty {
            details += "\n" + t("Los archivos grandes marcados van a la Papelera.")
        }
        if !folders.isEmpty {
            details += "\n" + t("Las carpetas marcadas van enteras a la Papelera.")
        }
        if chosen.contains(where: { $0.id == "trash" }) {
            details += "\n\n" + t("La Papelera se vacía para siempre. No se puede deshacer.")
        }
        // Only a real click on a button reports an answer. See PanelConfirm.
        PanelConfirm.show(in: view,
                          title: String(format: t("¿Liberar %@?"), StartupItem.formatBytes(size)),
                          message: details,
                          accept: t("Liberar"), cancel: t("Cancelar")) { [weak self] accepted in
            guard accepted else { return }
            self?.performClean(chosen)
        }
    }

    private func performClean(_ chosen: [SpaceItem]) {
        isCleaning = true
        holdBusy()
        spinner.startAnimation(nil)
        statusLabel.stringValue = t("Liberando…")
        freeButton.isEnabled = false

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = SpaceCleaner.shared.clean(chosen)
            DispatchQueue.main.async {
                guard let self else { return }
                self.isCleaning = false
                self.spinner.stopAnimation(nil)
                self.statusLabel.stringValue = result.message
                self.updateRestoreButton()
                // Files may have moved, so the saved scan is no longer valid.
                SpaceScanCache.clear()
                self.refresh()
                self.releaseBusy()
            }
        }
    }
}
