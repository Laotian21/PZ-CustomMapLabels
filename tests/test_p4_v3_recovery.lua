if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local Store=require("CML_CanvasStore")
local M=require("CML_CanvasModel")
local J=require("CML_Json")
local storage,name,client,clock=getModStorage,getCurrentSaveName,isClient,getTimestampMs
local files,writes,world={},0,"migration"
local fail
getCurrentSaveName=function() return "Sandbox/"..world end
isClient=function() return false end
getTimestampMs=function() return 1700000000000 end
getModStorage=function()
    return {exists=function(_,k) return files[k]~=nil end,reader=function(_,k)
        local s=files[k];return {readLine=function() local out=s;s=nil;return out end,close=function() end} end,
        writer=function(_,k)
            writes=writes+1
            return {write=function(_,s)
                if fail and k:find(fail,1,true) then files[k]=s:sub(1,15);fail=nil;return false end
                files[k]=s
            end,close=function() end}
        end,delete=function(_,k) files[k]=nil end}
end
local function open()
    Store.clearReopenCache()
    local before=writes;local session=assert(Store.openCurrent());assert(before==writes)
    return session
end
local style={lineStyles={{line=1,bold=true}},shadow={color="#ffffff",strength=.7}}
local s=open()
local base=s.route.base
local function active(t) return t.files[t.active] end
assert(M.add(s.doc,{kind="text",id="label",layerId="default",x=1,y=2,text="Initial"}))
local baseline=J.encode(s.doc.items[1])
s.receipts.sender={boardId="sender",destination=s.boardId,revision=1,localRevision=1,layers={default="default"},
    items={a={localId="label",revision=1,baseline=baseline}}}
assert(Store.saveCurrent(s));local v1=active(s);s=open()
assert(M.update(s.doc,"label",{style={layout="list"}}));assert(Store.saveCurrent(s));s=open()
local v2=active(s);local first=base.."."..s.backup
assert(files[first]==v1 and s.version==5)
local receipts=M.clone(s.receipts)
local receiptItem=J.decode(baseline);receiptItem.style=style
receipts.sender.items.a.baseline=J.encode(receiptItem)
local function upgrade() return Store.commitImport(s,M.clone(s.doc),receipts) end
fail=base..".a";local ok2=upgrade();local oo2=open();assert(not ok2 and oo2.version==5 and files[base..".a"]==v1)
assert(upgrade());s=open();local second;for k,v in pairs(files) do if v==v2 and k~=first then second=k end end
assert(s.version==5 and s.doc.version==5 and files[second]==v2 and files[first]==v1)
assert(s.receipts.sender.items.a.baseline==receipts.sender.items.a.baseline)
assert(M.update(s.doc,"label",{style=style}));assert(Store.saveCurrent(s));s=open();assert(s.doc.version==5)
assert(M.update(s.doc,"label",{style={}}));s.receipts.sender.items.a.baseline=baseline
for i=1,3 do assert(Store.saveCurrent(s));s=open();assert(s.version==5 and s.doc.version==5) end
local v3=active(s)
assert(M.update(s.doc,"label",{style={anchorX=.25,matchPerspective=true}}))
assert(Store.saveCurrent(s));s=open();assert(s.version==5 and s.doc.version==5 and active(s)~=v3)
getModStorage,getCurrentSaveName,isClient,getTimestampMs=storage,name,client,clock
print("V5 board save and recovery passed")
