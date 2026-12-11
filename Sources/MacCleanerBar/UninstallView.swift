import AppKit
import Foundation

/// Third tab: remove an app and every file it leaves behind.
final class UninstallViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private let searchField = NSSearchField()
    private let table = NSTableView()
    private let tableScroll = NSScrollView()
    private let summaryLabel = NSTextField(labelWithString: t("Elegí una app de la lista."))
    private let statusLabel = NSTextField(labelWithString: "")
    private let removeButton = NSButton(title: t("Eliminar…"), target: nil, action: nil)
    private let familyCheckbox = NSButton(checkboxWithTitle: t("Todo el fabricante"), target: nil, action: nil)
    private let selectAllButton = ClosureButton(title: t("Todo"), handler: {})
    private let selectNoneButton = ClosureButton(title: t("Nada"), handler: {})
    private let leftoversScroll = NSScrollView()
    private let leftoversStack = NSStackView()
    private let spinner = NSProgressIndicator()
    /// Shown when macOS blocks a removal, to open the right setting.
    private let permissionButton = ClosureButton(title: t("Dar permiso"), handler: {})

    private var apps: [InstalledApp] = []
    private var filtered: [InstalledApp] = []
    private var leftovers: [LeftoverItem] = []
    private var selected = Set<String>()
    private var selectedApp: InstalledApp?
    private var isLoadingApps = false
    private var includesFamily = false
    /// Bumped on every reload, so old size scans stop updating the table.
    private var sizeGeneration = 0
    /// True while this tab keeps the panel open.
    private var busyHeld = false
    /// Apps whose size is still being measured.
    private var pendingSizes = 0
    /// Two measurements at a time. One per app would start dozens of `du`
    /// processes at once and keep the disk busy for a long time.
    private let sizeQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 2
        queue.qualityOfService = .utility
        queue.name = "com.maccleanerbar.app-sizes"
        return queue
    }()

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 540))

        let title = NSTextField(labelWithString: t("Desinstalar apps"))
        title.font = .systemFont(ofSize: 15, weight: .bold)

        searchField.placeholderString = t("Buscar app")
        searchField.target = self
        searchField.action = #selector(searchChanged)
        searchField.sendsSearchStringImmediately = true
        searchField.setAccessibilityLabel(t("Buscar app"))

        table.headerView = nil
        table.rowHeight = 22
        table.dataSource = self
        table.delegate = self
        table.allowsEmptySelection = true
        table.setAccessibilityLabel(t("Aplicaciones instaladas"))
        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("app")))
        tableScroll.documentView = table
        tableScroll.hasVerticalScroller = true
        tableScroll.borderType = .bezelBorder
        tableScroll.translatesAutoresizingMaskIntoConstraints = false

        summaryLabel.font = .systemFont(ofSize: 11)
        summaryLabel.textColor = .secondaryLabelColor
        summaryLabel.lineBreakMode = .byTruncatingMiddle

        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byWordWrapping
        statusLabel.maximumNumberOfLines = 5

        removeButton.target = self
        removeButton.action = #selector(removeSelected)
        removeButton.bezelStyle = .rounded
        removeButton.isEnabled = false
        removeButton.keyEquivalent = "\r"

        familyCheckbox.target = self
        familyCheckbox.action = #selector(toggleFamily)
        familyCheckbox.font = .systemFont(ofSize: 11)
        familyCheckbox.isEnabled = false
        familyCheckbox.toolTip = t("Elimina también las apps y archivos del mismo fabricante.")

        for button in [selectAllButton, selectNoneButton] {
            button.bezelStyle = .inline
            button.isBordered = false
            button.font = .systemFont(ofSize: 11)
        }
        selectAllButton.onClick = { [weak self] in self?.selectAllLeftovers() }
        selectNoneButton.onClick = { [weak self] in self?.selectNoLeftovers() }
        permissionButton.bezelStyle = .inline
        permissionButton.isBordered = false
        permissionButton.font = .systemFont(ofSize: 11)
        permissionButton.toolTip = t("Abre Ajustes del Sistema en Privacidad y Seguridad.")
        permissionButton.isHidden = true
        permissionButton.onClick = { [weak self] in self?.openPrivacySettings() }

        let controls = NSStackView(views: [searchField, familyCheckbox])
        controls.orientation = .horizontal
        controls.alignment = .centerY
        controls.spacing = 8

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false

        leftoversStack.orientation = .vertical
        leftoversStack.alignment = .leading
        leftoversStack.spacing = 6
        leftoversStack.translatesAutoresizingMaskIntoConstraints = false
        leftoversStack.edgeInsets = NSEdgeInsets(top: 6, left: 6, bottom: 6, right: 6)

        let document = NSView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(leftoversStack)
        NSLayoutConstraint.activate([
            leftoversStack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            leftoversStack.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            leftoversStack.topAnchor.constraint(equalTo: document.topAnchor),
            leftoversStack.bottomAnchor.constraint(lessThanOrEqualTo: document.bottomAnchor)
        ])

        leftoversScroll.documentView = document
        leftoversScroll.hasVerticalScroller = true
        leftoversScroll.borderType = .bezelBorder
        leftoversScroll.translatesAutoresizingMaskIntoConstraints = false

        let footer = NSStackView(views: [removeButton, selectAllButton, selectNoneButton, permissionButton, spinner])
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.spacing = 8

        // The result of a removal goes on its own line: inside the footer it
        // was squeezed to zero width and the user never saw it.
        let stack = NSStackView(views: [title, controls, tableScroll, summaryLabel, leftoversScroll, footer, statusLabel])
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

            controls.widthAnchor.constraint(equalTo: stack.widthAnchor),
            tableScroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            tableScroll.heightAnchor.constraint(equalToConstant: 132),
            summaryLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            leftoversScroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            leftoversScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 150),
            footer.widthAnchor.constraint(equalTo: stack.widthAnchor),
            statusLabel.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])

        view = root
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        if apps.isEmpty { reloadApps() }
    }

    // MARK: - Apps

    private func reloadApps() {
        guard !isLoadingApps else { return }
        isLoadingApps = true
        holdBusy()
        spinner.startAnimation(nil)
        summaryLabel.stringValue = t("Leyendo aplicaciones…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let installed = Uninstaller.shared.installedApps()
            DispatchQueue.main.async {
                guard let self else { return }
                self.isLoadingApps = false
                self.spinner.stopAnimation(nil)
                self.apps = installed
                self.filter()
                if self.selectedApp == nil {
                    self.summaryLabel.stringValue = t("Elegí una app de la lista.")
                }
                self.startSizeScan()
                self.releaseBusy()
            }
        }
    }

    /// Measures every app in the background, one by one, and fills the size
    /// in its row as soon as it is known.
    private func startSizeScan() {
        sizeGeneration += 1
        let generation = sizeGeneration
        let snapshot = apps
        sizeQueue.cancelAllOperations()
        pendingSizes = snapshot.count
        for app in snapshot {
            sizeQueue.addOperation { [weak self] in
                let size = Uninstaller.shared.totalSize(for: app)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.pendingSizes = max(0, self.pendingSizes - 1)
                    self.releaseBusy()
                    guard generation == self.sizeGeneration else { return }
                    if let index = self.apps.firstIndex(where: { $0.bundlePath == app.bundlePath }) {
                        self.apps[index].size = size
                    }
                    if let index = self.filtered.firstIndex(where: { $0.bundlePath == app.bundlePath }) {
                        self.filtered[index].size = size
                        self.table.reloadData()
                    }
                }
            }
        }
    }

    /// Keeps the panel open while the list is read and the sizes arrive.
    private func holdBusy() {
        guard !busyHeld else { return }
        busyHeld = true
        PanelBusy.begin()
    }

    private func releaseBusy() {
        guard busyHeld, !isLoadingApps, pendingSizes == 0 else { return }
        busyHeld = false
        PanelBusy.end()
    }

    private func filter() {
        let query = searchField.stringValue.trimmingCharacters(in: .whitespaces).lowercased()
        filtered = query.isEmpty
            ? apps
            : apps.filter {
                $0.name.lowercased().contains(query) || ($0.bundleID ?? "").lowercased().contains(query)
            }
        table.reloadData()
        if let index = filtered.firstIndex(where: { $0.bundlePath == selectedApp?.bundlePath }) {
            table.selectRowIndexes([index], byExtendingSelection: false)
        }
    }

    @objc private func searchChanged() {
        filter()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { filtered.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let app = filtered[row]
        let id = NSUserInterfaceItemIdentifier("appCell")
        let label: NSTextField
        if let reused = tableView.makeView(withIdentifier: id, owner: self) as? NSTextField {
            label = reused
        } else {
            label = NSTextField(labelWithString: "")
            label.identifier = id
            label.font = .systemFont(ofSize: 11)
            label.lineBreakMode = .byTruncatingTail
        }
        var title = app.name
        if let size = app.size {
            // Zero means the files could not be read, not that they are empty.
            title += size > 0 ? " · " + StartupItem.formatBytes(size) : " · —"
        } else {
            title += " · …"
        }
        if app.bundleID == nil {
            title += "  " + t("(sin identificador)")
        }
        label.stringValue = title
        label.toolTip = app.bundlePath
        return label
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = table.selectedRow
        guard row >= 0, row < filtered.count else { return }
        let app = filtered[row]
        // A new app starts in single-app mode. Whole-vendor mode is opt-in.
        if selectedApp?.bundlePath != app.bundlePath {
            includesFamily = false
        }
        selectedApp = app
        scan(app: app)
    }

    @objc private func toggleFamily() {
        includesFamily = familyCheckbox.state == .on
        if let app = selectedApp { scan(app: app) }
    }

    private func selectAllLeftovers() {
        selected = Set(leftovers.map { $0.url.path })
        rebuildLeftovers()
        updateSummary()
    }

    private func selectNoLeftovers() {
        selected.removeAll()
        rebuildLeftovers()
        updateSummary()
    }

    // MARK: - Leftovers

    private func scan(app: InstalledApp) {
        leftovers = []
        selected.removeAll()
        rebuildLeftovers()
        summaryLabel.stringValue = String(format: t("Buscando archivos de %@…"), app.name)
        statusLabel.stringValue = ""
        removeButton.isEnabled = false
        spinner.startAnimation(nil)

        let tokens = app.familyTokens
        familyCheckbox.isEnabled = !tokens.isEmpty
        familyCheckbox.state = includesFamily && !tokens.isEmpty ? .on : .off
        if includesFamily && tokens.isEmpty { includesFamily = false }
        familyCheckbox.toolTip = tokens.isEmpty
            ? t("Esta app no tiene un fabricante claro.")
            : String(format: t("Incluye todo lo de %@."), tokens.joined(separator: ", "))

        let family = includesFamily
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let found = Uninstaller.shared.leftovers(for: app, includingFamily: family)
            DispatchQueue.main.async {
                guard let self, self.selectedApp?.bundlePath == app.bundlePath else { return }
                self.spinner.stopAnimation(nil)
                self.leftovers = found
                self.selected = Set(found.filter { $0.defaultSelected }.map { $0.url.path })
                self.rebuildLeftovers()
                self.updateSummary()
            }
        }
    }

    private func rebuildLeftovers() {
        for view in leftoversStack.arrangedSubviews {
            leftoversStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        guard !leftovers.isEmpty else {
            let empty = NSTextField(labelWithString: selectedApp == nil
                ? t("Elegí una app para ver sus archivos.")
                : t("No se encontraron archivos de esta app."))
            empty.font = .systemFont(ofSize: 11)
            empty.textColor = .secondaryLabelColor
            leftoversStack.addArrangedSubview(empty)
            return
        }

        for (index, item) in leftovers.enumerated() {
            let check = NSButton(
                checkboxWithTitle: Self.rowTitle(item),
                target: self,
                action: #selector(toggleLeftover(_:))
            )
            check.tag = index
            check.state = selected.contains(item.url.path) ? .on : .off
            check.font = .systemFont(ofSize: 11)
            check.lineBreakMode = .byTruncatingMiddle
            check.toolTip = item.url.path + (item.needsAdmin ? "\n" + t("Necesita permiso de administrador.") : "")
            leftoversStack.addArrangedSubview(check)
            check.widthAnchor.constraint(equalTo: leftoversStack.widthAnchor, constant: -12).isActive = true
        }
    }

    private static func rowTitle(_ item: LeftoverItem) -> String {
        let size = item.size > 0 ? " · " + StartupItem.formatBytes(item.size) : ""
        let lock = item.needsAdmin ? " 🔒" : ""
        return "\(item.url.lastPathComponent)  ·  \(item.kind)\(size)\(lock)"
    }

    @objc private func toggleLeftover(_ sender: NSButton) {
        guard sender.tag >= 0, sender.tag < leftovers.count else { return }
        let path = leftovers[sender.tag].url.path
        if sender.state == .on {
            selected.insert(path)
        } else {
            selected.remove(path)
        }
        updateSummary()
    }

    private func updateSummary() {
        let chosen = leftovers.filter { selected.contains($0.url.path) }
        let size = chosen.reduce(UInt64(0)) { $0 + $1.size }
        let admin = chosen.contains { $0.needsAdmin }
        guard !chosen.isEmpty else {
            summaryLabel.stringValue = t("Nada seleccionado.")
            removeButton.isEnabled = false
            return
        }
        let format = chosen.count == 1 ? t("%d archivo · %@") : t("%d archivos · %@")
        var text = String(format: format, chosen.count, StartupItem.formatBytes(size))
        if admin { text += " · " + t("pide contraseña de administrador") }
        summaryLabel.stringValue = text
        removeButton.isEnabled = !isLoadingApps
    }

    // MARK: - Removal

    @objc private func removeSelected() {
        guard let app = selectedApp else { return }
        let chosen = leftovers.filter { selected.contains($0.url.path) }
        guard !chosen.isEmpty else { return }

        let size = chosen.reduce(UInt64(0)) { $0 + $1.size }
        let preview = Uninstaller.shared.removalPreview(chosen)
        let adminCommand = Uninstaller.shared.adminCommandPreview(chosen)
        var details = String(format: t("Se cierran sus procesos, se quitan sus elementos de inicio y se borran %d archivos (%@). Los archivos del usuario van a la Papelera. Los del sistema piden la contraseña de administrador."),
                             chosen.count, StartupItem.formatBytes(size))
            + "\n\n" + preview
        if includesFamily, !app.familyTokens.isEmpty {
            details += "\n\n" + String(format: t("Se eliminarán también las apps y archivos de todo el fabricante (%@)."),
                                         app.familyTokens.joined(separator: ", "))
        }
        if !adminCommand.isEmpty {
            details += "\n\n" + t("macOS pedirá tu contraseña para ejecutar:")
                + "\n" + adminCommand
        }
        // The confirmation is drawn inside the panel. A modal alert or a sheet
        // closes on its own when the panel loses focus, and macOS then answers
        // it with the first button: the app would be deleted without a real
        // confirmation. See PanelConfirm.
        PanelConfirm.show(in: view,
                          title: String(format: t("¿Eliminar %@?"), app.name),
                          message: details,
                          accept: t("Eliminar"), cancel: t("Cancelar")) { [weak self] accepted in
            guard accepted else { return }
            self?.performRemoval(app: app, chosen: chosen)
        }
    }

    private func performRemoval(app: InstalledApp, chosen: [LeftoverItem]) {
        removeButton.isEnabled = false
        permissionButton.isHidden = true
        spinner.startAnimation(nil)
        statusLabel.stringValue = t("Eliminando…")
        // The password dialog takes the focus: without this the panel closes
        // and the user never sees the result.
        holdBusy()

        Uninstaller.shared.stop(app: app)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Uninstaller.shared.remove(chosen, app: app)
            DispatchQueue.main.async {
                guard let self else { return }
                self.spinner.stopAnimation(nil)
                self.scan(app: app)
                self.reloadApps()
                // Last, because a new scan clears the status line.
                self.statusLabel.stringValue = result.message
                self.permissionButton.isHidden = !result.blockedByPermission
                self.releaseBusy()
            }
        }
    }

    /// Opens Privacy & Security, where App Management lets an app delete
    /// other apps.
    private func openPrivacySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension") else { return }
        NSWorkspace.shared.open(url)
    }
}
