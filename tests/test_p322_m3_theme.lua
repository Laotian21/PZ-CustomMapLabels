if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;"..package.path end
local Theme=require("CML_Theme")
local Store=require("CML_ThemeStore")
local Json=require("CML_JsonCodec")

local files={}
local storage={}
function storage:exists(path) return files[path]~=nil end
function storage:reader(path)
    local raw=files[path]
    return {readLine=function() local line=raw;raw=nil;return line end,close=function() end}
end
function storage:writer(path) return {write=function(_,raw) files[path]=raw end,close=function() end} end
function getModStorage() return storage end

local defaults=Store.load()
assert(defaults.unifiedFont=="native" and defaults.mapShadow==false)
for _,key in ipairs(Theme.data.fontSources) do assert(defaults[key]=="follow") end

local legacy=Store.defaults()
legacy.unifiedFont,legacy.notesFont,legacy.packFont,legacy.mapShadow=nil,nil,nil,nil
legacy.uiFont,legacy.mapFont,legacy.canvasFont="ink","rice","reed"
legacy.modernNotes,legacy.modernPackText=true,true
local oldPrefs=assert(Json.encode(legacy))
files[Store.PREFS_PATH]=oldPrefs
for i=1,2 do
    if i==2 then
        files[Store.PREFS_PATH..".a"]=assert(Json.encode({format=Store.PREFS_FORMAT,generation=1,payload=legacy}))
    end
    local migrated,err=Store.load()
    assert(not err and migrated.unifiedFont=="native" and migrated.uiFont=="ink")
    assert(migrated.mapFont=="rice" and migrated.notesFont=="rice" and migrated.packFont=="rice")
    assert(migrated.canvasFont=="reed" and migrated.mapShadow==false)
    assert(Theme.setPreferences(migrated))
    assert(Theme.getUIFont()=="ink" and Theme.getCanvasFont()=="reed")
    assert(Theme.getMapFont()=="rice" and Theme.getNotesFont()=="rice" and Theme.getPackFont()=="rice")
end
assert(Theme.resolveFont({mapFont="rice"},"notesFont")=="rice")
assert(Theme.resolveFont({mapFont="rice"},"packFont")=="rice")
assert(Theme.setPreferences({unifiedFont="slate"}) and Theme.getNotesFont()=="rice")
assert(Theme.setPreferences({mapFont="ink"}) and Theme.getNotesFont()=="rice" and Theme.getPackFont()=="rice")
assert(Theme.setPreferences({uiFont="follow",mapFont="reed",notesFont="native",packFont="follow",canvasFont="follow"}))
assert(Theme.getUIFont()=="slate" and Theme.getMapFont()=="reed")
assert(Theme.getNotesFont()=="native" and Theme.getPackFont()=="slate" and Theme.getCanvasFont()=="slate")
assert(Theme.preview({unifiedFont="ink",mapFont="ink",packFont="ink",canvasFont="ink"}))
assert(Theme.getUIFont()=="ink" and Theme.getPackFont()=="slate" and Theme.getMapFont()=="reed" and Theme.getCanvasFont()=="slate")
assert(Theme.getBigLabelDisplayFont()=="reed" and not Theme.hasStudioMapPreview())
assert(Theme.preview(nil) and Theme.getUIFont()=="slate")
assert(Theme.setStudioMapPreview({mapFont="ink",bigLabelStyle="modern_halo",haloThicknessPreset="bold"}))
assert(Theme.hasStudioMapPreview() and Theme.getBigLabelDisplayFont()=="ink" and Theme.getBigLabelDisplayStyle().id=="modern_halo")
assert(Theme.getMapFont()=="reed" and Theme.getCanvasFont()=="slate" and Theme.getPackFont()=="slate")
assert(Theme.clearStudioMapPreview() and not Theme.hasStudioMapPreview() and Theme.getBigLabelDisplayFont()=="reed")
assert(Theme.setPreferences({uiMode="classic",bigLabelStyle="modern_clean",mapShadow=true}))
for _,key in ipairs(Theme.data.fontSources) do assert(Theme.resolveFont(Theme.getPreferences(),key)=="native") end
assert(Theme.getBigLabelStyle().id=="vanilla_print" and Theme.getBigLabelStyle().mapShadow==false)
assert(Theme.getBigLabelDisplayStyle().id=="vanilla_print")
assert(Theme.setPreferences({uiMode="modern",haloThicknessPreset="bold"}))
local clean=Theme.getBigLabelStyle()
assert(clean.id=="modern_clean" and clean.mapShadow and clean.haloThicknessPx==0 and clean.haloThicknessPreset=="none")
local outline=Theme.resolveBigLabelStyle({bigLabelStyle="modern_halo",haloThicknessPreset="thin",mapShadow=true})
assert(outline.id=="modern_halo" and outline.haloThicknessPreset=="thin" and outline.mapShadow)
assert(Theme.resolveBigLabelStyle({bigLabelStyle="follow",mapShadow="true"}).mapShadow==false)
assert(Theme.resolveBigLabelStyle({bigLabelStyle="vanilla_print",mapShadow=true}).mapShadow==false)
assert(Store.save(Theme.getPreferences()) and files[Store.PREFS_PATH]==oldPrefs)
local current=Store.load()
assert(current.unifiedFont=="slate" and current.uiFont=="follow" and current.canvasFont=="follow")
assert(current.notesFont=="native" and current.packFont=="follow" and current.bigLabelStyle=="modern_clean" and current.mapShadow)

