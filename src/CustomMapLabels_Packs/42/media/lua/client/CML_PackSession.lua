-- In-memory pack editing sessions. This module never creates native map
-- symbols and never owns an editing_lock.json file.
local Json = require("CML_Json")
local Model = require("CML_CanvasModel")
local Geometry = require("CML_CanvasGeometry")
local PackManager = require("CML_PackManager")
local Guide = require("CML_Guide")
local Visibility = require("CML_MapVisibility")
local Layout = require("CML_TextLayout")
local translate = require("CML_GlyphFallback").translate

local Session = {}
local sequence = 0
local activeSessions = setmetatable({}, {__mode="k"})

local function finite(n) return type(n)=="number" and n==n and math.abs(n)<math.huge end

local function localizedName(nameObj, fallback)
    if type(nameObj)=="string" and nameObj~="" then return nameObj end
    if type(nameObj)=="table" then
        local cn=false
        if Translator and type(Translator.getLanguage)=="function" then
            local ok,lang=pcall(function()
                local l=Translator.getLanguage()
                return l and l:name() or ""
            end)
            if ok and type(lang)=="string" then
                local up=lang:upper()
                cn=(up=="CN" or up=="ZH" or up=="CH")
            end
        end
        if cn then return nameObj.cn or nameObj.en or tostring(fallback or "") end
        return nameObj.en or nameObj.cn or tostring(fallback or "")
    end
    return tostring(fallback or "")
end

local function computeEditBounds(doc, region)
    local x1,y1,x2,y2=math.huge,math.huge,-math.huge,-math.huge
    local found=false
    for _,item in ipairs(doc and doc.items or {}) do
        local a,b,c,d
        if item.kind=="text" or item.kind=="note" or item.kind=="icon" then
            if finite(item.x) and finite(item.y) then
                a,b,c,d=item.x,item.y,item.x,item.y
                if item.leader and finite(item.leader.x) and finite(item.leader.y) then
                    a,b=math.min(a,item.leader.x),math.min(b,item.leader.y)
                    c,d=math.max(c,item.leader.x),math.max(d,item.leader.y)
                end
            end
        else
            a,b,c,d=Geometry.bounds(item)
        end
        if finite(a) and finite(b) and finite(c) and finite(d) then
            x1,y1,x2,y2=math.min(x1,a),math.min(y1,b),math.max(x2,c),math.max(y2,d)
            found=true
        end
    end
    if found then
        return {x1=x1-600,y1=y1-600,x2=x2+600,y2=y2+600}
    end
    local center=region and region.scope and region.scope.center
    if center and finite(center.x) and finite(center.y) then
        return {x1=center.x-600,y1=center.y-600,x2=center.x+600,y2=center.y+600}
    end
    return nil
end

local function centerOutsideBounds(ui, bounds)
    local api=ui and ui.mapAPI
    if not api or not bounds or type(api.centerOn)~="function" then return end
    local inside=false
    if type(api.uiToWorldX)=="function" and type(api.uiToWorldY)=="function" and (ui.width or 0)>0 and (ui.height or 0)>0 then
        local ok,wx,wy=pcall(function() return api:uiToWorldX(ui.width*.5,ui.height*.5),api:uiToWorldY(ui.width*.5,ui.height*.5) end)
        if ok and finite(wx) and finite(wy) then
            inside=wx>=bounds.x1 and wx<=bounds.x2 and wy>=bounds.y1 and wy<=bounds.y2
        end
    end
    if not inside then
        pcall(function() api:centerOn((bounds.x1+bounds.x2)*.5,(bounds.y1+bounds.y2)*.5) end)
    end
end

local function clone(v)
    if type(v) ~= "table" then return v end
    local out = {}
    if Json.getContainerType and Json.getContainerType(v) == "array" then Json.array(out) end
    for k, x in pairs(v) do out[k] = clone(x) end
    return out
end

local function nextToken()
    sequence = sequence + 1
    local stamp = type(getTimestampMs) == "function" and getTimestampMs() or sequence
    return "pack-session:" .. tostring(sequence) .. ":" .. tostring(stamp)
