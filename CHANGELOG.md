# 项目更新历史

## 开发版 · 手绘重影检查

- 「整理」新增只读手绘重影检查，按需分帧扫描。分页对比个人手绘和已渲染的包标记，可分别定位并查看来源、距离和缩放区间。
- 检查会跳过共享笔记。编辑中或无法核对编辑锁时暂停，读取不完整时提示，地图重建后需要刷新。全图诊断报告仍不包含个人手绘。

## 开发版 · P3.11e

- 覆盖范围增加「后画优先」。默认沿用「保留优先」，每张地图单独选择。支持撤销切换、本次应用和按存档保存。
- 点阵展示生效范围，指针提示用于核对边界，加减号显示应用后会变化的标记。覆盖查询列出当前优先级，游戏内说明新增「覆盖范围」页。
- 只有保存「后画优先」才会升级该存档的本地覆盖规则文件。旧版拓展无法加载新版规则文件。

## 开发版 · 游戏内操作说明

- CML 管理器和「整理」工具栏新增中英文说明，包含 Shift + 右键查询、框选快捷键、重叠定位、包内去重、导出更新与回退。支持大字体分页和 Esc 返回。
- 补测诊断列表及 A、B 定位，沿用原有检测范围。

## 开发版 · P3.11d

- 新建全图包默认使用「全图通用」，不再根据标记中心推测所属模组。可手动指定归属或自动分组。已有包沿用原归属。
- 全图新建时建议未占用的包 ID。选择已有包取材会带入可编辑的作者名。更新时提示合入或替换的目标地区，保留原有覆盖确认。
- 新归属需要支持它的主模组和拓展。向旧版分享时可改用原版或模组地图归属。

## 开发版 · P3.11c

- 大地图空白处 Shift + 右键可进入「大标签常显」。每条大标签可独立切换，设置仅保存在本机，默认关闭。
- 模板说明改为同屏彩色缩放对照图，支持点击选行，另列手写笔记作参考。
- 作者工作台支持同一地图的多条大标签，列表按逻辑地图筛选。已知地图范围外的坐标需再次确认保存。
- 全图诊断优先显示本地化地图名，并保留原始目录供核查。

## 开发版 · P3.11a / P3.11b

- 编辑横栏和框选工具栏提示自动换行。「漫游」改名为「拖动地图」，大标签与包标记调样式时可中键拖图。
- 新增森林、街道、小型水域模板，工作台支持双语模板选择和说明页。纠正 13 条兴趣点标记继承的缩放范围。
- 大标签按模板限制缩放区间。编辑时可以临时常显，检查显示范围时切回实际效果。保留原版图层和个人笔记。

## 开发版 · P3.10

- 大选区改为分帧预览。超过 32 条时改用采样点，正式导出仍完整重扫、排序并检查数量上限。
- 优化密集标记排序和托管符号的重复读取。切换存档时释放旧编辑引用，保留未完成的磁盘编辑锁。
- 符号身份、属性或列表读取出错时，保留可重试的托管记录，拦截不完整的编辑清理和导出。修复原版地名重写遇到短暂读取失败后无法还原的问题。
- 增加可在本机 B42 Kahlua2 运行的性能基准，覆盖 100、500、2,000 和 5,000 条标记。

## 开发版 · P3.9d / P3.9e

- 作者工作台新增「标识核对」，可检查 Mod ID、别名、工坊 ID 并复制报告。候选列表优先精确匹配，标准化结果相同的不同 Mod ID 分开列出。
- 新增「重读数据」。在游戏内刷新已构建的标签、模板、原版改写和双语地名，保留第三方 API 注册项。文件缺失、构建版本混用或校验失败时保留旧数据。刷新地图失败时回退并尝试重新显示。
- 重读成功会重置作者表单和临时预览，请先同步需要保留的改动。

## 开发版 · P3.9c

