-- Number markers and callouts are single editable notes. Keep both anchors
-- in world space so clipping, export, undo and import all see one object.
local Model=require("CML_CanvasModel")
local Geometry=require("CML_CanvasGeometry")
local A={}

function A.tool(v)
    if v.numbered then return "number" end
    if v.leader then return "callout" end
    return v.kind
end

-- Only called on placement, never while rendering or moving the pointer.
function A.nextNumber(doc)
    local n=0
    for _,v in ipairs(doc.items) do
        if v.numbered then n=math.max(n,tonumber(v.text) or 0) end
    end
    if n<999999 then return tostring(n+1) end
end

function A.number(doc,p,layer,style)
    local text=A.nextNumber(doc)
    if not text then return nil,"number limit" end
    local s=Model.clone(style or {})
    s.align=s.align or "center"
    return {kind="note",text=text,numbered=true,x=p.x,y=p.y,layerId=layer,style=s}
end

function A.callout(tip,body,layer,style)
    return {kind="note",text="",x=body.x,y=body.y,leader={x=tip.x,y=tip.y},
        layerId=layer,style=Model.clone(style or {})}
end

-- Intersect the ray from the centre to the target with the actual laid-out
-- note, including line wrapping and padding. Never run a line through text.
function A.connector(box,x,y)
    local cx,cy=(box.x1+box.x2)*.5,(box.y1+box.y2)*.5
    local dx,dy=x-cx,y-cy
    local t=1
    if dx~=0 then t=math.min(t,(box.x2-cx)/math.abs(dx)) end
    if dy~=0 then t=math.min(t,(box.y2-cy)/math.abs(dy)) end
    if t>=1 then return end
    return {x=cx+dx*t,y=cy+dy*t},{x=x,y=y}
end

-- Find the first contact when walking back from the tip. An isometric
-- projection can put the second leg through the box even with an outside bend.
local function slab(a,d,lo,hi,t0,t1)
    if d==0 then
        if a<lo or a>hi then return 1,0 end
        return t0,t1
    end
    local u,v=(lo-a)/d,(hi-a)/d
    return math.max(t0,math.min(u,v)),math.min(t1,math.max(u,v))
end
local function contact(box,a,b)
    local dx,dy=b.x-a.x,b.y-a.y
    local lo,hi=slab(a.x,dx,box.x1,box.x2,0,1)
    lo,hi=slab(a.y,dy,box.y1,box.y2,lo,hi)
    if lo<=hi then return {x=a.x+dx*lo,y=a.y+dy*lo} end
end
local function path(ui,item,box,project)
    local world=Geometry.leaderPoints(item)
    local tip=world[#world]
    local x,y=project(ui,tip.x,tip.y)
    if not x then return false end
    if not item.leaderRoute then
        local a,b=A.connector(box,x,y)
        if a then return {a,b} end
        return nil
    end
    local pts={{x=x,y=y}}
    for i=#world-1,1,-1 do
        local px,py=project(ui,world[i].x,world[i].y)
        if not px then return false end
        local a,b=pts[1],{x=px,y=py}
        local edge=contact(box,a,b)
        if edge then
            if Geometry.distance2(a.x,a.y,edge.x,edge.y)>1e-10 then table.insert(pts,1,edge) end
            if #pts>1 then return pts end
            return nil
        end
        if i==1 then
            -- A temporary font fit may displace the entire box off its anchor.
            local start=A.connector(box,a.x,a.y)
            if start then table.insert(pts,1,start) end
        else table.insert(pts,1,b) end
    end
    if #pts>1 then return pts end
end
-- Independent open segments use the existing arrow-wing representation so
-- drawing, hit testing, swept erasure and marquee bounds agree.
local function bracket(box,side,ratio,width,wings)
    local gap=2*ratio+width*.5
    local x=(side<0 and box.x1 or box.x2)+side*gap
    local outer=x+side*math.min(6*ratio,(box.y2-box.y1)*.4)
    local a,b={x=outer,y=box.y1},{x=outer,y=box.y2}
    wings[#wings+1]={tip=a,x=x,y=a.y}
    wings[#wings+1]={tip=a,x=b.x,y=b.y}
    wings[#wings+1]={tip=b,x=x,y=b.y}
    return outer+side*width*.5
end
function A.decorate(ui,r,project,arrowWings)
    local item=r.item
    local style=item.style or {}
    local side=style.bracket
    r.textBox,r.points,r.wings,r.gripRight=nil,nil,nil,nil
    if not item.leader and not side then return true end
    local box={x1=r.x1,y1=r.y1,x2=r.x2,y2=r.y2}
    r.textBox=box
    if r.ink.a<=0 then return true end
    local points,wings=nil,{}
    if item.leader then
        points=path(ui,item,box,project)
        if points==false then return false end
        if points then
            local direction=style.arrow or "end"
            if direction~="end" then arrowWings(points,1,1,wings,r.width,r.ratio) end
            if direction~="start" then arrowWings(points,#points,-1,wings,r.width,r.ratio) end
        end
    end
    if side=="left" or side=="both" then bracket(box,-1,r.ratio,r.width,wings) end
    if side=="right" or side=="both" then r.gripRight=bracket(box,1,r.ratio,r.width,wings) end
    if not points and #wings==0 then return true end
    r.points,r.wings=points or {},wings
    local margin=r.width*.5
    local function extend(v)
        r.x1,r.y1=math.min(r.x1,v.x-margin),math.min(r.y1,v.y-margin)
        r.x2,r.y2=math.max(r.x2,v.x+margin),math.max(r.y2,v.y+margin)
    end
    for _,p in ipairs(r.points) do extend(p) end
    for _,w in ipairs(wings) do extend(w.tip);extend(w) end
    return true
end

return A
