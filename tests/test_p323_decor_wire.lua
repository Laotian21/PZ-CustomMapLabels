if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local M=require("CML_CanvasModel")
local C=require("CML_CanvasController")
local Store=require("CML_CanvasStore")
local Export=require("CML_CanvasExport")
local Share=require("CML_CanvasShare")
local Preview=require("CML_ExportPreview")
local J=require("CML_Json")
local storage,name,client,clock=getModStorage,getCurrentSaveName,isClient,getTimestampMs
local files={}
getCurrentSaveName=function() return "Sandbox/p323wire" end
isClient=function() return false end
getTimestampMs=function() return 1700000000000 end
getModStorage=function()
    return {exists=function(_,k) return files[k]~=nil end,reader=function(_,k)
        local s=files[k];return {readLine=function() local out=s;s=nil;return out end,close=function() end} end,
        writer=function(_,k) return {write=function(_,s) files[k]=s end,close=function() end} end}
end
local function reopen()
    Store.clearReopenCache()
    return assert(Store.openCurrent())
end
local old={kind="text",x=1,y=2,id="a",text="Plain"}
local label={kind="note",x=3,y=4,id="b",text="Heading\nBody",style={lineStyles={{line=2,bold=false}}}}
local session=reopen()
local board=session.doc
assert(M.add(board,old) and M.add(board,label))
assert(Store.saveCurrent(session) and session.version==3)
local previous=session.files[session.active]
local c=assert(C.new(board))
assert(c:setSelection({"b"},"b"))
local style={bold=true,underline=true,strike=false,italic=true,fontId="@follow",fontVersion=1,
    lineStyles={{line=2,bold=false}},shadow={color="#101010",strength=.5},stroke=2}
for _,k in ipairs({"bold","underline","strike","italic"}) do
    for _,v in ipairs({false,true}) do
        local o=M.clone(old);o.style={[k]=v}
        assert(M.validateItem(o) and M.itemVersion(o)==4)
        assert(not M.validateItem({kind="icon",x=2,y=3,id="i",symbolId="Arrow",style=o.style}))
        assert(not M.validateItem({kind="circle",cx=2,cy=3,id="d",r=1,style=o.style}))
    end
    for _,v in ipairs({1,0,"true",{},J.null}) do assert(not c:updateSelected({style={[k]=v}})) end
end
assert(not c:updateSelected({style={italics=true}}) and #c.undo==0)
assert(c:updateSelected({style=style}) and M.wireVersion(board)==4)
assert(c:undoOnce() and M.wireVersion(board)==3 and c:redoOnce() and #c.undo==1)
assert(Store.saveCurrent(session))
session=reopen();board=session.doc
assert(session.version==4 and files[session.route.base.."."..session.backup]==previous)
assert(J.encode(board.items[2].style)==J.encode(style))
local raw=assert(M.encode(board))
assert(raw:find("CML_CANVAS_V4",1,true) and not raw:find("@follow",1,true))
assert(board.items[2].style.fontId=="@follow" and M.encode(M.decode(raw))==raw)
local bad=J.decode(raw)
bad.format,bad.version=M.FORMAT_V3,3
assert(not M.decode(J.encode(bad)))
local function send(id)
    local doc,r=assert(Export.makeDocument(board,{kind="full"},{itemIds={[id]=true}}))
    local wire=assert(Share.encode(doc,r.source))
    local bundle=assert(Share.decode(wire))
    assert(Share.encode(bundle.doc,bundle.source)==wire)
    return J.decode(wire),bundle
end
assert(send("a").version==1)
local message,bundle=send("b")
assert(message.format==Export.FORMAT_V4 and message.version==4)
local imported,receipt=assert(Share.copyInto(M.new("dest"),bundle))
local s=imported.items[1].style
assert(s.fontId~="@follow" and s.italic and s.bold and s.underline and s.strike==false and s.lineStyles[1].bold==false)
local _,_,report=Share.mergeInto(imported,bundle,receipt)
assert(report.unchanged==1)
local standard,losses=assert(Preview.simplify(board.items[2]))
local seen={}
for _,loss in ipairs(losses) do seen[loss.field]=loss end
for _,k in ipairs({"bold","underline","strike","italic","lineStyles","shadow","stroke"}) do
    assert(seen[k] and seen[k].reason=="canvas_style_not_in_standard",k)
end
assert(seen.strike.original==false and not standard.italic and standard.text=="Heading Body")
assert(Store.restoreBackup(session,true))
session=reopen()
assert(session.version==3 and not session.doc.items[2].style.italic and session.doc.items[2].style.lineStyles[1].bold==false)
getModStorage,getCurrentSaveName,isClient,getTimestampMs=storage,name,client,clock
print("P3.23c decorations: V3 rollback, V4 sharing, local font freeze and explicit standard losses passed")
