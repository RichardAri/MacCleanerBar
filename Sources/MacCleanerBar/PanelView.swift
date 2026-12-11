import AppKit
import Foundation

/// Root panel: Monitor, Inicio, Desinstalar and Espacio tabs.
final class PanelViewController: NSViewController {
    private let monitor = MonitorViewController()
    private let startup = StartupViewController()
    private let uninstall = UninstallViewController()
    private let space = SpaceViewController()
    private let selector = NSSegmentedControl(
        labels: [t("Monitor"), t("Inicio"), t("Desinstalar"), t("Espacio")],
        trackingMode: .selectOne,
        target: nil,
        action: nil
    )

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 600))
        view = root
        preferredContentSize = NSSize(width: 420, height: 600)

        selector.selectedSegment = 0
        selector.target = self
        selector.action = #selector(segmentChanged)
        selector.translatesAutoresizingMaskIntoConstraints = false
        selector.setAccessibilityLabel(t("Sección"))

        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false

        addChild(monitor)
        addChild(startup)
        addChild(uninstall)
        addChild(space)
        for child in [monitor.view, startup.view, uninstall.view, space.view] {
            child.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(child)
            NSLayoutConstraint.activate([
                child.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                child.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                child.topAnchor.constraint(equalTo: container.topAnchor),
                child.bottomAnchor.constraint(equalTo: container.bottomAnchor)
            ])
        }
        startup.view.isHidden = true
        uninstall.view.isHidden = true
        space.view.isHidden = true

        root.addSubview(selector)
        root.addSubview(container)

        NSLayoutConstraint.activate([
            selector.topAnchor.constraint(equalTo: root.topAnchor, constant: 10),
            selector.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            selector.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),

            container.topAnchor.constraint(equalTo: selector.bottomAnchor, constant: 8),
            container.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            container.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])
    }

    /// Called from the View menu. Index 0 is Monitor.
    func selectSection(_ index: Int) {
        guard (0...3).contains(index) else { return }
        selector.selectedSegment = index
        segmentChanged()
    }

    @objc private func segmentChanged() {
        let segment = selector.selectedSegment
        monitor.view.isHidden = segment != 0
        startup.view.isHidden = segment != 1
        uninstall.view.isHidden = segment != 2
        space.view.isHidden = segment != 3
        if segment == 1 {
            startup.beginUpdates()
        } else {
            startup.endUpdates()
        }
        // Sizes change while the panel is closed: measure again on arrival.
        if segment == 3 {
            space.refresh()
        }
        monitor.updateSamplingState()
    }

    func beginUpdates() {
        if selector.selectedSegment == 1 {
            startup.beginUpdates()
        }
        monitor.updateSamplingState()
    }

    func endUpdates() {
        startup.endUpdates()
        monitor.updateSamplingState()
    }

    func panelDidShow() {
        if selector.selectedSegment == 3 {
            space.refresh()
        }
        monitor.updateSamplingState()
    }
}