- 作者工作台新增「未收录」页，列出本局已加载且尚未收录的模组地图。可按地名状态筛选、跳转和预填草稿。
- 同一工坊下的不同 Mod ID 分别核对。地图归属不明时只提供定位，地图重载或归属改变后需重新选择。

## 开发版 · P3.9b

- 作者工作台新增单点移除与还原预览。确认前可核对名称、坐标、共用翻译和组内最后一个标签提示。
- 模组地图及原版补充点移除最后一个标签后仍保留分组标识。原版地标只撤销所选点位的覆盖。
- 同步工具按数字顺序处理同毫秒的草稿，移除前重新核对分组、点位、双语名称和样式。请配套更新本地同步脚本。

## 开发版 · P3.9a

- 主模组作者工作台支持地图定位和大标签样式预览。可调整颜色、透明度、字号比例、旋转、锚点和显示范围，支持撤销和取消。
- 地图预览使用临时托管标记。原版地标按点位更新，关闭接管后恢复原有样式。
- 同步工具可将工作台样式写入模组地图、原版补充点和原版地标数据。旧草稿没有提供的样式字段继续保留。

## 开发版 · P3.8b

- 导入、更新和历史回退支持在地图上查看差异，按变更类型筛选、定位标记、查看和复制前后数据。
- 支持编辑本地包信息、添加地区、调整地图归属，逐组核对疑似重复标记。
- 属性列表新增「批量」。可跨地区移动、复制或替换选中的缺失图标。覆盖前重新核对源文件、编辑锁和图标来源，继续保留三份历史备份。

## 开发版 · P3.8a

- 在标签包管理器的「整理」中加入「属性」。可编辑一个本地地区内的文字和图标，支持列表多选、地图框选、九宫格锚点、拖动定位及缩放范围预览。
- 新增二维色板、色相与透明度滑条、HEX / RGB 输入、本地收藏色和最近用色。可吸取指定样式、恢复勾选项默认值或逐步撤销。
- 修改以草稿保留，地图仅预览首个目标。写入前核对编辑锁、原文件和容量限制，保留未改字段，沿用覆盖确认和历史备份。

## 开发版 · P3.7d

- 从地图覆盖查询打开全图诊断，查看地图加载顺序、未收录地图和连续重叠范围。点击条目可定位，再查看该点的覆盖判定。
- 检查启用的标记及包地区，列出地图归属疑点、缺失的图标与已声明的模组来源、同点重复项和异常坐标。结果按需刷新，每页最多 40 条，支持复制完整或分类报告。
- 归属检查会核对声明地图本身的地形区块。下层地图被正常覆盖时，仍承认它在该处的地形。

## 开发版 · P3.7c

- 覆盖范围可选择「本次应用」或「保存到此存档」。清除已保存的范围需要再次确认，只清除当前地图目录的规则。
- 覆盖查询显示规则来源。在地图缺失、顺序不符或 Mod ID 变更时暂停对应规则并提示复核。
- 保存前检查文件是否变化，覆盖前备份上一版，写后回读核对。文件无法识别时保留原文件，仍可临时试用范围。

## 开发版 · P3.7b

- 标签包拓展新增局部覆盖例外。支持矩形、钢笔、变化预览、撤销和恢复默认。保留区优先于隐藏区。
- 范围按地图目录区分，仅本次游戏有效。预览不写入标签包或存档，过期预览会阻止应用。

## 开发版 · P3.7a

- 新增地图覆盖查询。按 Shift + 右键查看当前位置的生效地图、加载顺序，以及本格内各标记保留或隐藏的原因。
- 支持点击列表定位隐藏标记并复制报告。定位十字随窗口关闭清除，不写入存档。

## Version 1.0 - 2025-09-11 CustomMapLabels

新增:
---Blackpine County[黑松县]---(3363546437)---
---PeaceTown[寂静镇]---(3561017137)---
---Riverside Mansion Unofficial[河畔豪宅]---(3485388592)---
---Camden County[康登县]---(3485388592)---
---

