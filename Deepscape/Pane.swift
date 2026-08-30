//
//  Pane.swift
//  Deepscape
//
//  Recursive layout model for split views. A window's content is a tree of
//  panes: a `split` divides space between child panes, while a `tabGroup` is a
//  self-contained "mini-window" with its own tab bar and set of tabs.
//
//  See docs/internal/split-views-plan.md for the full design.
//

import Foundation

/// How a split arranges its child panes.
///
/// `horizontal` places panes side by side (left→right); ratios divide the width.
/// `vertical` stacks panes (top→bottom); ratios divide the height.
enum PaneOrientation: String, Codable {
    case horizontal
    case vertical
}

/// Parsed layout of a pane, decoded from a window config.
///
/// A pane node is exactly one of:
/// - `{ "split": { "orientation": …, "ratios": [Double]?, "panes": [PaneConfig] } }`
/// - `{ "tabs": [TabConfig], "selected": Int?, "toolbarHidden": Bool?, "toolbarStyle": String? }`
indirect enum PaneConfig: Codable, Equatable {
    case split(SplitConfig)
    case tabGroup(TabGroupConfig)

    struct SplitConfig: Codable, Equatable {
        var orientation: PaneOrientation
        /// Initial size fractions per child. Optional — equal split when omitted or
        /// mismatched in count. Live divider drags override these in memory only.
        var ratios: [Double]?
        var panes: [PaneConfig]
    }

    struct TabGroupConfig: Codable, Equatable {
        var tabs: [WindowConfig.TabConfig]
        /// Index of the initially selected tab. Defaults to 0.
        var selected: Int?
        /// Per-pane chrome overrides. When nil, inherit the window-level default.
        var toolbarHidden: Bool?
        var toolbarStyle: ToolbarStyle?
        var toolbarPosition: ToolbarPosition?
        var toolbarWidth: Double?
    }

    private enum CodingKeys: String, CodingKey {
        case split
        case tabs, selected, toolbarHidden, toolbarStyle, toolbarPosition, toolbarWidth
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let split = try container.decodeIfPresent(SplitConfig.self, forKey: .split) {
            self = .split(split)
        } else {
            // A tab-group node: reuse the existing `tabs` array shape at any level.
            let tabs = try container.decodeIfPresent([WindowConfig.TabConfig].self, forKey: .tabs) ?? []
            let selected = try container.decodeIfPresent(Int.self, forKey: .selected)
            let toolbarHidden = try container.decodeIfPresent(Bool.self, forKey: .toolbarHidden)
            let toolbarStyle = try container.decodeIfPresent(ToolbarStyle.self, forKey: .toolbarStyle)
            let toolbarPosition = try container.decodeIfPresent(ToolbarPosition.self, forKey: .toolbarPosition)
            let toolbarWidth = try container.decodeIfPresent(Double.self, forKey: .toolbarWidth)
            self = .tabGroup(TabGroupConfig(
                tabs: tabs, selected: selected,
                toolbarHidden: toolbarHidden, toolbarStyle: toolbarStyle,
                toolbarPosition: toolbarPosition,
                toolbarWidth: toolbarWidth
            ))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .split(let cfg):
            try container.encode(cfg, forKey: .split)
        case .tabGroup(let cfg):
            try container.encode(cfg.tabs, forKey: .tabs)
            try container.encodeIfPresent(cfg.selected, forKey: .selected)
            try container.encodeIfPresent(cfg.toolbarHidden, forKey: .toolbarHidden)
            try container.encodeIfPresent(cfg.toolbarStyle, forKey: .toolbarStyle)
            try container.encodeIfPresent(cfg.toolbarPosition, forKey: .toolbarPosition)
            try container.encodeIfPresent(cfg.toolbarWidth, forKey: .toolbarWidth)
        }
    }
}

extension PaneConfig {
    /// Every tab config in this pane tree, in depth-first order. Used for URL/path
    /// resolution and surface-lifecycle bookkeeping.
    var allTabs: [WindowConfig.TabConfig] {
        switch self {
        case .tabGroup(let cfg):
            return cfg.tabs
        case .split(let cfg):
            return cfg.panes.flatMap { $0.allTabs }
        }
    }

    /// Returns a copy of this pane tree with `transform` applied to every tab config.
    func mappingTabs(_ transform: (WindowConfig.TabConfig) -> WindowConfig.TabConfig) -> PaneConfig {
        switch self {
        case .tabGroup(var cfg):
            cfg.tabs = cfg.tabs.map(transform)
            return .tabGroup(cfg)
        case .split(var cfg):
            cfg.panes = cfg.panes.map { $0.mappingTabs(transform) }
            return .split(cfg)
        }
    }
}
