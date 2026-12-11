import AppKit
import Foundation

/// Draws a small line chart. No third-party code.
enum Spark {
    static func draw(values: [Double], in rect: NSRect, color: NSColor, filled: Bool, lineWidth: CGFloat) {
        guard values.count > 1, rect.width > 1, rect.height > 1 else { return }
        let points = Array(values.suffix(120))
        let step = rect.width / CGFloat(max(points.count - 1, 1))
        let path = NSBezierPath()
        path.lineWidth = lineWidth
        path.lineJoinStyle = .round
        path.lineCapStyle = .round

        for (index, value) in points.enumerated() {
            let x = rect.minX + CGFloat(index) * step
            let y = rect.minY + CGFloat(max(0, min(1, value))) * rect.height
            if index == 0 {
                path.move(to: NSPoint(x: x, y: y))
            } else {
                path.line(to: NSPoint(x: x, y: y))
            }
        }

        if filled {
            let area = path.copy() as! NSBezierPath
            area.line(to: NSPoint(x: rect.maxX, y: rect.minY))
            area.line(to: NSPoint(x: rect.minX, y: rect.minY))
            area.close()
            color.withAlphaComponent(0.10).setFill()
            area.fill()
        }
        color.setStroke()
        path.stroke()
    }
}

/// Sparkline view for the popover cards.
final class SparklineView: NSView {
    var values: [Double] = [] {
        didSet { needsDisplay = true }
    }
    var color: NSColor = .systemBlue {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        Spark.draw(values: values, in: bounds.insetBy(dx: 1, dy: 2), color: color, filled: true, lineWidth: 1.4)
    }

    override func isAccessibilityElement() -> Bool { false }
}

/// Compact CPU, RAM, GPU and disk graphs drawn in the menu bar.
final class MetricBarView: NSView {
    private var cpuPercent: Double = 0
    private var ramPercent: Double = 0
    private var gpuPercent: Double?
    private var diskFree: UInt64 = 0
    private var diskTotal: UInt64 = 0
    private var cpuHistory: [Double] = []
    private var ramHistory: [Double] = []
    private var gpuHistory: [Double] = []
    private var diskHistory: [Double] = []
    private var observer: NSObjectProtocol?
    private var prefsObserver: NSObjectProtocol?
    private var lastAccessibilitySignature = ""
    private let prefs = BarPreferences.shared

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        observer = NotificationCenter.default.addObserver(
            forName: .metricsDidUpdate, object: nil, queue: .main
        ) { [weak self] notification in
            guard let sample = notification.object as? MetricSample else { return }
            self?.apply(sample)
        }
        prefsObserver = NotificationCenter.default.addObserver(
            forName: BarPreferences.didChange, object: nil, queue: .main
        ) { [weak self] _ in
            self?.preferencesChanged()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not supported")
    }

    deinit {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
        if let prefsObserver {
            NotificationCenter.default.removeObserver(prefsObserver)
        }
    }

    private func preferencesChanged() {
        symbols.removeAll()
        textWidths.removeAll()
        needsDisplay = true
        updateWidth()
    }

    /// Let clicks go to the status item button.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    // MARK: - Accessibility

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? { t("MacCleanerBar: CPU, RAM, GPU y disco") }

    override func accessibilityValue() -> Any? {
        groups.map { "\($0.metric.title) \($0.text)" }.joined(separator: ", ")
    }

    /// Asks for a new status item width when the text needs more room.
    var onWidthChange: ((CGFloat) -> Void)?
    private var lastWidth: CGFloat = 0

