# 小组件与实时活动改造计划

## 背景

小组件和实时活动目前都只是原型，功能和样子都不到位。

- **实时活动多半根本不显示。** 主程序和小组件扩展各定义了一份 `FourQuadrantsWidgetAttributes`，字段名对不上：主程序用 `startAt`/`endAt`/`colorHex`，扩展用 `startTime`/`endTime`。界面还是 Xcode 模板，写着 "Leading"/"Trailing"，点一下打开 apple.com。
- **小组件内容不全。** 只有小号和中号；「今日焦点」其实就是智能推荐的第一条；没有四象限总览、今日日程，也没有锁屏小组件。
- **模板残留。** `AppIntent.swift`（Favorite Emoji）和 `FourQuadrantsWidgetControl.swift`（Start Timer）都没用上。
- **日程改动不会刷新。** 实时活动和小组件都不会立刻跟着变。

你已经定好的：
- 以待办为主，日程只做一个简单的。
- 保留「单个象限」和「智能推荐」；新增「四象限总览」「今日日程」「锁屏」；去掉「今日焦点」。
- 实时活动显示当前日程和下一个日程。
- 设置开关「允许任务通知」改名为「实时活动」。

## 阶段 A：修好实时活动

1. **只留一份数据定义**
   - 删掉 `FourQuadrantsWidget/FourQuadrantsWidgetLiveActivity.swift` 里那份重复的结构体。
   - 把 `FourQuadrants/Models/LiveActivityAttributes.swift` 加进小组件扩展的编译列表：在 `project.pbxproj` 的扩展 Sources 阶段（`2A9657172F297ECA00F5C0F7`）照现有 `A926…` 条目的写法补一条。
   - 数据内容：
     - 当前日程：id、标题、开始、结束、颜色。
     - 同时进行的其他日程数。
     - 下一个日程：标题、开始时间，可以没有。
   - 标题不再拼 "+N"。
2. **管理逻辑**：改 `FourQuadrants/Services/LiveActivityManager.swift`。
   - 查询时多取「今天还没开始的第一个未完成日程」，作为下一个日程。
   - `staleDate` 改成当前日程的结束时间，过了结束时间界面就能显示「已结束」。
   - 判断有没有变化，直接比较整份数据（`ContentState` 是 `Hashable`），不再逐个字段缓存。
3. **界面**：重写 `FourQuadrantsWidgetLiveActivity.swift`。
   - 锁屏：
     - 左侧一条日程颜色的竖条。
     - 标题，加时间段 14:00–15:00。
     - 一条系统自动走的进度条（`ProgressView(timerInterval:)`）和一个倒计时（`Text(timerInterval:)`）。
     - 底部一行「接下来：xx 15:30」。
   - 灵动岛：
     - 紧凑：左边颜色圆点，右边倒计时。
     - 最小：进度环。
     - 展开：标题、时间段、进度条、下一个日程。
   - 已结束：显示「已结束」；有下一个日程就提示下一个。
   - 点击：打开 `fourquadrants://today`（`FourQuadrantsApp.swift` 已经能处理这个链接）。
4. **立刻刷新**：`TaskStore.swift` 里日程的增、删、改、完成（约 101–155 行）保存后，调用 `LiveActivityManager.shared.checkTask`，加 `#if os(iOS)` 包住，Mac 不受影响。前台每 60 秒检查一次的逻辑保留。
5. **设置改名**：`FourQuadrants/Resources/{zh-Hans,en}.lproj/Localizable.strings` 里 `settings_enable_notifications` 的文案改成「实时活动 / Live Activities」。存储键 `notificationsEnabled` 不变。
6. **删模板**：删掉 `AppIntent.swift` 和 `FourQuadrantsWidgetControl.swift`。`LiveActivity.伪代码` 是你写的设计稿，等你确认后再删。
7. **系统限制，不修**：App 在后台时，iOS 不允许新开实时活动。下一个日程开始时如果不在 App 里，要等回到 App 才会切过去。

## 阶段 B：小组件

1. **数据里加上日程**：
   - `WidgetSnapshotService.swift` 写入时加上今天的未完成日程，最多 6 条：标题、开始、结束、颜色。
   - `WidgetSnapshotStore.swift` 的 `WidgetSnapshot` 对应加一个可选字段，旧数据照样能读。
   - 日程增删改之后也要写一次快照（和 A4 放在同一处）。
2. **拆成几个独立的小组件**，在 `FourQuadrantsWidgetBundle.swift` 里各自注册：

   | 小组件 | 尺寸 | 内容 |
   |---|---|---|
   | 象限任务 | 小 / 中 / 大 | 参数选一个象限或「智能推荐」；保留现在的勾选完成和点击跳转 |
   | 四象限总览 | 中 / 大 | 四格，每格显示象限名、数量和前 1–3 条 |
   | 今日日程 | 小 / 中 | 当前日程加接下来几条；没有日程时显示「今天没有日程」 |
   | 锁屏 | 圆形 / 长条 / 单行 | 圆形：待办数；长条：最重要的待办或下一个日程；单行：下一个日程 |

3. **去掉「今日焦点」**：删掉对应的视图和配置选项。
4. **旧小组件要重新添加**：种类改了，桌面上已经放好的旧小组件会失效。
5. 文案加在 `FourQuadrantsWidget/Resources/{zh-Hans,en}.lproj/Localizable.strings`，只加不删，改完跑 `plutil -lint` 检查。

## 阶段 C：统一视觉

A、B 做完以后：
- 先用模拟器把每种小组件、每个尺寸、实时活动都截图，深色和浅色各一套。
- 列出问题后，定一套统一风格：字号层级、间距、配色（沿用各象限的颜色）、空状态的写法。
- 一起打磨，改完再截图对比。

## 怎么执行

- 我负责拆任务、派子代理和验收，不自己写代码；子代理默认用 Haiku 5.5。
- A 和 B 都改 `project.pbxproj` 和小组件扩展，所以按顺序做，不并行。
- 每个阶段做完提交一次，提交里不带 Claude 标记。

## 验证

- 每个阶段都跑：
  - iOS 构建：`xcodebuild build -project FourQuadrants.xcodeproj -scheme FourQuadrants -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO -quiet; echo $?`
  - 小组件扩展构建：同上，scheme 换成 `FourQuadrantsWidgetExtension`。
  - Mac 测试保持 73/73：`xcodebuild test -scheme FourQuadrantsMac -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO`。
- 实时活动：在模拟器里建一个正在进行的日程，打开 App，检查：
  - 锁屏和灵动岛都显示出来，进度在走。
  - 改日程标题，马上跟着变。
  - 过了结束时间显示「已结束」。
- 小组件：在模拟器桌面和锁屏把每种都加一遍并截图；勾选完成以后，任务保留 3 秒再消失。
