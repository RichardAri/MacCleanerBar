import AppKit
import Foundation

/// A metric that can appear in the menu bar.
enum BarMetric: String, CaseIterable, Hashable {
    case cpu
    case ram
    case gpu
    case disk

    var title: String {
        switch self {
        case .cpu: return "CPU"
        case .ram: return "RAM"
        case .gpu: return "GPU"
        case .disk: return t("Disco")
        }
    }

    /// Colour used until the user picks another one.
    var defaultBarColor: BarColor {
        switch self {
        case .cpu: return .orange
        case .ram: return .purple
        case .gpu: return .green
        case .disk: return .teal
        }
    }
}

/// Colours offered for each metric. The name is what gets saved.
enum BarColor: String, CaseIterable, Hashable {
    case orange
    case purple
    case green
    case teal
    case blue
    case red
    case pink
    case yellow
    case gray

    var title: String {
        switch self {
        case .orange: return t("Naranja")
        case .purple: return t("Morado")
        case .green: return t("Verde")
        case .teal: return t("Turquesa")
        case .blue: return t("Azul")
        case .red: return t("Rojo")
        case .pink: return t("Rosa")
        case .yellow: return t("Amarillo")
        case .gray: return t("Gris")
        }
    }

    var color: NSColor {
        switch self {
        case .orange: return .systemOrange
        case .purple: return .systemPurple
        case .green: return .systemGreen
        case .teal: return .systemTeal
        case .blue: return .systemBlue
        case .red: return .systemRed
        case .pink: return .systemPink
        case .yellow: return .systemYellow
        case .gray: return .systemGray
        }
    }
}

/// What the menu bar item shows. Saved in UserDefaults, so it survives a restart.
final class BarPreferences {
    static let shared = BarPreferences()
    static let didChange = Notification.Name("MacCleanerBar.barPreferencesDidChange")

    private enum Key {
        static let icons = "bar.showsIcons"
        static let labels = "bar.showsLabels"
        static let graphs = "bar.showsGraphs"
        static let numbers = "bar.showsNumbers"
        static let metrics = "bar.metrics"
        static let colors = "bar.colors"
    }

    private let defaults: UserDefaults

    private(set) var showsIcons: Bool
    private(set) var showsLabels: Bool
    private(set) var showsGraphs: Bool
    private(set) var showsNumbers: Bool
    private(set) var enabledMetrics: Set<BarMetric>
    /// Only the metrics the user changed. The rest use their default colour.
    private(set) var chosenColors: [BarMetric: BarColor]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Key.icons: true,
            Key.labels: false,
            Key.graphs: true,
            Key.numbers: true,
            Key.metrics: BarMetric.allCases.map { $0.rawValue }
        ])
        showsIcons = defaults.bool(forKey: Key.icons)
        showsLabels = defaults.bool(forKey: Key.labels)
        showsGraphs = defaults.bool(forKey: Key.graphs)
        showsNumbers = defaults.bool(forKey: Key.numbers)

        let stored = defaults.stringArray(forKey: Key.metrics) ?? []
        let parsed = Set(stored.compactMap { BarMetric(rawValue: $0) })
        enabledMetrics = parsed.isEmpty ? Set(BarMetric.allCases) : parsed

        let storedColors = (defaults.dictionary(forKey: Key.colors) as? [String: String]) ?? [:]
        chosenColors = [:]
        for (metricName, colorName) in storedColors {
            guard let metric = BarMetric(rawValue: metricName),
                  let color = BarColor(rawValue: colorName) else { continue }
            chosenColors[metric] = color
        }
        normalize()
    }

    func isEnabled(_ metric: BarMetric) -> Bool {
        enabledMetrics.contains(metric)
    }

    /// The last metric cannot be turned off: the item would be empty.
    func toggle(_ metric: BarMetric) {
        if enabledMetrics.contains(metric) {
            guard enabledMetrics.count > 1 else { return }
            enabledMetrics.remove(metric)
        } else {
            enabledMetrics.insert(metric)
        }
        persist()
    }

    func setIcons(_ value: Bool) {
        showsIcons = value
        persist()
    }

    func setLabels(_ value: Bool) {
        showsLabels = value
        persist()
    }

    func setGraphs(_ value: Bool) {
        showsGraphs = value
        persist()
    }

    func setNumbers(_ value: Bool) {
        showsNumbers = value
        persist()
    }

    func color(for metric: BarMetric) -> BarColor {
        chosenColors[metric] ?? metric.defaultBarColor
    }

    func setColor(_ color: BarColor, for metric: BarMetric) {
        chosenColors[metric] = color
        persist()
    }

    /// At least one metric and one element must stay visible.
    private func normalize() {
        if enabledMetrics.isEmpty {
            enabledMetrics = [.cpu]
        }
        if !showsIcons && !showsLabels && !showsGraphs && !showsNumbers {
            showsNumbers = true
        }
    }

    private func persist() {
        normalize()
        defaults.set(showsIcons, forKey: Key.icons)
        defaults.set(showsLabels, forKey: Key.labels)
        defaults.set(showsGraphs, forKey: Key.graphs)
        defaults.set(showsNumbers, forKey: Key.numbers)
        defaults.set(enabledMetrics.map { $0.rawValue }.sorted(), forKey: Key.metrics)
        var colorValues: [String: String] = [:]
        for (metric, color) in chosenColors {
            colorValues[metric.rawValue] = color.rawValue
        }
        defaults.set(colorValues, forKey: Key.colors)
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }
}
