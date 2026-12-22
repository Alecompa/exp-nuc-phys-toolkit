#if os(macOS)
import NucPhysKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Mac window: a searchable sidebar with the overview, every tool by category and the data views; the selected
/// tool on the right, below the setup bar. Spectrum files dropped on the window open in Spectrum Analysis.
public struct MacRootView: View {
    /// Shared with the Settings window, so a unit or setting changed there applies to the open window at once.
    @Bindable private var workbench: Workbench
    @SceneStorage("mac.selection") private var stored = "overview"
    @State private var editingSetup = false
    @State private var importing = false
    @State private var query = ""
    @FocusState private var searching: Bool
    @State private var path: [Route] = []
    @Namespace private var zoom

    public init(workbench: Workbench) { self.workbench = workbench }

    enum Item: Hashable {
        case overview, tool(Tool), nuclides, experiments, notebook

        var key: String {
            switch self {
            case .overview: "overview"
            case .tool(let t): "tool:\(t.rawValue)"
            case .nuclides: "nuclides"
            case .experiments: "experiments"
            case .notebook: "notebook"
            }
        }

        init?(key: String) {
            switch key {
            case "overview": self = .overview
            case "nuclides": self = .nuclides
            case "experiments": self = .experiments
            case "notebook": self = .notebook
            default:
                guard key.hasPrefix("tool:"), let t = Tool(rawValue: String(key.dropFirst(5))) else { return nil }
                self = .tool(t)
            }
        }
    }

    private var selection: Binding<Item?> {
        Binding(get: { Item(key: stored) }, set: { if let i = $0 { stored = i.key; path = [] } })
    }

