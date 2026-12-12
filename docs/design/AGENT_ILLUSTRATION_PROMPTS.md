# 波吉 Personal Agent · 毛毡插画视觉资产与生图 Prompt 清单

> **基准参考图**：`ios/Boji/Assets.xcassets/AgentInvitation.imageset/illustration.png`
> 所有新增插画必须 100% 延续该图的手工毛毡与牛皮纸拼贴质感，无缝融入波吉暖纸界面（`#F3F1EB`）。

---

## 一、统一画风圣经（Master Style DNA）

生成所有图片时，保持以下 5 个核心视觉特征一致：

| 视觉要素 | 规范值 | 说明 |
| :--- | :--- | :--- |
| **背景底色** | `#F3F1EB`（暖米纸色） | 带极轻微的手工纸张纤维纹理，无边框、无渐变光晕，确保放进 SwiftUI `BojiStyle.paper` 时边缘无割裂感 |
| **主角 IP** | 波吉炭团小精灵 | 圆润胖乎乎的哑光黑炭毛毡材质（charcoal-black matte wool felt），无嘴、无鼻、无多余五官，仅两只微长奶白色（`#F1F0EA`）椭圆大眼睛，短圆手臂与短圆腿 |
| **人手 / 道具** | 牛皮纸（`#D6C7B2`）+ 墨黑袖口（`#121412`） | 与 `AgentInvitation` 保持同一只极简牛皮纸质感人手 |
| **点睛强调色** | `#D2F53C`（信号柠黄） | 每张图只在一处关键道具上使用（卡片、迷你哑铃、盾牌、书签、星点），绝不大面积铺满 |
| **光影与构图** | 棚拍柔和漫反射光 + 底部微柔接触阴影 | 四周留足干净空白（安全边距 ≥ 15%），**零文字、零字母、零水印** |

---

## 二、插画清单与放置路径

| 编号 | Asset 名称（放入 `ios/Boji/Assets.xcassets/`） | 使用页面 | 比例 | 状态 |
| :--- | :--- | :--- | :--- | :--- |
| 已有 | `AgentInvitation.imageset` | 添加 Agent Step 3（邀请已生成 / 复制给 Agent） | 3:2 | 已就位 |
| **P1** | `AgentEmptyWelcome.imageset` | Agent 首页首次空态（未连接任何 Agent） | 3:2 | **已生成并入库** |
| **P2** | `AgentConnectedSuccess.imageset` | 连接成功庆祝页（替换旧版系统大绿勾） | 3:2 | **已生成并入库** |
| **P3** | `AgentApprovalHandshake.imageset` | 手机弹窗「确认连接 Agent」顶部头图 | 3:2 | **已生成并入库** |
| **P4** | `AgentEmptyFeed.imageset` | 已连接但暂无评价/更改动态的空态页 | 3:2 | **已生成并入库** |
| **P5** | `AgentAvatarDumbbell.imageset` / `AgentAvatarBowl.imageset` / `AgentAvatarGlasses.imageset` | （可选）内置 3 款毛毡小团子头像，供用户给不同助手选用 | 1:1 | P2 可选 |

> **工程容错约定（给前端实现方）**：代码中使用 `UIImage(named: "AgentEmptyWelcome")` 条件加载；若用户尚未生成并放入某张 PNG，自动回退展示 `AgentMascotPlaceholder` 原生矢量小团子占位图，**绝不出现空白或破图**；用户后续将 PNG 放入对应 `.imageset` 后即自动生效。

---

## 三、可直接复制使用的生图 Prompt

### P1 · `AgentEmptyWelcome`（首次欢迎 · 未连接任何 Agent）
- **画面构想**：毛毡小团子一只小手热情挥手打招呼，另一只手轻松举着一支信号柠黄迷你圆润哑铃，旁边飘着两颗极简墨黑小圆点。
- **推荐比例**：`3:2`（建议输出 `1536×1024` 或相近分辨率）

```text
Minimalist tactile craft illustration on a clean solid warm cream paper background (#F3F1EB), strictly matching a handmade matte wool felt and paper-cut collage aesthetic. A cute chubby round charcoal-black matte wool felt mascot character with two simple off-white (#F1F0EA) vertical oval eyes, no mouth, happily waving one stubby round arm in greeting while holding a tiny rounded neon lime-yellow (#D2F53C) dumbbell in its other hand. Two tiny matte black floating dots nearby. Soft diffused studio lighting, subtle fibrous wool felt texture and fine matte paper grain, gentle soft contact shadow underneath, generous clean whitespace around the subject, modern editorial minimalism, zero text, zero letters, zero watermark, aspect ratio 3:2.
```

---

### P2 · `AgentConnectedSuccess`（连接成功 · 击掌/碰拳庆祝）
- **画面构想**：从画面左侧伸出与 `AgentInvitation` 同款的牛皮纸人手（带黑炭毛毡袖口），与右侧黑炭毛毡小团子抬起的小圆手轻轻碰拳，接触点绽放一圈极简的信号柠黄小星点与小弧线。
- **推荐比例**：`3:2`

