-- Pure world-space geometry for the independent canvas.
-- Shapes are data objects and never call map/UI APIs.
local Shapes={}
local EPS=1e-7
local MAX_POINTS=4096
local function finite(v) return type(v)=="number" and v==v and math.abs(v)<=10000000 end
local function point(p) return type(p)=="table" and finite(p.x) and finite(p.y) end
local function copyPoint(p) return {x=p.x,y=p.y} end
local function copyPoints(ps)
    local out={}
    for i,p in ipairs(ps) do out[i]=copyPoint(p) end
    return out
end
local function clone(v,seen)
    if type(v)~="table" then return v end
    seen=seen or {};if seen[v] then return seen[v] end
    local out={};seen[v]=out
    for k,x in pairs(v) do
        if type(x)~="function" then out[clone(k,seen)]=clone(x,seen) end
    end
    return out
end
local function style(s)
    local out={stroke="#FFFFFF",fill=nil,width=1,alpha=1,dash=nil,arrow=nil}
    if type(s)=="table" then for k,v in pairs(s) do out[k]=clone(v) end end
    if type(out.stroke)~="string" or not out.stroke:match("^#%x%x%x%x%x%x$") then return nil,"invalid stroke" end
    if out.fill~=nil and (type(out.fill)~="string" or not out.fill:match("^#%x%x%x%x%x%x$")) then return nil,"invalid fill" end
    if not finite(out.width) or out.width<=0 or not finite(out.alpha) or out.alpha<0 or out.alpha>1 then return nil,"invalid style" end
    if out.dash~=nil and (type(out.dash)~="table" or not finite(out.dash[1]) or not finite(out.dash[2]) or out.dash[1]<=0 or out.dash[2]<=0) then return nil,"invalid dash" end
    if out.arrow~=nil and out.arrow~="start" and out.arrow~="end" and out.arrow~="both" then return nil,"invalid arrow" end
    return out
end
local function shape(kind,data,s,area)
    local st,err=style(s)
    if not st then return nil,err end
    data.kind, data.style=kind,st
    local function setStyle(self,patch)
        if type(patch)~="table" then return nil,"style must be a table" end
        local next={}
        for k,v in pairs(self.style) do next[k]=v end
        for k,v in pairs(patch) do next[k]=v end
        local ns,e=style(next); if not ns then return nil,e end
        self.style=ns; return self
    end
    return setmetatable(data,{__index={setStyle=setStyle,area=area}})
end
local function nums(a,b,c,d) return finite(a) and finite(b) and finite(c) and finite(d) end
function Shapes.validateStyle(s) return style(s) end
function Shapes.rectangle(x1,y1,x2,y2,s)
    if not nums(x1,y1,x2,y2) or math.abs(x1-x2)<EPS or math.abs(y1-y2)<EPS then return nil,"invalid rectangle" end
    return shape("rect",{x1=math.min(x1,x2),y1=math.min(y1,y2),x2=math.max(x1,x2),y2=math.max(y1,y2)},s)
end
Shapes.rect=Shapes.rectangle
function Shapes.circle(cx,cy,r,s)
    if not finite(cx) or not finite(cy) or not finite(r) or r<=EPS then return nil,"invalid circle" end
    return shape("circle",{cx=cx,cy=cy,r=r},s)
end
function Shapes.ellipse(cx,cy,rx,ry,s)
    if not nums(cx,cy,rx,ry) or rx<=EPS or ry<=EPS then return nil,"invalid ellipse" end
    return shape("ellipse",{cx=cx,cy=cy,rx=rx,ry=ry},s)
end
function Shapes.line(x1,y1,x2,y2,s)
    if not nums(x1,y1,x2,y2) or math.abs(x1-x2)<EPS and math.abs(y1-y2)<EPS then return nil,"invalid line" end
    return shape("line",{points={{x=x1,y=y1},{x=x2,y=y2}}},s)
end
function Shapes.dashedLine(x1,y1,x2,y2,dash,gap,s)
    if type(dash)=="table" then s=dash;dash=nil end
    s=s or {}; local out={}; for k,v in pairs(s) do out[k]=v end
    out.dash={dash or (s.dash and s.dash[1]) or 8,gap or (s.dash and s.dash[2]) or 6}
    return Shapes.line(x1,y1,x2,y2,out)
