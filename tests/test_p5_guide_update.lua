if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local Guide=require("CML_Guide")
local Share=require("CML_CanvasShare")
local Export=require("CML_CanvasExport")
local Model=require("CML_CanvasModel")
local Json=require("CML_Json")

local standard=[[{"schemaVersion":1,"packId":"guide_update","name":"Guide","regions":[
    {"id":"west","name":"West","scope":{"type":"global"},"symbols":[{"kind":"text","id":"west-mark","text":"West","x":10,"y":10}]},
    {"id":"east","name":"East","scope":{"type":"global"},"symbols":[{"kind":"text","id":"east-mark","text":"East","x":30,"y":30}]},
    {"id":"empty","name":"Empty","scope":{"type":"global"},"symbols":[]}
]}]]
local newerPack=standard:gsub('"name":"Guide"','"name":"Updated Guide"')
local doc=assert(Model.new("guide-author"))
local function add(text,x,y,group)
    local ok,id=Model.add(doc,{kind="text",text=text,x=x,y=y,groupId=group})
    assert(ok)
    return id
end
local westA=add("West A",10,10,"west-pair")
local westB=add("West B",11,10,"west-pair")
local eastA=add("East A",30,30,"east-pair")
local eastB=add("East B",31,30,"east-pair")
local originalBoard,originalInfo=assert(Export.makeDocument(doc,{kind="full"}))
local regions={}
for i,item in ipairs(originalBoard.items) do
    regions[item.id]=i<=2 and "west" or "east"
