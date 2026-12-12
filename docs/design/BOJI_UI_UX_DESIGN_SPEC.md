# Boji（波吉）iOS App · 全站 UI 与交互设计规范

> **状态**：待用户视觉与交互确认（配合高保真浏览器原型 `output/design/boji-redesign-prototype.html` 联合评审）  
> **适用范围**：`ios/Boji/`、`ios/BojiWidgets/`、`ios/Shared/`、`ios/BojiUITests/`  
> **版本基线**：Deployment Target `iOS 18.0`（预留 `#available(iOS 26, *)` 玻璃材质渐进增强），Apple Watch `watchOS 11.0`  
> **规范效力**：本规范统一并取代早期局部页面留下的分散排版约定（如 `docs/design/AGENT_TYPOGRAPHY_AND_ICONS.md` 中的圆体/衬线定义与各页中英文混排眉标），作为后续全部 iOS 前端设计与重构落地的唯一标准。

---

## 一、设计北极星与现状痛点收口

### 1.1 核心设计原则
1. **铁与纸的物理分界**：日常浏览、计划、饮食、Agent 与个人数据处于暖白「纸面」；只有进入训练与完成结算时才切入高对比暗黑「铁面」，建立强心理切换与健身房低光可读性。
2. **纯正 iOS 原生手感，克制中文编辑排版**：全站收口到 `SF Pro / 苹方` 原生字体家族与自然克制的中文文案，仅保留数字的压缩等宽计时张力；消除全站 3 套风格撕裂与 12 处突兀的系统原生 `Form`。
3. **高频动作零障碍，单手与高心率友好**：去掉不必要的二次点击（Pre-Flight 拦截、待命态隐藏输入）、消除互相打架的手势（首页右滑换动作 vs 训练页右滑删除），把最高频的「调重量/次数、换动作/排顺序、暂停/完成/收工」压缩到最直觉、最短路径。
4. **灵动岛与锁屏全周期闭环**：从「开始（自动起表）→ 进行/暂停 → 组间休息/暂停 → 一键结束」全程可在不解锁、不切回 App 的前提下通过灵动岛与锁屏完成，彻底解决「忘记开始/忘记结束/装水没法暂停」痛点。

---

## 二、Design Tokens（统一视觉系统）

所有Token收口定义于 `BojiStyle` 与新增 `BojiType` / `BojiMotion` / `BojiSpace`（内聚在共享设计系统层，业务视图禁止散落手写魔法色值、魔法字号和魔法圆角）。

### 2.1 色彩体系（Color Tokens）

| 层级 | Token 名称 | Hex 色值 | 语义与使用边界 |
| :--- | :--- | :--- | :--- |
| **纸面（日常与浏览）** | `paper` | `#F3F1EB` | 页面底层画布、顶部/底部粘性操作坞背景 |
| | `card` | `#FBFAF6` | 内容卡片、表单分组容器、胶囊底色 |
| | `sunk` | `#E7E4DB` | 凹槽容器、未激活标签底、对比旧值底槽、热力图零值 |
| | `sandProgress` | `#DDD8C9` | 纸面液态进度填充条（未达标态） |
| | `line` | `#DCD8CD` | 1pt 发丝分割线、卡片外描边 |
| | `ink` | `#121412` | 纸面主文字、主要实心按钮底、选中态日条/胶囊底 |
| | `graphite` | `#5B5F58` | 纸面次要文字、副标题、辅助说明、未强调数值 |
| **铁面（训练进行中与结算）** | `iron` | `#0D0E0C` | 训练台全局画布、子卡片展开内槽底 |
| | `plate` | `#191B18` | 动作大卡片、顶部状态条、汇总格子底 |
| | `restSurfaceTop / Bottom` | `#252923 → #1C1F1A` | 底部悬浮休息托盘实体渐变层（与 `iron` 明确拉开层次） |
| | `ironLine` | `#2A2D28` | 铁面卡片外描边与内部分割线 |
| | `chalk` | `#F1F0EA` | 铁面主文字、已激活按钮前景、已完成刻度填充 |
| | `ash` | `#9B9E96` | 铁面次要说明、辅助单位、未激活图标 |
| **高能信号与语义色** | `signal` | `#D2F53C` | **克制唯一焦点**：训练主行动、正在计时/进行中、刚完成/达标高亮。**纸面上不直接大面积作纯文字前景色，须配 `ink` 底或深字使用**；每屏最多一处大面积高光 |
| | `warn` | `#E2803A` | 暂停态冻结计时、休息超时、含估算提示、待处理/冲突警示 |
| | `danger` | `#E8453C` | 不可逆破坏确认（放弃/删除动作/极限 RPE 10 刻度） |
| | `muscle` | `#FF6A3D` | 仅用于局部解剖矢量图的主动肌群高亮，不作界面状态色 |

> **命名清理**：废除旧代码中的别名 `BojiStyle.green` / `BojiStyle.lime` / `BojiStyle.canvas` / `BojiStyle.muted`，全面改用语义精准的 `ink` / `signal` / `paper` / `graphite`。

### 2.2 字体排版体系（`BojiType`）