```text
Minimalist tactile craft illustration on a clean solid warm cream paper background (#F3F1EB), handmade matte wool felt and kraft paper collage aesthetic. Entering from the left edge, a minimalist beige kraft-paper hand wearing a charcoal-black felt sleeve cuff gently fist-bumps the raised stubby round paw of a cute chubby charcoal-black matte wool felt mascot character with two simple off-white (#F1F0EA) vertical oval eyes on the right, no mouth. Small playful neon lime-yellow (#D2F53C) sparkle dots and tiny dotted arcs radiate softly around the fist-bump point. Soft diffused studio lighting, rich subtle wool felt fiber and kraft paper texture, gentle grounding shadow, clean composition with generous whitespace, zero text, zero letters, zero watermark, aspect ratio 3:2.
```

---

### P3 · `AgentApprovalHandshake`（手机确认授权 · 安心守护）
- **画面构想**：毛毡小团子居中微歪脑袋，双手稳稳抱着一枚圆润的信号柠黄纸艺盾牌徽章，盾牌中央印着极简墨黑钥匙孔剪影，表达「由你点头放行、随时可撤销」。
- **推荐比例**：`3:2`

```text
Minimalist tactile craft illustration on a clean solid warm cream paper background (#F3F1EB), handmade matte wool felt and paper collage aesthetic. Centered cute chubby round charcoal-black matte wool felt mascot character with two simple off-white (#F1F0EA) vertical oval eyes, no mouth, gently tilting its head while hugging a rounded neon lime-yellow (#D2F53C) matte paper shield badge featuring a minimal clean black keyhole silhouette in the center. Soft diffused studio lighting, fine wool felt fluff and subtle warm paper grain, soft natural contact shadow beneath, balanced minimalist editorial layout with generous whitespace, zero text, zero letters, zero watermark, aspect ratio 3:2.
```

---

### P4 · `AgentEmptyFeed`（已连接但暂无新动态 · 安静待命）
- **画面构想**：毛毡小团子安静坐在一本翻开的牛皮纸训练手账本旁，本子页边露出一枚信号柠黄小书签，轻松、克制、有陪伴感。
- **推荐比例**：`3:2`

```text
Minimalist tactile craft illustration on a clean solid warm cream paper background (#F3F1EB), handmade matte wool felt and kraft paper collage aesthetic. A cute chubby round charcoal-black matte wool felt mascot character with two simple off-white (#F1F0EA) vertical oval eyes, no mouth, sitting peacefully beside an open minimalist beige kraft-paper notebook resting flat, with a small neon lime-yellow (#D2F53C) bookmark tab peeking out from the pages. Soft diffused studio lighting, tactile felt fiber and fine matte paper grain, soft contact shadow underneath, abundant tranquil whitespace, modern editorial craft design, zero text, zero letters, zero watermark, aspect ratio 3:2.
```

---

### P5 ·（可选）3 款 1:1 毛毡小团子定制头像
用于给不同的 Agent 分配专属可爱形象（如训练教练 / 饮食顾问 / 复盘分析）：

**1. 运动头带版（`AgentAvatarDumbbell`）**
```text
Minimalist square portrait avatar centered on a clean solid warm cream background (#F3F1EB), handmade matte wool felt craft style. Close-up head-and-shoulders portrait of a cute round charcoal-black matte wool felt mascot character with two simple off-white (#F1F0EA) vertical oval eyes, no mouth, wearing a tiny snug neon lime-yellow (#D2F53C) woven athletic headband. Soft studio lighting, tactile felt texture, generous clean margin around the head for circular avatar cropping, zero text, zero watermark, aspect ratio 1:1.
```

**2. 营养手账版（`AgentAvatarBowl`）**
```text
Minimalist square portrait avatar centered on a clean solid warm cream background (#F3F1EB), handmade matte wool felt and paper craft style. Close-up portrait of a cute round charcoal-black matte wool felt mascot character with two simple off-white (#F1F0EA) vertical oval eyes, no mouth, peeking cheerfully behind a tiny rounded neon lime-yellow (#D2F53C) leaf-and-bowl paper badge. Soft studio lighting, tactile felt texture, generous clean margin for circular avatar cropping, zero text, zero watermark, aspect ratio 1:1.
```

**3. 复盘眼镜版（`AgentAvatarGlasses`）**
```text
Minimalist square portrait avatar centered on a clean solid warm cream background (#F3F1EB), handmade matte wool felt craft style. Close-up portrait of a cute round charcoal-black matte wool felt mascot character with two simple off-white (#F1F0EA) vertical oval eyes, no mouth, wearing minimalist thin rounded neon lime-yellow (#D2F53C) eyeglasses resting neatly over its eyes. Soft studio lighting, tactile felt texture, generous clean margin for circular avatar cropping, zero text, zero watermark, aspect ratio 1:1.
```

---

## 四、图片导入与裁切注意事项

1. 生成后请检查底色是否为干净暖米白（接近 `#F3F1EB`）；若略偏纯白，在 SwiftUI 中用 `BojiStyle.card`（`#FBFAF6`）或加极淡暖底蒙版与 `cornerRadius: 22` 裁切，就能完全融为一体。
2. 放入 `ios/Boji/Assets.xcassets/<AssetName>.imageset/` 时，保持 `Contents.json` 为 `universal` `1x`（高分辨率 PNG 即可，参考 `AgentInvitation.imageset/Contents.json`），无需改动 `project.pbxproj`。
