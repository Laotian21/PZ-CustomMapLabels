-- P3.15c.5 isolated ThemeStore checks. Pure ASCII Lua source.
if package and package.path then package.path = "src/CustomMapLabels/42/media/lua/client/?.lua;" .. package.path end
local files = {}
local fault, readback, onInspect
local function storage()
    return {
        exists = function(_, p)
            if onInspect then onInspect(p) end
            if fault == "inspect" then error("disk error") end
            if fault == "unknown" then return nil end
            return files[p] ~= nil
        end,
        reader = function(_, p)
            if fault == "read" or not files[p] then return nil end
            if readback == p then readback=nil; return nil end
            local raw = files[p]
            local pos = 1
            return { readLine=function()
                if pos > #raw then return nil end
                local stop=raw:find("\n",pos,true) or #raw+1
                local line=raw:sub(pos,stop-1)
                pos=stop+1
                return line
            end, close=function() end }
        end,
        delete = function(_, p) files[p]=nil end,
        writer = function(_, p)
            if fault == "open" then return nil end
            files[p] = ""
            return {
                write=function(_, s)
                    if fault == "write" then fault=nil; error("write failed") end
                    if fault == "truncate" then fault=nil; s=s:sub(1,10) end
                    files[p]=s
                end,
                close=function()
                    if fault == "close" then fault=nil; return false end
                    if fault == "readback" then readback=p; fault=nil end
                end,
            }
        end,
    }
end
getModStorage = storage
local Json = require("CML_JsonCodec")
local Store = require("CML_ThemeStore")
local function ok(v,m) if not v then error(m) end end
local Locale = require("CML_Locale")
local lang
Translator={getLanguage=function() return {name=function() return lang end} end}
for _,v in ipairs({"CN","CH","ZH","cn"}) do lang=v;ok(Locale.isChinese(),"Chinese locale "..v) end
for _,v in ipairs({"EN","FR","JP","DE","KO","ES","RU",""}) do lang=v;ok(not Locale.isChinese(),"other locale "..v) end
for _,v in ipairs({"CN","cn","CH","ZH","EN",""}) do
    lang=v
    ok(Locale.allowsEnglishSubtitle()==(v:upper()=="CN"),"subtitle eligibility "..v)
end
Translator={getLanguage=function() error("translator offline") end}
ok(not Locale.allowsEnglishSubtitle(),"unknown subtitle locale fails closed")
ok(not Locale.isChinese(),"unknown locale fails closed")
Translator=nil
local p = Store.defaults()
ok(p.showBilingualSubtitle == false, "default subtitle off")
ok(p.matchPerspective == true and p.matchPerspectiveCategories.Town and p.matchPerspectiveCategories.Water, "perspective defaults on")
ok(Store.save(p) == true, "save prefs")
local loaded = Store.load()
ok(loaded.uiMode == "modern", "load prefs")
local dto = { basePreset = "obsidian", accent = "#F59E0B", panelOpacity = 0.94, radiusPanel = 10, useBgTexture = true, useNinePatch = true, density = "standard", fontProfile = "noto_sans", bigLabelStyle = "modern_halo", showBilingualSubtitle = true }
local raw, e = Store.encodeTheme(dto)
ok(raw and not e, "encode theme")
local decoded = Store.decodeTheme(raw)
ok(decoded and decoded.basePreset == "obsidian", "decode theme")
dto.matchPerspective=false
dto.matchPerspectiveCategories=Store.defaults().matchPerspectiveCategories
dto.matchPerspectiveCategories.Water=false
local perspectiveShare=assert(Store.decodeTheme(assert(Store.encodeTheme(dto))))
ok(perspectiveShare.matchPerspective==false and not perspectiveShare.matchPerspectiveCategories.Water,
    "perspective master and category override round trip")
