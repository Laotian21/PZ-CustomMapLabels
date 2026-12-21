-- Transient map-local drawing aids. No derived points enter the saved document.
local Geo=require("CML_CanvasGeometry")
local Arrange=require("CML_CanvasArrange")
local R=require("CML_CanvasRenderer")
local Layout=require("CML_TextLayout")
local translate=require("CML_GlyphFallback").translate
local Assist={}
local abs,sqrt,floor=math.abs,math.sqrt,math.floor
local function pt(x,y) return {x=x,y=y} end
local function distance(a,b) return sqrt(Geo.distance2(a.x,a.y,b.x,b.y)) end
local function finite(x) return type(x)=="number" and abs(x)<math.huge end
local function tr(key) return translate("UI_CML_CanvasAssist_"..key) end
local radius=9
local function camera(u)
    local x,y=R.project(u,0,0)
    local a,b=R.project(u,16384,0)
    local c,d=R.project(u,0,16384)
    if not x or not a or not c then return end
    a,b,c,d=(a-x)/16384,(b-y)/16384,(c-x)/16384,(d-y)/16384
    local z=u.mapAPI.getZoomF and u.mapAPI:getZoomF() or 0
    if not finite(z) or a*d==b*c then return end
    return {x=x,y=y,a=a,b=b,c=c,d=d,z=z,w=u.width,h=u.height,sx=sqrt(a*a+b*b),sy=sqrt(c*c+d*d)}
end
local function project(f,x,y) return f.x+x*f.a+y*f.c,f.y+x*f.b+y*f.d end
local function same(a,b)
    for k,v in pairs(a) do if b[k]~=v then return false end end
    return true
