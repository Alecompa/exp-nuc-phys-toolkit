import NucPhysKit
import SwiftUI

/// Home of the iPhone and iPad app: the reaction, what follows from it, and every tool.
struct ToolsHomeView: View {
    @Environment(Workbench.self) private var workbench
    @Namespace private var zoom
    @State private var path: [Route] = []
    @State private var query = ""
    @State private var editingSetup = false

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if query.isEmpty {
                        SetupCard()
                        FactsGrid()
                        ToolGrid(zoom: zoom)
                    } else {
                        SearchResults(search: ToolSearch(query), query: query) { query = "" }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 32)
                .frame(maxWidth: 1200)
                .frame(maxWidth: .infinity)
            }
            .background(Color.groupedBackground)
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle("Tools")
            .searchable(text: $query, prompt: "Tool, reaction or nuclide")
            .autocorrectionDisabled()
            .largeTitle()
            .keyboardDoneButton()
            .appDestinations(namespace: zoom)
            .sheet(isPresented: $editingSetup) { ReactionSetupSheet() }
        }
        .measuringToolWidth()
        #if DEBUG
        // Screenshot automation: GAMOW_OPEN_TOOL=<Tool raw value> opens a tool, GAMOW_OPEN_SETUP=1 the setup sheet.
        .onAppear {
            let env = ProcessInfo.processInfo.environment
            if path.isEmpty, let t = env["GAMOW_OPEN_TOOL"].flatMap(Tool.init(rawValue:)) { path = [.tool(t)] }
            if env["GAMOW_OPEN_SETUP"] == "1" { editingSetup = true }
        }
        #endif
    }
}

/// The overview on the Mac: the same reaction card and numbers; the tools are in the sidebar.
struct OverviewView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                SetupCard()
                FactsGrid()
            }
            .padding(20)
            .frame(maxWidth: 1200)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Overview")
    }
}

/// The current setup, a card like the numbers below it; only the size of the reaction sets it apart. Everything is edited in place; the
/// reaction's menu leads to the full setup sheet.
private struct SetupCard: View {
    @Environment(Workbench.self) private var workbench

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { reaction; Spacer(minLength: 0); BeamEnergyControl() }
                VStack(alignment: .leading, spacing: 10) { reaction; BeamEnergyControl() }
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)      // the control has to fit on one line
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    TargetChip()
                    if workbench.residualExcitation > 0 { FinalStateChip() }
                    if workbench.isUsingTargetMeanEnergy { MeanEnergyChip() }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color.cardBackground, in: .rect(cornerRadius: 18, style: .continuous))
        .animation(.smooth, value: workbench.reactionText)
    }

    private var reaction: some View {
        ReactionMenu(font: .system(.title, design: .rounded, weight: .bold))
    }
}

/// The numbers that answer "what about this reaction?"; each opens the tool that explains it.
private struct FactsGrid: View {
    @Environment(Workbench.self) private var workbench
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var measured: ReactionFact?

    var body: some View {
        let facts = ReactionFact.facts(workbench) + (measured.map { [$0] } ?? [])
        Group {
            if workbench.reaction == nil {
                SetupUnavailable(title: "No valid reaction", symbol: "atom",
                                 message: workbench.reactionError?.localizedDescription ?? "Enter a reaction to start.")
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 280 : 164), spacing: 10)], spacing: 10) {
                    ForEach(facts) { fact in
                        NavigationLink(value: Route.tool(fact.tool)) { FactTile(fact: fact) }
                            .buttonStyle(.plain)
                            .cardHoverEffect()
                    }
                }
            }
        }
        .task(id: workbench.reaction) {
            guard let r = workbench.reaction else { measured = nil; return }
            let index = await exforIndex()
            let found = await Task.detached(priority: .userInitiated) {
                let direct = index.datasets(for: r)
                return direct.isEmpty ? r.swappedBeamAndTarget.map { index.datasets(for: $0) } ?? [] : direct
            }.value
            if !Task.isCancelled { measured = .measured(found) }
        }
    }
}

private struct FactTile: View {
    let fact: ReactionFact

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Label { Text(fact.title) } icon: { Image(systemName: fact.tool.symbol).foregroundStyle(fact.tool.tint) }
                .font(.footnote.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(fact.value).font(.system(.title3, design: .rounded, weight: .semibold)).monospacedDigit()
                    .contentTransition(.numericText())
                Text(fact.unit).font(.footnote).foregroundStyle(.secondary)
            }
            .lineLimit(1).minimumScaleFactor(0.6)
            Text(fact.note).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.cardBackground, in: .rect(cornerRadius: 18, style: .continuous))
        .contentShape(.rect(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens \(fact.tool.title)")
    }
}

