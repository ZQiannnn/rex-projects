import SwiftUI

// The empty host denotes this Mac. A nil selection jumps to the top of the tree.
struct HostNavigationLayout {
    struct Item: Identifiable {
        let id: String?
        let label: String
        var width: CGFloat
    }
    var items: [Item]
    var hidden: Int
    var moreWidth: CGFloat
    let compact: Bool
    let localIcon: Bool
    static let gap: CGFloat = 2
    static let buttonWidth: CGFloat = 26
    static let filterWidth = 2 * buttonWidth + gap
    static let inset: CGFloat = 10

    init(hosts: [String], selection: String?, width: CGFloat) {
        compact = width < 300
        let font = NSFont.systemFont(ofSize: 12, weight: .medium)
        func measure(_ label: String) -> CGFloat {
            ceil((label as NSString).size(withAttributes: [.font: font]).width)
        }
        func item(_ host: String?, _ label: String) -> Item {
            Item(id: host, label: label, width: measure(label))
        }
        // Never rewrite a saved name. Reduce button padding before using overflow.
        let shortcuts = [item(nil, L("全部")), item("", L("这台 Mac"))]
            + hosts.filter { !$0.isEmpty }.map { item($0, $0) }
        let available = width - 2 * Self.inset - Self.filterWidth - Self.gap
        let textWidth = shortcuts.reduce(CGFloat.zero) { $0 + $1.width + Self.gap }
        let room = floor((available - textWidth) / CGFloat(shortcuts.count))
        // Keep short remote names legible even with both project filters and +N.
        let useIcon = hosts.count > 2 && width < 308 && room < 5
        localIcon = useIcon
        let padding = room >= 5 ? min(20, room) : (compact || useIcon ? 6 : 12)
        let padded = shortcuts.map {
            Item(id: $0.id, label: $0.label, width: useIcon && $0.id == "" ? 30 : $0.width + padding)
        }
        items = Array(padded.prefix(2))
        let remotes = padded.dropFirst(2)
        let space = available - items.reduce(0) { $0 + $1.width + Self.gap }
        hidden = 0
        moreWidth = 0
        if remotes.reduce(CGFloat(0), { $0 + $1.width + Self.gap }) <= space {
            items += remotes
            return
        }
        guard var current = remotes.first(where: { $0.id == selection }) ?? remotes.first else { return }
        // Reserve the current host before taking the leading names that still fit.
        let reserve = remotes.count > 1 ? measure("+\(remotes.count - 1)") + (compact ? 6 : 22) + Self.gap : 0
        current.width = max(0, min(current.width, space - reserve - Self.gap))
        var remaining = space - reserve - current.width - Self.gap
        var inserted = false
        for next in remotes {
            if next.id == current.id {
                items.append(current)
                inserted = true
                continue
            }
            guard next.width + Self.gap <= remaining else { break }
            items.append(next)
            remaining -= next.width + Self.gap
        }
        if !inserted { items.append(current) }
        hidden = hosts.count + 1 - items.count
        moreWidth = hidden > 0 ? reserve - Self.gap : 0
    }
}

struct HostNavigation: View {
    let hosts: [String]
    let selection: String?
    let online: Set<String>
    @Binding var activeOnly: Bool
    @Binding var showWorktrees: Bool
    let jump: (String?) -> Void
    @State private var more = false

    var body: some View {
        GeometryReader { proxy in
            let layout = HostNavigationLayout(hosts: hosts, selection: selection, width: proxy.size.width)
            HStack(spacing: HostNavigationLayout.gap) {
                ForEach(layout.items) { item in
                    let selected = item.id == selection
                    Button { jump(item.id) } label: {
                        Group {
                            if layout.localIcon && item.id == "" {
                                Image(systemName: "desktopcomputer")
                            } else {
                                Text(verbatim: item.label).lineLimit(1).truncationMode(.middle).padding(.horizontal, 2)
                            }
                        }.frame(width: item.width, height: 24).contentShape(Rectangle())
                    }
                    .buttonStyle(HostShortcutStyle(selected: selected))
                    .accessibilityLabel(item.label)
                    .help(item.id == "" ? HostPicker.localName : item.id ?? item.label)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
                if layout.hidden > 0 {
                    Button { more.toggle() } label: {
                        HStack(spacing: 3) {
                            Text("+\(layout.hidden)")
                            if !layout.compact {
                                Image(systemName: "chevron.down").font(.system(size: 8))
                            }
                        }.frame(width: layout.moreWidth, height: 24).contentShape(Rectangle())
                    }
                    .buttonStyle(HostShortcutStyle(selected: more))
                    .help(L("更多主机")).accessibilityLabel(L("更多主机"))
                    .popover(isPresented: $more, arrowEdge: .bottom) {
                        HostPicker(hosts: hosts, online: online) { host in
                            more = false
                            jump(host)
                        }
                    }
                }
                Spacer(minLength: 0)
                ProjectFilters(activeOnly: $activeOnly, showWorktrees: $showWorktrees)
            }
            .padding(.horizontal, HostNavigationLayout.inset)
            .frame(height: proxy.size.height)
        }
        .frame(height: 37)
        .overlay(alignment: .bottom) { Ink.seam.frame(height: 0.5) }
    }
}

struct ProjectFilters: View {
    @Binding var activeOnly: Bool
    @Binding var showWorktrees: Bool
    private let iconSize: CGFloat = 11

