-- Optional bridge between the engine's transient map wrappers and one local
-- board. Never persist wrapper references or infer ownership from proximity.
local MapText=require("CML_MapText")
local Theme=require("CML_Theme")
local Tracker=require("CML_SymbolTracker")
local Engine=require("CML_Engine")
local Json=require("CML_Json")
local Renderer=require("CML_CanvasRenderer")
local Scale=require("CML_CanvasScale")
local Links=require("CML_NoteLinks")
local Bridge=require("CML_NoteBridge")
local GuideLayer=require("CML_GuideLayer")
local S={}
local function clamp(n,lo,hi) return math.max(lo,math.min(n,hi)) end
local function zoom(u) return u.mapAPI:getZoomF() end
local function range(s,z)
    return (not s.minZoom or s.minZoom<0 or z>=s.minZoom) and (not s.maxZoom or s.maxZoom<0 or z<=s.maxZoom)
end
local function sizeOf(api,s)
    local scale=api:getDisplayScale(s.layerID,s.scale,s.applyZoom~=false)
    if s.kind=="texture" then return scale end
    local first=s.text:match("[^\r\n]+") or s.text
    return scale*api:getTextLayoutHeight(first,s.layerID)
end
local function layerInk(u,s)
    local layer=u.mapAPI:getStyleAPI():getLayerByName(s.layerID)
    local z=zoom(u)
    local c,prev
    for i=0,layer:getFillStops()-1 do
        local stop=layer:getFillZoom(i)
        local v={r=layer:getFillRed(i)/255,g=layer:getFillGreen(i)/255,b=layer:getFillBlue(i)/255,a=layer:getFillAlpha(i)/255}
        if z<=stop then
            if c and stop>prev then
                for k,channel in pairs(c) do v[k]=channel+(v[k]-channel)*(z-prev)/(stop-prev) end
            end
            return v
        end
        c,prev=v,stop
    end
    return c
end
local function convert(u,s)
    local active=MapText.get(u)
    local source=active and active.bySymbol[s.sym]
    local overlay=source and source.overlay
    local api=active and active.api or Engine._resolveMapSymbolsAPI(u)
    local world=Scale.current(u)
    local fixed=s.applyZoom==false
    if not world and not fixed then return nil,"Changed" end
    local icon=s.kind=="texture"
    local ok,height=pcall(sizeOf,api,s)
    if not ok or type(height)~="number" or not (height>0 and height<math.huge) then
        if icon then height=(s.scale or 1)*(fixed and 1 or world)
        elseif s.sym and s.sym.getDisplayHeight then height=s.sym:getDisplayHeight() end
        if type(height)~="number" or not (height>0 and height<math.huge) then return nil,"Changed" end
    end
    local actual=icon and clamp(height,.05,16) or clamp(height,4,256)
    local ink={r=s.r,g=s.g,b=s.b,a=s.a}
    if overlay and not overlay.inherit then ink={r=overlay.r,g=overlay.g,b=overlay.b,a=overlay.a}
    elseif not s.hasColor then
        local got,c=pcall(layerInk,u,s)
        ink=got and c or (icon and {r=1,g=1,b=1,a=1} or {r=.1,g=.1,b=.1,a=1})
    end
    local style={ink=ink,fixedSize=fixed,rotation=s.rotation or 0,anchorX=s.anchorX or .5,anchorY=s.anchorY or .5,
        matchPerspective=s.matchPerspective==true,minZoom=math.max(0,s.minZoom or 0),
        maxZoom=s.maxZoom and s.maxZoom>=0 and math.min(s.maxZoom,24) or 24}
    if not fixed then style.referenceScale=clamp(world*actual/height,Scale.MIN,Scale.MAX) end
    if overlay then style.matchPerspective=overlay.matchPerspective==true end
    local item={kind=icon and "icon" or "text",x=s.x,y=s.y,style=style}
    if icon then item.symbolId=s.symbolId;style.scale=actual
    else
        item.text=s.text;style.fontSize=actual
        if fixed and height~=actual then style.scale=clamp(height/actual,.05,16) end
        local face=overlay and overlay.fontId or Theme.getMapFont()
        if face and face~="native" then style.fontId,style.fontVersion=face,1 end
    end
    return item,nil,height
end
function S.toItem(u,s)
    local ok,item,why,height=pcall(convert,u,s)
    if ok then return item,why,height end
    return nil,"Changed"
end
local function public(st,src)
    local s=src.sym
    if s:isUserDefined()~=false or s:isShared()~=false then return end
    if not Engine.verifyMapSource(st.api,s,src.kind,src.key) then return end
    local snap=st.capture(s)
    if not snap then return end
    if s:isTexture() then
        if not src.raw or src.raw.kind~="texture" or src.raw.symbolId~=s:getSymbolID() then return end
        snap.kind,snap.symbolId="texture",src.raw.symbolId
    elseif s:isText() and Tracker.isTrackableText(src.title) then snap.kind,snap.text="text",src.title
    else return end
    snap.hasColor=s:hasCustomColor()
    local stamp=Json.encode({snapshot=snap,original=src.raw})
    if not stamp then return end
    snap.sym=s
    return stamp,snap