end

local function safeId(value, fallback)
    local s = tostring(value or fallback or "item")
    s = s:gsub("[^A-Za-z0-9_.:%-]", "_")
    if s == "" then s = fallback or "item" end
    return s:sub(1, 90)
end

local function packEntry(packId)
    if type(PackManager.getPacks) == "function" then
        for _, entry in ipairs(PackManager.getPacks() or {}) do
            if entry.packId == packId then return entry end
        end
    end
    local pack, source, sourceId = PackManager.getPack(packId)
    if not pack then return nil end
    return {packId=packId, pack=pack, source=source, sourceId=sourceId}
end

local function isGuide(pack)
    return type(pack) == "table" and (pack.guide == true or type(pack.guide) == "table" or pack.kind == "guide")
end

local function color(sym)
    return {r=sym.r or 0, g=sym.g or 0, b=sym.b or 0, a=sym.a == nil and 1 or sym.a}
end

local function symbolStyle(sym, kind)
    local style = {
        ink=color(sym), scale=sym.scale or 1, rotation=sym.rotation or 0,
        anchorX=sym.anchorX == nil and .5 or sym.anchorX,
        anchorY=sym.anchorY == nil and .5 or sym.anchorY,
        matchPerspective=sym.matchPerspective == true,
        minZoom=sym.minZoom or 0, maxZoom=sym.maxZoom or 24,
        fixedSize=sym.applyZoom == false, visible=true,
    }
    if kind == "text" then
        style.fontSize=sym.fontSize or 16
        if sym.fontId then style.fontId=sym.fontId end
    end
    return style
end

local function standardItem(sym, id)
    local kind = sym.kind == "texture" and "icon" or "text"
    local item = {id=id, kind=kind, x=sym.x, y=sym.y, style=symbolStyle(sym,kind)}
    if kind == "icon" then item.symbolId=sym.symbolId else item.text=sym.text end
    return item
end

local function itemToStandard(item)
    local style=item.style or {}
    local ink=style.ink or {r=0,g=0,b=0,a=1}
    local out={id=item.id,kind=item.kind=="icon" and "texture" or "text",x=item.x,y=item.y,
        r=ink.r or 0,g=ink.g or 0,b=ink.b or 0,a=ink.a == nil and 1 or ink.a,
        scale=style.scale or 1,rotation=style.rotation or 0,
        anchorX=style.anchorX == nil and .5 or style.anchorX,
        anchorY=style.anchorY == nil and .5 or style.anchorY,
        matchPerspective=style.matchPerspective == true,
        applyZoom=style.fixedSize ~= true,minZoom=style.minZoom or 0,maxZoom=style.maxZoom or 24}
    if item.kind=="icon" then out.symbolId=item.symbolId
    else out.text=item.text;out.layerID=style.layerID or "text-note" end
    return out
end

local function same(a,b) return (Json.encode(a) or "")== (Json.encode(b) or "") end

local function standardComparable(sym)
    local out={kind=sym.kind,x=sym.x,y=sym.y,r=sym.r or 0,g=sym.g or 0,b=sym.b or 0,
        a=sym.a == nil and 1 or sym.a,scale=sym.scale or 1,rotation=sym.rotation or 0,
        anchorX=sym.anchorX == nil and .5 or sym.anchorX,anchorY=sym.anchorY == nil and .5 or sym.anchorY,
        matchPerspective=sym.matchPerspective == true,applyZoom=sym.applyZoom ~= false,
        minZoom=sym.minZoom or 0,maxZoom=sym.maxZoom or 24}
    if sym.kind=="icon" or sym.kind=="texture" then out.kind="texture";out.symbolId=sym.symbolId
    else out.kind="text";out.text=sym.text;out.layerID=sym.layerID or "text-note" end
    return out
end

local function standardEqual(item,sym)
    return same(standardComparable(itemToStandard(item)),standardComparable(sym))
end

