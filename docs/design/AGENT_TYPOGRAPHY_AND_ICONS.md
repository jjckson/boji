# 波吉 Personal Agent · 字体排版系统与定制矢量图标规范

> **设计目标**：彻底告别「默认系统黑体 + 冰冷开发者控制台」的平庸感，为 Agent 端建立一套**「温润圆体 × 杂志编辑部衬线」**的专属字体层级，并配套完整的**定制 SVG / SwiftUI 原生矢量品牌 Logo 与分类符号系统**。

---

## 一、字体系统升级（`AgentType`）

### 1. 现状诊断：为什么现在的字体显得“太普通”？
- 当前 `AgentHub.swift` / `AgentLinks.swift` 全部堆砌 `.font(.system(size: 13~16))`，无字族区分、字重差微弱、字距与行距缺乏编排感；
- 与用户喜欢的「手工毛毡小团子 + 暖纸手账」气质严重脱节。

### 2. 新版字体黄金搭档（零包体体积，100% iOS 原生可用）
在 `ios/Boji/Components.swift` 或独立文件 `ios/Boji/AgentDesignSystem.swift` 中统一封装 `AgentType` 字体体系（禁止业务视图再手写散乱的 `.system(size:)`）：

| 角色层级 | SwiftUI 定义 | 视觉效果与使用场景 |
| :--- | :--- | :--- |
| **`editorialDisplay`**（页头大标题） | `.system(size: 28, weight: .bold, design: .rounded)` + `.tracking(-0.3)` | 首页无框大标题「我的助手」、向导大标题「你想邀请哪位助手？」——英文/数字呈温润饱满的 **SF Pro Rounded**，彻底去掉冰冷科技感 |
| **`editorialQuote`**（教练评价金句 / 头条首句） | 自定义衬线优先：`Font.custom("Songti SC", size: 19).weight(.bold)`（回退 `.system(size: 19, weight: .bold, design: .serif)`）+ `lineSpacing(5)` | **点睛之笔**：用于教练训练评价的第一句核心洞察与欢迎语标题。深墨色精致人文衬线落在暖纸卡片上，瞬间呈现独立杂志与手账质感 |
| **`cardTitle`**（卡片标题 / 伙伴名称） | `.system(size: 16, weight: .semibold, design: .rounded)` | 伙伴姓名（`Claude`、`Cursor`）、功能磁贴标题、更改记录标题 |
| **`body`**（舒适正文） | `.system(size: 14.5, weight: .regular, design: .rounded)` + `lineSpacing(5.5)` | 评价展开正文、引导副文——放宽行距，提升长文呼吸感 |
| **`metricNum`**（数值与变化胶囊） | `.system(size: 14, weight: .semibold, design: .rounded).monospacedDigit()` | `60 kg → 65 kg`、近 7 天统计数字、组数统计——圆润等宽数字，**禁用冷硬的 `.monospaced` 代码字体**（仅在折叠后的原始 MCP URL 框内保留 `.monospaced`） |
| **`eyebrow`**（时间分组与小眉标） | `.system(size: 11.5, weight: .semibold, design: .rounded)` + `.tracking(1.1)` | `今天 · 2 条`、`第 1 步 / 共 3 步`、`开放权限` 等轻盈引导标签 |
| **`pill`**（胶囊与微徽章） | `.system(size: 12, weight: .semibold, design: .rounded)` | `只读`、`可微调`、`教练评价`、`计划微调` |

### 3. Dynamic Type 与字形兼容性保障
- `editorialQuote` 若使用 `Font.custom("Songti SC", size: 19, relativeTo: .title3)`，必须使用带 `relativeTo:` 参数的构造方法（iOS 14+ 原生支持 Dynamic Type 缩放）；
- 验证 `STSongti-SC-Bold` / `Songti SC` 在真机简体中文环境可用，封装辅助函数先检测 `UIFont(name: "STSongti-SC-Bold", size: size)`，存在则使用，否则无缝回退 `.system(size: size, weight: .bold, design: .serif)`，保证任何系统语言环境下零报错。

### 4. 可选进阶字体升级（后续若想连中文正文也全面圆润/手账化）
若用户未来愿意增加约 3–6 MB 包体以换取更极致的中文字形辨识度，预留以下 2 个开源可商用字体升级位（只需在 `Info.plist` 注册 `UIAppFonts` 并在 `AgentType` 内一行切换即可）：
- **手账温润人文向**：`LXGW WenKai`（霞鹜文楷，SIL OFL 开源）用于 `editorialQuote`；
- **现代圆润无衬线向**：`Resource Han Rounded`（思源柔黑，SIL OFL 开源）用于 `editorialDisplay` 与 `cardTitle`。

---

## 二、定制矢量图标与品牌徽标系统（`AgentBrandIcons.swift`）

> **核心原则**：高频小图标（`16pt–40pt`）全部采用 SwiftUI `Shape` / 原生路径绘制（或放入 `.xcassets` 作为 PDF/SVG Template Vector），**禁止在界面上只堆纯文字**，也禁止用生硬的默认系统 Emoji 充当 UI 图标。