**核心规则**：
- 全站文字统一采用 **iOS 系统原生 `SF Pro`（英文）+ `苹方 PingFang SC`（中文）**；
- 彻底移除 Tab 3 原先引入的 `SF Pro Rounded` 与 `Songti SC` 宋体衬线（收敛 `AgentType` 映射至 `BojiType`）；
- **全面清理英文全大写眉标**：取消 `PRE-FLIGHT · 准备就绪`、`TOTAL · 累计举起`、`SET OUTPUT · 逐组输出`、`MUSCLE MIX · 肌群分布`、`ACCOUNT · 01`、`WORK TOGETHER` 等英文前缀，统一使用自然克制的中文词组；
- 所有字号均通过相对文本样式或 `@ScaledMetric` 响应系统 Dynamic Type。

| 层级 Token | 定义 | 用途 |
| :--- | :--- | :--- |
| `BojiType.heroTitle` | `.system(size: 32, weight: .bold)`（`.title` 级自适应） | 今日训练日名称、个人主页名称、向导主标题、回顾页标题 |
| `BojiType.pageTitle` | `.system(size: 24, weight: .bold)` | 首页无框主标题（「我的助手」等）、总结页大标题 |
| `BojiType.sectionTitle` | `.system(size: 18, weight: .bold)` | 分区标题（「今日动作」「餐食时间轴」「近 20 周出勤」） |
| `BojiType.cardTitle` | `.system(size: 16, weight: .semibold)` | 动作名、餐次名、助手名、评价卡核心结论句（舒适 `lineSpacing(4)`） |
| `BojiType.body` | `.system(size: 15, weight: .regular)` + `lineSpacing(4.5)` | 评语正文、计划说明、表单行主标签 |
| `BojiType.subbody` | `.system(size: 13.5, weight: .regular)` | 卡片副文、器械说明、提示信息 |
| `BojiType.caption` | `.system(size: 12, weight: .medium)` | 组内标签、时间、状态胶囊（**杜绝 `10pt` 以下极细难读杂字**，除极紧凑热力图轴标外下限 `12pt`） |
| `BojiType.eyebrow` | `.system(size: 12, weight: .semibold)` + `.tracking(0.6)` | 纯中文轻眉标（如「今天 · 2 条」「第 1 步 / 共 3 步」「累计举起」） |
| `BojiType.numeral(size, weight)` | `.system(size: size, weight: weight).width(.compressed).monospacedDigit()` | 重量、次数、倒计时、总吨位、连续天数、动作序号 `01/02` |

### 2.3 间距、圆角与层级材质（`BojiSpace` & Surface）

- **页面边距与间距（4pt 基准）**：
  - 主页面水平内边距：`18pt`（铁面训练台为 `14pt`，最大化动作与组宽度）；
  - 模块垂直间距：`20pt–24pt`；卡片内边距：`16pt`（紧凑操作卡 `12pt–14pt`）；列表项间距：`10pt–12pt`；
  - 最小可点击热区：严格 `>= 44×44pt`。
- **统一连续圆角（`style: .continuous`）**：
  - `radiusTag = 8pt`（小标签、标签流内块）；
  - `radiusControl = 14pt`（按钮、输入框、内嵌对比槽、组卡片）；
  - `radiusCard = 20pt`（标准内容卡片、表单分组容器、动作大卡）；
  - `radiusSheet = 26pt`（底部浮层、审批浮卡、回顾回执卡）；
  - `Capsule()`（状态胶囊、筛选滑块、快捷时间芯片）。
- **表面与阴影边界**：
  - **静止纸面卡片**：`card #FBFAF6` + `1pt line` 描边，**不用重阴影**，保持纸张印刷般的利落平实；
  - **浮起控件与托盘**（悬浮休息托盘 `RestTrayView`、吸顶摘要胶囊、长按浮起拖拽中的动作卡、审批卡）：使用渐进增强：
    - `#available(iOS 26, *)`：结合系统 `.glassEffect` / 原生玻璃材质（纸面轻透暖调、铁面深烟熏玻璃）+ 克制投影；
    - `iOS 18`：纸面用 `card` + `0.5pt` 描边 + 轻阴影（`.black.opacity(0.08), radius: 12, y: 4`）；铁面用 `restSurfaceTop -> restSurfaceBottom` 实体渐变 + 顶缘 `white.opacity(0.08)` 高光 + `.black.opacity(0.55), radius: 18, y: 8`。

### 2.4 动效与触感分级（`BojiMotion`）

| 场景 | 弹簧曲线 | 触感反馈 (`sensoryFeedback` / UIKit) | `accessibilityReduceMotion` 降级 |
| :--- | :--- | :--- | :--- |
| 按钮按下 | `.spring(response: 0.22, dampingFraction: 0.72)`（`scale 0.97`） | 无（高频不疲劳） | 取消缩放，仅保留透明度微变 |
| 分段滑块 / 手风琴切换 | `.spring(response: 0.36, dampingFraction: 0.76)` | `selection` | 即时无动画切换 |
| 卡片展开 / 托盘弹出 | `.spring(response: 0.35, dampingFraction: 0.78)` | 托盘展开：`impact(.light)` | 即时呈现终态，取消缩放位移 |
| 长按动作卡浮起排序 | `.spring(response: 0.28, dampingFraction: 0.80)`（`scale 1.02`） | 起手 `impact(.medium)`，跨位 `selection` | 取消浮起缩放，保留列表换位 |
| 滑控数字棘轮步进 | 即时跟手（无延迟），浮动气泡 `.snappy(duration: 0.18)` | 每跨一格 `selection` | 取消气泡缩放 |
| 完成一组 / 饮食达标 | 进度液位 `.spring(response: 0.45, dampingFraction: 0.82)` | 完组 `impact(.medium)`；全动作完成/达标 `success` | 数值与颜色即时更新 |

