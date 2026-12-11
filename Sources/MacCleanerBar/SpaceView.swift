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
    private var selectedFolders = Set<String>()
    private var isScanningFolders = false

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
            selectedFolders = selectedFolders.intersection(Set(cached.map { $0.url.path }))
        } else if !isScanningFolders {
            isScanningFolders = true
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let folders = HeavyFolderScanner.scan(home: home)
                DispatchQueue.main.async {
                    guard let self else { return }
                    SpaceScanCache.store(heavyFolders: folders)
                    self.isScanningFolders = false
                    self.heavyFolders = folders
                    self.selectedFolders = self.selectedFolders.intersection(Set(folders.map { $0.url.path }))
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
        guard busyHeld, pending.isEmpty, !isScanningFiles, !isScanningFolders, !isCleaning else { return }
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

    /// The heavy folders of the home, heaviest first. Nothing is marked.
    private func addHeavyFoldersSection() {
        let heading = NSTextField(labelWithString: t("Carpetas pesadas de tu carpeta personal"))
        heading.font = .systemFont(ofSize: 11, weight: .semibold)
        listStack.addArrangedSubview(heading)

        let note = NSTextField(labelWithString: t("Van enteras a la Papelera. Library y Applications no aparecen."))
        note.font = .systemFont(ofSize: 10)
        note.textColor = .secondaryLabelColor
        note.lineBreakMode = .byWordWrapping
        note.maximumNumberOfLines = 2
        note.preferredMaxLayoutWidth = 350
        listStack.addArrangedSubview(note)

        guard !isScanningFolders else {
            let busy = NSTextField(labelWithString: t("Midiendo carpetas…"))
            busy.font = .systemFont(ofSize: 11)
            busy.textColor = .secondaryLabelColor
            listStack.addArrangedSubview(busy)
            return
        }
        guard !heavyFolders.isEmpty else {
            let empty = NSTextField(labelWithString: t("No hay carpetas de más de 100 MB."))
            empty.font = .systemFont(ofSize: 11)
            empty.textColor = .secondaryLabelColor
            listStack.addArrangedSubview(empty)
            return
        }

        for (index, folder) in heavyFolders.enumerated() {
            let title = "\(folder.url.lastPathComponent) · \(StartupItem.formatBytes(folder.size))"
            let check = NSButton(checkboxWithTitle: title, target: self, action: #selector(toggleFolder(_:)))
            check.tag = index
            check.state = selectedFolders.contains(folder.url.path) ? .on : .off
            check.font = .systemFont(ofSize: 11)
            check.lineBreakMode = .byTruncatingMiddle
            check.toolTip = folder.url.path
            listStack.addArrangedSubview(check)
            check.widthAnchor.constraint(equalTo: listStack.widthAnchor, constant: -12).isActive = true
        }
    }

    @objc private func toggleFolder(_ sender: NSButton) {
        guard sender.tag >= 0, sender.tag < heavyFolders.count else { return }
        let path = heavyFolders[sender.tag].url.path
        if sender.state == .on {
            selectedFolders.insert(path)
        } else {
            selectedFolders.remove(path)
        }
        updateButton()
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

    private var chosenFolders: [HeavyFolder] {
        heavyFolders.filter { selectedFolders.contains($0.url.path) }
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
            details += folders.map { "• \($0.url.lastPathComponent)/ · \(StartupItem.formatBytes($0.size))" }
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
