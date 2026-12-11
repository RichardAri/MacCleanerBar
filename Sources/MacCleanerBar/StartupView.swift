import AppKit
import Foundation

/// A confirmation drawn inside the panel, over its content.
///
/// No modal window and no sheet: macOS closes those by itself when the menu
/// bar panel loses focus, and then answers them with the first button, so a
/// destructive action runs without a real confirmation. This overlay cannot
/// answer on its own: only a real click on a button reports an answer.
enum PanelConfirm {
    /// - Parameters:
    ///   - cancel: when nil, the overlay shows a single button, for a notice.
    @discardableResult
    static func show(in host: NSView?, title: String, message: String,
                     accept: String, cancel: String? = nil,
                     completion: @escaping (Bool) -> Void) -> ConfirmOverlay? {
        guard let host else {
            completion(false)
            return nil
        }
        let overlay = ConfirmOverlay(title: title, message: message,
                                     accept: accept, cancel: cancel, completion: completion)
        overlay.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(overlay)
        NSLayoutConstraint.activate([
            overlay.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            overlay.topAnchor.constraint(equalTo: host.topAnchor),
            overlay.bottomAnchor.constraint(equalTo: host.bottomAnchor)
        ])
        return overlay
    }
}

final class ConfirmOverlay: NSView {
    private let completion: (Bool) -> Void
    private var answered = false

    init(title: String, message: String, accept: String, cancel: String?,
         completion: @escaping (Bool) -> Void) {
        self.completion = completion
        super.init(frame: .zero)

        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.25).cgColor

        let card = NSView()
        card.wantsLayer = true
        card.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        card.layer?.cornerRadius = 12
        card.translatesAutoresizingMaskIntoConstraints = false

        let heading = NSTextField(wrappingLabelWithString: title)
        heading.font = .systemFont(ofSize: 13, weight: .bold)
        heading.maximumNumberOfLines = 2

        let body = NSTextField(wrappingLabelWithString: message)
        body.font = .systemFont(ofSize: 11)
        body.textColor = .secondaryLabelColor

        let scroll = NSScrollView()
        scroll.documentView = body
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        body.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            body.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            body.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            body.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor)
        ])

        let acceptButton = NSButton(title: accept, target: self, action: #selector(acceptPressed))
        acceptButton.bezelStyle = .rounded
        acceptButton.keyEquivalent = "\r"
        if #available(macOS 11.0, *) {
            acceptButton.hasDestructiveAction = true
        }

        let buttons = NSStackView()
        buttons.orientation = .horizontal
        buttons.alignment = .centerY
        buttons.spacing = 8
        if let cancel {
            let cancelButton = NSButton(title: cancel, target: self, action: #selector(cancelPressed))
            cancelButton.bezelStyle = .rounded
            cancelButton.keyEquivalent = "\u{1b}"
            buttons.addArrangedSubview(cancelButton)
            buttons.addArrangedSubview(NSView())
        }
        buttons.addArrangedSubview(acceptButton)

        let stack = NSStackView(views: [heading, scroll, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        addSubview(card)

        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: centerXAnchor),
            card.centerYAnchor.constraint(equalTo: centerYAnchor),
            card.widthAnchor.constraint(equalToConstant: 330),

            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -16),

            heading.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            // A long message, such as a list of paths, gets room to be read.
            scroll.heightAnchor.constraint(equalToConstant: message.count > 240 ? 160 : 70),
            buttons.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])

        setAccessibilityElement(false)
        setAccessibilityRole(.group)
        setAccessibilityLabel(title)
        // A click outside must not close the panel with the question on screen.
        PanelBusy.begin()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not supported")
    }

    @objc private func acceptPressed() {
        answer(true)
    }

    @objc private func cancelPressed() {
        answer(false)
    }

    private func answer(_ accepted: Bool) {
        guard !answered else { return }
        answered = true
        PanelBusy.end()
        removeFromSuperview()
        completion(accepted)
    }
}

/// Small button that runs a closure.
final class ClosureButton: NSButton {
    var onClick: (() -> Void)?
    private var handler: (() -> Void)?
    private var senderHandler: ((ClosureButton) -> Void)?

    convenience init(title: String, handler: @escaping () -> Void) {
        self.init(title: title, target: nil, action: nil)
        self.translatesAutoresizingMaskIntoConstraints = false
        self.handler = handler
        self.target = self
        self.action = #selector(fire)
    }

