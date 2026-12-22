-- The only native write path. Confirm consumes a one-shot preview from the
-- same map, account, controller, player, selected item and live symbol wrapper.
local Bridge=require("CML_NoteBridge")
local Links=require("CML_NoteLinks")
local Json=require("CML_Json")
local Engine=require("CML_Engine")
local MapText=require("CML_MapText")
local Renderer=require("CML_CanvasRenderer")
local Tracker=require("CML_SymbolTracker")
local Exporter=require("CML_PackExporter")
local Store=require("CML_CanvasStore")
local Scale=require("CML_CanvasScale")
local Write={MAX=45}
local function canUse(u,api,edit)
    local panel=u.symbolsUI
    local player=panel and panel.character
    if not player or panel.symbolsAPI~=api or panel.currentTool or not CharacterTrait or not CharacterTrait.ILLITERATE
        or player:hasTrait(CharacterTrait.ILLITERATE)~=false or panel:canWrite()~=true
        or (edit and panel:canErase()~=true) then return end
    if getSpecificPlayer and getSpecificPlayer(panel.playerNum or 0)~=player then return end
    return player
end
-- Match the vanilla dialog's inventory tests. Use the available pen nearest
-- the canvas ink and show its exact colour before confirmation.
local function penColor(panel,style)
    local inv=panel.character:getInventory()
    local desired=Renderer.styleInk(style,true)
    local best,distance
    for _,info in ipairs(panel.colorButtonInfo) do
        if inv:containsTypeRecurse(info.item) or inv:containsTagRecurse(ItemTag.get(ResourceLocation.of(info.item))) then
            local color=info.colorInfo
            local r,g,b=color:getR(),color:getG(),color:getB()
            local d=(r-(desired.r or 0))^2+(g-(desired.g or 0))^2+(b-(desired.b or 0))^2
            if not distance or d<distance then best,distance={r=r,g=g,b=b,a=1},d end
        end
    end
    return best
end
local function renderedHeight(style,worldScale)
    local height=(style.fontSize or 16)*(style.scale or 1)
    if style.fixedSize then return height end
    local ref=style.referenceScale or 1
    if type(ref)~="number" or ref<=0 then return end
    if not worldScale then return style.referenceScale==nil and height or nil end
    return height*worldScale/ref
end
local function simplify(u,api,item,original)
    local s=item.style or {}
    local text=item.text:gsub("[\r\n\t]+"," "):match("^%s*(.-)%s*$")
    if not Tracker.isTrackableText(text) or text:find("%c") then return nil,"Invalid" end
    if #text>Write.MAX then return nil,"Long" end
    local ink=penColor(u.symbolsUI,s)
    if not ink then return nil,"Tools" end
    local layer=original and original.layerID or api:getDefaultTextLayerID()
    if not layer or layer=="" then return nil,"Changed" end
    local worldScale=Scale.current(u)
    local displayHeight=renderedHeight(s,worldScale)
    if not displayHeight then return nil,"Changed" end
    local applyZoom=s.fixedSize~=true
    local scale=.666*displayHeight/16
    if api.getTextLayoutHeight and api.getDisplayScale then
        local unit=api:getTextLayoutHeight(text,layer)*api:getDisplayScale(layer,1,applyZoom)
        if type(unit)~="number" or not (unit>0 and unit<math.huge) then return nil,"Changed" end
        scale=displayHeight/unit
    elseif original then
        local snap={}
        for k,v in pairs(original) do snap[k]=v end
        snap.sym=Links.reference(u,item.id).sym
        local base,why,height=require("CML_MapSources").toItem(u,snap)
        if not base then return nil,why or "Changed" end
        local st=base.style or {}
        local baseHeight=height or renderedHeight(st,worldScale)
        if not baseHeight or baseHeight<=0 then return nil,"Changed" end
        scale=original.scale*displayHeight/baseHeight
    end
    return {text=text,layerID=layer,x=item.x,y=item.y,r=ink.r,g=ink.g,b=ink.b,a=1,
        anchorX=s.anchorX or 0,anchorY=s.anchorY or 0,scale=math.max(.2,math.min(10,scale)),
        applyZoom=applyZoom,rotation=s.rotation or 0,matchPerspective=s.matchPerspective==true,minZoom=s.minZoom or 0,maxZoom=s.maxZoom or 24}
end
local function inspect(state,mode)
    local u,c=state.ui,state.controller
    local edit=mode=="write"
    if (not edit and mode~="new") or not u or u._cmlCanvasRuntime~=state or not Store.isCurrent(state.session)
        or Store.forDocument(c.doc)~=state.session or c.gesture or state.conflict or c:selectionCount()~=1 then return nil,"Changed" end
    if not Bridge.available(true) then return nil,"Editing" end
    local item=c:selected()
    if not c:canEditItem(item) or (item.kind~="text" and item.kind~="note") then return nil,"Layer" end
    local link=Links.get(u,item.id)
    if link and link.kind~="native" then return nil,"Local" end
    local api=Engine._resolveMapSymbolsAPI(u)
    local client=Exporter.clientMode()
    local player=api and canUse(u,api,edit)
    if not player or client==nil then return nil,"Tools" end
    local ref=Links.reference(u,item.id)
    local live,cohort
    if edit then
        if not link or not ref or api~=ref.api then return nil,"Reselect" end
        live=Bridge.readNative(api,ref.sym)
        if not live or live.stamp~=link.stamp then return nil,"Reselect" end
        cohort=Bridge.cohort(u,live)
        if not Bridge.sameCohort(cohort,ref.cohort) then return nil,"Reselect" end
    end
    local output,why=simplify(u,api,item,live and live.snapshot)
    if not output then return nil,why end
    return {mode=mode,session=state.session,controller=c,revision=c.doc.revision,item=item,player=player,client=client,
        source=live,ref=ref,api=api,ui=u,body=Json.encode(item),output=output,stamp=Json.encode(output),count=api:getSymbolCount()}
