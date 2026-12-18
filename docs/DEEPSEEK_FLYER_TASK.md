# 交给 DeepSeek 的任务：B42 传单与商铺地标候选核对

请在本地编写并运行一个离线 Python 工具，核对 Project Zomboid B42 原版传单、统一中文汉化传单和游戏地图中的商业地点。先输出可复核的候选清单，不直接制作发布包。可用视觉模型时只看缺失、冲突、歧义图片和指定样例。没有看过的图片标为 `not_viewed`，不能把文本关联冒充图像识别。

## 输入和工作范围

- 游戏根目录 G 为 `D:/SteamLibrary/steamapps/common/ProjectZomboid/media`。
- 汉化根目录 H 为 `D:/SteamLibrary/steamapps/workshop/content/108600/3556544454/mods/B42Trans_CN_As1/42.0/media`。
- 仓库 R 为 `D:/github/PZ-CustomMapLabels`。只读 `utils/pz_businesses.json` 和 `docs/B42_POI_RESEARCH.md`。在仓库外新建独立工作目录保存脚本与结果。
- 无本机文件访问时先交付可本地运行的脚本、依赖说明和人工核验清单，明确哪些步骤未运行。不上传图包，不复制原图或传单全文到交付文件，不修改游戏、模组、存档或仓库。公共发布前由维护者核对汉化内容使用许可。

## 操作步骤

1. **建立传单索引**。枚举 H 下 `textures/printMedia/FlyerPics/*.png`。解析 G 下 `lua/shared/Translate/EN/Print_Media.json`，从 `Print_Media_<ID>_info` 的 `texture` 路径提取 PNG 名并归一化路径分隔符和大小写。保留一对多映射和孤立文件。文件名不一定等于 ID，例如 `SpiffosDixie.png` 对应 `SpiffosHiringDixie`。
2. **提取名称**。按同一 ID 查 G 的 EN、CN 和 H 的 CN 目录中的 `Print_Media_<ID>_title`。把 `Print_Text.json` 正文仅作辅助证据。本机 H 的此文件有尾逗号，严格 JSON 读取会报错。记录文件及位置，必要时用仅在内存中处理字符串以外尾逗号的解析器，禁止改原件或静默丢行。
3. **核对图面**。先看 `RustyRifle.png`。其余优先看标题冲突、招工活动、同品牌分店、没有关联的图片。区分品牌名、地点名、活动名、广告语和地址。店名不明填 null，不用自行翻译补成“已有中文名”。住宅、活动或广告未明确商户的标为非商铺或待定。记录图面文字与标题冲突、采用建议及理由。
4. **取得空间证据**。静态解析 G 下 `lua/shared/PrintMedia/PrintMediaDefinitions.lua` 的 `MiscDetails`，按 ID 忽略大小写匹配，保留全部矩形。再读 `maps/Muldraugh, KY/regions.lua` 的 `BuildingName`，以 `IGUI_<标识>Key` 和 `IGUI_<标识>` 在本体中英文 `IG_UI.json` 对照。禁止执行输入 Lua。传单排版 x/y、门牌数字和地图展示范围中心均不能当店址。
5. **核验分店**。用 `maps/Muldraugh, KY/worldmap.xml` 建筑多边形、`building`、`RoomTone` 与 R 的旧坐标交叉核对。此 XML 的世界点为 `cell × 300 + 局部坐标`，保留边界、内环和跨单元歧义。同一品牌多店逐条保留，禁止按标题去重。缺乏建筑级证据时只给候选框，精确点填 null。建筑内标签点和出入口分开。旧点冲突只报告，不覆盖。
6. **输出复核队列**。名称和位置分开评级。优先列出图片孤立、译名冲突、多店歧义、旧点落在建筑外、只有广告框、无法解析的数据。每条记录须可追溯到文件、键名或行号。

## 交付和验收

- `extract_flyers.py`、运行说明、测试和 `report.md`。报告记录输入版本或哈希、总数、匹配数、人工看图数、坐标证据分布和失败原因。对不同版本的差异据实报告，不硬编码结果。
- `flyers.jsonl` 每张图一行，至少包含 `filename, media_ids, title_en, title_cn_game, title_cn_mod, visual_status, sign_cn, entity_type, suggested_name_cn, aliases, name_status, evidence, issues`。
- `locations.jsonl` 每个候选分店一行，至少包含 `location_id, media_ids, building_id, category, bounds, z, old_points, label_anchor, entrance, position_status, evidence, issues`。另交 `review.csv`，按问题列出待复核项。
- 本机样本基准为 135 张图，按上述英文纹理引用匹配到 133 张，另有 `house915.png`、`rosewoodfd2.png` 待核。匹配组中 3 个中译标题字符串有差异。统计的是图片和 ID，不能解释成 133 家店。
- `RustyRifle` 必须核对 The Rusty Rifle／宝枪未老酒吧，并标注正文异名「锈步枪」。旧点 (10747,10562) 在传单框内、命名区及对应酒吧轮廓外。命名区中心 (10764,10552) 是建筑内候选，入口未知。`HitVids` 必须保留两处命名区。`WestMapleCountryClub` 必须保留两块传单矩形。每项都需由输入复算。
