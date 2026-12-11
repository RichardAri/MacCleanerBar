import AppKit

/// Menu bar application. No Dock icon: LSUIElement is set in Info.plist.
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private weak var panel: PanelViewController?
    private var hoverPanel: HoverDetailsPanel?
    private var metricsObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()

        let item = NSStatusBar.system.statusItem(withLength: 172)
        if let button = item.button {
            button.title = ""
            button.image = nil
            button.target = self
            button.action = #selector(togglePopover)
            button.toolTip = t("MacCleanerBar: CPU, RAM, GPU y disco")
            button.setAccessibilityLabel(t("MacCleanerBar: CPU, RAM, GPU y disco"))

            let barView = MetricBarView()
            barView.onWidthChange = { [weak item] width in
                item?.length = max(60, width)
            }
            button.addSubview(barView)
            NSLayoutConstraint.activate([
                barView.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 2),
                barView.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -2),
                barView.topAnchor.constraint(equalTo: button.topAnchor),
                barView.bottomAnchor.constraint(equalTo: button.bottomAnchor)
            ])
        }

        let hoverPanel = HoverDetailsPanel()
        self.hoverPanel = hoverPanel

        if let button = item.button {
            button.addTrackingArea(NSTrackingArea(
                rect: .zero,
                options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                owner: self,
                userInfo: nil
            ))
        }

        metricsObserver = NotificationCenter.default.addObserver(
            forName: .metricsDidUpdate, object: nil, queue: .main
        ) { [weak self] notification in
            guard let self, let sample = notification.object as? MetricSample,
                  let hoverPanel = self.hoverPanel, hoverPanel.isVisible else { return }
            hoverPanel.details.update(sample, gpu: self.lastGPUReading)
        }

        MetricsEngine.shared.start()

        let controller = PanelViewController()
        let popover = NSPopover()
        popover.contentViewController = controller
        popover.contentSize = NSSize(width: 420, height: 600)
        popover.behavior = .transient
        popover.delegate = self

        statusItem = item
        panel = controller
        self.popover = popover

        // A transient popover closes on the first click outside it, which
        // would cut a scan, a confirmation or a cleanup. While one runs, the
        // app keeps the panel open itself.
        PanelBusy.onChange = { [weak self] busy in
            self?.popover?.behavior = busy ? .applicationDefined : .transient
        }

        if CommandLine.arguments.contains("--mostrar-panel") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.togglePopover()
            }
        }
    }

    // MARK: - Menu

    /// Keyboard access for the panel: Cmd+1...4, Cmd+W and Cmd+Q.
    private func buildMenu() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: t("Cerrar panel"), action: #selector(closePanel), keyEquivalent: "w")
        appMenu.items.last?.target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: t("Salir de MacCleanerBar"), action: #selector(quit), keyEquivalent: "q")
        appMenu.items.last?.target = self
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: t("Ver"))
        let sections = [t("Monitor"), t("Inicio"), t("Desinstalar"), t("Espacio")]
        for (index, title) in sections.enumerated() {
            let entry = NSMenuItem(title: title, action: #selector(showSection(_:)),
                                   keyEquivalent: String(index + 1))
            entry.keyEquivalentModifierMask = [.command]
            entry.tag = index
            entry.target = self
            viewMenu.addItem(entry)
        }
        viewItem.submenu = viewMenu
        mainMenu.addItem(viewItem)

        NSApp.mainMenu = mainMenu
    }

    @objc private func showSection(_ sender: NSMenuItem) {
        if !(popover?.isShown ?? false) {
            togglePopover()
        }
        panel?.selectSection(sender.tag)
    }

    @objc private func closePanel() {
        popover?.performClose(nil)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    // MARK: - Hover details

    /// Last GPU value, which may be a few seconds old.
    private var lastGPUReading: Double? {
        for sample in MetricsEngine.shared.history.reversed() {
            if let gpu = sample.gpuPercent { return gpu }
        }
        return nil
    }

    @objc func mouseEntered(with event: NSEvent) {
        guard let hoverPanel, let button = statusItem?.button,
              let window = button.window, !(popover?.isShown ?? false) else { return }
        if let sample = MetricsEngine.shared.latest {
            hoverPanel.details.update(sample, gpu: lastGPUReading)
        }
        let rectInWindow = button.convert(button.bounds, to: nil)
        let rectOnScreen = window.convertToScreen(rectInWindow)
        let size = hoverPanel.frame.size
        var origin = NSPoint(
            x: rectOnScreen.midX - size.width / 2,
            y: rectOnScreen.minY - size.height - 4
        )
        if let visible = (window.screen ?? NSScreen.main)?.visibleFrame {
            origin.x = min(max(origin.x, visible.minX + 6), visible.maxX - size.width - 6)
            origin.y = max(origin.y, visible.minY + 6)
        }
        hoverPanel.setFrameOrigin(origin)
        hoverPanel.orderFront(nil)
    }

    @objc func mouseExited(with event: NSEvent) {
        hoverPanel?.orderOut(nil)
    }

    @objc private func togglePopover() {
        hoverPanel?.orderOut(nil)
        guard let popover, let button = statusItem?.button else { return }
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        popover.contentSize = NSSize(width: 420, height: 600)
        popover.behavior = PanelBusy.isBusy ? .applicationDefined : .transient
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    func popoverWillShow(_ notification: Notification) {
        panel?.beginUpdates()
    }

    func popoverDidShow(_ notification: Notification) {
        panel?.panelDidShow()
    }

    func popoverDidClose(_ notification: Notification) {
        panel?.endUpdates()
    }

    deinit {
        if let metricsObserver {
            NotificationCenter.default.removeObserver(metricsObserver)
        }
    }
}
