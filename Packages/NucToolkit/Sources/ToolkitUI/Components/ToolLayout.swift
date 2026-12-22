import SwiftUI

extension EnvironmentValues {
    /// Width available to a tool, measured outside the navigation stack so that it is known before the tool's first
    /// layout. 0 where nobody measured it.
    @Entry var toolWidth: CGFloat = 0
}

/// Column of a section when the window is wide enough for two.
enum ToolColumn { case main, side }

extension ContainerValues {
    @Entry var toolColumn: ToolColumn = .main
}

extension View {
    /// Puts a section of a `ToolList` in the narrow second column on wide windows (Mac, iPad in landscape), like an
    /// inspector: inputs and reference values there, results and plots in the main column. On narrow windows the
    /// sections keep their written order. A screen that marks no section stays in one column.
    func sideColumn() -> some View { containerValue(\.toolColumn, .side) }

    /// Height of a plot: `height`, or half as much again where the main column is wide.
    func plotHeight(_ height: CGFloat) -> some View { modifier(PlotHeight(height: height)) }

    /// Measures the width for `toolWidth`; apply it outside the `NavigationStack` of a tool.
    func measuringToolWidth() -> some View { modifier(ToolWidthReader()) }
}

private struct ToolWidthReader: ViewModifier {
    @State private var width: CGFloat = 0
    func body(content: Content) -> some View {
        content.environment(\.toolWidth, width)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

private struct PlotHeight: ViewModifier {
    let height: CGFloat
    @Environment(\.toolWidth) private var width
    func body(content: Content) -> some View {
        content.frame(height: width >= ToolLayout.twoColumns ? height * 1.4 : height)
    }
}

enum ToolLayout {
    /// From this width a tool with side sections shows two columns.
    static let twoColumns: CGFloat = 940
    /// Beyond this the two columns stop growing and sit in the middle.
    static let maximum: CGFloat = 1400
}

/// Scrolling container of the tool screens. iOS: an inset grouped `List`. Mac: a grouped `Form`, the System Settings
/// look, whose sections lay out their own content, so long footers wrap (macOS lists give a footer one line) and
/// fields line up like a Mac inspector. Wide windows show the sections marked `sideColumn()` in a second column.
struct ToolList<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.toolWidth) private var measured
    /// Fallback where the environment has no width, as in pages pushed on the Mac.
    @State private var ownWidth: CGFloat = 0
    private var width: CGFloat { measured > 0 ? measured : ownWidth }

    var body: some View {
        columns
            .environment(\.toolWidth, width)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { ownWidth = $0 }
    }

    @ViewBuilder private var columns: some View {
        if width >= ToolLayout.twoColumns {
            Group(sections: content) { sections in
                let side = sections.count { $0.containerValues.toolColumn == .side }
                if side == 0 || side == sections.count {
                    list { content }
                } else {
                    HStack(spacing: 0) {
                        list { column(.main) }
                        list { column(.side) }.frame(width: width >= 1300 ? 460 : 400)
                    }
                    // The single-column margins of `readableContentWidth` would apply to each column.
                    .contentMargins(.horizontal, 16, for: .scrollContent)
                    .frame(maxWidth: ToolLayout.maximum)
                    .frame(maxWidth: .infinity)
                }
            }
        } else {
            list { content }
        }
    }

    /// Taken apart again inside each list: rows get their styles (trailing values, switches) from the form they are
    /// created in.
    private func column(_ column: ToolColumn) -> some View {
        Group(sections: content) { sections in
            ForEach(sections.filter { $0.containerValues.toolColumn == column }) { s in
                // An empty header would still take its height.
                if s.header.isEmpty {
                    Section { s.content } footer: { s.footer }
                } else {
                    Section { s.content } header: { s.header } footer: { s.footer }
                }
            }
        }
    }

    @ViewBuilder private func list(@ViewBuilder _ content: () -> some View) -> some View {
        #if os(macOS)
        Form { content() }.formStyle(.grouped)
        #else
        List { content() }
        #endif
    }
}
