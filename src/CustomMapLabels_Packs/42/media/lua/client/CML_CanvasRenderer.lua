-- B42 map-local drawing. Derived data lives on the UI, never in the document.
local Geometry=require("CML_CanvasGeometry")
local Stroke=require("CML_CanvasStroke")
local Shapes=require("CML_CanvasShapes")
local CanvasText=require("CML_CanvasText")
local Layout=require("CML_TextLayout")
local Renderer={}
local function finite(n) return type(n)=="number" and n==n and math.abs(n)<math.huge end
local function bounded(n,d,lo,hi) return finite(n) and math.min(hi,math.max(lo,n)) or d end
local function rgba(v,d)
    if type(v)=="string" and v:match("^#%x%x%x%x%x%x$") then
        return {r=tonumber(v:sub(2,3),16)/255,g=tonumber(v:sub(4,5),16)/255,b=tonumber(v:sub(6,7),16)/255,a=d.a}
    end
    if type(v)~="table" then return d end
    return {r=bounded(v.r or v[1],d.r,0,1),g=bounded(v.g or v[2],d.g,0,1),
        b=bounded(v.b or v[3],d.b,0,1),a=bounded(v.a or v[4],d.a,0,1)}
end
function Renderer.project(ui,x,y)
    local api=ui and ui.mapAPI
    if not api or not api.worldToUIX or not api.worldToUIY then return nil end
    local px,py=api:worldToUIX(x,y),api:worldToUIY(x,y)
    if finite(px) and finite(py) then return px,py end