    private static let barFont = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .semibold)
    private static let iconWidth: CGFloat = 12
    private static let graphWidth: CGFloat = 15
    private static let gapAfterIcon: CGFloat = 2
    private static let gapAfterLabel: CGFloat = 3
    private static let gapAfterGraph: CGFloat = 3
    private static let gapAfterText: CGFloat = 4
    /// Button insets (2 + 2) plus the left and right margins of the drawing.
    private static let outerInset: CGFloat = 7

    /// Room kept for each number: one digit more than the usual two,
    /// so a value like 47 or 83 never moves the item. If some value ever
    /// reaches 100, the slot grows once to three digits and stays there.
    private var numberTemplate = "99%"

    private var textAttributes: [NSAttributedString.Key: Any] {
        [.font: Self.barFont, .foregroundColor: NSColor.labelColor]
    }

    /// Each metric keeps its own colour in the bar, the same one its graph
    /// uses, so the user can tell CPU from RAM without reading the label.
    private func textAttributes(for color: NSColor) -> [NSAttributedString.Key: Any] {
        [.font: Self.barFont, .foregroundColor: color]
    }

    /// Icons and text widths are cached: they repeat every second.
    private var symbols: [String: NSImage] = [:]
    private var textWidths: [String: CGFloat] = [:]

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        symbols.removeAll()
        textWidths.removeAll()
        needsDisplay = true
        updateWidth()
    }

    /// Resize the status item so the longest value always fits.
    /// The new length is sent on the next run loop pass: changing it from
    /// inside a layout pass makes AppKit lay out the bar again while it is
    /// still laying out (the "layoutSubtreeIfNeeded" warning in the log).
    private func updateWidth() {
        let width = requiredWidth()
        guard abs(width - lastWidth) > 0.5 else { return }
        lastWidth = width
        guard !widthUpdatePending else { return }
        widthUpdatePending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.widthUpdatePending = false
            self.onWidthChange?(self.lastWidth)
        }
    }

    private var widthUpdatePending = false

    /// Grow the number slot once if any value reaches three digits.
    private func upgradeSlotIfNeeded() {
        guard numberTemplate == "99%" else { return }
        let values = [cpuPercent, ramPercent, gpuPercent ?? 0, diskUsedPercent]
        if values.contains(where: { Int($0.rounded()) >= 100 }) {
            numberTemplate = "100%"
        }
    }

    private func textWidth(_ text: String) -> CGFloat {
        if let cached = textWidths[text] { return cached }
        let width = (text as NSString).size(withAttributes: textAttributes).width
        textWidths[text] = width
        return width
    }

    private func symbol(_ name: String, color: BarColor) -> NSImage? {
        let key = "\(name)|\(color.rawValue)"
        if let cached = symbols[key] { return cached }
        guard let image = Self.makeSymbol(name, color: color.color) else { return nil }
        symbols[key] = image
        return image
    }

    private func apply(_ sample: MetricSample) {
        cpuPercent = sample.cpuPercent
        ramPercent = sample.ramPercent
        diskFree = sample.diskFree
        diskTotal = sample.diskTotal
        cpuHistory.append(min(1, sample.cpuPercent / 100))
        ramHistory.append(min(1, sample.ramPercent / 100))
        if let gpu = sample.gpuPercent {
            gpuPercent = gpu
            gpuHistory.append(min(1, gpu / 100))
        }
        if sample.diskTotal > 0 {
            diskHistory.append(min(1, 1 - Double(sample.diskFree) / Double(sample.diskTotal)))
        }
        while cpuHistory.count > 120 { cpuHistory.removeFirst() }
        while ramHistory.count > 120 { ramHistory.removeFirst() }
        while gpuHistory.count > 120 { gpuHistory.removeFirst() }
        while diskHistory.count > 120 { diskHistory.removeFirst() }

        upgradeSlotIfNeeded()
        updateWidth()
        needsDisplay = true

        // Speak only when a rounded value changes, not once per second.
        let signature = "\(Int(cpuPercent.rounded()))-\(Int(ramPercent.rounded()))-"
            + "\(gpuPercent.map { Int($0.rounded()) } ?? -1)-\(Int(diskUsedPercent.rounded()))"
        if signature != lastAccessibilitySignature {
            lastAccessibilitySignature = signature
            NSAccessibility.post(element: self, notification: .valueChanged)
        }
    }

    struct MetricGroup {
        let metric: BarMetric
        let icon: String
        let history: [Double]
        let text: String
        let color: NSColor
    }

    /// Width that fits the parts the user has chosen, with the button
    /// insets included so nothing is clipped. It does not depend on the
    /// current readings, so the item never moves.
    private func requiredWidth() -> CGFloat {
        let slotWidth = textWidth(numberTemplate)
        var total = Self.outerInset
        for group in groups {
            if prefs.showsIcons { total += Self.iconWidth + Self.gapAfterIcon }
            if prefs.showsLabels { total += textWidth(group.metric.title) + Self.gapAfterLabel }
            if prefs.showsGraphs { total += Self.graphWidth + Self.gapAfterGraph }
            if prefs.showsNumbers { total += max(slotWidth, textWidth(group.text)) + Self.gapAfterText }
        }
        return ceil(total)
    }

    private var groups: [MetricGroup] {
        BarMetric.allCases.filter { prefs.isEnabled($0) }.map(group(for:))
    }

    private func group(for metric: BarMetric) -> MetricGroup {
        let color = prefs.color(for: metric).color
        switch metric {
        case .cpu:
            return MetricGroup(metric: .cpu, icon: "cpu", history: cpuHistory,
                               text: "\(Int(cpuPercent.rounded()))%", color: color)
        case .ram:
            return MetricGroup(metric: .ram, icon: "memorychip", history: ramHistory,
                               text: "\(Int(ramPercent.rounded()))%", color: color)
        case .gpu:
            return MetricGroup(metric: .gpu, icon: "display", history: gpuHistory,
                               text: gpuPercent.map { "\(Int($0.rounded()))%" } ?? "—",
                               color: color)
        case .disk:
            return MetricGroup(metric: .disk, icon: "internaldrive", history: diskHistory,
                               text: diskUsedText, color: color)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let height = bounds.height
        let graphHeight: CGFloat = 9
        let iconHeight: CGFloat = 10
        var x: CGFloat = 1

        for group in groups {
            let attributes = textAttributes(for: group.color)
            if prefs.showsIcons, let icon = symbol(group.icon, color: prefs.color(for: group.metric)) {
                icon.draw(
                    in: NSRect(x: x, y: (height - iconHeight) / 2, width: Self.iconWidth, height: iconHeight),
                    from: .zero,
                    operation: .sourceOver,
                    fraction: 1
                )
                x += Self.iconWidth + Self.gapAfterIcon
            }

            if prefs.showsLabels {
                let label = group.metric.title as NSString
                label.draw(
                    at: NSPoint(x: x, y: (height - label.size(withAttributes: attributes).height) / 2),
                    withAttributes: attributes
                )
                x += textWidth(group.metric.title) + Self.gapAfterLabel
            }

            if prefs.showsGraphs {
                Spark.draw(
                    values: group.history,
                    in: NSRect(x: x, y: (height - graphHeight) / 2, width: Self.graphWidth, height: graphHeight),
                    color: group.color,
                    filled: false,
                    lineWidth: 1.1
                )
                x += Self.graphWidth + Self.gapAfterGraph
            }

            if prefs.showsNumbers {
                let text = group.text as NSString
                text.draw(
                    at: NSPoint(x: x, y: (height - text.size(withAttributes: attributes).height) / 2),
                    withAttributes: attributes
                )
                // The number keeps its slot width, so nothing moves.
                x += max(textWidth(numberTemplate), textWidth(group.text)) + Self.gapAfterText
            }
        }
    }

    /// Small SF Symbol filled with one colour.
    private static func makeSymbol(_ name: String, color: NSColor = .labelColor) -> NSImage? {
        guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil),
              let configured = base.withSymbolConfiguration(
                NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
              )
        else { return nil }
        return NSImage(size: configured.size, flipped: false) { rect in
            configured.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
    }

    /// Share of the disk in use, from 0 to 100.
    private var diskUsedPercent: Double {
        guard diskTotal > 0 else { return 0 }
        return max(0, min(1, 1 - Double(diskFree) / Double(diskTotal))) * 100
    }

    /// Share of the disk in use, for example "85%".
    private var diskUsedText: String {
        guard diskTotal > 0 else { return "—" }
        return "\(Int(diskUsedPercent.rounded()))%"
    }
}

