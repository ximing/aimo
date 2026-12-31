import SwiftUI

// MARK: - Unified Custom Select Trigger & Popover Option Rows

/// Tactile custom select trigger replacing raw stock macOS NSPopUpButton / Menu styling.
struct AimoSelectTrigger: View {
    let title: String
    var icon: String? = nil
    var placeholder: Bool = false
    var isOpen: Bool = false
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(isOpen ? Theme.accent : Theme.textTertiary)
                }
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(placeholder ? Theme.textTertiary : Theme.textPrimary)
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(isOpen ? Theme.accent : Theme.textTertiary)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(
                (isOpen ? Theme.accentSoft : (hovering ? Theme.border.opacity(0.65) : Theme.subtleSurface)),
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(isOpen ? Theme.accent.opacity(0.55) : Theme.hairline, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// Sleek hoverable option row inside custom Aimo select popovers (no harsh system blue highlight).
struct AimoPopoverOptionRow: View {
    let title: String
    var subtitle: String? = nil
    var icon: String? = nil
    var selected: Bool = false
    var destructive: Bool = false
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 13, weight: selected ? .semibold : .regular))
                        .foregroundStyle(
                            destructive ? Theme.danger : (selected ? Theme.accent : Theme.textSecondary)
                        )
                        .frame(width: 18)
                }

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(title)
                        .font(.system(size: 13, weight: selected ? .semibold : .regular))
                        .foregroundStyle(
                            destructive ? Theme.danger : (selected ? Theme.textPrimary : Theme.textPrimary.opacity(0.92))
                        )
                        .lineLimit(1)
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textTertiary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 8)

                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(Theme.accent)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, subtitle == nil ? 7.5 : 8.5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                selected ? Theme.accentSoft : (hovering ? Theme.hoverFill : .clear),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// Custom segmented selector used inside sort/filter popovers and settings.
