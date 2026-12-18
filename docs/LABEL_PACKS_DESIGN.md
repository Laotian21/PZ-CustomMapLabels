# 社区矢量标签包生态与交互式框选导出方案（可行性调研与架构设计）

> 本文档基于对 Project Zomboid Build 42（`projectzomboid.jar` 与官方 Lua 源码）的逐项实证调研整理，作为 `v3-dev` 后续演进的核心技术蓝本。

---

## 一、方案总览与定位

在 v3.0 地图名称标签框架基础上，将 `CustomMapLabels` 进一步演进为 **「社区矢量标注包生态（Vector Label Packs）」**，覆盖完整闭环：

1. **作者 / 高玩侧**：在游戏世界地图上通过 **矩形框选 / 多边形钢笔工具 / 按模组自动圈选** 提取自己手绘的文字与图标标记，一键导出为轻量 JSON 标签包或剪贴板分享口令；
2. **玩家侧**：通过同一创意工坊内的可选拓展模组 `CustomMapLabels_Packs`（前置 `require=\CustomMapLabels`），既可挂载工坊子模组、也可将 `.json` 文件直接放入 `Zomboid/mod_storage/custommaplabels_packs/packs/`（兼容回退 `Zomboid/Lua/CustomMapLabels_Packs/packs/`）或从剪贴板导入，默认关闭、按包/按城镇（子区域）自由勾选并**即时热加载**；
3. **地图交互侧**：支持大地图城镇快捷开关图标、地名搜索与丝滑镜头跳转、场景模式一键切换，以及可选的探索/迷雾解锁模式。

---

## 二、为什么选择「矢量符号标签包」而非「PNG 整图贴图」

对比 `ZhiziMaps`（通过 `styleAPI:newTextureLayer` 铺整张 PNG 攻略图并手工调 `x0/y0/x1/y1`、`dx/dy` 和高宽比 `AR`）：

| 维度 | PNG 纹理贴图方案 | CML 矢量符号标签包方案 |
|---|---|---|
| 坐标精度 | 需逐图人工微调偏移与高宽比 | 直接记录真实世界坐标 `(x, y)`，天然零偏移 |
| 清晰度与兼容性 | 放大变糊，遮挡底图、地图皮肤与迷雾 | 矢量无损清晰，完全透出底图并适配所有地图皮肤 |
| 体积与分享 | 14 张 PNG 达数十 MB，无法口令分享 | 数百个文字+图标仅几十 KB JSON，支持剪贴板导入导出 |
| 细粒度控制 | 焊死在整图内，无法单独开关或翻译 | 支持按包/按地区/按分类过滤、调字号倍率与多语言 |
| 可借鉴亮点 | 大地图城镇中心快捷按钮（一点展开/收起）与读图解锁机制 | **直接吸收**：大地图快捷开关按钮 + 可选探索/读图解锁 |

---

## 三、B42 原生 API 可行性实证结论

以下全部接口均已通过本机 B42 `projectzomboid.jar`（`javap`）及官方 Lua 源码核实，**100% 客户端原生可用**：