end
local function segmentsCross(a,b,c,d)
    local function cross(p,q,r) return (q.x-p.x)*(r.y-p.y)-(q.y-p.y)*(r.x-p.x) end
    local function orient(v) if math.abs(v)<EPS then return 0 elseif v>0 then return 1 else return -1 end end
    local ab,ac,ad=cross(a,b,c),cross(a,b,d),cross(c,d,a)
    local bc=cross(c,d,b)
    if orient(ab)*orient(ac)<0 and orient(ad)*orient(bc)<0 then return true end
    local function on(p,q,r) return math.abs(cross(p,q,r))<EPS and r.x>=math.min(p.x,q.x)-EPS and r.x<=math.max(p.x,q.x)+EPS and r.y>=math.min(p.y,q.y)-EPS and r.y<=math.max(p.y,q.y)+EPS end
    return on(a,b,c) or on(a,b,d) or on(c,d,a) or on(c,d,b)
end
local function validPoints(ps,min)
    if type(ps)~="table" or #ps<min or #ps>MAX_POINTS then return nil,"invalid points" end
    local out={}
    for i,p in ipairs(ps) do if not point(p) then return nil,"invalid point" end;out[i]=copyPoint(p) end
    return out
end
function Shapes.polyline(ps,s)
    local out,e=validPoints(ps,2); if not out then return nil,e end
    for i=2,#out do if out[i].x==out[i-1].x and out[i].y==out[i-1].y then return nil,"duplicate vertex" end end
    return shape("polyline",{points=out},s)
end
Shapes.lineStrip=Shapes.polyline
function Shapes.polygon(ps,s)
    local out,e=validPoints(ps,3); if not out then return nil,e end
    local n=#out
    if n>256 then return nil,"polygon limit" end
    for i=1,n do
        local a,b=out[i],out[i%n+1]
        if math.abs(a.x-b.x)<EPS and math.abs(a.y-b.y)<EPS then return nil,"duplicate vertex" end
    end
    for i=1,n do
        local a,b=out[i],out[i%n+1]
        for j=i+1,n do
            local c,d=out[j],out[j%n+1]
            if i~=j and i%n+1~=j and j%n+1~=i and segmentsCross(a,b,c,d) then return nil,"self-intersecting polygon" end
        end
    end
    local area=0;for i=1,n do local a,b=out[i],out[i%n+1];area=area+a.x*b.y-b.x*a.y end
    if math.abs(area)<EPS then return nil,"degenerate polygon" end
    return shape("polygon",{points=out},s,area*.5)
end
Shapes.concavePolygon=Shapes.polygon
function Shapes.lShape(x,y,w,h,cutW,cutH,s)
    if not nums(x,y,w,h,cutW) or not finite(cutH) or w<=0 or h<=0 or cutW<=0 or cutH<=0 or cutW>=w or cutH>=h then return nil,"invalid L shape" end
    return Shapes.polygon({{x=x,y=y},{x=x+w,y=y},{x=x+w,y=y+h-cutH},{x=x+cutW,y=y+h-cutH},{x=x+cutW,y=y+h},{x=x,y=y+h}},s)
end
function Shapes.arrow(x1,y1,x2,y2,which,s)
    if type(which)=="table" then s=which;which=nil end
    s=s or {};local st={};for k,v in pairs(s) do st[k]=v end;st.arrow=which or st.arrow or "end"
    local obj,e=Shapes.line(x1,y1,x2,y2,st);if not obj then return nil,e end;obj.kind="arrow";return obj
end
function Shapes.doubleArrow(x1,y1,x2,y2,s) return Shapes.arrow(x1,y1,x2,y2,"both",s) end
function Shapes.updateStyle(obj,patch)
    if type(obj)~="table" or type(obj.setStyle)~="function" then return nil,"invalid shape" end
    return obj:setStyle(patch)
end
function Shapes.clone(obj)
    if type(obj)~="table" or type(obj.kind)~="string" then return nil,"invalid shape" end
    local out=clone(obj)
    return shape(obj.kind,out,obj.style,obj.area)
end
function Shapes.regular(cx,cy,r,sides,s)
    if not nums(cx,cy,r,sides) or sides<3 or sides>128 or sides~=math.floor(sides) or r<=EPS then return nil,"invalid polygon" end
    local points={}
    for i=1,sides do
        local a=2*math.pi*(i-1)/sides-math.pi/2
        points[i]={x=cx+r*math.cos(a),y=cy+r*math.sin(a)}
    end
    return Shapes.polygon(points,s)
end
return Shapes
