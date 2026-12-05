import BoardifyCore
import SwiftUI

/// A task on the board with its swipe action, context menu and keyboard focus.
struct BoardColumnTaskRow: View {
    let task: WorkspaceTaskValue
    let content: BoardTaskCardContent
    let canMutate: Bool
    /// Every column of the board, as much as a card needs of it for moving.
    let moveTargets: [BoardTaskCardMoveTarget]
    let currentColumnID: UUID
    let onToggleCompleted: (WorkspaceTaskValue, Bool) -> Void
    let onMoveToColumn: (WorkspaceTaskValue, UUID) -> Void
    let onDeleteTask: (WorkspaceTaskValue) -> Void
    let onOpenTask: (WorkspaceTaskValue) -> Void

    var body: some View {
        BoardTaskCard(
            content: content,
            canMutate: canMutate,
            onToggleCompleted: {
                onToggleCompleted(task, task.completedAt == nil)
            },
            onOpen: {
                onOpenTask(task)
            },
            moveTargets: moveTargets.filter { $0.id != currentColumnID },
            onMove: { columnID in
                onMoveToColumn(task, columnID)
            }
        )
        .contentShape(RoundedRectangle(cornerRadius: BoardifyMetrics.cardCornerRadius, style: .continuous))
        .boardFocusable(cornerRadius: BoardifyMetrics.cardCornerRadius)
        .focusedValue(\.boardFocusedTaskID, task.id)
        // A card that has the keyboard focus opens with Return, as a click does.
        .onKeyPress(.return) {
            onOpenTask(task)
            return .handled
        }
        #if os(iOS)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("Löschen") {
                onDeleteTask(task)
            }
            .tint(.red)
            .disabled(canMutate == false)
            .accessibilityLabel("Aufgabe löschen")
        }
        #endif
        .contextMenu {
            Button("Aufgabe öffnen") {
                onOpenTask(task)
            }
            TaskMoveMenu(
                targets: moveTargets,
                currentColumnID: currentColumnID,
                canMutate: canMutate
            ) { columnID in
                onMoveToColumn(task, columnID)
            }
            Button("Aufgabe löschen", role: .destructive) {
                onDeleteTask(task)
            }
            .disabled(canMutate == false)
        }
    }
}

/// What a card shows of its task. Done tasks show only their title and when they were done.
struct BoardTaskCardContent: Equatable {
    let title: String
    let priority: TaskPriority
    let isCompleted: Bool
    let due: BoardCardDue?
    let completion: BoardCardCompletion?
    let tagNames: [String]
    let subtaskProgress: BoardSubtaskProgress
    let attachmentCount: Int

    init(
        task: WorkspaceTaskValue,
        tags: [BoardTaskTagPresentation],
        subtaskProgress: BoardSubtaskProgress,
        attachmentCount: Int,
        today: Date,
        calendar: Calendar = .current
    ) {
        title = task.title
        priority = task.priority
        isCompleted = task.completedAt != nil
        due = isCompleted ? nil : BoardCardDue(dueAt: task.dueAt, now: today, calendar: calendar)
        completion = BoardCardCompletion(completedAt: task.completedAt, now: today, calendar: calendar)
        tagNames = tags.map(\.tag.name)
        self.subtaskProgress = subtaskProgress
        self.attachmentCount = attachmentCount
    }

    /// Subtask progress drawn along the lower edge once a first step is done.
    var progressShare: Double? {
        guard isCompleted == false, subtaskProgress.completed > 0, subtaskProgress.total > 0 else { return nil }
        return min(1, Double(subtaskProgress.completed) / Double(subtaskProgress.total))
    }
}

/// A kanban card in "Tinte & Signal" (Design.md): card surface with a hairline, the check circle,
/// the title and a meta line in SF Mono with priority, due day, subtasks and attachments, the
/// tags in their own line and the subtask progress along the lower edge.
/// A column a card can move to through a VoiceOver action.
struct BoardTaskCardMoveTarget: Equatable, Identifiable {
    let id: UUID
    let title: String
}