| 能力需求 | 实证可用的 B42 原生 API | 结论与注意事项 |
|---|---|---|
| **无损抓取/回放手绘文字** | `WorldMapTextSymbolV2`: `isText()`, `getTranslatedText()`, `getUntranslatedText()`, `getLayerID()`, `addTranslatedText(text, layerID, x, y)`, `addUntranslatedText(key, layerID, x, y)` | **可行**。玩家手绘文字直接读 `getTranslatedText()`，回放用 `addTranslatedText` 无需强行绑定翻译键；设置 `setUserDefined(false)` 后不会与玩家手绘层冲突，也不怕「清除手绘涂鸦」误删。 |
| **无损抓取/回放图标符号** | `WorldMapTextureSymbolV2`: `isTexture()`, `getSymbolID()`, `addTexture(symbolId, x, y)` + 全套 `x/y/r/g/b/a/scale/rotation/anchor/minZoom/maxZoom` | **可行**。可像素级 1:1 复刻高玩手绘的文字+图标混合标注图。 |
| **第三方图标 Mod 缺失保护与溯源** | `MapSymbolDefinitions.getInstance():getSymbolById(symbolId)` (`getTexturePath()`) + `getModFileReader` / `listFilesInModDirectory` + `getModInfoByID(modId)` | **可行**。加载前校验 `~= nil` 防崩溃；**导出时**可通过贴图路径反查（散图 PNG）+ Mod Lua 注册脚本检索（`.pack` 图集兜底）自动定位所属图标 Mod 的 `modId`、`name` 与 `workshopId` 写入包元信息，玩家缺失时直接展示需安装的工坊 ID 并支持一键复制链接。 |
| **自动扫描外部目录热加载** | 优先 `getModStorage()`（`Zomboid/mod_storage/<小写modId>/`，提供 `list`/`reader`/`writer`/`exists`/`delete`），无可用的新目录枚举接口时才尝试旧版 `listFilesInZomboidLuaDirectory("CustomMapLabels_Packs/packs")`（不合并目录，不自动迁移旧包） + `getFileReader` / `getFileWriter` | **可行（已在 P1a `CML_Storage.lua` 抽象）**。统一使用相对路径（与外部 `packId` 解耦，拒绝路径穿越），枚举异常直接阻断重载保留旧快照，状态写入执行回读校验。注意 B42 Java 侧 `ModStorage.list()` 在底层 `File.listFiles()` 返回 `null` 时可能表现为空列表，实机使用时需避免在热重载瞬间外挂盘掉线。 |
| **扫描其他模组目录** | `listFilesInModDirectory(modId, subDir)` + `getModFileReader(modId, path, false)` + `getModInfoByID(modId)` (`getId()`, `getName()`, `getWorkshopID()`) | **可行**。支持自动识别模组地图的 `modId`、`workshopId` 与第三方子模组自带的标签包。 |
| **剪贴板双向导入导出** | `Clipboard.getClipboard()` / `Clipboard.setClipboard(str)` | **可行**。支持一键复制分享串与从剪贴板导入预览。 |
| **矩形 & 多边形钢笔框选** | `ISWorldMap`: `uiToWorldX/Y`, `worldToUIX/Y`, `drawMapRect(bounds)`；`ISUIElement`: `drawLine2(x1, y1, x2, y2, a, r, g, b)` | **可行**。矩形支持 2.5D 斜视角透视绘制；多边形钢笔用 ~12 行射线法（Point-in-Polygon）判定包含关系，微秒级完成。 |
| **框选实时高亮反馈** | `WorldMapBaseSymbolV2:renderOutline(r, g, b, a, thickness)` | **可行**。拖框或打点期间，落入选区的文字和图标可实时发光描边并统计数量。 |
| **探索/迷雾解锁联动** | `WorldMapVisited.getInstance():isKnown(x, y)` / `isVisited(x, y)` | **可行**。可实现「仅在探索过或读过对应地图后显示隐藏地堡/物资点」硬核模式。 |
| **视角丝滑跳转（不传送人物）** | `mapAPI:transitionTo(x, y, zoom)` | **可行**。可用于大地图地名搜索与快捷目录导航。 |

