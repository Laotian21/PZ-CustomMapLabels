-- P4 shared geometry and hit-testing. Coordinates are world-space in items.
local G={}
local function finite(v) return type(v)=="number" and v==v and v<math.huge and v>-math.huge end
-- The route is authored from the note to its target, before map projection.
-- A collapsed elbow has no segment of its own and must not change the arrow.
function G.leaderPoints(item)
    local p={{x=item.x,y=item.y}}
    local tip=item.leader
    if tip then
        if item.x~=tip.x and item.y~=tip.y then
            if item.leaderRoute=="hv" then p[2]={x=tip.x,y=item.y}
            elseif item.leaderRoute=="vh" then p[2]={x=item.x,y=tip.y} end
        end
        p[#p+1]=tip
    end
    return p
end
local function pts(item)
    if type(item.points)=="table" and #item.points>0 then return item.points end
    if item.kind=="circle" or item.kind=="ellipse" then
        if finite(item.cx) and finite(item.cy) then return {{x=item.cx,y=item.cy}} end
    end
    if finite(item.x) and finite(item.y) then return G.leaderPoints(item) end
    return {}
end
function G.bounds(item)
    if type(item)~="table" then return nil end
    local pad=tonumber(item.style and item.style.width) or 0
    if item.kind=="rect" and finite(item.x1) and finite(item.y1) and finite(item.x2) and finite(item.y2) then
        return math.min(item.x1,item.x2)-pad,math.min(item.y1,item.y2)-pad,
            math.max(item.x1,item.x2)+pad,math.max(item.y1,item.y2)+pad
    end
    if item.kind=="circle" and finite(item.cx) and finite(item.cy) and finite(item.r) then
        return item.cx-item.r-pad,item.cy-item.r-pad,item.cx+item.r+pad,item.cy+item.r+pad
    end
    if item.kind=="ellipse" and finite(item.cx) and finite(item.cy) and finite(item.rx) and finite(item.ry) then
        return item.cx-item.rx-pad,item.cy-item.ry-pad,item.cx+item.rx+pad,item.cy+item.ry+pad
    end
    local p=pts(item);if #p==0 then return nil end
    local x1,y1,x2,y2=p[1].x,p[1].y,p[1].x,p[1].y
    for _,v in ipairs(p) do x1=math.min(x1,v.x);y1=math.min(y1,v.y);x2=math.max(x2,v.x);y2=math.max(y2,v.y) end
    return x1-pad,y1-pad,x2+pad,y2+pad
end
function G.distance2(ax,ay,bx,by)
    local dx,dy=ax-bx,ay-by;return dx*dx+dy*dy
end
function G.distanceToSegment2(px,py,ax,ay,bx,by)
    local dx,dy=bx-ax,by-ay;local len=dx*dx+dy*dy
    if len<=0 then return G.distance2(px,py,ax,ay),0 end
    local t=((px-ax)*dx+(py-ay)*dy)/len;t=math.max(0,math.min(1,t))
    return G.distance2(px,py,ax+t*dx,ay+t*dy),t
end
local function nearPath(item,x,y,r)
    local p=pts(item);if #p==1 then return G.distance2(x,y,p[1].x,p[1].y)<=r*r end
    for i=2,#p do if G.distanceToSegment2(x,y,p[i-1].x,p[i-1].y,p[i].x,p[i].y)<=r*r then return true end end
    return false
end
local function insidePolygon(p,x,y)
    local hit=false;local j=#p
    for i=1,#p do
        local a,b=p[i],p[j]
        if ((a.y>y)~=(b.y>y)) and x<(b.x-a.x)*(y-a.y)/(b.y-a.y)+a.x then hit=not hit end
        j=i
    end
    return hit
end
function G.contains(item,x,y,margin)
    margin=margin or 0
    local kind=item.kind
    if kind=="polygon" then
        local p=item.points or {}
        if #p<3 then return false end
        local r=margin+(item.style and item.style.width or 0)/2
        return insidePolygon(p,x,y) or nearPath(item,x,y,r) or G.distanceToSegment2(x,y,p[1].x,p[1].y,p[#p].x,p[#p].y)<=r*r
    elseif kind=="rect" then
        if item.points and not item.x1 and #item.points==2 then
            local a,b=item.points[1],item.points[2]
            return G.contains({kind="rect",x1=a.x,y1=a.y,x2=b.x,y2=b.y},x,y,margin)
        end
        if not (finite(item.x1) and finite(item.y1) and finite(item.x2) and finite(item.y2)) then return false end
        return x>=math.min(item.x1,item.x2)-margin and x<=math.max(item.x1,item.x2)+margin
            and y>=math.min(item.y1,item.y2)-margin and y<=math.max(item.y1,item.y2)+margin
    elseif kind=="circle" or kind=="ellipse" then
        local p=pts(item)[1]
        local rx=item.kind=="circle" and (item.r or item.radius or 0) or (item.rx or item.radiusX or 0)
        local ry=item.kind=="circle" and rx or (item.ry or item.radiusY or rx)
        if rx<=0 or ry<=0 then return false end
        local extra=(item.style and tonumber(item.style.width) or 0)/2+margin
        return ((x-p.x)/(rx+extra))^2+((y-p.y)/(ry+extra))^2<=1
    elseif item.leader or kind=="line" or kind=="polyline" or kind=="arrow" or kind=="freehand" then
        return nearPath(item,x,y,margin+(item.style and item.style.width or 0)/2)
    end
    local p=pts(item)[1]
    return p and G.distance2(x,y,p.x,p.y)<=margin*margin
end
-- Match the renderer's color precedence. Do not filter exports or list
-- selection: even a transparent path must remain editable from the list.
function G.isMapVisible(item,zoom)
    local s=item.style
    if item.visible==false then return false end
    if not s then return not zoom or (zoom>=0 and zoom<=24) end
    if s.visible==false or (zoom and (zoom<(s.minZoom or 0) or zoom>(s.maxZoom or 24))) then return false end
    if item.kind~="freehand" then return true end
    local ink=s.color or s.stroke
    local a=type(ink)=="table" and (ink.a or ink[4])
    return (a or s.a or s.alpha or 1)>0
end
function G.hitTest(items,x,y,margin,layerId)
    margin=margin or 4
    for i=#items,1,-1 do
        local item=items[i]
        if not item.locked and (not layerId or (item.layerId or "default")==layerId) and G.isMapVisible(item)
            and G.contains(item,x,y,margin) then return item,i end
    end
end
function G.translate(item,dx,dy)
    if item.leader then item.leader.x=item.leader.x+dx;item.leader.y=item.leader.y+dy end
    if type(item.points)=="table" then for _,p in ipairs(item.points) do p.x=p.x+dx;p.y=p.y+dy end
    elseif finite(item.x) and finite(item.y) then item.x=item.x+dx;item.y=item.y+dy end
    if item.kind=="rect" and item.x1 then item.x1=item.x1+dx;item.x2=item.x2+dx;item.y1=item.y1+dy;item.y2=item.y2+dy end
    if item.kind=="circle" or item.kind=="ellipse" then item.cx=item.cx+dx;item.cy=item.cy+dy end
    return item
end
function G.scale(item,anchor,sx,sy)
    sy=sy or sx
    if type(item.points)=="table" then
        for _,p in ipairs(item.points) do p.x=anchor.x+(p.x-anchor.x)*sx;p.y=anchor.y+(p.y-anchor.y)*sy end
    elseif finite(item.x) and finite(item.y) then item.x=anchor.x+(item.x-anchor.x)*sx;item.y=anchor.y+(item.y-anchor.y)*sy end
    if item.kind=="icon" then
        item.style=item.style or {}
        item.style.scale=math.max(.05,math.min(16,(item.style.scale or 1)*math.abs(sx)))
    elseif item.kind=="text" or item.kind=="note" then
        item.style=item.style or {}
        item.style.fontSize=(item.style.fontSize or 16)*math.abs(sx)
        if item.style.titleSize then item.style.titleSize=math.max(4,math.min(256,item.style.titleSize*math.abs(sx))) end
        for _,row in ipairs(item.style.lineStyles or {}) do
            if row.fontSize then row.fontSize=math.max(4,math.min(256,row.fontSize*math.abs(sx))) end
        end
        if item.style.layout and item.style.wrapWidth then
            item.style.wrapWidth=math.max(1,math.min(4096,item.style.wrapWidth*math.abs(sx)))
        end
        if item.leader then
            item.leader.x=anchor.x+(item.leader.x-anchor.x)*sx
            item.leader.y=anchor.y+(item.leader.y-anchor.y)*sy
        end
    elseif item.kind=="rect" and item.x1 then
        item.x1=anchor.x+(item.x1-anchor.x)*sx;item.x2=anchor.x+(item.x2-anchor.x)*sx
        item.y1=anchor.y+(item.y1-anchor.y)*sy;item.y2=anchor.y+(item.y2-anchor.y)*sy
        if item.x1>item.x2 then item.x1,item.x2=item.x2,item.x1 end
        if item.y1>item.y2 then item.y1,item.y2=item.y2,item.y1 end
    elseif item.kind=="circle" then
        item.cx=anchor.x+(item.cx-anchor.x)*sx;item.cy=anchor.y+(item.cy-anchor.y)*sy
        item.r=item.r*math.abs(sx)
    elseif item.kind=="ellipse" then
        item.cx=anchor.x+(item.cx-anchor.x)*sx;item.cy=anchor.y+(item.cy-anchor.y)*sy
        item.rx=item.rx*math.abs(sx);item.ry=item.ry*math.abs(sy)
    end
    if item.radius then item.radius=item.radius*sx end
    if item.radiusX then item.radiusX=item.radiusX*sx end
    if item.radiusY then item.radiusY=item.radiusY*sy end
    return item
end
local function clone(v,seen)
    if type(v)~="table" then return v end
    seen=seen or {};if seen[v] then return seen[v] end
    local out={};seen[v]=out
    for k,x in pairs(v) do out[clone(k,seen)]=clone(x,seen) end
    return out
end
function G.cloneSelection(items)
    local out={}
    for _,item in ipairs(items or {}) do out[#out+1]=clone(item) end
    return out
end
-- Smoothing is derived from the master path. Painting and erasing use the
-- same projected curve, independent of the display decimator.
function G.smoothedPoints(item)
    local ps=item.points
    local amount=math.min(1,math.max(0,(item.style or {}).smoothing or 0))*.5
    if amount==0 or #ps<3 then return ps end
    local out={ps[1]}
    for i=2,#ps-1 do
        local a,v,b=ps[i-1],ps[i],ps[i+1]
        out[i]={x=v.x+amount*((a.x+b.x)*.5-v.x),y=v.y+amount*((a.y+b.y)*.5-v.y)}
    end
    out[#ps]=ps[#ps];return out
end
return G