end
local function put(index,k,v)
    local bucket=index[k]
    if not bucket then bucket={};index[k]=bucket end
    bucket[#bucket+1]=v
end
local function candidates(s,f,mode)
    local c=s.controller
    local doc=c.doc
    local excluded=mode=="move" and c:selectionSet() or nil
    local omit=mode=="vertex" and c.selectedId or nil
    local old=s.assistIndex
    local axes=mode=="move" and s.guides or false
    if old and old.doc==doc and old.rev==doc.revision and old.excluded==excluded and old.omit==omit
        and old.axes==axes and same(f,old.frame) then return old end
    local index={doc=doc,rev=doc.revision,excluded=excluded,omit=omit,axes=axes,frame=f,cells={},xs={},ys={},count=0}
    local visible={}
    for _,l in ipairs(doc.layers or {{id="default"}}) do visible[l.id]=l.visible~=false end
    local function add(x,y,kind)
        local u,v=project(f,x,y)
        if u<0 or v<0 or u>=f.w or v>=f.h then return end
        local p={x=x,y=y,u=u,v=v,kind=kind}
        index.count=index.count+1
        put(index.cells,floor(u/radius)+floor(v/radius)*65536,p)
        if axes then
            put(index.xs,floor(x*f.sx/radius),p)
            put(index.ys,floor(y*f.sy/radius),p)
        end
    end
    for i=#doc.items,1,-1 do
        local item=doc.items[i]
        if item.id~=omit and not (excluded and excluded[item.id]) and visible[item.layerId or "default"] and Geo.isMapVisible(item,f.z) then
            if item.points then
                local ps=item.points
                local prev=item.kind=="polygon" and ps[#ps] or nil
                local x1,x2,y1,y2=ps[1].x,ps[1].x,ps[1].y,ps[1].y
                for k,p in ipairs(ps) do
                    if item.kind~="freehand" or k==1 or k==#ps then add(p.x,p.y,"End") end
                    if prev and item.kind~="freehand" then add((prev.x+p.x)/2,(prev.y+p.y)/2,"Middle") end
                    x1,x2=math.min(x1,p.x),math.max(x2,p.x);y1,y2=math.min(y1,p.y),math.max(y2,p.y)
                    prev=p
                end
                if #ps>2 then add((x1+x2)/2,(y1+y2)/2,"Center") end
            elseif item.x1 then
                local a,b,x,y=item.x1,item.y1,item.x2,item.y2
                local mx,my=(a+x)/2,(b+y)/2
                add(a,b,"End");add(x,y,"End");add(a,y,"End");add(x,b,"End")
                add(mx,b,"Middle");add(mx,y,"Middle");add(a,my,"Middle");add(x,my,"Middle");add(mx,my,"Center")
            elseif item.cx then
                local a,b,x,y=item.cx,item.cy,item.r or item.rx,item.r or item.ry
                add(a,b,"Center");add(a-x,b,"End");add(a+x,b,"End");add(a,b-y,"End");add(a,b+y,"End")
            elseif item.leader then
                local tip=item.leader
                add(item.x,item.y,"End");add(tip.x,tip.y,"End")
                add((item.x+tip.x)/2,(item.y+tip.y)/2,"Middle")
            elseif item.x then add(item.x,item.y,"Center") end
        end
    end
    -- Preserve coverage of a crowded cell even when hundreds of topmost
    -- vertices overlap one corner. Each representative is within one pixel
    -- of any discarded neighbour. Exact ties keep the uppermost object.
    for key,cell in pairs(index.cells) do
        if #cell>256 then
            local seen,compact={},{}
            for _,p in ipairs(cell) do
                local k=floor((p.u%radius)*16/radius)+16*floor((p.v%radius)*16/radius)
                if not seen[k] then compact[#compact+1]=p;seen[k]=true end
            end
            index.cells[key]=compact
        end
    end
    s.assistIndex=index
    return index
end
local function nearest(index,u,v)
    local x,y=floor(u/radius),floor(v/radius)
    local best,dist=nil,radius*radius
    for i=x-1,x+1 do for j=y-1,y+1 do
        local cell=index.cells[i+j*65536]
        if cell then
            for k=1,#cell do
                local p=cell[k]
                local d=Geo.distance2(u,v,p.u,p.v)
                if d<dist then best,dist=p,d end
                if d==0 then return p end
            end
        end
    end end
    return best
end
local function axis(index,p,key,scale,other)
    local bucket=floor(p[key]*scale/radius)
    local best,delta,gap=nil,5,math.huge
    for j=bucket-1,bucket+1 do
        local cell=index[j]
        if cell then
            for i=1,math.min(#cell,512) do
                local v=cell[i]
                local d=abs(p[key]-v[key])*scale
                local g=abs(p[other]-v[other])
                if d<delta or (d==delta and g<gap) then best,delta,gap=v,d,g end
            end
        end
    end
    return best
end
local function constrain(origin,p,k)
    local dx,dy=p.x-origin.x,p.y-origin.y
    local a,b=abs(dx),abs(dy)
    local n
    if k=="rect" or k=="ellipse" or k=="square" then n=math.max(a,b)
    elseif k=="line" or k=="arrow" or k=="polyline" or k=="polygon" then
        if b<=a*.41421356237 then return pt(p.x,origin.y) end
        if a<=b*.41421356237 then return pt(origin.x,p.y) end
        n=(a+b)/2
    else return end
    return pt(origin.x+(dx<0 and -n or n),origin.y+(dy<0 and -n or n))
end
local function angle(x,y)
    if x==0 then return y<0 and 270 or (y==0 and 0 or 90) end
    local a=math.atan(y/x)*180/math.pi
    return (a+(x<0 and 180 or 0)+360)%360
end
local function accumulated(s,ps)
    local prior=s.assistLength
    if not prior or prior.ps~=ps or prior.n>#ps or prior.last~=ps[prior.n] then prior={ps=ps,n=0,length=0} end
    for i=math.max(2,prior.n+1),#ps do prior.length=prior.length+distance(ps[i-1],ps[i]) end
    prior.n,prior.last=#ps,ps[#ps];s.assistLength=prior
    return prior.length
end
local function resolve(s,p,origin,tool,mode,f)
    local info={mode=mode,origin=origin,tool=tool}
    local ps=s.pen and s.pen.points
    local shift=mode=="draw" and origin and isShiftKeyDown and isShiftKeyDown()
    local locked=origin and mode=="draw" and (shift or tool=="square") and constrain(origin,p,tool)
    if locked then p=locked;info.constrained=true
    else
        local found
        if f and (s.smartSnap or (s.guides and mode=="move")) then
            local u,v=project(f,p.x,p.y)
            if s.smartSnap and ps and ((tool=="polygon" and #ps>=3) or (tool=="polyline" and #ps>=2)) then
                local x,y=project(f,ps[1].x,ps[1].y)
                if x>=0 and y>=0 and x<f.w and y<f.h and Geo.distance2(u,v,x,y)<radius*radius then
                    found={x=ps[1].x,y=ps[1].y,kind="Close"};info.closing=true
                end
            end
            local index=candidates(s,f,mode)
            if not found and s.smartSnap then found=nearest(index,u,v) end
            if found then p=pt(found.x,found.y);info.hit=found.kind end
            if index.axes then
                info.xGuide=axis(index.xs,p,"x",f.sx,"y")
                info.yGuide=axis(index.ys,p,"y",f.sy,"x")
                if not found and s.smartSnap then
                    if info.xGuide then p.x=info.xGuide.x end
                    if info.yGuide then p.y=info.yGuide.y end
                end
            end
        end
        if s.snap and not found then
            local x,y=Arrange.snap(p.x,p.y,s.gridStep)
            if not (s.smartSnap and info.xGuide) then p.x=x end
            if not (s.smartSnap and info.yGuide) then p.y=y end
        end
    end
    info.point=p
    if origin and s.measure then
        local dx,dy=p.x-origin.x,p.y-origin.y
        info.distance=distance(origin,p);info.angle=angle(dx,dy)
        if mode=="draw" then
            if tool=="rect" or tool=="square" then info.width,info.height=abs(dx),abs(dy)
            elseif tool=="ellipse" then info.width,info.height=abs(dx)*2,abs(dy)*2
            elseif tool=="circle" then info.width,info.height=info.distance*2,info.distance*2 end
        end
        if ps and #ps>1 and (tool=="polyline" or tool=="polygon") then info.total=accumulated(s,ps)+info.distance end
    end
    s.assist=info
    return p
end
function Assist.point(s,raw,origin,tool,mode)
    if not raw then s.assist=nil;return end
    local p=pt(raw.x,raw.y)
    if not (s.snap or s.guides or s.measure or s.smartSnap or tool=="square" or (mode=="draw" and isShiftKeyDown)) then s.assist=nil;return p end
    local f
    if s.smartSnap or (mode=="move" and s.guides) then
        local ok,value=pcall(camera,s.ui)
        if ok then f=value end
    end
    return resolve(s,p,origin,tool,mode,f)
end
function Assist.clear(s) s.assist,s.assistIndex,s.assistLength=nil,nil,nil end
local function units(n) return string.format("%.2f",n).." "..tr("Tiles") end
local function label(u,x,y,str)
    if not UIFont or not u.drawRect or not (u.drawTextZoomed or u.drawText) or u.width<50 then return end
    local font=UIFont.Small
    local h=Layout.getFontHeight(font)+6
    if u.height<h then return end
    str=Layout.truncateText(font,str,u.width-20)
    local w=Layout.measureTextWidth(font,str)+12
    x,y=math.max(0,math.min(x,u.width-w)),math.max(0,math.min(y,u.height-h))
    u:drawRect(x,y,w,h,.93,.06,.09,.12)
    if u.drawTextZoomed then u:drawTextZoomed(str,x+6,y+3,1,.96,.98,1,1,font)
    else u:drawText(str,x+6,y+3,.96,.98,1,1,font) end
end
local function line(u,x,y,a,b)
    if not u.drawLine or a<0 or b<0 or a>=u.width or b>=u.height then return end
    u:drawLine(nil,x,y,a,b,1,.92,.26,.87,1)
end
local function guide(u,p,target,key)
    if not target then return end
    local dx,dy=p.x-target.x,p.y-target.y
    local a,b=R.project(u,key=="x" and target.x or p.x,key=="y" and target.y or p.y)
    if not a or a<0 or b<0 or a>=u.width or b>=u.height then return end
    line(u,a,b,target.u,target.v)
    local gap=abs(key=="x" and dy or dx)
    if Geo.distance2(a,b,target.u,target.v)>10000 then label(u,(a+target.u)/2+4,(b+target.v)/2,units(gap)) end
end
function Assist.draw(s)
    local v,u=s.assist,s.ui
    if not v or not u or not u.mapAPI then return end
    local p=v.point
    local x,y=R.project(u,p.x,p.y)
    if not x or x<0 or y<0 or x>=u.width or y>=u.height then return end
    if s.guides then
        guide(u,p,v.xGuide,"x");guide(u,p,v.yGuide,"y")
        if v.origin and v.mode~="move" then
            local a,b=R.project(u,v.origin.x,v.origin.y)
            if a then line(u,x,y,a,b) end
        end
    end
    local parts={}
    if s.smartSnap and v.hit then
        if u.drawRectBorder and x>=5 and y>=5 and x+5<u.width and y+5<u.height then
            u:drawRectBorder(x-5,y-5,10,10,1,.2,.98,.8)
        end
        parts[1]=tr(v.hit)
    end
    if s.measure and v.width then
        parts[#parts+1]=string.format("%.2f x %.2f",v.width,v.height).." "..tr("Tiles")
    elseif s.measure and v.distance then
        parts[#parts+1]=units(v.distance)
        parts[#parts+1]=string.format("%.1f",v.angle).." "..tr("Degrees")
        if v.total then parts[#parts+1]=tr("Total").." "..units(v.total) end
    end
    if #parts>0 then label(u,x+14,y+14,table.concat(parts,"  /  ")) end
end
return Assist
