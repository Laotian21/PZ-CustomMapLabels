if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local Share=require("CML_CanvasShare")
local Export=require("CML_CanvasExport")
local Model=require("CML_CanvasModel")
local Json=require("CML_Json")
local pack=[[ {"schemaVersion":1,"packId":"roads","name":"Roads","regions":[{"id":"west","name":{"en":"West"},"scope":{"type":"global"},"symbols":[{"kind":"text","x":2,"y":3,"text":"Hi","id":"one"}]}]} ]]
local src=assert(Model.new("sender"))
local function add(d,id,x,text)
    assert(Model.add(d,{kind="text",id=id,x=x,y=1,text=text}))
end
add(src,"a",1,"a1");add(src,"b",1,"b1");add(src,"c",20,"c1")
local function bundle(d,withPack,opts)
    local board,report=assert(Export.makeDocument(d,{kind="full"},opts))
    local raw=assert(Share.encode(board,report.source,withPack))
    return assert(Share.decode(raw)),raw
end
local ordered=Model.clone(src)
table.insert(ordered.layers,1,{id="back",name="Underlay",visible=true})
ordered.items[3].layerId="back"
local layered,map=Share.copyInto(Model.new("receiver"),bundle(ordered))
assert(#layered.layers==3 and layered.layers[1].id=="default")
assert(layered.layers[2].id==map.layers.back and layered.layers[3].id==map.layers.default)
assert(layered.items[3].layerId==layered.layers[2].id)
local pure,pureRaw=bundle(src)
assert(pure.packJson==nil and pure.source.boardId=="sender" and Export.decode(pureRaw))
local combined,raw=bundle(src,pack)
assert(combined.packJson==pack and #combined.doc.items==3)
do
    local decode=Json.decode
    local count=0
    function Json.decode(s,opts)
        if s~=pack then
            count=count+1
            assert(opts.maxDepth==14,"share depth must match the canvas reader")
        end
        return decode(s,opts)
    end
    assert(Share.decode(pureRaw) and count==1,"plain share must parse the canvas once")
    assert(Share.decode(raw) and count==2,"combined share must parse the canvas once")
    assert(Share.encode(pure.doc,pure.source,pack)==raw and count==2,"combining must not reparse the canvas")
    Json.decode=decode
    local over=pureRaw..string.rep(" ",Export.MAX_CHARS+1-#pureRaw)
    assert(not Share.decode(over) and not Export.decode(over),"plain share limit still applies")
    local bad=assert(Json.decode(raw))
    bad.source.items[1].sourceId=bad.source.items[2].sourceId
    assert(not Share.decode(Json.encode(bad)),"combined shares must validate source identities")
    local deep=string.rep("[",13).."0"..string.rep("]",13)
    local nested,n=pureRaw:gsub('"source":{','"source":{"extra":'..deep..',',1)
    assert(n==1 and not Share.decode(nested),"reject depth 15 before source normalization")
end
assert(not Export.decode(raw))
local invalid=Json.decode(raw)
invalid.packJson=pack:gsub('"schemaVersion":1','"schemaVersion":2')
assert(not Share.decode(Json.encode(invalid)))
invalid.packJson=nil
assert(not Share.decode(Json.encode(invalid)))
invalid.packJson=pack;invalid.canvas.items[1].x="bad"
assert(not Share.decode(Json.encode(invalid)))
assert(not Share.encode(pure.doc,pure.source,pack:gsub('"x":2','"x":2,"private":"secret"')))
assert(not Share.encode(pure.doc,pure.source,pack:gsub('"kind":"text"','"kind":"bad"')))
assert(not Share.decode(raw:sub(1,#raw-5)))
local dest=assert(Model.new("personal"))
add(dest,"import_copy_a",1,"my note")
local before=assert(Model.encode(dest))
local preview=assert(Share.preview(dest,combined))
assert(preview.added==3 and preview.hasPack and Model.encode(dest)==before)
local copy,receipt,summary=Share.copyInto(dest,combined)
assert(copy and receipt and summary.added==3 and #copy.items==4 and #copy.layers==2)
assert(Model.encode(dest)==before and copy.items[1].text=="my note")
assert(copy.items[2].id~="import_copy_a" and copy.items[2].layerId==copy.layers[2].id)
assert(copy.items[2].id~=combined.doc.items[1].id and copy.layers[2].locked==false)
assert(copy.items[2].id~=copy.items[3].id and receipt.items.a.localId==copy.items[2].id)
local same,unchanged,stats=Share.mergeInto(copy,pure,receipt)
assert(same and stats.unchanged==3 and Model.encode(same)==Model.encode(copy))
assert(Model.update(copy,receipt.items.b.localId,{text="local edit"}))
assert(Model.update(src,"a",{text="a2"}))
assert(Model.update(src,"b",{text="b2"}))
assert(Model.update(src,"c",{text="c2",x=2}))
add(src,"d",4,"d1")
local newer=bundle(src,nil,{idSeed="different"})
local region={kind="rect",x1=0,y1=0,x2=10,y2=10}
local expected=assert(Share.preview(copy,newer,receipt,region))
assert(expected.updated==1 and expected.conflicts==1 and expected.outside==1 and expected.added==1)
local updated,nextReceipt,actual=Share.mergeInto(copy,newer,receipt,region)
assert(updated and actual.updated==expected.updated and #updated.items==5)
assert(updated.items[2].text=="a2" and updated.items[3].text=="local edit" and updated.items[4].text=="c1")
assert(copy.items[2].text=="a1" and not receipt.items.d and nextReceipt.items.d)
assert(not Share.mergeInto(updated,pure,nextReceipt))
assert(not Share.mergeInto(dest,newer,nextReceipt))
assert(Model.remove(updated,nextReceipt.items.a.localId))
local noRestore,_,skipped=Share.mergeInto(updated,newer,nextReceipt,region)
assert(noRestore and #noRestore.items==4 and skipped.conflicts==2)
local partial=bundle(src,nil,{itemIds={d=true}})
local retained=assert(Share.mergeInto(updated,partial,nextReceipt))
assert(#retained.items==4 and retained.items[1].text=="my note")
local legacy=assert(Share.decode(assert(Export.encode(pure.doc))))
local duplicate,legacyReceipt,legacySummary=Share.copyInto(copy,legacy)
assert(duplicate and legacyReceipt==nil and legacySummary.added==3 and #duplicate.layers==3)
assert(not Share.mergeInto(copy,legacy,receipt))
combined.packJson="{}"
assert(not Share.copyInto(dest,combined) and Model.encode(dest)==before)
local locked=Model.clone(copy)
locked.layers[2].locked=true
local protected,_,locks=Share.mergeInto(locked,newer,receipt)
assert(protected and locks.conflicts==4 and Model.encode(protected)==Model.encode(locked))
local paths=assert(Model.new("paths"))
assert(Model.add(paths,{kind="line",id="line",points={{x=1,y=2},{x=8,y=2}}}))
local pathsCopy,pathsReceipt=Share.copyInto(dest,bundle(paths))
assert(Model.update(paths,"line",{points={{x=1,y=2},{x=12,y=2}}}))
local kept,_,cross=Share.mergeInto(pathsCopy,bundle(paths),pathsReceipt,region)
assert(kept and cross.outside==1 and kept.items[2].points[2].x==8)
local hidden=assert(Model.new("hidden"))
hidden.layers[1].visible=false
add(hidden,"one",1,"one");add(hidden,"two",2,"two")
local hiddenCopy=assert(Share.copyInto(dest,bundle(hidden,nil,{includeHidden=true})))
assert(#hiddenCopy.items==3 and hiddenCopy.layers[2].visible==false)
local wrong=Model.clone(receipt)
wrong.boardId="other"
assert(not Share.mergeInto(copy,newer,wrong))
local invalidRegion={ops={}}
assert(not Share.preview(copy,newer,receipt,invalidRegion))
local full=Model.clone(dest)
for i=2,256 do full.layers[i]={id="layer"..tostring(i)} end
assert(not Share.copyInto(full,pure) and #full.layers==256 and #full.items==1)
-- Layer-local order survives seed changes. Other layers retain their slots.
local Controller=require("CML_CanvasController")
local stack=Model.new("stack")
add(stack,"a",1,"first");add(stack,"other",1,"other");add(stack,"b",1,"second");add(stack,"c",20,"third")
stack.layers[2]={id="other",visible=true};stack.items[2].layerId="other"
local board,baseline=Share.copyInto(dest,bundle(stack))
local initial=Model.encode(board)
local sender=Controller.new(stack);sender.selectedId="a";assert(sender:reorder(true))
local front=bundle(stack,nil,{idSeed="next"})
local firstPreview=Share.preview(board,front,baseline)
assert(firstPreview.updated==1 and firstPreview.conflicts==0 and Model.encode(board)==initial)
local moved,after,summary=Share.mergeInto(board,front,baseline)
assert(summary.updated==1 and summary.unchanged==3 and moved.items[2].text=="second")
assert(moved.items[3].text=="other" and moved.items[4].text=="third" and moved.items[5].text=="first")
assert(after.items.a.order==3 and after.items.b.order==1 and baseline.items.a.order==1)
assert(Share.preview(moved,front,after).unchanged==4)
assert(sender:reorder(false))
local back=assert(Share.mergeInto(moved,bundle(stack),after))
assert(back.items[2].text=="first" and back.items[3].text=="other" and back.items[5].text=="third")
local function noOrderChange(localBoard,receipt,wire,scope)
    local before=Model.encode(localBoard)
    local result,kept,report=Share.mergeInto(localBoard,wire,receipt,scope)
    assert(result,kept)
    assert(report.conflicts>0 and report.updated==0 and Model.encode(result)==before)
    assert(kept.items.a.revision==receipt.items.a.revision)
end
local localOrder=Model.clone(board)
localOrder.items[4],localOrder.items[5]=localOrder.items[5],localOrder.items[4]
noOrderChange(localOrder,baseline,front)
local oldReceipt=Model.clone(baseline);oldReceipt.items.a.order=nil
noOrderChange(board,oldReceipt,front)
noOrderChange(board,baseline,front,region)
local edited=Model.clone(board);assert(Model.update(edited,baseline.items.b.localId,{text="mine"}))
noOrderChange(edited,baseline,front)
local extra=Model.clone(board);add(extra,"private",1,"private");extra.items[6].layerId=baseline.layers.default
noOrderChange(extra,baseline,front)
local protectedOrder=Model.clone(board);protectedOrder.layers[2].locked=true
noOrderChange(protectedOrder,baseline,front)
do
    local protectedItem=Model.clone(board)
    protectedItem.items[4].locked=true
    noOrderChange(protectedItem,baseline,front)
    local originalWire=Model.clone(pure)
    originalWire.doc.items[1].groupId="forged";originalWire.doc.items[1].locked=true
    assert(Share.encode(originalWire.doc,originalWire.source,pack)==raw)
    local imported,mapping=Share.copyInto(dest,originalWire)
    assert(imported.items[2].locked==nil and imported.items[2].groupId==nil)
    assert(originalWire.doc.items[1].locked and originalWire.doc.items[1].groupId=="forged")
    local localA,localB=imported.items[2],imported.items[3]
    imported.revision=imported.revision+1
    localA.groupId,localB.groupId="private","private"
    localA.revision,localB.revision=imported.revision,imported.revision
    localB.locked=true
    local repeatPlan=assert(Share.preview(imported,pure,mapping))
    assert(repeatPlan.unchanged==3 and repeatPlan.conflicts==0)
    local senderOnly=Model.clone(originalWire)
    senderOnly.source.revision=senderOnly.source.revision+1
    senderOnly.source.items[2].revision=senderOnly.source.revision
    local kept,_,sameContent=Share.mergeInto(imported,senderOnly,mapping)
    assert(sameContent.unchanged==3 and sameContent.updated==0 and Model.encode(kept)==Model.encode(imported))
    local patched,receipt2,changes=Share.mergeInto(imported,newer,mapping)
    assert(changes.conflicts==1 and changes.updated==2 and changes.added==1)
    assert(patched.items[2].text=="a2" and patched.items[2].groupId=="private")
    assert(patched.items[3].text=="b1" and patched.items[3].locked and patched.items[3].groupId=="private")
    assert(receipt2.items.b.revision==mapping.items.b.revision)
    patched.items[3].locked=nil;patched.revision=patched.revision+1;patched.items[3].revision=patched.revision
    local resumed,_,retry=Share.mergeInto(patched,newer,receipt2)
    assert(retry.updated==1 and retry.conflicts==0 and resumed.items[3].text=="b2" and resumed.items[3].groupId=="private")
    local crossLayer=Model.clone(newer)
    crossLayer.doc.layers[2]={id="new_layer",visible=true}
    crossLayer.doc.items[1].layerId="new_layer"
    local blocked,_,rejected=Share.mergeInto(imported,crossLayer,mapping)
    assert(rejected.conflicts==2 and blocked.items[2].layerId==localA.layerId and blocked.items[2].text=="a1")
end
local invalidOrder=Model.clone(baseline);invalidOrder.items.b.order=0
assert(not Share.mergeInto(board,front,invalidOrder))
assert(sender:reorder(true))
noOrderChange(board,baseline,(bundle(stack,nil,{itemIds={a=true,b=true}})))
local single=bundle(stack,nil,{itemIds={a=true}})
local sameOrder,pending,partialOrder=Share.mergeInto(board,single,baseline)
assert(partialOrder.unchanged==1 and partialOrder.conflicts==0 and Model.encode(sameOrder)==Model.encode(board))
assert(pending.items.a.revision==baseline.items.a.revision)
assert(Share.preview(board,bundle(stack),pending).updated==1)
local unstamped=Model.clone(stack)
for _,item in ipairs(unstamped.items) do item.revision=baseline.items[item.id].revision end
noOrderChange(board,baseline,(bundle(unstamped)))
add(stack,"inserted",2,"inserted");sender.selectedId="inserted";assert(sender:reorder(false))
local inserted,insReceipt,insReport=Share.mergeInto(moved,bundle(stack),after)
assert(insReport.added==1 and inserted.items[2].text=="inserted" and insReceipt.items.inserted.order==1)
assert(inserted.items[3].text=="other" and inserted.items[6].text=="first")
do
    local remote=Model.new("metadata_source")
    add(remote,"a",1,"one");add(remote,"b",2,"two");add(remote,"c",3,"three")
    local received,receipt=Share.copyInto(Model.new("metadata_target"),bundle(remote))
    local author=Controller.new(remote)
    assert(author:setSelection({"a","b"}) and author:groupSelected())
    assert(author:setItemsLocked({"a"},true))
    local subset=bundle(remote,nil,{itemIds={a=true}})
    local untouched,partialReceipt,stats=Share.mergeInto(received,subset,receipt)
    assert(stats.unchanged==1 and stats.conflicts==0 and stats.updated==0)
    assert(Model.encode(untouched)==Model.encode(received) and partialReceipt.items.a.revision==receipt.items.a.revision)
    local all=bundle(remote)
    local _,confirmed,fullStats=Share.mergeInto(received,all,partialReceipt)
    assert(fullStats.unchanged==3 and fullStats.conflicts==0 and confirmed.items.a.revision==remote.items[1].revision)
    local localCtrl=Controller.new(received)
    local first,second=received.items[1].id,received.items[2].id
    assert(localCtrl:setSelection({first,second}) and localCtrl:groupSelected())
    assert(Share.preview(received,all,confirmed).unchanged==3)
    -- A hint from a prior preview must not authorize edits through a reused
    -- item reference, a different receipt or history with the same IDs.
    received.items[1].text="local"
    assert(Share.preview(received,all,confirmed).conflicts==1)
    received.items[1].text="one"
    local changedReceipt=Model.clone(confirmed)
    local record=Json.decode(changedReceipt.items.a.baseline)
    record.text="unrelated";record.revision=1
    changedReceipt.items.a.baseline=Json.encode(record)
    assert(Share.preview(received,all,changedReceipt).conflicts==1)
    assert(localCtrl:undoOnce() and Share.preview(received,all,receipt).unchanged==3)
    assert(localCtrl:redoOnce() and Share.preview(received,all,confirmed).unchanged==3)
    assert(received.items[1].groupId and receipt.items.a.revision==1)
end
do
    -- Count actual codec work rather than using a machine-specific deadline.
    local source=Model.new("large_source")
    source.revision=5000
    for i=1,5000 do source.items[i]={kind="text",id="t"..i,text="a",x=i,y=2,revision=i} end
    local wire=bundle(source)
    local board,map=Share.copyInto(Model.new("large_receiver"),wire)
    local ids={}
    for i,v in ipairs(board.items) do ids[i]=v.id end
    local c=Controller.new(board)
    assert(c:setItemsLocked(ids,true))
    local decode=Json.decode
    local count=0
    Json.decode=function(...) count=count+1;return decode(...) end
    assert(Share.preview(board,wire,map).unchanged==5000 and count<=5000)
    count=0
    assert(Share.preview(board,wire,map).unchanged==5000 and count==0)
    assert(c:setItemsLocked(ids,false))
    local _,_,replayed=Share.mergeInto(board,wire,map)
    Json.decode=decode
    assert(replayed.unchanged==5000 and replayed.conflicts==0 and count==0)
end
print("P4 C-a3 canvas and combined share tests passed")