---

## 三、四栏信息架构与页面重设计规范

根架构维持 4 个核心 Tab（`RootView`：`训练` / `饮食` / `Personal Agent` / `我的`），但大幅裁撤跨页面冗余入口与头部堆叠。

### 3.1 Tab 1「训练」(`TrainingHub` + `TrainingDayContent` + `TrainingStartPreviewSheet`)

#### 现状问题
顶部依次叠放了「导航栏 → `TrainingCalendarStrip` 日历条 → 当前计划条 → `dayStrip` 横向手风琴 → `dayNavigation` 上一天/总览/下一天 → 今日大标题与组数」，重复入口过多，动作列表被压到下半屏；而开练前信息只罗列了动作清单与泛泛的预估热量，缺乏真正帮助决策的训练基线、肌群恢复与备忘数据。

#### 新版层级设计（首屏聚焦今日节奏 + 保留防误触 Pre-Flight 战前简报）
1. **顶部导航栏（精简统一）**：
   - 左侧：`+` 菜单（保留 `trainingOptions`：`自由训练`、`动作库`、`新建计划`）；
   - 中间标题：「训练」；
   - 右侧：**紧凑日期出勤胶囊**（`12月8日 · 日历 ▾`，带本月出勤指示小点，点击直接弹出 `TrainingCalendarView` 完整月历，并支持切换某天回看/预览明天；彻底撤掉常驻占高 65pt 的 `TrainingCalendarStrip` 横向 60 天滑条）。
2. **计划与训练日聚合控制区（去重合并）**：
   - **计划选择器行**：单行轻量条（当前计划名 `▾` 点击进计划库 `TrainingProgramLibrary`，右侧直接放置「训练日总览」入口 `trainingDayOverview`）——**彻底移除重复的 `dayNavigation`（「上一天 / 总览 / 下一天」整行条）**；
   - **横向手风琴 `dayStrip`**：保留已验证好用的手风琴展开动效（选中项墨黑浮起显示天数+动作/组数，未选中项紧凑编号/周几）；
   - **今日标题 + 高质感「战前状态 Bento 双卡 + 精致备忘条」**：
     - 标题行：大字训练日标题（如「推日 · 胸肩三头」）+ 右侧轻量预计用时（`~45 分 · 16 组`）；
     - **核心双格交互 Bento（扩大视觉占比、告别廉价灰条与 Emoji、强化点击欲）**：
       - **左卡（墨黑「今日对战目标」仪）**：大号压缩数字展示上次基线与今日超越锚点（`4,620 → 4,800 kg`）+ 信号绿 PR 徽标（`距 1RM 差 2.5 kg`）+ 右上微箭头，点击直接拉起完整战前简报弹窗；
       - **右卡（暖白「肌群恢复雷达」仪）**：精致环形恢复进度（按解剖细分肌群展示，如 `背阔肌`、`斜方肌与菱形肌`、`三角肌后束`、`肱二头肌`）+ 本周容量进度 + 辅助肌群微提示，零廉价系统 Emoji；战前简报弹窗内以双圈同心圆盘网格呈现（外圈恢复度、内圈周容量）。
     - **紧接紧凑「练前备忘」胶囊卡（规范格式注入协议）**：
       - 严格通过 `PreWorkoutMemoParser` 解析 Agent 返回正文中的显式标记，绝不误截无关的工具执行回执；
       - **Agent 注入规范格式**（任选其一，最多展示 120 字）：
         - 块级标签：`[练前备忘]今天高位下拉第 1 组先用 45 kg 找背阔肌发力，主组再上 55 kg。[/练前备忘]`（或 `[PRE_WORKOUT_MEMO]...[/PRE_WORKOUT_MEMO]`）
         - 单行前缀：`【练前备忘】...` 或 `练前备忘：...`（允许带 Markdown 引用符 `>` 或列表符 `- `）
       - 未命中显式标记时自动回退至「上次同日训练备注」，若两者均无则自动隐藏。
   - **压缩动作列表文字占比**：动作行更利落紧凑（小号序号、单行动作名+器械、右侧紧凑数值 `4×8 · 60kg`），把纵向空间留给核心数据卡与动作示范。
3. **今日动作列表 + 底部粘性启动坞**：
   - 首屏直接露出第 1–2 个动作卡（`TrainingActionCard`）；
   - 点击动作卡展开新版 **「3/4 立体双关键帧动作示范托盘」**（详见 4.5 节）+ 三联操作（「记录此动作」「更换」「历史」）；
   - **动作卡手势统一**：移除首页 `TrainingActionCard` 独有的右滑换动作手势（避免与训练页冲突），改为展开态按钮或长按菜单更换动作；
   - **底部粘性启动坞**（`.safeAreaInset(edge: .bottom)`）：单主按钮 **`▶ 开始训练`**（进行中时为 **`▶ 继续训练`**）。
