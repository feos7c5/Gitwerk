import SwiftUI

/// Eine Zeile des Commit-Graphen: Position des Punkts und Linien in der oberen/unteren Hälfte.
struct GraphRow: Hashable {
    struct Line: Hashable {
        let from: Int
        let to: Int
        let color: Int
    }
    let column: Int
    let color: Int
    /// Linien vom oberen Rand zur Mitte.
    let top: [Line]
    /// Linien von der Mitte zum unteren Rand.
    let bottom: [Line]
    let laneCount: Int
}

/// Berechnet die Spuren („Lanes“) des Commit-Graphen. Commits müssen topologisch sortiert sein (Kinder vor Eltern).
enum GraphLayout {
    static func compute(_ commits: [CommitInfo]) -> [String: GraphRow] {
        var lanes: [String?] = []
        var laneColors: [Int] = []
        var nextColor = 0
        var rows: [String: GraphRow] = [:]

        func freeSlot() -> Int {
            if let index = lanes.firstIndex(where: { $0 == nil }) { return index }
            lanes.append(nil)
            laneColors.append(0)
            return lanes.count - 1
        }

        for commit in commits {
            let before = lanes
            let beforeColors = laneColors

            // Spalte des Commits: die Spur, die ihn erwartet, sonst eine neue
            var column: Int
            if let existing = lanes.firstIndex(where: { $0 == commit.id }) {
                column = existing
            } else {
                column = freeSlot()
                laneColors[column] = nextColor
                nextColor += 1
            }
            let color = laneColors[column]

            // Weitere Spuren, die auf diesen Commit zeigen, enden hier
            for index in lanes.indices where lanes[index] == commit.id && index != column {
                lanes[index] = nil
            }

            // Erster Elternteil bleibt in der Spalte, weitere bekommen eigene Spuren
            lanes[column] = commit.parentIDs.first
            var parentLanes: [Int] = commit.parentIDs.isEmpty ? [] : [column]
            for parent in commit.parentIDs.dropFirst() {
                if let existing = lanes.firstIndex(where: { $0 == parent }) {
                    parentLanes.append(existing)
                } else {
                    let slot = freeSlot()
                    lanes[slot] = parent
                    laneColors[slot] = nextColor
                    nextColor += 1
                    parentLanes.append(slot)
                }
            }

            // Obere Hälfte
            var top: [GraphRow.Line] = []
            for index in before.indices {
                guard let target = before[index] else { continue }
                if target == commit.id {
                    top.append(.init(from: index, to: column, color: beforeColors[index]))
                } else {
                    top.append(.init(from: index, to: index, color: beforeColors[index]))
                }
            }

            // Untere Hälfte
            var bottom: [GraphRow.Line] = []
            for index in lanes.indices {
                guard lanes[index] != nil else { continue }
                if parentLanes.contains(index) {
                    bottom.append(.init(from: column, to: index, color: laneColors[index]))
                    // Bestehende Spur, die schon vorher auf denselben Elternteil zeigte, läuft weiter
                    if index != column, before.indices.contains(index), before[index] == lanes[index] {
                        bottom.append(.init(from: index, to: index, color: laneColors[index]))
                    }
                } else {
                    bottom.append(.init(from: index, to: index, color: laneColors[index]))
                }
            }

            while let last = lanes.last, last == nil {
                lanes.removeLast()
                laneColors.removeLast()
            }
            let laneCount = max(before.count, lanes.count, column + 1)
            rows[commit.id] = GraphRow(column: column, color: color, top: top, bottom: bottom, laneCount: laneCount)
        }
        return rows
    }
}

/// Zeichnet eine Zeile des Graphen.
struct GraphCell: View {
    let row: GraphRow
    let isHead: Bool
    let isMerge: Bool
    let maxLanes: Int

    static let laneWidth: CGFloat = 14
    static let palette: [Color] = [.blue, .orange, .green, .pink, .purple, .teal, .red, .indigo, .mint, .brown]

    var body: some View {
        Canvas { context, size in
            draw(in: &context, size: size)
        }
        .frame(width: cellWidth)
    }

    private var cellWidth: CGFloat {
        CGFloat(min(max(row.laneCount, 1), maxLanes)) * Self.laneWidth
    }

    private func x(_ lane: Int) -> CGFloat {
        CGFloat(min(lane, maxLanes - 1)) * Self.laneWidth + Self.laneWidth / 2
    }

    private func color(_ index: Int) -> Color {
        Self.palette[index % Self.palette.count]
    }

