-- World-space arrangement. The controller owns permission checks and commits.
local Geometry=require("CML_CanvasGeometry")
local Arrange={}
local function finite(n) return type(n)=="number" and math.abs(n)<math.huge end
local axes={left="x",centerX="x",right="x",top="y",centerY="y",bottom="y",distributeX="x",distributeY="y"}
function Arrange.plan(items,mode)
    local axis=axes[mode]
    if not axis or type(items)~="table" then return nil,"invalid arrangement" end
    local count=0
    for k in pairs(items) do
        if not finite(k) or k<1 or k>#items or k~=math.floor(k) then return nil,"invalid selection" end
        count=count+1
    end
    if count~=#items then return nil,"invalid selection" end
    local dist=mode=="distributeX" or mode=="distributeY"
    local units,groups,seen={},{},{}
    local low,high=math.huge,-math.huge
    for i,v in ipairs(items) do
        if type(v)~="table" or type(v.id)~="string" or seen[v.id] then return nil,"invalid selection" end
        seen[v.id]=true
        -- Width is screen-space. Bounds of a label reduce to its anchor.
        local shape=v
        if v.style and v.style.width then
            shape={}
            for k,value in pairs(v) do if k~="style" then shape[k]=value end end
        end
        local x,y,x2,y2=Geometry.bounds(shape)
        if not finite(x) or not finite(y) or not finite(x2) or not finite(y2) then return nil,"invalid bounds" end
        local a,b=x,x2
        if axis=="y" then a,b=y,y2 end
        local u=v.groupId and groups[v.groupId]
        if not u then
            u={first=i,low=a,high=b,ids={}}
            units[#units+1]=u
            if v.groupId then groups[v.groupId]=u end
        end
        u.ids[#u.ids+1]=v.id
        u.low,u.high=math.min(u.low,a),math.max(u.high,b)
        low,high=math.min(low,a),math.max(high,b)
    end
    if #units<(dist and 3 or 2) then return nil,"too few units" end
    for _,u in ipairs(units) do u.center=(u.low+u.high)*.5 end
    if dist then
        table.sort(units,function(a,b)
            if a.center==b.center then return a.first<b.first end
            return a.center<b.center
        end)
    end
    local out={}
    for i,u in ipairs(units) do
        local d=0
        if dist then
            -- Keep both outer centres fixed, even with unequal object sizes.
            if i>1 and i<#units then
                d=units[1].center+(units[#units].center-units[1].center)*(i-1)/(#units-1)-u.center
            end
        elseif mode=="left" or mode=="top" then d=low-u.low
        elseif mode=="right" or mode=="bottom" then d=high-u.high
        else d=(low+high)*.5-u.center end
        if math.abs(d)<1e-9 then d=0 end
        for _,id in ipairs(u.ids) do out[id]={dx=axis=="x" and d or 0,dy=axis=="y" and d or 0} end
    end
    return out
end

local function nearest(v,step)
    local n=math.floor(math.abs(v)/step+.5)*step
    if not finite(n) then return v end
    return v<0 and -n or n
end
function Arrange.snap(x,y,step)
    if not finite(step) or step<=0 or not finite(x) or not finite(y) then return x,y end
    return nearest(x,step),nearest(y,step)
end

-- For each world axis solve a*x+b*y=value in map-local pixels. No per-line
-- Java projections, no temporary stencil, and no points outside the viewport.
local function lines(ui,w,h,origin,right,bottom,step)
    local a,b=(right-origin)/w,(bottom-origin)/h
    local low=math.min(0,right-origin)+math.min(0,bottom-origin)
    local high=math.max(0,right-origin)+math.max(0,bottom-origin)
    local start=math.ceil((origin+low)/step)
    local count=math.floor((origin+high)/step)-start+1
    if not finite(count) or count>48 or count<1 then return 0 end
    local n=0
    for i=0,count-1 do
        local value=(start+i)*step-origin
        local x,y,p,q
        if a==0 then x,p=0,w;y,q=value/b,value/b
        elseif b==0 then x,p=value/a,value/a;y,q=0,h
        elseif math.abs(b)>=math.abs(a) then
            local l,r=value/a,(value-b*h)/a
            x,p=math.max(0,math.min(l,r)),math.min(w,math.max(l,r))
            y,q=(value-a*x)/b,(value-a*p)/b
        else
            local t,d=value/b,(value-a*w)/b
            y,q=math.max(0,math.min(t,d)),math.min(h,math.max(t,d))
            x,p=(value-b*y)/a,(value-b*q)/a
            if x>p then x,p,y,q=p,x,q,y end
        end
        if x<=p and p>=0 and x<=w and (p-x>=1 or math.abs(q-y)>=1) then
            ui:drawLine(nil,math.max(0,x),math.max(0,math.min(h,y)),math.min(w,p),math.max(0,math.min(h,q)),1,.22,.28,.66,.83)
            n=n+1
        end
    end
    return n
end
function Arrange.drawGrid(ui,step)
    local api=ui and ui.mapAPI
    if not api or not ui.drawLine or not api.uiToWorldX or not api.uiToWorldY
        or not api.worldToUIX or not api.worldToUIY or not finite(step) or step<=0 then return 0 end
    local w,h=ui.width,ui.height
    if not finite(w) or not finite(h) or w<2 or h<2 then return 0 end
    local x,y={},{}
    for i=1,4 do
        local px,py=(i-1)%2*w,math.floor((i-1)/2)*h
        local a,b=api:uiToWorldX(px,py),api:uiToWorldY(px,py)
        if not finite(a) or not finite(b) then return 0 end
        local u,v=api:worldToUIX(a,b),api:worldToUIY(a,b)
        if not finite(u) or not finite(v) or math.abs(u-px)>1 or math.abs(v-py)>1 then return 0 end
        x[i],y[i]=a,b
    end
    local ax,bx=x[2]-x[1],x[3]-x[1]
    local ay,by=y[2]-y[1],y[3]-y[1]
    if ax*by==ay*bx then return 0 end
    -- Display only major lines at distant zoom. Never change the snap step.
    local span=math.max(math.abs(ax)+math.abs(bx),math.abs(ay)+math.abs(by))
    local rate=math.max(math.abs(ax)/w+math.abs(bx)/h,math.abs(ay)/w+math.abs(by)/h)
    local pitch=step*math.max(1,math.ceil(math.max(span/47,rate*12)/step))
    if not finite(pitch) or pitch<=0 then return 0 end
    return lines(ui,w,h,x[1],x[2],x[3],pitch)+lines(ui,w,h,y[1],y[2],y[3],pitch)
end
return Arrange
