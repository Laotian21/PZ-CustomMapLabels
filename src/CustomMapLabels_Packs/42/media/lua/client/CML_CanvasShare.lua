-- Versioned sharing. No storage, UI, or world writes. Import receipts are local
-- state and are never accepted from a share or added to the editable board.
local Json=require("CML_Json")
local Model=require("CML_CanvasModel")
local Export=require("CML_CanvasExport")
local Schema=require("CML_PackSchema")
local Share={FORMAT="CML_COMBINED_SHARE_V1",FORMAT_V2="CML_COMBINED_SHARE_V2",FORMAT_V3="CML_COMBINED_SHARE_V3",FORMAT_V4="CML_COMBINED_SHARE_V4",FORMAT_V5="CML_COMBINED_SHARE_V5",MAX_CHARS=4*1024*1024}
local function keys(names)
    local set={}
    for k in names:gmatch("%S+") do set[k]=true end
    return set
end
local function only(v,set)
    if type(v)~="table" or v==Json.null or Json.getContainerType(v)=="array" then return false end
    for k in pairs(v) do if not set[k] then return false end end
    return true
end
-- Schema validates values and limits. Additionally reject extensions that the
-- runtime normalizer would ignore, since we distribute the original bytes.
local packKeys=keys("schemaVersion packId name author version defaultEnabled requiredIconMods regions")
local nameKeys=keys("en cn")
local modKeys=keys("modId workshopId name symbolIds")
local regionKeys=keys("id name defaultEnabled scope symbols")
local scopeKeys=keys("type modIds workshopId center")
local centerKeys=keys("x y")
local common="id kind x y scale rotation anchorX anchorY matchPerspective applyZoom minZoom maxZoom r g b a"
local symbolKeys={text=keys(common.." text layerID"),texture=keys(common.." symbolId")}
local function standardName(v) return type(v)=="string" or only(v,nameKeys) end
local function checkPack(raw)
    local limits=Schema.LIMITS
    if type(raw)~="string" or #raw>limits.MAX_FILE_CHARS then return nil,"invalid pack text" end
    local pack,err=Json.decode(raw,{maxLength=limits.MAX_FILE_CHARS,maxDepth=limits.MAX_JSON_DEPTH})
    if not pack then return nil,err or "invalid pack JSON" end
    local valid,why=Schema.validatePack(pack)
    if not valid then return nil,why end
    if not only(pack,packKeys) or not standardName(pack.name) then return nil,"nonstandard pack fields" end
    if pack.requiredIconMods and pack.requiredIconMods~=Json.null then
        for _,mod in ipairs(pack.requiredIconMods) do if not only(mod,modKeys) then return nil,"nonstandard icon mod fields" end end
    end
    for _,r in ipairs(pack.regions) do
        local center=r.scope.center
        if not only(r,regionKeys) or not standardName(r.name) or not only(r.scope,scopeKeys)
            or (center~=nil and center~=Json.null and not only(center,centerKeys)) then return nil,"nonstandard region fields" end
        for _,symbol in ipairs(r.symbols) do
            if not only(symbol,symbolKeys[symbol.kind]) then return nil,"nonstandard symbol fields" end
        end
    end
    return true
end
Share.checkPack=checkPack
local function combinedFormat(version)
    if version==5 then return Share.FORMAT_V5 end
    if version==3 then return Share.FORMAT_V3 end
    if version==4 then return Share.FORMAT_V4 end
    if version==2 then return Share.FORMAT_V2 end
    return Share.FORMAT
end
function Share.encode(doc,source,packJson)
    if packJson==nil then return Export.encode(doc,source) end
    local raw,envelope=Export.serialize(doc,source)
    if not raw then return nil,envelope end
    local valid,why=checkPack(packJson)
    if not valid then return nil,why end
    envelope.format=combinedFormat(envelope.version)
    envelope.packJson=packJson
    local data,e=Json.encode(envelope)
    if not data or #data>Share.MAX_CHARS then return nil,e or "combined share too large" end
    return data