## Version 1.1 - 2025-09-29 CustomMapLabels

新增:
---Hartburg [哈特堡]---(3363546437)---
---Cathaya Valley [银杉谷]---(3561017137)---
---

## Version 1.2 - 2025-10-12 CustomMapLabels
fix:强制将键转为小写进行匹配
*统一变量使用并改进默认值处理

新增:
---Frogtown[青蛙镇]---(3449473111)---
---Brink[布林克镇]---(3551791831)---
---

## Version 1.3 - 2025-10-13 CustomMapLabels
fix:修复地图标签重复的问题
感谢 [NKD] SyCO PRiNCESS 提交的信息
新增:
---Fort Boonesborough[布恩斯伯勒堡]---(2968421358)---
---Project Indiana Expansion[印第安纳州扩建计划]---(3507117617)---
---

## Version 1.4 - 2025-10-17 CustomMapLabels
感谢 [NKD] SyCO PRiNCESS 提交的信息
新增:
---Muldraugh FireDept[马尔德劳消防局]---(3585472912)---
---Buck's Hideaway[巴克的藏身处]---(3553081863)---
---

## Version 1.0 - 2025-10-17 MoreVanillaLabels
首次发布
感谢 [NKD] SyCO PRiNCESS 提交的信息

新增
---Vanilla Wrecking Yards[原版废车场]---(B42)---
---

## Version 1.5 - 2025-10-17

现在支持的Mod Option中进行设置
后续将添加大量原版标签补充
原版标签默认不显示,如有需求请前往Mod Option自行启用

---
## Version 1.6 - 2025-10-23

新增
---Kentucky Center Manor[肯塔基中心庄园]---(3528889511)---
---West Point Beach Houses[西点沙滩小屋]---(3528889511)---

---
## Version 1.7 - 2025-10-27

+ Added "Self Storage" Location POI Labels For Vanilla Locations.
+ Added "Self Storage" Location POI Labels For Mod Map Locations:
   - Camden County.
   - Constown.
   - Project Indiana.
   - Raven Creek.
   - Safeharbor Garrison.
   - Sector-7 Breach.
   - West Point Expansion
+ Added "Train yard" Location POI Label For Mod Map Locations:
   - Camden County.