4. **保留并全面升级 Pre-Flight 战前简报弹窗（`TrainingStartPreviewSheet`）**：
   - **保留弹窗价值**：防误触（避免误点直接起表与拉起灵动岛）+ 提供真正有决策价值的**开练战前简报**（全部使用中文标签，移除 `PRE-FLIGHT`、`EST TIME`、`EST BURN`、`WORKOUT ROUTE` 等英文眉标）；
   - **3 大高价值数据模块（一 + 二 + 四结合，100% 源自本地真实数据）**：
     1. **上次同日对战与渐进超负荷目标**（`TrainingAnalytics`）：对比上次同日容量与均 RPE（如 `上次 4,620 kg · 均 RPE 7.8`），高亮给出今日可触达的超越锚点与最近 PR 提示（如 `杠铃卧推距 1RM 纪录仅差 2.5 kg`）；
     2. **目标肌群恢复度雷达 & 本周容量缺口**（`WeeklyTrainingSummary` + 7 天间隔计算）：展示今日主/辅肌群的恢复百分比条与间隔天数（如 `胸大肌 100% · 距上次 5 天 · 本周 0/12 组`、`三角肌前束 75% · 2 天前带到 4 组，注意热身`）；
     3. **练前一句话备忘**（`Workout.notes` / `AgentEditorialResult`）：将上次备注或 Agent 最新建议置顶提醒，开练不遗忘；
     4. 下方精简呈现本次动作顺序与目标组数。
   - **确认即秒开**：点击弹窗底部 **`▶ 开始本次训练`**（若正在进行中则首页直进不重复弹窗），立即推入铁面 `WorkoutEditor` 并**自动写入 `startedAt` 起表 + 拉起灵动岛**。

---

### 3.2 Tab 2「饮食」(`DietView` + `MealEditor`)

#### 现状与升级点
`DietView` 的 `DietProgressRow` 液态填充体验良好，主要补齐**单手快捷确认**与 **`MealEditor` 去 `Form` 化 + 常吃餐食复用**。

1. **饮食首页 `DietView`**：
   - 顶部保留「今日摄入」与日期（去掉全大写 `KCAL` 弱化衬托改为自然 `kcal`）；
   - 热量主卡 + 蛋白质/碳水/脂肪液态填充卡：保留现行色值过渡与达标胶囊动画；
   - **餐食时间轴卡片升级**：
     - 左侧时间轴圆点改为**可交互状态圈**：对「计划吃 / 备选」餐食，直接点击卡片右侧的 **`✓ 已吃`** 快捷胶囊（或左侧空心圆点），**无需点进详情页即可原地标记已吃**，同时触发营养液位实时推进与轻震动；
     - 保留完整卡片点击进入 `MealEditor` 编辑详情，长按支持「再记一次到今天（快速复制）」与「归档」。
2. **饮食录入页 `MealEditor`（去 `Form` 化）**：
   - 彻底移除双 `Form {` 外壳，改用 `.pageCanvas()` 纸面卡片流 + 顶部「最近 / 常吃餐食」横向快捷复用胶囊条（点击最近吃过的餐食一键填入名称与食物营养，支持按需微调）；
   - 餐名与总热量摘要独立成轻质头卡；每项食物为一张圆角 `BojiStyle.card` 卡片（右上带删除图标，食物名 + 份量 + 折叠营养芯片）；
   - 底部粘性双态操作坞：左 `拍照/选图` 快捷钮 + 右通栏主按钮 `保存这一餐`（`saveMeal`）。

---

### 3.3 Tab 3「Personal Agent」(`AgentHub` + `AgentLinks` + `AgentPush`)

#### 收敛规范（严格遵循 Q1 & Q9）
1. **保留部分**：完整保留 I1 重叠品牌头像栈、3 步添加向导（Step 1 品牌网格 / Step 2 2 列资料磁贴 + 权限大卡 / Step 3 毛毡邀请图）、4 套毛毡小团子插画资产、7 个品牌矢量徽标 `AgentBrandGlyph`、去 Diff 化内联变更卡、以及 2×2 信任徽章管理页。
2. **收敛改造部分**：
   - 将 `AgentLinks.swift` 中定义的 `AgentType`（`SF Pro Rounded` + `Songti SC` 宋体衬线）**全面收口映射回全站统一的 `BojiType`**（`SF Pro / 苹方` + `numeral` 等宽数字）；
   - 评价卡首句使用 `BojiType.cardTitle`（`16pt–17pt .semibold/.bold` 加宽行距）呈现杂志编辑重点，正文用 `BojiType.body`，统计指标改用 `BojiType.numeral`；
   - 将 `AgentComposer`（`AgentViews.swift`）同步去 `Form` 化为纸面卡片流。

---

### 3.4 Tab 4「我的」(`ProfileView`)

#### 现状问题
页面顶端常驻的 `compactSummary` 胶囊与下方紧挨着的大头像、姓名、目标和统计信息完全重复；纵向堆叠太长。