    public var body: some View {
        NavigationSplitView {
            List(selection: selection) {
                if query.isEmpty { sidebar } else { results }
            }
            .searchable(text: $query, placement: .sidebar, prompt: "Tool, reaction or nuclide")
            .searchFocused($searching)
            .autocorrectionDisabled()
            .onSubmit(of: .search, openFirst)
            .navigationSplitViewColumnWidth(min: 230, ideal: 260)
        } detail: {
            detail
        }
        .sheet(isPresented: $editingSetup) { ReactionSetupSheet().setupSheetSize() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            switch result {
            case .success(let url): open(url)
            case .failure(let error): workbench.spectrumSession.fail(error); go(.spectrumAnalysis)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            open(url)
            return true
        }
        // The menu commands act on the window in front and are dimmed without one.
        .focusedSceneValue(\.macActions, MacActions(
            editSetup: { editingSetup = true }, openSpectrum: { importing = true },
            stepBeam: { workbench.stepBeamEnergy(up: $0) }, find: { searching = true },
            overview: { selection.wrappedValue = .overview }, open: go))
        #if DEBUG
        // Screenshot automation: GAMOW_MAC_SELECT=<sidebar key>, GAMOW_OPEN_SETUP=1, GAMOW_SPECTRUM_FILE=<path>.
        .task {
            // After window-state restoration, which would otherwise put back the last selection.
            try? await Task.sleep(for: .milliseconds(300))
            let env = ProcessInfo.processInfo.environment
            if let key = env["GAMOW_MAC_SELECT"], Item(key: key) != nil { stored = key }
            if env["GAMOW_OPEN_SETUP"] == "1" { editingSetup = true }
        }
        #endif
        .environment(workbench)
        .groupedForm()
        .tint(.accent)
        .modelContainer(for: [NotebookEntry.self, ExperimentRecord.self, ProjectRecord.self])
    }

    private func go(_ tool: Tool) { selection.wrappedValue = .tool(tool) }

    /// The session keeps the spectrum, so the analysis screen need not exist yet when a file arrives.
    private func open(_ url: URL) {
        workbench.spectrumSession.load(url)
        go(.spectrumAnalysis)
    }

    @ViewBuilder private var sidebar: some View {
        Label("Overview", systemImage: "scope").tag(Item.overview)
        Label("Projects", systemImage: "flask").tag(Item.experiments)
        Label("Nuclides", systemImage: "atom").tag(Item.nuclides)
        Label("Notebook", systemImage: "book.pages.fill").tag(Item.notebook)
        ForEach(ToolCatalog.sections) { section in
            Section(section.title) {
                ForEach(section.tools) { tool in
                    Label(tool.title, systemImage: tool.symbol).tag(Item.tool(tool)).help(tool.subtitle)
                }
            }
        }
    }

    @ViewBuilder private var results: some View {
        let search = ToolSearch(query)
        if let r = search.reaction {
            Button("Switch to \(r.label)", systemImage: "arrow.left.arrow.right") { switchTo(r) }.buttonStyle(.plain)
        }
        if let n = search.nuclide {
            Button("\(n.label), \(n.elementName)", systemImage: "atom") { show(n) }.buttonStyle(.plain)
        }
        ForEach(search.tools) { Label($0.title, systemImage: $0.symbol).tag(Item.tool($0)) }
        if search.isEmpty { Text("No matches").foregroundStyle(.secondary) }
    }

    /// Return in the search field.
    private func openFirst() {
        let search = ToolSearch(query)
        if let r = search.reaction { switchTo(r) } else if let n = search.nuclide { show(n) } else if let t = search.tools.first { go(t); query = "" }
    }

    private func switchTo(_ r: Reaction) {
        workbench.switchReaction(to: r.plainLabel)
        query = ""
    }

    private func show(_ n: Nuclide) {
        stored = Item.overview.key
        path = [.nuclide(n)]
        query = ""
    }

    @ViewBuilder private var detail: some View {
        switch Item(key: stored) ?? .overview {
        case .overview:
            NavigationStack(path: $path) { OverviewView().appDestinations(namespace: zoom) }
                .measuringToolWidth()
        case .tool(let t):
            NavigationStack(path: $path) {
                routeDestination(.tool(t), namespace: zoom)
                    .readableContentWidth(1000)
                    .setupBar(for: .tool(t))
                    .appDestinations(namespace: zoom)
            }
            .id(t)
            .measuringToolWidth()
        case .nuclides: NuclidesView()
        case .experiments: ProjectsView().readableContentWidth()
        case .notebook: NotebookView().readableContentWidth()
        }
    }
}

/// What the menus can do with a window.
struct MacActions {
    let editSetup: () -> Void
    let openSpectrum: () -> Void
    let stepBeam: (_ up: Bool) -> Void
    let find: () -> Void
    let overview: () -> Void
    let open: (Tool) -> Void
}

extension FocusedValues {
    @Entry var macActions: MacActions?
}

/// Menus and keyboard shortcuts for the Mac app.
public struct GamowMacCommands: Commands {
    @FocusedValue(\.macActions) private var window

    public init() {}

    public var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Open Spectrum…") { window?.openSpectrum() }
                .keyboardShortcut("o")
                .disabled(window == nil)
        }
        CommandGroup(after: .textEditing) {
            Button("Find Tool, Reaction or Nuclide") { window?.find() }
                .keyboardShortcut("f")
                .disabled(window == nil)
        }
        CommandMenu("Setup") {
            Group {
                Button("Edit Reaction Setup…") { window?.editSetup() }
                    .keyboardShortcut("k")
                Divider()
                Button("Raise Beam Energy") { window?.stepBeam(true) }
                    .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                Button("Lower Beam Energy") { window?.stepBeam(false) }
                    .keyboardShortcut(.downArrow, modifiers: [.command, .option])
            }
            .disabled(window == nil)
        }
        CommandMenu("Tools") {
            Group {
                Button("Overview") { window?.overview() }
                    .keyboardShortcut("0")
                Divider()
                ForEach(ToolCatalog.sections) { section in
                    Menu(section.title) {
                        ForEach(section.tools) { t in Button(t.title, systemImage: t.symbol) { window?.open(t) } }
                    }
                }
            }
            .disabled(window == nil)
        }
    }
}

/// The Settings window (⌘,).
public struct MacSettingsView: View {
    private let workbench: Workbench
    /// `workbench` is the one the main window uses.
    public init(workbench: Workbench) { self.workbench = workbench }
    public var body: some View {
        SettingsView()
            .environment(workbench)
            .groupedForm()
            .tint(.accent)
            .frame(width: 540, height: 600)
    }
}
#endif
