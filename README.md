# PZ 自定义地图标签 (Custom Map Labels)

[![Project Zomboid](https://img.shields.io/badge/Project%20Zomboid-Build%2042%2B-blue)](https://projectzomboid.com/)

一个为《僵尸毁灭工程》模组地图标签提供可高度自定义功能的模组。它能够动态检测已激活的地图模组，并为其在游戏内地图上显示自定义的、美观的标签。

> [!NOTE]
> **v3.0 架构重构开发分支：[`v3-dev`](https://github.com/Laotian21/PZ-CustomMapLabels/tree/v3-dev)**
>
> 当前 `main` 分支保持与 Steam 创意工坊 2.8 同步的稳定版。下一代 v3.0 重构正在 [`v3-dev`](https://github.com/Laotian21/PZ-CustomMapLabels/tree/v3-dev) 分支推进，主要变化包括：
> - **模块化运行时重写**：拆分为 `CML_Registry` / `CML_Options` / `CML_Engine` / `CML_Hooks` / `CML_DebugTool`，实现零闪屏延迟注入、卸载模组零残留，并开放第三方地图扩展注册 API；
> - **修复核心 Bug**：修复 42 处原版硬编码地标汉化失效（支持关闭还原）、`ModOptions` 持久化 ID 错位与改动即时生效；
> - **全新选项与调试工具**：支持分类过滤（城镇 / POI / 建筑 / 水系）、全局字号倍率、跟随地图图层配色及世界地图右键坐标采集；
> - **SSOT 单一数据源流水线**：全部标签与翻译迁入 `data/*.json`，通过 `tools/build.py` 一键校验并生成 Lua 数据、新版 B42 JSON 翻译与工坊目录（详见该分支下的 `docs/DATA_GUIDE.md`）。

---

## 📥 安装

1.  在 [Steam 创意工坊](https://steamcommunity.com/sharedfiles/filedetails/?id=3559737194) 订阅此模组。
2.  在游戏主菜单的 "模组" 选项中启用它。
3.  确保同时启用您希望看到地图标签的其他地图模组。

## 维护地图标签

仓库已同步[工坊 2.8 的更新](CHANGELOG.md)。模组文件位于 [src/CustomMapLabels](src/CustomMapLabels)，工坊 ID 为 `3559737194`。

- 在 [MapLabelData.lua](src/CustomMapLabels/42/media/lua/client/MapLabelData.lua) 中按模组 ID 配置标签、坐标和样式。不同版本的地图可以共用翻译键。
- 在 [Translate](src/CustomMapLabels/42/media/lua/shared/Translate) 下同时更新 `CN` 和 `EN`。每种语言的 `MapLabel.json` 和旧版 `MapLabel_语言代码.txt` 应使用相同的键和值，键名大小写须与 Lua 一致。

## 🤝 贡献

欢迎提交 Bug 报告、功能建议或代码贡献！请通过本仓库的 "Issues" 和 "Pull Requests" 功能进行。
