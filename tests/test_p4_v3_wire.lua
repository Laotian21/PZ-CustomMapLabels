if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local M=require("CML_CanvasModel")
local E=require("CML_CanvasExport")
local S=require("CML_CanvasShare")
local J=require("CML_Json")
local Styles=require("CML_CanvasStyles")
local pack=[[ {"schemaVersion":1,"packId":"roads","name":"Roads","regions":[{"id":"west","name":{"en":"West"},"scope":{"type":"global"},"symbols":[{"kind":"text","x":2,"y":3,"text":"Hi","id":"one"}]}]} ]]
local ink={r=1,g=0,b=0,a=.75}
local style={ink=ink,layout="columns",fontId="face",fontVersion=3,
    lineStyles={{line=1,ink=ink,fontSize=20,bold=true},{line=3,fontId="native",bold=false},{line=4096,fontId="future",fontVersion=42}},
    shadow={color="#000000",strength=.25},glow={color=ink,strength=1}}
local board=M.new("sender")
for i=1,4 do assert(M.add(board,{id="item"..i,kind="note",x=i,y=i,text="West\n\nEast",groupId=i<=2 and "secret" or nil})) end
local function share(ids,p)
    local out,r=assert(E.makeDocument(board,{kind="full"},{itemIds=ids}))
    local raw=assert(S.encode(out,r.source,p))
    local bundle=assert(S.decode(raw))
    assert(S.encode(bundle.doc,bundle.source,bundle.packJson)==raw and bundle.packJson==p)
    return assert(J.decode(raw)),bundle,raw
end
local a,b,raw=share(nil,pack)
assert(a.format==S.FORMAT_V3 and a.canvas.version==1 and #b.groups==1 and not raw:find("secret"))
assert(b.groups[1].members[2]==b.doc.items[2].id and not b.doc.items[1].groupId)
assert(share({item1=true}).version==1)
assert(M.update(board,"item3",{style={layout="list"}}))
assert(share().canvas.version==2 and share().version==3)
assert(share({item3=true}).version==2)
assert(M.update(board,"item4",{style=style}))
local data=assert(M.encode(board));assert(M.checkEdit(board)==#data and M.encode(M.decode(data))==data)
assert(M.decode(data).version==3 and board.version==1)
local single,wire=share({item4=true})
assert(single.version==3 and single.format==E.FORMAT_V3 and not single.groups)
local copy,receipt=assert(S.copyInto(M.new("dest"),wire))
assert(J.encode(copy.items[1].style)==J.encode(style))
local _,_,report=S.mergeInto(copy,wire,receipt);assert(report.unchanged==1)
for _,bad in ipairs({{lineStyles={}},{lineStyles={{line=0,bold=true}}},{lineStyles={{line=1}}},
    {lineStyles={{line=1,bold=1}}},{lineStyles={{line=1,bold=true},{line=1,bold=true}}},
    {lineStyles={{line=3,fontSize=14},{line=2,bold=true}}},{lineStyles={{line=4097,fontSize=18}}},
    {lineStyles={{line=1,fontId="native",fontVersion=1}}},{lineStyles={{line=1,fontId="../face",fontVersion=1}}},
    {lineStyles={{line=1,fontId="face"}}},{lineStyles={{line=1,bold=false,extra=true}}},
    {shadow={color=ink,strength=2}},{glow={color=ink}},{glow={color=ink,strength=0,x=1}}}) do
    assert(not M.update(board,"item4",{style=bad}))
end
local rows={};for i=1,256 do rows[i]={line=i,bold=true} end
assert(M.update(board,"item4",{style={lineStyles=rows}}));rows[257]={line=257,bold=false}
assert(not M.update(board,"item4",{style={lineStyles=rows}}))
assert(not M.validateItem({id="s",kind="circle",cx=1,cy=2,r=1,style=style}))
for _,mutate in ipairs({function(t) t.groups={} end,function(t) t.groups[1].members[2]="missing" end,
    function(t) t.groups[1].members[2]=t.groups[1].members[1] end,function(t) t.groups[1].members[2]=nil end,
    function(t) t.groups[1].locked=true end,function(t) t.groups[2]=M.clone(t.groups[1]);t.groups[2].id="g2" end,
    function(t) t.canvas.items[1].locked=false end,function(t) t.source.history=true end,
    function(t) t.canvas.version=3;t.canvas.format=M.FORMAT_V3 end,function(t) t.groups=nil end,
    function(t) t.version=1;t.format=S.FORMAT end}) do
    local t=M.clone(a);mutate(t);assert(not S.decode(J.encode(t)))
end
local saved,files=getModStorage,{}
getModStorage=function()
    return {exists=function(_,k) return files[k]~=nil end,reader=function(_,k)
        local s=files[k];return {readLine=function() local out=s;s=nil;return out end,close=function() end} end,
        writer=function(_,k) return {write=function(_,s) files[k]=s end,close=function() end} end}
end
assert(Styles.save(1,{kind="text",style=style}))
local loaded=assert(Styles.load(1));assert(J.decode(loaded.raw).version==3)
local applied=Styles.creation({drawSample=loaded.sample},"text",{})
assert(J.encode(applied)==J.encode(style) and applied.lineStyles~=loaded.sample.style.lineStyles)
getModStorage=saved
print("V3 line styles, effects, presets and independent group manifests passed")