end
local function near(x,y,a,b,c,d) return not x or (x>=a-3 and x<=c+3 and y>=b-3 and y<=d+3) end
local function bounds(u,s,src,z)
    if src and src.replaced then return end
    if src and src.overlay then return MapText.bounds(u,s) end
    if s:isVisible()~=true then return end
    local lo,hi=s:getMinZoom(),s:getMaxZoom()
    if lo>=0 and z<lo or hi>=0 and z>hi then return end
    local x,y,w,h=s:getDisplayX(),s:getDisplayY(),s:getDisplayWidth(),s:getDisplayHeight()
    if not (w>0 and h>0) then return end
    local rot=s:getRotation()
    if rot~=0 then
        local ax,ay=s:getAnchorX(),s:getAnchorY()
        local a=rot*math.pi/180
        local c,t=math.cos(a),math.sin(a)
        local dx,dy=(.5-ax)*w,(.5-ay)*h
        local cx,cy=x+ax*w+dx*c-dy*t,y+ay*h+dx*t+dy*c
        w,h=math.abs(c)*w+math.abs(t)*h,math.abs(t)*w+math.abs(c)*h
        x,y=cx-w/2,cy-h/2
    end
    return x,y,x+w,y+h
end
local function inspect(out,u,st,s,z,x,y,wanted)
    local src=st.bySymbol[s]
    local private=not src or src.kind=="native" or src.kind=="native_icon"
    if wanted and (private and wanted.sym~=s or not private and (wanted.kind~=src.kind or wanted.key~=src.key)) then return end
    if private then
        if s:isUserDefined()~=true or s:isShared()~=false or (not s:isText() and not s:isTexture()) then return end
    elseif src.kind=="label" and not st.places then return end
    local a,b,c,d=bounds(u,s,src,z)
    if not a or not near(x,y,a,b,c,d) then return end
    local row={x1=a,y1=b,x2=c,y2=d}
    if private then row.kind,row.sym=s:isTexture() and "native_icon" or "native",s
    else
        local stamp,snap=public(st,src)
        if not stamp then return end
        row.kind,row.key,row.stamp,row.title=src.kind,src.key,stamp,src.title
        row.item=S.toItem(u,snap)
    end
    out[#out+1]=row
end
-- Only a click or its confirmation enumerates visible candidates. Zooming and
-- panning never perform this scan. Re-read the chosen wrapper on confirmation.
function S.collect(u,x,y,wanted)
    local st=MapText.get(u)
    local out={}
    if not st or st.editing or st.blocked or not st.symbols or st.api~=Engine._resolveMapSymbolsAPI(u) then return out end
    local api,z=st.api,zoom(u)
    local n=api:getSymbolCount()
    for i=0,n-1 do
        local s=api:getSymbolByIndex(i)
        if s then pcall(inspect,out,u,st,s,z,x,y,wanted) end
    end
    if n~=api:getSymbolCount() then return {} end
    if not u._cmlHidePackLayer and (not wanted or wanted.kind=="guide") then
        local hits=GuideLayer.hits(u,x,y)
        for _,src in ipairs(GuideLayer.sources(u)) do
            local hit=hits[src.item.id]
            if hit and (not wanted or wanted.key==src.key) and (not st.guideFilter or st.guideFilter(src.item)) then
                hit.kind,hit.key,hit.stamp,hit.item,hit.title="guide",src.key,src.stamp,src.item,src.title
                out[#out+1]=hit
            end
        end
    end
    return out
end
local function conflict(u) return u._cmlCanvasRuntime and u._cmlCanvasRuntime.conflict or false end
local function blocked(u,rev)
    if not rev then return false end
    return conflict(u) or (#rev.items>=3000 and zoom(u)<=16.5)
end
function S.start(u,st)
    st.blocked=not Bridge.available(false)
    st.links=Links.revision(u)
    st.suspended=blocked(u,st.links)
    st.live,st.ranges={},{}
    if not st.links or st.suspended or st.blocked then return false end
    local z=zoom(u)
    for _,item in pairs(st.links.byId) do
        local s=item.style
        if s and (s.minZoom or s.maxZoom) then st.ranges[#st.ranges+1]={style=s,on=range(s,z)} end
    end
    return true
end
-- Collect the native peers only once per sync, including peers which could
-- not be read or are hidden. Such peers cannot prove an association.
local function nativePeers(st,api)
    local cells={}
    for sym in pairs(st.links.bySymbol) do
        local live=Bridge.readNative(api,sym)
        if live then
            local s=live.snapshot
            cells[s.x]=cells[s.x] or {};cells[s.x][s.y]={}
        end
    end
    local n=api:getSymbolCount()
    for i=0,n-1 do
        local s=api:getSymbolByIndex(i)
        if s:isUserDefined() and (s:isText() or s:isTexture()) and s:isShared()==false then
            local row=cells[s:getWorldX()]
            local list=row and row[s:getWorldY()]
            if list then
                local live=Bridge.readNative(api,s)
                if not live then return end
                list[#list+1]={sym=s,stamp=live.stamp}
            end
        end
    end
    if n==api:getSymbolCount() then return cells end
end
function S.prepare(u,st)
    st.counts={pack={},label={}}
    for _,src in ipairs(st.items) do
        local t=st.counts[src.kind]
        if t and src.key then t[src.key]=(t[src.key] or 0)+1 end
    end
    for _ in pairs(st.links.bySymbol) do st.peers=nativePeers(st,st.api);break end
end
local function displayable(u,item,st)
    if not item then return end
    local failed=u._cmlSourceFailures
    if failed and failed[item.id]==item then return end
    local ok,why=Renderer.canDisplay(u,item)
    if ok then return item end
    if why=="icon" then st.pending=item end
end
function S.candidate(u,src,st)
    local item
    if src.kind=="native" or src.kind=="native_icon" then
        local id=st.links.bySymbol[src.sym]
        if not id or not st.peers then return end
        local ref=Links.reference(u,id)
        if not ref or ref.api~=st.api then return end
        local live=Bridge.readNative(st.api,src.sym)
        if not live then return end
        local row=st.peers[live.snapshot.x]
        if not row or not Bridge.sameCohort(ref.cohort,row[live.snapshot.y]) then return end
        item=Links.replacement(u,src.kind,live.key,live.stamp)
        if not item or item.id~=id then return end
    else
        if src.kind=="label" and not st.places then return end
        if not st.links[src.kind][src.key] or st.counts[src.kind][src.key]~=1 then return end
        local stamp=public(st,src)
        if stamp then item=Links.replacement(u,src.kind,src.key,stamp) end
    end
    return displayable(u,item,st)
end
local function setFilter(u,rev,live)
    if not rev then Renderer.setFilter(u,nil,nil);return end
    Renderer.setFilter(u,function(item) return not rev.byId[item.id] or live[item.id]==true end,rev)
end
function S.finish(u,st)
    for _,src in ipairs(st.items) do if src.replaced then st.live[src.replaced.id]=true end end
    if st.verified and not u._cmlHidePackLayer then
        local hidden,counts={},{}
        local rows=GuideLayer.sources(u)
        for _,src in ipairs(rows) do counts[src.key]=(counts[src.key] or 0)+1 end
        for _,src in ipairs(rows) do
            if st.links.guide[src.key] and counts[src.key]==1 then
                local item=displayable(u,Links.replacement(u,"guide",src.key,src.stamp),st)
                if item then
                    st.live[item.id],hidden[src.item.id]=true,true
                    if not st.guideFilter then st.guideFilter=function(it) return not hidden[it.id] end end
                end
            end
        end
    end
    setFilter(u,st.links,st.live)
end
function S.pause(u) setFilter(u,Links.revision(u),{}) end
function S.changed(u,st)
    local rev=Links.revision(u)
    if rev~=st.links or st.suspended~=blocked(u,rev) then return true end
    if not st.active or not st.linked then return false end
    if st.pending and (st.retry or 0)<12 then
        st.retry=(st.retry or 0)+1
        if Renderer.canDisplay(u,st.pending) then return true end
    end
    if #st.ranges>0 then
        local z=zoom(u)
        if z~=st.rangeZoom then
            st.rangeZoom=z
            for _,v in ipairs(st.ranges) do if range(v.style,z)~=v.on then return true end end
        end
    end
    return false
end
function S.beforeDraw(u)
    local rev=Links.revision(u)
    if rev~=u._cmlCanvasFilterRevision then
        S.pause(u);Engine.markDirty(false)
    end
    if not rev then u._cmlSourceFailures=nil;u._cmlSourceFailure=nil;return end
    if not u._cmlSourceFailure then
        u._cmlSourceFailure=function(item)
            local st=MapText.get(u)
            if st and st.live[item.id] then
                u._cmlSourceFailures=u._cmlSourceFailures or {}
                u._cmlSourceFailures[item.id]=item
                MapText.pause(u);Engine.markDirty(false)
            end
        end
    end
end
function S.detach(u)
    Renderer.setFilter(u,nil,nil)
    u._cmlSourceFailure,u._cmlSourceFailures=nil,nil
end
function S.inactive(u,after)
    local rev=Links.revision(u)
    if not rev then return end
    local st=MapText.get(u)
    local first,passed
    for _,v in ipairs(rev.items) do
        if rev.byId[v.id] and not (st and st.live and st.live[v.id]) then
            first=first or v
            if not after or passed then return v end
        end
        if v.id==after then passed=true end
    end
    return first
end
return S
