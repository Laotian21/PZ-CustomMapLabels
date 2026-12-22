if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local Layer=require("CML_GuideLayer")
local Manager=require("CML_PackManager")
local Renderer=require("CML_CanvasRenderer")
local ui={}
local packs={
    alpha={packId="alpha",name={en="Alpha"},regions={
        {id="west",name={en="West"}},{id="east",name={en="East"}}
    },guide={doc={layers={
        {id="main",visible=true,locked=false},{id="hidden",visible=false,locked=false}
    }}}},
    beta={packId="beta",name="Beta",regions={{id="north",name="North"}},guide={doc={layers={
        {id="main",visible=true,locked=true}
    }}}}
}
local oldVisit,oldGet=Manager.visitActiveGuideItems,Manager.getPack
local oldDraw=Renderer.drawLayer
Manager.getPack=function(pid) return packs[pid] end
Manager.visitActiveGuideItems=function(index,visit)
    assert(index=="active-index")
    local original=visit
    visit=function(item,layer,ids,pid,rid,meta)
        original(item,layer,ids,pid,rid,meta,{layers=packs[pid].guide.doc.layers,name=packs[pid].name})
    end
    visit({id="same",kind="text",x=1,y=2,text="A",revision=1},
        {id="main",visible=true,locked=false},nil,"alpha","west",{boardId="board-a",sourceId="same",revision=1})
    visit({id="hidden",kind="text",x=3,y=4,text="skip",revision=1},
        {id="hidden",visible=false,locked=false},nil,"alpha","west",{boardId="board-a"})
    visit({id="same",kind="icon",x=5,y=6,symbolId="missing",revision=2},
        {id="main",visible=true,locked=false},nil,"alpha","east",{boardId="board-a",sourceId="same",revision=2})
    visit({id="same",kind="text",x=7,y=8,text="B",revision=1},
        {id="main",visible=true,locked=true},nil,"beta","north",{boardId="board-b",sourceId="same",revision=1})
end
local drawArgs
Renderer.drawLayer=function(target,doc,state,opts)
    drawArgs={target=target,doc=doc,state=state,opts=opts}
    return #doc.items
end

local sources=Layer.sync(ui,"active-index",true)
assert(#sources==3)
assert(#Layer.sources(ui)==3 and sources[1].doc==sources[2].doc and sources[1].doc==sources[3].doc)
assert(sources[1].kind=="guide" and sources[1].packId=="alpha" and sources[1].regionId=="west")
assert(sources[1].sourceId=="same" and sources[1].sourceMeta.boardId=="board-a")
assert(sources[2].item.kind=="icon" and sources[2].iconFallback)
assert(sources[1].key~=sources[2].key and sources[1].item.id~=sources[3].item.id)
assert(type(sources[1].stamp)=="string" and #sources[1].stamp>0)
assert(#sources[1].doc.layers==3)
assert(sources[1].doc.layers[1].id~=sources[1].doc.layers[2].id)
local firstKey,firstStamp=sources[1].key,sources[1].stamp
local again=Layer.sync(ui,"active-index",true)
assert(again[1].key==firstKey and again[1].stamp==firstStamp)
local activeDoc=again[1].doc

local filter=function(item,doc) return item.kind~="icon" end
assert(Layer.render(ui,filter,77)==3)
assert(drawArgs.target==ui and drawArgs.opts.filter==filter and drawArgs.opts.filterRevision==77)
assert(drawArgs.doc==activeDoc)

ui._cmlHidePackLayer=true
assert(#Layer.sync(ui,"active-index",true)==0 and Layer.render(ui)==0 and #Layer.sources(ui)==0)
ui._cmlHidePackLayer=nil
assert(#Layer.sync(ui,"active-index",false)==0)
Layer.reset(ui)
assert(#Layer.sources(ui)==0 and Layer.render(ui)==0)
Manager.visitActiveGuideItems,Manager.getPack,Renderer.drawLayer=oldVisit,oldGet,oldDraw
print("P4 GUIDE LAYER PASS")
