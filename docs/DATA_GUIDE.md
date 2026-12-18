# 数据维护与新增指南（v3.0）

自 v3.0 起，本仓库采用 **单一数据源（SSOT）** 管理所有地图标签数据。

> **核心原则**：所有人工编辑都只在 [`data/*.json`](../data) 下进行，改完后运行 `python tools/build.py` 自动编译。**请勿手动修改** `src/.../generated/*.lua`、`Translate/*/MapLabel.json`、`Translate/*/UI.json` 以及 `docs/description_*.md`。

---

## 一、新增模组地图（推荐一条龙流程）

<a id="author-workbench"></a>

### 通过作者工作台维护标签

1. 在主模组选项中开启地图右键坐标采集，打开大地图，在目标位置右键进入「CML 作者工作台」。已有标签可从列表跳转和修改。核对读入的地名、键、坐标、模板与缩放，尤其注意一个模组内有多处地标的情况。
2. 写入草稿并预览。支持 ModStorage 时，草稿位于 `Zomboid/mod_storage/custommaplabels/drafts/`。每条 `draft_<时间戳>_<序号>.json` 写入并校验后配对一个 `.ready` 标记。旧版回退路径使用 `draft_mod_labels.json`。
3. 在仓库中运行 `tools/sync_drafts.bat` 同步一次，或运行 `tools/watch_drafts.bat` 持续监听。同步工具认领已就绪的文件，合并数据，运行校验和构建，成功后归档。提交前检查 `data/` 与生成文件的差异。仅写入草稿不会更新工坊。

| 工作台中的对象 | 同步目标 | 核对要点 |
|---|---|---|
| 模组地图 | `data/mods.json` | 按逻辑地图 ID、Mod ID 或别名确认归属，再按标签键更新 |
| 原版补充点 | `data/vanilla_extra.json` | 核对分组和标签键 |
| 原版地标 | `data/vanilla_sites.json` | `sites` 保存原位置，`names` 存双语名称，`overrides` 按原位置 ID 记录单点修改 |

**同一工坊项目内的多张地图**　不同逻辑地图各有独立的 `id` 和 `modIds`，允许共用 `workshopId`（如 `3580819781`）。只有同一地图的不同版本或别名才合并到同一个 `modIds` 数组。同步工具不会仅凭工坊 ID 合并条目，即使目前只收录了其中一张地图。

### 手动维护 · 第 1 步：游戏内一键采集坐标（可选）
1. 进入游戏 → `Esc → 选项 → 模组 → 自定义地图标签` → 勾选 **「开启地图右键坐标采集工具」** 并点击应用。
2. 打开世界地图，在目标城镇/地点上点击鼠标右键 → 选择 **`[CML 调试] 标签采集工具`** → 点击 **「复制 JSON 标签模板」**。
3. 剪贴板中会自动生成可直接粘贴的 JSON 片段：
   ```json
   {
     "key": "MapLabel_TODO",
     "x": 9794,
     "y": 8731,
     "type": "Town",
     "scale": 3.0,
     "text": { "en": "TODO", "cn": "TODO" }
   }
   ```

### 第 2 步：编辑 `data/mods.json`
在 [`data/mods.json`](../data/mods.json) 数组中追加一条模组对象：

```json
{
  "id": "new_town_example",
  "name": { "en": "New Town", "cn": "新城镇" },
  "workshopId": "3999999999",
  "modIds": [
    "NewTownB42",
    "NewTownB42_Lite"
  ],
  "labels": [
    {
      "key": "MapLabel_NewTown",
      "x": 9794,
      "y": 8731,
      "type": "Town",
      "scale": 3.5,
      "text": { "en": "New Town", "cn": "新城镇" }
    }
  ]
}
```