struct AimoSegmentedControl<Option: Identifiable & Equatable>: View {
    let options: [Option]
    @Binding var selection: Option
    let label: (Option) -> String

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options) { opt in
                let active = (opt == selection)
                Button {
                    selection = opt
                } label: {
                    Text(label(opt))
                        .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? Theme.link : Theme.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6.5)
                        .background(
                            active ? Theme.accentSoftStrong : .clear,
                            in: RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Theme.subtleSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// Custom minus/plus stepper replacing stock gray macOS Stepper.
struct AimoStepperControl: View {
    @Binding var value: Int
    let range: ClosedRange<Int>
    var step: Int = 5
    var unit: String = "张"

    var body: some View {
        HStack(spacing: 0) {
            Button {
                value = max(range.lowerBound, value - step)
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(value <= range.lowerBound ? Theme.textTertiary.opacity(0.45) : Theme.textPrimary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(value <= range.lowerBound)

            Text("\(value) \(unit)")
                .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(Theme.textPrimary)
                .frame(minWidth: 54)

            Button {
                value = min(range.upperBound, value + step)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(value >= range.upperBound ? Theme.textTertiary.opacity(0.45) : Theme.textPrimary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(value >= range.upperBound)
        }
        .background(Theme.subtleSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
    }
}

// MARK: - Custom Category Select Popover (with inline quick-create)

struct CategorySelectPopoverView: View {
    let categories: [Category]
    let selectedCategoryId: String?
    let onSelect: (String?) -> Void
    let onCreateCategory: (String) async -> Category?

    @State private var searchText = ""
    @State private var newCategoryText = ""
    @State private var isCreating = false

    private var filteredCategories: [Category] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return categories }
        return categories.filter { $0.name.lowercased().contains(q) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if categories.count > 6 {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textTertiary)
                    TextField("搜索分类…", text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                }
                .padding(.horizontal, 9)
                .frame(height: 30)
                .background(Theme.subtleSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            ScrollView(showsIndicators: false) {
                VStack(spacing: 2) {
                    if searchText.trimmingCharacters(in: .whitespaces).isEmpty {
                        AimoPopoverOptionRow(
                            title: "未分类",
                            icon: "tray",
                            selected: selectedCategoryId == nil
                        ) {
                            onSelect(nil)
                        }
                    }

                    ForEach(filteredCategories) { cat in
                        AimoPopoverOptionRow(
                            title: cat.name,
                            icon: "folder",
                            selected: selectedCategoryId == cat.categoryId
                        ) {
                            onSelect(cat.categoryId)
                        }
                    }

                    if filteredCategories.isEmpty && !searchText.trimmingCharacters(in: .whitespaces).isEmpty {
                        Text("无匹配分类")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textTertiary)
                            .padding(.vertical, 12)
                    }
                }
            }
            .frame(maxHeight: 220)

            Rectangle().fill(Theme.hairline).frame(height: 1)

            HStack(spacing: 6) {
                TextField("新建分类名称…", text: $newCategoryText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .padding(.horizontal, 9)
                    .frame(height: 30)
                    .background(Theme.subtleSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .onSubmit { submitCreate() }

                Button {
                    submitCreate()
                } label: {
                    if isCreating {
                        ProgressView().controlSize(.mini)
                    } else {
                        Text("创建")
                    }
                }
                .buttonStyle(AimoTintedButtonStyle())
                .disabled(isCreating || newCategoryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(12)
        .frame(width: 248)
    }

    private func submitCreate() {
        let name = newCategoryText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !isCreating else { return }
        isCreating = true
        Task {
            defer { isCreating = false }
            if let created = await onCreateCategory(name) {
                newCategoryText = ""
                onSelect(created.categoryId)
            }
        }
    }
}

// MARK: - Custom Sort & Filter Popover

struct SortFilterPopoverView: View {
    @Binding var sortBy: MemoSortField
    @Binding var sortOrder: SortOrder
    let hasActiveFilters: Bool
    let onChanged: () -> Void
    let onClearFilters: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("排序方式")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)

            VStack(alignment: .leading, spacing: 6) {
                Text("排序依据")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.textTertiary)
                AimoSegmentedControl(
                    options: MemoSortField.allCases,
                    selection: Binding(
                        get: { sortBy },
                        set: { val in
                            guard val != sortBy else { return }
                            sortBy = val
                            onChanged()
                        }
                    ),
                    label: \.label
                )
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("时间顺序")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.textTertiary)
                AimoSegmentedControl(
                    options: SortOrder.allCases,
                    selection: Binding(
                        get: { sortOrder },
                        set: { val in
                            guard val != sortOrder else { return }
                            sortOrder = val
                            onChanged()
                        }
                    ),
                    label: \.label
                )
            }

            if hasActiveFilters {
                Rectangle().fill(Theme.hairline).frame(height: 1)
                AimoPopoverOptionRow(
                    title: "清除全部筛选条件",
                    icon: "line.3.horizontal.decrease.circle",
                    destructive: true
                ) {
                    onClearFilters()
                }
            }
        }
        .padding(14)
        .frame(width: 244)
    }
}

// MARK: - Custom Interactive Monthly Calendar Range Picker (Zero stock NSDatePicker!)

struct AimoCalendarRangePopover: View {
    let initialStart: Date?
    let initialEnd: Date?
    let onApply: (Date, Date) -> Void
    let onClear: () -> Void

    @State private var displayedMonth: Date
    @State private var pickedStart: Date?
    @State private var pickedEnd: Date?
    @State private var hoveredDay: Date?

    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.firstWeekday = 2 // Monday-first (matches Chinese calendar convention)
        return c
    }()

    private let weekdays = ["一", "二", "三", "四", "五", "六", "日"]

    init(
        initialStart: Date?,
        initialEnd: Date?,
        onApply: @escaping (Date, Date) -> Void,
        onClear: @escaping () -> Void
    ) {
        self.initialStart = initialStart
        self.initialEnd = initialEnd
        self.onApply = onApply
        self.onClear = onClear
        let cal = Calendar(identifier: .gregorian)
        let anchor = initialEnd ?? initialStart ?? Date()
        let comps = cal.dateComponents([.year, .month], from: anchor)
        self._displayedMonth = State(initialValue: cal.date(from: comps) ?? anchor)
        self._pickedStart = State(initialValue: initialStart.map { cal.startOfDay(for: $0) })
        self._pickedEnd = State(initialValue: initialEnd.map { cal.startOfDay(for: $0) })
    }

    private var monthTitle: String {
        let comps = calendar.dateComponents([.year, .month], from: displayedMonth)
        return "\(comps.year ?? 2026) 年 \(comps.month ?? 1) 月"
    }

    private var monthGridCells: [Date?] {
        guard let monthStart = calendar.date(from: calendar.dateComponents([.year, .month], from: displayedMonth)),
              let range = calendar.range(of: .day, in: .month, for: monthStart)
        else { return [] }
        let weekday = calendar.component(.weekday, from: monthStart) // 1=Sun, 2=Mon...
        let leadingEmpty = (weekday + 5) % 7
        var cells: [Date?] = Array(repeating: nil, count: leadingEmpty)
        for day in range {
            if let date = calendar.date(byAdding: .day, value: day - 1, to: monthStart) {
                cells.append(calendar.startOfDay(for: date))
            }
        }
        while cells.count % 7 != 0 {
            cells.append(nil)
        }
        return cells
    }

    private var effectiveRange: (start: Date, end: Date)? {
        guard let s = pickedStart else { return nil }
        let e = pickedEnd ?? s
        return s <= e ? (s, e) : (e, s)
    }

    private var rangeSummaryText: String {
        guard let range = effectiveRange else { return "点击日历选择起止日期" }
        let s = formatCompactDay(range.start)
        let e = formatCompactDay(range.end)
        return s == e ? s : "\(s) – \(e)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Quick Presets Row
            HStack(spacing: 6) {
                presetChip("全部", active: pickedStart == nil) {
                    onClear()
                }
                presetChip("今天", active: isPresetToday) {
                    let today = calendar.startOfDay(for: Date())
                    commitRange(start: today, end: today)
                }
                presetChip("近 7 天", active: isPresetDays(7)) {
                    let today = calendar.startOfDay(for: Date())
                    let start = calendar.date(byAdding: .day, value: -6, to: today) ?? today
                    commitRange(start: start, end: today)
                }
                presetChip("近 30 天", active: isPresetDays(30)) {
                    let today = calendar.startOfDay(for: Date())
                    let start = calendar.date(byAdding: .day, value: -29, to: today) ?? today
                    commitRange(start: start, end: today)
                }
                presetChip("本月", active: isPresetThisMonth) {
                    let today = calendar.startOfDay(for: Date())
                    let start = calendar.date(from: calendar.dateComponents([.year, .month], from: today)) ?? today
                    commitRange(start: start, end: today)
                }
            }

            // Month Navigation Bar
            HStack {
                AimoIconButton(systemName: "chevron.left", helpText: "上个月", size: 26, iconSize: 11.5) {
                    shiftMonth(by: -1)
                }

                Spacer()

                Text(monthTitle)
                    .font(.system(size: 13.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Theme.textPrimary)

                Spacer()

                AimoIconButton(systemName: "chevron.right", helpText: "下个月", size: 26, iconSize: 11.5) {
                    shiftMonth(by: 1)
                }
            }

            // Weekday Labels
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 4) {
                ForEach(weekdays, id: \.self) { label in
                    Text(label)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textTertiary)
                        .frame(height: 20)
                }
            }

            // Interactive Day Grid
            let cells = monthGridCells
            let today = calendar.startOfDay(for: Date())
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 4) {
                ForEach(Array(cells.enumerated()), id: \.offset) { _, day in
                    if let day {
                        dayCell(day, today: today)
                    } else {
                        Color.clear.frame(height: 30)
                    }
                }
            }

            Rectangle().fill(Theme.hairline).frame(height: 1)

            // Selected Range Summary & Action Footer
            HStack(spacing: 8) {
                Text(rangeSummaryText)
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(effectiveRange != nil ? Theme.textPrimary : Theme.textTertiary)
                    .lineLimit(1)

                Spacer()

                if pickedStart != nil {
                    Button("清除") {
                        pickedStart = nil
                        pickedEnd = nil
                        onClear()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                }

                Button("应用") {
                    if let range = effectiveRange {
                        commitRange(start: range.start, end: range.end)
                    } else {
                        onClear()
                    }
                }
                .buttonStyle(AimoPrimaryButtonStyle(compact: true, pill: true))
                .disabled(effectiveRange == nil)
            }
        }
        .padding(16)
        .frame(width: 316)
    }

    @ViewBuilder
    private func dayCell(_ day: Date, today: Date) -> some View {
        let range = effectiveRange
        let isStart = range.map { calendar.isDate(day, inSameDayAs: $0.start) } ?? false
        let isEnd = range.map { calendar.isDate(day, inSameDayAs: $0.end) } ?? false
        let isEndpoint = isStart || isEnd
        let isBetween = range.map { day > $0.start && day < $0.end } ?? false
        let isSingle = isStart && isEnd
        let isToday = calendar.isDate(day, inSameDayAs: today)
        let isHovered = hoveredDay.map { calendar.isDate(day, inSameDayAs: $0) } ?? false

        Button {
            handleDayTap(day)
        } label: {
            ZStack {
                // Continuous soft emerald range connector band
                if isBetween {
                    Rectangle().fill(Theme.accentSoft)
                } else if isStart && !isSingle {
                    HStack(spacing: 0) {
                        Color.clear
                        Theme.accentSoft
                    }
                } else if isEnd && !isSingle {
                    HStack(spacing: 0) {
                        Theme.accentSoft
                        Color.clear
                    }
                }

                // Endpoint / hover / today circle
                if isEndpoint {
                    Circle()
                        .fill(Theme.accent)
                        .frame(width: 28, height: 28)
                } else if isHovered {
                    Circle()
                        .fill(Theme.hoverFill)
                        .frame(width: 28, height: 28)
                }

                VStack(spacing: 1) {
                    Text("\(calendar.component(.day, from: day))")
                        .font(.system(size: 12.5, weight: isEndpoint || isToday ? .semibold : .regular).monospacedDigit())
                        .foregroundStyle(
                            isEndpoint ? Color.white : (isToday ? Theme.accent : Theme.textPrimary)
                        )
                    if isToday && !isEndpoint {
                        Circle()
                            .fill(Theme.accent)
                            .frame(width: 3.5, height: 3.5)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { over in
            hoveredDay = over ? day : (hoveredDay == day ? nil : hoveredDay)
        }
    }

    private func presetChip(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? .white : Theme.textSecondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 9.5)
                .padding(.vertical, 6)
                .background(
                    active ? Theme.accent : Theme.subtleSurface,
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
        }
        .buttonStyle(.plain)
    }

    private func handleDayTap(_ day: Date) {
        if pickedStart == nil || pickedEnd != nil {
            pickedStart = day
            pickedEnd = nil
        } else if let s = pickedStart {
            if day < s {
                pickedStart = day
                pickedEnd = s
            } else {
                pickedEnd = day
            }
        }
    }

    private func shiftMonth(by delta: Int) {
        if let next = calendar.date(byAdding: .month, value: delta, to: displayedMonth) {
            displayedMonth = next
        }
    }

    private func commitRange(start: Date, end: Date) {
        let dayStart = calendar.startOfDay(for: start)
        let dayEnd = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: end))?.addingTimeInterval(-1) ?? end
        onApply(dayStart, dayEnd)
    }

    private var isPresetToday: Bool {
        guard let r = effectiveRange else { return false }
        let today = calendar.startOfDay(for: Date())
        return calendar.isDate(r.start, inSameDayAs: today) && calendar.isDate(r.end, inSameDayAs: today)
    }

    private func isPresetDays(_ count: Int) -> Bool {
        guard let r = effectiveRange else { return false }
        let today = calendar.startOfDay(for: Date())
        let expectedStart = calendar.date(byAdding: .day, value: -(count - 1), to: today) ?? today
        return calendar.isDate(r.start, inSameDayAs: expectedStart) && calendar.isDate(r.end, inSameDayAs: today)
    }

    private var isPresetThisMonth: Bool {
        guard let r = effectiveRange else { return false }
        let today = calendar.startOfDay(for: Date())
        let expectedStart = calendar.date(from: calendar.dateComponents([.year, .month], from: today)) ?? today
        return calendar.isDate(r.start, inSameDayAs: expectedStart) && calendar.isDate(r.end, inSameDayAs: today)
    }

    private func formatCompactDay(_ date: Date) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d.%02d.%02d", comps.year ?? 2026, comps.month ?? 1, comps.day ?? 1)
    }
}