end
function Renderer.invalidate(ui) if ui then ui._cmlCanvasCache=nil end end
local function cross(a,b,c) return (b.x-a.x)*(c.y-a.y)-(b.y-a.y)*(c.x-a.x) end
-- Ear clipping only for verified simple rings. Never submit a partial fill.
local function triangulate(p)
    local n=#p
    if n>256 then return nil end
    local ring=Shapes.polygon(p)
    if not ring then return nil end
    local signed=0
    for i=2,n-1 do signed=signed+cross(p[1],p[i],p[i+1])*.5 end
    local order,tris={},{}
    for i=1,n do order[i]=signed>0 and i or n+1-i end
    local area=0
    while #order>2 do
        local found=false
        local count=#order
        for i=1,count do
            local a,b,c=order[(i+count-2)%count+1],order[i],order[i%count+1]
            local twice=cross(p[a],p[b],p[c])
            if twice>0 then
                local clear=true
                for _,k in ipairs(order) do
                    if k~=a and k~=b and k~=c and cross(p[a],p[b],p[k])>=0
                        and cross(p[b],p[c],p[k])>=0 and cross(p[c],p[a],p[k])>=0 then
                        clear=false
                        break
                    end
                end
                if clear then
                    tris[#tris+1]={a,b,c}
                    area=area+twice*.5
                    table.remove(order,i)
                    found=true
                    break
                end
            end
        end
        if not found then return nil end
    end
    if math.abs(area-math.abs(signed))<=math.max(1,area)*.000001 then return tris end
end
local function path(item)
    if item.kind=="rect" then
        return {{x=item.x1,y=item.y1},{x=item.x2,y=item.y1},{x=item.x2,y=item.y2},{x=item.x1,y=item.y2}},true
    elseif item.kind=="circle" or item.kind=="ellipse" then
        local p={}
        for i=0,63 do
            local t=i*math.pi/32
            p[i+1]={x=item.cx+(item.r or item.rx)*math.cos(t),y=item.cy+(item.r or item.ry)*math.sin(t)}
        end
        return p,true
    end
    if item.kind=="freehand" then return Geometry.smoothedPoints(item),false end
    return item.points,item.kind=="polygon"
end
-- The map plane is affine in both B42 projections. Reject a mismatched
-- inverse (including a camera transition) instead of trusting stale corners.
local function viewport(ui)
    local api,w,h=ui.mapAPI,ui.width,ui.height
    if not api.uiToWorldX or not api.uiToWorldY or w<=0 or h<=0 then return nil end
    local x1,y1,x2,y2=math.huge,math.huge,-math.huge,-math.huge
    local dx,dy=0,0
    local ox,oy
    for i=0,3 do
        local x,y=(i%2)*w,math.floor(i/2)*h
        local a,b=api:uiToWorldX(x,y),api:uiToWorldY(x,y)
        if not finite(a) or not finite(b) then return nil end
        local u,v=Renderer.project(ui,a,b)
        if not u or math.abs(u-x)>1 or math.abs(v-y)>1 then return nil end
        x1,y1,x2,y2=math.min(x1,a),math.min(y1,b),math.max(x2,a),math.max(y2,b)
        if i==0 then ox,oy=a,b
        elseif i<3 then
            local size=i==1 and w or h
            dx,dy=dx+math.abs(a-ox)/size,dy+math.abs(b-oy)/size
        end
    end
    if dx<=0 or dy<=0 then return nil end
    return {x1=x1,y1=y1,x2=x2,y2=y2,dx=dx,dy=dy}
end
local function inView(r,view)
    if not view or not r.wx1 then return true end
    -- Pixel widths stay constant under zoom. Allow for rounding at each edge.
    local pad=r.width*.5+3
    if r.item.kind=="arrow" or (r.item.style and r.item.style.arrow) then
        pad=pad+4+r.width*.75
    end
    local dx,dy=pad*view.dx,pad*view.dy
    return r.wx2>=view.x1-dx and r.wy2>=view.y1-dy and r.wx1<=view.x2+dx and r.wy1<=view.y2+dy
end
local function prepare(item,r)
    local s=item.style or {}
    local ink=rgba(s.color or s.stroke,rgba(s,{r=1,g=1,b=1,a=bounded(s.alpha,1,0,1)}))
    r.ink=ink
    if item.kind=="text" or item.kind=="note" then
        local font=UIFont and (UIFont[s.font or "Small"] or UIFont.Small)
        local scale=bounded(s.scale,1,.01,32)
        if finite(s.fontSize) then scale=scale*bounded(s.fontSize,16,1,256)/Layout.getFontHeight(font) end
        local bg=s.background
        if bg==nil and item.kind=="note" then bg=true end
        local colors={}
        ink=rgba(s.ink,ink)
        if type(s.lineColors)=="table" then for k,v in pairs(s.lineColors) do colors[k]=rgba(v,ink) end end
        r.text=CanvasText.new{text=item.text,style={font=font,scale=scale,ink=ink,align=s.align,
            lineColors=colors,wrapWidth=s.wrapWidth,padding=s.padding,lineHeight=s.lineHeight,
            stroke=bounded(s.stroke,0,0,16),halo=rgba(s.halo,{r=0,g=0,b=0,a=.9}),
            background=bg and rgba(bg,{r=.1,g=.1,b=.1,a=.8}),backgroundBorder=s.backgroundBorder and rgba(s.backgroundBorder,ink),
            minZoom=s.minZoom,maxZoom=s.maxZoom}}
        return r
    end
    r.world,r.closed=path(item)
    if r.closed and s.fill then
        r.fill=rgba(s.fill,{r=ink.r,g=ink.g,b=ink.b,a=bounded(s.fillAlpha,ink.a*.25,0,1)})
        if item.kind=="polygon" then r.tris=triangulate(r.world)
        elseif item.kind=="rect" then r.quad=true
        else
            r.tris={}
            for i=2,#r.world-1 do r.tris[#r.tris+1]={1,i,i+1} end
        end
    end
    return r
end
local function arrowWings(pts,index,step,wings,width)
    local tip=pts[index]
    local b=pts[index+step]
    while b and tip.x==b.x and tip.y==b.y do index=index+step b=pts[index+step] end
    if not b then return end
    local dx,dy=b.x-tip.x,b.y-tip.y
    local len=math.sqrt(dx*dx+dy*dy)
    local scale=math.min(.45,(8+width*1.5)/len)
    dx,dy=dx*scale,dy*scale
    for side=-1,1,2 do
        wings[#wings+1]={tip=tip,x=tip.x+dx-side*dy*.5,y=tip.y+dy+side*dx*.5}
    end
end
local function projectItem(ui,r)
    local item=r.item
    if r.text then
        local x,y=Renderer.project(ui,item.x,item.y)
        if not x then return false end
        local t=r.text:setPosition(x,y)
        local pad=math.max(t.style.background and t.style.padding or 0,t.style.stroke)
        r.x1,r.y1,r.x2,r.y2=x-pad,y-pad,x+t.width+pad,y+t.height+pad
        return true
    end
    local pts={}
    local x1,y1,x2,y2=math.huge,math.huge,-math.huge,-math.huge
    for i,v in ipairs(r.world) do
        local x,y=Renderer.project(ui,v.x,v.y)
        if not x then return false end
        local last=pts[#pts]
        if item.kind~="freehand" or not last or i==#r.world or Geometry.distance2(x,y,last.x,last.y)>=.25 then
            pts[#pts+1]={x=x,y=y}
            x1,y1,x2,y2=math.min(x1,x),math.min(y1,y),math.max(x2,x),math.max(y2,y)
        end
    end
    local direction=(item.style and item.style.arrow) or (item.kind=="arrow" and "end")
    if direction then
        r.wings={}
        if direction=="start" or direction=="both" then arrowWings(pts,1,1,r.wings,r.width) end
        if direction=="end" or direction=="both" then arrowWings(pts,#pts,-1,r.wings,r.width) end
        for _,wing in ipairs(r.wings) do
            x1,y1,x2,y2=math.min(x1,wing.x),math.min(y1,wing.y),math.max(x2,wing.x),math.max(y2,wing.y)
        end
    end
    local pad=r.width*.5
    r.points=pts
    r.x1,r.y1,r.x2,r.y2=x1-pad,y1-pad,x2+pad,y2+pad
    return #pts>0
end
local function frame(ui,doc,noCache)
    if not ui or not ui.mapAPI or not doc or not doc.items then return nil end
    local x,y=Renderer.project(ui,0,0)
    local u,v=Renderer.project(ui,16384,0)
    local p,q=Renderer.project(ui,0,16384)
    if not x or not u or not p then return nil end
    local z=ui.mapAPI.getZoomF and ui.mapAPI:getZoomF() or 0
    local cache=ui._cmlCanvasCache
    -- Text extents and handle positions depend on the live UI font even
    -- when the camera and the board have not moved. Check once per font.
    if cache and cache.fonts then
        for name,metric in pairs(cache.fonts) do
            local font=UIFont and (UIFont[name] or UIFont.Small)
            if metric.font~=font or metric.height~=Layout.getFontHeight(font) then
                cache=nil
                break
            end
        end
    end
    local sameView=not noCache and cache and cache.x==x and cache.y==y and cache.u==u and cache.v==v
        and cache.p==p and cache.q==q and cache.zoom==z and cache.w==ui.width and cache.h==ui.height
    local previous,view
    if sameView then view=cache.view
    elseif not noCache and #doc.items>0 and ui.mapAPI.uiToWorldX and ui.mapAPI.uiToWorldY then
        local ok,box=pcall(viewport,ui)
        if ok then view=box end
    end
    if noCache or not cache or cache.doc~=doc or cache.items~=doc.items or cache.revision~=doc.revision then
        -- Eraser previews share immutable items. Keep only objects in the new frame.
        if sameView and doc.previewSource and doc.previewSource==(cache.doc.previewSource or cache.doc)
            and cache.revision==doc.revision then previous=cache.objects end
        cache={doc=doc,items=doc.items,revision=doc.revision,objects={}}
        ui._cmlCanvasCache=cache
    elseif sameView then return cache end
    local layers,groups={},{}
    for i,l in ipairs(doc.layers or {}) do layers[l.id]=i groups[i]={} end
    groups[#groups+1]={}
    for _,item in ipairs(doc.items) do
        local rank=layers[item.layerId or "default"] or #groups
        local layer=doc.layers and doc.layers[rank]
        if (not layer or layer.visible~=false) and Geometry.isMapVisible(item,z) then
            local reused=previous and previous[item]
            local r=reused or cache.objects[item]
            if not r then
                r={item=item,width=Stroke.screenWidth(item.style and item.style.width)}
                -- Text has screen-space extents and may reach in from outside.
                if item.kind~="text" and item.kind~="note" then
                    r.wx1,r.wy1,r.wx2,r.wy2=Geometry.bounds(item)
                end
            end
            cache.objects[item]=r
            if item.kind=="text" or item.kind=="note" then
                local name=(item.style and item.style.font) or "Small"
                cache.fonts=cache.fonts or {}
                if not cache.fonts[name] then
                    local font=UIFont and (UIFont[name] or UIFont.Small)
                    cache.fonts[name]={font=font,height=Layout.getFontHeight(font)}
                end
            end
            r.locked=item.locked or (layer and layer.locked)
            if not reused then
                r.projected=false
                if inView(r,view) then
                    if not r.ink then prepare(item,r) end
                    r.projected=projectItem(ui,r)
                end
            end
            if r.projected and r.x2>=0 and r.y2>=0 and r.x1<=ui.width and r.y1<=ui.height then
                local group=groups[rank]
                group[#group+1]=r
            end
        end
    end
    cache.visible={}
    for _,group in ipairs(groups) do for _,r in ipairs(group) do cache.visible[#cache.visible+1]=r end end
    cache.x,cache.y,cache.u,cache.v,cache.p,cache.q=x,y,u,v,p,q
    cache.zoom,cache.w,cache.h,cache.view=z,ui.width,ui.height,view
    return cache
end
-- Clip before splitting a dash. Invisible lengths still advance its phase.
local function slab(lo,hi,start,delta,limit)
    if delta==0 then
        if start<0 or start>limit then return 1,0 end
        return lo,hi
    end
    local a,b=-start/delta,(limit-start)/delta
    return math.max(lo,math.min(a,b)),math.min(hi,math.max(a,b))
end
local function segment(ui,r,a,b,phase,on,gap)
    local dx,dy=b.x-a.x,b.y-a.y
    local len=math.sqrt(dx*dx+dy*dy)
    if len<=0 or not finite(len) then return phase end
    local lo,hi=slab(0,1,a.x,dx,ui.width)
    lo,hi=slab(lo,hi,a.y,dy,ui.height)
    if lo>=hi and ui.setStencilRect and ui.clearStencilRect then
        -- A thick stroke can touch the map even if its centreline never does.
        local pad=r.width*.5
        lo,hi=slab(0,1,a.x+pad,dx,ui.width+2*pad)
        lo,hi=slab(lo,hi,a.y+pad,dy,ui.height+2*pad)
    end
    local ink=r.ink
    if lo<hi then
        dx,dy=dx/len,dy/len
        local function line(i,j)
            ui:drawLine(nil,a.x+i*dx,a.y+i*dy,a.x+j*dx,a.y+j*dy,r.width,ink.a,ink.r,ink.g,ink.b)
        end
        local first,last=lo*len,hi*len
        if on and (last-first)/(on+gap)<2048 then
            local period=on+gap
            local start=first-(first+phase)%period
            local count=0
            while start<last and count<2049 do
                if start+on>first then line(math.max(first,start),math.min(last,start+on)) end
                start=start+period
                count=count+1
            end
        else line(first,last) end
    end
    return on and (phase+len)%(on+gap) or 0
end
local function paintPath(ui,r,allowFill)
    local pts,c=r.points,r.fill
    if allowFill and c and ui.drawPolygon then
        if r.quad then
            local a,b,d,e=pts[1],pts[2],pts[3],pts[4]
            ui:drawPolygon(nil,a.x,a.y,b.x,b.y,d.x,d.y,e.x,e.y,c.r,c.g,c.b,c.a)
        elseif r.tris then
            for _,tri in ipairs(r.tris) do
                local a,b,d=pts[tri[1]],pts[tri[2]],pts[tri[3]]
                ui:drawPolygon(nil,a.x,a.y,b.x,b.y,d.x,d.y,d.x,d.y,c.r,c.g,c.b,c.a)
            end
        end
    end
    if #pts==1 and ui.drawRect then
        local ink=r.ink
        ui:drawRect(r.x1,r.y1,r.width,r.width,ink.a,ink.r,ink.g,ink.b)
        return
    end
    if not ui.drawLine then return end
    local s=r.item.style or {}
    local on,gap
    if s.dash=="dashed" then on,gap=8,5
    elseif s.dash=="dotted" then on,gap=1,math.max(3,r.width+1)
    elseif type(s.dash)=="table" then on,gap=bounded(s.dash[1],8,.5,100000),bounded(s.dash[2],5,.5,100000) end
    local phase=bounded(s.dashPhase,0,-100000,100000)
    for i=2,#pts do phase=segment(ui,r,pts[i-1],pts[i],phase,on,gap) end
    if r.closed then segment(ui,r,pts[#pts],pts[1],phase,on,gap) end
    if r.wings then
        for _,wing in ipairs(r.wings) do segment(ui,r,wing.tip,wing,0) end
    end
end
local function paint(ui,cache,opts,stencil)
    local selected
    for _,r in ipairs(cache.visible) do
        local inside=stencil or (r.x1>=0 and r.y1>=0 and r.x2<=ui.width and r.y2<=ui.height)
        if r.text then
            if inside then r.text:draw(ui,cache.zoom) end
        elseif inside or #r.points>1 then paintPath(ui,r,inside and not opts.outlineOnly) end
        if opts.selectedId and r.item.id==opts.selectedId then selected=r end
    end
    if selected and ui.drawRectBorder then
        local x,y=math.max(0,selected.x1-3),math.max(0,selected.y1-3)
        local w,h=math.min(ui.width,selected.x2+3)-x,math.min(ui.height,selected.y2+3)-y
        ui:drawRectBorder(x,y,w,h,1,.2,.85,1)
    end
    return #cache.visible
end
function Renderer.draw(ui,doc,opts)
    opts=opts or {}
    local cache=frame(ui,doc,opts.noCache)
    if not cache or #cache.visible==0 then return 0 end
    local stencil=ui.setStencilRect and ui.clearStencilRect
    if stencil then ui:setStencilRect(0,0,ui.width,ui.height) end
    local ok,count=pcall(paint,ui,cache,opts,stencil)
    if stencil then ui:clearStencilRect() end
    if not ok then error(count) end
    return count
end
function Renderer.hitTest(ui,doc,x,y,margin)
    if not ui or x<0 or y<0 or x>ui.width or y>ui.height then return nil end
    local cache=frame(ui,doc)
    if not cache then return nil end
    margin=math.max(0,margin or 4)
    local hollow
    for i=#cache.visible,1,-1 do
        local r=cache.visible[i]
        if not r.locked and x>=r.x1-margin and y>=r.y1-margin and x<=r.x2+margin and y<=r.y2+margin then
            if r.text then return r.item end
            local pts=r.points
            local limit=(margin+r.width*.5)^2
            if r.wings then
                for _,wing in ipairs(r.wings) do
                    if Geometry.distanceToSegment2(x,y,wing.tip.x,wing.tip.y,wing.x,wing.y)<=limit then return r.item end
                end
            end
            if #pts==1 and Geometry.distance2(x,y,pts[1].x,pts[1].y)<=limit then return r.item end
            for j=1,#pts do
                local a,b=pts[j],pts[j+1] or (r.closed and pts[1])
                if b and Geometry.distanceToSegment2(x,y,a.x,a.y,b.x,b.y)<=limit then return r.item end
            end
            -- Keep the frontmost empty interior draggable, behind all painted hits.
            local filled=r.fill and r.fill.a>0 and (r.quad or r.tris)
            if r.closed and (filled or not hollow) and Geometry.contains({kind="polygon",points=pts},x,y,0) then
                if filled then return r.item end
                hollow=r.item
            end
        end
    end
    return hollow
end
return Renderer
