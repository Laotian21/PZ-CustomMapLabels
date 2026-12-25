-- Static regression checks for P3.26a-e routing and isolation contracts.
if CML_JAVA_FIXTURES then
    print("p326_icon_continuous_static: skipped under Kahlua file-less runner")
    return
end
local function read(path)
    local f = assert(io.open(path, "rb")); local s = f:read("*a"); f:close(); return s
end
local gestures = read("src/CustomMapLabels_Packs/42/media/lua/client/CML_CanvasGestures.lua")
local pack = read("src/CustomMapLabels_Packs/42/media/lua/client/CML_PackSession.lua")
assert(gestures:find('s%.tool=="icon" and s%.cursor'), "personal icon preview guard missing")
assert(gestures:find('kind="icon".-symbolId=sid') or gestures:find('kind="icon".-symbolId=s%.iconSymbolId'), "personal icon preview does not use selected symbol")
assert(pack:find("attachPackSession") or pack:find("Runtime"), "pack session must use shared runtime")
assert(not pack:find("unlockRegion"), "pack session must not spawn native draft symbols")

local runtime = read("src/CustomMapLabels_Packs/42/media/lua/client/CML_CanvasRuntime.lua")
local toolbar = read("src/CustomMapLabels_Packs/42/media/lua/client/CML_CanvasToolbar.lua")
assert(runtime:find("iconCatalogNonModal"), "personal icon catalog modal guard missing")
assert(runtime:find("not iconCatalogNonModal%(u%)"), "mapBusy does not exempt personal icon catalog")
assert(toolbar:find('"textTypes"') and toolbar:find('"manageTemplates"') and toolbar:find('"emptyTemplates"'),
    "text sub-toolbar Scheme 1/2 and pure templates hooks missing")

local styles = read("src/CustomMapLabels_Packs/42/media/lua/client/CML_CanvasStyles.lua")
assert(runtime:find("stylePickHit"), "map eyedropper hit route missing")
assert(runtime:find("finishStylePick"), "map eyedropper completion route missing")
assert(runtime:find("hitTestReadOnly"), "eyedropper must support visible locked items")
assert(styles:find("function Styles.startMapPick"), "style picker entry missing")
assert(styles:find('button%("MapPick"'), "style picker button missing")

local manager = read("src/CustomMapLabels_Packs/42/media/lua/client/CML_PackManager.lua")
local bootstrap = read("src/CustomMapLabels_Packs/42/media/lua/client/CML_Packs_Bootstrap.lua")
local managerUi = read("src/CustomMapLabels_Packs/42/media/lua/client/CML_PackManagerUI.lua")
assert(manager:find("isHistoricalDuplicateHidden"), "per-pack historical duplicate state getter missing")
assert(manager:find("setHistoricalDuplicateHidden"), "per-pack historical duplicate state setter missing")
assert(manager:find("hideHistoricalBySave"), "historical duplicate state must be per-save")
assert(bootstrap:find("collectHistoricalHidePackIds"), "disabled-pack historical hide loop missing")
assert(managerUi:find("onToggleHistoricalDuplicates"), "historical duplicate toggle UI missing")
assert(managerUi:find("onShowHistoricalDuplicates"), "historical duplicate list UI missing")

local theme = read("src/CustomMapLabels/42/media/lua/client/CML_Theme.lua")
local studio = read("src/CustomMapLabels/42/media/lua/client/CML_ThemeStudioUI.lua")
assert(theme:find("function Theme%.setStudioMapPreview"), "dedicated studio map preview API missing")
assert(theme:find("function Theme%.clearStudioMapPreview"), "studio map preview clear API missing")
assert(studio:find("Theme%.setStudioMapPreview") and studio:find("Theme%.clearStudioMapPreview"),
    "ThemeStudioUI must drive studio map preview lifecycle")
print("p326_icon_continuous_static: ok")