local oldTheme={format=Store.FORMAT,basePreset="obsidian",fontProfile="wenkai",uiFont="ink",mapFont="rice",canvasFont="reed"}
local raw=assert(Json.encode(oldTheme))
files[Store.THEME_DIR.."legacy.json"]=raw
local migrated=assert(Store.loadTheme("legacy"))
assert(migrated.notesFont=="rice" and migrated.packFont=="rice" and migrated.fontProfile=="wenkai")
assert(Store.saveTheme("legacy",migrated,raw) and files[Store.THEME_DIR.."legacy.json"]==raw)
local legacySlot=Theme.copy(legacy)
for _,key in ipairs({"uiMode","modernTheme","custom","onboarded"}) do legacySlot[key]=nil end
legacySlot.basePreset="obsidian"
files[Store.THEME_DIR.."old_slot.json.a"]=assert(Json.encode({format=Store.SLOT_FORMAT,generation=7,payload=legacySlot}))
assert(Store.loadTheme("old_slot").packFont=="rice")

local dto={basePreset="obsidian",unifiedFont="ink",notesFont="rice",packFont="native",bigLabelStyle="modern_clean",mapShadow=true}
local code=assert(Store.encodeTheme(dto))
local exact=string.rep(" ",8192-#code)..code
assert(Store.decodeTheme(exact) and not Store.decodeTheme(" "..exact))
local decoded=assert(Store.decodeTheme(code))
assert(decoded.uiFont=="follow" and decoded.mapFont=="follow" and decoded.canvasFont=="follow")
assert(decoded.notesFont=="rice" and decoded.packFont=="native" and decoded.mapShadow and decoded.bigLabelStyle=="modern_clean")
assert(Store.saveTheme("new",decoded,false))
assert(Store.encodeTheme(assert(Store.loadTheme("new")))==code)
for _,patch in ipairs({{unifiedFont="follow"},{notesFont="bad"},{packFont=true},{mapShadow="false"},{bigLabelStyle="other"}}) do
    local invalid={basePreset="obsidian"}
    for k,v in pairs(patch) do invalid[k]=v end
    assert(not Store.encodeTheme(invalid) and not Theme.setPreferences(patch) and not Theme.preview(patch))
    local badPrefs=Theme.getPreferences();badPrefs.custom=invalid
    assert(not Store.save(badPrefs) and not Theme.setPreferences({custom=invalid}))
end
print("P3.22 theme preferences, font inheritance, styles and storage passed")