### 关键架构决策：为什么外部包必须使用 JSON 而非 `.lua`
1. **安全性**：通过轻量纯 Lua JSON 解析器（`CML_Json.lua`）反序列化，绝不使用 `loadstring` 执行外部脚本，严格拒绝重复键、非法转义、超深嵌套、循环引用与稀疏数组，玩家导入网络分享包 100% 无代码注入风险。
2. **双运行时 Unicode 兼容**：实测字节码证实 PZ 的 Kahlua2 编译器按单字节解析 `.lua` 源码字面量，而运行期 Kahlua2 `StringLib` 的 `string.byte`/`string.char`/`#str` 操作的是 Java UTF-16 编码单元（标准 Lua 5.1 按 UTF-8 字节）。因此手写 `.lua` 坚持纯 ASCII，而 `CML_Json.lua` 在运行期自动探测环境，对 `\uXXXX` 与代理对分别输出原生 UTF-16（Kahlua2）或 UTF-8（Lua 5.1），确保经 `BufferedReader` / `Clipboard` 读入的中文与 Emoji 100% 正常往返。
3. **符号对象池与所有权安全（`CML_SymbolTracker.lua`）**：B42 字节码显示 `WorldMapBaseSymbol` 新建默认 `userDefined = true`，且 V2 包装器继承 `PooledObject` 会在删除后回池复用，明文符号 `getUntranslatedText()` 返回 `nil`。因此禁止按坐标/文本/索引或单独按 `isUserDefined() == false` 盲删，统一通过 `(session generation + API 实例 + 包装对象引用 + 抗文盲结构指纹)` 双重核对，无条件保护玩家手绘与共享符号，并在无法确认归属时优先保留。

---

## 四、标签包 JSON 数据模型（草案 `schemaVersion = 1`）

支持 **「总标签包 → 地区/城镇子分组 → 混合符号列表（text + texture）」** 两级默认关闭结构：

```json
{
  "schemaVersion": 1,
  "packId": "zhizi_b42_guide",
  "name": { "en": "Zhizi B42 Annotated Guide", "cn": "无聊的栀子 B42 详尽标注包" },
  "author": "无聊的栀子",
  "version": "1.0.0",
  "defaultEnabled": false,
  "requiredIconMods": [
    {
      "modId": "ExtraMapSymbols",
      "workshopId": "2701170568",
      "name": "Extra Map Symbols",
      "symbolIds": ["car", "gas", "gun", "medical"]
    }
  ],
  "regions": [
    {
      "id": "muldraugh",
      "name": { "en": "Muldraugh", "cn": "马尔德劳" },
      "defaultEnabled": false,
      "scope": {
        "type": "vanilla",
        "modIds": [],
        "workshopId": "",
        "center": { "x": 10680, "y": 9850 }
      },
      "symbols": [
        {
          "id": "scrapyard_text_01",
          "kind": "text",
          "text": "废车场",
          "layerID": "text-note",
          "x": 10760,
          "y": 10485,
          "r": 0.1, "g": 0.1, "b": 0.1, "a": 1.0,
          "scale": 0.65,
          "rotation": 0.0,
          "anchorX": 0.5,
          "anchorY": 0.5,
          "matchPerspective": false,
          "applyZoom": true,
          "minZoom": 11.0,
          "maxZoom": 24.0
        },
        {
          "id": "scrapyard_icon_01",
          "kind": "texture",
          "symbolId": "car",
          "x": 10760,
          "y": 10510,
          "r": 0.0, "g": 0.0, "b": 0.0, "a": 1.0,
          "scale": 0.7,
          "rotation": 0.0,
          "minZoom": 11.0,
          "maxZoom": 24.0
        }
      ]
    }
  ]
}
```

- **归属与稳定身份规则**：
  - 每个符号必须具备地区内唯一稳定 `id`，内部唯一身份为 `packId/regionId/symbol.id`；
  - `scope.type == "mod"`：`modIds` 必填非空；按 `精确 modId → 去前导反斜杠 → 无歧义标准化` 严格匹配（`workshopId` 仅作元数据与诊断提示，避免同工坊多子模组误激活）；
  - `scope.type == "vanilla"`：玩家在管理器中按原版城镇/片区独立勾选启用；
  - 外部文件包首次导入**强制默认关闭**（作者无法通过 JSON `defaultEnabled` 绕过用户选择）。
- **用户开关状态持久化**：经由 `CML_Storage.lua` 保存在 `pack_states.json`（优先 B42 `ModStorage`：`Zomboid/mod_storage/custommaplabels_packs/pack_states.json`，兼容回退 `Zomboid/Lua/CustomMapLabels_Packs/pack_states.json`），跨存档保持偏好，取消勾选或卸载地图即刻清理。