struct BoardTaskCard: View {
    let content: BoardTaskCardContent
    let canMutate: Bool
    let onToggleCompleted: () -> Void
    let onOpen: () -> Void
    /// Moving for VoiceOver, which cannot drag a card; deleting is already the swipe action.
    var moveTargets: [BoardTaskCardMoveTarget] = []
    var onMove: (UUID) -> Void = { _ in }

    #if os(macOS)
    private let circleDiameter: CGFloat = 18
    private let circleHitPadding: CGFloat = 4
    /// Half the cap height of the title, so the circle sits centred on its first line.
    @ScaledMetric(relativeTo: .callout) private var titleMidline: CGFloat = 4
    private let horizontalPadding: CGFloat = 12
    private let verticalPadding: CGFloat = 11
    private let lineSpacing: CGFloat = 6
    #else
    private let circleDiameter: CGFloat = 20
    /// Grows the circle's tap area to 44 pt without moving it.
    private let circleHitPadding: CGFloat = 12
    @ScaledMetric(relativeTo: .callout) private var titleMidline: CGFloat = 5.5
    private let horizontalPadding: CGFloat = 14
    private let verticalPadding: CGFloat = 12
    private let lineSpacing: CGFloat = 8
    #endif
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: BoardifyMetrics.cardCornerRadius, style: .continuous)
    }

    var body: some View {
        let midline = titleMidline
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                // The circle stands above the title, which keeps the full width.
                VStack(alignment: .leading, spacing: lineSpacing) {
                    completionToggle
                    details
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    completionToggle
                        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + midline }
                    details
                }
            }
        }
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, verticalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.boardifyCard)
        .overlay(alignment: .bottom) {
            if let share = content.progressShare {
                ZStack(alignment: .leading) {
                    Rectangle()
                        .fill(.boardifySurface3)
                    Rectangle()
                        .fill(.boardifyInk)
                        .scaleEffect(x: share, y: 1, anchor: .leading)
                }
                .frame(height: BoardifyMetrics.progressLine)
                .accessibilityHidden(true)
            }
        }
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(.boardifyLine, lineWidth: BoardifyMetrics.hairline)
        }
        .contentShape(shape)
        .onTapGesture(perform: onOpen)
        .accessibilityElement(children: .contain)
    }

    private var completionToggle: some View {
        Button(action: onToggleCompleted) {
            CheckCircle(isDone: content.isCompleted, diameter: circleDiameter)
                .padding(circleHitPadding)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(-circleHitPadding)
        .opacity(canMutate ? 1 : 0.4)
        .disabled(canMutate == false)
        .accessibilityLabel(
            content.isCompleted
                ? Text("„\(content.title)“ als offen markieren", comment: "VoiceOver label of the check circle on a done board card. The value is the task title.")
                : Text("„\(content.title)“ als erledigt markieren")
        )
        .accessibilityHint(
            content.isCompleted
                ? Text("Bewegt die Aufgabe aus der Erledigt-Spalte, wenn eine offene Spalte existiert")
                : Text("Setzt die Aufgabe auf erledigt und bewegt sie in die Erledigt-Spalte")
        )
    }

    /// Everything but the circle; VoiceOver reads it as one button that opens the task.
    private var details: some View {
        VStack(alignment: .leading, spacing: lineSpacing) {
            Text(content.title)
                .font(.boardifyCardTitle)
                .strikethrough(content.isCompleted)
                .foregroundStyle(content.isCompleted ? Color.boardifyInkSecondary : Color.boardifyInk)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            if content.isCompleted {
                if let completion = content.completion {
                    completionText(completion)
                }
            } else {
                if hasOpenMeta {
                    BoardCardMetaLayout(horizontalSpacing: 10, verticalSpacing: 4) {
                        priority
                        if let due = content.due {
                            Self.dueText(due)
                        }
                        if content.subtaskProgress.isEmpty == false {
                            Text(verbatim: "\(content.subtaskProgress.completed)/\(content.subtaskProgress.total)")
                                .font(.boardifyMeta)
                                .foregroundStyle(.boardifyInkSecondary)
                        }
                        if content.attachmentCount > 0 {
                            Text("\(content.attachmentCount) ANHANG", comment: "Board card meta line: number of attachments, in capitals like the rest of the line.")
                                .font(.boardifyMeta)
                                .foregroundStyle(.boardifyInkSecondary)
                        }
                    }
                }
                if content.tagNames.isEmpty == false {
                    Text(verbatim: content.tagNames.map { "#\($0)" }.joined(separator: " "))
                        .font(.boardifyMeta)
                        .foregroundStyle(.boardifyInkSecondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: spokenSummary))
        .accessibilityHint(Text("Öffnet die Aufgabendetails mit Tags und Schritten"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction {
            onOpen()
        }
        .accessibilityActions {
            if canMutate {
                ForEach(moveTargets) { target in
                    Button {
                        onMove(target.id)
                    } label: {
                        Text("Nach „\(target.title)“ verschieben", comment: "VoiceOver action on a board card: moves the task to the named column.")
                    }
                }
            }
        }
    }

    private var hasOpenMeta: Bool {
        content.priority != .none || content.due != nil || content.subtaskProgress.isEmpty == false || content.attachmentCount > 0
    }

    @ViewBuilder
    private var priority: some View {
        if let short = content.priority.shortLabel {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                PriorityMark(priority: content.priority)
                Text(verbatim: short)
                    .font(.boardifyMetaEmphasis)
                    .foregroundStyle(content.priority == .low ? Color.boardifyInkSecondary : Color.boardifyInk)
            }
        }
    }

    /// The due day as the meta line shows it; the task detail shows it next to the date.
    @ViewBuilder
    static func dueText(_ due: BoardCardDue) -> some View {
        switch due {
        case .overdue(let days):
            Text("−\(days) T")
                .font(.boardifyMetaEmphasis)
                .foregroundStyle(.boardifyDanger)
        case .today:
            Text("HEUTE", comment: "Board card meta line: the task is due today.")
                .font(.boardifyMetaEmphasis)
                .foregroundStyle(.boardifyInk)
        case .tomorrow:
            Text("MORGEN", comment: "Board card meta line: the task is due tomorrow.")
                .font(.boardifyMeta)
                .foregroundStyle(.boardifyInkSecondary)
        case .day(let date, let showsYear):
            Text(date, format: Self.dayFormat(showsYear: showsYear))
                .font(.boardifyMeta)
                .foregroundStyle(.boardifyInkSecondary)
        }
    }

    @ViewBuilder
    private func completionText(_ completion: BoardCardCompletion) -> some View {
        Group {
            switch completion {
            case .today(let date):
                Text("HEUTE \(date, format: .dateTime.hour().minute())", comment: "Done board card: completed today, followed by the time.")
            case .yesterday:
                Text("GESTERN", comment: "Done board card: completed yesterday.")
            case .day(let date, let showsYear):
                Text(date, format: Self.dayFormat(showsYear: showsYear))
            }
        }
        .font(.boardifyMeta)
        .foregroundStyle(.boardifyInkSecondary)
    }

    /// Day and month as numbers ("30.09."), with the year only outside the current one.
    static func dayFormat(showsYear: Bool) -> Date.FormatStyle {
        showsYear
            ? .dateTime.day(.twoDigits).month(.twoDigits).year(.twoDigits)
            : .dateTime.day(.twoDigits).month(.twoDigits)
    }

    private var spokenSummary: String {
        var parts = [content.title]
        if content.isCompleted {
            if let completion = content.completion {
                parts.append(Self.spokenCompletion(completion))
            }
        } else {
            if let spoken = content.priority.spokenLabel {
                parts.append(spoken)
            }
            if let due = content.due {
                parts.append(Self.spokenDue(due))
            }
            if content.subtaskProgress.isEmpty == false {
                parts.append(
                    String(
                        localized: "\(content.subtaskProgress.completed) von \(content.subtaskProgress.total) Schritten erledigt",
                        comment: "VoiceOver label for subtask progress on a board card."
                    )
                )
            }
            if content.attachmentCount > 0 {
                parts.append(
                    String(localized: "\(content.attachmentCount) Anhänge", comment: "VoiceOver on a board card: number of attachments.")
                )
            }
            if content.tagNames.isEmpty == false {
                parts.append(
                    String(
                        localized: "Tags: \(content.tagNames.joined(separator: ", "))",
                        comment: "Spoken tag list on a board card."
                    )
                )
            }
        }
        return parts.joined(separator: ", ")
    }

    static func spokenDue(_ due: BoardCardDue) -> String {
        switch due {
        case .overdue(let days):
            String(localized: "\(days) Tage überfällig", comment: "VoiceOver in Today and on board cards: how many days a task is overdue.")
        case .today:
            String(localized: "Fällig heute", comment: "VoiceOver on a board card: the task is due today.")
        case .tomorrow:
            String(localized: "Fällig morgen", comment: "VoiceOver on a board card: the task is due tomorrow.")
        case .day(let date, let showsYear):
            String(
                localized: "Fällig am \(date.formatted(showsYear ? .dateTime.day().month(.wide).year() : .dateTime.day().month(.wide)))",
                comment: "VoiceOver on a board card: the due date, for example 30. September."
            )
        }
    }

    private static func spokenCompletion(_ completion: BoardCardCompletion) -> String {
        switch completion {
        case .today(let date):
            String(
                localized: "Heute um \(date.formatted(.dateTime.hour().minute())) erledigt",
                comment: "VoiceOver on a done board card: completed today at the given time."
            )
        case .yesterday:
            String(localized: "Gestern erledigt", comment: "VoiceOver on a done board card: completed yesterday.")
        case .day(let date, let showsYear):
            String(
                localized: "Am \(date.formatted(showsYear ? .dateTime.day().month(.wide).year() : .dateTime.day().month(.wide))) erledigt",
                comment: "VoiceOver on a done board card: completed on the given day."
            )
        }
    }
}

/// Places the parts of a card's meta line side by side and wraps them onto further lines when
/// the text grows, instead of cutting them off.
struct BoardCardMetaLayout: Layout {
    var horizontalSpacing: CGFloat
    var verticalSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews: subviews, maxWidth: proposal.width ?? .infinity)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + verticalSpacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews: subviews, maxWidth: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                let width = min(size.width, bounds.width)
                subviews[index].place(
                    at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                    proposal: ProposedViewSize(width: width, height: size.height)
                )
                x += width + horizontalSpacing
            }
            y += row.height + verticalSpacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(subviews: Subviews, maxWidth: CGFloat) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let width = min(size.width, maxWidth)
            let widthWithItem = current.indices.isEmpty ? width : current.width + horizontalSpacing + width
            if current.indices.isEmpty == false, widthWithItem > maxWidth {
                rows.append(current)
                current = Row()
            }
            current.width = current.indices.isEmpty ? width : current.width + horizontalSpacing + width
            current.height = max(current.height, size.height)
            current.indices.append(index)
        }
        if current.indices.isEmpty == false {
            rows.append(current)
        }
        return rows
    }
}

