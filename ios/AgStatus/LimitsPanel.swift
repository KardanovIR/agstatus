//
//  LimitsPanel.swift
//  AgStatus
//
//  The agents' plan limits on the iPad's kanban board: one panel across all
//  three columns, one row per agent. The rules are in docs/design/ipad-kanban.md.
//

import SwiftUI

/// Every agent's limits in one panel, a row each, above the kanban's columns.
///
/// Handed only what it draws and made with `.equatable()`, as `HeadRows` is:
/// a hook event that changes none of it does not run it.
struct LimitsPanel: View, Equatable {
    let heads: [AgentSummary]
    /// The board's width inside its gutters.
    let width: CGFloat
    /// The Dynamic Type factor: 1 at the default text size.
    let scale: CGFloat
    let now: Date

    var body: some View {
        // Placeholder until the panel is built.
        Color.clear.frame(width: width, height: 1)
    }
}