end
local originalRaw=assert(Guide.encode(originalBoard,originalInfo.source,standard,regions))
local original=assert(Guide.decode(originalRaw))
assert(#original.doc.items==4 and original.groups and #original.groups==2)

-- Standard packs can be upgraded into a guide with a selected-region board.
local function selectSource(board,source,ids)
    local wanted={}
    for _,id in ipairs(ids) do wanted[id]=true end
    local selected=Model.clone(board)
    selected.items=Json.array()
    local picked=Json.array()
    local exportedId={}
    for i,item in ipairs(board.items) do
        local meta=source.items[i]
        if wanted[meta.sourceId] then
            selected.items[#selected.items+1]=Model.clone(item)
            picked[#picked+1]=Model.clone(meta)
            exportedId[meta.id]=true
        end
    end
    selected.revision=board.revision
    local nextSource={boardId=source.boardId,revision=source.revision,items=picked}
    if source.groups then
        nextSource.groups=Json.array()
        for _,group in ipairs(source.groups) do
            local all=true
            for _,id in ipairs(group.members) do if not exportedId[id] then all=false;break end end
            if all then
                local copy=Model.clone(group)
                copy.id="g"..tostring(#nextSource.groups+1)
                nextSource.groups[#nextSource.groups+1]=copy
            end
        end
        if #nextSource.groups==0 then nextSource.groups=nil end
    end
    assert(Model.validate(selected))
    return selected,nextSource
end
local upgraded=assert(Guide.updateRegion(standard,newerPack,"west",originalBoard,originalInfo.source))
local upgradedGuide=assert(Guide.decode(upgraded))
assert(upgradedGuide.packJson==newerPack and #upgradedGuide.doc.items==4)
assert(upgradedGuide.regionByItem[upgradedGuide.doc.items[1].id]=="west")
assert(Guide.updateRegion(standard,newerPack,"empty",nil,nil)==newerPack,
    "empty marker regions keep ordinary package upgrades compatible")

-- Preserve deliberate edits and group records in an untouched region.
local guideDoc=Model.clone(original.doc)
local eastGuideId
for _,item in ipairs(guideDoc.items) do
    if original.regionByItem[item.id]=="east" and item.text=="East A" then eastGuideId=item.id end
end
assert(eastGuideId and Model.update(guideDoc,eastGuideId,{text="Locally reviewed East A"}))
local preservedRaw=assert(Guide.encode(guideDoc,original.source,newerPack,original.regionByItem))
local incoming=Model.clone(doc)
assert(Model.update(incoming,westA,{text="West A revised"}))
local added,newA=Model.add(incoming,{kind="text",text="West C",x=12,y=10,groupId="new-west-pair"})
assert(added)
local addedB,newB=Model.add(incoming,{kind="text",text="West D",x=13,y=10,groupId="new-west-pair"})
assert(addedB)
local incomingBoard,incomingInfo=assert(Export.makeDocument(incoming,{kind="full"}))
local westBoard,westSource=selectSource(incomingBoard,incomingInfo.source,{westA,westB,newA,newB})
local mergedRaw=assert(Guide.updateRegion(preservedRaw,newerPack,"west",westBoard,westSource))
local merged=assert(Guide.decode(mergedRaw))
assert(#merged.doc.items==6,"retained + updated count "..tostring(#merged.doc.items))
assert(merged.regionByItem[eastGuideId]=="east")
local foundLocalEast,foundEditedWest=false,false
for _,item in ipairs(merged.doc.items) do
    if item.id==eastGuideId and item.text=="Locally reviewed East A" then foundLocalEast=true end
    if item.text=="West A revised" and merged.regionByItem[item.id]=="west" then foundEditedWest=true end
end
assert(foundLocalEast and foundEditedWest,"other-region edits survive an incremental update")
assert(merged.groups and #merged.groups==3,"existing groups survive and complete new groups are added")
local newGroup=merged.groups[3]
assert(#newGroup.members==2)
for _,id in ipairs(newGroup.members) do assert(merged.regionByItem[id]=="west") end

-- An identical incremental update is idempotent and keeps group IDs stable.
local repeated=assert(Guide.updateRegion(mergedRaw,newerPack,"west",westBoard,westSource))
local repeatedGuide=assert(Guide.decode(repeated))
assert(#repeatedGuide.doc.items==6 and #repeatedGuide.groups==3)
for i,group in ipairs(merged.groups) do assert(repeatedGuide.groups[i].id==group.id) end

-- Equal item revisions with changed payloads and lower item revisions are conflicts.
local altered=Model.clone(westBoard)
altered.items[1].text="Stale same-revision overwrite"
assert(not Guide.updateRegion(mergedRaw,newerPack,"west",altered,westSource),
    "same-revision content changes are rejected")
local staleSource=Model.clone(westSource)
staleSource.items[1].revision=0
assert(not Guide.updateRegion(mergedRaw,newerPack,"west",westBoard,staleSource),
    "a lower item source revision is rejected")
local foreignSource=Model.clone(westSource)
foreignSource.boardId="foreign-board"
assert(not Guide.updateRegion(mergedRaw,newerPack,"west",westBoard,foreignSource),
    "another board cannot replace source items")
assert(not Guide.updateRegion(mergedRaw,newerPack,"east",westBoard,westSource),
    "a source item cannot be reassigned to another region")

-- Legacy mappings without a generation are read safely but cannot be upgraded
-- by a source whose generation cannot be proven to match.
local legacySource=Model.clone(originalInfo.source)
for _,meta in ipairs(legacySource.items) do meta.generation=nil end
local legacyRaw=assert(Guide.encode(originalBoard,legacySource,standard,regions))
local legacyBoard,legacyInfo=assert(Export.makeDocument(incoming,{kind="full"}))
local legacyWest,legacyWestSource=selectSource(legacyBoard,legacyInfo.source,{westA,westB,newA,newB})
assert(not Guide.updateRegion(legacyRaw,newerPack,"west",legacyWest,legacyWestSource),
    "old sources without generation receipts are protected from overwrite")

-- Legacy ordinary package upgrade with no board content remains a plain pack.
local noItems=assert(Model.new("empty-author"))
local noItemsBoard,noItemsInfo=assert(Export.makeDocument(noItems,{kind="full"}))
assert(Guide.updateRegion(standard,newerPack,"empty",noItemsBoard,noItemsInfo.source)==newerPack)

print("Guide region update, region retention, legacy protection, conflicts and empty-region compatibility passed")