end
function Write.preview(state,mode)
    state.noteTicket=nil
    local ok,t,why=pcall(inspect,state,mode)
    if not ok then return nil,"Changed" end
    if not t then return nil,why end
    if not t.stamp or not t.body then return nil,"Changed" end
    state.noteTicket=t
    return t
end
function Write.cancel(state) state.noteTicket=nil end
local function matching(t,r)
    return t and r and t.session==r.session and t.controller==r.controller and t.revision==r.revision
        and t.item==r.item and r.player==t.player and t.client==r.client and t.api==r.api and t.ui==r.ui
        and t.body==r.body and t.ref==r.ref and t.count==r.count and t.stamp==r.stamp and Json.encode(t.output)==r.stamp
        and (not t.source or (r.source and r.source.sym==t.source.sym and r.source.stamp==t.source.stamp))
end
local function apply(sym,o,edit)
    if edit then sym:setPosition(o.x,o.y) end
    sym:setRGBA(o.r,o.g,o.b,o.a)
    sym:setAnchor(o.anchorX,o.anchorY)
    sym:setScale(o.scale);sym:setRotation(o.rotation)
    if sym.setApplyZoom then sym:setApplyZoom(o.applyZoom) end
    sym:setMatchPerspective(o.matchPerspective)
    sym:setMinZoom(o.minZoom);sym:setMaxZoom(o.maxZoom)
    if edit then sym:setTranslatedText(o.text) end
end
local function equal(a,b)
    if type(a)=="number" and type(b)=="number" then return math.abs(a-b)<=math.max(.00001,math.abs(b)*.0000001) end
    return a==b
end
local function verify(o,snap)
    for k,v in pairs(o) do if not equal(snap[k],v) then return false end end
    return true
end
local function target(t,sym,expected)
    if not sym or Engine._resolveMapSymbolsAPI(t.ui)~=t.api or not Store.isCurrent(t.session) then return end
    if t.api:getSymbolCount()~=expected then return end
    for i=0,expected-1 do if t.api:getSymbolByIndex(i)==sym then return Bridge.readNative(t.api,sym) end end
end
local function perform(t)
    local paused,_,restored=pcall(MapText.pause,t.ui)
    if not paused or restored==false then return end
    Engine.markDirty(false)
    local o=t.output
    local sym=t.source and t.source.sym
    local expected=t.count
    if not sym then
        local existing={}
        for i=0,expected-1 do existing[t.api:getSymbolByIndex(i)]=true end
        expected=expected+1
        sym=t.api:addTranslatedText(o.text,o.layerID,o.x,o.y)
        if not sym or existing[sym] then return end
        local new=target(t,sym,expected)
        if not new or new.snapshot.text~=o.text or not equal(new.snapshot.x,o.x) or not equal(new.snapshot.y,o.y) then return end
    end
    apply(sym,o,t.mode=="write")
    local live=target(t,sym,expected)
    if not live or not verify(o,live.snapshot) then return end
    if t.client and t.source then t.api:sendModifySymbol(sym) end
    if t.ui.mapObj then t.ui.mapObj:syncItemFields() end
    return live
end
-- Never delete a new symbol or guess its index on failure. For edits only,
-- roll back if every observed field still belongs to our two known states.
local function recover(t)
    if not t.source then return false end
    local sym=t.source.sym
    local live=target(t,sym,t.count)
    if not live then return false end
    if live.stamp==t.source.stamp then return true end
    if not canUse(t.ui,t.api,true) or not Bridge.available(true) then return false end
    local original=t.source.snapshot
    for k,v in pairs(live.snapshot) do
        if not equal(v,original[k]) and not equal(v,t.output[k]) then return false end
    end
    local paused,_,restored=pcall(MapText.pause,t.ui)
    if not paused or restored==false then return false end
    Engine.markDirty(false)
    apply(sym,original,true)
    local after=target(t,sym,t.count)
    return after and after.stamp==t.source.stamp
end
function Write.confirm(state,ticket)
    if not ticket or ticket~=state.noteTicket then return false,"Changed" end
    Write.cancel(state)
    local checked,t,why=pcall(inspect,state,ticket.mode)
    if not checked or not matching(ticket,t) then return false,why or "Changed" end
    local ok,live=pcall(perform,t)
    Engine.markDirty(false)
    if not ok or not live then
        local read,restored=pcall(recover,t)
        return false,(read and restored) and "Restored" or "Check"
    end
    if t.source then
        local linked=Links.written(t.ui,t.item.id,live)
        t.ref.cohort=Bridge.cohort(t.ui,live)
        t.ref.count=nil
        state:changed()
        if not linked or not t.ref.cohort then return false,"Check" end
    end
    return true,t.source and "Written" or "Created"
end
return Write
