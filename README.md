# PZ 自定义地图标签 (Custom Map Labels) v3.0

[![Project Zomboid](https://img.shields.io/badge/Project%20Zomboid-Build%2042%2B-blue)](https://projectzomboid.com/)

一个为《僵尸毁灭工程》（Project Zomboid Build 42+）模组地图与原版地标提供可高度自定义、即时生效的世界地图标签框架。

- **Steam 创意工坊**：[Custom Map Labels (ID: 3559737194)](https://steamcommunity.com/sharedfiles/filedetails/?id=3559737194)
- **已内置覆盖**：98 组模组地图（101 个 Mod ID / 155 个模组标签）+ 19 个原版补充兴趣点 + 42 条原版地标汉化规则。

---

## 安装、升级与恢复

**只需要大地名**时启用 `CustomMapLabels`。需要管理、导入、编辑和导出标记包时，再启用 `CustomMapLabels_Packs`。两个模组在同一工坊项目内。[B42.23 更新说明](https://projectzomboid.com/blog/news/2026/12/build-42-23-released/)介绍了 ModStorage。建议使用 42.23 或更新版本。旧版缺少该接口时，个人大标签等本机功能可能不可用。

1. 升级前在原存档、原角色完成或放弃正在编辑的地区，再退出游戏。**单独备份存档和本机模组数据**。主模组目录为 `Zomboid/mod_storage/custommaplabels/`，拓展为 `Zomboid/mod_storage/custommaplabels_packs/`。旧测试版还需保留 `Zomboid/Lua/CustomMapLabels/` 和 `Zomboid/Lua/CustomMapLabels_Packs/`（如有）。本机偏好跨存档共用。
2. **手动安装**时，将旧版模组安装目录移到游戏扫描范围之外，把新版放入干净目录。直接覆盖 1.0 会留下旧脚本，可能导致地名或选项重复。保留存档和本机数据，避免同时加载同一 ID 的开发副本和订阅版。
3. 先在旧存档副本只开主模组，查看已有笔记与大地名，核对模组选项、原版接管和默认开启的覆盖过滤。旧版开关可能未继承。再启用拓展，对照包、地区和缺失图标。
4. **旧包不会由 CML 自动搬迁**。检查管理器中已有的包，再把需要的旧 `packs/*.json` 内容逐个复制到剪贴板，点「导入」核对包 ID、版本和差异。新导入的包默认关闭。遇到同名先取消，保留两个版本直到核对完成。不要直接用旧开关、历史或锁文件覆盖新目录。
5. 若编辑未结束、读写出错或出现重复标记，停止导入和删除，保留现状副本。不要手删 `editing_lock.json`。需要回退时，先退出游戏，使用匹配的模组版本，并将同一备份时间的存档及两个模组数据目录恢复到独立测试环境。核对个人笔记和包状态后再决定是否恢复正式存档。

### English upgrade notes

Enable **CustomMapLabels** for labels. Add **CustomMapLabels_Packs** for symbol packs. Use Build 42.23 or newer for local preferences. Finish or discard active edits in the original world and character before upgrading. Exit the game and back up your save, both mod folders under `Zomboid/mod_storage/` and any older `Zomboid/Lua/CustomMapLabels*` folders separately.

For manual installs, move the previous mod folders outside the game's search paths and install into clean folders. Copying over 1.0 leaves old scripts that can duplicate labels or settings. Keep saves and mod data intact. Avoid loading both local and Workshop copies with the same mod ID.

Test a copy with the core first, then the addon. Check vanilla names, coverage filtering, notes and switches. Use **CML** on the world map to preview each old pack via the clipboard. Do not overwrite a conflict until you have checked the differences. New imports start disabled. If editing is interrupted, keep the lock and both versions. Restore a matching save, mod version and mod data together on a test copy.

## 开发分支使用说明

大地图下方点 **CML**，在按钮上方打开快捷菜单。再点一次、点菜单外或按 Esc 收起。小屏可滚轮翻页。

- **工具**　主模组提供个人大标签、全图诊断、点选查询、查询地图中心和重载。启用坐标采集或调试时可打开作者工作台。加装 `CustomMapLabels_Packs` 后还可以直接进入标签包管理、整理、操作说明、导入、导出、手绘重影和覆盖编辑。
- **显示**　切换地名、原版接管、覆盖过滤、自动补名、覆盖网格和拓展图钉。勾选后即时生效。覆盖网格只在本次游戏显示，其他开关与模组选项联动，长期设置请在模组选项中应用。

- **主模组**　开启右键坐标采集工具后，可从作者工作台查看当前地图标签、跳转到地标、读取已有配置并预览修改。
- **个人大标签**　点 CML → 工具 → 个人大标签，或在大地图空白处按 Shift + 右键后选择「个人大标签」。选择模组、原版或原版补充标签，点「隐藏」或「恢复显示」。隐藏只作用于所选的 CML 标签或接管的原版点位。第三方地图自带的地名可能重新出现。关闭原版接管也会恢复原版点位。
- **我的新增**　个人大标签 → 我的新增 → 新建。取点后核对地图和模板，填入至少一种语言的名称，再保存到本机。同名标签可以共存。停用地图后记录保留，重新启用相同目录和 Mod ID 后恢复。删除需确认，标签不会写入作者草稿或标签包。
- **标签包管理器**　「暂停」表示该地区已勾选，打开所属标签包后才显示。悬停包或地区可查看名称和 ID。导入、导出或管理器底部的长提示可悬停展开。
- **地图取点**　个人编辑和作者工作台都可点「地图取点」，在地图上单击，回填 X 和 Y。左键或中键拖动地图，滚轮缩放，右键或 Esc 取消。取点只填入坐标，需另行保存。个人编辑还可「撤销取点」，恢复上次取点前的坐标。
- **个人编辑**　选中已有大标签，点「编辑」修改中英文名、世界坐标或大小倍率。点「地图调样式」可在地图上定位、调色、旋转、调整锚点和缩放范围。应用预览后再点「保存到本机」。清空单个语言的名称会恢复该语言的原名。只保存改动过的字段，其他字段随模组更新。「还原此条」需确认，保留常显和隐藏设置。
- **常显与重置**　点「开启常显」让选中地名跨缩放显示。隐藏期间保留常显选择，恢复显示后仍受总开关、分类和覆盖规则约束。「重置显示」会先列出常显与隐藏项数，确认后清除本机所有地图的这两项偏好，包括未启用的地图。按 Esc 可取消。设置跨存档共用，不写入个人笔记、作者草稿或标签包。
- **同一地图的多个大标签**　在工作台的「所属大标签」中切换，或在「标签列表」按来源筛选。共用工坊 ID 的地图各自独立。若已知地形范围不包含所填坐标，请先核对地图归属，确认无误后再点一次保存。
- **模板说明**　八种模板共用一条 0–24 缩放轴，彩条实色段表示完整显示，渐变段表示淡入淡出，金线标出当前地图缩放。手写笔记仅供对照。点选一行查看用途、默认倍率、颜色和图层。支持城镇、森林、兴趣点、建筑、街道、小型水域、湖泊、河流。浏览时保留表单，点「使用此模板」才应用。原版接管点沿用原图层。
- **显示范围**　城镇和森林可设 0–13，兴趣点和建筑 13.5–16.5，街道 13.5–24，小型水域 0–16，湖泊 0–14.5，河流 0–24。超出范围时「用当前值」不可用。旧数据超限可通过「重设范围」修正。
- **临时常显**　调整大标签颜色、大小和定位时，预览默认常显。切到「显示范围」会显示实际效果，也可以点击模式按钮切换。仅当前编辑副本临时常显，保存时仍使用模板范围。按住鼠标中键可在调样式、框选和覆盖范围编辑时拖动地图。
- **大标签样式**　在作者工作台选中一条已有标签，或填写新地名后点「地图调样式」。可拖动色板、输入 HEX 或 RGB，调整透明度、字号比例、旋转、锚点和可见缩放范围。点「拖动定位」后在地图上拖到新位置，松开确认位置。点「填回表单」后还需点「写入草稿并实时预览」才会保存。取消或按 Esc 可放弃本轮调整。
- **移除或还原大标签**　在作者工作台的标签列表中选择一行，点「移除」查看影响，确认后写入草稿并更新地图。原版地标只能「还原」已有的单点覆盖。其他同名地标和个人笔记保留。运行中的草稿监听脚本会自动同步这些操作到本地项目。
- **筛选未收录地图**　在作者工作台点「标签列表」→「未收录」，用「筛选·全部」切换待维护、临时地名、已有地名和待核对。选中地图可跳转，归属明确时可点「填入表单」。保存前请核对中英文名和坐标。同一 Mod ID 的多个地图目录分行显示，收录后共用一条地图记录。
- **批量核对标识**　在作者工作台点「标签列表」→「标识核对」。可查看重复别名、标准化冲突、工坊 ID 差异等，并复制报告。共用工坊 ID 只作提示，不会自动合并地图。实机工坊 ID 仅核对本局激活且能读取元数据的模组。
- **重读数据**　作者完成草稿同步或构建后，在「标识核对」页点「重读数据」并确认。游戏从当前加载的主模组读取生成文件，更新地图和双语地名。成功后会重建表单并清除临时预览，磁盘草稿保留。请先保存未提交的表单内容。此操作不会执行构建或上传工坊。
- **游戏内说明**　点 CML → 工具 → 操作说明，拖动顶栏可移动窗口。查看快捷操作、重叠定位、包内去重、全图导出、增量更新、编辑回退、覆盖范围和手绘重影。在「整理」中点「说明」会直接打开包内去重页。用滚轮或左右箭头翻页，Esc 返回原窗口。
- **覆盖查询**　点 CML → 工具 → 点选查询，再左键单击目标位置。也可在空白处按 Shift + 右键。查询使用实际点击点，显示地图加载顺序和附近标记的隐藏原因。点「重新取点」可连续查询，取消后保留原结果。点击标记行定位，点击首行回到查询点。启用坐标采集后也可以从 CML 右键菜单打开查询窗口。
- **全图诊断**　在覆盖查询中点「全图诊断」，查看地图目录、未收录地图、重叠范围、待复核的包地区、缺失图标、疑似重复标记和异常坐标。点击分类展开，选择可定位的条目后点「查询定位点」查看当地的覆盖原因。总览可复制完整报告，分类内可复制该分类全部页。诊断不会修改标记，分享前请核对报告中的名称与坐标。
- **局部覆盖例外**　启用拓展后，在地图空白处按 Shift + 右键，点「编辑覆盖范围」。用矩形或钢笔画出保留区或隐藏区。默认「保留优先」，绿区与红区交叠时保留。点击切换到「后画优先」，就能在绿区内补画红框，只隐藏红框里的下层标记。切换会重新判定当前地图的全部范围，可以撤销。全图通用地区、个人笔记和原生城镇名不受影响。
- **查看生效范围**　绿点代表保留，红点代表隐藏。点阵是采样示意，边界以指针处的提示为准。绿色加号和红色减号只标出应用后会新增显示或隐藏的标记。选「本次应用」临时试用，或点「保存到此存档」让规则在下次进入时生效。清除时点「恢复默认」→「保存到此存档」→「确认清除」。
- **规则存放**　拓展将规则单独保存在本机 `Zomboid/mod_storage/custommaplabels_packs/coverage/`，不改动标签包和游戏存档文件。按游戏模式、存档目录名区分，联机额外核对服务器地址与端口。同模式下重建同名存档可能沿用旧规则。保存过「后画优先」的存档使用新版规则文件。若要退回旧版拓展，请先把该存档的所有地图切回「保留优先」并保存。若无法核对存档或读取规则，请先查看覆盖查询中的提示。
- **标签包拓展**　按地区开关标记，点击缺失图标的模组名称复制名称与 ID。支持剪贴板导入、框选或全图导出，以及解锁地区后使用原版工具编辑。框选和钢笔模式下按住鼠标中键拖图，松开即可继续选点。
- **全图导出**　新建时默认只取玩家自绘，归属为「全图通用」。即使标记集中在浣熊市，包也不会自动绑定该模组。地区启用后，在地图覆盖区也能显示。可手动切换为原版地图、模组地图，或勾选自动分组。分享含「全图通用」地区的包时，接收方也需要支持该归属的新版拓展。
- **增量更新**　默认将自绘标记合入选中的一个地区，保留其他地区。全图模式会纳入各地的自绘标记，只更新某个城镇时建议框选。改选「仅玩家自绘」会替换目标地区的旧标记。确认覆盖前请核对包 ID、地区和数量。
- **密集选区**　框选大量标记时，顶部显示扫描进度。命中超过 32 条后，地图以最多 160 个采样点代替逐条描边。点「导出」会重新读取整个选区，即使预览仍在扫描也可操作。新建包最多导出 2,000 条，请留意截断提示，必要时分区导出。
- **新建包取材**　在导出窗口点击「导出来源」切换为「仅所选包标记」或「所选包 + 玩家自绘」，再选来源包和地区。新包独立命名。框选只取选区内的点。
- **编辑标记属性**　打开 CML → 工具 → 整理标签包，勾选本地文件包中的一个地区，再点「属性」。可从列表单选、多选或在地图上框选。支持拖动选色、输入 `#RRGGBB` 或 `R,G,B`、调整透明度、大小、旋转、锚点和缩放显示范围。单选可输入坐标或拖动定位。第三方注册包请先「另存新包」。
- **批量套用样式**　选好目标后点「吸取」，从同地区挑一条样本，勾选需要复制的属性。地图会预览第一条选中标记。点「预览保存」核对改动数量，再点「确认覆盖原文件」。取消确认可回到草稿，退出属性面板会放弃未保存修改。
- **管理包和地区**　在「整理」里选中本地文件包，点「管理」修改包名、作者、版本，或切到「地区」调整中英文名和地图归属。「新建地区」可以先建一个空地区。每次只保存当前页，未指定新版本时自动递增补丁号。
- **移动、复制和替换图标**　在「属性」的标记列表选择目标，再点「批量」。可移到或复制到同一包的另一个地区，冲突的标记 ID 自动加数字后缀。替换只处理选中且缺失的图标，目标图标须已安装并能确认来源。已有样式草稿请先保存或撤销。
- **区分三种重叠**　全图诊断的「重叠范围」列出地图共用的网格，点击跳到代表点。「疑似重复标记」列出同类、同坐标、同内容且缩放范围相交的 CML 标记，点击跳到标记位置。两者都只读。个人手绘与包标记的重影请单独检查。
- **手绘重影**　在「CML → 工具 → 检查手绘重影」对比个人笔记与已渲染的标签包标记。相距不超过 1.25 格、类型和内容相同且缩放区间相交时，每条手绘只列最近的一项。点击结果定位，A、B 分别跳转到手绘和包标记。来源依次为包 ID、地区 ID 和标记 ID，过长时点击翻页。可返回管理器临时关闭该地区核对。扫描排除共享笔记，编辑期间暂停。不会修改、保存或复制手绘。
- **核对重复点**　打开「管理」→「疑似重复」，逐对检查同一包内距离不超过 1.25 格、同类同内容且缩放区间相交的标记。点 A 或 B 查看位置。保留一方会先显示删除预览。「都保留」只跳过本轮提示。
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
python tools/check_release.py
python -m unittest discover -s tests -v

# 2. Lua 运行时测试（使用 lua5.1）
lua5.1 tests/test_runtime.lua
lua5.1 tests/test_p1a.lua
lua5.1 tests/test_p1b.lua
lua5.1 tests/test_p2.lua
lua5.1 tests/test_p3.lua
```

### 本地候选包

`python tools/check_release.py` 对照两个模组的文件清单，拦截遗漏、多余文件与链接。增加模块时同步审核清单。提交并验证后可用 `python tools/check_release.py --snapshot docs/rc-local` 在新的本地目录生成已提交的 `src/` 压缩包与 SHA-256 清单。该命令不执行安装、上传或发布。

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

`fullWithFp` 和 `fullDialog` 比较相同手绘数据带轮廓指纹及弹窗跳过指纹的扫描中位数。`overlap` 行只测注册、同步、拖动、重开、扫描和切包。该行编辑与密集选区指标的 0 表示未测。