/// One metric card inside the popover.
final class MetricCardView: NSView {
    private let titleLabel = NSTextField(labelWithString: "")
    private let valueLabel = NSTextField(labelWithString: "—")
    private let detailLabel = NSTextField(labelWithString: "")
    let graph = SparklineView()

    init(title: String, color: NSColor) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: 10, weight: .semibold)
        titleLabel.textColor = .secondaryLabelColor

        valueLabel.font = .monospacedDigitSystemFont(ofSize: 22, weight: .semibold)

        detailLabel.font = .systemFont(ofSize: 10)
        detailLabel.textColor = .secondaryLabelColor

        graph.color = color
        graph.translatesAutoresizingMaskIntoConstraints = false

        let top = NSStackView(views: [titleLabel, NSView(), valueLabel])
        top.orientation = .horizontal
        top.alignment = .firstBaseline
        top.spacing = 6

        let stack = NSStackView(views: [top, graph, detailLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 3
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            top.widthAnchor.constraint(equalTo: stack.widthAnchor),
            graph.widthAnchor.constraint(equalTo: stack.widthAnchor),
            graph.heightAnchor.constraint(equalToConstant: 44),
            detailLabel.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not supported")
    }

    func update(value: String, detail: String, history: [Double]) {
        valueLabel.stringValue = value
        detailLabel.stringValue = detail
        graph.values = history
    }
}