local function cleanStandardSymbol(sym)
    local clean={id=sym.id,kind=sym.kind,x=sym.x,y=sym.y,scale=sym.scale or 1,
        rotation=sym.rotation or 0,anchorX=sym.anchorX == nil and .5 or sym.anchorX,
        anchorY=sym.anchorY == nil and .5 or sym.anchorY,matchPerspective=sym.matchPerspective==true,
        applyZoom=sym.applyZoom~=false,minZoom=sym.minZoom or 0,maxZoom=sym.maxZoom or 24,
        r=sym.r or 0,g=sym.g or 0,b=sym.b or 0,a=sym.a == nil and 1 or sym.a}
    if sym.kind=="texture" or sym.kind=="icon" then clean.kind="texture";clean.symbolId=sym.symbolId
    else clean.kind="text";clean.text=sym.text;clean.layerID=sym.layerID or "text-note" end
    return clean
end

local function rawDiskRegionSymbols(entry,regionId)
    local rawText=entry and entry.rawText
    if type(rawText)~="string" or rawText=="" then return nil end
    local ok,dto=pcall(Json.decode,rawText)
    if not ok or type(dto)~="table" then return nil end
    if dto.format==Guide.FORMAT and type(dto.packJson)=="string" then
        local ok2,inner=pcall(Json.decode,dto.packJson)
        if not ok2 or type(inner)~="table" then return nil end
        dto=inner
    end
    for _,reg in ipairs(dto.regions or {}) do
        if reg.id==regionId and type(reg.symbols)=="table" then return reg.symbols end
    end
    return nil
end

local function addItem(doc,item)
    local ok,id=Model.add(doc,item)
    if ok then return id end
    return nil,id
end

