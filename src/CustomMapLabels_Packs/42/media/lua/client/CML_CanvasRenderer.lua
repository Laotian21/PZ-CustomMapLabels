-- B42 map-local drawing. Derived data lives on the UI, never in the document.
local Geometry=require("CML_CanvasGeometry")
local Annotations=require("CML_CanvasAnnotations")
local Stroke=require("CML_CanvasStroke")
local Scale=require("CML_CanvasScale")
local Shapes=require("CML_CanvasShapes")
local CanvasText=require("CML_CanvasText")
local Fonts=require("CML_CanvasFonts")
local Layout=require("CML_TextLayout")
local Glyph=require("CML_GlyphFallback")
local Projection=require("CML_CanvasProjection")
local Renderer={}
local maxOps,maxQuads=26000,36000
-- Time the build, not the number of marks on screen. Small boards skip
-- timing entirely. Large boards keep their existing motion safeguard.
local timedItems,largeItems,buildMs=480,1000,24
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
function Renderer.setFilter(ui,fn,revision)
    if ui._cmlCanvasFilter~=fn or ui._cmlCanvasFilterRevision~=revision then
        ui._cmlCanvasFilter,ui._cmlCanvasFilterRevision=fn,revision
        Renderer.invalidate(ui)
    end
end
local function allowed(ui,item,doc)
    return not ui._cmlCanvasFilter or ui._cmlCanvasFilter(item,doc)~=false
end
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
        return nil,true -- Project just the centre and two axes below.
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
local function inView(r,view,bleed)
    if not view or not r.wx1 then return true end
    local k=r.item.kind
    local pad
    if k=="icon" then
        local s=r.item.style
        local sc=bounded(s and s.scale,1,.05,16)
        pad=math.max(192,sc*96*r.ratio)+bleed
    elseif k=="text" or k=="note" then
        local extent=384
        if r.text then
            extent=math.max(extent,math.max(r.text.width or 0,r.text.height or 0)*r.ratio+64)
        end
        pad=extent+bleed
    else
        -- Test the actual projected stroke, including wings and rounding.
        pad=r.width*.5+3+bleed
        if k=="arrow" or (r.item.style and r.item.style.arrow) then
            pad=pad+4*r.ratio+r.width*.75
        end
    end
    local dx,dy=pad*view.dx,pad*view.dy
    return r.wx2>=view.x1-dx and r.wy2>=view.y1-dy and r.wx1<=view.x2+dx and r.wy1<=view.y2+dy
end
local function anchorNearScreen(ui,item,ratio,bleed)
    if not finite(item.x) or not finite(item.y) then return true end
    local px,py=Renderer.project(ui,item.x,item.y)
    if not px then return false end
    local pad
    if item.kind=="icon" then
        local sc=bounded(item.style and item.style.scale,1,.05,16)
        pad=math.max(192,sc*96*ratio)+bleed
    else
        pad=384+bleed
    end
    if px>=-pad and py>=-pad and px<=ui.width+pad and py<=ui.height+pad then return true end
    local tip=item.leader
    if tip and finite(tip.x) and finite(tip.y) then
        local tx,ty=Renderer.project(ui,tip.x,tip.y)
        if tx and tx>=-pad and ty>=-pad and tx<=ui.width+pad and ty<=ui.height+pad then return true end
    end
    return false
end
-- Conversion previews and canvas rendering must resolve the same inherited
-- channels, including array colours and opacity on a parent style.
function Renderer.styleInk(s,lettering)
    local ink=rgba(s.color or s.stroke,rgba(s,{r=1,g=1,b=1,a=bounded(s.alpha,1,0,1)}))
    return lettering and rgba(s.ink,ink) or ink
end
local function prepare(item,r)
    local s=item.style or {}
    local ink=Renderer.styleInk(s,item.kind=="text" or item.kind=="note" or item.kind=="icon")
    r.ink=ink
    if item.kind=="icon" then
        ink.a=ink.a*bounded(s.opacity,1,0,1)
        r.ink,r.iconStyle=ink,s
        return r
    end
    if item.kind=="text" or item.kind=="note" then
        local font=UIFont and (UIFont[s.font or "Small"] or UIFont.Small)
        local scale=bounded(s.scale,1,.01,32)
        local nativeHeight=Layout.getFontHeight(font)
        local size=bounded(s.fontSize,nativeHeight,1,256)
        local adapter,issue
        -- Mixed faces resolve per authored row. A glyph absent on one row
        -- must not change the font or line breaks of the rest of a guide.
        if not s.lineStyles and not s.italic then adapter,issue=Fonts.resolve(s,item.text) end
        r.fontIssue=issue
        -- CanvasText fits each face inside this native slot before wrapping.
        scale=scale*size/nativeHeight
        local bg=s.background
        if bg==nil and item.kind=="note" then bg=true end
        local colors={}
        if type(s.lineColors)=="table" then for k,v in pairs(s.lineColors) do colors[k]=rgba(v,ink) end end
        r.text=CanvasText.new{text=item.text,adapter=adapter,style={font=font,scale=scale,ink=ink,align=s.align,
            layout=s.layout,fontSize=size,titleSize=s.titleSize,
            bold=s.bold,underline=s.underline,strike=s.strike,italic=s.italic,
            fontId=s.fontId,fontVersion=s.fontVersion,lineStyles=s.lineStyles,shadow=s.shadow,glow=s.glow,
            titleInk=s.titleInk and rgba(s.titleInk,ink),columnGap=s.columnGap,
            lineColors=colors,wrapWidth=s.wrapWidth,padding=s.padding,lineHeight=s.lineHeight or nativeHeight+2,
            letterSpacing=s.letterSpacing,lineSpacing=s.lineSpacing,paragraphSpacing=s.paragraphSpacing,opacity=s.opacity,
            stroke=bounded(s.stroke,0,0,16),halo=rgba(s.halo,{r=0,g=0,b=0,a=.9}),
            background=bg and rgba(bg,{r=.1,g=.1,b=.1,a=.8}),backgroundBorder=s.backgroundBorder and rgba(s.backgroundBorder,ink),
            minZoom=s.minZoom,maxZoom=s.maxZoom}}
        r.fontIssue=r.text.fontIssue or issue
        return r
    end
    ink.a=ink.a*bounded(s.opacity,1,0,1)
    r.ink=ink
    r.world,r.closed=path(item)
    if r.closed and s.fill then
        r.fill=rgba(s.fill,{r=ink.r,g=ink.g,b=ink.b,a=bounded(s.fillAlpha,ink.a*.25,0,1)})
        if r.fill.a==0 then r.fill=nil;return r end
        if item.kind=="polygon" then r.tris=triangulate(r.world)
        elseif item.kind=="rect" then r.quad=true end
    end
    return r
