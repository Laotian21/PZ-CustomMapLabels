-- Pure decision layer for mixed standard-symbol and canvas exports.
-- Java wrappers are accepted only as transient inputs to confirmed(). They
-- never appear in a result. Stable revalidation data is process-local.
local Json=require("CML_Json")
local Model=require("CML_CanvasModel")
local Schema=require("CML_PackSchema")
local Store=require("CML_CanvasStore")
local Bridge=require("CML_NoteBridge")
local Renderer=require("CML_CanvasRenderer")
local Scale=require("CML_CanvasScale")
local Tracker=require("CML_SymbolTracker")
local Engine=require("CML_Engine")
local Preview={}

Preview.MAX_SYMBOLS=Schema.LIMITS.MAX_SYMBOLS_PER_PACK
Preview.MAX_TEXT=Schema.LIMITS.MAX_TEXT_LENGTH
Preview.MAX_ID=Schema.LIMITS.MAX_ID_LENGTH

local modes={guide=true,standard=true,simplify=true,board=true}
local stableRecords=setmetatable({},{__mode="k"})
local stableSerial=0
local recent={}
local function finite(v) return type(v)=="number" and v==v and v~=math.huge and v~=-math.huge end
local function clone(v) return Model.clone(v) end
local function text(v,n) return type(v)=="string" and #v>0 and #v<=n and not v:find("%c") end
local function id(v) return type(v)=="string" and #v>0 and #v<=Preview.MAX_ID and v:match("^[A-Za-z0-9_.:%-]+$")~=nil end
local function pair(v)
    if type(v)~="table" or v.kind~="native" or not text(v.key,2048) or not text(v.stamp,Model.MAX_CHARS)
        or v.private~=true or v.confirmed~=true then return end
    return v.key.."\31"..v.stamp
end
local function coordKey(x,y) return tostring(x).."\31"..tostring(y) end
local function link(v,generation)
    if type(v)~="table" or v.kind~="native" or not text(v.key,2048) or not text(v.stamp,Model.MAX_CHARS)
        or v.private~=true or v.confirmed~=true or type(v.generation)~="number"
        or v.generation~=generation then return end
    return pair(v)
end
local function currentAPI(ui)
    local ok,api=pcall(Engine._resolveMapSymbolsAPI,ui)
    return ok and api or nil
end
local function symbolWrapper(v)
    return v and (v.wrapper or v.sym)
end
local function sourceCopy(v)
    if not v then return end
    return {kind=v.kind,key=v.key,stamp=v.stamp,private=v.private==true,confirmed=v.confirmed==true}
