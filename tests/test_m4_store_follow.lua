if package and package.path then
    package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path
end

local Json=require("CML_Json")
local Model=require("CML_CanvasModel")
local Store=require("CML_CanvasStore")

local oldStorage,oldName,oldClient,oldClock=getModStorage,getCurrentSaveName,isClient,getTimestampMs
local files,world={},"M4StoreFollow"
getCurrentSaveName=function() return "Sandbox/"..world end
isClient=function() return false end
getTimestampMs=function() return 1780000000000 end
getModStorage=function()
    return {
        exists=function(_,p) return files[p]~=nil end,
        reader=function(_,p)
            local raw=files[p]
            return {readLine=function() local line=raw;raw=nil;return line end,close=function() end}
        end,
        writer=function(_,p)
            local pending
            return {write=function(_,raw) pending=raw end,close=function() files[p]=pending end}
        end,
        delete=function(_,p) files[p]=nil;return true end,
    }
end

local Fonts=require("CML_CanvasFonts")
local Controller=require("CML_CanvasController")
local previous=Fonts.followFont
local face="reed"
Fonts.followFont=function() return face end
local function reopen(s,cold)
    Store.releaseCurrent(s)
    if cold then Store.clearReopenCache() end
    return assert(Store.openCurrent())
end
local function slot(s)
    local path=s.route.base..(s.active==1 and ".a" or ".b")
    local data=assert(Json.decode(files[path]))
    assert(data.generation==s.generation and not data.payload:find("@follow",1,true))
    return data,assert(Model.decode(data.payload)),path
end
local session=assert(Store.openCurrent())
assert(Model.add(session.doc,{id="follow_item",kind="text",x=4,y=5,text="Follow me",
    style={lineStyles={{line=1,fontId="rice",fontVersion=1}}}}))
assert(Model.add(session.doc,{id="old",kind="note",x=1,y=2,text="Old"}))
assert(Model.add(session.doc,{id="shape",kind="circle",cx=1,cy=1,r=1}))
assert(Store.saveCurrent(session))
assert(not slot(session).follow)
local style=Model.clone(session.doc.items[1].style)
style.fontId,style.fontVersion="@follow",1
assert(Model.update(session.doc,"follow_item",{style=style}))
assert(Store.saveCurrent(session))
local data,frozen,path=slot(session)
assert(data.version==4 and #data.follow==1 and data.follow[1]=="follow_item")
assert(frozen.items[1].style.fontId=="reed" and frozen.items[1].style.fontVersion==1)
assert(not frozen.items[2].style and Store.hasBackup(session))
local Share=require("CML_CanvasShare")
local Export=require("CML_CanvasExport")
local Import=require("CML_CanvasImport")
local out,report=assert(Export.makeDocument(session.doc,{kind="full"},{itemIds={"follow_item"}}))
local portable=assert(Share.decode(assert(Share.encode(out,report.source))))
assert(portable.doc.items[1].style.fontId=="reed" and session.doc.items[1].style.fontId=="@follow")
session.follow[1]="old"
session.doc.items[1].style.fontId="ink"
for i=1,2 do
    session=reopen(session,i==2)
    local item=session.doc.items[1]
    assert(session.follow[1]=="follow_item" and item.style.fontId=="@follow" and item.style.fontVersion==1)
    assert(item.style.lineStyles[1].fontId=="rice" and not session.doc.items[2].style)
end

-- A complete but invalid winning slot is never mistaken for a partial write.
local original=files[path]
for _,bad in ipairs({Json.array(),Json.object(),Json.null,false,{"shape"},{"unknown"},
    {"follow_item","follow_item"},{"follow_item",1},{"old"}}) do
    data.follow=bad
    local damaged=assert(Json.encode(data))
    files[path]=damaged
    Store.clearReopenCache()
    assert(not Store.openCurrent() and files[path]==damaged)
end
files[path]=original
session=reopen(session,true)
local c=assert(Controller.new(session.doc))
assert(c:setSelection({"follow_item"}))
assert(c:duplicate(1,1))
local copy=c:selected()
assert(copy.style.fontId=="@follow" and copy.id~="follow_item")
face="native"
assert(Store.saveCurrent(session))
data,frozen=slot(session)
assert(#data.follow==2 and data.follow[2]==copy.id)
assert(not frozen.items[1].style.fontId and not frozen.items[1].style.fontVersion)
assert(c:deleteSelected() and Store.saveCurrent(session))
assert(#slot(session).follow==1)
assert(c:undoOnce() and c:selected().style.fontId=="@follow" and Store.saveCurrent(session))
assert(#slot(session).follow==2)
assert(c:redoOnce() and Store.saveCurrent(session))
session=reopen(session,true)
assert(#session.follow==1 and #session.doc.items==3 and session.doc.items[1].style.fontId=="@follow")
assert(Model.remove(session.doc,"follow_item") and Store.saveCurrent(session))
assert(not slot(session).follow)
session=reopen(session,true)
assert(not session.follow and #session.doc.items==2)
assert(Store.restoreBackup(session,true))
session=reopen(session,true)
assert(session.doc.items[1].text=="Follow me" and not session.doc.items[1].style.fontId and not session.follow)
world="M4StoreFollowNew"
session=reopen(session,false)
assert(#session.doc.items==0 and not session.follow)
-- Receipt writes must retain the local marker without transferring it to copies.
assert(Model.add(session.doc,{id="local_text",kind="note",x=1,y=2,text="Mine",
    style={fontId="@follow",fontVersion=1}}))
local receiver=assert(Controller.new(session.doc))
assert(Import.bind(receiver) and Import.apply(receiver,portable,"copy"))
local localSlot,localPayload=slot(session)
assert(#localSlot.follow==1 and Json.encode(localPayload.items[1].style)=="{}")
session=reopen(session,true)
assert(#session.follow==1 and session.follow[1]=="local_text")
assert(session.doc.items[1].style.fontId=="@follow" and session.doc.items[2].style.fontId=="reed")
assert(session.receipts[report.source.boardId])
Store.releaseCurrent(session)
Fonts.followFont=previous
getModStorage,getCurrentSaveName,isClient,getTimestampMs=oldStorage,oldName,oldClient,oldClock
print("M4 store follow persistence PASS")