local function makeDocument(entry,regionId)
    local pack=entry.pack
    local doc=Model.new("pack_"..safeId(entry.packId).."_"..safeId(regionId))
    if not doc then return nil,"invalid pack board id" end
    local meta={}
    local missingCount=0
    local hasStandardSymbols=false
    local region=pack.regionsById and pack.regionsById[regionId]
    if not region then return nil,"unknown regionId '"..tostring(regionId).."'" end
    local diskSymbols=rawDiskRegionSymbols(entry,regionId)
    local guide=pack.guide
    if guide and guide.doc then
        for _,sourceItem in ipairs(guide.doc.items or {}) do
            if guide.regionByItem[sourceItem.id]==regionId then
                local item=clone(sourceItem)
                local oldId=item.id
                item.id=safeId(item.id,"guide")
                if item.id~=oldId then item.id="guide_"..item.id end
                local newId,why=addItem(doc,item)
                if not newId then return nil,why end
                meta[newId]={origId=oldId,origIndex=#doc.items,origSnapshot=clone(sourceItem),guide=true,missing=false}
            end
        end
    end
    for index,sym in ipairs(region.symbols or {}) do
        hasStandardSymbols=true
        local disk=diskSymbols and diskSymbols[index]
        local raw=(type(disk)=="table" and disk.id==sym.id) and clone(disk) or cleanStandardSymbol(sym)
        local id="pack_"..safeId(sym.id,"symbol")
        local item=standardItem(sym,id)
        local newId,why=addItem(doc,item)
        if not newId then return nil,why end
        local missing=false
        if item.kind=="icon" and type(CML)=="table" and CML.Engine and CML.Engine.isTextureSymbolDefined then
            local ok,defined=pcall(CML.Engine.isTextureSymbolDefined,item.symbolId)
            missing=ok and defined==false or false
        end
        if missing then missingCount=missingCount+1 end
        meta[newId]={origId=sym.id,origIndex=index,origSnapshot=raw,missing=missing,guide=false,fromStandard=guide~=nil}
    end
    return doc,meta,missingCount,hasStandardSymbols
end

local function makeDiff(s)
    local added,modified,deleted={},{},{}
    local seen={}
    for _,item in ipairs(s.doc.items or {}) do
        local m=s.metaByItemId[item.id]
        if not m then added[#added+1]=clone(item)
        else
            seen[item.id]=true
            local current=m.guide and item or itemToStandard(item)
            if (m.guide and not same(current,m.origSnapshot)) or (not m.guide and not standardEqual(item,m.origSnapshot)) then
                modified[#modified+1]={before=clone(m.origSnapshot),after=clone(current),id=item.id}
            end
        end
    end
    for id,m in pairs(s.metaByItemId) do
        if not seen[id] then deleted[#deleted+1]=clone(m.origSnapshot) end
    end
    local out={ok=true,complete=true,added=#added,modified=#modified,deleted=#deleted,
        addedItems=added,modifiedItems=modified,deletedItems=deleted,preservedMissing=s.missingCount or 0,
        upgraded=s.upgraded==true,derived=s.targetPackId~=s.originalPackId,
        missingPersonalCount=0,outOfBoundsCount=0,untrackableCount=0,readErrorCount=0}
    out.sig=Json.encode({added=added,modified=modified,deleted=deleted,upgraded=out.upgraded,derived=out.derived}) or tostring(s.doc.revision)
    return out
end

local function rawPack(pack,packId)
    local required=pack.requiredIconMods and clone(pack.requiredIconMods) or Json.array({})
    if Json.getContainerType and Json.getContainerType(required)~="array" then
        local normalized=Json.array({})
        for _,entry in ipairs(required) do normalized[#normalized+1]=clone(entry) end
        required=normalized
    end
    local out={schemaVersion=pack.schemaVersion or 1,packId=packId,name=clone(pack.name),author=pack.author or "",
        version=pack.version or "1.0.0",defaultEnabled=pack.defaultEnabled==true,requiredIconMods=required,regions={}}
    for _,region in ipairs(pack.regions or {}) do
        local scope=clone(region.scope) or {}
        local modIds=scope.modIds and clone(scope.modIds) or Json.array({})
        if Json.getContainerType and Json.getContainerType(modIds)~="array" then
            local normalized=Json.array({})
            for _,entry in ipairs(modIds) do normalized[#normalized+1]=entry end
            modIds=normalized
        end
        scope.modIds=modIds
        local r={id=region.id,name=clone(region.name),defaultEnabled=region.defaultEnabled==true,scope=scope,symbols={}}
        for _,sym in ipairs(region.symbols or {}) do
            r.symbols[#r.symbols+1]=cleanStandardSymbol(sym)
        end
        out.regions[#out.regions+1]=r
    end
    return out
end

local function applyStandard(s)
    local out=rawPack(s.pack,s.targetPackId)
    local region
    for _,r in ipairs(out.regions) do if r.id==s.regionId then region=r end end
    if not region then return nil,"unknown region" end
    local items={}
    for _,item in ipairs(s.doc.items or {}) do
        local m=s.metaByItemId[item.id]
        local sym
        if m and standardEqual(item,m.origSnapshot) then sym=clone(m.origSnapshot)
        else
            sym=itemToStandard(item)
            if m and m.origId then sym.id=m.origId end
            if not sym.id then sym.id="item_"..tostring(#items+1) end
        end
        items[#items+1]=sym
    end
    region.symbols=items
    return Json.encode(out)
end

local function guideRaw(s)
    local g=s.pack.guide
    if g and g.doc then
        local full=Model.clone(g.doc)
        local currentByOrig,newItems={},{}
        for _,item in ipairs(s.doc.items or {}) do
            local m=s.metaByItemId[item.id]
            if m and m.guide and m.origId then
                local copy=clone(item)
                copy.id=m.origId
                currentByOrig[m.origId]=copy
            else
                newItems[#newItems+1]=clone(item)
            end
        end
        local keep,regionMap={},Json.object()
        for _,original in ipairs(g.doc.items or {}) do
            local rid=g.regionByItem[original.id]
            if rid==s.regionId then
                local replacement=currentByOrig[original.id]
                if replacement then
                    keep[#keep+1]=replacement
                    regionMap[replacement.id]=rid
                end
            else
                keep[#keep+1]=clone(original)
                if rid then regionMap[original.id]=rid end
            end
        end
        for _,item in ipairs(newItems) do
            keep[#keep+1]=item
            regionMap[item.id]=s.regionId
        end
        full.items=keep
        local packJson=g.packJson
        if s.targetPackId~=s.originalPackId or s.regionHasStandardSymbols then
            local dto=Json.decode(packJson)
            if dto then
                dto.packId=s.targetPackId
                if s.regionHasStandardSymbols then
                    for _,r in ipairs(dto.regions or {}) do
                        if r.id==s.regionId then r.symbols=Json.array({}) end
                    end
                end
                packJson=Json.encode(dto)
            end
        end
        return Guide.encode(full,g.source,packJson,regionMap)
    end
    local base=rawPack(s.pack,s.targetPackId)
    for _,r in ipairs(base.regions or {}) do
        if r.id==s.regionId then r.symbols=Json.array({}) end
    end
    return Guide.encode(s.doc,nil,Json.encode(base),s.regionId)
end

function Session.open(ui,packId,regionId,opts)
    if not ui or type(packId)~="string" or type(regionId)~="string" then return nil,"invalid pack session" end
    opts=opts or {}
    local entry=packEntry(packId)
    if not entry or not entry.pack then return nil,"unknown packId: "..packId end
    if opts.expectedSource and tostring(opts.expectedSource)~=tostring(entry.source or "") then return nil,"pack source changed while opening draft" end
    if opts.expectedSourceId and tostring(opts.expectedSourceId)~=tostring(entry.sourceId or "") then return nil,"pack source identity changed while opening draft" end
    local doc,meta,missingCount,hasStandardSymbols=makeDocument(entry,regionId)
    if not doc then return nil,meta end
    local guide=isGuide(entry.pack)
    local region=entry.pack.regionsById and entry.pack.regionsById[regionId]
    local editBounds=computeEditBounds(doc,region)
    local regionLabel=localizedName(region and region.name,regionId)
    local s={ui=ui,pack=entry.pack,packId=packId,regionId=regionId,regionLabel=regionLabel,editBounds=editBounds,
        source=entry.source or "",sourceId=entry.sourceId or "",
        rawSnapshot=entry.rawText,generation=entry.generation,originalPackId=packId,
        targetPackId=entry.source=="api" and (packId.."_local") or packId,standardOnly=not guide,upgraded=false,
        regionHasStandardSymbols=hasStandardSymbols==true,
        doc=doc,metaByItemId=meta,missingCount=missingCount or 0,dirty=false,active=true,token=nextToken(),packSession=true}
    if PackManager.setSessionHiddenRegion(ui,packId,regionId,s.token)~=true then return nil,"could not hide pack region" end
    local Runtime=require("CML_CanvasRuntime")
    local called,state,why=pcall(Runtime.attachPackSession,ui,s)
    if not called or not state then
        PackManager.clearSessionHiddenRegion(ui,s.token)
        return nil,called and (why or "canvas unavailable") or tostring(state)
    end
    s.state=state
    activeSessions[ui]=s
    if opts.focusUid then
        local wanted=tostring(opts.focusUid)
        local focused=nil
        for _,item in ipairs(doc.items or {}) do
            local itemMeta=meta[item.id]
            local orig=itemMeta and tostring(itemMeta.origId or "") or ""
            local qualified=orig~="" and (packId.."/"..regionId.."/"..orig) or ""
            if item.id==wanted or (orig~="" and (orig==wanted or qualified==wanted or wanted:sub(-(#orig+1))=="/"..orig)) then
                focused=item;break
            end
        end
        if focused and state.controller then
            state.controller:setSelection({focused.id},focused.id)
            if focused.x and focused.y and ui.mapAPI and ui.mapAPI.centerOn then
                pcall(function() ui.mapAPI:centerOn(focused.x,focused.y) end)
            end
            local Props=require("CML_CanvasProperties")
            pcall(function() Props.open(ui,state.controller) end)
            s.focusedItemId=focused.id
        end
    elseif editBounds then
        centerOutsideBounds(ui,editBounds)
    end
    return s
end

function Session.renderOverlay(ui)
    local s=Session.get(ui)
    if not s or not s.active or not s.editBounds then return end
    if Visibility.paused(ui) or Visibility.hidden(ui) then return end
    if ui._cmlPackDiffReview or ui._cmlPackGuidePreview then return end
    local api=ui.mapAPI
    if not api or type(api.worldToUIX)~="function" or type(api.worldToUIY)~="function" then return end
    local eb=s.editBounds
    local corners={
        {x=api:worldToUIX(eb.x1,eb.y1),y=api:worldToUIY(eb.x1,eb.y1)},
        {x=api:worldToUIX(eb.x2,eb.y1),y=api:worldToUIY(eb.x2,eb.y1)},
        {x=api:worldToUIX(eb.x2,eb.y2),y=api:worldToUIY(eb.x2,eb.y2)},
        {x=api:worldToUIX(eb.x1,eb.y2),y=api:worldToUIY(eb.x1,eb.y2)},
    }
    local minX,minY,maxX,maxY=math.huge,math.huge,-math.huge,-math.huge
    local valid=true
    for _,pt in ipairs(corners) do
        if not finite(pt.x) or not finite(pt.y) then valid=false;break end
        minX,minY=math.min(minX,pt.x),math.min(minY,pt.y)
        maxX,maxY=math.max(maxX,pt.x),math.max(maxY,pt.y)
    end
    if not valid then return end
    if type(ui.drawLine)=="function" then
        for i=1,4 do
            local a,b=corners[i],corners[(i%4)+1]
            ui:drawLine(nil,a.x,a.y,b.x,b.y,2.0,0.88,0.96,0.72,0.22)
        end
    end
    if s.regionLabel and s.regionLabel~="" and UIFont and type(ui.drawRect)=="function" and (type(ui.drawText)=="function" or type(ui.drawTextZoomed)=="function") then
        local font=UIFont.Small
        local text=s.regionLabel
        if type(getText)=="function" then
            local ok,tr=pcall(translate,"UI_CML_Pack_EditBoundsTag",s.regionLabel)
            if ok and type(tr)=="string" and tr~="UI_CML_Pack_EditBoundsTag" then text=tr end
        end
        local fh=Layout.getFontHeight(font)
        local padX,padY=8,4
        local maxW=math.max(80,(ui.width or 1280)-32)
        local label=Layout.truncateText(font,text,maxW-padX*2)
        local w=Layout.measureTextWidth(font,label)+padX*2
        local h=fh+padY*2
        local topLimit=10
        local bar=ui._cmlCanvasToolbar
        if bar and bar.y and bar.height and not Visibility.hidden(bar) then
            topLimit=math.max(topLimit,bar.y+bar.height+8)
        end
        if maxX>=0 and minX<=(ui.width or 0) and maxY>=0 and minY<=(ui.height or 0) then
            local tx=math.max(10,math.min((ui.width or w+10)-w-10,math.floor(minX+8)))
            local ty=math.max(topLimit,math.min((ui.height or h+10)-h-10,math.floor(minY+8)))
            ui:drawRect(tx,ty,w,h,0.82,0.09,0.10,0.13)
            if type(ui.drawRectBorder)=="function" then
                ui:drawRectBorder(tx,ty,w,h,0.85,0.96,0.72,0.22)
            end
            if type(ui.drawTextZoomed)=="function" then
                ui:drawTextZoomed(label,tx+padX,ty+padY,1,0.99,0.86,0.52,1,font)
            else
                ui:drawText(label,tx+padX,ty+padY,0.99,0.86,0.52,1,font)
            end
        end
    end
end

function Session.get(ui) return ui and ui._cmlPackSession end
function Session.isEditing(ui) return Session.get(ui)~=nil end
function Session.diff(ui) local s=Session.get(ui);return s and makeDiff(s) or nil end

function Session.upgrade(ui)
    local s=Session.get(ui)
    if not s or not s.standardOnly then return false end
    s.standardOnly=false;s.upgraded=true
    if s.state then s.state.standardOnly=false;s.state.packMode="guide";s.state:changed() end
    local bar=ui and ui._cmlCanvasToolbar
    if bar then
        bar.standardOnly=false
        if bar.popup and bar.popup.kind=="iconCatalog" and bar.popup.closePanel then bar.popup:closePanel() end
    end
    local Props=require("CML_CanvasProperties")
    if Props.isOpen and Props.isOpen(ui) then Props.close(ui) end
    return true
end

local function sourceCurrent(s)
    return PackManager.sourceIsCurrent({packId=s.originalPackId,source=s.source,sourceId=s.sourceId,rawText=s.rawSnapshot,generation=s.generation})
end

function Session.commit(ui,opts)
    local s=Session.get(ui);if not s or not s.active then return false,"no active pack session" end
    opts=opts or {}
    if not sourceCurrent(s) then s.conflict=true;s.state.statusKey="UI_CML_Canvas_Conflict";return false,"source changed",makeDiff(s) end
    local d=makeDiff(s)
    if s.standardOnly then
        for _,item in ipairs(s.doc.items or {}) do
            if item.kind~="text" and item.kind~="icon" then return false,"standard package cannot store this object",d end
        end
    end
    local raw,rawWhy
    if s.pack.guide or s.upgraded then
        raw,rawWhy=guideRaw(s)
    else
        raw=applyStandard(s)
    end
    if not raw then return false,rawWhy or "could not serialize pack",d end
    local overwrite=s.source=="file" and s.targetPackId==s.originalPackId
    local importOpts={allowOverwrite=overwrite}
    if overwrite then importOpts.expectedFilename=s.sourceId;importOpts.expectedOriginalRaw=s.rawSnapshot
    else
        local filename,why=PackManager.chooseImportFilename(s.targetPackId)
        if not filename then return false,why,d end
        importOpts.expectedNewFilename=filename
    end
    local ok,why=PackManager.importFromJson(raw,importOpts)
    if not ok then s.conflict=true;return false,why,d end
    PackManager.clearSessionHiddenRegion(ui,s.token)
    s.active=false;s.dirty=false
    local Toolbar=require("CML_CanvasToolbar");local Props=require("CML_CanvasProperties")
    Props.close(ui);Toolbar.close(ui);ui._cmlPackSession=nil;ui._cmlCanvasRuntime=nil;activeSessions[ui]=nil
    local Runtime=require("CML_CanvasRuntime")
    if Runtime.restoreCloseBinding then Runtime.restoreCloseBinding(ui) end
    return true,nil,{diff=d,derived=not overwrite,targetPackId=s.targetPackId}
end

function Session.requestSave(ui)
    local s=Session.get(ui);if not s then return false end
    local Review=require("CML_PackDiffReview")
    return Review.open(s.state,makeDiff(s),function(copy)
        if copy then s.targetPackId=s.originalPackId.."_local" end
        return Session.commit(ui,{copy=copy})
    end,{target=s.source=="api" and s.targetPackId or s.sourceId,
        onDiscard=function() return Session.discard(ui,true) end})
end

function Session.save(ui,opts) return Session.requestSave(ui,opts) end

function Session.discard(ui,force)
    local s=Session.get(ui);if not s then return true end
    if s.dirty and not force then return false,"unsaved changes" end
    PackManager.clearSessionHiddenRegion(ui,s.token);s.active=false;activeSessions[ui]=nil
    local Toolbar=require("CML_CanvasToolbar");local Props=require("CML_CanvasProperties")
    Props.close(ui);Toolbar.close(ui);ui._cmlPackSession=nil;ui._cmlCanvasRuntime=nil
    local Runtime=require("CML_CanvasRuntime")
    if Runtime.restoreCloseBinding then Runtime.restoreCloseBinding(ui) end
    return true
end

function Session.close(ui,force)
    local s=Session.get(ui)
    if not s then return true end
    if force==true then return Session.discard(ui,true) end
    if s.dirty or (s.state and s.state.dirty) then
        if not ui._cmlPackDiffReview then Session.requestSave(ui) end
        return false,"unsaved changes"
    end
    return Session.discard(ui,false)
end
function Session.clearAll()
    local pending={}
    for ui in pairs(activeSessions) do pending[#pending+1]=ui end
    for _,ui in ipairs(pending) do Session.close(ui,true) end
end

return Session
