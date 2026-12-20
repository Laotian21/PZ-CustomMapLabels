if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local Model=require("CML_CanvasModel")
local Controller=require("CML_CanvasController")
local Share=require("CML_CanvasShare")
local Sources=require("CML_CanvasSources")
local Export=require("CML_CanvasExport")
local Json=require("CML_Json")
local function size(t)
    local n=0
    for _ in pairs(t) do n=n+1 end
    return n
end
local function wire(doc)
    local out,report=assert(Export.makeDocument(doc,{fullMap=true}))
    return assert(Share.decode(assert(Share.encode(out,report.source))))
end
local function sender(id)
    local doc=assert(Model.new(id))
    assert(Model.add(doc,{id="tag",kind="text",text="Hello",x=0,y=1}))
    assert(Model.add(doc,{kind="note",text="Note",x=2,y=3}))
    return doc
end
local a,b=sender("alpha"),sender("bravo")
local dest=assert(Model.new("dest"))
assert(Model.add(dest,{id="own",kind="text",text="Home",x=1,y=2}))
local receipts={}
dest,receipts.bravo=assert(Share.planImport(dest,wire(b),receipts,"copy"))
dest,receipts.alpha=assert(Share.planImport(dest,wire(a),receipts,"copy"))
local first=receipts.alpha.items.tag.localId
local second=dest.items[5].id
local receiver=assert(Controller.new(dest))
assert(receiver:setSelection({first}) and receiver:assignSelectedToLayer("default"))
assert(receiver:updateSelected({text="Local edit"}) and receiver:duplicate(10,10))
local dup=receiver.selectedId
assert(receiver:assignSelectedToLayer(dest.items[2].layerId))
local r
dest,r=assert(Share.planImport(dest,wire(a),receipts,"copy"))
assert(r==nil and #dest.items==8,"second copy is detached")
local raw,history=assert(Model.encode(dest)),assert(Json.encode(receipts))
local ix=Sources.index(dest,receipts)
assert(#ix.groups==3 and ix.groups[1].key=="local" and ix.groups[1].count==4)
assert(ix.groups[2].key=="board:alpha" and ix.groups[2].boardId=="alpha" and ix.groups[2].count==2)
assert(ix.groups[3].key=="board:bravo" and ix.groups[3].count==2)
assert(ix.byId[first]=="board:alpha" and ix.byId[dup]=="local")
assert(ix.byId[dest.items[7].id]=="local" and ix.byId[dest.items[8].id]=="local")
assert(Model.encode(dest)==raw and Json.encode(receipts)==history)
assert(Sources.filter(ix,nil,nil)==nil and Sources.filter(ix,"all")==nil)
local picked={[first]=true,[second]=false,[dup]=true,missing=true}
assert(size(Sources.filter(ix,nil,picked))==2)
local only=Sources.filter(ix,"board:alpha",picked)
assert(size(only)==1 and only[first] and picked[dup] and not picked[second])
assert(size(Sources.filter(ix,"local"))==4 and size(Sources.filter(ix,"board:gone"))==0)
assert(size(Sources.filter(ix,"board:alpha",{}))==0)
assert(size(Sources.filter(ix,"all",{own=true,bad=1}))==0)
assert(size(Sources.filter(ix,"all",false))==0 and size(Sources.filter(ix,false))==0)
assert(size(Sources.filter(ix,"board:alpha",{"own"}))==0 and size(Sources.filter(nil,"local"))==0)
local filtered,report=assert(Export.makeDocument(dest,{fullMap=true},{itemIds=only}))
assert(#filtered.items==1 and filtered.items[1].text=="Local edit" and report.source.boardId=="dest")
local encoded=assert(Share.encode(filtered,report.source))
assert(not encoded:find("board:alpha",1,true) and not encoded:find("baseline",1,true))
-- Recheck the receipt on each new index, even on the same mapping.
local copy=Model.clone(receipts)
local map=copy.alpha.items.tag
local original=map.baseline
local baseline=assert(Json.decode(original))
assert(Sources.index(dest,copy).byId[first]=="board:alpha")
local layers=copy.alpha.layers
copy.alpha.layers={}
assert(Sources.index(dest,copy).byId[first]=="unknown")
copy.alpha.layers=layers
map.baseline="{"
assert(Sources.index(dest,copy).byId[first]=="unknown")
baseline.id="different";map.baseline=assert(Json.encode(baseline))
assert(Sources.index(dest,copy).byId[first]=="unknown")
baseline.id=first;baseline.generation=nil;map.baseline=assert(Json.encode(baseline))
assert(Sources.index(dest,copy).byId[first]=="unknown")
map.baseline=original;copy.alpha.destination="foreign"
assert(Sources.index(dest,copy).byId[first]=="unknown")
copy.alpha.destination="dest"
copy.bravo.items.duplicate=Model.clone(map)
ix=Sources.index(dest,copy)
assert(ix.byId[first]=="unknown" and ix.groups[#ix.groups].key=="unknown")
assert(size(Sources.filter(ix,"unknown"))==1 and ix.byId[second]=="board:alpha")
copy.bravo.items.duplicate=nil
copy.alpha.items.bad=map
assert(Sources.index(dest,copy).byId[first]=="unknown")
copy.alpha.items.bad=nil
assert(Model.remove(dest,first))
assert(not Sources.index(dest,copy).byId[first])
assert(Model.add(dest,{id=first,kind="text",x=0,y=1,text="Reused"}))
assert(Sources.index(dest,copy).byId[first]=="unknown")
dest.items[#dest.items].generation=dest.revision
assert(Sources.index(dest,copy).byId[first]=="unknown")
assert(Sources.index(dest,nil).byId[first]=="local")
assert(Sources.index(dest,{bad={items=false}}).byId[first]=="unknown")
-- Replay and sender ID reuse leave distinct local creation stamps.
local src=assert(Model.new("runs"))
local pen=assert(Controller.new(src))
assert(pen:beginFreehand())
for i=1,3 do assert(pen:addFreehandPoint(i,0));assert(pen:breakFreehand()) end
assert(pen:finishFreehand())
local reused=src.items[3].id
local d,rec=assert(Share.copyInto(Model.new("receiver"),wire(src)))
assert(pen:undoOnce() and pen:beginFreehand() and pen:addFreehandPoint(77,42) and pen:finishFreehand())
assert(reused==src.items[1].id)
d,rec=assert(Share.mergeInto(d,wire(src),rec))
assert(#d.items==4 and rec.items[reused.."~3"])
d,rec=assert(Share.mergeInto(d,wire(src),rec))
ix=Sources.index(d,{runs=rec})
assert(#ix.groups==1 and ix.groups[1].count==4 and ix.groups[1].key=="board:runs")
-- Avoid Model.add's intentionally per-edit validation in this fixture.
local large=Model.new("large")
local selected={}
for i=1,Model.MAX_ITEMS do
    local key="row"..i
    large.items[i]={id=key,kind="text",x=i,y=1,text="row"}
    if i%2==0 then selected[key]=true end
end
ix=Sources.index(large,{})
assert(ix.groups[1].count==Model.MAX_ITEMS and size(Sources.filter(ix,"local",selected))==2500)
print("P4.2 canvas source provenance, replay and filtering passed")