---
## Version 1.8 - 2025-11-09
+ Added Labels For Mod Map
- [url=https://steamcommunity.com/sharedfiles/filedetails/?id=3602388131]Greenleaf B42 version[/url](绿叶镇 B42版本)
- [url=https://steamcommunity.com/sharedfiles/filedetails/?id=3594561992]GTA 6 - Jason's house - B42[/url](杰森的房子)
- [url=https://steamcommunity.com/sharedfiles/filedetails/?id=3591833551]Brandenburg Beach Houses - B42[/url](勃兰登堡沙滩小屋)
- [url=https://steamcommunity.com/sharedfiles/filedetails/?id=3600377019]Foxtrot Warehouse B42[/url](福克斯军事仓库)
- [url=https://steamcommunity.com/sharedfiles/filedetails/?id=3600376699]Rockville[/url](岩石镇)
- [url=https://steamcommunity.com/sharedfiles/filedetails/?id=3598255959]Bunker Zero[/url](零号地堡)

---
## Version 1.9 - 2025-12-13
+ Added Labels For Mod Map
- [url=https://steamcommunity.com/sharedfiles/filedetails/?id=3606927986]Estate 39[/url](39号公馆)

---
## Version 2.0 - 2026-01-05
+ Added Labels For Mod Map
- [url=https://steamcommunity.com/sharedfiles/filedetails/?id=3638880637]Yanghu Town[/url](杨湖镇)
- [url=https://steamcommunity.com/sharedfiles/filedetails/?id=3629346494]Shamrock Farm[/url](三叶草农场)
- [url=https://steamcommunity.com/sharedfiles/filedetails/?id=3609837689]Quella's Castle[/url](瑰拉城堡)

---
## Version 2.1 - 2026-01-20
+ Added Labels For Mod Map
- [url=https://steamcommunity.com/sharedfiles/filedetails/?id=3644794945]Maplewood[/url](枫木镇)

---
## Version 2.2 - 2026-02-22
+ Added Labels For Mod Map
- [url=https://steamcommunity.com/sharedfiles/filedetails/?id=3666180085]Dawn Town[/url](拂晓镇)
- [url=https://steamcommunity.com/sharedfiles/filedetails/?id=3580819781]Safe Zone-Chinese Survivors’ Community[/url](亚特兰大华人社区)
- [url=https://steamcommunity.com/sharedfiles/filedetails/?id=3659676359]Anruisi Town[/url](安瑞斯镇)
- [url=https://steamcommunity.com/sharedfiles/filedetails/?id=3659221974]White forest ridge[/url](白森岭)
- [url=https://steamcommunity.com/sharedfiles/filedetails/?id=3665994726]Delta-Creek-Munitions[/url](德尔塔河弹药工厂)
- [url=https://steamcommunity.com/sharedfiles/filedetails/?id=3662265843]S.T.A.B Bunker[/url](“尖刺” 通讯站)
- [url=https://steamcommunity.com/sharedfiles/filedetails/?id=3636964628]Uncle Red's Bunker[/url](红叔地堡)
- [url=https://steamcommunity.com/sharedfiles/filedetails/?id=3670395687]SerenityBunker[/url](宁静地堡)
- [url=https://steamcommunity.com/sharedfiles/filedetails/?id=3666566299]BLACKSTONE[/url](黑石国家公园)
- [url=https://steamcommunity.com/sharedfiles/filedetails/?id=3649786938]Mockingbird[/url](知更鸟镇)
- [url=https://steamcommunity.com/sharedfiles/filedetails/?id=3649120915]Lab Road[/url](研究所道路)
---

## 创意工坊同步 · 2.3–2.8

以下更新由无聊的栀子发布，详见 [Steam 创意工坊更新记录](https://steamcommunity.com/sharedfiles/filedetails/changelog/3559737194)。

| 版本 | 发布日期 | 主要变化 |
| --- | --- | --- |
| 2.3 | 2026-03-17、04-11 | 适配 B42.15 和 B42.16，新增唐人街及拓展、三处避难所和十字路口检查站。 |
| 2.4 | 2026-06-01 | 适配 B42.18，新增海棠镇、归来之地、梅肯和切斯顿。 |
| 2.5 | 2026-06-21 | 适配 B42.19，新增雪松山，调整白森林和白森岭的位置。 |
| 2.6 | 2026-07-07 | 新增落日湖、格林波特和四叶草湖畔农庄。 |
| 2.7 | 2026-08-21 | 新增猫又岭、新哈特堡、内利斯空军基地和汐汐的静谧之所，支持柳溪镇 2026 版。 |
| 2.8 | 2026-11-15 | 新增麦田镇、大熊湖和兔杂镇。 |

与 2.2 相比，2.8 的文件还包含马尔德劳军事检查站和路易斯维尔国际机场的标签，以及中英文地图和选项界面的 JSON 翻译。

## 仓库修订 · 2026-12-15（未发布至工坊）

- 为旧版中英文 TXT 补齐 23 个新标签，与 JSON 翻译保持一致。
- 补齐英文版的切斯顿、内利斯空军基地和勃兰登堡监狱，修正马尔德劳消防局的键名大小写并去除重复项。
- 修正十字路口检查站、路易斯维尔国际机场和四叶草湖畔农庄的工坊编号注释。

---

## Version 3.0.0 - 2026-12-15（架构全面重构）

### 核心 Bug 修复
- **修复 42 条原版硬编码地标汉化静默失效**：废弃破坏大小写的 `string.lower` 键生成逻辑，改用显式原版重写映射表（支持 `<br>`/`<BR>` 归一化）+ 保大小写启发式兜底，并支持关闭开关后无损还原原文。
- **修复 `PZAPI.ModOptions:create` 参数顺序反转**：持久化 ID 固定为 `"CustomMapLabels"`，解决切换游戏语言导致玩家配置丢失的问题。
- **修复选项改动无法即时生效与类型兜底隐患**：补齐 `options.apply()` 回调与统一安全读取接口，点击应用即刻刷新地图标签，无需重进存档。
- **修复中途卸载地图模组产生“幽灵残留标签”**：同步引擎改为全量托管键清理，并新增位置+键去重逻辑杜绝重影。
- **移除 `OnGameStart` 强行弹窗 Hack**：改为 Hook `ISWorldMap:initDataAndStyle` 与 `ShowWorldMap` 实现零闪屏延迟注入，并在切存档时重置会话状态。

### 架构与功能升级
- **模块化运行时框架**：拆分为 `CML_Registry`、`CML_Options`、`CML_Engine`、`CML_Hooks`、`CML_DebugTool` 五大客户端模块，开放第三方注册 API（`CustomMapLabels.registerMod` / `registerTemplate` / `registerVanillaGroup` / `registerRewrite`），支持多级模板继承与 `modIds` 别名数组。
- **全新 ModOptions 面板**：新增原版汉化独立开关、分类过滤（城镇 / POI / 建筑 / 水系）、全局字号倍率（0.5x~2.0x）、地图图层配色继承模式及手动刷新按钮。
- **内置维护者右键踩点工具**：支持在世界地图右键一键复制 JSON/Lua 标签模板与控制台检视附近地图符号。
- **SSOT 单一数据源与自动化构建**：数据全部迁入 `data/*.json`，由 `tools/validate.py` 与 `tools/build.py` 自动生成 Lua 数据、新版 B42 `.json` 翻译及双语创意工坊目录文档，新增 GitHub Actions CI 与 Python/Lua 双重自动化测试。
- **仓库瘦身**：全面切向新版 B42 JSON 翻译（移除旧版 `.txt`），清理冗余顶层 `mod.info`、空 `common/` 目录及 `overlap/` 历史素材目录。

## v3-dev（未发布）

### P3.6 地图归属与标签包维护

- 新建标签包可从一个已有地区提取全部或部分标记，支持合并自绘、减选、保留缺失图标依赖及保存前复核来源。
- 主模组分帧建立地图索引。作者工作台与导出窗口优先使用地块归属建议。新增可选的下层标记隐藏、调试网格和未收录地图临时地名。
- 管理器新增「整理」。支持跨包勾选地区另存、同 ID 自动加后缀、本地地区改名与移除、覆盖预览差异及最近三份备份回退。备份回读失败时中止覆盖。
- 构建时以 ASCII 表达式保留含非 ASCII 字符的 Mod ID，覆盖亚特兰大华人社区的弯引号匹配。
- 保留原版数据和现有存档格式。地图搜索、玩法扩展及原版地点补录暂缓。

### 工作台及编辑体验

- 主模组作者工作台可读取已有标签配置，按列表跳转和编辑模组地标、原版地标及补充点。新增原版单点数据与可逆预览，同名地标可分别调整。
- 草稿同步区分同工坊下的不同逻辑地图，修正 Kentucky Center Manor 的工坊 ID 为 `3494693499`。补充草稿认领、归档与失败恢复检查。
- 标签包管理器支持点击缺失模组复制名称和 ID，修复点击地图后窗口被遮挡、需要重复点击 CML 才能打开的问题。
- 地区编辑提示条随地图显示，使用原版工具时保持可见。分帧刷新预览，强化草稿清理与个人笔记保护，增加「保留笔记退出」。
- 修复地图初始化与重新打开时的托管标记识别问题，补充主模组、标签包联调和同步脚本回归测试。
