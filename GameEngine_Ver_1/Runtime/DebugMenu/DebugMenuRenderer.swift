import Foundation

enum DebugMenuRenderer {
    private struct ResolvedContext {
        var title: String
        var nodes: [DebugMenuNode]
    }

    static func currentTitle(sections: [DebugMenuSection], state: inout DebugMenuState) -> String {
        resolveContext(sections: sections, state: &state).title
    }

    static func renderContents(ui: ImmediateUI, sections: [DebugMenuSection], state: inout DebugMenuState) {
        // Back (navigation)
        if state.canGoBack {
            if ui.button("返回 / Back##debugMenu.nav.back") {
                state.pop()
            }
        }

        // Root: list sections.
        if state.path.isEmpty {
            for s in sections {
                let label = "\(s.title)##debugMenu.section.\(s.id)"
                if ui.button(label) {
                    state.push(s.id)
                }
            }
            return
        }

        // Section/page: render nodes.
        let ctx = resolveContext(sections: sections, state: &state)
        for n in ctx.nodes {
            switch n {
            case .page(let id, let title, _):
                let label = "\(title)##\(id)"
                if ui.button(label) {
                    state.push(id)
                }

            case .action(let id, let title, let run):
                let label = "\(title)##\(id)"
                if ui.button(label) {
                    run()
                }

            case .toggleBool(let id, let title, let get, let set):
                var v = get()
                let label = "\(title)##\(id)"
                if ui.checkbox(label, value: &v) {
                    set(v)
                }
            }
        }
    }

    // MARK: - Path resolution

    private static func resolveContext(sections: [DebugMenuSection], state: inout DebugMenuState) -> ResolvedContext {
        if state.path.isEmpty {
            return ResolvedContext(title: "菜单 / Menu", nodes: [])
        }

        // 1) Resolve section.
        let sectionId = state.path[0]
        guard let section = sections.first(where: { $0.id == sectionId }) else {
            state.resetNavigation()
            return ResolvedContext(title: "菜单 / Menu", nodes: [])
        }

        var title = section.title
        var nodes = section.nodes()
        var validDepth = 1

        // 2) Resolve nested pages.
        if state.path.count > 1 {
            for i in 1..<state.path.count {
                let pageId = state.path[i]
                guard let page = findPage(nodes: nodes, id: pageId) else {
                    break
                }
                title = page.title
                nodes = page.children
                validDepth = i + 1
            }
        }

        if validDepth != state.path.count {
            state.path = Array(state.path.prefix(validDepth))
        }

        return ResolvedContext(title: title, nodes: nodes)
    }

    private static func findPage(nodes: [DebugMenuNode], id: String) -> (id: String, title: String, children: [DebugMenuNode])? {
        for n in nodes {
            if case .page(let pid, let title, let children) = n, pid == id {
                return (pid, title, children)
            }
        }
        return nil
    }
}