#### 新版层级设计
1. **顶端隐藏、滚出浮现的吸顶胶囊**：
   - 当 `ScrollView` 处于首屏顶部（`scrollOffset <= 96pt`）时，顶部 `compactSummary` 胶囊**隐藏不占空间**；
   - 向下滚动越过首屏头像区后，顶部导航栏下方/安全区丝滑浮现悬浮摘要胶囊（头像 + 姓名 + `连续 X 天 · 本周 Y 组`）；
   - 在顶部继续向下 Overscroll 拉动（`>= 34pt`）或点击浮现后的胶囊，展开个人概览浮层卡（保持 `profileCompactSummary` 与 `profileSummaryClose`）。
2. **页面纵向信息分层瘦身**：
   - **第 1 层 · 身份与目标**：大头像 + 昵称 + 坚持周数 + 目标标签流 + 轻量「编辑目标与偏好」文字按钮（不再放巨型描边次级按钮占据半屏高度）；
   - **第 2 层 · 核心成就 Bento**：
     - 墨黑主卡（去掉 `TOTAL · 累计举起`，改用中文眉标 `累计举起重量` + 大号压缩数字 + 趣味比喻 + `训练报告 ›`）；
     - 下方并排两张紧凑坚持卡（`当前坚持` / `最长坚持`）与「本周已练 X 组」快捷入口。
   - **第 3 层 · 趋势与热图（精简同屏负荷）**：
     - `BodyWeightCard`（最新体重 + 30 天变化 + 90 天迷你趋势线，右上 `+ 记录`）；
     - `ProfileActivityGrid`（近 20 周出勤热图，点击查看当天明细）。
   - **第 4 层 · 近期记录入口（收拢长列表）**：
     - 保留 `训练 / 饮食 / 笔记` 分段筛选器，但默认展示 **最近 3 条** 记录卡片与直达「查看全部记录 ›」；
     - **将原本内嵌在记录列表上方的巨大 `WeeklyMuscleHeatmap`（本周肌群正背面热图卡片）收拢为可折叠卡片或放入训练报告/「本周肌群」胶囊跳转**，大幅减少 Tab 4 首屏到设置列表的滚动距离。
   - **第 5 层 · 账户与设置列表**：纸面分组卡片承载「账户设置」「当前计划」「修改历史与撤销」「设置与同步」。

---

## 四、高频训练核心闭环与手势交互系统（重中之重）

本章节直接解决真机训练中「进场慢、改数麻烦、换动作和排序别扭、忘记开始/结束、装水没法暂停」五大痛点。

### 4.1 进场与自动起表
- 从训练首页点 **`▶ 开始训练`** → 弹出升级版 **Pre-Flight 战前简报弹窗**（防误触 + 一眼看清上次对战基线、肌群恢复度与练前备忘）；点弹窗内 **`▶ 开始本次训练`**（或已有进行中训练时首页点「继续训练」）：
  - 直接 push 进铁面 `WorkoutEditor`；
  - 若是今日计划训练且尚未起表，**进入时即自动写入 `startedAt`**，并立即激活灵动岛与锁屏实时活动；
  - 若是自由训练空白页（0 动作），添加第一个动作或记录第一组时自动起表，避免空页空转计时；
  - 顶部保留 `sessionBar` 计时与暂停控制；未开始态仅在用户显式重置后才会出现，平时确认开练即计时。

### 4.2 训练组内操作重构（取消「待命态」隐藏 + 即滑改数）

#### 1. 取消「待命态」隐藏门槛
- 展开任意未完成组 `TrainingSetCard` 后，**默认直接露出**：
  1. 双列数值滑控卡片：**重量（kg）** & **次数（次）**（或时间/距离/自重加负重）；
  2. 原样保留的半圆力竭转速表 **`ExertionTachometer`**（刻度盘、指针、趣味状态文案、加减键、清除与备注切换，遵守既有体验红线）；
  3. 底部双区控制：左侧轻量可选**单组计时胶囊**（未计时显示小巧 `▶ 计本组`，点一下开始跳秒 `● 0:18`，不阻塞任何录入），右侧主按钮 **`✓ 完成第 N 组`**（`BojiStyle.signal` 通栏强调）。
- 彻底消除必须先点 `开始第 N 组` 或 `直接录入` 才能改重量/次数的二次点击。

#### 2. 全新跟手滑控数字输入：`BojiScrubNumberControl`
- 针对「希望上下滑动就能修改好重量和次数」痛点，重写 `SetNumberInput` 交互逻辑：
  - **零延迟垂直微调手势（取代 0.15s `UILongPressGestureRecognizer`）**：在数字读数区使用方向锁定的 `UIPanGestureRecognizer`：
    - 当手指纵向偏移先于横向/明显大于横向（或超过微阈值 `6pt` 且垂直速度占优）时，**瞬间进入棘轮微调态**，外层 `ScrollView` 临时让出触摸（无需长按等待 0.15s！）；
    - 上划数值增加、下划数值减少（重量默认步进 `2.5 kg`、次数步进 `1 次`、时间 `5 秒`、距离 `0.5 km`），每跨 `14pt` 触发一次清晰的 `UISelectionFeedbackGenerator().selectionChanged()`；
    - **防手指遮挡浮动读数气泡**：滑动调节期间，在控件上方浮出高对比 `signal` 胶囊放大显示当前数值与变化量（如 `65 kg  +5`），松手后弹簧回落；
  - **三通道并存互不干扰**：
    1. **上下直接划**：单手极速微调；
    2. **轻点两侧 `−` / `+` 圆钮**：单步精确点按（热区保证 `>= 36×40pt`）；
    3. **轻点中央数字**：弹出系统数字键盘直输（键盘上方带 `完成输入` 栏）。
  - *防误触边界*：若用户在数字卡片以外的空白处上下滑屏，外层 `ScrollView` 仍保持 100% 原生顺滑滚动。

