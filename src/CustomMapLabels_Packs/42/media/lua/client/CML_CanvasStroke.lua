-- CustomMapLabels_Packs P4 -- freehand canvas strokes and eraser transactions.
-- Pure ASCII Lua. This module performs no storage and never mutates caller data.
local Stroke = {}
local Scale=require("CML_CanvasScale")
local HUGE = math.huge or (1 / 0)
local function finite(n) return type(n) == "number" and n == n and n ~= HUGE and n ~= -HUGE end
function Stroke.screenWidth(width)
    return finite(width) and math.min(256,math.max(.5,width)) or 2
end
local function point(x, y)
    return { x = x, y = y }
end
local function copyPoint(p) return { x = p.x, y = p.y } end
local function clonePoints(points)
    local out = {}
    for i, p in ipairs(points or {}) do out[i] = copyPoint(p) end
    return out
end
local function dist2(a, b)
    local dx, dy = a.x - b.x, a.y - b.y
    return dx * dx + dy * dy
end
local function pointSegmentDistance2(p, a, b)
    local vx, vy = b.x - a.x, b.y - a.y
    local wx, wy = p.x - a.x, p.y - a.y
    local vv = vx * vx + vy * vy
    if vv <= 1e-18 then return dist2(p, a) end
    local t = (wx * vx + wy * vy) / vv
    if t < 0 then t = 0 elseif t > 1 then t = 1 end
    local q = { x = a.x + vx * t, y = a.y + vy * t }
    return dist2(p, q)
end
local function distanceToSweep2(p, sweep)
    local best = HUGE
    for i=1,#sweep-1 do
        local v = pointSegmentDistance2(p, sweep[i], sweep[i+1])
        if v < best then best = v end
    end
    if #sweep == 1 then best = dist2(p,sweep[1]) end
    return best
