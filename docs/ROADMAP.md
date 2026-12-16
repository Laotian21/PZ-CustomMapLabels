# 开发路线图与设计备忘录（v3-dev）

本文档记录 `CustomMapLabels` 在完成 v3.0 架构重构之后的后续演进规划与已核实的 Project Zomboid Build 42 原生 API 技术方案，方便按阶段逐步推进。

> **专题技术方案**：关于「社区矢量标签包（默认关闭、按图启用、热加载）+ 矩形/多边形钢笔框选导出（含图标符号与依赖保护）+ 剪贴板导入导出 + 大地图快捷开关」的完整实证调研与 JSON 数据模型，详见 **[docs/LABEL_PACKS_DESIGN.md](LABEL_PACKS_DESIGN.md)**。

---

## 阶段一（v3.1）：游戏内可视化标签编辑器 + 坐标自动反查地图模组

### 目标
让玩家与维护者无需切出游戏，直接在世界地图右键弹窗添加、编辑、删除自定义标签并实时持久化；同时支持一键导出接近完整的 `data/mods.json` 片段反哺仓库。

### 已核实的 B42 原生 API 方案
- **获取已激活模组元信息**：
  - `getActivatedMods()` → 遍历 `getModInfoByID(modId)`：
    - `modInfo:getId()` → 当前激活的 `modId`（去掉前导 `\`）；
    - `modInfo:getWorkshopID()` → 创意工坊数字 ID（本地测试模组为空）；
    - `modInfo:getName()` → 模组列表名称。
- **建立 `mapDir ↔ modId` 归属关系与坐标反查**：
  1. `getLotDirectories()` 获取当前存档实际加载的全部地图目录名 `mapDir`（排除原版 `Muldraugh, KY`）；
  2. `getMapInfo(mapDir)` 获取 `info.title`（地图标题）等元信息；
  3. 通过 `getModFileReader(modId, "media/maps/" .. mapDir .. "/map.info", false)` 将每个 `mapDir` 与具体已激活 `modId` 精准绑定；
  4. 解析对应地图的 `worldmap.xml` cell 范围，将点击坐标换算为 `(cellX, cellY)`（B42 中单个 cell 为 `256×256` 坐标），自动判定右键位置落在哪张地图模组内（识别不出时默认提供下拉框手选或选 `Vanilla`）。
- **可自动预填的字段边界**：
  - 自动填：`id`（由 `modId` slugify 生成）、`modIds`（当前激活的 1 个 ID）、`workshopId`（工坊订阅模组）、`name.en`（`mapInfo.title` 或 `modInfo:getName()`）、`x`、`y`；
  - 需手填：`name.cn`（中文地名）、未安装的其他变体别名。

### 持久化与导出设计
- **本地跨存档存储**：通过 `getFileWriter` / `getFileReader` 读写 `Zomboid/Lua/CustomMapLabels_UserLabels.lua`（或 JSON），启动及刷新时自动并入 `CML_Registry`；
- **存档级/联机存储（可选）**：存入 `ModData`；
- **一键导出**：弹窗提供「复制 `mods.json` 对象」按钮，通过 `Clipboard.setClipboard(...)` 输出预填好元信息的标准 JSON 对象（纯 ASCII 占位，规避 Kahlua2 非 ASCII 字面量截断问题）。

---

## 阶段二（v3.2）：外部配置热重载与标签冲突精细治理

### 1. 游戏内热重载
- **外部用户配置热重载**：从 `Zomboid/Lua/CustomMapLabels/` 读取用户自定义标签文件，在 ModOptions 与右键调试菜单提供「重载外部配置」按钮，修改后无需重启游戏即可即时生效。
- **开发期 Lua 数据热重载**：利用 B42 原生全局函数 `reloadLuaFile(path)`（已在官方 `ISMapDefinitions.lua` 核实非 debug 模式可用），支持在开发调试时一键重加载 `generated/*.lua` 并触发 `CML_Engine.sync()`。

### 2. 第三方地图标签冲突治理
- 在 `data/mods.json` 支持可选字段 `suppressTexts: [...]` 或按半径清理重复非用户符号，解决第三方地图自带硬编码英文与本模组不同名自定义 key 坐标重叠时的叠字问题。

### 3. `workshopId` 约束匹配与诊断
- 实查 `data/mods.json` 已存在同工坊 ID 对应多个子模组/地图变体的情况（如 `3528889511`、`3580819781`、`3636964628`），因此**禁止**直接按 `workshopId` 盲目激活标签。
- 统一采用优先级：`精确 modId → 去前导反斜杠 → 无歧义标准化匹配 → 仅在显式允许且全局唯一时的 workshopId 匹配 → 不匹配`；默认将 `workshopId` 定位为元数据与缺失依赖诊断提示。

---

## 阶段三（v3.3）：未知地图模组零配置自动发现（Auto-Discovery）

### 目标
对于 `data/mods.json` 尚未收录的新地图模组，自动判断是否需要补充基础地名标签，实现“装上新图就能在地图上看到名字”。

### 技术路径
1. 遍历 `getLotDirectories()`，筛出非原版且尚未命中 `CML_Registry` 已注册条目的 `mapDir`；
2. 用 `fileExists("media/maps/" .. mapDir .. "/worldmap-annotations.lua")` 检查该地图模组是否已自带官方格式标签文件；
3. 对未自带标签的地图，读取 `getMapInfo(mapDir).title` 与 `worldmap.xml` 占用的 cell 包围盒，自动计算中心坐标与合适字号并生成临时 `Town` 级别标签；
4. 在 ModOptions 中提供独立开关（如 `enableAutoDiscovery`），支持随时开启/关闭与即时清理。

---

## 阶段四（v3.4）：原版商业店铺与细粒度分组包

### 目标
利用仓库 `utils/pz_businesses.json` 已采集的原版商铺坐标素材，校对中英文译名后作为可选分组接入 `data/vanilla_extra.json`。

### 规划要点
- 将现有单一的 `enableVanillaExtra` 总开关细化为按原版分组独立勾选（例如：仓储单元、废车场、商业店铺/加油站/医院等）；
- 合理设定商铺类模板的 `minZoom` / `maxZoom`（如放大到街区层级才显现），避免大地图缩小时文字拥挤。

---

## 工程运维备忘

- **启用 GitHub Actions CI**：当前仓库已预备好 [`tools/ci.example.yml`](../tools/ci.example.yml)；在 GitHub 网页端或具备 `workflow` scope 的凭证下将其复制到 `.github/workflows/ci.yml`，即可自动在 Push / PR 时运行 `validate.py`、`build.py --check`、`tests/test_pipeline.py` 与 `lua5.1 tests/test_runtime.lua`。
- **Lua 源码编码与 Kahlua2 约束**：PZ 的 Kahlua2 编译器按单字节解析 `.lua` 源码中的字符串字面量，而运行期 Kahlua2 字符串操作基于 Java UTF-16 编码单元且缺少 Lua 5.1 的全局 `next()`；所有手写 `.lua` 代码必须坚持纯 ASCII、使用 `pairs()` 而非 `next()`，面向用户的中文文本一律经由 B42 JSON 翻译或 `CML_Json.lua` + `CML_Storage.lua` 加载。