ok(Store.saveTheme("community_one", dto) == true, "save custom")
ok(Store.saveTheme("obsidian", dto) == false, "reserved official id")
ok(Store.decodeTheme('{"format":"CML_THEME_V1","basePreset":"obsidian","panelOpacity":2}') == nil, "reject opacity")
ok(decoded.custom == nil and decoded.haloCategories == nil and Store.encodeTheme(decoded), "old share stays sparse and re-encodable")
local categories = Store.defaults().haloCategories
ok(categories.Town and not (categories.POI or categories.Building or categories.Street or categories.Forest or categories.Water), "Town only")
categories.POI = true
ok(not Store.defaults().haloCategories.POI, "defaults isolated")
dto.haloCategories = categories
dto.useBgTexture = false
dto.showBilingualSubtitle = false
local shared = assert(Store.decodeTheme(assert(Store.encodeTheme(dto))))
ok(shared.haloCategories.POI and shared.useBgTexture == false and shared.showBilingualSubtitle == false, "share preserves false")
for _, bad in ipairs({
    '{"format":"CML_THEME_V1","basePreset":"obsidian","custom":false}',
    '{"format":"CML_THEME_V1","basePreset":"obsidian","haloCategories":{"Town":true}}',
    '{"format":"CML_THEME_V1","basePreset":"obsidian","haloCategories":null}',
    '{"format":"CML_THEME_V1","basePreset":"obsidian","accent":"#fffffg"}',
    '{"format":"CML_THEME_V1","basePreset":"obsidian","radiusPanel":0.1}',
    '{"format":"CML_THEME_V1","basePreset":"classic_vanilla"}',
    '{"format":"CML_THEME_V1","basePreset":"obsidian","assets":[[[[[[[1]]]]]]]}',
    '{"format":"CML_THEME_V1","basePreset":"obsidian","basePreset":"stealth"}',
    raw .. string.rep(" ",8192),
}) do ok(Store.decodeTheme(bad) == nil, "reject malformed share") end
ok(not Store.validateTheme({basePreset="obsidian", panelOpacity=0/0}), "reject NaN")
ok(not Store.validateTheme({basePreset="obsidian", panelOpacity=math.huge}), "reject infinity")
ok(#Store.contrastWarnings(dto) == 0, "readable palette")
ok(Store.contrastWarnings({basePreset="obsidian", accent="#2A303D"})[1] == "UI_CML_ThemeWarn_LowAccentContrast", "accent against panel")
ok(Store.contrastWarnings({basePreset="atlas_light", panelOpacity=0})[1] == "UI_CML_ThemeWarn_LowPanelOpacity", "light panel over dark map")
ok(Store.contrastWarnings({basePreset="obsidian", panelOpacity=0, accent="#808080"})[2] == "UI_CML_ThemeWarn_LowAccentContrast", "mid-tone map can hide accent")
local sample={basePreset="obsidian",sourceProfiles=Store.defaults().sourceProfiles}
sample.sourceProfiles.mod.haloColor="#164E63"
ok(Store.contrastWarnings(sample)[1]=="UI_CML_ThemeWarn_LowLabelContrast","invisible mod outline")
sample.splitModAndVanilla=false
ok(#Store.contrastWarnings(sample)==0,"inactive mod track")
sample.splitModAndVanilla=true
sample.sourceProfiles.mod.followMapColor=true
ok(#Store.contrastWarnings(sample)==0,"map ink not known in advance")
sample.sourceProfiles.mod.followMapColor=false
sample.haloThicknessPreset="none"
ok(#Store.contrastWarnings(sample)==0,"no outline")
sample.haloThicknessPreset="thin"
sample.bigLabelStyle="vanilla_print"
ok(#Store.contrastWarnings(sample)==0,"native lettering")
sample.bigLabelStyle="follow"
sample.sourceProfiles.mod.textColor="#EEEEEE"
sample.sourceProfiles.mod.haloColor="#FFFFFF"
ok(#Store.contrastWarnings(sample)==0,"renderer uses a dark edge for light ink")

local old = assert(Store.decodeTheme('{"format":"CML_THEME_V1","basePreset":"obsidian"}'))
ok(old.splitModAndVanilla and old.haloThicknessPreset=="standard" and old.sourceProfiles.mod.textColor=="#164E63", "V1 defaults")
ok(old.showBilingualSubtitle == false and old.matchPerspective and old.matchPerspectiveCategories.Water, "legacy share defaults")
ok(old.sourceProfiles.vanilla.followMapColor and not old.sourceProfiles.mod.followMapColor and old.sourceProfiles.mod.haloAlpha==nil, "RGB-only defaults")
old.sourceProfiles.mod.textColor="#01abEF"
old.sourceProfiles.vanilla.followMapColor=false
old.splitModAndVanilla=false
old.haloThicknessPreset="none"
local updated = assert(Store.decodeTheme(assert(Store.encodeTheme(old))))
ok(not updated.splitModAndVanilla and updated.haloThicknessPreset=="none" and not updated.sourceProfiles.vanilla.followMapColor and updated.sourceProfiles.mod.textColor=="#01abEF", "style round trip")
ok(Store.defaults().sourceProfiles.mod.textColor=="#164E63" and dto.sourceProfiles==nil, "no mutation during encode or decode")
for _, change in ipairs({
    function(v) v.sourceProfiles.extra={} end,
    function(v) v.sourceProfiles.mod=nil end,
    function(v) v.sourceProfiles.vanilla.textColor={r=1} end,
    function(v) v.sourceProfiles.mod.haloAlpha=.94 end,
    function(v) v.sourceProfiles.mod.haloColor="#FF00FF00" end,
    function(v) v.sourceProfiles.mod.followMapColor=1 end,
    function(v) v.splitModAndVanilla=0 end,
    function(v) v.haloThicknessPreset="huge" end,
    function(v) v.sourceProfiles=Json.null end,
}) do
    local bad=Store.defaults()
    change(bad)
    ok(not Store.save(bad), "invalid style in prefs")
    local share={format=Store.FORMAT,basePreset="obsidian",sourceProfiles=bad.sourceProfiles,splitModAndVanilla=bad.splitModAndVanilla,haloThicknessPreset=bad.haloThicknessPreset}
    ok(not Store.decodeTheme(assert(Json.encode(share))), "invalid style in share")
end
local prefA,prefB=Store.PREFS_PATH..".a",Store.PREFS_PATH..".b"
p.sourceProfiles,p.splitModAndVanilla,p.haloThicknessPreset=old.sourceProfiles,false,"bold"
ok(Store.save(p) and files[prefA] and files[prefB], "rotate prefs")
local second=Store.load()
ok(second.sourceProfiles.mod.textColor=="#01abEF" and not second.splitModAndVanilla and second.haloThicknessPreset=="bold", "persist styles")
local good=files[prefB]
for _, broken in ipairs({"", "{", string.rep("x",8193), good.."\nextra", good:gsub('"bold"','"invalid"'), (good:gsub('"generation":2','"generation":0'))}) do
    files[prefB]=broken
    ok(Store.load().haloThicknessPreset=="standard", "recover older prefs")
end
files[prefB]=good
for _, mode in ipairs({"close","truncate","readback","write"}) do
    fault=mode
    ok(not Store.save(Store.defaults()) and Store.load().haloThicknessPreset=="bold", "keep last prefs "..mode)
end
files[prefA],files[prefB]="{","{"
local _,badPrefs=Store.load()
ok(badPrefs and not Store.save(p) and files[prefA]=="{" and files[prefB]=="{", "protect two damaged snapshots")
files[prefA],files[prefB]=nil,nil
files[Store.PREFS_PATH] = '{"uiMode":"classic","modernTheme":"stealth","density":"compact","bigLabelStyle":"follow","onboarded":true}'
local sparse=Store.load()
ok(sparse.uiMode=="classic" and sparse.modernTheme=="stealth" and sparse.onboarded and sparse.density=="compact"
    and sparse.showBilingualSubtitle==false and sparse.matchPerspective==true, "absent subtitle does not reset old choices")
files[Store.PREFS_PATH] = '{"uiMode":"modern","modernTheme":"stealth","density":"compact","bigLabelStyle":"follow","onboarded":true,"showBilingualSubtitle":true}'
ok(Store.load().showBilingualSubtitle==true,"explicit legacy opt-in kept")
files[Store.PREFS_PATH] = '{"uiMode":"classic","modernTheme":"old_custom","density":"compact","bigLabelStyle":"follow","onboarded":true,"showBilingualSubtitle":false}'
local legacyPrefs=files[Store.PREFS_PATH]
local migrated = Store.load()
ok(not files[prefA] and migrated.sourceProfiles.mod.haloColor=="#FDF4D7", "read-only preference migration")
ok(Store.save(migrated) and files[Store.PREFS_PATH]==legacyPrefs and files[prefA], "preserve legacy preferences")
local migratedRaw=files[prefA]
files[prefA]="{"
local _,brokenMigration=Store.load()
ok(brokenMigration and not Store.save(migrated) and files[prefA]=="{", "do not promote stale legacy over damaged snapshots")
files[prefA]=migratedRaw
ok(migrated.modernTheme == "obsidian" and migrated.custom == false and migrated.haloCategories.Town, "old preferences migrated")
ok(migrated.onboarded and migrated.density == "compact" and not migrated.showBilingualSubtitle, "old choices preserved")
p.custom, p.haloCategories, p.onboarded = dto, categories, true
ok(Store.save(p) and Store.load().custom.haloCategories.POI, "embedded theme persists")
p.modernTheme = "stealth"
ok(not Store.save(p), "mismatched base")
p.modernTheme, p.custom = "personal_1", false
ok(not Store.save(p), "never persist slot as base")
local missing, reason = Store.existsTheme("personal_1")
ok(missing == false and reason == nil, "missing slot")
for _, id in ipairs({"../slot", "OBSIDIAN", "", string.rep("a",65)}) do
    ok(not Store.saveTheme(id,dto) and Store.loadTheme(id) == nil and Store.existsTheme(id) == nil, "invalid id")
end
local path=Store.THEME_DIR.."personal_1.json"
local slotA,slotB=path..".a",path..".b"
for _,mode in ipairs({"truncate","close","readback"}) do
    fault=mode
    ok(not Store.saveTheme("personal_1",dto,false) and Store.snapshotTheme("personal_1")==false, "failed first save "..mode)
end
files[path]=raw
local legacy=Store.snapshotTheme("personal_1")
ok(legacy==raw and Store.loadTheme("personal_1").sourceProfiles and not files[slotA], "read legacy without writes")
files[path]=assert(Store.encodeTheme(old))
ok(not Store.saveTheme("personal_1",dto,legacy), "legacy slot changed")
files[path]=raw
ok(Store.saveTheme("personal_1",old,legacy) and files[path]==raw and files[slotA], "migrate legacy slot")
local first=Store.snapshotTheme("personal_1")
ok(Store.saveTheme("personal_1",dto,first) and files[slotB] and Store.existsTheme("personal_1"), "slot rotated")
ok(not Store.saveTheme("personal_1",old,first), "reject previous generation")
local last=files[slotB]
local raced=last:gsub('"generation":2','"generation":3')
local calls=0
onInspect=function(path)
    if path==slotA then
        calls=calls+1
        if calls==2 then files[slotA]=raced end
    end
end
ok(not Store.saveTheme("personal_1",old,last) and files[slotA]==raced, "new peer appeared during save")
onInspect=nil
files[slotA]=first
files[slotB]=last:gsub('"generation":2','"generation":1')
ok(not Store.saveTheme("personal_1",dto) and not Store.loadTheme("personal_1"), "ambiguous generation")
files[slotB]="{"
ok(Store.loadTheme("personal_1").sourceProfiles.mod.textColor==old.sourceProfiles.mod.textColor, "older slot fallback")
files[slotB]=last
files[Store.THEME_DIR.."broken.json.a"]="{"
ok(Store.snapshotTheme("broken")==nil and Store.existsTheme("broken")==nil and not Store.saveTheme("broken",dto,false), "damaged slot is not empty")
ok(not Store.saveTheme("personal_1",{basePreset="stealth"},false),"new slot appears before write")
ok(not Store.saveTheme("personal_1",{basePreset="stealth"},"stale"),"changed slot blocks overwrite")
for _, mode in ipairs({"inspect","unknown","read","open","write","close","truncate","readback"}) do
    fault = mode
    if mode == "inspect" or mode == "unknown" then
        local exists, why = Store.existsTheme("personal_1")
        ok(exists == nil and why, "unknown slot must not be treated as empty")
    end
    ok(not Store.saveTheme("personal_1",{basePreset="stealth"}), "failed overwrite " .. mode)
    fault = nil
    ok(Store.loadTheme("personal_1").accent == dto.accent, "preserve previous slot " .. mode)
end

local Theme = require("CML_Theme")
local Options = require("CML_Options")
do
    local a,b,legacy=files[prefA],files[prefB],files[Store.PREFS_PATH]
    files[prefA],files[prefB]=nil,nil
    files[Store.PREFS_PATH]='{"uiMode":"classic","modernTheme":"atlas_light","density":"standard","bigLabelStyle":"vanilla_print","onboarded":true}'
    fault="read"
    Options.loadTheme()
    ok(not Options.applyPreferences({density="compact"}) and not files[prefA],"unreadable preferences stay untouched")
    fault=nil
    ok(Options.applyPreferences({density="compact"}),"retry partial change")
    local saved=Store.load()
    ok(saved.uiMode=="classic" and saved.modernTheme=="atlas_light" and saved.bigLabelStyle=="vanilla_print"
        and saved.onboarded and saved.density=="compact","first read failure must not replace legacy choices with defaults")
    files[prefA],files[prefB],files[Store.PREFS_PATH]=a,b,legacy
    Options.themeLoaded=nil
    fault="read"
end
local function multiple()
    local box = {values={}}
    function box:addTickBox(_,v) self.values[#self.values+1]=v end
    function box:getValue(i) return self.values[i] end
    function box:setValue(i,v) self.values[i]=v end
    return box
end
local panel = {}
function panel:addTitle() end
function panel:addSeparator() end
function panel:addButton() return {} end
function panel:addSlider() return {} end
function panel:addMultipleTickBox() return multiple() end
function panel:addComboBox()
    local c = {count=0}
    function c:addItem(_,selected) self.count=self.count+1; if selected then self.value=self.count end end
    function c:setValue(v) self.value=v end
    return c
end
function panel:addTickBox(_,_,value) return {value=value,setValue=function(self,v) self.value=v end} end
PZAPI = {ModOptions={create=function() return panel end}}
Options.init()
fault=nil
local beforeA,beforeB=files[prefA],files[prefB]
ok(not panel:apply() and files[prefA]==beforeA and files[prefB]==beforeB,"discard options assembled before recovery")
ok(Theme.getPreferences().custom.accent==dto.accent and Theme.getPreferences().onboarded,"recover committed preferences")
ok(not Options.controls.showBilingualSubtitle,"unavailable locale cannot change the preference")
local halo = Options.controls.haloCategories
ok(Options.get("haloCategories").POI and halo:getValue(2) and not halo:getValue(3), "restore halo controls")
halo:setValue(2,false)
ok(panel:apply() and not Store.load().haloCategories.POI and Options.isCategoryEnabled("POI"), "independent filters")
ok(Store.load().custom.accent == dto.accent and Store.load().onboarded, "keep custom and onboarding")
fault = "truncate"
Options.controls.modernTheme:setValue(4)
ok(not panel:apply(), "report failed panel save")
ok(Theme.getPreferences().custom.accent == dto.accent and Store.load().custom.accent == dto.accent, "restore disk and runtime")
ok(Options.controls.modernTheme.value == 1, "restore combo")
Options.controls.modernTheme:setValue(4)
ok(panel:apply() and Store.load().custom == false and Store.load().modernTheme == "stealth", "explicit new base clears custom")

-- Community references may outlive the provider. Storage and sharing must
-- never expand one into an asset descriptor, a path or an executable field.
local function communityStorage()
    local Registry=require("CML_ThemeRegistry")
    local originalList,originalReader=getActivatedMods,getModFileReader
    local active,version,reads={},1,0
    getActivatedMods=function() return active end
    getModFileReader=function(id,name)
        reads=reads+1
        assert(id=="Author" and name=="media/cml/themes.json")
        local text=assert(Json.encode({format="CML_THEMES_V1",presets=Json.array({
            {id="author.skin",version=version,basePreset="obsidian",nameKey="UI_CML_Theme_author_skin",
                colors={accent="#2A303D"},assets={emblemBadge={path="media/ui/author/badge.png",width=32,height=32}}}
        })}))
        return {readLine=function() local line=text;text=nil;return line end,close=function() end}
    end
    local legacyCode='{"format":"CML_THEME_V1","basePreset":"obsidian"}'
    local official=assert(Store.decodeTheme(legacyCode))
    ok(official.community==nil and not assert(Store.encodeTheme(official)):find("community",1,true),"legacy without reference")
    local ref={id="author.skin",version=1}
    local custom={basePreset="obsidian",community=ref,showBilingualSubtitle=true,matchPerspective=false,
        matchPerspectiveCategories=Store.defaults().matchPerspectiveCategories}
    custom.matchPerspectiveCategories.Water=false
    local code=assert(Store.encodeTheme(custom))
    local copy=assert(Store.decodeTheme(code))
    ok(copy.community.id==ref.id and copy.community.version==1 and copy.showBilingualSubtitle
        and not copy.matchPerspective and not copy.matchPerspectiveCategories.Water,"community share and display overrides")
    copy.community.version=4
    ok(ref.version==1 and Store.decodeTheme(code).community.version==1,"detached reference")
    local prefs=Store.defaults()
    prefs.custom=custom
    prefs.showBilingualSubtitle=true
    prefs.matchPerspective=false
    prefs.matchPerspectiveCategories.Water=false
    local id="personal_3"
    ok(Store.saveTheme(id,official,false),"seed official snapshot")
    local prior=Store.snapshotTheme(id)
    ok(Store.saveTheme(id,custom,prior) and Store.save(prefs),"persist without provider")
    local saved=Store.snapshotTheme(id)
    ok(saved~=prior and not Store.saveTheme(id,official,prior),"stale confirmation cannot overwrite community")
    ok(reads==0,"persistence does not discover packs")
    local function check(reason)
        local stored,err=Store.load()
        ok(not err and stored.modernTheme=="obsidian" and stored.custom.community.id==ref.id
            and stored.showBilingualSubtitle and not stored.matchPerspective and not stored.matchPerspectiveCategories.Water,
            "latest preferences survive "..reason)
        local theme=assert(Store.loadTheme(id))
        local effective,state=Registry.resolve(theme.community,theme.basePreset)
        ok(state==reason and effective.id==(reason=="ok" and ref.id or "obsidian"),"effective preset "..reason)
        ok(Store.encodeTheme(theme)==code and Store.encodeTheme(stored.custom)==code,"stable share "..reason)
        ok(Store.snapshotTheme(id)==saved and not saved:find("media/ui/",1,true),"slot unchanged "..reason)
        ok((#Store.contrastWarnings(theme)>0)==(reason=="ok"),"contrast uses effective palette "..reason)
    end
    check("missing")
    local a,b=files[prefA],files[prefB]
    active={"Author"}
    assert(Registry.refresh())
    check("ok")
    active={}
    assert(Registry.refresh())
    check("missing")
    active={"Author"}
    version=2
    assert(Registry.refresh())
    check("version")
    version=1
    assert(Registry.refresh())
    check("ok")
    ok(files[prefA]==a and files[prefB]==b,"provider changes never rewrite preferences")
    for _,bad in ipairs({false,Json.null,Json.array(),{}, {id="author.skin"}, {version=1},
        {id="author.skin",version=1,path="media/ui/author/badge.png"}, {id="author.skin",version=1,script="x"},
        {id="author.skin",version=1,assets={}}, {id="author.skin",version="1"}, {id="author.skin",version=-1},
        {id="author.skin",version=0.1},{id="../author.skin",version=1},{id="obsidian",version=1}}) do
        local invalid={basePreset="obsidian",community=bad}
        prefs.custom=invalid
        ok(not Store.saveTheme(id,invalid,saved) and not Store.save(prefs) and not Store.encodeTheme(invalid),
            "unsafe reference cannot be saved")
        invalid.format=Store.FORMAT
        ok(not Store.decodeTheme(assert(Json.encode(invalid))),"unsafe reference cannot be imported")
    end
    ok(not Store.decodeTheme('{"format":"CML_THEME_V1","basePreset":"obsidian","community":{"id":"author.skin","version":1,"version":2}}'),
        "reject duplicate community keys")
    ok(not Store.encodeTheme({basePreset="author.skin",community=ref}),"community ID is never an official fallback")
    prefs.custom=custom
    prefs.community=ref
    ok(not Store.save(prefs),"reference allowed only in custom")
    ok(files[prefA]==a and files[prefB]==b and Store.snapshotTheme(id)==saved,"invalid input leaves disk unchanged")
    local slot=Store.THEME_DIR..id..".json.b"
    local broken=assert(Json.decode(saved))
    broken.payload.community.resource="unsafe"
    files[slot]=assert(Json.encode(broken))
    ok(Store.snapshotTheme(id)==prior and Store.loadTheme(id).community==nil,"invalid reference falls back to valid generation")
    files[slot]=saved
    active={}
    assert(Registry.refresh())
    getActivatedMods,getModFileReader=originalList,originalReader
end
communityStorage()
print("test_p315_store: all assertions passed")