### 1. 主流 Agent 品牌矢量徽标套件（`AgentBrandGlyph`）
根据 Agent 名称（不区分大小写模糊匹配，如含 `claude`、`chatgpt`/`gpt`/`openai`、`cursor`、`codex`、`antigravity`/`gemini`、`dot`）自动匹配专属几何徽标 + 柔和品牌色底，彻底告别千篇一律的“单字母黑圆圈”：

| 匹配关键词 | 品牌名 | 矢量图形设计（SwiftUI `Path` 几何绘制） | 建议徽标配色（克制融入暖纸系） |
| :--- | :--- | :--- | :--- |
| `claude` | **Claude** | 8 瓣放射状星芒/太阳花几何标（圆润笔端） | 暖陶土底 `#EEDBD0` + 深棕墨标 `#B85A32`（或选中态墨黑底 + 暖陶标） |
| `chatgpt` / `gpt` / `openai` | **ChatGPT** | 极简六瓣环形交织花结几何标 | 鼠尾草浅绿底 `#DCEAE4` + 深墨绿标 `#1E6B52` |
| `cursor` | **Cursor** | 极简双切面立体指针/棱镜几何标 | 浅岩灰底 `#E4E5E2` + 墨黑标 `#121412` |
| `codex` | **Codex** | 圆角双环/极简指令星标（`>_` 圆润化几何） | 浅烟蓝灰底 `#DFE6ED` + 深海墨标 `#1F3B5C` |
| `antigravity` / `gemini` | **Antigravity** | 上升轨道四芒星几何标 | 淡柠暖底 `#ECF5C8` + 墨黑标 `#121412` |
| `dot` / `dots` | **dots** | 三颗错落渐大圆点几何标（居中一粒柠黄点睛） | 暖砂底 `#E7E4DB` + 墨黑与柠黄点 |
| 其他 / 自定义 | **自定义助手** | **波吉炭团小精灵极简剪影**（圆润墨黑剪影 + 两只奶白椭圆小眼！） | 墨黑底 `#121412` + 奶白双眼 `#F1F0EA` |

> **统一视觉效果**：每个品牌徽标放在圆润的 `Squircle`（连续圆角 `RoundedRectangle(cornerRadius: size * 0.30, style: .continuous)`）或圆形底板中，无论在首页横幅、动态卡片左上角、还是「添加 Agent」的 2×3 选择网格中，都能一眼识别、极具精致产品感！

### 2. 5 大开放资料专属矢量图标（替换死板纯文字开关）
在 `AgentDataKind` 上新增 `iconName` 与简短人话副标题，用于「添加 Agent」第 2 步的 **2 列可视化功能磁贴**：

| `AgentDataKind` | 显示名 | 一句话短副标（≤ 8 字） | 图标（SF Symbol 精挑 / 定制矢量） |
| :--- | :--- | :--- | :--- |
| `.workout` | **训练记录** | 动作、组数与重量 | `dumbbell.fill`（或定制极简杠铃片矢量） |
| `.meal` | **饮食摄入** | 餐食与三大营养素 | `fork.knife` / `takeoutbag.and.cup.and.straw.fill` |
| `.body` | **身体数据** | 体重与体脂趋势 | `figure.stand` / `scalemass.fill` |
| `.page` | **计划与笔记** | 训练周期与复盘 | `book.pages.fill` |
| `.profile` | **目标与偏好** | 增肌减脂与器材 | `target` |

### 3. 动态流、权限与管理页微符号体系
- **分段筛选条**：
  - 全部：`sparkles`
  - 教练评价：`quote.opening`（或 `text.quote`）
  - 计划微调：`slider.horizontal.3`（或 `arrow.left.arrow.right`）
- **权限 2 选 1 视觉大卡**：
  - 只读：`eye.fill`（标题「只看给建议」，副标「仅读取资料并生成复盘评价」）
  - 读写：`pencil.and.outline`（标题「允许帮我调整」，副标「可微调计划与记录，随时一键撤销」）
- **管理页 2×2 信任徽章图标**：
  - 仅读授权：`lock.shield.fill`
  - 留痕可溯：`clock.arrow.trianglehead.counterclockwise.rotate.90`
  - 手机确认：`checkmark.seal.fill`
  - 随时撤销：`arrow.uturn.backward.circle.fill`

### 4. 毛毡小团子原生矢量占位组件（`AgentMascotPlaceholder`）
当上述 `AGENT_ILLUSTRATION_PROMPTS.md` 中的某张毛毡插画尚未导入 `Assets.xcassets` 时，使用一个极简优雅的 SwiftUI 原生矢量小团子画布占位（暖米纸圆角卡 + 墨黑圆润小团子剪影 + 奶白椭圆双眼 + 对应场景的柠黄小道具），保证**第一天跑起来界面就完整好看，用户后续放进 AI 生成的毛毡 PNG 后无缝自动替换**！