end
local function arrowWings(pts,index,step,wings,width,ratio)
    local tip=pts[index]
    local b=pts[index+step]
    while b and tip.x==b.x and tip.y==b.y do index=index+step b=pts[index+step] end
    if not b then return end
    local dx,dy=b.x-tip.x,b.y-tip.y
    local len=math.sqrt(dx*dx+dy*dy)
    local scale=math.min(.45,(8*ratio+width*1.5)/len)
    dx,dy=dx*scale,dy*scale
    for side=-1,1,2 do
        wings[#wings+1]={tip=tip,x=tip.x+dx-side*dy*.5,y=tip.y+dy+side*dx*.5}
    end
end
-- The map is affine. Use common unit rings and a screen-space chord error
-- below half a pixel at low zoom. Keep the original 64 samples up close.
local rings={}
local function ellipse(ui,r)
    local v=r.item
    local cx,cy=Renderer.project(ui,v.cx,v.cy)
    local ax,ay=Renderer.project(ui,v.cx+(v.r or v.rx),v.cy)
    local bx,by=Renderer.project(ui,v.cx,v.cy+(v.r or v.ry))
    if not cx or not ax or not bx then return false end
    ax,ay,bx,by=ax-cx,ay-cy,bx-cx,by-cy
    local size2=ax*ax+ay*ay+bx*bx+by*by
    local n=size2<36 and 8 or (size2<484 and 16 or (size2<1600 and 32 or 64))
    local ring=rings[n]
    if not ring then
        ring={tris={}}
        for i=0,n-1 do
            local t=i*2*math.pi/n
            ring[i+1]={x=math.cos(t),y=math.sin(t)}
            if i>=2 then ring.tris[i-1]={1,i,i+1} end
        end
        rings[n]=ring
    end
    local pts={}
    for i=1,n do
        local d=ring[i]
        pts[i]={x=cx+d.x*ax+d.y*bx,y=cy+d.x*ay+d.y*by}
    end
    r.points,r.tris=pts,r.fill and ring.tris
    local hx=math.sqrt(ax*ax+bx*bx)+r.width*.5
    local hy=math.sqrt(ay*ay+by*by)+r.width*.5
    r.x1,r.y1,r.x2,r.y2=cx-hx,cy-hy,cx+hx,cy+hy
    return true
end
-- A wider substitute must not swallow the entrance. Work relative to the
-- authored anchor, never the edges of the viewport: panning a cached batch
-- must produce the same result as projecting the annotation again.
local function fitFallback(ui,r,x,y,pad)
    local tip=r.item.leader
    local u,v=Renderer.project(ui,tip.x,tip.y)
    local ratio=r.ratio
    if not u then return x,y,ratio end
    local w,h=r.text.width*ratio,r.text.height*ratio
    local gap=pad+math.max(r.width,5*ratio)
    if u<x-gap or v<y-gap or u>x+w+gap or v>y+h+gap then return x,y,ratio end
    -- Extend the nearest edge away from the tip first. Use up to half an
    -- em of local clearance before fitting an overrun on the trailing edge.
    -- A leading edge cannot be cleared by shrinking away from the anchor.
    local dx,dy=u-x,v-y
    local left,right,up,down=w+gap-dx,dx+gap,h+gap-dy,dy+gap
    local distance=math.min(left,right,up,down)
    local clearance=math.max(pad,r.text.fontHeight*r.text.style.scale*ratio*.5)
    local factor=1
    if distance==left then
        if left>clearance and w>0 then factor=math.max(.85,1-(left-clearance)/w) end
        x=x-left+w*(1-factor)
    elseif distance==right then x=x+right
    elseif distance==up then
        if up>clearance and h>0 then factor=math.max(.85,1-(up-clearance)/h) end
        y=y-up+h*(1-factor)
    else y=y+down end
    return x,y,ratio*factor
end
local function projectItem(ui,r)
    local item=r.item
    if r.text or item.kind=="icon" then
        local x,y=Renderer.project(ui,item.x,item.y)
        if not x then return false end
        local t,ratio=r.text,r.ratio
        local s=item.style or {}
        if not t or (s.matchPerspective and Projection.available(ui)) or (s.rotation or 0)~=0
            or (s.italic and t.hasAtlas and Projection.available(ui)) then
            Projection.prepare(ui,r,x,y,ratio)
            if not t then return true end
            return Annotations.decorate(ui,r,Renderer.project,arrowWings)
        end
        r.projection,r.shape,r.failure=nil,nil,nil
        local padding=math.max(t.style.background and t.style.padding or 0,t.style.stroke)
        if r.fontIssue and item.leader then x,y,ratio=fitFallback(ui,r,x,y,padding*ratio) end
        x,y=x-t.width*ratio*(s.anchorX or 0),y-t.height*ratio*(s.anchorY or 0)
        t:setPosition(x,y,ratio)
        local pad=padding*ratio
        r.x1,r.y1,r.x2,r.y2=x-pad,y-pad,t.bounds.right+pad,t.bounds.bottom+pad
        return Annotations.decorate(ui,r,Renderer.project,arrowWings)
    end
    if item.kind=="circle" or item.kind=="ellipse" then return ellipse(ui,r) end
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
        if direction=="start" or direction=="both" then arrowWings(pts,1,1,r.wings,r.width,r.ratio) end
        if direction=="end" or direction=="both" then arrowWings(pts,#pts,-1,r.wings,r.width,r.ratio) end
        for _,wing in ipairs(r.wings) do
            x1,y1,x2,y2=math.min(x1,wing.x),math.min(y1,wing.y),math.max(x2,wing.x),math.max(y2,wing.y)
        end
    end
    local pad=r.width*.5
    r.points=pts
    r.x1,r.y1,r.x2,r.y2=x1-pad,y1-pad,x2+pad,y2+pad
    return #pts>0
end
-- Standalone projection for the eraser. Never touch the live draw cache.
function Renderer.eraseRecord(ui,item,worldScale)
    local r={item=item,baseWidth=Stroke.screenWidth(item.style and item.style.width),ratio=Scale.factor(item.style,worldScale)}
    r.width=r.baseWidth*r.ratio
    prepare(item,r)
    if projectItem(ui,r) then return r end
end
function Renderer.itemBounds(ui,item,doc)
    local r=Renderer.eraseRecord(ui,item,Scale.current(ui))
    if r then return r.x1,r.y1,r.x2,r.y2 end
end
function Renderer.canDisplay(ui,item)
    local ok,r=pcall(Renderer.eraseRecord,ui,item,Scale.current(ui))
    if not ok or not r then return false,"projection" end
    if r.failure then return false,r.failure end
    if r.text and not r.projection and not ui.drawTextZoomed and not r.text.adapter then return false,"projection" end
    return true
end
local function overviewAnchor(item)
    if item.kind=="text" or item.kind=="note" or item.kind=="icon" then return item.x,item.y end
    if item.kind=="circle" or item.kind=="ellipse" then return item.cx,item.cy end
    if item.kind=="rect" then return (item.x1+item.x2)*.5,(item.y1+item.y2)*.5 end
    local p=item.points
    if type(p)=="table" and p[1] then
        local x,y=0,0
        for _,v in ipairs(p) do x=x+v.x;y=y+v.y end
        return x/#p,y/#p
    end
end
local function shouldOverview(ui,doc,z,noCache)
    return not noCache and ui.mapAPI.getZoomF and #doc.items>=3000 and z<=16.5
end
local defaultDot={r=1,g=1,b=1,a=1}
-- Anchor geometry and colors are independent of the camera. Reproject the
-- original world anchors, never a previously rounded or simplified path.
local function makeOverview(ui,doc,x,y,u,v,p,q,z,cloud,worldScale)
    local cache={doc=doc,items=doc.items,revision=doc.revision,objects={},visible={},
        x=x,y=y,u=u,v=v,p=p,q=q,zoom=z,w=ui.width,h=ui.height,view=nil,worldScale=worldScale,
        -- Keep the same edge protection as the detailed cache.  Overview
        -- points are deliberately cheap, so retaining a wider guard band
        -- avoids a visible blank strip during small pans.
        bleed=128,shiftX=0,shiftY=0,overview=true,batch={overview=true,count=0}}
    if not cloud then
        cloud={}
        local layers={}
        for _,l in ipairs(doc.layers or {}) do layers[l.id]=l end
        for _,item in ipairs(doc.items) do
            local layer=layers[item.layerId or "default"]
            if (not layer or layer.visible~=false) and allowed(ui,item,doc) then
                local wx,wy=overviewAnchor(item)
                if wx then
                    local s=item.style
                    local ink=s and rgba(s.ink or s.color or s.stroke,rgba(s,defaultDot)) or defaultDot
                    cloud[#cloud+1]={item=item,wx=wx,wy=wy,ink=ink}
                end
            end
        end
    end
    cache.cloud=cloud
    local a,b,c,d=(u-x)/16384,(v-y)/16384,(p-x)/16384,(q-y)/16384
    local w,h=ui.width+128,ui.height+128
    -- Coalesce dense far-view dots only. Snap the cell grid to the projection
    -- used for the guard band so a short pan does not reshuffle the groups.
    local columns=z<=16.5 and #cloud>=3000 and math.floor((w+128)/32)+1
    if columns then cache.cells={} end
    for _,r in ipairs(cloud) do
        if Geometry.isMapVisible(r.item,z) then
            local px,py=x+a*r.wx+c*r.wy,y+b*r.wx+d*r.wy
            if px>=-128 and py>=-128 and px<=w and py<=h then
                r.x1,r.y1,r.x2,r.y2=px-2,py-2,px+2,py+2
                if columns then r.cell=math.floor((px+128)/32)+columns*math.floor((py+128)/32) end
                cache.objects[r.item]=r;cache.visible[#cache.visible+1]=r
            end
        end
    end
    return cache
end
local function projectRange(ui,cache,previous,deadline)
    local doc,z,view,bleed=cache.doc,cache.zoom,cache.view,cache.bleed
    if not cache.groups then
        local layers,groups={},{}
        for i,l in ipairs(doc.layers or {}) do layers[l.id]=i groups[i]={} end
        groups[#groups+1]={}
        cache.layers,cache.groups=layers,groups
    end
    local layers,groups=cache.layers,cache.groups
    for i=cache.nextItem or 1,#doc.items do
        local item=doc.items[i]
        local rank=layers[item.layerId or "default"] or #groups
        local layer=doc.layers and doc.layers[rank]
        if (not layer or layer.visible~=false) and Geometry.isMapVisible(item,z) and allowed(ui,item,doc) then
            local reused=previous and previous[item]
            local r=reused or cache.objects[item]
            if not r then
                r={item=item,baseWidth=Stroke.screenWidth(item.style and item.style.width)}
                if item.kind~="text" and item.kind~="note" and item.kind~="icon" then
                    r.wx1,r.wy1,r.wx2,r.wy2=Geometry.bounds(item)
                elseif finite(item.x) and finite(item.y) then
                    local x1,y1,x2,y2=item.x,item.y,item.x,item.y
                    if item.leader and finite(item.leader.x) and finite(item.leader.y) then
                        x1,y1=math.min(x1,item.leader.x),math.min(y1,item.leader.y)
                        x2,y2=math.max(x2,item.leader.x),math.max(y2,item.leader.y)
                    end
                    r.wx1,r.wy1,r.wx2,r.wy2=x1,y1,x2,y2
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
                r.ratio=Scale.factor(item.style,cache.worldScale)
                r.width=r.baseWidth*r.ratio
                if inView(r,view,bleed) then
                    local pointMark=item.kind=="text" or item.kind=="note" or item.kind=="icon"
                    if view or not pointMark or anchorNearScreen(ui,item,r.ratio,bleed) then
                        if not r.ink then prepare(item,r) end
                        r.projected=projectItem(ui,r)
                    end
                end
            end
            if r.pendingIcon then
                cache.pendingIcons=cache.pendingIcons or {}
                cache.pendingIcons[r.pendingIcon]=true
            end
            if r.projected and r.x2>=-bleed and r.y2>=-bleed and r.x1<=ui.width+bleed and r.y1<=ui.height+bleed then
                if r.text or (item.style and item.style.dash) or (r.points and #r.points>256) then
                    cache.expensive=true
                end
                local group=groups[rank]
                group[#group+1]=r
            end
        end
        if deadline and (i%16==0 or (item.points and #item.points>128)) and getTimestampMs()>=deadline then
            cache.nextItem=i+1
            return false
        end
    end
    cache.nextItem,cache.layers,cache.groups=nil,nil,nil
    cache.visible={}
    for _,group in ipairs(groups) do for _,r in ipairs(group) do cache.visible[#cache.visible+1]=r end end
    return true
end
local function fontsMatch(cache,smallHeight)
    if cache and cache.fonts then
        for name,metric in pairs(cache.fonts) do
            local font=UIFont and (UIFont[name] or UIFont.Small)
            local height=(UIFont and font==UIFont.Small and smallHeight) or Layout.getFontHeight(font)
            if metric.font~=font or metric.height~=height then return false end
        end
    end
    return true
end
local recordBatch
-- Build into a private cache. Only a complete display list may replace the
-- read-only preview. A recolor, font change or new camera discards the job.
local function advance(ui,work,deadline)
    if not work.visible and not projectRange(ui,work,nil,deadline) then return false end
    return recordBatch(ui,work,false,deadline)
end
local function frame(ui,doc,noCache,replay,slice)
    if not ui or not ui.mapAPI or not doc or not doc.items then return nil end
    -- Discard both pending batches and cached preview projections on a
    -- resource transition, even if two fonts happen to have the same height.
    local revision=Fonts.poll()
    local environment,smallHeight=Fonts.environmentRevision()
    if ui._cmlCanvasFontRevision~=revision or ui._cmlCanvasEnvironment~=environment then
        ui._cmlCanvasFontRevision=revision
        ui._cmlCanvasEnvironment=environment
        Renderer.invalidate(ui)
    end
    local x,y=Renderer.project(ui,0,0)
    local u,v=Renderer.project(ui,16384,0)
    local p,q=Renderer.project(ui,0,16384)
    if not x or not u or not p then
        if not noCache then Renderer.invalidate(ui) end
        return nil
    end
    local z=ui.mapAPI.getZoomF and ui.mapAPI:getZoomF() or 0
    local worldScale=Scale.current(ui)
    local cache=ui._cmlCanvasCache
    if cache and cache.pendingIcons then
        for tex in pairs(cache.pendingIcons) do
            local ok,ready=pcall(function() return tex:isReady() end)
            if ok and ready then cache=nil;Renderer.invalidate(ui);break end
        end
    end
    local compatible=cache and cache.doc==doc and cache.items==doc.items and cache.revision==doc.revision
    local cloud=compatible and cache.cloud or nil
    local sized=compatible and cache.zoom==z and cache.worldScale==worldScale and cache.w==ui.width and cache.h==ui.height
    local dx,dy=0,0
    if sized then dx,dy=x-cache.x,y-cache.y end
    local translated=sized and math.abs(dx)<=cache.bleed and math.abs(dy)<=cache.bleed
        and math.abs(u-cache.u-dx)<.01 and math.abs(v-cache.v-dy)<.01
        and math.abs(p-cache.p-dx)<.01 and math.abs(q-cache.q-dy)<.01
    local settled=translated and dx==cache.shiftX and dy==cache.shiftY
    local far=replay and shouldOverview(ui,doc,z,noCache)
    -- A finished display list can pan inside its guard band without rebuilding.
    if replay and translated and not far and not cache.overview and cache.batch and fontsMatch(cache,smallHeight) then
        cache.shiftX,cache.shiftY=dx,dy
        return cache,dx,dy
    end
    -- A cheap view keeps its details while zooming. Once a build has
    -- yielded, do not spend another full budget on each moving frame.
    local defer=slice and compatible and (#doc.items>=largeItems or cache.overview or cache.slowBuild)
    if far or (defer and not settled) then
        -- Compare against the last displayed camera, not the original anchor.
        -- A moving camera never starts a fresh detail job on alternate frames.
        if not translated or not cache.overview then
            cache=makeOverview(ui,doc,x,y,u,v,p,q,z,cloud,worldScale)
            dx,dy=0,0
        end
        cache.shiftX,cache.shiftY=dx,dy
        cache.pending,cache.waiting=nil,not far
        ui._cmlCanvasCache=cache
        return cache,dx,dy
    end
    local preview
    if cache and cache.overview then
        if slice and compatible then preview=cache end
        local job=preview and preview.pending
        if job and job.worldScale==worldScale and fontsMatch(job,smallHeight) then
            local ready=advance(ui,job,getTimestampMs()+buildMs)
            if not ready then return preview,dx,dy end
            ui._cmlCanvasCache=job
            return job,0,0
        end
        -- Never reuse anchor-only records as detailed paths.
        cache=nil
    end
    if not fontsMatch(cache,smallHeight) then cache=nil end
    local sameView=not noCache and cache and cache.x==x and cache.y==y and cache.u==u and cache.v==v
        and cache.p==p and cache.q==q and cache.zoom==z and cache.worldScale==worldScale and cache.w==ui.width and cache.h==ui.height
    local bleed=replay and #doc.items>=48 and 128 or 0
    local previous,view
    if sameView then view=cache.view
    elseif not noCache and #doc.items>0 and ui.mapAPI.uiToWorldX and ui.mapAPI.uiToWorldY then
        local ok,box=pcall(viewport,ui)
        if ok then view=box end
    end
    if slice or noCache or not cache or not compatible then
        -- Eraser previews share immutable items. Keep only objects in the new frame.
        if sameView and doc.previewSource and doc.previewSource==(cache.doc.previewSource or cache.doc)
            and cache.revision==doc.revision then previous=cache.objects end
        -- A completed detail view can donate its prepared geometry and
        -- measured text. Projection still runs against the new camera.
        local reuse=slice and compatible and cache and not cache.overview
        cache={doc=doc,items=doc.items,revision=doc.revision,
            objects=reuse and cache.objects or {},fonts=reuse and cache.fonts or nil}
    elseif sameView and cache.bleed==bleed and cache.visible then return cache end
    cache.batch,cache.shiftX,cache.shiftY,cache.bleed=nil,0,0,bleed
    cache.expensive=false
    cache.x,cache.y,cache.u,cache.v,cache.p,cache.q=x,y,u,v,p,q
    cache.zoom,cache.w,cache.h,cache.view=z,ui.width,ui.height,view
    cache.worldScale=worldScale
    cache.visible=nil
    if slice then
        cache.cloud=cloud
        local ready=advance(ui,cache,getTimestampMs()+buildMs)
        if ready then
            ui._cmlCanvasCache=cache
            return cache,0,0
        end
        cache.slowBuild=true
        preview=preview or makeOverview(ui,doc,x,y,u,v,p,q,z,cloud,worldScale)
        cache.cloud=preview.cloud
        preview.pending,preview.waiting=cache,nil
        ui._cmlCanvasCache=preview
        return preview,preview.shiftX,preview.shiftY
    end
    projectRange(ui,cache,previous)
    if not noCache then ui._cmlCanvasCache=cache end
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
-- UIElement.DrawLine rounds both ends in B42. Draw float quads instead.
-- The two adjacent solid spans share a cross-section at each ordinary join.
-- Bound the miter at acute turns and avoid folding very short spans over.
local function joinOffset(a,b,c,half)
    local ux,uy=b.x-a.x,b.y-a.y
    local vx,vy=c.x-b.x,c.y-b.y
    local u,v=math.sqrt(ux*ux+uy*uy),math.sqrt(vx*vx+vy*vy)
    if u==0 or v==0 then return end
    ux,uy,vx,vy=ux/u,uy/u,vx/v,vy/v
    local d=1+ux*vx+uy*vy
    if d<.5 or half*math.abs(ux*vy-uy*vx)>.49*math.min(u,v)*d then return end
    b.jx,b.jy=-(uy+vy)*half/d,(ux+vx)*half/d
end
local function joinPath(r)
    local pts=r.points
    if pts.joined then return end
    local n=#pts
    for i=1,n do
        local a,c=pts[i-1] or (r.closed and pts[n]),pts[i+1] or (r.closed and pts[1])
        if a and c then joinOffset(a,pts[i],c,r.width*.5) end
    end
    pts.joined=true
end
local function segment(ui,r,a,b,phase,on,gap)
    local dx,dy=b.x-a.x,b.y-a.y
    local len=math.sqrt(dx*dx+dy*dy)
    if len<=0 or not finite(len) then return phase end
    local extra=ui._cmlBleed or 0
    local px,py=extra,extra
    if ui.setStencilRect and ui.clearStencilRect then
        -- Clipping just the centreline chops a triangle out of a thick
        -- diagonal even when its centre does cross the viewport edge.
        local half=r.width*.5/len
        px,py=extra+math.abs(dy)*half,extra+math.abs(dx)*half
    end
    local lo,hi=slab(0,1,a.x+px,dx,ui.width+2*px)
    lo,hi=slab(lo,hi,a.y+py,dy,ui.height+2*py)
    local ink=r.ink
    if lo<hi then
        dx,dy=dx/len,dy/len
        local function line(i,j)
            local ax,ay=a.x+i*dx,a.y+i*dy
            local bx,by=a.x+j*dx,a.y+j*dy
            if ui.drawPolygon then
                local nx,ny=-dy*r.width*.5,dx*r.width*.5
                local mx,my=nx,ny
                if not on and not b.tip then
                    if i==0 and a.jx then nx,ny=a.jx,a.jy end
                    if j==len and b.jx then mx,my=b.jx,b.jy end
                end
                ui:drawPolygon(nil,ax+nx,ay+ny,bx+mx,by+my,bx-mx,by-my,ax-nx,ay-ny,
                    ink.r,ink.g,ink.b,ink.a)
            elseif ui.drawLine then
                ui:drawLine(nil,ax,ay,bx,by,r.width,ink.a,ink.r,ink.g,ink.b)
            end
        end
        local first,last=lo*len,hi*len
        if on and (last-first)/(on+gap)<2048 then
            local period=on+gap
            local start=first-(first+phase)%period
            local count=0
            while start<last and count<2049 and not ui._cmlFull do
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
    if not ui.drawLine and not ui.drawPolygon then return end
    local s=r.item.style or {}
    local on,gap
    if s.dash=="dashed" then on,gap=8,5
    elseif s.dash=="dotted" then on,gap=1,math.max(3,r.baseWidth+1)
    elseif type(s.dash)=="table" then on,gap=bounded(s.dash[1],8,.5,100000),bounded(s.dash[2],5,.5,100000) end
    if on then
        on,gap=on*r.ratio,gap*r.ratio
        -- Subpixel periods alias to a solid line. Avoid splitting them into
        -- thousands of quads on the way out to the world view.
        if on+gap<1 then on,gap=nil,nil end
    end
    if not on and ui.drawPolygon and #pts>2 then joinPath(r) end
    local phase=bounded(s.dashPhase,0,-100000,100000)*r.ratio
    for i=2,#pts do
        if ui._cmlFull then return end
        phase=segment(ui,r,pts[i-1],pts[i],phase,on,gap)
    end
    if r.closed then segment(ui,r,pts[#pts],pts[1],phase,on,gap) end
    if r.wings then
        for _,wing in ipairs(r.wings) do segment(ui,r,wing.tip,wing,0) end
    end
end
local movablePath={line=true,arrow=true,polyline=true,freehand=true}
local function selectionBounds(ui,r,dx,dy)
    local px,py=3,3
    if r.pathGrip or (r.item and movablePath[r.item.kind]) then
        -- Keep a 24 px grip even for a hairline at minimum zoom.
        px=math.max(px,12-(r.x2-r.x1)*.5)
        py=math.max(py,12-(r.y2-r.y1)*.5)
    end
    return math.max(0,r.x1+dx-px),math.max(0,r.y1+dy-py),
        math.min(ui.width,r.x2+dx+px),math.min(ui.height,r.y2+dy+py)
end
local function outline(ui,r,dx,dy)
    if not r or not ui.drawRectBorder then return end
    local x,y,right,bottom=selectionBounds(ui,r,dx,dy)
    local w,h=right-x,bottom-y
    if w>0 and h>0 then ui:drawRectBorder(x,y,w,h,1,.2,.85,1) end
end
-- Selection is local UI state. Never bake it into a retained display list.
-- Above 128 members use one enclosing outline to bound B42 draw calls.
local function collect(list,r)
    if not list then list={x1=r.x1,y1=r.y1,x2=r.x2,y2=r.y2} end
    if not r.locked and movablePath[r.item.kind] then list.pathGrip=r.item end
    if #list<=128 then list[#list+1]=r end
    list.x1,list.y1=math.min(list.x1,r.x1),math.min(list.y1,r.y1)
    list.x2,list.y2=math.max(list.x2,r.x2),math.max(list.y2,r.y2)
    return list
end
local function drawSelection(ui,selected,list,dx,dy)
    if list and #list<=128 then
        for _,r in ipairs(list) do outline(ui,r,dx,dy) end
    else outline(ui,list or selected,dx,dy) end
end
-- The modal owns these projections. Never mutate the source display list,
-- document or hit-test records while a color picker has the mouse captured.
local function livePreview(ui,cache)
    local w=ui._cmlCanvasProps
    if not w or not w.preview or w.sourceDoc~=cache.doc or w.controller.doc~=cache.doc
        or w.revision~=cache.revision or cache.overview then return end
    local p=w.preview
    if p.selection and w.controller:selectionSet()~=p.selection then return end
    return p
end
local function replacement(ui,cache,r,dx,dy)
    local p=cache.preview
    if not p or p.draft then return end
    if p.source~=r.item and not (p.selection and p.selection[r.item.id]) then return end
    if p.frame~=cache.visible or p.dx~=dx or p.dy~=dy then
        p.frame,p.dx,p.dy,p.records=cache.visible,dx,dy,{}
    end
    if p.records[r] then return p.records[r] end
    local item=p.item or ui._cmlCanvasProps.controller:previewColor(r.item,p.color,p.style)
    local work={doc={items={item}},objects={},zoom=cache.zoom,worldScale=cache.worldScale,bleed=0}
    projectRange(ui,work)
    local record=work.visible[1] or {hidden=true}
    p.records[r]=record
    return record
end
local function paintOne(ui,r,zoom,stencil,outlineOnly,opts)
    if r.hidden then return end
    local box=r.textBox or r
    local inside=stencil or (box.x1>=0 and box.y1>=0 and box.x2<=ui.width and box.y2<=ui.height)
    if r.projection then
        if r.text and r.points then paintPath(ui,r,false) end
        if inside then
            if ui._cmlFontBatch then ui:projected(r) else Projection.draw(ui,r,0,0,opts) end
        end
    elseif r.text then
        if r.points then paintPath(ui,r,false) end
        if inside then r.text:draw(ui,zoom) end
    elseif inside or #r.points>1 then paintPath(ui,r,inside and not outlineOnly) end
end
local function paint(ui,cache,opts,stencil)
    local selected,list
    for _,r in ipairs(cache.visible) do
        local draft=cache.preview and replacement(ui,cache,r,0,0)
        paintOne(ui,draft or r,cache.zoom,stencil,opts.outlineOnly,opts)
        if opts.selectedIds and opts.selectedIds[r.item.id] then list=collect(list,r)
        elseif opts.selectedId and r.item.id==opts.selectedId then selected=r end
    end
    drawSelection(ui,selected,list,0,0)
    return #cache.visible
end
-- A bounded display list saves per-segment clipping, dash splitting and
-- repeated label layout on dense boards. Never persist UI or camera data.
local Batch={_cmlFontBatch=true}
Batch.__index=Batch
function Batch:projected(r)
    self.glyphs=self.glyphs+r.projection.cost
    if self.count>=maxOps or self.count+self.glyphs>=maxQuads then self._cmlFull=true;return end
    self.count=self.count+1
    self[self.count]={6,r}
end
function Batch:drawPolygon(_,a,b,c,d,e,f,g,h,r,s,t,u)
    if self.count>=maxOps or self.count+self.glyphs>=maxQuads then self._cmlFull=true;return end
    self.count=self.count+1
    self[self.count]={1,a,b,c,d,e,f,g,h,r,s,t,u}
end
function Batch:drawRect(x,y,w,h,a,r,g,b)
    if self.count>=maxOps or self.count+self.glyphs>=maxQuads then self._cmlFull=true;return end
    self.count=self.count+1
    self[self.count]={2,x,y,w,h,a,r,g,b}
end
function Batch:drawRectBorder(x,y,w,h,a,r,g,b)
    if self.count>=maxOps or self.count+self.glyphs>=maxQuads then self._cmlFull=true;return end
    self.count=self.count+1
    self[self.count]={3,x,y,w,h,a,r,g,b}
end
function Batch:drawTextZoomed(text,x,y,scale,r,g,b,a,font)
    self.glyphs=self.glyphs+#text
    if self.count>=maxOps or self.count+self.glyphs>=maxQuads then self._cmlFull=true;return end
    self.count=self.count+1
    self[self.count]={4,x,y,text,scale,r,g,b,a,font}
end
function Batch:drawCanvasFont(adapter,font,text,x,y,scale,ink)
    self.glyphs=self.glyphs+#text
    if self.count>=maxOps or self.count+self.glyphs>=maxQuads then self._cmlFull=true;return end
    self.count=self.count+1
    self[self.count]={5,x,y,text,scale,adapter,font,ink}
end
local function intersects(ui,r,dx,dy)
    return r.x2+dx>=0 and r.y2+dy>=0 and r.x1+dx<=ui.width and r.y1+dy<=ui.height
end
-- Do not submit a truncated region, or retry a full unbounded draw after
-- exhaustion. A high-density overview is read-only until detail returns.
local function overview(ui,cache,dx,dy)
    local n=0
    local cells=cache.cells
    local pass=(cache.pass or 0)+1
    cache.pass=pass
    local left,top,right,bottom=-dx,-dy,ui.width-dx,ui.height-dy
    local draw=ui.drawRect
    for _,r in ipairs(cache.visible) do
        if r.x2>=left and r.y2>=top and r.x1<=right and r.y1<=bottom then
            n=n+1
            -- Never let a clipped representative hide a visible neighbour.
            if not cells or cells[r.cell]~=pass then
                if cells then cells[r.cell]=pass end
                local x,y=(r.x1+r.x2)*.5+dx,(r.y1+r.y2)*.5+dy
                if x<1 then x=1 elseif x>ui.width-1 then x=ui.width-1 end
                if y<1 then y=1 elseif y>ui.height-1 then y=ui.height-1 end
                local c=r.ink
                draw(ui,x-1,y-1,3,3,.85,c.r,c.g,c.b)
            end
        end
    end
    if getText and UIFont and ui.width>30 and ui.height>40 then
        local font=UIFont.Small
        local h=Layout.getFontHeight(font)
        local label=Layout.truncateText(font,Glyph.translate((cache.pending or cache.waiting) and "UI_CML_Canvas_Rebuilding" or "UI_CML_Canvas_Overview"),ui.width-24)
        local w=Layout.measureTextWidth(font,label)
        local x=math.floor((ui.width-w)*.5)
        local y=math.max(8,ui.height-h-54)
        ui:drawRect(x-10,y-4,w+20,h+8,.86,.09,.1,.13)
        if ui.drawRectBorder then ui:drawRectBorder(x-10,y-4,w+20,h+8,.75,.96,.72,.22) end
        ui:drawTextZoomed(label,x,y,1,1,.92,.72,1,font)
    end
    return n
end
function Renderer.isOverview(ui,doc)
    return ui~=nil and doc~=nil and ui._cmlOverviewDoc==(doc.previewSource or doc)
end
local function replay(ui,cache,dx,dy,opts)
    local batch=cache.batch
    if batch.overview then return overview(ui,cache,dx,dy) end
    local polygon,rect,text=ui.drawPolygon,ui.drawRect,ui.drawTextZoomed
    local count,first,selected,list=0,1,nil,nil
    for k,r in ipairs(cache.visible) do
        local last=batch.ends[k]
        if intersects(ui,r,dx,dy) then
            count=count+1
            if opts.selectedIds and opts.selectedIds[r.item.id] then list=collect(list,r)
            elseif opts.selectedId and r.item.id==opts.selectedId then selected=r end
            local draft=cache.preview and replacement(ui,cache,r,dx,dy)
            if draft then paintOne(ui,draft,cache.zoom,true,opts.outlineOnly,opts) end
            for i=draft and last+1 or first,last do
                local op=batch[i]
                if op[1]==1 then
                    polygon(ui,nil,op[2]+dx,op[3]+dy,op[4]+dx,op[5]+dy,op[6]+dx,op[7]+dy,op[8]+dx,op[9]+dy,op[10],op[11],op[12],op[13])
                elseif op[1]==2 then rect(ui,op[2]+dx,op[3]+dy,op[4],op[5],op[6],op[7],op[8],op[9])
                elseif op[1]==3 then ui:drawRectBorder(op[2]+dx,op[3]+dy,op[4],op[5],op[6],op[7],op[8],op[9])
                elseif op[1]==4 then text(ui,op[4],op[2]+dx,op[3]+dy,op[5],op[6],op[7],op[8],op[9],op[10])
                elseif op[1]==6 then Projection.draw(ui,op[2],dx,dy,opts)
                else op[6]:draw(ui,op[7],op[4],op[2]+dx,op[3]+dy,op[5],op[8]) end
            end
        end
        first=last+1
    end
    drawSelection(ui,selected,list,dx,dy)
    return count
end
recordBatch=function(ui,cache,outlineOnly,deadline)
    local batch=cache.recording or setmetatable({width=ui.width,height=ui.height,count=0,glyphs=0,ends={},_cmlBleed=cache.bleed,
        setStencilRect=true,clearStencilRect=true},Batch)
    for i=#batch.ends+1,#cache.visible do
        local r=cache.visible[i]
        paintOne(batch,r,cache.zoom,true,outlineOnly)
        batch.ends[i]=batch.count
        if batch._cmlFull then break end
        if deadline and (i%16==0 or r.text or (r.item.style and r.item.style.dash) or (r.points and #r.points>128)) and getTimestampMs()>=deadline then
            cache.recording=batch
            return false
        end
    end
    cache.recording=nil
    if batch._cmlFull and cache.bleed>0 then
        -- Off-screen geometry must not force read-only mode. Retry only
        -- the exact view, with the same hard limits and no extra margin.
        local visible={}
        for _,r in ipairs(cache.visible) do
            if intersects(ui,r,0,0) then visible[#visible+1]=r end
        end
        cache.visible,cache.bleed=visible,0
        return recordBatch(ui,cache,outlineOnly,deadline)
    end
    if batch._cmlFull then batch={overview=true,count=0} end
    cache.batch=batch
    return true
end
local function paintBatch(ui,cache,opts,stencil,dx,dy)
    if cache.overview then return overview(ui,cache,dx or 0,dy or 0) end
    if dx then return replay(ui,cache,dx,dy,opts) end
    if cache.bleed==0 and #cache.visible<48 and not cache.expensive then return paint(ui,cache,opts,stencil) end
    recordBatch(ui,cache,opts.outlineOnly)
    return replay(ui,cache,0,0,opts)
end
local function paintWithDraft(draw,ui,cache,opts,stencil,dx,dy)
    local count=draw(ui,cache,opts,stencil,dx,dy)
    local p=cache.preview
    if p and p.draft and not (cache.batch and cache.batch.overview) then
        -- New text has no display-list slot yet. Draw it in the same clip,
        -- without making the preview selectable or caching it as a real item.
        if p.frame~=cache.visible or p.dx~=dx or p.dy~=dy then
            local work={doc={items={p.item},layers=cache.doc.layers},objects={},
                zoom=cache.zoom,worldScale=cache.worldScale,bleed=0}
            projectRange(ui,work)
            p.frame,p.dx,p.dy,p.record=cache.visible,dx,dy,work.visible[1]
        end
        if p.record then paintOne(ui,p.record,cache.zoom,stencil,opts.outlineOnly,opts) end
    end
    return count
end
function Renderer.draw(ui,doc,opts)
    opts=opts or {}
    local stencil=ui and ui.setStencilRect and ui.clearStencilRect
    local boundedDraw=stencil and ui.drawPolygon and ui.drawRect and ui.drawRectBorder and ui.drawTextZoomed
    local retain=boundedDraw and not (opts.noCache or opts.outlineOnly or doc and doc.previewSource)
    local slice=retain and not opts.synchronous and getTimestampMs and doc and doc.items and #doc.items>=timedItems
    -- Block input until both projection and painting succeed. A failed draw
    -- must not make an invisible stroke editable, even on an empty preview.
    local source=not opts.noCache and ui and doc and (doc.previewSource or doc)
    if source then ui._cmlOverviewDoc=source end
    local built,cache,dx,dy=pcall(frame,ui,doc,opts.noCache,retain,slice)
    if not built then
        if source then Renderer.invalidate(ui) end
        error(cache)
    end
    if not cache then return 0 end
    local preview=not opts.noCache and livePreview(ui,cache)
    if #cache.visible==0 and not cache.overview and not (preview and preview.draft) then
        if source then ui._cmlOverviewDoc=nil end
        return 0
    end
    if stencil then ui:setStencilRect(0,0,ui.width,ui.height) end
    local draw=boundedDraw and paintBatch or paint
    local ok,count
    if preview then
        cache.preview=preview
        ok,count=pcall(paintWithDraft,draw,ui,cache,opts,stencil,dx,dy)
        cache.preview=nil
    else ok,count=pcall(draw,ui,cache,opts,stencil,dx,dy) end
    local readOnly=cache.overview or (cache.batch and cache.batch.overview)
    if not retain then cache.batch=nil end
    if stencil then ui:clearStencilRect() end
    if not ok then error(count) end
    if source and not readOnly then ui._cmlOverviewDoc=nil end
    return count
end
-- Keep the personal display list, draft and picking state isolated even if
-- a third-party map widget raises during a guide draw.
local fields={"_cmlCanvasCache","_cmlOverviewDoc","_cmlCanvasFontRevision","_cmlCanvasEnvironment",
    "_cmlCanvasFilter","_cmlCanvasFilterRevision","_cmlCanvasProps"}
function Renderer.drawLayer(ui,doc,state,opts)
    state=state or {}
    opts=opts or {}
    local saved={}
    for _,key in ipairs(fields) do saved[key],ui[key]=ui[key],state[key] end
    Renderer.setFilter(ui,opts.filter,opts.filterRevision)
    local ok,count=pcall(Renderer.draw,ui,doc,opts)
    for _,key in ipairs(fields) do state[key],ui[key]=ui[key],saved[key] end
    if not ok then error(count) end
    return count
end
-- Marquee selection requires the entire painted screen-space extent.
-- Projected bounds include text padding, arrowheads, line width and camera pan.
-- nil means the view is unsafe, {} means a valid empty selection.
function Renderer.containedIds(ui,doc,x,y,a,b)
    if not ui or not doc or Renderer.isOverview(ui,doc) then return nil end
    local left,top=math.max(0,math.min(x,a)),math.max(0,math.min(y,b))
    local right,bottom=math.min(ui.width,math.max(x,a)),math.min(ui.height,math.max(y,b))
    local cache,dx,dy=frame(ui,doc,false,not doc.previewSource)
    if not cache or cache.overview or (cache.batch and cache.batch.overview) then return nil end
    dx,dy=dx or 0,dy or 0
    local ids,partial,inside={},{},{}
    for _,r in ipairs(cache.visible) do
        if not r.locked and r.item.id and r.x1+dx>=left and r.y1+dy>=top
            and r.x2+dx<=right and r.y2+dy<=bottom then inside[r.item.id]=true end
    end
    -- A hidden, off-screen or partial member excludes the entire group.
    for _,v in ipairs(doc.items) do
        if v.groupId and not inside[v.id] then partial[v.groupId]=true end
    end
    for _,r in ipairs(cache.visible) do
        if inside[r.item.id] and not partial[r.item.groupId] then ids[#ids+1]=r.item.id end
    end
    return ids
end
local function hitRank(r,x,y,margin)
    if r.projection then
        if Projection.hit(r,x,y,margin) then return 1 end
        if not r.text or not r.points then return end
    elseif r.text then
        local b=r.textBox
        if not b or (x>=b.x1-margin and x<=b.x2+margin and y>=b.y1-margin and y<=b.y2+margin) then return 1 end
        if not r.points then return end
    end
    local pts=r.points
    local limit=(margin+r.width*.5)^2
    if r.wings then
        for _,wing in ipairs(r.wings) do
            if Geometry.distanceToSegment2(x,y,wing.tip.x,wing.tip.y,wing.x,wing.y)<=limit then return 1 end
        end
    end
    if #pts==1 then
        local dx=math.max(0,math.abs(x-pts[1].x)-r.width*.5)
        local dy=math.max(0,math.abs(y-pts[1].y)-r.width*.5)
        if dx*dx+dy*dy<=margin*margin then return 1 end
    end
    for j=1,#pts do
        local a,b=pts[j],pts[j+1] or (r.closed and pts[1])
        if b and Geometry.distanceToSegment2(x,y,a.x,a.y,b.x,b.y)<=limit then return 1 end
    end
    if r.closed and Geometry.contains({kind="polygon",points=pts},x,y,0) then
        if r.fill and r.fill.a>0 and (r.quad or r.tris) then return 1 end
        return 2
    end
end
-- Reuse the last successfully painted frame of a detached read-only layer.
-- Never swap in a personal selection list, pick a density dot or project all
-- off-screen paths in response to a click. Confirmation rechecks visibility.
function Renderer.layerHits(ui,doc,state,x,y)
    local hits={}
    local cache=state and state._cmlCanvasCache
    if not cache or not doc or cache.doc~=doc or not cache.visible or state._cmlOverviewDoc
        or cache.overview or (cache.batch and cache.batch.overview)
        or state._cmlCanvasEnvironment~=Fonts.environmentRevision() then return hits end
    local dx,dy=cache.shiftX or 0,cache.shiftY or 0
    if x then x,y=x-dx,y-dy end
    for _,r in ipairs(cache.visible) do
        if intersects(ui,r,dx,dy) and (not x or (x>=r.x1-3 and x<=r.x2+3 and y>=r.y1-3 and y<=r.y2+3
            and hitRank(r,x,y,3))) then
            hits[r.item.id]={x1=r.x1+dx,y1=r.y1+dy,x2=r.x2+dx,y2=r.y2+dy}
        end
    end
    return hits
end
-- Read-only hit test for the eyedropper: includes visible locked items and
-- returns both the item and its screen-space bounding box in one pass.
function Renderer.hitTestReadOnly(ui,doc,x,y,margin)
    if not ui or not doc or Renderer.isOverview(ui,doc) or x<0 or y<0 or x>ui.width or y>ui.height then return nil end
    local cache,dx,dy=frame(ui,doc,false,not doc.previewSource)
    if not cache or cache.overview or (cache.batch and cache.batch.overview) then return nil end
    dx,dy=dx or 0,dy or 0
    x,y=x-dx,y-dy
    margin=math.max(0,margin or 4)
    local hollow,hollowBox
    for i=#cache.visible,1,-1 do
        local r=cache.visible[i]
        if intersects(ui,r,dx,dy) and x>=r.x1-margin and y>=r.y1-margin and x<=r.x2+margin and y<=r.y2+margin then
            local rank=hitRank(r,x,y,margin)
            if rank==1 then
                return r.item,{x1=r.x1+dx,y1=r.y1+dy,x2=r.x2+dx,y2=r.y2+dy}
            elseif rank==2 and not hollow then
                hollow,hollowBox=r.item,{x1=r.x1+dx,y1=r.y1+dy,x2=r.x2+dx,y2=r.y2+dy}
            end
        end
    end
    return hollow,hollowBox
end
-- Only explicit cycling enumerates all overlaps. Normal picks exit at the first painted hit.
function Renderer.hitTest(ui,doc,x,y,margin,stack,selection,selectionCount)
    if not ui or not doc or Renderer.isOverview(ui,doc) or x<0 or y<0 or x>ui.width or y>ui.height then return nil end
    local cache,dx,dy=frame(ui,doc,false,not doc.previewSource)
    if not cache or cache.overview or (cache.batch and cache.batch.overview) then return nil end
    dx,dy=dx or 0,dy or 0
    x,y=x-dx,y-dy
    margin=math.max(0,margin or 4)
    local hollow,grip,large
    for i=#cache.visible,1,-1 do
        local r=cache.visible[i]
        if selection and selection[r.item.id] and intersects(ui,r,dx,dy) then
            if selectionCount and selectionCount>128 then large=collect(large,r) end
            if not grip and movablePath[r.item.kind] and not r.locked then
                local l,t,a,b=selectionBounds(ui,r,dx,dy)
                if x+dx>=l and x+dx<=a and y+dy>=t and y+dy<=b then grip=r.item end
            end
        end
        if not r.locked and intersects(ui,r,dx,dy) and x>=r.x1-margin and y>=r.y1-margin and x<=r.x2+margin and y<=r.y2+margin then
            local rank=hitRank(r,x,y,margin)
            if rank==1 then
                if not stack then return r.item end
                stack[#stack+1]=r.item
            elseif rank==2 then
                if not stack then hollow=hollow or r.item
                else
                    hollow=hollow or {}
                    hollow[#hollow+1]=r.item
                end
            end
        end
    end
    if large and #large>128 and large.pathGrip then
        local l,t,a,b=selectionBounds(ui,large,dx,dy)
        grip=nil
        if x+dx>=l and x+dx<=a and y+dy>=t and y+dy<=b then grip=large.pathGrip end
    end
    if not stack then return hollow,grip end
    if hollow then for _,v in ipairs(hollow) do stack[#stack+1]=v end end
    return stack[1]
end
return Renderer