    private func linePath(_ line: GraphRow.Line, fromY: CGFloat, toY: CGFloat) -> Path {
        var path = Path()
        let start = CGPoint(x: x(line.from), y: fromY)
        let end = CGPoint(x: x(line.to), y: toY)
        path.move(to: start)
        if line.from == line.to {
            path.addLine(to: end)
        } else {
            let height = toY - fromY
            let control1 = CGPoint(x: start.x, y: fromY + height * 0.7)
            let control2 = CGPoint(x: end.x, y: fromY + height * 0.3)
            path.addCurve(to: end, control1: control1, control2: control2)
        }
        return path
    }

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        let mid = size.height / 2
        for line in row.top {
            context.stroke(linePath(line, fromY: 0, toY: mid), with: .color(color(line.color)), lineWidth: 2)
        }
        for line in row.bottom {
            context.stroke(linePath(line, fromY: mid, toY: size.height), with: .color(color(line.color)), lineWidth: 2)
        }

        let center = CGPoint(x: x(row.column), y: mid)
        let radius: CGFloat = isHead ? 4 : 4.5
        let dotRect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        let dot = Path(ellipseIn: dotRect)
        let dotColor = color(row.color)
        if isMerge {
            context.fill(dot, with: .color(Color(uiColor: .systemBackground)))
            context.stroke(dot, with: .color(dotColor), lineWidth: 2)
        } else {
            context.fill(dot, with: .color(dotColor))
        }
        if isHead {
            let ring = Path(ellipseIn: dotRect.insetBy(dx: -2.25, dy: -2.25))
            context.stroke(ring, with: .color(Theme.accent), lineWidth: 1.5)
        }
    }
}

/// Graph-Ansicht des Verlaufs aller Branches mit Drag & Drop:
/// Branch auf einen anderen Branch ziehen → Mergen oder Rebasen; Commit auf HEAD ziehen → Cherry-Pick.
struct CommitGraphView: View {
    let model: RepositoryModel
    @Environment(\.appSettings) private var settings
    @State private var commits: [CommitInfo] = []
    @State private var rows: [String: GraphRow] = [:]
    @State private var isLoading = true
    @State private var dropAction: DropAction?
    @State private var targetedID: String?

    struct DropAction: Identifiable {
        let id = UUID()
        let dragged: String
        let target: CommitInfo
        let targetBranch: BranchInfo?
        let isCommit: Bool
    }

    private var headID: String? { model.commits.first?.id }
    private var maxLanes: Int { 10 }

    private var tips: [String: [BranchInfo]] {
        var result: [String: [BranchInfo]] = [:]
        for branch in model.branches where !branch.name.hasSuffix("/HEAD") {
            if let target = branch.targetID { result[target, default: []].append(branch) }
        }
        return result
    }

    var body: some View {
        withDialogs(graphList)
    }

    private var graphList: some View {
        let branchTips = tips
        return List {
            // Mit nur einem Branch gibt es nichts zu ziehen.
            if model.localBranches.count > 1 { branchSection }
            Section {
                if isLoading {
                    ProgressView().frame(maxWidth: .infinity)
                }
                ForEach(commits) { commit in
                    if let row = rows[commit.id] {
                        graphRow(commit, row: row, tips: branchTips[commit.id] ?? [])
                    }
                }
            }
        }
        .listStyle(.plain)
    }

