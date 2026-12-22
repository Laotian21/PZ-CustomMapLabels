if package and package.path then package.path="src/CustomMapLabels/42/media/lua/client/?.lua;src/CustomMapLabels_Packs/42/media/lua/client/?.lua;"..package.path end
local Guide=require("CML_Guide")
local Share=require("CML_CanvasShare")
local Export=require("CML_CanvasExport")
local Model=require("CML_CanvasModel")
local Storage=require("CML_Storage")
local Manager=require("CML_PackManager")
local Json=require("CML_Json")
local Schema=require("CML_PackSchema")
local Tools=require("CML_PackTools")
local standard=[[{"schemaVersion":1,"packId":"mall","name":"Mall","regions":[{"id":"west","name":"West","scope":{"type":"global"},"symbols":[{"kind":"text","id":"a","text":"Door","x":1,"y":2}]},{"id":"east","name":"East","scope":{"type":"mod","modIds":["MallMap"]},"symbols":[]}]}]]
local d=assert(Model.new("author"))
assert(Model.add(d,{kind="text",x=5,y=8,text="Pharmacy",groupId="pair"}))
assert(Model.add(d,{kind="text",x=5,y=8,text="Storage",groupId="pair"}))
local out,r=assert(Export.makeDocument(d,{kind="full"}))
local regions={[out.items[1].id]="west",[out.items[2].id]="east"}
local raw=assert(Guide.encode(out,r.source,standard,regions))
local decoded=assert(Guide.decode(raw))
assert(decoded.groups and #decoded.groups==1 and decoded.doc.items[1].groupId==nil)
assert(not Guide.encode(out,r.source,standard,"unknown"))
assert(not Guide.encode(out,r.source,standard,{}))
local v=Json.decode(raw);v.regionByItem.private="west";assert(not Guide.decode(Json.encode(v)))
v=Json.decode(raw);v.board.groups[1].members[2]="bogus";assert(not Guide.decode(Json.encode(v)))
v=Json.decode(raw);v.board.canvas.items[1].localBackup="private";assert(not Guide.decode(Json.encode(v)))
v=Json.decode(raw);v.board.source.extra="bad";assert(not Guide.decode(Json.encode(v)))
assert(Guide.identify(standard).kind=="standard")
assert(Guide.identify(raw).kind=="guide")
assert(Guide.identify(Share.encode(out,r.source)).kind=="canvas")
local old=assert(Share.encode(out,r.source,standard))
assert(Guide.identify(old).kind=="split" and Guide.identify(old).raw==standard)
assert(Guide.identify(old,"east").kind=="combined")
local one=Json.decode(standard);table.remove(one.regions,2)
assert(Guide.identify(Share.encode(out,r.source,Json.encode(one))).regionId=="west")
local function increment()
    local clone=Model.clone(d)
    assert(Model.update(clone,clone.items[1].id,{text="First floor"}))
    assert(Model.add(clone,{kind="text",x=5,y=8,text="Second floor"}))
    local board,info=assert(Export.makeDocument(clone,{kind="full"}))
    table.remove(board.items,2);table.remove(info.source.items,2);info.source.groups=nil
    local merged=assert(Guide.updateRegion(raw,standard,"west",board,info.source))
    local guide=assert(Guide.decode(merged))
    assert(#guide.doc.items==3 and guide.doc.items[1].text=="First floor" and guide.doc.items[2].text=="Storage")
    assert(guide.regionByItem[guide.doc.items[2].id]=="east" and guide.regionByItem[guide.doc.items[3].id]=="west")
    assert(Guide.updateRegion(merged,standard,"west",board,info.source))
    assert(not Guide.updateRegion(raw,standard,"east",board,info.source))
    info.source.boardId="other";assert(not Guide.updateRegion(raw,standard,"west",board,info.source))
    assert(Guide.decode(Guide.updateRegion(raw,standard,"east")).doc.items[1].text=="Pharmacy")
end
increment()
local files,aux,states,fail,lock={},{},nil,nil,nil
local backend={
 listPacks=function() if fail=="rescan" then fail=nil;return nil,"scan interrupted" end;local list={};for k in pairs(files) do list[#list+1]=k end;return list end,
 readPack=function(f) return files[f] end,
 writePack=function(f,s) if fail=="after" then fail="rescan" end;if fail=="torn" then files[f]=s:sub(1,6);return false end;files[f]=s;return true end,
 deletePack=function(f) files[f]=nil;return true end,
 readHistory=function(p) return aux[p] end,
 writeHistory=function(p,s)
    if p:find("guides/",1,true) and not p:find("pending",1,true) then
        if fail=="candidate" then s=s:sub(1,6) end
        if fail=="lock" then lock="broken" end
        if fail=="changed" then files["mall.json"]=standard end
    end
    aux[p]=s;return true
 end,
 readStates=function() return states end,writeStates=function(s) states=s;return true end,
 readEditingLock=function() return lock end,
}
Storage.setBackend(backend);Manager.reset();assert(Manager.reload())
local p=Manager.previewJsonImport(raw);assert(p.ok,p.err);assert(p.canvasCount==2 and p.projectedTotal==3)
assert(not files["mall.json"] and not aux["guides/a_mall.json"])
local ok,err,_,file=Manager.importFromJson(raw);assert(ok,err)
assert(Storage.readPack(file)==raw and #files[file]<100)
assert(not Manager.isPackEnabled("mall"));assert(Manager.setPackAndRegionEnabled("mall",true,"west",true))
local GI=require("CML_GuideImport")
local personal=assert(GI.personalRegion(Manager.getPacks()[1],"west"))
local copied=assert(Guide.identify(personal));assert(copied.kind=="canvas" and #copied.decoded.doc.items==1 and not copied.decoded.groups)
assert(not GI.personalRegion(Manager.getPacks()[1],"absent"))
assert(not GI.install(standard,{ok=true,pasteKind="guide",inputRaw=raw}))
local nextRaw=assert(Guide.encode(out,r.source,standard:gsub("Door","Gate"),"west"))
local function update(text,expected)
    return Manager.importFromJson(text,{allowOverwrite=true,expectedFilename=file,expectedOriginalRaw=expected})
end
assert(not Manager.importFromJson(nextRaw))
local oldLimit=Schema.LIMITS.MAX_TOTAL_INPUT_CHARS
Schema.LIMITS.MAX_TOTAL_INPUT_CHARS=#nextRaw-1;assert(not update(nextRaw,raw));Schema.LIMITS.MAX_TOTAL_INPUT_CHARS=oldLimit
local oldSymbols=Schema.LIMITS.MAX_TOTAL_SYMBOLS_BUDGET
Schema.LIMITS.MAX_TOTAL_SYMBOLS_BUDGET=2;assert(not update(nextRaw,raw));Schema.LIMITS.MAX_TOTAL_SYMBOLS_BUDGET=oldSymbols
for _,mode in ipairs({"candidate","lock","after","torn"}) do
    fail=mode;assert(not update(nextRaw,raw),mode);fail=nil;lock=nil
    Manager.reset();assert(Manager.reload(),mode);assert(Storage.readPack(file)==raw,mode)
    local active=Manager.getPack("mall");assert(active.guide and active.regions[1].symbols[1].text=="Door")
end
assert(update(nextRaw,raw));assert(Storage.readHistory(file,1)==raw)
assert(Manager.isPackEnabled("mall") and Manager.isRegionEnabled("mall","west"))
local restore=assert(Tools.restore(Manager.getPacks()[1],1));assert(restore.raw==raw and restore.canvasCount==2)
assert(update(restore.raw,nextRaw));assert(Storage.readPack(file)==raw)
assert(update(standard,raw));assert(not Manager.getPack("mall").guide)
assert(update(raw,standard));assert(Manager.getPack("mall").guide)
local saved=files[file];assert(file=="mall.json",file);fail="changed";assert(not update(nextRaw,raw));fail=nil
assert(files[file]==standard);files[file]=saved;assert(Manager.reload())
assert(Manager.deleteFilePack("mall",Manager.getPacks()[1]));assert(not Manager.getPack("mall") and not files[file])
print("Managed guide validation, locking, interrupted activation, recovery and whole-version restore passed")