/// A column's head: name, number of cards, the column actions and the 2 pt line in the column's
/// colour. The name opens the column editor.
struct BoardColumnHeader: View {
    let title: String
    let isCompletion: Bool
    let taskCount: Int
    let color: Color
    let canMutate: Bool
    let canMoveLeft: Bool
    let canMoveRight: Bool
    let onEdit: () -> Void
    let onShiftLeft: () -> Void
    let onShiftRight: () -> Void

    #if os(macOS)
    private let titleHitPadding: CGFloat = 4
    private let actionsHitSize = CGSize(width: 4, height: 4)
    #else
    /// Grow the tap areas of the name and the actions to 44 pt without moving the header.
    private let titleHitPadding: CGFloat = 12
    private let actionsHitSize = CGSize(width: 12, height: 19)
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Button(action: onEdit) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(title)
                            .font(.boardifyColumnTitle)
                            .foregroundStyle(.boardifyInk)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(taskCount, format: .number)
                            .font(.boardifyMeta)
                            .foregroundStyle(.boardifyInkSecondary)
                    }
                    .boardFocusOutline(cornerRadius: BoardifyMetrics.smallCornerRadius, outset: 4)
                    .padding(.vertical, titleHitPadding)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(canMutate == false)
                .accessibilityLabel(Text(title))
                .accessibilityValue(Text(spokenValue))
                .accessibilityAddTraits(.isHeader)
                .accessibilityHint("Bearbeitet Name, Erledigt-Rolle und Löschen der Spalte")
                .accessibilityActions {
                    // Only moves that change something, like the menu, which disables the others.
                    if canMoveLeft {
                        Button("Spalte nach links", action: onShiftLeft)
                    }
                    if canMoveRight {
                        Button("Spalte nach rechts", action: onShiftRight)
                    }
                }
                .focusable()
                .focusEffectDisabled()
                .contextMenu {
                    columnActions
                }
                .padding(.vertical, -titleHitPadding)

                Spacer(minLength: 8)

                Menu {
                    columnActions
                } label: {
                    Label {
                        Text("Aktionen für „\(title)“", comment: "VoiceOver label of the column actions button. The value is the column title.")
                    } icon: {
                        Image(systemName: "ellipsis")
                            .font(.body.weight(.bold))
                            .foregroundStyle(.boardifyInkSecondary)
                    }
                    .labelStyle(.iconOnly)
                    .padding(.horizontal, actionsHitSize.width)
                    .padding(.vertical, actionsHitSize.height)
                    .contentShape(.rect)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .padding(.horizontal, -actionsHitSize.width)
                .padding(.vertical, -actionsHitSize.height)
                .disabled(canMutate == false)
            }
            Rectangle()
                .fill(color)
                .frame(height: BoardifyMetrics.columnRule)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var columnActions: some View {
        Button("Spalte bearbeiten", action: onEdit)
            .disabled(canMutate == false)
        Button("Spalte nach links", action: onShiftLeft)
            .disabled(canMoveLeft == false)
        Button("Spalte nach rechts", action: onShiftRight)
            .disabled(canMoveRight == false)
    }

    private var spokenValue: String {
        let count = String(localized: "\(taskCount) Aufgaben", comment: "VoiceOver value of a column header: how many tasks the column holds.")
        guard isCompletion else { return count }
        let role = String(localized: "Erledigt-Spalte", comment: "VoiceOver value of a column header: this is the completion column.")
        return [role, count].joined(separator: ", ")
    }
}

