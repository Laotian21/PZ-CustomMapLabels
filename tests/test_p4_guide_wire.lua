-- The document, standalone share and combined share must agree on capability.
if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local M=require("CML_CanvasModel")
local E=require("CML_CanvasExport")
local S=require("CML_CanvasShare")
local J=require("CML_Json")
local Styles=require("CML_CanvasStyles")
local d=M.new("sender")
local pack=[[ {"schemaVersion":1,"packId":"roads","name":"Roads","regions":[{"id":"west","name":{"en":"West"},"scope":{"type":"global"},"symbols":[{"kind":"text","x":2,"y":3,"text":"Hi","id":"one"}]}]} ]]
assert(M.add(d,{id="old",kind="text",text="Old",x=1,y=2}))
local old=assert(M.encode(d))
assert(J.decode(old).version==5 and J.decode(old).format==M.FORMAT_V5 and M.encode(M.decode(old))==old)
local style={layout="list",titleSize=30,titleInk="#FFFFFF",bracket="both",fontId="future_face",fontVersion=3}
assert(M.add(d,{id="guide",kind="note",text="Mill\n10L",x=7,y=8,leader={x=10,y=12},leaderRoute="hv",style=style}))
local v=assert(M.decode(M.encode(d)))
assert(v.version==5 and v.format==M.FORMAT_V5 and d.version==5)
assert(M.pointCount(v.items[2])==3 and v.items[2].style.fontId=="future_face")
local function invalid(patch,body)
    local i=M.clone(v.items[2])
    if body then for k,x in pairs(patch) do i[k]=x end else i.style=patch end
    assert(not M.validateItem(i),"invalid annotation was accepted")
end
for _,s in ipairs({{layout="row"},{layout="vertical",titleSize=20},{layout="list",columnGap=4},
    {layout="columns",columnGap=129},{layout="list",titleSize=257},{layout="list",titleInk="#XXXXXX"},
    {bracket="up"},{fontId="face"},{fontVersion=1},{fontId="../bad",fontVersion=1},
    {fontId="a",fontVersion=1.5},{fontId="a",fontVersion=65536},{fontId="a",fontVersion=0}}) do invalid(s) end
invalid({leaderRoute="diagonal"},true)
assert(not M.validateItem({id="a",kind="note",text="1",numbered=true,x=1,y=1,style=style}))
assert(not M.validateItem({id="a",kind="note",text="1",leaderRoute="hv",x=1,y=1}))
assert(not M.validateItem({id="a",kind="rect",x1=0,y1=0,x2=8,y2=9,style=style}))
local f=M.clone(v);f.version,f.format=1,M.FORMAT
assert(M.decode(J.encode(f)), "legacy V1 payload remains readable")
local function share(opts,p)
    local doc,r=assert(E.makeDocument(d,{kind="full"},opts))
    local raw=assert(S.encode(doc,r.source,p))
    return assert(S.decode(raw)),assert(J.decode(raw))
end
local sub,legacy=share({itemIds={old=true}})
assert(legacy.version==5 and legacy.format==E.FORMAT_V5 and sub.doc.version==5)
local pure,t=share()
assert(t.format==E.FORMAT_V5 and t.version==5 and pure.doc.items[2].leaderRoute=="hv")
local full,combined=share(nil,pack)
assert(full.packJson==pack and combined.version==5 and combined.format==S.FORMAT_V5)
assert(not E.decode(J.encode(combined)))
for _,bad in ipairs({t,combined}) do
    local a=M.clone(bad);a.version=1;assert(not S.decode(J.encode(a)))
    a=M.clone(bad);a.canvas.version=1;a.canvas.format=M.FORMAT;assert(S.decode(J.encode(a)), "legacy V1 canvas remains readable")
    a=M.clone(bad);a.unexpected=true;assert(not S.decode(J.encode(a)))
    a=M.clone(bad);a.canvas.items[2].style.fontId="media/f.fnt";assert(not S.decode(J.encode(a)))
end
local clone,receipt=assert(S.copyInto(M.new("reader"),full))
local again,_,report=S.mergeInto(clone,pure,receipt)
assert(again and report.unchanged==2 and report.conflicts==0 and M.encode(again)==M.encode(clone))
assert(M.update(d,"guide",{text="Mill\n20L"}))
local merged,_,delta=S.mergeInto(again,share(),receipt)
assert(merged and delta.updated==1 and delta.conflicts==0 and merged.items[2].style.fontId=="future_face")
local saved,files,writes=getModStorage,{},0
function getModStorage()
    return {exists=function(_,k) return files[k]~=nil end,reader=function(_,k)
        local s=files[k];return {readLine=function() local out=s;s=nil;return out end,close=function() end} end,
        writer=function(_,k) writes=writes+1;return {write=function(_,s) files[k]=s end,close=function() end} end}
end
local ink={r=1,g=1,b=1,a=1}
for i=1,3 do assert(Styles.save(i,{kind="text",style={ink=ink}})) end
local slot=assert(Styles.load(2))
assert(writes==3 and J.decode(slot.raw).version==1)
local data=M.clone(style);data.ink=ink
assert(Styles.save(2,{kind="note",style=data},slot.raw))
assert(J.decode(Styles.load(2).raw).version==2 and Styles.load(2).sample.style.titleSize==30)
files["canvas/styles_v1_2_2.json"]='{"version":4,"generation":6}'
assert(not Styles.load(2) and not Styles.save(2,{kind="note",style=data},slot.raw) and writes==4)
assert(Styles.load(1) and Styles.load(3))
getModStorage=saved
print("Guide share, document and preset compatibility passed")
