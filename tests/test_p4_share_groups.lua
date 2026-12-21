if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local M=require("CML_CanvasModel")
local E=require("CML_CanvasExport")
local S=require("CML_CanvasShare")
local J=require("CML_Json")
local C=require("CML_CanvasController")
local frame={kind="rect",x1=0,y1=0,x2=10,y2=10}
local d=M.new("sender")
local function add(id,x,group)
    assert(M.add(d,{id=id,kind="text",text=id,x=x,y=2,groupId=group}))
end
add("outside",20,"a");add("center",2,"a");add("left",3,"b");add("right",30,"b");add("end",6,"a")
local function bundle(opts,region)
    local out,r=assert(E.makeDocument(d,region or frame,opts))
    local raw=assert(S.encode(out,r.source))
    return assert(S.decode(raw)),r
end
local partial,preview=bundle()
assert(not partial.groups and #partial.doc.items==3 and #preview.groups==2)
assert(preview.groups[1].selected==2 and preview.groups[1].total==3 and preview.groups[1].canComplete)
local completed,r=bundle({completeGroups={a=true}})
assert(#completed.groups==1 and #completed.doc.items==4 and #r.excluded==1 and r.layers.default.selected==4)
assert(r.groups[1].completed and r.groups[1].selected==3 and r.groups[2].selected==1)
assert(completed.source.items[1].sourceId=="outside" and completed.source.items[3].sourceId=="left")
assert(#bundle().doc.items==3 and not bundle().groups)
local all=bundle({completeGroups={a=true,b=true}})
assert(#all.groups==2 and #all.doc.items==5)
local function blocked(reason,opts)
    opts=opts or {};opts.completeGroups={a=true}
    local wire,report=bundle(opts)
    local a=report.groups[1]
    assert(a.id=="a" and a.blocked and a.reasons[reason] and not a.canComplete and not wire.groups)
    for _,v in ipairs(wire.source.items) do assert(v.sourceId~="outside") end
end
blocked("item",{itemIds={center=true,["end"]=true}})
blocked("area",{areaIds={center=true,["end"]=true}})
d.items[1].style={visible=false};blocked("hidden");d.items[1].style=nil
d.layers[2]={id="other"};d.items[1].layerId="other";blocked("layer",{layerIds={default=true}})
d.layers[2].visible=false;blocked("hidden");d.layers[2]=nil;d.items[1].layerId=nil
assert(M.add(d,{id="edge",kind="line",groupId="a",points={{x=5,y=5},{x=15,y=3}}}))
assert(M.add(d,{id="leader",kind="note",groupId="a",x=5,y=2,text="call",leader={x=20,y=2}}))
blocked("crossing");blocked("crossing",{includeCrossing={edge=true}})
local edge,r=bundle({includeCrossing={edge=true,leader=true},completeGroups={a=true}})
assert(#r.crossed==2 and #edge.groups==1 and #edge.groups[1].members==5 and #r.selected==6)
local dest=M.new("receiver")
for i=1,2 do assert(M.add(dest,{kind="text",x=1,y=2,text="existing",groupId="group_1",id="n"..i})) end
local out,receipt,stats=S.copyInto(dest,all)
assert(stats.groupsCreated==2 and stats.groupsSkipped==0 and stats.added==5)
local a,b=out.items[3].groupId,out.items[5].groupId
assert(a and b and a~=b and a~="group_1" and b~="group_1" and a==out.items[4].groupId and b==out.items[6].groupId)
assert(J.encode(out.items[3])==receipt.items.outside.baseline and J.encode(out.items[5])==receipt.items.left.baseline)
local second,detached,again=S.planImport(out,all,{sender=receipt},"copy")
assert(again.independentCopy and again.groupsCreated==2 and not detached and second.items[8].groupId~=a)
local unchanged,_,report=S.mergeInto(out,all,receipt)
assert(report.groupsCreated==0 and report.groupsSkipped==2 and report.unchanged==5 and M.encode(unchanged)==M.encode(out))
local clipped,clipReceipt,clipReport=S.planImport(dest,all,{},"copy",frame)
assert(clipReport.groupsSkipped==2 and clipReport.added==3 and clipReport.outside==2)
local filled,_,added=S.mergeInto(clipped,all,clipReceipt)
assert(added.groupsCreated==0 and added.groupsSkipped==2 and added.added==2)
for i=3,#filled.items do assert(not filled.items[i].groupId) end
local c=assert(C.new(out));assert(c:setSelection({out.items[3].id,out.items[4].id,out.items[7].id}));assert(c:ungroupSelected())
assert(c:setItemsLocked({out.items[5].id},true))
assert(M.update(d,"outside",{text="changed"}));assert(M.update(d,"left",{text="locked edit"}))
local update=bundle({itemIds={outside=true,center=true,left=true,right=true,["end"]=true}},{kind="full"})
local nextDoc,_,nextReport=S.mergeInto(out,update,receipt)
assert(nextReport.updated==1 and nextReport.conflicts==1 and nextReport.groupsCreated==0)
assert(nextDoc.items[3].text=="changed" and nextDoc.items[3].groupId==nil and nextDoc.items[5].locked and nextDoc.items[5].groupId==b)
-- Incremental additions can form their own new group, even as an earlier
-- group has existing members. A locally deleted member must never be rebound.
local newest=bundle(nil,{kind="full"})
local first,base=S.copyInto(dest,bundle({itemIds={center=true}}))
local nextBoard,history,delta=S.mergeInto(first,newest,base)
assert(delta.groupsCreated==1 and delta.groupsSkipped==1 and delta.added==6)
assert(J.decode(history.items.left.baseline).groupId and not J.decode(history.items.outside.baseline).groupId)
assert(M.remove(first,base.items.center.localId))
local mixed,records,skips=S.mergeInto(first,newest,base)
assert(skips.conflicts>=1 and skips.groupsSkipped>=1 and records.items.center.localId==base.items.center.localId)
for _,item in ipairs(mixed.items) do
    if item.text=="outside" or item.text=="end" then assert(not item.groupId) end
end
print("Group completion respects every filter and import groups only bind new additions")