/// "Aufgabe hinzufügen" below a column's cards, behind a dashed hairline.
struct BoardAddTaskButton: View {
    let columnTitle: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label {
                Text("Aufgabe hinzufügen")
            } icon: {
                Image(systemName: "plus")
                    .fontWeight(.semibold)
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.boardifyInkSecondary)
            .padding(.vertical, 10)
            .padding(.horizontal, 4)
            #if os(iOS)
            .frame(minHeight: 44)
            #endif
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .top) {
            DashedHairline()
        }
        .accessibilityLabel(Text("Aufgabe in „\(columnTitle)“ hinzufügen", comment: "VoiceOver label of the add button below a column. The value is the column title."))
        // Voice Control users say the visible label.
        .accessibilityInputLabels([Text("Aufgabe hinzufügen")])
    }
}

/// "+ Spalte" after the last column, with a dashed outline.
struct BoardAddColumnButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label {
                Text("Spalte")
            } icon: {
                Image(systemName: "plus")
                    .fontWeight(.semibold)
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.boardifyInkSecondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            #if os(iOS)
            .frame(minHeight: 44)
            #endif
            .overlay {
                RoundedRectangle(cornerRadius: BoardifyMetrics.cardCornerRadius, style: .continuous)
                    .strokeBorder(.boardifyInkTertiary, style: StrokeStyle(lineWidth: BoardifyMetrics.hairline, dash: [4, 3]))
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Spalte anlegen")
        .accessibilityInputLabels([Text("Spalte"), Text("Spalte anlegen")])
    }
}