### 4.3 动作卡片手势矩阵（长按一举两得 + 消灭左右滑冲突）

彻底统一首页与训练台的手势心智，不再出现「左边右滑换动作、右边右滑删动作」的混乱：

| 操作对象 | 手势 / 交互方式 | 触发结果 |
| :--- | :--- | :--- |
| **动作卡片（长按 + 拖动）** | **长按约 `0.25s` 后直接上下拖动** | 动作卡片轻浮起（`scale 1.02` + `plate` 高亮描边 + 中等触感），实时跟随手指上下移动并在列表中顺滑挤开让位，松手即持久化新顺序（取代生硬的 `.onDrag` 系统虚影） |
| **动作卡片（长按原地不动）** | **长按触发原生 `ContextMenu`（或菜单按钮）** | 弹出精致操作菜单：**更换动作**、**编辑动作与目标**（含修改默认目标重量/次数、备注）、**增加一组 / 减少一组**、**删除动作** |
| **换动作快捷直达** | **动作卡片头部轻量换动作图标按钮**（`arrow.left.arrow.right`） | 在长按菜单之外，也支持一键单手直达 `ExerciseReplacementPicker`，不用进 `•••` 二级菜单翻找 |
| **单组卡片（左滑）** | **iOS 原生习惯左滑（Trailing Swipe）** | 露出警示色「删除这组」槽，滑过阈值释放触发确认删除（或仅剩一组时提示连同动作移除） |
| **动作标题栏（轻点）** | **轻点标题区域** | 展开/收起局部动作矢量示范 `ExerciseVisual` |

### 4.4 顶部控制与底部悬浮休息托盘
- **顶部 `sessionBar`**：保持深色面板中的计时读数、暂停/继续按钮；暂停后平滑展开 `暂停并退出 / 重新开始 / 放弃` 三联控制；
- **底部悬浮 `RestTrayView`**：保持高对比炭灰渐变底 + 顶缘高光 + 进度光刃前沿，支持点击或上拉展开快捷预设与实时心率；
- **新增「在卡片内可即时编辑动作名称/目标」弹窗**：通过长按动作卡 →「编辑动作与目标」打开统一纸面半屏 Sheet，可改目标重量/次数/备注。

### 4.5 动作示范视觉重做规范（60fps 连续 3/4 解剖 IK 矢量引擎 + 全量 86 动作库重修）
彻底淘汰当前 `scripts/generate-exercise-vectors.py` 生成的简陋 2D 侧视平涂胶囊小人（存在空间穿模、轨迹不写实与质感单薄问题），对**全量 86 个动作库**进行引擎级与资产级系统重修：
1. **统一立体体积与光影质感（升级 `ExerciseVectorCanvas`）**：
   - **纯铁舞台**：深炭黑底 `#0D0E0C` 配柔和环境聚光渐变与极简地面透视投影，无缝融入铁面训练台与首页示范卡；
   - **雕塑级人体体块**：从平涂纯白升级为带明暗体积渐变、柔和关节衔接与细腻轮廓线的极简解剖体块（粉笔白 `#F1F0EA` → 暖灰暗面 `#8B8E87`，远侧肢体自然退隐），器械采用低饱和暗金属渐变；
   - **动态发力肌群发光**：主动发力肌群以径向发光荧光橙 `#FF6A3D` 精准附着，发光强度随真实向心收缩进度连续增强（`0.35 → 0.98`）；负重杠铃/哑铃与真实发力轨迹线（如卧推微斜 J 型轨、飞鸟圆弧轨）以克制亮柠黄 `#D2F53C` 点睛。
2. **真·连续 60fps 生物力学运动（非一帧一帧硬切）**：
   - 升级 `scripts/generate-exercise-vectors.py` 的骨骼生成器与 `ExerciseVector.swift` 的路径插值引擎：
     - 引入 **3/4 立体透视投影与解析 2 骨逆运动学（Analytical 2-Bone IK）**，保证所有 86 个动作的肩/肘/腕、髋/膝/踝在运动全程严格保持真实骨长与发力平面（修复卧推垂直上下、划船/面拉/夹胸手臂穿模等失真问题）；
     - 保持真实力量节奏曲线（发力快 36% → 顶峰停顿 12% → 离心回放慢 42% → 底端停顿 10%），60fps 丝滑连续循环；
     - 支持底部**无级连续进度条手动拖拽**（可停在 0%–100% 任意瞬间细看关节角度与发力点）及 `播放 / 暂停`；开启 `accessibilityReduceMotion` 时优雅降级为「起始位 / 顶峰位」静态切换。
3. **全量 86 动作库覆盖与回归**：
   - 统一通过升级后的 `scripts/generate-exercise-vectors.py` 重新生成全部 86 个动作并打包为 `ExerciseVectors.plist`，并通过 `scripts/validate-exercise-vectors.swift` 与批量截图抽检确保 86 个动作零穿模、零坏路径、包体轻量化。

---

