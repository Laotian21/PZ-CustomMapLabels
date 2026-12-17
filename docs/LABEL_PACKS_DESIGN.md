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
| **自动扫描外部目录热加载** | 优先 `getModStorage()`（`Zomboid/mod_storage/<小写modId>/`，提供 `list`/`reader`/`writer`/`exists`/`delete`），自动回退旧版 `listFilesInZomboidLuaDirectory("CustomMapLabels/packs")` + `getFileReader` / `getFileWriter` | **可行（已在 P1a `CML_Storage.lua` 抽象）**。统一使用相对路径（与外部 `packId` 解耦，拒绝路径穿越），枚举异常直接阻断重载保留旧快照，状态写入执行回读校验。注意 B42 Java 侧 `ModStorage.list()` 在底层 `File.listFiles()` 返回 `null` 时可能表现为空列表，实机使用时需避免在热重载瞬间外挂盘掉线。 |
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

## 五·续、全图导出、增量更新与锁定/解锁编辑工作流（P3.5）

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
3. **导出来源筛选（Source Mode）**：
   - **仅玩家自绘标记（默认）**：仅提取玩家自绘，排除全部 CML 托管标签包；
   - **合并目标包 + 玩家新画标记（增量合并）**：保留目标地区原有标记，按 `EPSILON = 1.25` 容差用玩家新画的同位置同类型标记覆盖旧条目，其余新画标记增量追加；导出摘要实时显示 `原包 N | 新增 +M | 覆盖 ~K`；
   - **仅导出目标包标记（纯克隆/单地区拆分）**：不混入玩家私人笔记，即使当前未手绘新标记也可导出。

### 3. P3.5b：标记包按地区「锁定 / 解锁原地编辑」工作流

面向“模组地图改版导致旧标记错位/废弃，需要直接用原版地图工具增删改原包标记”的深度维护场景：

1. **默认态：`锁定 [🔒]`（只读，零存档污染）**：由 `CML_Engine` 以 `userDefined = false` 托管渲染，防止橡皮擦误删、不写入存档。
2. **编辑态：`解锁编辑 [🔓]`（单地区草稿模式）**：
   - 挂起该地区的只读托管渲染，将该地区符号以 `userDefined = true` 投放进地图并记录 `baselineSymbols` 基线快照；
   - 玩家直接使用 PZ 原版地图工具自由移动、修改文字/颜色/缩放、橡皮擦删除或补画新标记；
   - 世界地图顶部显示草稿提示条：`正在编辑《地区名》[保存增量更新并锁定] [导出更新 JSON] [放弃修改还原锁定]`；
   - 点击保存后自动对比基线算出 `+新增 / ~修改 / -删除`，写回本地包（内置包自动生成本地覆盖包）并立即清理临时 `userDefined = true` 符号、恢复 `锁定 [🔒]` 只读态，存档保持零残留。
3. **跨会话防重影**：在独立的 `editing_lock.json`（与 `pack_states.json` 隔离）持久记录 `editingLock = { packId, regionId, editBounds, baselineSymbols, preservedMissingSymbols, preExistingFps, rawSnapshot }`，若玩家解锁编辑中途退出游戏，重进存档时不会叠加绘制只读副本，继续显示顶部草稿条提示保存或放弃草稿，且全过程严格保护玩家原有个人笔记不被误吸或误删。

### 4. 主模组：游戏内作者大标签工作台 + 独立同步脚本（`tools/`）

面向“新增模组地图大标签时不想手写 JSON / 不想手动跑命令”的维护者工作流：

1. **主模组内置工作台（`CML_DebugTool.lua`，零拓展包依赖）**：开启调试坐标采集后，大地图右键菜单新增 **「添加 / 编辑模组地图大标签...」**，自动填入右键世界坐标，扫描已激活模组并置顶标注 `[NEW]` 未收录模组（自动反查 `modId` / `workshopId`），选模板与缩放后写入 `Zomboid/mod_storage/custommaplabels/draft_mod_labels.json`（纯 ASCII `\uXXXX` 无损编码中文），并通过 `CML_Engine` 草稿翻译兜底立即所见即所得预览。
2. **独立外部同步工具（严格存放于仓库 `tools/`，绝不进入 `src/` 也不上传工坊）**：提供 `tools/sync_mod_drafts.py`、双击脚本 `tools/sync_drafts.bat` 与后台监听脚本 `tools/watch_drafts.bat`，自动将游戏内草稿幂等合并到 `data/mods.json` 并串联运行 `validate.py` 与 `build.py`（失败自动回滚、成功后归档清空草稿队列）。

---

## 六、分期实施路线