/// Detail of each metric, shown when the mouse rests on the bar item.
final class HoverDetailsView: NSView {
    private let cpuValue = NSTextField(labelWithString: "—")
    private let ramValue = NSTextField(labelWithString: "—")
    private let gpuValue = NSTextField(labelWithString: "—")
    private let diskValue = NSTextField(labelWithString: "—")
    private let coreCount = ProcessInfo.processInfo.processorCount

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        let stack = NSStackView(views: [
            Self.row(title: "CPU", value: cpuValue),
            Self.row(title: "RAM", value: ramValue),
            Self.row(title: "GPU", value: gpuValue),
            Self.row(title: t("Disco").uppercased(), value: diskValue)
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 5
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 11),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -11),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 9),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -9)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("not supported")
    }

    private static func row(title: String, value: NSTextField) -> NSView {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 10, weight: .semibold)
        label.textColor = .secondaryLabelColor
        label.widthAnchor.constraint(equalToConstant: 42).isActive = true

        value.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        value.setContentCompressionResistancePriority(.required, for: .horizontal)

        let row = NSStackView(views: [label, value])
        row.orientation = .horizontal
        row.alignment = .firstBaseline
        row.spacing = 8
        return row
    }

    /// With the panel closed the GPU is read every four seconds,
    /// so the last reading is passed in.
    func update(_ sample: MetricSample, gpu: Double?) {
        cpuValue.stringValue = String(format: t("%@ · %d núcleos"),
                                      "\(Int(sample.cpuPercent.rounded())) %", coreCount)

        ramValue.stringValue = String(format: t("%@ de %@ · %d %%"),
                                      MetricSample.formatBytes(sample.ramUsed),
                                      MetricSample.formatBytes(sample.ramTotal),
                                      Int(sample.ramPercent.rounded()))

        if let gpu {
            gpuValue.stringValue = String(format: t("%d %% de uso"), Int(gpu.rounded()))
        } else {
            gpuValue.stringValue = t("Sin lectura")
        }

        if sample.diskTotal > 0 {
            let used = sample.diskTotal - min(sample.diskFree, sample.diskTotal)
            let usedPercent = Double(used) / Double(sample.diskTotal) * 100
            diskValue.stringValue = String(format: t("%@ usados · %@ libres · %d %%"),
                                           MetricSample.formatBytes(used),
                                           MetricSample.formatBytes(sample.diskFree),
                                           Int(usedPercent.rounded()))
        } else {
            diskValue.stringValue = t("Sin lectura")
        }
    }
}

/// Floating panel for the hover details. It never takes clicks.
final class HoverDetailsPanel: NSPanel {
    let details = HoverDetailsView(frame: NSRect(x: 0, y: 0, width: 290, height: 92))

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 290, height: 92),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .statusBar
        ignoresMouseEvents = true
        isFloatingPanel = true
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]

        let effect = NSVisualEffectView()
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 9
        effect.layer?.masksToBounds = true

        details.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(details)
        NSLayoutConstraint.activate([
            details.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            details.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            details.topAnchor.constraint(equalTo: effect.topAnchor),
            details.bottomAnchor.constraint(equalTo: effect.bottomAnchor)
        ])
        contentView = effect
    }
}