/// A dashed hairline across the full width, in the line colour.
struct DashedHairline: View {
    var body: some View {
        HorizontalLine()
            .stroke(.boardifyLine, style: StrokeStyle(lineWidth: BoardifyMetrics.hairline, dash: [4, 3]))
            .frame(height: BoardifyMetrics.hairline)
            .accessibilityHidden(true)
    }
}

private struct HorizontalLine: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return path
    }
}

struct TaskMoveMenu: View {
    let targets: [BoardTaskCardMoveTarget]
    let currentColumnID: UUID
    let canMutate: Bool
    let onMove: (UUID) -> Void

    var body: some View {
        Menu("In Spalte verschieben") {
            ForEach(targets) { target in
                Button(target.title) {
                    onMove(target.id)
                }
                .disabled(canMutate == false || target.id == currentColumnID)
            }
        }
        .disabled(canMutate == false)
        .accessibilityLabel("In Spalte verschieben")
        .accessibilityHint("Verschiebt die Aufgabe ohne Ziehen in eine andere Spalte")
    }
}

#if DEBUG
/// Card states for design review: overdue with everything, later, today and done.
private struct BoardTaskCardPreview: View {
    private let rows = BoardTaskCardPreviewRow.samples

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(rows) { row in
                BoardColumnTaskRow(
                    task: row.task,
                    content: row.content,
                    canMutate: true,
                    moveTargets: [],
                    currentColumnID: UUID(),
                    onToggleCompleted: { _, _ in },
                    onMoveToColumn: { _, _ in },
                    onDeleteTask: { _ in },
                    onOpenTask: { _ in }
                )
            }
        }
        .padding(20)
        .frame(width: 320)
        .background(.boardifyPaper)
    }
}