---

## 五、交互式范围框选导出器设计

面向制作标注包的高玩与维护者，在世界地图内提供 3 种选区模式：

1. **矩形框选（默认）**：鼠标左键拖拉矩形，支持 `Shift` 追加多个矩形、`Alt` 减去局部区域；覆盖 85%+ 规整城镇（如南北向长条形的马尔德劳）。
2. **多边形钢笔工具（进阶）**：左键逐点打世界坐标锚点、`drawLine2` 实时连线预览、右键撤销上一个锚点、双击或回车闭合多边形；用于精准切割斜向道路、河岸或紧邻的模组地图边界。
3. **按模组地图 cell 自动全选**：下拉选择某个已激活地图模组，自动按该模组 `worldmap.xml` 的 cell 范围选中全部手绘标注，免手动拉框。

选区闭环：
- 实时用 `sym:renderOutline(...)` 高亮所有命中符号，并统计 `X 个图标 + Y 个文字`；
- 自动提取其中使用的所有 `symbolId` 并检测非原版图标依赖；
- 弹出导出面板：填写包名、地区名、作者、归属（自动按选区中心反查模组地图或默认原版）→ 选择 **「保存到本地外部包（立即可用）」** 或 **「复制 JSON 到剪贴板」**。

---

## 五（续一）、全图导出、增量更新与锁定/解锁编辑工作流（P3.5）

### 1. 外部竞品调研参考：`TwisTonFire - Backup Notes and Symbols`（Workshop `3583419499`，B42.23）

对其 `42.15 → 42.23`（2026-12-01）源码更新的逆向分析，提炼出 4 项可直接吸收的 B42.23 工程实践（仅借鉴设计思路与原版 API，全部独立原创实现）：
1. **联机修改权校验**：在客户端联机环境下额外检查 `sym:canClientModify()`，比单一 `isAuthorLocalPlayer()` 更严密地防止导出/篡改无权修改的联机共享标记。
2. **外观修改后的布局刷新**：设置完 `anchor`、`scale`、`rotation`、`minZoom/maxZoom` 后顺手调用 `sym:setPosition(x, y)`，同步触发原版 `WorldMapBaseSymbolV2` 边界布局重算。
3. **先新增、成功再删旧的事务思路**：写回或恢复用户标注时，先批量创建新符号并校验无异常，再倒序移除旧索引；中途失败只回滚本次新增，绝不清空原有标注。
4. **坐标容差合并去重（`EPSILON = 1.25`）**：同类型（同 `symbolId` 或同文字图层）在 `1.25` 地图单位内的重绘标记自动合并替换，而非堆叠双份重影。

> 兼容性结论：因 CML 托管的标签包符号在锁定态下保持 `userDefined = false`，玩家若同时安装 `3583419499` 备份个人笔记，它会自动忽略我们的社区标签包，天然零冲突。

### 2. P3.5a：全图一键导出 + 来源筛选 + 指定包/地区增量更新

面向“全图个人笔记导出”及“模组地图更新后对既有标签包做局部补充/覆盖”的场景：

1. **全图一键导出（Whole-Map Export）**：
   - 在 `CML` 标签包管理器顶部新增 **「导出全图标记」** 入口，`CML_PackExporter.scanSymbols` 支持 `fullMap = true` 跳过几何过滤直接扫描全图；
   - 提供可选 **「按已知城镇/模组地图自动分组（多地区）」** 开关：利用 `CML_Registry` 内的 98 个模组地图与 B42 原版城镇中心坐标，自动将全图散落标记拆分为多个独立 `region`（无近邻的归入 `misc_region`），导出后天生支持按城镇独立开关。
2. **导出目标（Update Target）**：
   - **新建独立标签包（默认）**；
   - **增量更新到已有包 / 指定地区**：下拉选择已有标签包及目标地区，自动预填 `packId`、中英文名、作者、归属并自动递增修订版本号（`1.0.0 → 1.0.1`），**完整保留该包内其他未修改 `regions` 的原始数据**并合并汇总全包 `requiredIconMods`。
   - 若选中的基线包是只读内置模组包（`source == "api"`），自动建议本地更新副本 ID（如 `<packId>_local`）避免触发 `api_conflict`。