/// Every tool by category, pinned ones first.
private struct ToolGrid: View {
    let zoom: Namespace.ID
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Pinned tools, in order (raw values joined by commas).
    @AppStorage("tools.pinned") private var pinnedStore = "kinematics,stopping,yieldEstimate,spectrum"

    var body: some View {
        if !pinned.isEmpty { category("Pinned", "pin.fill", .accent, pinned, isPins: true) }
        ForEach(ToolCatalog.sections) { s in category(s.title, s.symbol, s.tint, s.tools, isPins: false) }
    }

    private func category(_ title: String, _ symbol: String, _ tint: Color, _ tools: [Tool], isPins: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label { Text(title) } icon: { Image(systemName: symbol).foregroundStyle(tint) }
                .font(.headline)
                .padding(.horizontal, 4)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 280 : 164), spacing: 10)], spacing: 10) {
                ForEach(tools) { cell($0, isPins: isPins) }
            }
        }
    }

    @ViewBuilder private func cell(_ tool: Tool, isPins: Bool) -> some View {
        let link = NavigationLink(value: Route.tool(tool)) { ToolCell(tool: tool) }
            .buttonStyle(.plain)
            .cardHoverEffect()
            .contextMenu {
                if isPins {
                    Button("Move Earlier", systemImage: "arrow.left") { move(tool, by: -1) }.disabled(tool == pinned.first)
                    Button("Move Later", systemImage: "arrow.right") { move(tool, by: 1) }.disabled(tool == pinned.last)
                }
                Button(pinned.contains(tool) ? "Unpin" : "Pin", systemImage: pinned.contains(tool) ? "pin.slash" : "pin") { toggle(tool) }
            }
        // One source per tool for the zoom transition.
        if isPins { link } else { link.zoomSource(id: tool, in: zoom) }
    }

    private var pinned: [Tool] { pinnedStore.split(separator: ",").compactMap { Tool(rawValue: String($0)) } }
    private func set(_ tools: [Tool]) { withAnimation(.smooth) { pinnedStore = tools.map(\.rawValue).joined(separator: ",") } }
    private func toggle(_ tool: Tool) { set(pinned.contains(tool) ? pinned.filter { $0 != tool } : pinned + [tool]) }
    private func move(_ tool: Tool, by offset: Int) {
        var p = pinned
        guard let i = p.firstIndex(of: tool), p.indices.contains(i + offset) else { return }
        p.swapAt(i, i + offset)
        set(p)
    }
}

private struct ToolCell: View {
    let tool: Tool

    var body: some View {
        HStack(spacing: 10) {
            ToolIcon(symbol: tool.symbol, tint: tool.tint, size: 30)
            Text(tool.title).font(.subheadline.weight(.medium)).lineLimit(2).minimumScaleFactor(0.85)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .background(Color.cardBackground, in: .rect(cornerRadius: 16, style: .continuous))
        .contentShape(.rect(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityHint(tool.subtitle)
    }
}

/// Search on the home screen: a reaction to switch to, a nuclide to open, and tools with what they do.
private struct SearchResults: View {
    let search: ToolSearch
    let query: String
    let clear: () -> Void
    @Environment(Workbench.self) private var workbench

    var body: some View {
        if search.isEmpty {
            ContentUnavailableView.search(text: query).padding(.top, 40)
        } else {
            VStack(spacing: 8) {
                if let r = search.reaction {
                    Button { workbench.switchReaction(to: r.plainLabel); clear() } label: {
                        row("arrow.left.arrow.right", .accent, "Switch to \(r.label)", "Make it the current reaction")
                    }
                }
                if let n = search.nuclide {
                    NavigationLink(value: Route.nuclide(n)) { row("atom", .indigo, "\(n.label), \(n.elementName)", "Levels, decay, masses") }
                }
                ForEach(search.tools) { t in
                    NavigationLink(value: Route.tool(t)) { row(t.symbol, t.tint, t.title, t.subtitle) }
                }
            }
            .buttonStyle(.plain)
        }
    }

    private func row(_ symbol: String, _ tint: Color, _ title: String, _ subtitle: String) -> some View {
        HStack(spacing: 12) {
            ToolIcon(symbol: symbol, tint: tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium))
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Color.cardBackground, in: .rect(cornerRadius: 16, style: .continuous))
        .contentShape(.rect(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