## 五、灵动岛与锁屏全周期闭环控制（`BojiWidgets` & `WorkoutActivity`）

针对用户实测痛点：**「平时想用灵动岛操作，但现在只有开始（完成组），忘了点开始或结束，装水额外休息也没有暂停按钮」**，重构 `WorkoutActivityAttributes.ContentState` 与 `BojiWidgets` 交互闭环：

| 训练状态 | 灵动岛 Compact（左 / 右） | 灵动岛 Expanded & 锁屏卡片按钮区 | 触发后状态同步 |
| :--- | :--- | :--- | :--- |
| **1. 训练进行中**（有待完成组） | 左：`dumbbell.fill` 粉笔白<br>右：`已完成/总组数` | 左侧显示动作名 + 组进度条 + 已用时；<br>底部双按钮：<br>• **`❚❚ 暂停`**（`PauseWorkoutIntent`，炭灰胶囊）<br>• **`✓ 完成第 N 组`**（`CompleteSetIntent`，`signal` 胶囊） | 点「暂停」立即冻结计时写入本机 `WorkoutCommandJournal`；点「完成」提交组并立刻切入「休息倒计时态」 |
| **2. 组间 / 换动作休息中** | 左：`timer` 信号绿<br>右：实时倒计时 `1:42` | 顶部展示倒计时（超时变暖橙）+ 进度条；<br>底部四联紧凑控制（或锁屏分两行）：<br>• **`❚❚ 暂停`**（临时接水/中断时冻结总表与休息进度）<br>• **`−30s`** · **`+30s`**<br>• **`跳过`**（`signal` 胶囊；超时态变为暖橙 `结束休息`） | 无论在锁屏还是其他 App 中，倒计时与暂停状态和 App 内完全同源实时同步 |
| **3. 已暂停态**（用户主动暂停） | 左：`pause.fill` 暖橙<br>右：冻结耗时 `24:15`（暖橙） | 暖橙状态标签「已暂停 · 计时冻结」；<br>底部双按钮：<br>• **`▶ 继续训练`**（`ResumeWorkoutIntent`，`signal` 胶囊）<br>• **`■ 结束训练`**（`FinishWorkoutIntent`，炭灰胶囊） | 点「继续」立即恢复计时并重新激活当前组/休息现场；点「结束」直接结算保存并结束灵动岛 |
| **4. 全部组完成**（`nextSetNumber == nil` 且未关闭） | 左：`checkmark.circle.fill` 信号绿<br>右：`16/16` | 状态提示「全部组已完成，记得收工」；<br>底部高对比主按钮：<br>• **`✓ 结束本次训练`**（`FinishWorkoutIntent`，`signal` 胶囊）<br>• **`❚❚ 暂停`**（若还想补加组先暂停离开） | 点击直接结算写入结束时间并归档灵动岛，解决练完忘点结束导致多算 1 小时问题 |

> **关键技术边界**：`PauseWorkoutIntent`、`ResumeWorkoutIntent`、`FinishWorkoutIntent` 均通过 `WorkoutCommandJournal` 持久化命令队列并在 App 激活或后台唤醒时提交结算；`FinishWorkoutIntent` 若触发于锁屏后台，先在本机落盘并结束灵动岛，用户下次打开 Boji 时展示完成总结或直接同步云端（严格遵守 `workoutSchema.strict()`，不添加非法字段）。

---

## 六、通用组件库规范与 12 处系统 `Form` 改造清单

### 6.1 核心可复用组件库（建议拆分目录或独立文件规范注册）
1. `BojiPageHeader`：统一无框页面头（可选纯中文眉标 + 大标题 + 副文 + 右侧操作槽）。
2. `BojiSectionCard`：纸面卡片容器（支持标题、右侧动作、可选折叠与底部分割线列表项，全面替代系统 `Form` 的 `Section`）。
3. `BojiInputRow` / `BojiTextField` / `BojiNumberField`：统一圆角 `12pt` 暖纸输入槽（`paper` 底 + `1pt line` 描边 + 聚焦态 `ink` 描边），支持键盘 `完成` 工具栏。
4. `BojiStickyDock`：底部安全区粘性操作坞（主按钮或左辅助+右主按钮，顶部分割线 + `paper` 遮底）。
5. `BojiPrimaryButtonStyle` / `BojiSecondaryButtonStyle` / `BojiPill`：统一按压弹簧与对比度约束（彻底清除所有 `.borderedProminent` 系统蓝按钮）。
6. `BojiScrubNumberControl`：高跟手上下轻扫调数输入（用于 `WorkoutEditor` 组数/重量/时间/距离，支持浮动气泡、加减微调、直输键盘）。
7. `BojiProgressFill`：全站统一的液态推进填充（已支持 `edgeColor` 前沿亮线）。

### 6.2 12 处系统 `Form` / `List` 纸面化改造清单