    var body: some View {
        HStack(spacing: HostNavigationLayout.gap) {
            Button { activeOnly.toggle() } label: {
                Image(systemName: "waveform.path.ecg")
                    .resizable().scaledToFit().fontWeight(.medium)
                    .frame(width: iconSize, height: iconSize)
                    .frame(width: HostNavigationLayout.buttonWidth, height: 24).contentShape(Rectangle())
            }.buttonStyle(HostShortcutStyle(selected: activeOnly))
                .help(L("只看有终端的项目")).accessibilityLabel(L("只看有终端的项目"))
                .accessibilityAddTraits(activeOnly ? .isSelected : [])
            Button { showWorktrees.toggle() } label: {
                WorktreeIcon()
                    .frame(width: iconSize, height: iconSize)
                    .frame(width: HostNavigationLayout.buttonWidth, height: 24).contentShape(Rectangle())
            }.buttonStyle(HostShortcutStyle(selected: showWorktrees))
                .help(showWorktrees ? L("隐藏项目树中的 Worktree") : L("显示项目树中的 Worktree"))
                .accessibilityLabel(L("显示项目树中的 Worktree"))
                .accessibilityAddTraits(showWorktrees ? .isSelected : [])
        }
    }
}

private struct WorktreeIcon: View {
    var body: some View {
        Path { path in
            path.move(to: CGPoint(x: 2, y: 3.25))
            path.addLine(to: CGPoint(x: 2, y: 7.75))
            path.addCurve(to: CGPoint(x: 9, y: 4.25),
                          control1: CGPoint(x: 4, y: 5.5),
                          control2: CGPoint(x: 9, y: 7))
            for center in [CGPoint(x: 2, y: 2), CGPoint(x: 2, y: 9), CGPoint(x: 9, y: 3)] {
                path.addEllipse(in: CGRect(x: center.x - 1.25, y: center.y - 1.25, width: 2.5, height: 2.5))
            }
        }.stroke(style: StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round))
    }
}

private struct HostShortcutStyle: ButtonStyle {
    var selected: Bool
    @State private var hover = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: selected ? .medium : .regular))
            .foregroundStyle(selected ? Ink.mint : hover ? Color.primary : Color.primary.opacity(0.7))
            .background(selected ? Ink.mint.opacity(0.10) : Color.primary.opacity(hover ? 0.07 : 0),
                        in: RoundedRectangle(cornerRadius: 6))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .onHover { hover = $0 }
    }
}

struct HostPicker: View {
    let hosts: [String]
    let online: Set<String>
    let choose: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var query = ""
    @State private var highlight: String?
    static var localName: String { Host.current().localizedName ?? L("这台 Mac") }

    var body: some View {
        let local = Self.localName
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = hosts.filter {
            term.isEmpty || ($0.isEmpty ? local + " " + L("这台 Mac") : $0).localizedCaseInsensitiveContains(term)
        }
        VStack(spacing: 4) {
            HStack {
                Image(systemName: "magnifyingglass")
                TextField(L("搜索主机"), text: $query)
                    .textFieldStyle(.plain).focused($focused).foregroundStyle(.primary)
                    .onSubmit {
                        if let host = matches.first(where: { $0 == highlight }) ?? matches.first { choose(host) }
                    }
                Text("\(matches.count)").font(.caption)
            }.foregroundStyle(.secondary).padding(.horizontal, 8).frame(height: 29)
            Divider()
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if matches.isEmpty {
                            Text(L("没有匹配的主机")).foregroundStyle(.secondary).frame(height: 31)
                        }
                        ForEach(matches, id: \.self) { host in
                            let name = host.isEmpty ? local : host
                            Button { choose(host) } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: host.isEmpty ? "desktopcomputer" : "network")
                                        .foregroundStyle(.secondary).frame(width: 16)
                                    Text(name).lineLimit(1).truncationMode(.middle)
                                    Spacer(minLength: 4)
                                    Circle().fill(online.contains(host) ? Ink.mint : Color.secondary).frame(width: 6, height: 6)
                                }
                                .padding(.horizontal, 8).frame(height: 31)
                                .background(Color.primary.opacity(highlight == host ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 5))
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain).help(name)
                                .onHover { if $0 { highlight = host } }
                        }
                    }
                }
                .frame(height: CGFloat(max(1, min(12, matches.count))) * 31)
                .onChange(of: query) { _,_ in
                    highlight = nil
                    if let first = matches.first { reader.scrollTo(first, anchor: .top) }
                }
                .onMoveCommand { direction in
                    guard !matches.isEmpty, direction == .up || direction == .down else { return }
                    let start = matches.firstIndex { $0 == highlight } ?? (direction == .up ? matches.count : -1)
                    let next = matches[min(matches.count - 1, max(0, start + (direction == .up ? -1 : 1)))]
                    highlight = next
                    reader.scrollTo(next)
                }
            }
        }.font(.system(size: 12)).padding(7).frame(width: 288)
            .onAppear { focused = true }
            .onExitCommand { dismiss() }
    }
}