    convenience init(symbol: String, tooltip: String, handler: @escaping () -> Void) {
        self.init(title: "", target: nil, action: nil)
        self.translatesAutoresizingMaskIntoConstraints = false
        self.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)
        self.imagePosition = .imageOnly
        self.bezelStyle = .accessoryBarAction
        self.isBordered = false
        self.toolTip = tooltip
        self.setAccessibilityLabel(tooltip)
        self.handler = handler
        self.target = self
        self.action = #selector(fire)
    }

    convenience init(symbol: String, tooltip: String, senderAction: @escaping (ClosureButton) -> Void) {
        self.init(title: "", target: nil, action: nil)
        self.translatesAutoresizingMaskIntoConstraints = false
        self.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)
        self.imagePosition = .imageOnly
        self.bezelStyle = .accessoryBarAction
        self.isBordered = false
        self.toolTip = tooltip
        self.setAccessibilityLabel(tooltip)
        self.senderHandler = senderAction
        self.target = self
        self.action = #selector(fire)
    }

    @objc private func fire() {
        handler?()
        onClick?()
        senderHandler?(self)
    }
}

/// Menu item that runs a closure.
final class ClosureMenuItem: NSMenuItem {
    private var handler: (() -> Void)?

    convenience init(title: String, enabled: Bool = true, handler: @escaping () -> Void) {
        self.init(title: title, action: nil, keyEquivalent: "")
        self.target = self
        self.action = #selector(fire)
        self.isEnabled = enabled
        self.handler = handler
    }

    @objc private func fire() {
        handler?()
    }

    /// Runs the same handler a click runs. Used by the terminal flag
    /// `--color-barra`, where there is no running NSApplication.
    func trigger() {
        handler?()
    }
}

/// One row of the startup list.
final class StartupRowView: NSView {
    init(item: StartupItem, onMenu: @escaping (NSButton) -> Void) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        build(item: item, onMenu: onMenu)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("\(item.name), \(item.developer), \(item.stateText)")
        setAccessibilityHelp(item.explanation)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not supported")
    }

    private func build(item: StartupItem, onMenu: @escaping (NSButton) -> Void) {
        let name = NSTextField(labelWithString: item.name)
        name.font = .systemFont(ofSize: 13, weight: .semibold)
        name.lineBreakMode = .byTruncatingTail
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let developer = NSTextField(labelWithString: "\(item.developer) · \(item.kind.shortTitle)")
        developer.font = .systemFont(ofSize: 11)
        developer.textColor = .secondaryLabelColor
        developer.lineBreakMode = .byTruncatingTail

        let explanation = NSTextField(labelWithString: item.explanation)
        explanation.font = .systemFont(ofSize: 11)
        explanation.textColor = .secondaryLabelColor
        explanation.lineBreakMode = .byTruncatingTail
        explanation.toolTip = item.explanation

        let state = NSTextField(labelWithString: item.stateText)
        state.font = .systemFont(ofSize: 11, weight: .medium)
        state.textColor = item.isRunning ? .systemGreen : (item.isEnabled ? .secondaryLabelColor : .systemOrange)
        state.lineBreakMode = .byTruncatingTail

        let menuButton = ClosureButton(
            symbol: "ellipsis.circle",
            tooltip: String(format: t("Acciones para %@"), item.name)
        ) {
            onMenu($0)
        }

        let stack = NSStackView(views: [name, developer, explanation, state])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 1
        stack.translatesAutoresizingMaskIntoConstraints = false

        addSubview(stack)
        addSubview(menuButton)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: menuButton.leadingAnchor, constant: -6),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -7),

            menuButton.trailingAnchor.constraint(equalTo: trailingAnchor),
            menuButton.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            menuButton.widthAnchor.constraint(equalToConstant: 22),
            menuButton.heightAnchor.constraint(equalToConstant: 20)
        ])
        if let last = stack.arrangedSubviews.last {
            last.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
    }
}

/// Startup tab shown from the menu bar icon.
final class StartupViewController: NSViewController, NSSearchFieldDelegate {
    private let scanner = StartupScanner()
    private let store = StartupStore.shared

    private var items: [StartupItem] = []
    private var onlyActive = false
    private var query = ""
    private var isScanning = false
    private var loginItemsState = StartupScanner.LoginItemsState.needsPermission
    private var timer: Timer?