/// The options menu of the bar. It is built in one place so the button and the
/// terminal flag `--color-barra` use exactly the same items and actions.
enum BarOptionsMenu {
    static func make() -> NSMenu {
        let prefs = BarPreferences.shared
        let menu = NSMenu()

        let header = NSMenuItem(title: t("Mostrar en la barra"), action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        for metric in BarMetric.allCases {
            let item = ClosureMenuItem(title: metric.title) {
                BarPreferences.shared.toggle(metric)
            }
            item.state = prefs.isEnabled(metric) ? .on : .off
            item.isEnabled = prefs.isEnabled(metric) ? prefs.enabledMetrics.count > 1 : true
            menu.addItem(item)
        }

        menu.addItem(.separator())
        addToggle(to: menu, title: t("Iconos"), on: prefs.showsIcons) {
            BarPreferences.shared.setIcons($0)
        }
        addToggle(to: menu, title: t("Nombres"), on: prefs.showsLabels) {
            BarPreferences.shared.setLabels($0)
        }
        addToggle(to: menu, title: t("Gráficos"), on: prefs.showsGraphs) {
            BarPreferences.shared.setGraphs($0)
        }
        addToggle(to: menu, title: t("Números"), on: prefs.showsNumbers) {
            BarPreferences.shared.setNumbers($0)
        }

        menu.addItem(.separator())
        let colorHeader = NSMenuItem(title: t("Color de cada métrica"), action: nil, keyEquivalent: "")
        colorHeader.isEnabled = false
        menu.addItem(colorHeader)

        for metric in BarMetric.allCases {
            let entry = NSMenuItem(title: metric.title, action: nil, keyEquivalent: "")
            let colors = NSMenu()
            for color in BarColor.allCases {
                let item = ClosureMenuItem(title: color.title) {
                    BarPreferences.shared.setColor(color, for: metric)
                }
                item.state = prefs.color(for: metric) == color ? .on : .off
                colors.addItem(item)
            }
            entry.submenu = colors
            menu.addItem(entry)
        }

        return menu
    }

    private static func addToggle(to menu: NSMenu, title: String, on: Bool, handler: @escaping (Bool) -> Void) {
        let item = ClosureMenuItem(title: title) { handler(!on) }
        item.state = on ? .on : .off
        menu.addItem(item)
    }

    /// Runs the action of the colour item, the same one a click runs.
    @discardableResult
    static func choose(metric: BarMetric, color: BarColor) -> Bool {
        let menu = make()
        for item in menu.items where item.title == metric.title && item.submenu != nil {
            guard let submenu = item.submenu else { continue }
            for entry in submenu.items where entry.title == color.title {
                guard let item = entry as? ClosureMenuItem else { return false }
                item.trigger()
                return true
            }
        }
        return false
    }

    /// Text tree of the menu, for the terminal.
    static func describe() -> String {
        let menu = make()
        var lines: [String] = []
        for item in menu.items {
            if item.isSeparatorItem {
                lines.append("---")
                continue
            }
            let mark = item.state == .on ? "[x]" : "[ ]"
            lines.append("\(mark) \(item.title)")
            guard let submenu = item.submenu else { continue }
            for entry in submenu.items {
                let subMark = entry.state == .on ? "[x]" : "[ ]"
                lines.append("      \(subMark) \(entry.title)")
            }
        }
        return lines.joined(separator: "\n")
    }
}

/// The Monitor tab.
final class MonitorViewController: NSViewController {
    private let cpuCard = MetricCardView(title: "CPU", color: .systemBlue)
    private let ramCard = MetricCardView(title: "RAM", color: .systemPurple)
    private let gpuCard = MetricCardView(title: "GPU", color: .systemGreen)
    private let diskCard = MetricCardView(title: t("Disco").uppercased(), color: .systemOrange)
    private let statusLabel = NSTextField(labelWithString: t("Leyendo…"))
    private lazy var settingsButton = ClosureButton(
        symbol: "slider.horizontal.3",
        tooltip: t("Opciones de la barra")
    ) { [weak self] button in
        self?.showBarOptions(from: button)
    }
    private var observer: NSObjectProtocol?
    private let coreCount = ProcessInfo.processInfo.processorCount

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 560))

        let title = NSTextField(labelWithString: t("Monitor en tiempo real"))
        title.font = .systemFont(ofSize: 15, weight: .bold)

        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor

        let header = NSStackView(views: [title, NSView(), statusLabel, settingsButton])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 6

        let stack = NSStackView(views: [header, cpuCard, ramCard, gpuCard, diskCard])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 10),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: root.bottomAnchor, constant: -10),
            header.widthAnchor.constraint(equalTo: stack.widthAnchor),
            cpuCard.widthAnchor.constraint(equalTo: stack.widthAnchor),
            ramCard.widthAnchor.constraint(equalTo: stack.widthAnchor),
            gpuCard.widthAnchor.constraint(equalTo: stack.widthAnchor),
            diskCard.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])

        view = root

        observer = NotificationCenter.default.addObserver(
            forName: .metricsDidUpdate, object: nil, queue: .main
        ) { [weak self] notification in
            guard let self, self.isViewLoaded, self.view.window != nil,
                  let sample = notification.object as? MetricSample else { return }
            self.updateSamplingState()
            self.render(sample)
        }

        if let latest = MetricsEngine.shared.latest {
            render(latest)
        }
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        updateSamplingState()
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        updateSamplingState()
    }

    /// Ask for GPU readings only while this tab is on screen.
    func updateSamplingState() {
        let active = isViewLoaded && view.window != nil && !view.isHidden
        MetricsEngine.shared.samplesGPU = active
    }

    deinit {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    /// Menu with the display options of the menu bar item.
    private func showBarOptions(from button: NSButton) {
        let menu = BarOptionsMenu.make()
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 2), in: button)
    }

    private func render(_ sample: MetricSample) {
        let history = MetricsEngine.shared.history
        // One pass over the history for all four graphs.
        var cpuHistory: [Double] = []
        var ramHistory: [Double] = []
        var gpuHistory: [Double] = []
        var diskHistory: [Double] = []
        let count = history.count
        cpuHistory.reserveCapacity(count)
        ramHistory.reserveCapacity(count)
        gpuHistory.reserveCapacity(count)
        diskHistory.reserveCapacity(count)
        for past in history {
            cpuHistory.append(min(1, past.cpuPercent / 100))
            ramHistory.append(min(1, past.ramPercent / 100))
            if let gpu = past.gpuPercent {
                gpuHistory.append(min(1, gpu / 100))
            }
            if past.diskTotal > 0 {
                diskHistory.append(Double(past.diskFree) / Double(past.diskTotal))
            }
        }

        cpuCard.update(
            value: "\(Int(sample.cpuPercent.rounded())) %",
            detail: String(format: t("%d núcleos · usuario + sistema"), coreCount),
            history: cpuHistory
        )

        ramCard.update(
            value: "\(Int(sample.ramPercent.rounded())) %",
            detail: String(format: t("%@ de %@ · %@"),
                           MetricSample.formatBytes(sample.ramUsed),
                           MetricSample.formatBytes(sample.ramTotal),
                           sample.ramPressureText),
            history: ramHistory
        )

        if let gpu = gpuHistory.last {
            gpuCard.update(
                value: "\(Int((gpu * 100).rounded())) %",
                detail: t("Uso global de la GPU"),
                history: gpuHistory
            )
        } else {
            gpuCard.update(value: "—", detail: t("Sin lectura de GPU"), history: [])
        }

        diskCard.update(
            value: MetricSample.formatBytes(sample.diskFree),
            detail: String(format: t("libres de %@ · %d %% usado"),
                           MetricSample.formatBytes(sample.diskTotal),
                           Int(sample.diskUsedPercent.rounded())),
            history: diskHistory
        )

        statusLabel.stringValue = DateFormatter.localizedString(
            from: sample.date, dateStyle: .none, timeStyle: .medium
        )
    }
}