    private var branchSection: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(model.localBranches) { branch in
                        branchChip(branch)
                    }
                }
                .padding(.vertical, 4)
            }
            .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
        } footer: {
            Text("Ziehe einen Branch auf einen Eintrag mit Branch-Markierung, um zu mergen oder zu rebasen. Ziehe einen Commit auf den obersten Eintrag deines Branches für einen Cherry-Pick.")
                .font(.rowDetail)
                .foregroundStyle(.secondary)
        }
    }

    private func branchChip(_ branch: BranchInfo) -> some View {
        let symbol = branch.isHead ? "checkmark.circle.fill" : "arrow.triangle.branch"
        let fill: Color = branch.isHead ? Theme.accent.opacity(0.35) : Color.secondary.opacity(0.2)
        return Label(branch.name, systemImage: symbol)
            .font(.badge)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(fill, in: .capsule)
            .draggable("branch:" + branch.name)
    }

    private func tipLabel(_ branch: BranchInfo, row: GraphRow) -> some View {
        let foreground: Color = branch.isRemote ? .secondary : .white
        let background: Color = branch.isRemote
            ? Color.secondary.opacity(0.2)
            : GraphCell.palette[row.color % GraphCell.palette.count]
        return Text(branch.name)
            .font(.badge)
            .lineLimit(1)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .foregroundStyle(foreground)
            .background(background, in: .capsule)
    }

    private func commitInfo(_ commit: CommitInfo, row: GraphRow, tips: [BranchInfo]) -> some View {
        let isHead = commit.id == headID
        let details = "\(commit.authorName) · \(commit.date.relativeDescription) · \(commit.shortID)"
        return VStack(alignment: .leading, spacing: 2) {
            if !tips.isEmpty {
                HStack(spacing: 4) {
                    ForEach(Array(tips.prefix(3))) { branch in
                        tipLabel(branch, row: row)
                    }
                }
            }
            Text(commit.summary)
                .fontWeight(isHead ? .semibold : .regular)
                .lineLimit(1)
            Text(details)
                .font(.rowDetail)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private func graphRow(_ commit: CommitInfo, row: GraphRow, tips: [BranchInfo]) -> some View {
        let highlight: Color? = targetedID == commit.id ? Theme.accent.opacity(0.15) : nil
        return NavigationLink(value: RepositoryRoute.commit(commit)) {
            HStack(spacing: 8) {
                GraphCell(row: row, isHead: commit.id == headID, isMerge: commit.isMerge, maxLanes: maxLanes)
                commitInfo(commit, row: row, tips: tips)
            }
            .frame(height: 60)
        }
        .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 12))
        .listRowSeparator(.hidden)
        .listRowBackground(highlight)
        .draggable("commit:" + commit.id)
        .dropDestination(for: String.self) { items, _ in
            guard let item = items.first else { return false }
            handleDrop(item, on: commit, tips: tips)
            return true
        } isTargeted: { targeted in
            if targeted {
                targetedID = commit.id
            } else if targetedID == commit.id {
                targetedID = nil
            }
        }
    }

    private func withDialogs(_ content: some View) -> some View {
        content
            .task(id: model.head) { await load() }
            .refreshable { await load() }
            .alert("Was soll passieren?", isPresented: Binding(
                get: { dropAction != nil }, set: { if !$0 { dropAction = nil } }),
                presenting: dropAction) { action in
                Button("Abbrechen", role: .cancel) {}
                dropButtons(action)
            } message: { action in
                Text(dropMessage(action))
            }
    }

    private func load() async {
        let loaded = await model.graphLog()
        let layout = GraphLayout.compute(loaded)
        commits = loaded
        rows = layout
        isLoading = false
    }

    private func handleDrop(_ payload: String, on commit: CommitInfo, tips: [BranchInfo]) {
        let target = tips.first { !$0.isRemote } ?? tips.first
        if payload.hasPrefix("commit:") {
            let sha = String(payload.dropFirst("commit:".count))
            guard sha != commit.id else { return }
            dropAction = DropAction(dragged: sha, target: commit, targetBranch: target, isCommit: true)
        } else if payload.hasPrefix("branch:") {
            let name = String(payload.dropFirst("branch:".count))
            guard target?.name != name else { return }
            dropAction = DropAction(dragged: name, target: commit, targetBranch: target, isCommit: false)
        }
    }

    private func dropMessage(_ action: DropAction) -> String {
        if action.isCommit {
            if action.target.id == headID {
                let short = String(action.dragged.prefix(7))
                return "Commit \(short) auf „\(model.head.displayName)“ übernehmen?"
            }
            return "Commits lassen sich auf den obersten Eintrag deines aktuellen Branches ziehen."
        }
        guard let branch = action.targetBranch else {
            return "Hier liegt kein Branch. Ziehe „\(action.dragged)“ auf einen Eintrag mit Branch-Markierung."
        }
        return "„\(action.dragged)“ und „\(branch.name)“ zusammenführen."
    }

    @ViewBuilder
    private func dropButtons(_ action: DropAction) -> some View {
        let identity = settings.identity
        if action.isCommit {
            if action.target.id == headID, let commit = commits.first(where: { $0.id == action.dragged }) {
                Button("Cherry-Pick") { Task { await model.cherryPick(commit, identity: identity) } }
            }
        } else if let target = action.targetBranch {
            let current = model.head.branchName
            Button("„\(action.dragged)“ in „\(target.shortName)“ mergen") {
                Task {
                    guard let dragged = model.branches.first(where: { $0.name == action.dragged && !$0.isRemote }) else { return }
                    if current != target.name {
                        if target.isRemote { return }
                        await model.checkout(target)
                    }
                    await model.merge(dragged, identity: identity)
                }
            }
            Button("„\(action.dragged)“ auf „\(target.name)“ rebasen") {
                Task {
                    if current != action.dragged,
                       let dragged = model.branches.first(where: { $0.name == action.dragged && !$0.isRemote }) {
                        await model.checkout(dragged)
                    }
                    await model.rebase(onto: target, identity: identity)
                }
            }
        }
    }
}