3. **导出来源筛选（Source Mode）**　P3.5a 的增量更新和 [P3.6b 的新建包](#new-pack-source)均可切换来源。增量合并保留选区外旧标记，新建只复制选中区域。
   - **仅玩家自绘标记（默认）**：仅提取玩家自绘，排除全部 CML 托管标签包；
   - **合并目标包 + 玩家新画标记（增量合并）**：保留目标地区原有标记，按 `EPSILON = 1.25` 容差用玩家新画的同位置同类型标记覆盖旧条目，其余新画标记增量追加；导出摘要实时显示 `原包 N | 新增 +M | 覆盖 ~K`；
   - **仅使用目标包标记**：不混入玩家私人笔记，即使当前未手绘新标记也可导出。

### 3. P3.5b：标记包按地区「锁定 / 解锁原地编辑」工作流

面向“模组地图改版导致旧标记错位/废弃，需要直接用原版地图工具增删改原包标记”的深度维护场景：

1. **默认态：`锁定 [🔒]`（只读，零存档污染）**：由 `CML_Engine` 以 `userDefined = false` 托管渲染，防止橡皮擦误删、不写入存档。
2. **编辑态：`解锁编辑 [🔓]`（单地区草稿模式）**：
   - 挂起该地区的只读托管渲染，将该地区符号以 `userDefined = true` 投放进地图并记录 `baselineSymbols` 基线快照；
   - 玩家直接使用 PZ 原版地图工具自由移动、修改文字/颜色/缩放、橡皮擦删除或补画新标记；
   - 世界地图顶部显示草稿提示条：`正在编辑《地区名》[保存增量更新并锁定] [导出更新 JSON] [放弃修改还原锁定]`；
   - 保存时比较基线，写回本地文件包或为 API 包创建本地副本，再按持久化的清理目标回收草稿。顶部提示条挂到地图上，预览分帧扫描，保存与放弃前重新核验。
3. **恢复与保护**　`editing_lock.json` 独立于 `pack_states.json`，绑定存档、角色和编辑会话。准备、编辑、写包及保存／放弃／回滚后的清理分别记录阶段。重进同一存档时暂停该地区只读副本，按阶段恢复。原有个人笔记在编辑范围内外分别对账，无法确认归属时停止清理。选择「保留笔记退出」并确认后，地图上的笔记会留下，可能与恢复的只读标记重叠。

### 4. 主模组作者工作台

主模组可单独使用工作台。它支持定位已激活模组的地标、原版地标及补充点，读取已有配置并预览修改。草稿由仓库内的 `tools/sync_mod_drafts.py` 同步，操作见[数据维护指南](DATA_GUIDE.md#author-workbench)。

---

## 五（续二）、地图覆盖、新建包导出和管理（P3.6 开发版）

<a id="map-overlap"></a>

### P3.6a 地图反查、覆盖过滤与网格

开启右键坐标采集工具后，在世界地图的 CML 右键子菜单切换覆盖网格。绿色表示一个模组目录的候选格，橙色表示多个模组目录重叠，灰色表示不确定或已设例外。放大后显示目录优先级。右键菜单显示点击位置的优先目录、Mod ID 和可用的工坊 ID。作者工作台优先选择该模组，导出窗口和自动分组也使用该索引。

主模组中「隐藏被上层地图覆盖的标记」默认开启。若 ModOptions 已保存该项，沿用已保存的值。开启后，仅在渲染时跳过可判断为下层的 CML 内置模组地标、原版补充点和启用的包标记。城镇大标签另按下方规则处理。个人笔记、共享标记和编辑草稿不在该过滤路径。关闭上层标签包不会改变实际地形归属。右键选择「本次游戏保留下层标记」可按上层目录暂时豁免，再次点击恢复。关闭总过滤或移除上层地图后，按各包原有开关重新显示。

`CML_MapIndex.lua` 按以下规则建立索引。

1. 使用 `getLotDirectories()` 的存档顺序，结合已激活 Mod ID 和 `getMapFoldersForMod` 识别目录。`listFilesInModDirectory` 枚举目录中的 `.lotheader`。具备 `OnTickEvenPaused` 时分帧处理，单次最多 12 个模组 ID、2 个地图目录，完成后整体启用。切换存档或重载时失效重建。
2. 按本机 `MapFiles.postLoad` 的判定，对建筑优先级格 (cx,cy) 取 `i=floor(cx*300/256)`、`j=floor(cy*300/256)`，要求目录同时包含 (i,j) 和 (i+1,j+1)。另核验标记自身所在的 256 格地块。原版出生点目录在原版主地图存在且没有模组认领时跳过。模组目录须成功列出 `map.info` 和 `spawnpoints.lua` 且无地形文件才按纯出生点处理。空列表、读取失败或目录归属不明仍暂停自动过滤。地图作者注册的别名只按 Mod ID 判定，工坊 ID 不参与优先级。
3. 网格是建筑覆盖范围的近似，不能证明每个位置都换了建筑。局部替换可通过 `CustomMapLabels.MapIndex.setAreas` 对目录限定世界坐标范围。include 为空时保留全部候选格，exclude 优先，传 nil 清除规则。须在主模组加载后调用，例外配置不改包文件。

```lua
CustomMapLabels.MapIndex.setAreas("ExampleMap", {
    include = { {x1=9900, y1=9900, x2=10200, y2=10200} },
    exclude = { {points={{x=9910,y=9910},{x=9950,y=9910},{x=9950,y=9950}}} },
})
```

**边界判定**　按标记世界坐标判定，包含西、北边界，不含东、南边界。浣熊市候选网格东界为 X=10500，实际地块只到 X=10496（不含）。两项检查都通过才过滤。锚点 X=10501.13 的文字即使部分压线也保留，缩放、旋转和切换语言不改变结果。网格近似建筑覆盖，边缘点的实际归属仍需核对。

**本机离线回放**　读取浣熊市实际目录的 12 个文件名，得到 4 个候选优先级格（x 和 y 均为 33 或 34）。设置浣熊市先于原版时，(10180,10191) 命中浣熊市，(10754,9926) 在范围外。此结果使用模拟游戏接口，仍需在真实存档确认地图加载顺序和位置。

<a id="town-labels"></a>

### P3.6.2 城镇名去重与自动补名

- **同一地图的重复标题**　只处理 `text-town`。两个锚点都要归属于同一优先地图目录，且该目录属于替代标签的 Mod ID。原文须唯一匹配已成功绘制的标签 Key、当前译名或中英文名称。忽略大小写和换行差异。同地图的不同城镇分别保留。找不到可靠归属时不按距离猜测。
- **上下层地名**　原版身份仍按原始坐标、源 Key 和图层核对，作者单点修改保持独立。下层模组地名还需匹配其目录和已登记的名称。仅在覆盖过滤生效、上层已有城镇名或成功绘制替代标题时隐藏下层名称。关过滤或启用会话例外恢复下层标题，同地图的翻译去重仍生效。
- **保护与恢复**　通过 B42 的 `setVisible` 隐藏原生城镇名，保留原符号。同步时核对符号 API、对象、指纹和玩家标志，恢复 CML 隐藏的标题后重新判定。不改写个人笔记、联机共享符号和编辑草稿。
- **自动发现**　在地图索引完成且实际符号枚举可靠时，给没有有效城镇名的未收录地图补名。仅有 `worldmap-annotations.lua`、道路、商店或玩家文字都不能证明地图已有城镇名。切换原生地名开关时重新判定。临时标签不入包、不写存档。
- **选区拖图**　在地图画布上按住中键拖动，无需切换矩形或钢笔工具。保留已提交选区与钢笔顶点。左键正在画矩形时先松开左键。仍支持空格加左键漫游。

<a id="new-pack-source"></a>

### P3.6b 新建标签包时选择导出来源

选「新建标签包」后，点击「导出来源」切换模式。使用已有包时，在上方下拉框选来源包，点击来源旁的地区按钮切换。目标包名、ID、作者和归属由新包表单决定。

| 来源 | 新建时的结果 |
|---|---|
| 仅玩家自绘标记（默认） | 遵守共享开关和本人权限。全图可自动分组。 |
| 仅所选包标记 | 从一个地区的快照提取选区内或全图的标记，允许零自绘。 |
| 所选包 + 玩家自绘 | 先裁剪来源地区，再合并自绘。1.25 格内同图层的文字或同 ID 的图标可被自绘点替换。 |

- 直接从文件包或 API 包快照读取，不受启用、隐藏和缺图标的影响。保留所需图标依赖，不带入其他地区或原有授权。矩形、多边形和减选均有效。
- 使用来源包时禁止新包沿用该 ID。复制及保存前核对来源文件或 API 注册代次，覆盖确认时再次检查。其他文件的覆盖仍须预览确认。扫描不完整、已截断或超过全包 2000 条时不得保存。
- 示例：框选浣熊市，从马尔德劳包的一个地区取材，另存为 `raccooncityb42_pack`。新建不会改动来源文件。若要保留原地区的选区外内容，应选增量更新。

<a id="pack-maintenance"></a>

### P3.6c 整理、拆分合并与历史版本

1. 在 CML 管理器点「整理」。点击地区勾选，可切换左侧标签包跨包选取。此时点击地区不会启用、跳转或解锁。填写新包 ID 与可选名称，点击「另存新包」。单个地区可拆分复制，多个地区可并入同一新包。
2. 新包从 1.0.0 开始，默认关闭。重复地区 ID 自动附加数字后缀并提示，保留各地区的原始符号，不跨地区删除相同点位。依赖按实际图标汇总，同一模组依赖指向冲突工坊 ID 时拒绝合并。保存前重新核验所有来源。不能直接覆盖现有包。
3. 单选当前本地文件包中的一个地区，可修改当前界面语言下的名称或移除地区。保留其余地区及原 ID，不允许移除最后一个地区。API 包仅可用作另存的来源。对正在编辑的包先结束编辑。
4. 覆盖内容有变化时，旧文件在写盘前轮换至拓展 ModStorage 下的 `history/1_<文件名>` 至 `history/3_<文件名>`。1 为最近一次，备份不参与活动包扫描。备份写入或回读失败时中止覆盖。备份记录覆盖前的文件快照，不按语义版本号排序，也不包含个人笔记和启用状态。
5. 在左侧选文件包，点击「回退 1 版」等按钮，确认版本与符号差异后覆盖。差异按地区 ID 和符号 ID 比较，改名等元数据变化可能显示为零个符号变动。回退本身也会先备份当前版本。按 ESC 依次退出预览、整理和管理器。

---

## 六、分期实施路线

| 阶段 | 核心交付物 | 状态 / 依赖关系 |
|---|---|---|
| **P1a：底层数据、存储与生命周期底座** | 纯 Lua 双运行时 JSON 编解码（`CML_Json.lua`）；Schema v1 校验（`CML_PackSchema.lua`）；`ModStorage` 优先/旧版回退存储层（`CML_Storage.lua`）；原子快照热重载包管理器（`CML_PackManager.lua`）；防对象池复用所有权追踪器（`CML_SymbolTracker.lua`）+ 真 Kahlua2 双运行时测试 | **已完成（v3-dev）** |
| **P1b：引擎渲染接入与热重载联调** | `CML_Engine.lua` 接入 `CML_SymbolTracker`、明文与 `texture` 符号渲染、`MapSymbolDefinitions` 缺失图标按包汇总保护；修正 v3.0 启发式清理与重写按实例恢复；统一 Options 与 DebugTool 热重载入口（`Engine.reloadAll`）与全局防重装哨兵 | **已完成（v3-dev，Codex LGTM）** |
| **P2：游戏内标签包管理器 & 剪贴板导入 + 双模组拆分** | 拆分为单工坊双模组：`CustomMapLabels` 主模组保留核心地标、原版改写与调试采点工具；`CustomMapLabels_Packs` 可选拓展承载 `CML_PackManagerUI.lua`、剪贴板导入预览、缺失图标工坊溯源、地图城镇快捷胶囊及独立 `CML_Packs_Options.lua` 面板 | **已完成（v3-dev，Codex LGTM）** |
| **P3：交互式框选导出工具** | 落在 `CustomMapLabels_Packs` 拓展：`CML_PackExporter.lua`（矩形/凹多边形布尔加减、自交/零面积拒绝、91 原版图标基线与路径归因、隐私/托管过滤、DTO 往返校验）+ `CML_SelectionTool.lua`（顶部选区浮条、空格漫游、等距画线、`renderOutline` 视野裁剪高亮、导出模态窗、聚焦 ESC 防连关与冻结快照覆盖确认）+ 大字体流式自适应 UI 与默认关闭纸图风格快捷图钉 | **已完成（v3-dev，Codex LGTM）** |
| **P3.5a：全图导出、来源筛选与增量更新** | 吸收 B42.23 `canClientModify()` 与 `setPosition()` 细节；新增全图一键导出（支持按已知城镇/模组地图自动多地区分组）、增量更新时的 3 种导出来源模式（仅自绘 / 合并目标包+自绘 / 仅目标包）、指定已有包/地区增量更新（无损保留其余地区、版本号自动递增、坐标容差 `1.25` 覆盖去重、原子基线防漂移与超限禁覆写） | **已完成（v3-dev，Codex LGTM）** |
| **P3.5b：标记包锁定/解锁原地编辑 + 作者工作台** | 按地区「锁定 / 解锁编辑」开关、独立 `editing_lock.json` 跨会话防重影、个人笔记多重集保护、未安装图标保留、基线差量统计（`+新增 / ~修改 / -删除`）、保存回锁与放弃还原；同时补齐 AMMS / MapSymbolsPlus 精确图标归因 + 未知图标手动工坊 ID 兜底，以及主模组作者大标签工作台与独立 `tools/` 同步批处理脚本 | **已完成（v3-dev）** |
| **P3.6a** | [地图反查与可逆覆盖](#map-overlap)、未收录地图临时地名 | 已实现，待实机验证 |
| **P3.6b** | [新建包来源选择](#new-pack-source) | 已实现，待实机验证 |
| **P3.6c** | [跨包整理、历史版本](#pack-maintenance) | 已实现，待实机验证 |
| **P4：进阶体验与联机扩展** | 地名搜索与 `transitionTo` 视角跳转侧边栏；场景预设切换条（探索/搜刮/纯净）；`WorldMapVisited` 迷雾解锁模式；B42 多人服主公共地标热下发 | 暂缓 |

---

## 七、已知边界与风险控制

1. **大量符号渲染性能**：单个大城标注包若超过 300~500 个符号，应为 `symbols` 合理设置 `minZoom`（如 `11.0+`），避免全图缩小时同时绘制过多图标拖慢帧率；可在导入/导出面板提供「一键套用推荐缩放阈值」选项。
2. **剪贴板超大包处理**：几百个符号的紧凑 JSON 约 20~60 KB，`Clipboard` 可轻松承载；若单包达数千个符号，优先走 `Zomboid/mod_storage/custommaplabels_packs/packs/*.json` 文件导入导出更稳妥。
3. **非标图标 Mod 缺失**：加载阶段必须经过 `MapSymbolDefinitions.getInstance():getSymbolById(id)` 检查，不可假设所有玩家都装了同一套图标 Mod。
4. **多人联机安全**：普通玩家导入的外部包仅写入本地客户端地图显示，不影响服务器；服主公告地标需校验管理员权限后由服务端下发。
