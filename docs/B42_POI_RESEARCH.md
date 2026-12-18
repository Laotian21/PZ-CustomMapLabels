# B42 地标反查、搜索与地图覆盖调研

核对日期为 2026-12-18。样本来自本机 Project Zomboid B42、[统一·中文汉化 3556544454](https://steamcommunity.com/sharedfiles/filedetails/?id=3556544454) 和 [MiniMap by Minidoracat 3763913359](https://steamcommunity.com/sharedfiles/filedetails/?id=3763913359)。下列数字只描述这批文件。方法包括静态阅读、字段统计、单张海报目视核验和坐标落点检查，未启动游戏做联调。

**结论**　可以先做一批有证据的地标。优先查游戏自带的建筑命名区和中英文文本，用传单补充名字，用建筑轮廓验证位置。当前没有覆盖全部商铺、分店与入口的权威中英坐标对照表。不能把仓库已有候选点整批转成成品标记。[传单解析交接任务](DEEPSEEK_FLYER_TASK.md)可独立开展。

## 1. 游戏本体能提供什么

以下路径相对游戏 `media/`。`地图/` 代指 `maps/Muldraugh, KY/`，翻译文件位于 `lua/shared/Translate/{EN,CN}/`。

| 数据源 | 实查结果 | 能回答的问题和限制 |
|---|---|---|
| `地图/regions.lua` | 18 个 `BuildingName` 矩形、17 个不同名称标识，有 x、y、z、width、height | 可按坐标查命名区。`HitVids` 有两个位置，不能用店名当唯一 ID。 |
| `IG_UI.json` | 17 个标识中，16 个可用 `IGUI_<标识>Key` 在英、中两边取到文本。另一个可查 `IGUI_HitVids` | 比传单标题更适合核对这些特定建筑。取到字符串后仍要检查是否为店名。 |
| `地图/worldmap.xml` | 9,519 个 `building` 属性、8,486 个 `RoomTone` 属性，`name_en` 仅 4 个，均为城镇 | 提供轮廓与分类，属性数不能当独立商户数。此文件按 `cell × 300 + 局部点` 换算。 |
| `地图/streets.xml` 与 `worldmap-annotations.lua` | 1,098 个街道条目，以及已有地名标注 | 前者适合街道名称与最近线段检索，后者适合地名跳转。街道折线不能直接推出门牌。 |
| `Print_Media.json`、`Print_Text.json` 和 `lua/shared/PrintMedia/PrintMediaDefinitions.lua` | 传单标题、贴图引用、正文和 `MiscDetails` 地图矩形 | 矩形可能包含整个商场，也可能有多块。传单排版的 x/y、宽高是画布信息。 |
| 仓库 `utils/pz_businesses.json` | 610 条英文记录、1,021 个坐标字符串，117 条有多个坐标，带 Wiki 链接 | 用于召回候选和交叉比对。按分店逐点核验，不能直接判定为 B42 精确位置。 |

### 一张海报的完整核验

选取 `B42Trans_CN_As1/42.0/media/textures/printMedia/FlyerPics/RustyRifle.png`。图上主标题为「宝枪未老酒吧」，下方写有马尔德劳南部和迪克西高速路 820 号。未将海报复制进仓库。

1. 本体 `EN/Print_Media.json:265–266` 的 `Print_Media_RustyRifle_info` 指向该文件名，同 ID 的 `_title` 给出 The Rusty Rifle。本体 CN、统一汉化 CN 标题和 `IGUI_RustyRifleKey` 的中文名均与图面一致。中文 `Print_Text_RustyRifle_info` 正文却用「锈步枪」，需记录译名冲突。
2. `PrintMediaDefinitions.lua:108` 的 `rustyrifle` 给出 (10736,10538) 至 (10787,10615)。该范围足以排除远处同名地点，但无法确定酒吧轮廓。
3. `regions.lua:240` 给出 `RustyRifle` 的命名区，左上 (10756,10545)，宽 16、高 14、z=0。中心 **(10764,10552)** 落在 `worldmap.xml` 的 (35,35) 单元内，逐点验算落在 `RestaurantsAndEntertainment / BarWood` 多边形内。可以作为**建筑标签候选锚点**，入口未核实。
4. 仓库旧点 **(10747,10562)** 在传单范围内，却在该命名区和同一酒吧轮廓外。保留原记录，标为待核，不能仅凭传单框就批准发布。

### 传单批量可行性

本机汉化 `FlyerPics` 共 135 个 PNG。以本体 EN `Print_Media_*_info` 里的实际图片名和文件名做忽略大小写的连接，133 张匹配到 133 个 ID，均有本体 EN/CN、汉化 CN 标题及 `MiscDetails` 同名范围（ID 忽略大小写）。其中 3 条本体与汉化中文标题字符串不同。`house915.png`、`rosewoodfd2.png` 未由该规则匹配。只核验了上面一张图的像素内容。

这些 ID 包含活动、住宅和招工广告。133 个 ID 中只有 6 个能以 ID 直接匹配 `BuildingName`。先做文本关联，再对冲突、缺失和标题含糊者看图，能避免大量无效 OCR。汉化组在[工坊说明](https://steamcommunity.com/sharedfiles/filedetails/?id=3556544454)中提出复用内容需先征得同意，研究阶段保留路径、证据和候选信息，发布前核对授权。

## 2. Minidoracat MiniMap 如何做反查与搜索

核对工坊 2026-12-16 更新的文件。`mod.info` 为 `MinidoracatMiniMapFor42`，最低版本 42.23.0，依赖 [Minidoracat UI Library](https://steamcommunity.com/sharedfiles/filedetails/?id=3789836701)。下文路径以其 `42/media/lua/` 为根。源码仅作调研，没有引入依赖、地图素材或点位表。

### 数据与反查

- `shared/MinidoracatMiniMapPOIData.lua:16–1714` 的实际数据和末尾 count 均为 **1,695 条、20 类**，部分旧注释的数量已过时。条目含用途分类、房间矩形、建筑外框及地下标志。类别由 `MinidoracatMiniMapPOICategories.lua` 的房间名映射决定。查询“餐饮”可以命中酒吧，无法据此断言它叫 The Rusty Rifle。
- `shared/MinidoracatMiniMapResources.lua:401–494, 554–581` 另提供运行时房间路径，按需读取建筑、房间及其名字，分帧预算约 4 ms，保存数值快照。公开 `MinidoracatMiniMapResourceAPI.buildingsIn(x,y,w,h,version)` 支持 `minimap` 与 `rooms`，后者可能返回 `pending`。传入 1×1 方框即可查与该格相交的建筑外框。外框命中仍可能在庭院或相邻商铺，多个候选需二次判断。
- 该 API 返回的候选含分类和锚点。它没有承诺返回商户名称、所属 Mod ID 或工坊 ID。查询路径会遍历列表并复制命中项，不宜在鼠标每帧移动时对全表重复查询。内部 `minimapEntries`、`minimapSpans` 不作为 CML 的接口。

### 搜索与跳转

- `client/MinidoracatMiniMap_Search.lua:63–64, 133–166, 257–445` 先判断整串坐标，含字母的公路名保留为关键词。搜索可匹配收藏、街道译名和原名、设施分类名。街道合并同名片段，按距玩家远近限制结果，街道至多 40 条、设施至多 30 条。
- 静态设施点采用主要房间矩形中心，另保留建筑外框用于显示。运行时按类别取锚点。`_Search.lua:1146` 调用 `ISWorldMap.ShowWorldMap(pn, x, y, 16)` 打开目标并配合临时提示。CML 可在已打开地图上复用工作台跳转，避免重开窗口。
- `client/MinidoracatMiniMap_Zones.lua` 分开处理视口候选、绘制和标签避让。CML 可将搜索结果高亮独立绘制，避免写入玩家符号或导出包。

### 地图重叠与反查归属

`MinidoracatMiniMapResources.lua:118–135, 203–245, 293–382` 读取 `getLotDirectories()` 的实际顺序，结合已注册地图的 `cells300`，按建筑外框左上角所在的 300 格单元筛选优先地图，再检查同类外框重叠。未登记覆盖信息的地图可能留下旧点。无法由“启用模组”或“同工坊 ID”推断覆盖。

本机 `projectzomboid.jar` 中 `MapFiles.postLoad` 有 256 与 300 的换算，`IsoMetaGrid.higherPriority300x300CellExists` 调用 `MapFiles.hasCell300`。因此需要区分磁盘地块、建筑优先级网格和最终绘制坐标。普通手绘点、道路及局部替换的边界不能一律套用建筑规则。浣熊市与马尔德劳仍需实际存档验证。

## 3. 给 CML 的实施建议（未实现）

1. **独立维护门店和分店**。保留稳定地点 ID、原名、中文候选、别名、分类和多条分店记录。分店保存地图目录、楼层、可选轮廓、显示锚点、证据与复核状态。门口导航点另存。名称、工坊 ID 均不能替代分店 ID。
2. **坐标反查**。按世界网格建立空间索引，点击后只查附近候选。先判当前有效地图，再判建筑多边形、命名区，最后才提示附近店名。分店冲突或覆盖不明时列出候选和来源，允许手选，避免静默误判。
3. **按名搜索与筛选**。索引 CML 模组标签、原版地标和已启用包的可见文字，加入中英文别名。根据分类、图标、来源和地区过滤。精确名称优先，再按距离排列。结果显示分店所在地区和来源，可跳转、高亮。未确认、隐藏和未探索点应遵守用户选择的可见性规则。
4. **性能与验收**。换存档、地图优先级、包版本或语言时使缓存失效。分帧重建，查询只读，不打断原版编辑。用 RustyRifle 的新旧点、两家 HitVids、同街多段、地下楼层、未知地图、浣熊市局部覆盖和重载恢复做回归。首批发布仅纳入名称、位置和复用条件均核实的分店。