| 阶段 | 核心交付物 | 状态 / 依赖关系 |
|---|---|---|
| **P1a：底层数据、存储与生命周期底座** | 纯 Lua 双运行时 JSON 编解码（`CML_Json.lua`）；Schema v1 校验（`CML_PackSchema.lua`）；`ModStorage` 优先/旧版回退存储层（`CML_Storage.lua`）；原子快照热重载包管理器（`CML_PackManager.lua`）；防对象池复用所有权追踪器（`CML_SymbolTracker.lua`）+ 真 Kahlua2 双运行时测试 | **已完成（v3-dev）** |
| **P1b：引擎渲染接入与热重载联调** | `CML_Engine.lua` 接入 `CML_SymbolTracker`、明文与 `texture` 符号渲染、`MapSymbolDefinitions` 缺失图标按包汇总保护；修正 v3.0 启发式清理与重写按实例恢复；统一 Options 与 DebugTool 热重载入口（`Engine.reloadAll`）与全局防重装哨兵 | **已完成（v3-dev，Codex LGTM）** |
| **P2：游戏内标签包管理器 & 剪贴板导入 + 双模组拆分** | 拆分为单工坊双模组：`CustomMapLabels` 主模组保留核心地标、原版改写与调试采点工具；`CustomMapLabels_Packs` 可选拓展承载 `CML_PackManagerUI.lua`、剪贴板导入预览、缺失图标工坊溯源、地图城镇快捷胶囊及独立 `CML_Packs_Options.lua` 面板 | **已完成（v3-dev，Codex LGTM）** |
| **P3：交互式框选导出工具** | 落在 `CustomMapLabels_Packs` 拓展：`CML_PackExporter.lua`（矩形/凹多边形布尔加减、自交/零面积拒绝、91 原版图标基线与路径归因、隐私/托管过滤、DTO 往返校验）+ `CML_SelectionTool.lua`（顶部选区浮条、空格漫游、等距画线、`renderOutline` 视野裁剪高亮、导出模态窗、聚焦 ESC 防连关与冻结快照覆盖确认）+ 大字体流式自适应 UI 与默认关闭纸图风格快捷图钉 | **已完成（v3-dev，Codex LGTM）** |
| **P3.5a：全图导出、来源筛选与增量更新** | 吸收 B42.23 `canClientModify()` 与 `setPosition()` 细节；新增全图一键导出（支持按已知城镇/模组地图自动多地区分组）、3 种导出来源模式（仅自绘 / 合并目标包+自绘 / 仅目标包）、指定已有包/地区增量更新（无损保留其余地区、版本号自动递增、坐标容差 `1.25` 覆盖去重、原子基线防漂移与超限禁覆写） | **已完成（v3-dev，Codex LGTM）** |
| **P3.5b：标记包锁定/解锁原地编辑 + 作者工作台** | 按地区「锁定 / 解锁编辑」开关、独立 `editing_lock.json` 跨会话防重影、个人笔记多重集保护、未安装图标保留、基线差量统计（`+新增 / ~修改 / -删除`）、保存回锁与放弃还原；同时补齐 AMMS / MapSymbolsPlus 精确图标归因 + 未知图标手动工坊 ID 兜底，以及主模组作者大标签工作台与独立 `tools/` 同步批处理脚本 | **已完成（v3-dev）** |
| **P4：进阶体验与联机扩展** | 地名搜索与 `transitionTo` 视角跳转侧边栏；场景预设切换条（探索/搜刮/纯净）；`WorldMapVisited` 迷雾解锁模式；B42 多人服主公共地标热下发 | 相互独立，可按需挑做 |

---

## 七、已知边界与风险控制

1. **大量符号渲染性能**：单个大城标注包若超过 300~500 个符号，应为 `symbols` 合理设置 `minZoom`（如 `11.0+`），避免全图缩小时同时绘制过多图标拖慢帧率；可在导入/导出面板提供「一键套用推荐缩放阈值」选项。
2. **剪贴板超大包处理**：几百个符号的紧凑 JSON 约 20~60 KB，`Clipboard` 可轻松承载；若单包达数千个符号，优先走 `Zomboid/mod_storage/custommaplabels_packs/packs/*.json` 文件导入导出更稳妥。
3. **非标图标 Mod 缺失**：加载阶段必须经过 `MapSymbolDefinitions.getInstance():getSymbolById(id)` 检查，不可假设所有玩家都装了同一套图标 Mod。
4. **多人联机安全**：普通玩家导入的外部包仅写入本地客户端地图显示，不影响服务器；服主公告地标需校验管理员权限后由服务端下发。