填写规范：
- `id`：全仓库唯一的逻辑标识（小写英文 + 下划线）。
- `modIds`：该地图模组的 Mod ID 数组。**不要带前导反斜杠 `\`**（引擎会自动兼容带 `\` 的激活 ID）。
  - 如果只是为**已有地图**兼容一个新版本或轻量化版本，只需把新的 Mod ID 加入它现有的 `modIds` 数组即可，无需重复粘贴坐标。
- `key`：必须符合 `^MapLabel_[A-Za-z0-9_]+$`（区分大小写）。
- `type`：必须已在 `data/templates.json` 中定义（内置有 `Town`、`POI`、`Building`、`Lake`、`River`）。
- 可选样式覆写：`scale`、`rotation`、`layerID`、`minZoom`、`maxZoom`、`r/g/b/a` 等按需填写，不写则自动继承模板默认值。
- `text.en` / `text.cn`：支持 `<br>` 换行；同一 `key` 在多处复用时翻译必须保持完全一致。

### 第 3 步：一键构建并校验
在仓库根目录执行：

```bash
python tools/build.py
```

该命令会自动完成以下 4 项工作：
1. 调用 `tools/validate.py` 进行全量体检（Schema、重复 Mod ID、归一化碰撞、翻译冲突、循环继承、坐标合法性）；
2. 生成 `src/CustomMapLabels/42/media/lua/client/generated/*.lua` 全部数据模块；
3. 生成并严格对齐 `Translate/CN/` 与 `Translate/EN/` 下的新版 B42 `.json` 翻译文件；
4. 按字母顺序自动刷新 `docs/description_cn.md` 和 `docs/description_en.md` 的工坊支持目录。

---

## 二、其他类型数据的添加方法

所有修改完成后，同样只需运行 `python tools/build.py` 即可自动同步全部产物：

### 1. 新增原版补充兴趣点 / 新分组 → `data/vanilla_extra.json`
- 往现有的 `storage_units`（仓储单元）或 `wrecking_yards`（废车场）分组的 `labels` 中追加条目；
- 或新增一个独立分组（例如后续接入原版商铺包）：
  ```json
  {
    "id": "vanilla_shops",
    "name": { "en": "Vanilla Businesses", "cn": "原版商铺" },
    "defaultEnabled": true,
    "labels": [ ... ]
  }
  ```

### 2. 新增原版硬编码地标汉化 → `data/vanilla_rewrites.json`
1. 在游戏中开启右键调试工具，对着原版英文地标右键点击 **「在控制台输出附近地图符号信息」**，查看其准确的 `text` 原文（含 `<br>` 或 `<BR>`）。
2. 在 [`data/vanilla_rewrites.json`](../data/vanilla_rewrites.json) 中追加映射：
   ```json
   {
     "key": "MapLabel_ExampleLandmark",
     "sources": ["Example<br>Landmark"],
     "text": { "en": "Example<br>Landmark", "cn": "示例地标" }
   }
   ```
   引擎会自动做 `<br>` 大小写与空格归一化匹配，并在玩家关闭「汉化原版硬编码地图标签」开关时按已接管实例恢复原文。同一地名出现在多个位置时，单点调整请使用工作台，避免修改共用的原文规则。

### 3. 新增样式模板 → `data/templates.json`
在 [`data/templates.json`](../data/templates.json) 中新增模板对象，支持通过 `"inherits"` 多级继承已有模板并仅覆盖差异字段：
```json
"MilitaryBase": {
  "inherits": "Town",
  "scale": 2.5
}
```

### 4. 新增选项或界面文案
主模组使用 `data/ui_strings.json`，拓展使用 `data/ui_strings_packs.json`。两份文件不能有同名键。所有键名须以 `UI_CML_` 开头，同时填写 `en` 与 `cn`。

---

## 三、提交前本地自检

```bash
python tools/validate.py
python tools/build.py --check
python -m unittest discover -s tests -v
# 若本机装有 lua5.1，可同时跑运行时测试：
lua5.1 tests/test_runtime.lua
```