private struct BoardTaskCardPreviewRow: Identifiable {
    let task: WorkspaceTaskValue
    let content: BoardTaskCardContent

    var id: UUID { task.id }

    static var samples: [BoardTaskCardPreviewRow] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        func day(_ offset: Int) -> Date {
            calendar.date(byAdding: .day, value: offset, to: today) ?? today
        }
        func row(
            _ title: String,
            _ priority: TaskPriority,
            due: Date?,
            completedAt: Date? = nil,
            progress: BoardSubtaskProgress = BoardSubtaskProgress(completed: 0, total: 0),
            attachments: Int = 0,
            tags: [String] = []
        ) -> BoardTaskCardPreviewRow {
            let task = WorkspaceTaskValue(
                id: UUID(), title: title, details: nil, priority: priority, dueAt: due, completedAt: completedAt,
                sortOrder: 0, createdAt: today, modifiedAt: today, projectID: nil, columnID: nil
            )
            let tagValues = tags.map {
                BoardTaskTagPresentation(tag: TagValue(id: UUID(), name: $0, colorValue: "orange", createdAt: today, modifiedAt: today))
            }
            return BoardTaskCardPreviewRow(
                task: task,
                content: BoardTaskCardContent(task: task, tags: tagValues, subtaskProgress: progress, attachmentCount: attachments, today: .now)
            )
        }
        return [
            row("App-Store-Screenshots finalisieren", .high, due: day(-1), progress: BoardSubtaskProgress(completed: 2, total: 5), attachments: 1, tags: ["launch", "design"]),
            row("Pressekit zusammenstellen", .medium, due: day(3), tags: ["launch"]),
            row("Backup-Strategie testen", .low, due: day(0)),
            row("Pressetext Korrektur lesen", .none, due: day(-1), completedAt: .now),
        ]
    }
}

#Preview("Karten") {
    BoardTaskCardPreview()
}

#Preview("Karten, dunkel") {
    BoardTaskCardPreview()
        .preferredColorScheme(.dark)
}
#endif