end
local function pushLoss(list,field,reason,old,new)
    list[#list+1]={field=field,reason=reason or "unsupported",original=old,new=new}
end
local snapshotFields={
    id=true,kind=true,text=true,layerID=true,symbolId=true,x=true,y=true,r=true,g=true,b=true,a=true,
    hasColor=true,scale=true,rotation=true,anchorX=true,anchorY=true,matchPerspective=true,
    applyZoom=true,minZoom=true,maxZoom=true,
}
local function packSnapshot(v)
    local out={}
    for k in pairs(snapshotFields) do if v[k]~=nil then out[k]=v[k] end end
    return out
end
local function inRange(v,a,b) return finite(v) and v>=a and v<=b end
local function validateOutput(v)
    if v.kind~="text" and v.kind~="texture" then return nil,"invalid_kind" end
    if not finite(v.x) or v.x < -1000000 or v.x > 1000000
        or not finite(v.y) or v.y < -1000000 or v.y > 1000000 then return nil,"invalid_coordinate" end
    if v.kind=="text" then
        if type(v.text)~="string" or #v.text>Preview.MAX_TEXT or not Tracker.isTrackableText(v.text) then return nil,"text_too_long" end
        if not text(v.layerID or "text-note",Preview.MAX_ID) then return nil,"invalid_layer" end
    elseif not text(v.symbolId,128) then return nil,"invalid_symbol_id" end
    if not inRange(v.scale,0.000001,50) or not inRange(v.rotation,-360,360)
        or not inRange(v.anchorX,0,1) or not inRange(v.anchorY,0,1)
        or type(v.matchPerspective)~="boolean" or type(v.applyZoom)~="boolean"
        or not inRange(v.minZoom,0,24) or not inRange(v.maxZoom,0,24)
        or v.minZoom>v.maxZoom then return nil,"invalid_style" end
    for _,k in ipairs({"r","g","b","a"}) do if not inRange(v[k],0,1) then return nil,"invalid_color" end end
    return true
end
local allowedStyle={
    ink=true,color=true,r=true,g=true,b=true,a=true,alpha=true,scale=true,fontSize=true,referenceScale=true,
    rotation=true,anchorX=true,anchorY=true,matchPerspective=true,applyZoom=true,
    minZoom=true,maxZoom=true,fixedSize=true,
}

-- Convert one canvas text/icon to a standard-pack snapshot. No text is
-- truncated. Unsupported style features are returned as explicit losses.
function Preview.simplify(item,existingSnapshot,ui)
    if type(item)~="table" then return nil,"invalid_item" end
    if item.kind~="text" and item.kind~="note" and item.kind~="icon" then return nil,"unsupported_kind" end
    local base=type(existingSnapshot)=="table" and existingSnapshot or {}
    local s=type(item.style)=="table" and item.style or {}
    -- Missing canvas attributes follow the renderer, even for linked drafts
    -- whose author deliberately reset a previous native style.
    local anchor=item.kind=="icon" and .5 or 0
    local out={
        x=item.x,y=item.y,rotation=s.rotation or 0,
        anchorX=s.anchorX or anchor,anchorY=s.anchorY or anchor,
        matchPerspective=s.matchPerspective==true,applyZoom=s.fixedSize~=true,
        minZoom=s.minZoom or 0,maxZoom=s.maxZoom or 24,
    }
    if not finite(out.x) or not finite(out.y) then return nil,"invalid_coordinate" end
    local ink=Renderer.styleInk(s,true)
    out.r,out.g,out.b,out.a=ink.r,ink.g,ink.b,ink.a
    out.hasColor=true
    local world=Scale.current(ui)
    local api=ui and currentAPI(ui)
    local ratio=Scale.factor(s,world)
    out.scale=(s.scale or 1)/(out.applyZoom and (s.referenceScale or 1) or 1)
    local losses={}
    for k,v in pairs(s) do
        if not allowedStyle[k] then pushLoss(losses,k,"canvas_style_not_in_standard",v,nil) end
    end
    if item.kind=="icon" then
        out.kind="texture";out.symbolId=item.symbolId
        if item.symbolId==nil then return nil,"invalid_symbol_id" end
        -- The native layer may impose its own icon-scale limits.
        pushLoss(losses,"scale","estimated_icon_scale",s.scale or 1,out.scale)
    else
        out.kind="text"
        local raw=item.text
        if type(raw)~="string" or raw:gsub("[\r\n\t]",""):find("%c") then return nil,"invalid_text" end
        local normalized=raw:gsub("[\r\n\t]+"," "):match("^%s*(.-)%s*$")
        if #normalized>Preview.MAX_TEXT then return nil,"text_too_long" end
        if normalized~=raw then pushLoss(losses,"text","whitespace_normalized",raw,normalized) end
        out.text=normalized
        -- A canvas layer ID has no relationship to the native map style.
        out.layerID=base.layerID or "text-note"
        if not base.layerID and api and api.getDefaultTextLayerID then
            local ok,value=pcall(function() return api:getDefaultTextLayerID() end)
            if ok and value and value~="" then out.layerID=value end
        end
        local height=(s.fontSize or 16)*(s.scale or 1)*ratio
        if api and api.getTextLayoutHeight and api.getDisplayScale then
            local ok,unit=pcall(function()
                return api:getTextLayoutHeight(normalized,out.layerID)*api:getDisplayScale(out.layerID,1,out.applyZoom)
            end)
            if not ok or not finite(unit) or unit<=0 or (out.applyZoom and not world) then return nil,"invalid_style" end
            out.scale=height/unit
        else
            out.scale=out.scale*.666*(s.fontSize or 16)/16
            pushLoss(losses,"scale","estimated_scale",s.fontSize,out.scale)
        end
        if item.kind=="note" then pushLoss(losses,"kind","note_as_standard_text","note","text") end
        if item.leader then pushLoss(losses,"leader","leader_not_supported",item.leader,nil) end
        if item.numbered then pushLoss(losses,"numbered","numbering_not_supported",item.numbered,nil) end
    end
    table.sort(losses,function(a,b) return a.field<b.field end)
    local ok,why=validateOutput(out)
    if not ok then return nil,why end
    return out,losses
end

local function selectedLinks(ui,doc)
    local state=ui and ui._cmlCanvasRuntime
    local session=state and state.session
    local links=session and session.links
    local out={}
    if type(links)~="table" then return out end
    for _,item in ipairs(doc.items or {}) do
        local v=links[item.id]
        if v and v.generation==item.generation then out[item.id]=clone(v) end
    end
    return out
end

-- Revalidate selected wrappers in one symbol-API traversal. Only current
-- wrappers receive a source record. The returned map contains confirmed
-- links for selected canvas items and no Java objects.
function Preview.confirmed(ui,selectedSymbols,doc,linkedOnly)
    if type(selectedSymbols)~="table" or type(doc)~="table" then return nil,"invalid_confirmation" end
    local valid,why=Model.validate(doc);if not valid then return nil,why end
    local state=ui and ui._cmlCanvasRuntime
    if not state or state.controller.doc~=doc or state.session.doc~=doc or not Store.isCurrent(state.session) then
        return nil,"canvas_changed"
    end
    local api=currentAPI(ui);if not api then return nil,"symbols_unavailable" end
    local wanted={}
    for _,rec in ipairs(selectedSymbols) do
        local w=symbolWrapper(rec)
        if w then
            if wanted[w] then return nil,"duplicate_symbol_wrapper" end
            wanted[w]=rec
        end
    end
    local okCount,count=pcall(function() return api:getSymbolCount() end)
    if not okCount or type(count)~="number" or count<0 or count~=math.floor(count) then return nil,"symbols_unavailable" end
    local found,watch,cohorts={},{},{}
    local links=selectedLinks(ui,doc)
    local refs=state.session.nativeRefs or {}
    for id,linkValue in pairs(links) do
        local ref=refs[state.session.links[id]]
        if linkValue.kind=="native" and ref and ref.api==api and wanted[ref.sym] and ref.cohort then
            local snap=Bridge.readNative(api,ref.sym)
            if snap and snap.stamp==linkValue.stamp and snap.key==linkValue.key then
                local key=coordKey(snap.snapshot.x,snap.snapshot.y)
                watch[key]=true;cohorts[key]={}
            end
        end
    end
    -- Scan once for all selected locations. Only read full styles for a
    -- selected private note or another private note at the same exact point.
    local function coordinate(sym)
        if not sym:isUserDefined() or not sym:isText() or sym:isShared() then return end
        local x,y=sym:getWorldX(),sym:getWorldY()
        if finite(x) and finite(y) then return coordKey(x,y) end
    end
    for i=0,count-1 do
        local ok,sym=pcall(function() return api:getSymbolByIndex(i) end)
        if not ok or not sym then return nil,"symbols_changed" end
        local rec=wanted[sym]
        local good,key=pcall(coordinate,sym)
        if not good then return nil,"symbols_changed" end
        if (rec and not linkedOnly) or (key and watch[key]) then
            local live=key and Bridge.readNative(api,sym)
            if key and watch[key] then
                local cohort=cohorts[key]
                cohort[#cohort+1]={sym=sym,stamp=live and live.stamp or false}
            end
            if rec and live then
                local src={kind="native",key=live.key,stamp=live.stamp,private=true,confirmed=true}
                found[sym]={source=src,record=rec,coord=key}
            end
        end
    end
    local okAfter,after=pcall(function() return api:getSymbolCount() end)
    if not okAfter or after~=count then return nil,"symbols_changed" end
    for _,rec in ipairs(selectedSymbols) do rec.source=nil end
    for _,value in pairs(found) do value.record.source=value.source end
    local byPair={}
    for itemId,v in pairs(links) do
        local ref=refs[state.session.links[itemId]]
        local current=ref and ref.api==api and found[ref.sym]
        if v.kind=="native" and current and current.source.key==v.key and current.source.stamp==v.stamp
            and Bridge.sameCohort(ref.cohort,cohorts[current.coord]) then
            local p=pair(current.source)
            if p then
                byPair[p]=byPair[p] or {}
                byPair[p][#byPair[p]+1]=itemId
            end
        end
    end
    local out={}
    for p,ids in pairs(byPair) do
        if #ids==1 then
            local v=links[ids[1]]
            v.private,v.confirmed=true,true
            out[ids[1]]=v
        end
    end
    return out,doc.revision or 0
end

local function signature(mode,symbols,doc,links)
    local s={mode=mode,boardId=doc.boardId,revision=doc.revision,symbols={},items={}}
    for _,rec in ipairs(symbols) do
        local snap=rec.snapshot
        local src=rec.source
        s.symbols[#s.symbols+1]={id=rec.id,key=src and src.key,stamp=src and src.stamp,snapshot=packSnapshot(snap)}
    end
    for _,item in ipairs(doc.items or {}) do
        local v=links[item.id]
        s.items[#s.items+1]={id=item.id,generation=item.generation,revision=item.revision,item=clone(item),
            key=v and v.key,stamp=v and v.stamp}
    end
    return Json.encode(s) or ""
end
local function stableToken(mode,symbols,doc,links)
    stableSerial=stableSerial+1
    local token={id=stableSerial,mode=mode,boardId=doc.boardId,revision=doc.revision}
    -- Kahlua does not guarantee weak-key collection. Bound retained previews.
    local slot=stableSerial%4
    if recent[slot] then stableRecords[recent[slot]]=nil end
    recent[slot]=token
    stableRecords[token]=signature(mode,symbols,doc,links)
    return token
end
function Preview.matches(stable,args)
    if type(stable)~="table" or type(args)~="table" or not stableRecords[stable] then return false end
    local canvas=args.canvas or {}
    local doc=canvas.doc
    if type(doc)~="table" or (args.mode or "standard")~=stable.mode then return false end
    local links=canvas.linksById or args.linksById or {}
    local symbols={}
    for i,rec in ipairs(args.symbols or {}) do
        local rid=rec.id or ("symbol_"..tostring(i))
        local snap=type(rec.snapshot)=="table" and packSnapshot(rec.snapshot) or rec.snapshot
        if type(snap)=="table" then snap.id=rid end
        symbols[i]={id=rid,snapshot=snap,source=rec.source}
    end
    return stableRecords[stable]==signature(stable.mode,symbols,doc,links)
end

function Preview.make(args)
    if type(args)~="table" or not modes[args.mode or "standard"] then return nil,"invalid_mode" end
    local mode=args.mode or "standard"
    local symbols=args.symbols or {}
    if args.mode=="board" then symbols={} end
    local canvas=args.canvas or {}
    local doc=canvas.doc
    if type(symbols)~="table" or type(doc)~="table" then return nil,"invalid_input" end
    local valid,why=Model.validate(doc);if not valid then return nil,why end
    if #symbols>Preview.MAX_SYMBOLS then return nil,"symbol_limit" end
    local links=canvas.linksById or args.linksById or {}
    local recs,seen={},{}
    for i,rec in ipairs(symbols) do
        if type(rec)~="table" or type(rec.snapshot)~="table" then return nil,"invalid_symbol" end
        local rid=rec.id or ("symbol_"..tostring(i))
        if not id(rid) or seen[rid] then return nil,"duplicate_symbol_id" end
        seen[rid]=true
        local snap=packSnapshot(rec.snapshot);snap.id=rid
        local good=validateOutput(snap)
        if not good then return nil,"invalid_symbol" end
        recs[#recs+1]={id=rid,snapshot=snap,source=sourceCopy(rec.source),wrapper=rec.wrapper}
    end
    local symbolPairs, itemPairs={},{}
    for _,rec in ipairs(recs) do
        local p=pair(rec.source)
        if p then symbolPairs[p]=symbolPairs[p] or {};symbolPairs[p][#symbolPairs[p]+1]=rec end
    end
    local canvasItems={}
    for _,item in ipairs(doc.items) do
        canvasItems[#canvasItems+1]=item
        local v=links[item.id]
        local p=v and link(v,item.generation)
        if p then itemPairs[p]=itemPairs[p] or {};itemPairs[p][#itemPairs[p]+1]=item end
    end
    local merged,ambiguous=0,0
    local matchedPairs,byItem={},{}
    for p,ss in pairs(symbolPairs) do
        local ii=itemPairs[p]
        if ii and #ss==1 and #ii==1 then
            merged=merged+1;matchedPairs[p]={symbol=ss[1],item=ii[1]};byItem[ii[1]]=ss[1].snapshot
        elseif ii then
            ambiguous=ambiguous+#ss+#ii
        end
    end
    local standard,replacedSymbols,standardOriginalIndices={},{},{}
    local replacedAny=false
    for i,rec in ipairs(recs) do
        local snap=packSnapshot(rec.snapshot);snap.id=rec.id;standard[#standard+1]=snap
        standardOriginalIndices[#standardOriginalIndices+1]=i
    end
    local differences,skipped,generated,skippedItems= {},0,{},{}
    local function addGenerated(item,existing)
        local out,losses=Preview.simplify(item,existing,canvas.ui)
        if not out then
            if losses=="unsupported_kind" then
                skipped=skipped+1
                skippedItems[#skippedItems+1]={itemId=item.id,kind=item.kind,reason="unsupported_kind"}
                return
            end
            return nil,losses
        end
        local baseId="canvas_"..item.id
        baseId=baseId:gsub("[^A-Za-z0-9_.:%-]","_"):sub(1,Preview.MAX_ID)
        local candidate=baseId;local n=1
        while seen[candidate] do n=n+1;candidate=(baseId:sub(1,Preview.MAX_ID-#tostring(n)-1).."_"..n) end
        seen[candidate]=true;out.id=candidate;standard[#standard+1]=out
        standardOriginalIndices[#standardOriginalIndices+1]=false
        generated[#generated+1]=out
        if byItem[item] then replacedSymbols[existing.id]=true;replacedAny=true end
        -- A new drawing has no native snapshot. Compare its actual style
        -- against the encoded output, including any later zoom adjustment.
        local before=clone(existing or out)
        if not existing then
            before.id=nil
            before.text=item.text
            before.scale=(item.style or {}).scale or 1
        end
        differences[#differences+1]={itemId=item.id,symbolId=existing and existing.id,fromCanvas=not existing,
            original=before,new=clone(out),losses=losses}
    end
    if mode=="simplify" then
        for _,item in ipairs(doc.items) do
            local out,err=addGenerated(item,byItem[item] or (canvas.packOriginals and canvas.packOriginals[item.id]))
            if err then return nil,err end
        end
        if replacedAny then
            local keep,keepIndices={},{}
            for i,rec in ipairs(recs) do
                if not replacedSymbols[rec.id] then
                    local snap=packSnapshot(rec.snapshot);snap.id=rec.id;keep[#keep+1]=snap
                    keepIndices[#keepIndices+1]=i
                end
            end
            for _,item in ipairs(generated) do
                keep[#keep+1]=item
                keepIndices[#keepIndices+1]=false
            end
            standard,standardOriginalIndices=keep,keepIndices
        end
    end
    if mode=="guide" then
        local matched={}
        for _,p in pairs(matchedPairs) do matched[p.symbol.id]=true end
        local keep,keepIndices={},{}
        for i,rec in ipairs(recs) do
            if not matched[rec.id] then
                keep[#keep+1]=standard[i]
                keepIndices[#keepIndices+1]=i
            end
        end
        standard,standardOriginalIndices=keep,keepIndices
    end
    if #standard>Preview.MAX_SYMBOLS then return nil,"symbol_limit" end
    local oneSided=0
    -- Unrelated copies are never presented as a missing side of a pair.
    for p,ii in pairs(itemPairs) do if not symbolPairs[p] then oneSided=oneSided+#ii end end
    for p,ss in pairs(symbolPairs) do if not itemPairs[p] and args.associations and args.associations[p] then oneSided=oneSided+#ss end end
    local portableItems={}
    for _,item in ipairs(canvasItems) do
        if not args.transient then
            local copy=clone(item)
            copy.groupId,copy.locked,copy.generation=nil,nil,nil
            portableItems[#portableItems+1]=copy
        end
    end
    local result={
        standardItems=(mode=="board") and {} or standard,
        originalIndices=(mode=="board") and {} or standardOriginalIndices,
        canvasItems=(mode=="guide" or mode=="board") and portableItems or {},
        merged=merged,skipped=skipped,oneSided=oneSided,ambiguous=ambiguous,
        differences=differences,skippedItems=skippedItems,
        guideEligible=(mode=="guide" and merged>0 and ambiguous==0),
    }
    if not args.transient then result.stable=stableToken(mode,recs,doc,links) end
    return result
end

return Preview
