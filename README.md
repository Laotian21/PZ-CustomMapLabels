# PZ 自定义地图标签 (Custom Map Labels)

[![Project Zomboid](https://img.shields.io/badge/Project%20Zomboid-Build%2042%2B-blue)](https://projectzomboid.com/)

一个为《僵尸毁灭工程》模组地图标签提供可高度自定义功能的模组。它能够动态检测已激活的地图模组，并为其在游戏内地图上显示自定义的、美观的标签。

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