end
local function rdp(points, tolerance)
    local n = #points
    if n <= 2 then return clonePoints(points) end
    local tol2 = (tolerance or 0.75) ^ 2
    local keep = {}
    keep[1], keep[n] = true, true
    local stack = { { 1, n } }
    while #stack > 0 do
        local pair = table.remove(stack)
        local first, last = pair[1], pair[2]
        local maxD, split = tol2, nil
        for i=first+1,last-1 do
            local d = pointSegmentDistance2(points[i], points[first], points[last])
            if d > maxD then maxD, split = d, i end
        end
        if split then
            keep[split] = true
            stack[#stack+1] = { first, split }
            stack[#stack+1] = { split, last }
        end
    end
    local out = {}
    for i=1,n do if keep[i] then out[#out+1] = copyPoint(points[i]) end end
    return out
end
Stroke.rdp = rdp
Stroke.distanceToSweep2 = distanceToSweep2
function Stroke.new(opts)
    opts = opts or {}
    local s = {
        points = {}, minDistance = finite(opts.minDistance) and math.max(0, opts.minDistance) or 1.5,
        tolerance = finite(opts.tolerance) and math.max(0, opts.tolerance) or 0.75,
        width = finite(opts.width) and math.max(0.1, opts.width) or 3,
        color = opts.color, alpha = opts.alpha, id = opts.id, closed = opts.closed == true,
    }
    function s:addPoint(x, y)
        if not finite(x) or not finite(y) then return false end
        local p = point(x,y)
        local last = self.points[#self.points]
        if last and dist2(last,p) < self.minDistance * self.minDistance then return false end
        self.points[#self.points+1] = p
        return true
    end
    function s:finish()
        -- Keep the editable path intact. RDP is a view-only derivative.
        if #self.points == 0 then return nil, "empty stroke" end
        return {
            kind = "stroke_add", points = clonePoints(self.points), tolerance = self.tolerance, rawCount = #self.points,
            width = self.width, color = self.color, alpha = self.alpha,
            id = self.id, closed = self.closed,
        }
    end
    return s
end
function Stroke.begin(opts) return Stroke.new(opts) end
local function validPoint(p)
    return type(p)=="table" and finite(p.x) and finite(p.y)
end
local function clone(value)
    if type(value)~="table" then return value end
    local out={}
    for k,v in pairs(value) do out[k]=clone(v) end
    return out
end
-- Intersect the current parameter interval with low <= start + t*delta <= high.
local function slab(lo,hi,start,delta,low,high)
    if delta==0 then
        if start<low or start>high then return 1,0 end
        return lo,hi
    end
    local a,b=(low-start)/delta,(high-start)/delta
    if b<a then a,b=b,a end
    return math.max(lo,a),math.min(hi,b)
end
-- Project onto the stroke direction to avoid cancellation in the quadratic
-- discriminant for tiny erasers on very long segments.
local function disk(a,dx,dy,len2,c,r)
    local x,y=c.x-a.x,c.y-a.y
    local cross=x*dy-y*dx
    local h2=r*r*len2-cross*cross
    if h2<0 then return 1,0 end
    local mid,half=(x*dx+y*dy)/len2,math.sqrt(h2)/len2
    if mid-half>1 or mid+half<0 then return 1,0 end
    return math.max(0,mid-half),math.min(1,mid+half)
end
local function capsule(a,b,c,d,r)
    if math.max(a.x,b.x)<math.min(c.x,d.x)-r or math.min(a.x,b.x)>math.max(c.x,d.x)+r
        or math.max(a.y,b.y)<math.min(c.y,d.y)-r or math.min(a.y,b.y)>math.max(c.y,d.y)+r then
        return 1,0
    end
    local dx,dy=b.x-a.x,b.y-a.y
    local len2=dx*dx+dy*dy
    if len2==0 then
        if pointSegmentDistance2(a,c,d)<=r*r then return 0,1 end
        return 1,0
    end
    local lo,hi=disk(a,dx,dy,len2,c,r)
    local ux,uy=d.x-c.x,d.y-c.y
    local span=ux*ux+uy*uy
    if span==0 then return lo,hi end
    -- A capsule is convex. Its two round caps and central strip therefore
    -- intersect the stroke in one interval, even at their shared seams.
    local left,right=disk(a,dx,dy,len2,d,r)
    if left<=right then lo,hi=math.min(lo,left),math.max(hi,right) end
    local x,y=a.x-c.x,a.y-c.y
    local side=r*math.sqrt(span)
    left,right=slab(0,1,x*ux+y*uy,dx*ux+dy*uy,0,span)
    left,right=slab(left,right,x*uy-y*ux,dx*uy-dy*ux,-side,side)
    if left<=right then lo,hi=math.min(lo,left),math.max(hi,right) end
    return lo,hi
end
local function pointInConvex(q,p)
    local n=#q
    if n<3 then return false end
    local sign=0
    for i=1,n do
        local a,b=q[i],q[(i%n)+1]
        local c=(b.x-a.x)*(p.y-a.y)-(b.y-a.y)*(p.x-a.x)
        if math.abs(c)>1e-9 then
            if sign==0 then sign=c>0 and 1 or -1
            elseif (c>0 and sign<0) or (c<0 and sign>0) then return false end
        end
    end
    return true
end
-- The same swept disk used to split paths also tests entire screen marks.
function Stroke.hitsRecord(r,a,b,radius)
    local function hit(p,q,pad)
        local lo,hi=capsule(p,q,a,b,pad)
        return lo<=hi
    end
    if r.shape and #r.shape>=3 then
        local q=r.shape
        if pointInConvex(q,a) or pointInConvex(q,b) then return true end
        for i=1,#q do
            if hit(q[i],q[(i%#q)+1],radius) then return true end
        end
        if not r.points then return false end
    elseif r.text or (r.item and r.item.kind=="icon") then
        local box=r.textBox or r
        if box.x1 and box.x2 and box.y1 and box.y2 then
            if a.x>=box.x1 and a.x<=box.x2 and a.y>=box.y1 and a.y<=box.y2 then return true end
            local tl,tr,br,bl=point(box.x1,box.y1),point(box.x2,box.y1),point(box.x2,box.y2),point(box.x1,box.y2)
            if hit(tl,tr,radius) or hit(tr,br,radius) or hit(br,bl,radius) or hit(bl,tl,radius) then return true end
        end
        if not r.points then return false end
    end
    local pad=radius+r.width*.5
    for _,wing in ipairs(r.wings or {}) do if hit(wing.tip,wing,pad) then return true end end
    local ps=r.points
    if not ps or #ps==0 then return false end
    for i=2,#ps do if hit(ps[i-1],ps[i],pad) then return true end end
    return r.closed and hit(ps[#ps],ps[1],pad)
end
local function earlier(a,b) return a[1]<b[1] end
-- Export uses scalar cuts; the eraser uses intervals ordered by entry.
-- B42's recursive first-pivot sort overflows on long ordered sequences.
-- Return the final merge buffer, which may differ from the input table.
function Stroke.sortedCuts(cuts,intervals)
    local n=#cuts
    if n<=32 then
        if n>1 then
            if intervals then table.sort(cuts,earlier) else table.sort(cuts) end
        end
        return cuts
    end
    local buf,width={},1
    while width<n do
        for first=1,n,2*width do
            local mid,last=math.min(first+width,n+1),math.min(first+2*width-1,n)
            local i,j=first,mid
            for k=first,last do
                local left=j>last
                if not left and i<mid then
                    if intervals then left=cuts[i][1]<=cuts[j][1] else left=cuts[i]<=cuts[j] end
                end
                if left then buf[k],i=cuts[i],i+1 else buf[k],j=cuts[j],j+1 end
            end
        end
        cuts,buf,width=buf,cuts,width*2
    end
    return cuts
end
-- The renderer draws one-sample pencil taps as squares. A swept disk hits
-- their interior or one of the four edges, including the visible corners.
local function hitSquare(p,half,sweep,r)
    local x,y=p.x,p.y
    if math.abs(sweep[1].x-x)<=half and math.abs(sweep[1].y-y)<=half then return true end
    local corners={point(x-half,y-half),point(x+half,y-half),point(x+half,y+half),point(x-half,y+half)}
    for i=1,math.max(1,#sweep-1) do
        for j=1,4 do
            local lo,hi=capsule(corners[j],corners[j%4+1],sweep[i],sweep[i+1] or sweep[i],r)
            if lo<=hi then return true end
        end
    end
    return false
end
local function splitOne(src,screen,sweep,r,whole,half)
    if #src==1 then
        if half and half>0 then
            if hitSquare(screen[1],half,sweep,r-half) then return {} end
            return nil
        end
        if distanceToSweep2(screen[1],sweep)<=r*r then return {} end
        return nil
    end
    local runs,run,hit={},nil,false
    local function push(a,b,t)
        local p
        if t==0 then p=a elseif t==1 then p=b
        else p=point(a.x+(b.x-a.x)*t,a.y+(b.y-a.y)*t) end
        if not run then run={}; runs[#runs+1]=run end
        local q=run[#run]
        if not q or q.x~=p.x or q.y~=p.y then run[#run+1]=copyPoint(p) end
    end
    for i=1,#src-1 do
        local a,b=src[i],src[i+1]
        local cuts
        for k=1,math.max(1,#sweep-1) do
            local lo,hi=capsule(screen[i],screen[i+1],sweep[k],sweep[k+1] or sweep[k],r)
            if lo<=hi then
                if whole then return {} end
                -- An isolated tangency removes no length. A zero-radius knife
                -- still splits the path at an interior point or shared vertex.
                if lo<hi or (r==0 and (lo>0 or i>1) and (hi<1 or i<#src-1)) then
                    cuts=cuts or {}
                    cuts[#cuts+1]={lo,hi}
                end
            end
        end
        if cuts then
            if not hit then
                -- Delay materializing the untouched prefix until the first hit.
                for j=1,i-1 do push(src[j],src[j+1],0); push(src[j],src[j+1],1) end
                hit=true
            end
            if #cuts>1 then cuts=Stroke.sortedCuts(cuts,true) end
            local cursor=0
            for _,cut in ipairs(cuts) do
                if cursor<cut[1] then push(a,b,cursor); push(a,b,cut[1]) end
                cursor=math.max(cursor,cut[2])
                run=nil
            end
            if cursor<1 then push(a,b,cursor); push(a,b,1) end
        elseif hit then
            push(a,b,0); push(a,b,1)
        end
    end
    if not hit then return nil end
    local pieces={}
    for _,pts in ipairs(runs) do if #pts>=2 then pieces[#pieces+1]=pts end end
    return pieces
end
function Stroke.erase(strokes,sweep,radius,opts)
    opts=opts or {}
    if type(strokes)~="table" or type(sweep)~="table" or #sweep==0 or not finite(radius) or radius<0
        or type(opts)~="table" or (opts.project~=nil and type(opts.project)~="function") then
        return nil,"invalid eraser sweep"
    end
    for _,p in ipairs(sweep) do if not validPoint(p) then return nil,"invalid sweep point" end end
    local result,removed,changed={},{},{}
    for index,stroke in ipairs(strokes) do
        if type(stroke)~="table" then return nil,"invalid stroke" end
        local src=stroke.points or stroke
        local path=stroke.kind=="freehand" or stroke.kind=="line" or stroke.kind=="polyline"
        local width=(type(stroke.style)=="table" and stroke.style.width) or stroke.width or (path and 2 or 0)
        if type(src)~="table" or #src==0 or not finite(width) or width<0 then return nil,"invalid stroke" end
        if path then width=Stroke.screenWidth(width)*Scale.factor(stroke.style,opts.worldScale) end
        local screen=src
        if opts.project then screen={} end
        for i,p in ipairs(src) do
            if not validPoint(p) then return nil,"invalid stroke point" end
            if opts.project then
                local x,y=opts.project(p.x,p.y)
                if not finite(x) or not finite(y) then return nil,"invalid stroke projection" end
                screen[i]=point(x,y)
            end
        end
        -- Match the controller's whole-object treatment of arrowed paths.
        -- Copying the style to each fragment would invent new arrow tips.
        local arrowed=stroke.kind=="arrow" or (type(stroke.style)=="table" and stroke.style.arrow~=nil)
        local pieces=splitOne(src,screen,sweep,radius+width/2,opts.whole==true or arrowed,stroke.kind=="freehand" and width/2)
        if not pieces then result[#result+1]=stroke
        elseif #pieces==0 then removed[#removed+1]={index=index,stroke=stroke}
        else
            changed[#changed+1]={index=index,before=stroke,after=pieces}
            for _,pts in ipairs(pieces) do
                local copy={points=pts}
                for k,v in pairs(stroke) do
                    if k~="points" and type(k)~="number" then copy[k]=clone(v) end
                end
                if copy.rawCount then copy.rawCount=#pts end
                result[#result+1]=copy
            end
        end
    end
    return result,{kind="stroke_erase",sweep=clonePoints(sweep),radius=radius,whole=opts.whole==true,
        removed=removed,changed=changed,count=#removed+#changed}
end
return Stroke
