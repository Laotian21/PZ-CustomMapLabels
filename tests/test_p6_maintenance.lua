if package and package.path then
    package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path
end
local Schema=require("CML_PackSchema")
local M=require("CML_PackMaintenance")
local function text(id,x)
    return {kind="text",text="Station",id=id,x=x,y=10}
end
local function icon(id)
    return {kind="texture",id=id,symbolId=id,x=1,y=2}
end
local function region(id,mods,items)
    return {id=id,name=id,symbols=items,scope=mods and
        {type="mod",modIds=mods,workshopId="123"} or {type="vanilla"}}
end
local function raw(version,regions)
    return {schemaVersion=1,packId="demo",name="Demo",version=version,regions=regions,
        requiredIconMods={{modId="Icons",symbolIds={"claimed"}}}}
end
local function pack(version,regions)
    local dto,err=Schema.validatePack(raw(version,regions))
    assert(dto,err)
    return dto
end
local before=pack("1",{region("a",{"West","West2"},{text("s",5),text("drop",1)}),
    region("b",{"East"},{text("s",8)}),region("c",{"East"},{text("s",13)})})
local after=pack("2",{region("c",{"East"},{text("s",13)}),region("b",{"East"},{text("s",8)}),
    region("a",{"West2","West"},{text("s",6),text("new",1)})})
before.regionsById=pack("1",{region("a",{"West","West2"},{text("s",5),text("drop",1)}),
    region("b",{"East"},{text("s",8)}),region("c",{"East"},{text("s",13)})}).regionsById
after.regions[2].symbols[1].scale=2
local d=M.diff(before,after)
assert(d.previous=="1" and d.current=="2" and d.versionChanged)
assert(d.changed==2 and d.added==1 and d.removed==1 and d.unchanged==1 and #d.marks==5)
assert(d.moved==1 and d.moves[1].regionId=="a" and d.moves[1].prior.x==5 and d.moves[1].s.x==6)
assert(d.conflicts==0 and d.unattributed==0)
d.moves[1].s.x=0
d.moves[1].prior.x=0
d.moves[1].source.modIds[1]="unrelated"
for _,v in ipairs(d.meta) do if v.field=="scope" then v.before.modIds[1]="test" end end
assert(before.regions[1].symbols[1].x==5 and after.regions[3].symbols[1].x==6)
assert(before.regions[1].scope.modIds[1]=="West" and after.regions[3].scope.modIds[1]=="West2")
local rebound=pack("1",{region("a",{"East"},{text("s",99)})})
d=M.diff(before,rebound)
assert(d.conflicts==1 and d.conflictRegions.a and d.moved==0 and not d.versionChanged)
assert(d.added==1 and d.removed==4 and d.changed==0 and d.marks[1].conflict and d.marks[2].conflict)
local global=region("full_map",nil,{text("g",2)})
global.scope.type="global"
local mixed=pack("3",{region("misc_region",nil,{text("t",1)}),global,
    region("town",nil,{icon("House"),icon("claimed"),icon("mystery")})})
d=M.diff(nil,mixed,{House=true})
assert(d.added==5 and d.unattributed==3 and d.marks[5].unattributed)
assert(not d.marks[3].unattributed and not d.marks[4].unattributed)
assert(M.diff(nil,mixed).unattributed==2)
local bad=region("dup",nil,{text("s",1)})
assert(not Schema.validatePack(raw("1",{bad,bad})))
local rejected=pack("1",{bad})
rejected.regions[2]=rejected.regions[1]
assert(not M.diff(nil,rejected))
rejected.regions[2]=nil
for _,flag in ipairs({"userDefined","isShared"}) do
    rejected.regions[1].symbols[1][flag]=true
    assert(not M.diff(nil,rejected))
    rejected.regions[1].symbols[1][flag]=nil
end
local items={}
for i=1,2000 do items[i]=text("t"..i,i) end
local full=pack("1",{region("big",nil,items)})
local nextPack=pack("2",{region("big",nil,items)})
for i=1,2000 do nextPack.regions[1].symbols[i].y=11 end
d=M.diff(full,nextPack)
assert(d.changed==2000 and d.moved==2000 and #d.moves==2000 and #d.marks==2000)
items[2001]=text("extra",1)
assert(not Schema.validatePack(raw("1",{region("big",nil,items)})))
nextPack.regions[1].symbols[2001]=items[2001]
assert(not M.diff(full,nextPack))
print("PASS P6.2 pack maintenance")

do
local E=require("CML_PackExporter")
local S=require("CML_PackSchema")
local M=require("CML_PackMaintenance")
local function make(items,ids,before)
    local raw,err=E.buildPackDto(items,{packId="p",regionId="r",scopeType="mod",modIds=ids,workshopId="111",basePack=before})
    assert(raw,err)
    local dto,reason=S.validatePack(raw)
    assert(dto,reason)
    return dto
end
local a={kind="text",x=1,y=2,text="Hotel"}
local b={kind="text",x=90,y=22,text="Bank"}
local old=make({a,b},{"Town"})
local swapped=make({b,a},{"Town"},old)
local d=M.diff(old,swapped)
assert(d.moved==0 and d.changed==2 and d.uncertain==2 and d.marks[1].uncertain)
local duplicated=make({a,b},{"Town","Town"},old)
assert(M.diff(old,duplicated).conflicts==0)
local moved=make({{kind="text",x=27,y=2,text="Hotel"},b},{"Town"},old)
assert(M.diff(old,moved).moved==1)
end
