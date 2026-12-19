import SwiftUI

struct TaskFormView: View {
    @Environment(\.dismiss) var dismiss
    let taskStore: TaskStore
    var existingTask: QuadrantTask?
    
    // 状态变量
    @State private var title: String
    @State private var notes: String
    @State private var importance: ImportanceLevel
    @State private var isUrgent: Bool
    @State private var hasTargetDate: Bool   // 是否设置目标日期
    @State private var dueAt: Date      // 目标日期
    // **新增紧急阈值相关变量**
    @State private var hasUrgentThreshold: Bool
    @State private var urgentThresholdDays: Int
    @State private var isTop: Bool = false
    @State private var controlMode: TaskControlMode
    
    // 键盘焦点状态 - 修复第三方输入法卡死问题
    @FocusState private var isTitleFocused: Bool
    
    init(taskStore: TaskStore, existingTask: QuadrantTask? = nil) {
        self.taskStore = taskStore
        self.existingTask = existingTask
        _title = State(initialValue: existingTask?.title ?? "")
        _notes = State(initialValue: existingTask?.notes ?? "")
        _importance = State(initialValue: existingTask?.importance ?? .normal)
        _isUrgent = State(initialValue: existingTask?.manualIsUrgent ?? false)
        _isTop = State(initialValue: existingTask?.isTop ?? false)
        _hasTargetDate = State(initialValue: existingTask?.effectiveDueDateKey != nil)
        _dueAt = State(initialValue: existingTask?.displayDueDate ?? Date())
        _hasUrgentThreshold = State(initialValue: existingTask?.urgentThresholdDays != nil)
        _urgentThresholdDays = State(initialValue: existingTask?.urgentThresholdDays ?? existingTask?.originalUrgentThresholdDays ?? 3)
        _controlMode = State(initialValue: existingTask?.importance == .low ? .detailed : .quick)
    }
    
    /// 保存时使用去掉首尾空白后的标题与备注，与 Mac 端规则一致。
    private var cleanTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var cleanNotes: String { notes.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section(header: Text("task_details")) {
                    TextField("task_name", text: $title)
                        .focused($isTitleFocused)
                        .submitLabel(.done)
                        .onSubmit {
                            isTitleFocused = false
                        }
                    MarkdownTaskNotesEditor(text: $notes)
                }

                Section(header: Text("importance")) {
                    Picker("control_mode", selection: $controlMode) {
                        Text("detailed_control").tag(TaskControlMode.detailed)
                        Text("quick_control").tag(TaskControlMode.quick)
                    }
                    .pickerStyle(.segmented)

                    if controlMode == .detailed {
                        Picker("importance", selection: $importance) {
                            Text("low").tag(ImportanceLevel.low)
                            Text("normal").tag(ImportanceLevel.normal)
                            Text("high").tag(ImportanceLevel.high)
                        }
                        .pickerStyle(.segmented)
                        if hasAutomaticUrgency {
                            Toggle("urgent", isOn: .constant(quickControlEffectiveUrgency ?? isUrgent))
                                .disabled(true)
                        } else {
                            Toggle("urgent", isOn: $isUrgent)
                        }
                    } else {
                        QuickQuadrantControl(
                            importance: $importance,
                            isUrgent: $isUrgent,
                            effectiveUrgency: quickControlEffectiveUrgency
                        )
                    }

                    Toggle("top", isOn: $isTop)
                }
                
                // 新增：目标日期选择
                Section(header: Text("target_date")) {
                    Toggle("set_target_date", isOn: $hasTargetDate)
                    
                    if hasTargetDate {
                        DatePicker(
                            "select_date",
                            selection: $dueAt,
                            displayedComponents: .date
                        )
                        .datePickerStyle(.graphical)
                        
                        // **只有设置了目标日期才显示紧急阈值选项**
                        Toggle("set_urgent_threshold", isOn: $hasUrgentThreshold)
                        if hasUrgentThreshold {
                            Stepper(String.localizedStringWithFormat(NSLocalizedString("urgent_threshold_days", comment: ""), urgentThresholdDays), value: $urgentThresholdDays, in: 1...30)
                        }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(existingTask == nil ? "add_task" : "edit_task")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("cancel") {
                        isTitleFocused = false
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(existingTask == nil ? "add" : "save") {
                        if saveTask() {
                            dismiss()
                        }
                    }
                    .disabled(cleanTitle.isEmpty)
                }
                // 键盘工具栏 Done 按钮
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("done") {
                        isTitleFocused = false
                    }
                }
            }
        }
        .presentationDetents([.large]) // 使用 .large 避免键盘冲突
    }

    private var hasAutomaticUrgency: Bool {
        hasTargetDate && hasUrgentThreshold
    }

    private var quickControlEffectiveUrgency: Bool? {
        guard hasAutomaticUrgency else { return nil }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let dueDate = calendar.startOfDay(for: dueAt)
        let remaining = calendar.dateComponents([.day], from: today, to: dueDate).day ?? .max
        return remaining <= urgentThresholdDays
    }
    
    // **统一保存逻辑**
    @discardableResult
    private func saveTask() -> Bool {
        // 先关闭键盘
        isTitleFocused = false
        
        let finalTargetDate = hasTargetDate ? dueAt : nil
        let finalUrgentThreshold = (hasTargetDate && hasUrgentThreshold) ? urgentThresholdDays : nil
        if let task = existingTask {
            // 只有用户实际改动的重要性或阈值才更新原始值，其余保持任务原有值。
            let original = TaskOriginalValues.resolve(task: task, newImportance: importance, newThreshold: finalUrgentThreshold)
            return taskStore.updateTask(
                task,
                title: cleanTitle,
                notes: cleanNotes.isEmpty ? nil : cleanNotes,
                importance: importance,
                isUrgent: isUrgent,
                isTop: isTop,
                dueAt: finalTargetDate,
                urgentThresholdDays: finalUrgentThreshold,
                originalUrgentThresholdDays: original.urgentThresholdDays,
                originalImportance: original.importance
            )
        } else {
            return taskStore.addTask(
                title: cleanTitle,
                notes: cleanNotes.isEmpty ? nil : cleanNotes,
                importance: importance,
                isUrgent: isUrgent,
                isTop: isTop,
                dueAt: finalTargetDate,
                urgentThresholdDays: finalUrgentThreshold,
                originalUrgentThresholdDays: finalUrgentThreshold,
                originalImportance: importance
            )
        }
    }
}

private enum TaskControlMode: String, CaseIterable {
    case detailed
    case quick
}
