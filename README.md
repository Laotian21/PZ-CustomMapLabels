# PZ 自定义地图标签 (Custom Map Labels) v3.0

[![Project Zomboid](https://img.shields.io/badge/Project%20Zomboid-Build%2042%2B-blue)](https://projectzomboid.com/)

一个为《僵尸毁灭工程》（Project Zomboid Build 42+）模组地图与原版地标提供可高度自定义、即时生效的世界地图标签框架。

- **Steam 创意工坊**：[Custom Map Labels (ID: 3559737194)](https://steamcommunity.com/sharedfiles/filedetails/?id=3559737194)
- **已内置覆盖**：98 组模组地图（101 个 Mod ID / 155 个模组标签）+ 19 个原版补充兴趣点 + 42 处原版硬编码地标汉化。

---

## 核心特性 (v3.0 架构重构)

- **零闪屏延迟注入**：通过 Hook `ISWorldMap:initDataAndStyle` 与 `ISWorldMap.ShowWorldMap` 按需同步，彻底移除 `OnGameStart` 强制弹窗。
- **卸载零残留**：引擎对全部已注册托管键进行全量生命周期管理，中途卸载地图模组或关闭开关时自动清理旧标签，绝不留“幽灵标签”。
- **原版硬编码地名可逆汉化**：精准映射原版 `worldmap-annotations.lua` 中的 42 处硬编码英文地标（支持 `<br>`/`<BR>` 归一化及第三方模组保大小写启发式匹配），关闭开关可即时还原原文。
- **即时生效的 ModOptions 面板**：支持总开关、模组标签、原版汉化、原版补充点、按分类独立过滤（城镇 / POI / 建筑 / 水系）、全局字号缩放倍率（`0.5x ~ 2.0x`）与跟随地图图层配色（适配各类地图皮肤 Mod）。
- **维护者右键踩点工具**：可在 ModOptions 中按需开启，在世界地图右键一键复制 JSON/Lua 标签模板并检查附近已有地图符号。
- **开放第三方扩展 API**：其他地图模组可直接调用 `CustomMapLabels.registerMod(...)` 动态接入，无需提 PR 修改内置大表。

---

## 仓库目录结构

```text
├── data/                        # 【唯一人工编辑区】SSOT 单一数据源
│   ├── templates.json           # 样式模板（支持多级 inherits）
│   ├── mods.json                # 模组地图条目（支持 modIds 别名数组）
│   ├── vanilla_extra.json       # 原版补充兴趣点分组（仓储/废车场等）
│   ├── vanilla_rewrites.json    # 原版硬编码地名重写映射
│   └── ui_strings.json          # ModOptions 与调试菜单中英双语文本
├── tools/
│   ├── validate.py              # Schema、重复键、翻译冲突、循环继承全量校验
│   └── build.py                 # 一键生成 Lua 数据 + B42 JSON 翻译 + 工坊目录文档
├── tests/
│   ├── test_pipeline.py         # 校验/构建/打包规范单元测试
│   ├── test_runtime.lua         # Lua 5.1 & Kahlua2 双引擎 10 场景运行时测试
│   └── KahluaRunner.java        # 使用本机 PZ 自带 Kahlua2 VM 运行测试的启动器
├── docs/                        # 自动生成的工坊描述 + 维护指南 (DATA_GUIDE.md) + 路线图 (ROADMAP.md)
└── src/CustomMapLabels/         # 可直接发布到 Steam Workshop 的纯净模组目录
    └── 42/media/lua/
        ├── client/              # 5 个核心运行时模块 + generated/ 自动生成数据
        └── shared/Translate/    # 自动生成的 B42 JSON 翻译（CN / EN）
```

---

## 维护与贡献地图标签

**不要手动修改 `src/.../generated/*.lua`、`Translate/*/MapLabel.json`、`Translate/*/UI.json` 或 `docs/description_*.md`** —— 它们全部由 `data/*.json` 自动编译生成。完整操作手册（含游戏内右键坐标采集、新增模组地图、兼容新版本别名、原版地标汉化、原版补充点与模板扩展）请见 **[docs/DATA_GUIDE.md](docs/DATA_GUIDE.md)**。

新增或修改地图标签只需两步：

1. 编辑 [data/mods.json](data/mods.json)（支持把同一地图的多个版本 ID 写进同一个 `modIds` 数组）：
   ```json
   {
     "id": "example_town",
     "name": { "en": "Example Town", "cn": "示例镇" },
     "workshopId": "1234567890",
     "modIds": ["ExampleTownB42", "ExampleTownB42Lite"],
     "labels": [
       {
         "key": "MapLabel_ExampleTown",
         "x": 9500,
         "y": 10500,
         "type": "Town",
         "scale": 3.5,
         "text": { "en": "Example Town", "cn": "示例镇" }
       }
     ]
   }
   ```
2. 运行构建与校验脚本：
   ```bash
   python tools/build.py
   python -m unittest discover -s tests -v
   ```
   提交 PR 时 GitHub Actions 会自动运行 `tools/validate.py`、`tools/build.py --check`、`tests/test_pipeline.py` 以及 `lua5.1 tests/test_runtime.lua`。

---

## 第三方模组扩展 API

其他地图模组或扩展包可在自己的客户端 Lua 中直接注册标签与模板，无需修改本模组文件：

```lua
-- 可选：注册自定义模板（支持多级 inherits）
if CustomMapLabels and CustomMapLabels.registerTemplate then
    CustomMapLabels.registerTemplate("MilitaryBase", {
        inherits = "Town",
        scale = 2.5,
    })
end

-- 注册地图标签（当 modIds 中任意一个模组激活时自动渲染）
if CustomMapLabels and CustomMapLabels.registerMod then
    CustomMapLabels.registerMod({
        id = "my_custom_town",
        modIds = { "MyCustomTownB42", "MyCustomTownB42Lite" },
        workshopId = "1234567890",
        labels = {
            { key = "MapLabel_MyCustomTown", x = 8500, y = 9200, type = "MilitaryBase" },
        },
    })
end
```

---

## 本地运行测试

```bash
# 1. 数据校验 & 漂移检测 & 打包规范测试
python tools/validate.py
python tools/build.py --check
python -m unittest discover -s tests -v

# 2. Lua 运行时测试（使用 lua5.1）
lua5.1 tests/test_runtime.lua
```