    private let summaryLabel = NSTextField(labelWithString: t("Leyendo…"))
    private let listStack = NSStackView()
    private let searchField = NSSearchField()
    private let activeCheckbox = NSButton(checkboxWithTitle: t("Solo activos"), target: nil, action: nil)
    private let changesButton = ClosureButton(title: t("Cambios guardados"), handler: {})
    private let emptyLabel = NSTextField(labelWithString: t("No hay elementos que coincidan."))
    private let noticeRow = NSStackView()
    private let noticeLabel = NSTextField(labelWithString: "")

    // MARK: - Lifecycle

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 600))
        view = root
        preferredContentSize = NSSize(width: 420, height: 600)

        let title = NSTextField(labelWithString: t("Elementos de inicio"))
        title.font = .systemFont(ofSize: 15, weight: .bold)

        summaryLabel.font = .systemFont(ofSize: 11)
        summaryLabel.textColor = .secondaryLabelColor
        summaryLabel.lineBreakMode = .byTruncatingTail

        let refreshButton = ClosureButton(symbol: "arrow.clockwise", tooltip: t("Volver a leer")) { [weak self] in
            self?.refresh()
        }

        let settingsButton = ClosureButton(symbol: "gearshape", tooltip: t("Ajustes de inicio de macOS")) {
            Self.openLoginItemsSettings()
        }

        let header = NSStackView(views: [title, NSView(), refreshButton, settingsButton])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 6

        searchField.placeholderString = t("Buscar por nombre o fabricante")
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.setAccessibilityLabel(t("Buscar por nombre o fabricante"))

        activeCheckbox.target = self
        activeCheckbox.action = #selector(toggleOnlyActive)
        activeCheckbox.font = .systemFont(ofSize: 11)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let controls = NSStackView(views: [searchField, spacer, activeCheckbox])
        controls.orientation = .horizontal
        controls.alignment = .centerY
        controls.spacing = 8

        noticeLabel.font = .systemFont(ofSize: 10)
        noticeLabel.textColor = .secondaryLabelColor
        noticeLabel.lineBreakMode = .byTruncatingTail
        let permissionButton = ClosureButton(title: t("Dar permiso")) { [weak self] in
            self?.openFullDiskAccess()
        }
        permissionButton.bezelStyle = .inline
        permissionButton.isBordered = false
        permissionButton.font = .systemFont(ofSize: 10, weight: .medium)
        let retryButton = ClosureButton(title: t("Reintentar")) { [weak self] in
            self?.refresh()
        }
        retryButton.bezelStyle = .inline
        retryButton.isBordered = false
        retryButton.font = .systemFont(ofSize: 10, weight: .medium)
        noticeRow.orientation = .horizontal
        noticeRow.spacing = 6
        noticeRow.addArrangedSubview(noticeLabel)
        noticeRow.addArrangedSubview(permissionButton)
        noticeRow.addArrangedSubview(retryButton)
        noticeRow.isHidden = true

        listStack.orientation = .vertical
        listStack.alignment = .leading
        listStack.spacing = 4
        listStack.translatesAutoresizingMaskIntoConstraints = false

        let document = NSView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(listStack)

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.documentView = document
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.setAccessibilityLabel(t("Elementos de inicio"))

        summaryLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        changesButton.bezelStyle = .inline
        changesButton.isBordered = false
        changesButton.font = .systemFont(ofSize: 11)

        let quitButton = ClosureButton(title: t("Salir")) {
            NSApp.terminate(nil)
        }
        quitButton.bezelStyle = .inline
        quitButton.isBordered = false
        quitButton.font = .systemFont(ofSize: 11)
        quitButton.keyEquivalent = "q"
        quitButton.keyEquivalentModifierMask = [.command]

        let footer = NSStackView(views: [changesButton, NSView(), quitButton])
        footer.orientation = .horizontal
        footer.alignment = .centerY

        let rootStack = NSStackView(views: [header, summaryLabel, controls, noticeRow, scroll, footer])
        rootStack.orientation = .vertical
        rootStack.alignment = .leading
        rootStack.spacing = 8
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(rootStack)

        NSLayoutConstraint.activate([
            rootStack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            rootStack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            rootStack.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),
            rootStack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12),

            header.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
            summaryLabel.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
            controls.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
            noticeRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
            scroll.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
            footer.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 380),

            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),

            listStack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            listStack.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            listStack.topAnchor.constraint(equalTo: document.topAnchor),
            listStack.bottomAnchor.constraint(equalTo: document.bottomAnchor)
        ])

        changesButton.onClick = { [weak self] in self?.showChanges() }
        activeCheckbox.state = onlyActive ? .on : .off
        rebuildEmptyState()
    }

    func beginUpdates() {
        refresh()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            self?.refresh()
        }
        timer?.tolerance = 5
    }

    func endUpdates() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: - Scanning

    func refresh() {
        guard !isScanning else { return }
        isScanning = true
        summaryLabel.stringValue = t("Leyendo elementos de inicio…")
        DispatchQueue.global(qos: .utility).async {
            let result = self.scanner.scan()
            DispatchQueue.main.async {
                self.isScanning = false
                self.items = result.items
                self.loginItemsState = result.loginItemsState
                self.rebuild()
            }
        }
    }

    // MARK: - Rendering

    private func filteredItems() -> [StartupItem] {
        var visible = items
        if onlyActive {
            visible = visible.filter { $0.isRunning }
        }
        if !query.isEmpty {
            let needle = query.lowercased()
            visible = visible.filter {
                $0.name.lowercased().contains(needle)
                    || $0.label.lowercased().contains(needle)
                    || $0.developer.lowercased().contains(needle)
            }
        }
        return visible
    }

    private func rebuild() {
        rebuildSummary()
        noticeRow.isHidden = loginItemsState == .loaded
        switch loginItemsState {
        case .loaded:
            break
        case .needsPermission:
            noticeLabel.stringValue = t("Faltan las apps de inicio: da Acceso Total al Disco.")
            noticeLabel.toolTip = t("Ajustes del Sistema > Privacidad y Seguridad > Acceso Total al Disco. Añade MacCleanerBar y vuelve a pulsar Reintentar.")
        case .failed:
            noticeLabel.stringValue = t("No se pudieron leer las apps de inicio.")
            noticeLabel.toolTip = t("Revisa el permiso Acceso Total al Disco y pulsa Reintentar.")
        }
        listStack.arrangedSubviews.forEach { view in
            listStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        let visible = filteredItems()
        if visible.isEmpty {
            listStack.addArrangedSubview(emptyLabel)
            listStack.setCustomSpacing(10, after: emptyLabel)
            updateChangesButton()
            return
        }

        var currentKind: StartupKind?
        for item in visible {
            if currentKind != item.kind {
                currentKind = item.kind
                let title = NSTextField(labelWithString: item.kind.title.uppercased())
                title.font = .systemFont(ofSize: 10, weight: .semibold)
                title.textColor = .tertiaryLabelColor
                listStack.addArrangedSubview(title)
                listStack.setCustomSpacing(10, after: title)
            }
            let row = StartupRowView(item: item) { [weak self] button in
                self?.showMenu(for: item, from: button)
            }
            listStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: listStack.widthAnchor).isActive = true
        }
        updateChangesButton()
    }

    private func updateChangesButton() {
        changesButton.title = String(format: t("Cambios guardados (%d)"), store.changes.count)
    }

    private func rebuildSummary() {
        let active = items.filter { $0.isRunning }.count
        let disabled = items.filter { !$0.isEnabled }.count
        let memory = items.reduce(UInt64(0)) { $0 + $1.memoryBytes }
        let time = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .short)
        summaryLabel.stringValue = String(
            format: t("%d elementos · %d activos · %d desactivados · %@ en uso · %@"),
            items.count, active, disabled, StartupItem.formatBytes(memory), time
        )
    }

    private func rebuildEmptyState() {
        emptyLabel.font = .systemFont(ofSize: 11)
        emptyLabel.textColor = .secondaryLabelColor
    }

    // MARK: - Menu and actions

    private func showMenu(for item: StartupItem, from button: NSButton) {
        let menu = NSMenu()

        if item.pid != nil {
            menu.addItem(ClosureMenuItem(title: t("Cerrar ahora")) { [weak self] in
                self?.close(item, force: false)
            })
            menu.addItem(ClosureMenuItem(title: t("Forzar cierre")) { [weak self] in
                self?.close(item, force: true)
            })
            menu.addItem(.separator())
        }

        if item.plistPath != nil {
            if item.isEnabled {
                menu.addItem(ClosureMenuItem(title: t("Desactivar")) { [weak self] in
                    self?.disable(item)
                })
            } else {
                menu.addItem(ClosureMenuItem(title: t("Reactivar")) { [weak self] in
                    self?.enable(item)
                })
            }
            menu.addItem(ClosureMenuItem(title: t("Mostrar en Finder")) {
                if let path = item.plistPath {
                    NSWorkspace.shared.selectFile(path, inFileViewerRootedAtPath: "")
                }
            })
        }

        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(title: t("Abrir Ajustes de inicio")) {
            Self.openLoginItemsSettings()
        })

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 2), in: button)
    }

    private func close(_ item: StartupItem, force: Bool) {
        let verb = force ? t("forzar el cierre de") : t("cerrar")
        confirm(
            String(format: t("¿Quieres %@ %@?"), verb, item.name),
            message: force
                ? t("El proceso se cerrará de inmediato y puede perder datos sin guardar.")
                : t("Se pedirá al proceso que se cierre. Puede negarse o volver a arrancar.")
        ) { [weak self] accepted in
            guard accepted else { return }
            self?.show(StartupActions.terminate(item, force: force))
        }
    }

    private func disable(_ item: StartupItem) {
        confirm(
            String(format: t("¿Desactivar %@?"), item.name),
            message: String(format: t("%@\n\nNo se borra nada. Puedes reactivarlo desde este panel."), item.explanation)
        ) { [weak self] accepted in
            guard let self, accepted else { return }
            var outcome = StartupActions.disable(item)
            guard !outcome.ok && outcome.needsAdmin else {
                self.show(outcome)
                return
            }
            let command = StartupActions.commandPreview(item, enabling: false)
            self.confirm(
                t("Se necesita permiso de administrador"),
                message: String(format: t("macOS pedirá tu contraseña para ejecutar:\n%@"), command)
            ) { accepted in
                guard accepted else { return }
                self.show(StartupActions.disableWithAdmin(item))
            }
        }
    }

    private func enable(_ item: StartupItem) {
        confirm(
            String(format: t("¿Reactivar %@?"), item.name),
            message: t("Volverá a arrancar con el sistema.")
        ) { [weak self] accepted in
            guard let self, accepted else { return }
            var outcome = StartupActions.enable(item)
            guard !outcome.ok && outcome.needsAdmin else {
                self.show(outcome)
                return
            }
            let command = StartupActions.commandPreview(item, enabling: true)
            self.confirm(
                t("Se necesita permiso de administrador"),
                message: String(format: t("macOS pedirá tu contraseña para ejecutar:\n%@"), command)
            ) { accepted in
                guard accepted else { return }
                self.show(StartupActions.enableWithAdmin(item))
            }
        }
    }

    private func showChanges() {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        let recent = store.changes.suffix(12).reversed()
        let text = recent.isEmpty
            ? t("Todavía no hay cambios.")
            : recent.map { String(format: t("%@ · %@: %@"), formatter.string(from: $0.date), $0.name, $0.action) }
                .joined(separator: "\n")
        PanelConfirm.show(in: view, title: t("Cambios guardados"), message: text,
                          accept: t("Cerrar")) { _ in }
    }

    private func show(_ outcome: ActionOutcome) {
        guard !outcome.cancelled else { return }
        PanelConfirm.show(in: view,
                          title: outcome.ok ? t("Hecho") : t("No se pudo completar"),
                          message: outcome.message,
                          accept: t("Vale")) { [weak self] _ in
            self?.refresh()
        }
    }

    private func confirm(_ title: String, message: String,
                         completion: @escaping (Bool) -> Void) {
        PanelConfirm.show(in: view, title: title, message: message,
                          accept: t("Continuar"), cancel: t("Cancelar"),
                          completion: completion)
    }

    // MARK: - Controls

    @objc private func toggleOnlyActive() {
        onlyActive = activeCheckbox.state == .on
        rebuild()
    }

    func controlTextDidChange(_ obj: Notification) {
        query = searchField.stringValue.trimmingCharacters(in: .whitespaces)
        rebuild()
    }

    private func openFullDiskAccess() {
        PanelConfirm.show(in: view,
                          title: t("Dar Acceso Total al Disco"),
                          message: t("1. Se abrirá Ajustes del Sistema.\n2. Entra en Privacidad y Seguridad > Acceso Total al Disco.\n3. Pulsa + y elige MacCleanerBar, o arrastra la app a la lista.\n4. Activa el interruptor y vuelve aquí.\n5. Pulsa Reintentar."),
                          accept: t("Abrir Ajustes"), cancel: t("Cancelar")) { accepted in
            guard accepted,
                  let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles")
            else { return }
            NSWorkspace.shared.open(url)
        }
    }

    private static func openLoginItemsSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}