| 优先级 | 页面 / 所在文件 | 现状问题 | 目标改造方案 |
| :--- | :--- | :--- | :--- |
| **P1** | `MealEditor` (`MealEditor.swift`) | 存在两个系统 `Form`，缺乏复用效率 | 改为纸面卡片流 + 常吃餐食一键复用横条 + 底部双态粘性坞 |
| **P1** | `NutritionPlanEditor` (`MealEditor.swift`) | 大段嵌套 `Form` + 裸按钮 | 改为纸面餐次卡片流 + 粘性保存/安排坞 |
| **P1** | `BodyEntryView` & `BodyHistoryView` (`BodyViews.swift`) | `Form` + `List` 混用 | 录入改纸面单卡弹窗 + 快捷数值滑块/步进；历史改纸面卡片时间流 + 左滑归档 |
| **P1** | `WorkoutEditor` 训练信息 Sheet (`WorkoutEditor.swift`) | 铁面弹出的「训练信息」仍为系统 `Form` | 改为 `.paperSheet()` 纸面卡片弹窗（标题/时间/备注） |
| **P2** | `TrainingProgramEditor` & `TrainingDayEditor` (`TrainingProgramEditor.swift`, `Editors.swift`) | 系统 `Form` + `EditButton` + 导入 `List` | 改为纸面卡片流 + 原生可拖拽训练日卡片 + 粘性保存坞；导入弹窗改纸面列表 |
| **P2** | `CustomExerciseEditor` (`ExercisePicker.swift`) | 裸 `Form`，甚至未挂 `.pageCanvas()` | 纳入纸面卡片流 + 类型胶囊选择器 + 粘性主按钮 |
| **P2** | `TrainingProgramLibrary` (`TrainingHub.swift`) | 「新建计划」使用系统默认蓝 `.borderedProminent` | 替换为 `BojiPrimaryButtonStyle()` 墨黑主按钮与统一卡片 |
| **P2** | `AgentComposer` (`AgentViews.swift`) | 系统 `Form` + `WORK TOGETHER` 英文眉标 | 改为纸面卡片流 + 中文标题 + 粘性发起任务按钮 |
| **P3** | `SettingsView` (`SettingsView.swift`) | 系统 `Form` 分组 | 改为 `BojiSectionCard` 纸面分组列表 + 规范 Switch (`signal` tint) |
| **P3** | `DataPortabilityView` (`DataPortabilityView.swift`) | 系统 `Form` 分组 | 改为纸面分组卡片（导入卡 + 导出卡 + 预览卡） |
| **P3** | `ManualPairingView` & `PairingConfirmationView` (`PairingForm.swift`, `PairingScanner.swift`) | 系统 `Form` 弹窗 | 改为纸面居中认证卡片 + 粘性主按钮 |

---

## 七、工程红线与分期落地计划

### 7.1 不可破坏的工程红线
1. **云端 Schema 零破坏**：严格兼容 `service/schema.ts` 中的 `workoutSchema.strict()`，本机暂停状态与灵动岛指令全部留存在 `WorkoutCommandJournal`，不得向同步 JSON 注入未知字段。
2. **`accessibilityIdentifier` 零丢失**：`BojiUITests.swift` 与 `scripts/validate-*.ts` 依赖的所有既有标识必须完整保留；保留 `TrainingStartPreviewSheet`（`trainingPreFlight` / `confirmStartWorkout` / `cancelStartWorkout`），对取消待命态后的组内断言做同步对齐且不削弱业务校验。
3. **Xcode 工程安全**：严禁运行 `scripts/generate-xcode-project.py` 覆盖手调配置；若抽离新 Swift 文件（建议抽 `BojiDesignSystem.swift`、`BojiScrubNumberControl.swift` 等），须手动规范注册进 `ios/Boji.xcodeproj/project.pbxproj` 并保证 `plutil -lint` 返回 `OK`。
4. **无障碍全覆盖**：全量支持 `@Environment(\.accessibilityReduceMotion)` 与 `Dynamic Type`（含 `accessibility-medium` 布局回退与 `>= 44pt` 触控热区）。

### 7.2 分期实施节奏（浏览器原型确认后执行）
- **Phase 1 · 核心地基、战前简报与高频训练台**：建立 `BojiType` / `BojiSpace` / 统一 `BojiStyle` 资产层 → 改造 `TrainingHub`（去重顶部、收拢日历、嵌入练前备忘与肌群恢复摘要）与升级版 `TrainingStartPreviewSheet`（上次对战/超负荷目标 + 肌群恢复雷达 + 练前备忘，防误触确认即自动起表）→ 重构 `WorkoutEditor`（取消待命态、实装 `BojiScrubNumberControl` 即时上下滑改数、长按拖动排序与 ContextMenu 换动作/编辑、统一左滑删组）→ 升级 `BojiWidgets` & `WorkoutActivity` 灵动岛全闭环 → 重构 `ExerciseVisual` 支持 3/4 立体双关键帧交互与首期核心动作资产接入。
- **Phase 2 · 饮食、我的与 12 处表单统一**：重构 `DietView` 一键确认与 `MealEditor` 常吃复用；重构 `ProfileView` 顶部隐藏式吸顶胶囊与信息分层；完成全站 12 处 `Form` / `List` 纸面化统一与 `WorkoutReviewView` / `AccountView` 英文眉标清理。
- **Phase 3 · Agent 字体收敛与全量回归验收**：收敛 `AgentLinks` / `AgentHub` 至 `BojiType`；同步更新并跑通 `BojiUITests`、`pnpm test`、`validate-workout-logic.py --check-cloud-schema` 与模拟器各尺寸/无障碍字号/减弱动态效果截图核验。