end
local envelopeKeys=keys("format version canvas source groups packJson")
function Share.decode(raw)
    if type(raw)~="string" or #raw>Share.MAX_CHARS then return nil,"invalid share text" end
    -- The pack is a string. It does not increase the canvas nesting depth.
    local v,err=Json.decode(raw,{maxLength=Share.MAX_CHARS,maxDepth=Export.MAX_DEPTH})
    if not only(v,envelopeKeys) or not Export.formatFor(v.version) then return nil,err or "invalid share envelope" end
    local packJson=v.packJson
    local canvasFormat=Export.formatFor(v.version)
    if v.format==combinedFormat(v.version) then
        local valid,why=checkPack(packJson)
        if not valid then return nil,why end
        v.format=canvasFormat;v.packJson=nil
        raw=Json.encode(v)
    elseif v.format~=canvasFormat or packJson~=nil then return nil,"invalid share format" end
    local doc,source=Export.validateEnvelope(v,raw)
    if not doc then return nil,source end
    return {doc=doc,source=source,groups=source and source.groups,packJson=packJson}
end
local function allocate(used,prefix,original,limit)
    local base=(prefix..original):sub(1,limit)
    local id,n=base,1
    while used[id] or id==original do
        n=n+1
        local suffix="_"..tostring(n)
        id=base:sub(1,limit-#suffix)..suffix
    end
    used[id]=true
    return id
end
local function indexLayers(doc)
    local layers={}
    for _,l in ipairs(doc.layers or {}) do layers[l.id]=l end
    return layers
end
local function selected(doc,region)
    if not region then return {} end
    local report,err=Export.inspect(doc,region,{includeHidden=true})
    if not report then return nil,err end
    local ids={}
    for _,item in ipairs(report.included) do ids[item.id]=true end
    local crossed={}
    for _,item in ipairs(report.crossed) do crossed[item.id]=true end
    return ids,nil,crossed
end
-- Keep the first receipt under its original key for legacy shares. A batch
-- may allocate several IDs in one revision, then undo can free those IDs.
-- '~' is reserved for local receipt keys and cannot occur in a source ID.
local function mappingKey(receipt,meta)
    local id=meta.sourceId
    local first=receipt.items[id]
    if first and first.generation~=meta.generation then
        return id.."~"..string.format("%.0f",meta.generation or 0)
    end
    return id
end
local function checkReceipt(receipt,dest,source)
    if type(receipt)~="table" or not source or receipt.boardId~=source.boardId or receipt.destination~=dest.boardId
        or type(receipt.items)~="table" or type(receipt.layers)~="table" or type(receipt.revision)~="number"
        or type(receipt.localRevision)~="number" or not (dest.revision>=receipt.localRevision) or not (source.revision>=receipt.revision) then return nil,"missing, unrelated or stale source" end
    local seen={}
    for id,v in pairs(receipt.items) do
        if type(id)~="string" or type(v)~="table" or type(v.localId)~="string" or seen[v.localId]
            or type(v.revision)~="number" or type(v.baseline)~="string" then return nil,"invalid import receipt" end
        if v.order~=nil and (type(v.order)~="number" or not (v.order>=1 and v.order<=Model.MAX_ITEMS)
            or v.order~=math.floor(v.order)) then return nil,"invalid import order" end
        seen[v.localId]=true
    end
    local mapped={}
    for id,v in pairs(receipt.layers) do
        if type(id)~="string" or type(v)~="string" or mapped[v] then return nil,"invalid layer mapping" end
        mapped[v]=true
    end
    return true
end
-- Keep at most one board's scalar hints, never item references, text or
-- receipts. A stale hint can only cause a miss: the full current content
-- must still match the exact receipt bytes, including identity and layer.
local hintBoard,stampHints,hintCount
local function locallyEdited(item,old)
    local hint=stampHints[item.id]
    local candidate=item
    if hint then
        candidate={}
        for k,v in pairs(item) do candidate[k]=v end
        candidate.groupId,candidate.locked,candidate.revision=hint.groupId,hint.locked,hint.revision
    end
    local encoded=Json.encode(candidate)
    if encoded==old.baseline then return false end
    local baseline=Json.decode(old.baseline,{maxDepth=8,maxLength=Model.MAX_CHARS})
    if not Model.validateItem(baseline) then return true end
    if not hint then
        if hintCount>=Model.MAX_ITEMS then stampHints={};hintCount=0 end
        hintCount=hintCount+1
    end
    stampHints[item.id]={groupId=baseline.groupId,locked=baseline.locked,revision=baseline.revision}
    -- Only the detached receipt decode is mutable, even on a cache miss.
    baseline.groupId,baseline.locked,baseline.revision=item.groupId,item.locked,item.revision
    return Json.encode(baseline)~=(hint and Json.encode(item) or encoded)
end
-- Revisions alone cannot tell whether a neighbour was reordered locally.
-- Only permute slots in a fully represented layer with a known local order.
local function orderPlan(dest,incoming,source,receipt,positions,layers,region,inScope,localScope)
    if hintBoard~=dest.boardId then hintBoard,stampHints,hintCount=dest.boardId,{},0 end
    local groups,rank,counts,edited={},{},{},{}
    for _,item in ipairs(dest.items) do
        local layer=item.layerId or "default"
        counts[layer]=(counts[layer] or 0)+1
        rank[item.id]=counts[layer]
    end
    for i,item in ipairs(incoming.items) do
        local layer=item.layerId or "default"
        local mapped=receipt.layers[layer]
        local meta=source.items[i]
        local key=mappingKey(receipt,meta)
        local old=receipt.items[key]
        local pos=old and positions[old.localId]
        local current=pos and dest.items[pos]
        if current then edited[current.id]=locallyEdited(current,old) end
        if mapped then
            local g=groups[layer] or {ids={},last=0,fixed=0,known=0}
            groups[layer]=g
            g.ids[#g.ids+1]=key
            if region and (not inScope[item.id] or (current and not localScope[current.id])) then g.unsafe=true end
            if not old then
                g.added=true
            elseif not current or current.layerId~=mapped then
                g.unsafe=true
            else
                g.known=g.known+1
                if g.added or pos<g.last then g.changed=true end
                g.last=pos
                if current.locked or old.order~=rank[current.id] or meta.revision<old.revision or edited[current.id] then g.unsafe=true end
                -- Unchanged neighbours must retain their relative order.
                if meta.revision==old.revision then
                    if pos<g.fixed then g.unsafe=true end
                    g.fixed=pos
                end
            end
        end
    end
    local reorder=false
    for layer,g in pairs(groups) do
        local mapped=receipt.layers[layer]
        local l=layers[mapped]
        g.partial=g.known~=(counts[mapped] or 0)
        if g.changed then
            g.conflict=g.unsafe or g.partial or not l or l.locked or l.visible==false
            if not g.conflict then reorder=true end
        end
    end
    return groups,counts,edited,reorder
end
local function applyOrder(out,nextReceipt,groups)
    local slots,items={},{}
    for i,item in ipairs(out.items) do
        local layer=item.layerId or "default"
        local list=slots[layer] or {}
        slots[layer]=list;list[#list+1]=i
        items[item.id]=item
    end
    for layer,g in pairs(groups) do
        if g.changed and not g.conflict then
            local list=slots[nextReceipt.layers[layer]]
            for i,id in ipairs(g.ids) do
                local mapping=nextReceipt.items[id]
                out.items[list[i]]=items[mapping.localId]
                mapping.order=i
            end
        end
    end
end
-- A group is created only from successful additions in this transaction.
-- Existing objects keep their local group and lock state during every merge.
local function restoreGroups(dest,manifest,added,receipt,report)
    report.groupsCreated,report.groupsSkipped=0,0
    if not manifest then return end
    local used,index={},1
    for _,item in ipairs(dest.items) do if item.groupId then used[item.groupId]=true end end
    for _,group in ipairs(manifest) do
        local complete=true
        for _,id in ipairs(group.members) do
            if not added[id] then complete=false;break end
        end
        if complete then
            while used["group_"..index] do index=index+1 end
            local localId="group_"..index;index=index+1
            for _,id in ipairs(group.members) do
                local entry=added[id]
                entry.item.groupId=localId
                receipt.items[entry.key].baseline=Json.encode(entry.item)
            end
            report.groupsCreated=report.groupsCreated+1
        else report.groupsSkipped=report.groupsSkipped+1 end
    end
end
-- Never infer a deletion from absence. A partial share may omit other layers,
-- crossing objects or hidden content. Compare exact local snapshots as edits
-- can also occur through tools which advance only the board revision.
local function apply(dest,decoded,receipt,region,receipts)
    local valid,err=Model.validate(dest)
    if not valid then return nil,err end
    if type(decoded)~="table" then return nil,"invalid decoded share" end
    local raw,why=Share.encode(decoded.doc,decoded.source,decoded.packJson)
    if not raw then return nil,why end
    local incoming,source=decoded.doc,decoded.source
    -- Encoding freezes personal fonts on a detached copy. A caller may
    -- also pass a pre-decoded table, which must already be portable.
    for _,item in ipairs(incoming.items) do
        if item.style and item.style.fontId=="@follow" then return nil,"invalid shared font" end
    end
    if receipt~=nil then
        local ok,e=checkReceipt(receipt,dest,source)
        if not ok then return nil,e end
    end
    local inScope,e,inCross=selected(incoming,region)
    if not inScope then return nil,e end
    local localScope,scopeError,localCross=selected(dest,region)
    if not localScope then return nil,scopeError end
    local out=Model.clone(dest)
    if not out.layers then out.layers=Model.new(out.boardId).layers end
    local layers=indexLayers(out)
    local created={}
    local sourceLayers=indexLayers(incoming)
    local used,positions={},{}
    for i,v in ipairs(out.items) do used[v.id]=true;positions[v.id]=i end
    -- Deleted local objects retain their IDs in the receipt. Never assign a
    -- later addition to a missing mapping, including after a seed change.
    local layerIds={}
    for id in pairs(layers) do layerIds[id]=true end
    local function reserve(r)
        for _,v in pairs(r.items) do used[v.localId]=true end
        for _,id in pairs(r.layers) do layerIds[id]=true end
    end
    if receipt then reserve(receipt) end
    for _,r in pairs(receipts or {}) do reserve(r) end
    local nextReceipt=receipt and Model.clone(receipt) or {destination=dest.boardId,items={},layers={}}
    local groups,counts,edited,reorder={},{},{}
    if receipt then
        groups,counts,edited,reorder=orderPlan(dest,incoming,source,receipt,positions,layers,region,inScope,localScope)
    end
    if source then nextReceipt.boardId=source.boardId;nextReceipt.revision=source.revision end
    local report={added=0,updated=0,unchanged=0,conflicts=0,outside=0,crossing=0,details={},hasPack=decoded.packJson~=nil}
    local function record(action,id,reason)
        report[action]=report[action]+1
        report.details[#report.details+1]={action=action,sourceId=id,reason=reason}
    end
    local added={}
    local function importItem(i,item)
        local meta=source and source.items[i]
        local id=meta and meta.sourceId or item.id
        local key=meta and mappingKey(nextReceipt,meta) or id
        local old=nextReceipt.items[key]
        local pos=old and positions[old.localId]
        local current=pos and out.items[pos]
        if region and (not inScope[item.id] or (current and not localScope[current.id])) then
            local crossing=inCross[item.id] or (current and localCross[current.id])
            if crossing then report.crossing=report.crossing+1 end
            local reason=crossing and "crossing boundary" or (inScope[item.id] and "local outside" or "outside")
            return record("outside",id,reason)
        end
        local layerId=item.layerId or "default"
        local group=groups[layerId]
        if group and group.conflict then return record("conflicts",id,"unsafe layer order") end
        local mapped=nextReceipt.layers[layerId]
        if old then
            if not current then return record("conflicts",id,"locally removed") end
            if edited[current.id] then return record("conflicts",id,"local edits") end
            -- Changing a personal default can change the exported face
            -- without advancing the author's object revision.
            if meta.revision==old.revision and (item.kind=="text" or item.kind=="note") then
                local a,b=item.style or {},current.style or {}
                if a.fontId~=b.fontId or a.fontVersion~=b.fontVersion then
                    return record("conflicts",id,"font changed")
                end
            end
            if meta.revision<=old.revision then return record("unchanged",id,"no newer revision") end
        end
        -- apply() also accepts pre-decoded tables. Never trust editor flags
        -- from those callers, even if the wire decoder already removed them.
        local copy=Model.clone(item)
        copy.groupId,copy.locked=nil,nil
        if old then
            local currentLayer=layers[current.layerId or "default"]
            copy.groupId,copy.locked=current.groupId,current.locked
            copy.id,copy.layerId,copy.generation,copy.revision=current.id,mapped,current.generation,current.revision
            if group and not group.changed and Json.encode(copy)==Json.encode(current) then
                -- A partial view can conceal a reorder or a local-only
                -- lock/group stamp. Preserve the pending source revision
                -- until a later full view proves the order.
                if not group.partial then nextReceipt.items[key].revision=meta.revision end
                return record("unchanged",id,"same content")
            end
            if current.locked or (current.groupId and current.layerId~=mapped) then
                return record("conflicts",id,"protected item")
            end
            if currentLayer.locked or currentLayer.visible==false then return record("conflicts",id,"protected layer") end
        end
        if mapped then
            if not layers[mapped] or layers[mapped].locked or (layers[mapped].visible==false and not created[mapped]) then
                return record("conflicts",id,"missing or protected layer")
            end
        else
            mapped=allocate(layerIds,"import_",layerId,64)
            local layer=Model.clone(sourceLayers[layerId] or {visible=true})
            layer.id=mapped;layer.locked=false
            created[mapped]=true;layers[mapped]=layer
            nextReceipt.layers[layerId]=mapped
        end
        copy.id=old and old.localId or allocate(used,"import_",item.id,96)
        copy.layerId=mapped
        -- Imported items have a local creation revision, independent of the sender.
        if current then copy.generation=current.generation else copy.generation=out.revision+1 end
        out.revision=out.revision+1;copy.revision=out.revision
        out.items[pos or (#out.items+1)]=copy
        if meta then
            if not old and source.groups then added[item.id]={item=copy,key=key} end
            local order=old and old.order
            if not old then counts[mapped]=(counts[mapped] or 0)+1;order=counts[mapped]
            elseif current.layerId~=mapped then order=nil end
            nextReceipt.items[key]={localId=copy.id,revision=meta.revision,generation=meta.generation,baseline=Json.encode(copy),order=order}
        end
        record(old and "updated" or "added",id)
    end
    for i,v in ipairs(incoming.items) do importItem(i,v) end
    restoreGroups(dest,source and source.groups,added,nextReceipt,report)
    if reorder then applyOrder(out,nextReceipt,groups) end
    -- Item insertion order is independent of z-order. Preserve existing
    -- local layers and append only populated new layers in source order.
    for _,l in ipairs(incoming.layers or {{id="default"}}) do
        local mapped=nextReceipt.layers[l.id]
        if mapped and created[mapped] then out.layers[#out.layers+1]=layers[mapped] end
    end
    local encoded,reason=Model.encode(out)
    if not encoded then return nil,reason end
    nextReceipt.localRevision=out.revision
    return out,source and nextReceipt or nil,report
end
-- Success: detached document, local receipt (nil for legacy shares), preview.
-- Failure: nil, reason. The caller owns committing both document and pack.
function Share.copyInto(dest,decoded) return apply(dest,decoded,nil,nil) end
function Share.mergeInto(dest,decoded,receipt,region)
    if receipt==nil then return nil,"missing import receipt" end
    return apply(dest,decoded,receipt,region)
end
-- Session imports also reserve IDs owned by other sources, including
-- mappings whose local items or layers were deleted.
function Share.planImport(dest,decoded,receipts,mode,region)
    if mode=="copy" then
        local doc,receipt,report=apply(dest,decoded,nil,region,receipts)
        -- A subsequent copy is detached, even for previously unseen items.
        -- Only a merge can extend an existing source's mappings.
        if doc and receipt and receipts and receipts[receipt.boardId] then
            report.independentCopy=true
            return doc,nil,report
        end
        return doc,receipt,report
    end
    if mode~="merge" then return nil,"invalid import mode" end
    local source=decoded.source
    if type(source)~="table" or type(source.boardId)~="string" then return nil,"missing source" end
    local receipt=receipts[source.boardId]
    if not receipt then return nil,"missing import receipt" end
    return apply(dest,decoded,receipt,region,receipts)
end
function Share.preview(dest,decoded,receipt,region)
    local out,info,report=apply(dest,decoded,receipt,region)
    if not out then return nil,info end
    return report
end
return Share
