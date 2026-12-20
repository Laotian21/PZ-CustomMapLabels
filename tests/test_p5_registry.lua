if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;"..package.path end
local Json=require("CML_JsonCodec")
local Data=require("CML_ThemeData")
local active,files,opens,closes={}, {},0,0
function getActivatedMods() return active end
function getModFileReader(id,path)
    assert(path=="media/cml/themes.json")
    local raw=files[id]
    if not raw then return nil end
    opens=opens+1
    local pos=1
    return {readLine=function()
        if raw=="throw" then error("read fault") end
        if pos>#raw then return nil end
        local stop=raw:find("\n",pos,true) or #raw+1
        local value=raw:sub(pos,stop-1)
        pos=stop+1
        return value
    end,close=function() closes=closes+1;return raw~="close" end}
end
local R=require("CML_ThemeRegistry")
assert(R.revision()==0 and opens==0 and #R.listPresets()==0)
local function def(id)
    local owner=id:match("^([^.]+)")
    return {id=id,version=1,basePreset="obsidian",nameKey="UI_CML_Theme_author_skin",
        colors={accent="#123456"},panelOpacity=.8,density="compact",
        assets={emblemBadge={path="media/ui/"..owner.."/badge.png",width=32,height=32}}}
end
local function manifest(...)
    return assert(Json.encode({format="CML_THEMES_V1",presets=Json.array({...})}))
end
local ref={id="author.skin",version=1}
local function status(reason)
    local p,s=R.resolve(ref,"obsidian")
    assert(s==reason,"expected "..reason.." got "..tostring(s))
    assert(p.id==(reason=="ok" and ref.id or "obsidian"))
    return p
end
assert(R.validateReference(ref))
for _,bad in ipairs({false,Json.null,Json.array(),{id="obsidian",version=1},
    {id="cml.foo",version=1},{id="../author.skin",version=1},{id="author.skin",version=1.1},
    {id="author.skin",version=1,path="x"},{id="author.skin",version=1,code=function() end},
    {id="author.skin",version=math.huge},{id="author.skin",version=0/0}}) do
    assert(not R.validateReference(bad))
    local _,s=R.resolve(bad,"obsidian")
    assert(s=="invalid")
end
local d=def("zeta.dark")
assert(R.registerPreset(d))
assert(not R.registerPreset(d))
d.colors.accent="#000000"
local list=R.listPresets()
assert(list[1].colors.accent=="#123456")
list[1].assets.emblemBadge.path="changed"
assert(R.listPresets()[1].assets.emblemBadge.path=="media/ui/zeta/badge.png")
for _,path in ipairs({"media/ui/author/../a.png","media/ui/author//a.png","media/ui/author/a//b.png",
    "C:/a.png","https://x/a.png","media/ui/author/a.lua","media/ui/other/x.png","media/ui/author/a\\b.png",
    "media/ui/author/a.png:stream","media/ui/author/.png","media/ui/author/%2e.png","media/ui/author/a/./b.png"}) do
    local bad=def("author.skin")
    bad.assets.emblemBadge.path=path
    assert(not R.registerPreset(bad),path)
end
for _,mutate in ipairs({
    function(t) t.colors.accent="#xyz123" end,function(t) t.colors.unknown="#112233" end,
    function(t) t.basePreset="classic_vanilla" end,function(t) t.assets.emblemBadge.width=257 end,
    function(t) t.assets.emblemBadge.height=0 end,function(t) t.assets.watermark=Json.null end,
    function(t) t.assets.ninePatchFrame={path="media/ui/author/a_b42_9patch.png",width=128,height=129} end,
    function(t) t.assets.emblemBadge.bytes="data" end,function(t) t.panelOpacity=0/0 end,
    function(t) t.panelOpacity=1.01 end,function(t) t.assets.script="x" end,
    function(t) t.nameKey=function() end end,function(t) t.color=t end,
    function(t) t.density="giant" end,function(t) t.assets=Json.array() end
}) do
    local bad=def("author.skin")
    mutate(bad)
    assert(not R.registerPreset(bad))
end
status("missing")
local id="\\Author"
active={size=function() return 2 end,get=function(_,index) return index==0 and id or "Other" end}
local good=def("author.skin")
good.assets.ninePatchFrame={path="media/ui/author/a_b42_9patch.png",width=129,height=129}
files[id]="\n"..manifest(good,def("author.alpha"))
local ok,issues=R.refresh()
assert(ok and #issues==0 and opens==1 and closes==1)
local p=status("ok")
assert(p.assetMeta.emblemBadge.width==32 and p.assets.emblemBadge=="media/ui/author/badge.png")
assert(p.colors.accent.hex=="#123456" and p.panelOpacity==.8 and p.density=="compact")
p.colors.content1.r=-1
p.assetMeta.emblemBadge.width=900
assert(Data.presets.obsidian.colors.content1.r>=0 and status("ok").assetMeta.emblemBadge.width==32)
list=R.listPresets()
assert(#list==3 and list[1].id=="author.alpha" and list[2].id==ref.id and list[3].id=="zeta.dark")
local _,s=R.resolve(ref,"stealth")
assert(s=="base")
ref.version=2
status("version")
ref.version=1
active={}
assert(R.refresh())
status("missing")
assert(#R.listPresets()==1 and R.validateReference(ref))
active={id}
assert(R.refresh())
status("ok")
files.Author,files[id]=files[id],nil
assert(R.refresh())
status("ok")
files[id],files.Author=files.Author,nil
active=nil
assert(not R.refresh())
status("ok")
active={id}
local big={}
for i=1,3 do
    big[i]=def("author.big"..i)
    big[i].assets.panelBackdropSprite={path="media/ui/author/s.png",width=1024,height=1024}
end
for _,raw in ipairs({"throw","close","bad",string.rep("a",32769),string.rep("\n",2049),
    '{"format":"CML_THEMES_V1","presets":{}}','{"format":"CML_THEMES_V1","presets":[],"script":0}',
    '{"format":"CML_THEMES_V1","format":"CML_THEMES_V1","presets":[]}',
    manifest(good,good),manifest(good,def("other.fake")),manifest(big[1],big[2],big[3])}) do
    files[id]=raw
    ok,issues=R.refresh()
    assert(ok and #issues==1 and opens==closes and #R.listPresets()==1)
    status("missing")
end
files[id]=manifest(good)
active={id,"AUTHOR"}
ok,issues=R.refresh()
assert(ok and #issues==1)
status("missing")
active={id}
assert(R.refresh())
status("ok")
local before=R.revision()
assert(not R.registerPreset(good) and before==R.revision())
local base,why=R.resolve(nil,"atlas_light")
assert(why=="official" and base.id=="atlas_light")
assert(R.registerPreset(def("formal.new")))
assert(R.revision()==before+1)
assert(opens==closes)
local function profiles()
    return {vanilla={followMapColor=true,textColor="#123456",haloColor="#F9FaFb"},
        mod={followMapColor=false,textColor="#aA22ff",haloColor="#abcdef"}}
end
local function themed(key)
    local v=def(key)
    v.sourceProfiles=profiles()
    return v
end
local fresh=themed("artist.dark")
assert(R.registerPreset(fresh))
fresh.sourceProfiles.mod.textColor="#000000"
local art={id="artist.dark",version=1}
local resolved=R.resolve(art,"obsidian")
assert(Data.validProfiles(resolved.sourceProfiles) and resolved.sourceProfiles.mod.textColor=="#aA22ff")
resolved.sourceProfiles.mod.followMapColor=true
for _,v in ipairs(R.listPresets()) do
    if v.id==art.id then v.sourceProfiles.mod.followMapColor=true end
end
assert(R.resolve(art,"obsidian").sourceProfiles.mod.followMapColor==false)
assert(not R.resolve(nil,"obsidian").sourceProfiles)
assert(not R.resolve({id=art.id,version=2},"obsidian").sourceProfiles)
assert(not R.resolve({id="zeta.dark",version=1},"obsidian").sourceProfiles)
assert(not R.registerPreset(setmetatable(themed("artist.meta"),{__index={}})))
local inherited=themed("artist.inherited")
inherited.sourceProfiles.mod=setmetatable({},{__index=profiles().mod})
assert(not R.registerPreset(inherited))
active={id}
local valid=themed("author.skin")
valid.version=999999
valid.panelOpacity=0
files[id]=manifest(valid)
ok,issues=R.refresh()
assert(ok and #issues==0)
local found=R.resolve({id=valid.id,version=valid.version},"obsidian")
assert(found.panelOpacity==0 and found.sourceProfiles.vanilla.followMapColor)
for _,mutate in ipairs({
    function(v) v.sourceProfiles=Json.null end,function(v) v.sourceProfiles=Json.array() end,
    function(v) v.sourceProfiles.vanilla=nil end,function(v) v.sourceProfiles.other={} end,
    function(v) v.sourceProfiles.mod=Json.null end,function(v) v.sourceProfiles.mod=Json.array() end,
    function(v) v.sourceProfiles.mod.followMapColor=1 end,function(v) v.sourceProfiles.mod.followMapColor=nil end,
    function(v) v.sourceProfiles.vanilla.textColor="#12345600" end,function(v) v.sourceProfiles.mod.haloColor="#GG0000" end,
    function(v) v.sourceProfiles.vanilla.textColor="#123456\n" end,function(v) v.sourceProfiles.mod.alpha=1 end,
    function(v) v.version=1000000 end,function(v) v.version=true end,function(v) v.panelOpacity=false end,
    function(v) v.assets.watermark={path=v.assets.emblemBadge.path,width=32,height=16} end
}) do
    local invalid=themed("author.invalid");mutate(invalid)
    local rev=R.revision()
    assert(not R.registerPreset(invalid) and R.revision()==rev)
    files[id]=manifest(valid,invalid)
    ok,issues=R.refresh()
    assert(ok and #issues==1 and opens==closes)
    assert(not R.resolve({id=valid.id,version=valid.version},"obsidian").sourceProfiles)
end
local function giant(key)
    local v=def(key)
    v.assets={panelBackdropSprite={path="media/ui/author/sprite.png",width=1024,height=1024}}
    return v
end
assert(R.registerPreset(giant("author.first")))
files[id]=manifest(giant("author.second"))
ok,issues=R.refresh()
assert(ok and #issues==0)
local rev=R.revision()
local accepted,reason=R.registerPreset(def("author.more"))
assert(not accepted and reason=="pixel budget" and R.revision()==rev)
files[id]=manifest(giant("author.second"),def("author.extra"))
ok,issues=R.refresh()
assert(ok and #issues==1 and issues[1]:find("pixel budget",1,true))
local clash=giant("author.clash");clash.assets.panelBackdropSprite.height=16
assert(not R.registerPreset(clash))
files[id]=manifest(clash)
ok,issues=R.refresh()
assert(ok and #issues==1 and issues[1]:find("asset dimensions",1,true))
local dup=giant("author.first");dup.version=2
assert(not R.registerPreset(dup))
files[id]=manifest(dup)
ok,issues=R.refresh()
assert(ok and #issues==1 and issues[1]:find("duplicate",1,true))
for i=1,15 do assert(R.registerPreset(def("author.slot"..i))) end
assert(not R.registerPreset(def("author.outside")))
files[id]=manifest(def("author.outside"))
ok,issues=R.refresh()
assert(ok and #issues==1 and issues[1]:find("provider capacity",1,true))
local free=128-#R.listPresets()
for i=1,free do assert(R.registerPreset(def("maker"..i..".only"))) end
assert(#R.listPresets()==128 and not R.registerPreset(def("overflow.only")))
active={"New"}
files.New=manifest(def("new.only"))
ok,issues=R.refresh()
assert(ok and #issues==1 and #R.listPresets()==128 and opens==closes)
print("P5 registry passed")
