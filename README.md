# PZ 自定义地图标签 (Custom Map Labels) v3.0

[![Project Zomboid](https://img.shields.io/badge/Project%20Zomboid-Build%2042%2B-blue)](https://projectzomboid.com/)

一个为《僵尸毁灭工程》（Project Zomboid Build 42+）模组地图与原版地标提供可高度自定义、即时生效的世界地图标签框架。

- **Steam 创意工坊**：[Custom Map Labels (ID: 3559737194)](https://steamcommunity.com/sharedfiles/filedetails/?id=3559737194)
- **已内置覆盖**：98 组模组地图（101 个 Mod ID / 155 个模组标签）+ 19 个原版补充兴趣点 + 42 条原版地标汉化规则。

---

## 开发分支使用说明

同一工坊项目包含两个模组。`CustomMapLabels` 可独立使用，按需同时启用 `CustomMapLabels_Packs` 才会显示地图上的 CML 管理器。

- **主模组**　开启右键坐标采集工具后，可从作者工作台查看当前地图标签、跳转到地标、读取已有配置并预览修改。
- **大标签样式**　在作者工作台选中一条已有标签，或填写新地名后点「地图调样式」。可拖动色板、输入 HEX 或 RGB，调整透明度、字号比例、旋转、锚点和可见缩放范围。点「拖动定位」后在地图上拖到新位置，松开确认位置。点「填回表单」后还需点「写入草稿并实时预览」才会保存。取消或按 Esc 可放弃本轮调整。
- **移除或还原大标签**　在作者工作台的标签列表中选择一行，点「移除」查看影响，确认后写入草稿并更新地图。原版地标只能「还原」已有的单点覆盖。其他同名地标和个人笔记保留。运行中的草稿监听脚本会自动同步这些操作到本地项目。
- **筛选未收录地图**　在作者工作台点「标签列表」→「未收录」，用「筛选·全部」切换待维护、临时地名、已有地名和待核对。选中地图可跳转，归属明确时可点「填入表单」。保存前请核对中英文名和坐标。同一 Mod ID 的多个地图目录分行显示，收录后共用一条地图记录。
- **批量核对标识**　在作者工作台点「标签列表」→「标识核对」。可查看重复别名、标准化冲突、工坊 ID 差异等，并复制报告。共用工坊 ID 只作提示，不会自动合并地图。实机工坊 ID 仅核对本局激活且能读取元数据的模组。
- **重读数据**　作者完成草稿同步或构建后，在「标识核对」页点「重读数据」并确认。游戏从当前加载的主模组读取生成文件，更新地图和双语地名。成功后会重建表单并清除临时预览，磁盘草稿保留。请先保存未提交的表单内容。此操作不会执行构建或上传工坊。
- **覆盖查询**　在大地图空白处按住 Shift 再点右键，查看地图加载顺序和附近标记的隐藏原因。点击标记行定位，点击首行回到查询点。启用坐标采集后也可以从 CML 右键菜单打开查询窗口。
- **全图诊断**　在覆盖查询中点「全图诊断」，查看地图目录、未收录地图、重叠范围、待复核的包地区、缺失图标、疑似重复标记和异常坐标。点击分类展开，选择可定位的条目后点「查询定位点」查看当地的覆盖原因。总览可复制完整报告，分类内可复制该分类全部页。诊断不会修改标记，分享前请核对报告中的名称与坐标。
- **局部覆盖例外**　启用拓展后，在地图空白处按 Shift + 右键，点「编辑覆盖范围」。用矩形或钢笔画出保留区或隐藏区。绿色加号表示将显示，红色减号表示将隐藏，重叠时保留优先。范围只影响下层托管标记。选「本次应用」临时试用，或点「保存到此存档」让规则在下次进入时生效。清除时点「恢复默认」→「保存到此存档」→「确认清除」。
- **规则存放**　拓展将规则单独保存在本机 `Zomboid/mod_storage/custommaplabels_packs/coverage/`，不改动标签包和游戏存档文件。按游戏模式、存档目录名区分，联机额外核对服务器地址与端口。同模式下重建同名存档可能沿用旧规则。若无法核对存档或读取规则，请先查看覆盖查询中的提示。
- **标签包拓展**　按地区开关标记，点击缺失图标的模组名称复制名称与 ID。支持剪贴板导入、框选或全图导出，以及解锁地区后使用原版工具编辑。框选和钢笔模式下按住鼠标中键拖图，松开即可继续选点。
- **密集选区**　框选大量标记时，顶部显示扫描进度。命中超过 32 条后，地图以最多 160 个采样点代替逐条描边。点「导出」会重新读取整个选区，即使预览仍在扫描也可操作。新建包最多导出 2,000 条，请留意截断提示，必要时分区导出。
- **新建包取材**　在导出窗口点击「导出来源」切换为「仅所选包标记」或「所选包 + 玩家自绘」，再选来源包和地区。新包独立命名。框选只取选区内的点。
- **编辑标记属性**　打开 CML →「整理」，勾选本地文件包中的一个地区，再点「属性」。可从列表单选、多选或在地图上框选。支持拖动选色、输入 `#RRGGBB` 或 `R,G,B`、调整透明度、大小、旋转、锚点和缩放显示范围。单选可输入坐标或拖动定位。第三方注册包请先「另存新包」。
- **批量套用样式**　选好目标后点「吸取」，从同地区挑一条样本，勾选需要复制的属性。地图会预览第一条选中标记。点「预览保存」核对改动数量，再点「确认覆盖原文件」。取消确认可回到草稿，退出属性面板会放弃未保存修改。
- **管理包和地区**　在「整理」里选中本地文件包，点「管理」修改包名、作者、版本，或切到「地区」调整中英文名和地图归属。「新建地区」可以先建一个空地区。每次只保存当前页，未指定新版本时自动递增补丁号。
- **移动、复制和替换图标**　在「属性」的标记列表选择目标，再点「批量」。可移到或复制到同一包的另一个地区，冲突的标记 ID 自动加数字后缀。替换只处理选中且缺失的图标，目标图标须已安装并能确认来源。已有样式草稿请先保存或撤销。
- **核对重复点**　打开「管理」→「疑似重复」，点 A 或 B 查看位置。保留一方会先显示删除预览。「都保留」只跳过本轮提示。
- **地图差异**　在导入、更新或回退确认窗点击「地图差异」。绿色 `+` 表示新增，黄色 `~` 表示修改，红色 `-` 表示删除，灰色 `=` 表示未变。点 `i` 查看包和地区信息。点列表项可定位并复制完整对比。按 Esc 逐层返回，确认覆盖前不会改写原包。
- **拆分、合并与回退**　在 CML 管理器点「整理」，跨包勾选地区后另存新包。可预览文件包最近三份备份，或单选一个本地地区改名、移除。
- **地图归属**　主模组默认开启「隐藏被上层地图覆盖的标记」，仅在能确认地图优先级和覆盖范围时隐藏下层托管标记。上层地名可用时，已确认被覆盖的原版城镇名会暂时隐藏。同一地图内用名称和归属匹配作者自带的城镇名。保留玩家已保存的开关设置。「自动标注未收录地图」默认关闭，开启后会给缺少有效城镇名的未收录地图补名。启用右键坐标采集工具后，可右键切换地图覆盖网格，检查点击位置对应的地图目录和 Mod ID。

当前为开发版。覆盖判定结合存档加载顺序、建筑优先级网格和实际地图区块，归属不明确时保留下层标记。

## 核心特性

- **零闪屏延迟注入**：通过 Hook `ISWorldMap:initDataAndStyle` 与 `ISWorldMap.ShowWorldMap` 按需同步，彻底移除 `OnGameStart` 强制弹窗。
- **托管标记清理**　按符号身份和属性核验归属，停用时清理已确认的托管副本，保护玩家笔记。
- **原版地标可逆改写**　42 条原文匹配规则与本机 B42 的 63 个地标位置分别维护。工作台按位置区分同名地标，关闭原版改写可恢复已接管的原文。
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
│   ├── vanilla_sites.json       # 原版地标、位置与单点覆盖
│   └── ui_strings*.json         # 主模组与拓展界面文案
├── tools/
│   ├── validate.py              # Schema、重复键、翻译冲突、循环继承全量校验
│   ├── sync_mod_drafts.py       # 将工作台草稿同步到 data/
│   └── build.py                 # 一键生成 Lua 数据 + B42 JSON 翻译 + 工坊目录文档
├── tests/
│   ├── test_pipeline.py         # 校验/构建/打包规范单元测试
│   ├── test_runtime.lua         # 主模组运行时测试
│   ├── test_p*.lua              # 主模组与标签包拓展联调
│   └── KahluaRunner.java        # 使用本机 PZ 自带 Kahlua2 VM 运行测试的启动器
└── src/
    ├── CustomMapLabels/         # 主模组，含生成数据和翻译
    └── CustomMapLabels_Packs/   # 可选拓展，依赖主模组
```

---

## 维护与贡献地图标签

**不要手动修改 `src/.../generated/*.lua`、`Translate/*/MapLabel.json`、`Translate/*/UI.json` 或 `docs/description_*.md`** —— 它们全部由 `data/*.json` 自动编译生成。工坊说明只在本地生成，不随仓库分发。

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
   提交前运行 `python tools/validate.py` 与 `python tools/build.py --check` 核对数据和生成文件。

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
lua5.1 tests/test_p1a.lua
lua5.1 tests/test_p1b.lua
lua5.1 tests/test_p2.lua
lua5.1 tests/test_p3.lua
```

### 可选的 B42 Kahlua2 性能测试

在仓库根目录用 PowerShell 运行。需要 JDK 的 `javac` 和本机 B42 安装目录。测试用内存里的地图、标记和存储模拟单图及双层地图，输出各操作耗时（毫秒）、分帧次数和 JVM 堆变化（KiB）。无需启动游戏，结果不包含游戏渲染、磁盘 I/O 或实际帧率。

```powershell
$game = 'D:\SteamLibrary\steamapps\common\ProjectZomboid'
$repo = (Get-Location).Path
$bin = Join-Path $env:TEMP ("cml-bench-" + [guid]::NewGuid())
New-Item -ItemType Directory -Path $bin | Out-Null
javac -encoding UTF-8 -d $bin tests/KahluaRunner.java
if ($LASTEXITCODE) { throw 'javac failed' }
$core = "$repo\src\CustomMapLabels\42\media\lua\client"
$packs = "$repo\src\CustomMapLabels_Packs\42\media\lua\client"
Push-Location $game
try {
    & "$game\jre64\bin\java.exe" -Xms256m -Xmx2g -cp "$bin;$game\projectzomboid.jar" KahluaRunner "$core;$packs" "$repo\tests\test_p3.lua" "$repo\tests\benchmark.lua"
    if ($LASTEXITCODE) { throw 'benchmark failed' }
} finally {
    Pop-Location
}
```

`overlap` 行只测注册、同步、拖动、重开、扫描和切包。该行编辑与密集选区指标的 0 表示未测。
