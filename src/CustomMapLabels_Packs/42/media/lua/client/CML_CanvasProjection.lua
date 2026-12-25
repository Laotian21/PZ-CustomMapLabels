-- Screen-space decoration transforms, shared by drawing and picking.
local Project=require("CML_ProjectedFonts")
local Scale=require("CML_CanvasScale")
local Geometry=require("CML_CanvasGeometry")
local IconCatalog=require("CML_IconCatalog")
local P={}
P.available=Project.available
local function basis(ui,s,x,y)
    local a,b,c,d=1,0,0,1
    if s.matchPerspective then
        local api=ui.mapAPI
        local side=16384*assert(Scale.current(ui))
        local l,t=api:worldToUIX(0,0),api:worldToUIY(0,0)
        a,b=(api:worldToUIX(16384,0)-l)/side,(api:worldToUIY(16384,0)-t)/side
        c,d=(api:worldToUIX(0,16384)-l)/side,(api:worldToUIY(0,16384)-t)/side
        assert(math.abs(a*d-b*c)>.001 and math.max(math.abs(a),math.abs(b),math.abs(c),math.abs(d))<2)
    end
    local angle=s.rotation or 0
    local co,si=math.cos(angle*math.pi/180),math.sin(angle*math.pi/180)
    return {x=x,y=y,a=a*co-c*si,b=b*co-d*si,c=a*si+c*co,d=b*si+d*co,angle=angle,ground=s.matchPerspective==true,cost=0}
end
local function point(p,x,y) return p.x+p.a*x+p.c*y,p.y+p.b*x+p.d*y end
local function box(r,p,x,y,w,h)
    local q={}
    for i=1,4 do
        local u,v=point(p,x+((i==2 or i==3) and w or 0),y+(i>2 and h or 0))
        q[i]={x=u,y=v}
        r.x1,r.y1=math.min(r.x1 or u,u),math.min(r.y1 or v,v)
        r.x2,r.y2=math.max(r.x2 or u,u),math.max(r.y2 or v,v)
    end
    return q
end
local function symbol(id)
    if type(id)~="string" or id:find("/") or id:find("\\") or id:find("%.%.") then return end
    local item=IconCatalog.get(id)
    if item and item.texturePath then
        local okTex,tex=pcall(getTexture,item.texturePath)
        if not okTex then tex=nil end
        local w,h=item.width or item.displaySize or 128,item.height or item.displaySize or 128
        local mask
        if item.maskPath then local okMask,v=pcall(getTexture,item.maskPath);if okMask then mask=v end end
        if item.displaySize then w,h=item.displaySize,item.displaySize end
        return tex,w,h,nil,mask,item
    end
    if not MapSymbolDefinitions or not MapSymbolDefinitions.getInstance then return end
    local def=MapSymbolDefinitions.getInstance():getSymbolById(id)
    if not def then return end
    local path=def:getTexturePath()
    if type(path)~="string" or not path:lower():match("^media/") or path:find("%.%.") or path:find("[\\:]") then return end
    local w,h=def:getWidth(),def:getHeight()
    if not (w>0 and h>0 and w<=8192 and h<=8192) then return end
    local tex=getTexture(path)
    if tex and tex.isReady and not tex:isReady() then return nil,w,h,tex end
    return tex,w,h,nil,nil
end
local function tint(v,d)
    if type(v)~="table" then return d end
    return {r=v.r or v[1] or d.r,g=v.g or v[2] or d.g,b=v.b or v[3] or d.b,a=v.a or v[4] or d.a}
end
local function icon(ui,r,p,s)
    local ok,tex,w,h,pending,mask,item=pcall(symbol,r.item.symbolId)
    if not ok then tex=nil end
    local size=(s.scale or 1)*r.ratio
    w,h=(w or 18)*size,(h or 18)*size
    local l,t=-w*(s.anchorX or .5),-h*(s.anchorY or .5)
    r.pendingIcon=pending
    r.shape=box(r,p,l,t,w,h)
    r.points,r.closed,r.fill,r.quad=r.shape,true,r.ink,true
    local function shifted(q,dx,dy)
        local out={}
        for i,v in ipairs(q) do out[i]={x=v.x+dx,y=v.y+dy} end
        return out
    end
    local function oriented(q,flipX,flipY)
        local out=q
        if flipX then out={out[2],out[1],out[4],out[3]} end
        if flipY then out={out[4],out[3],out[2],out[1]} end
        return out
    end
    local function add(q,texture,ink,kind,maskTex)
        p[#p+1]={quad=q,tex=texture,mask=maskTex,ink=ink,iconEffect=kind}
    end
    local style=r.iconStyle or {}
    local opacity=math.max(0,math.min(1,tonumber(style.opacity) or 1))
    local pad=math.max(0,tonumber(style.padding) or 0)*r.ratio
    local bl,bt,bw,bh=l-pad,t-pad,w+pad*2,h+pad*2
    if style.background then
        local q=shifted(box(r,p,bl,bt,bw,bh),0,0)
        local bg=tint(style.background,{r=.1,g=.1,b=.1,a=.8});bg.a=bg.a*opacity
        add(q,nil,bg,"background")
    end
    if style.backgroundBorder then
        local bc=tint(style.backgroundBorder,{r=1,g=1,b=1,a=.9});bc.a=bc.a*opacity
        if bc.a>0 then
            local b=math.max(1,math.min(math.min(bw,bh)*.25,1.5*r.ratio))
            add(box(r,p,bl,bt,bw,b),nil,bc,"backgroundBorder")
            add(box(r,p,bl,bt+bh-b,bw,b),nil,bc,"backgroundBorder")
            local innerH=math.max(0,bh-b*2)
            if innerH>0 then
                add(box(r,p,bl,bt+b,b,innerH),nil,bc,"backgroundBorder")
                add(box(r,p,bl+bw-b,bt+b,b,innerH),nil,bc,"backgroundBorder")
            end
        end
    end
    local base=oriented(r.shape,style.flipX==true,style.flipY==true)
    local shadow=style.shadow
    if type(shadow)=="table" and (tonumber(shadow.strength) or 0)>0 then
        local c=shadow.color or {r=0,g=0,b=0,a=.45}
        c={r=c.r or c[1] or 0,g=c.g or c[2] or 0,b=c.b or c[3] or 0,
            a=(c.a or c[4] or .45)*(tonumber(shadow.strength) or 0)*opacity}
        add(shifted(base,math.max(1,r.ratio*2),math.max(1,r.ratio*2)),tex,c,"shadow",mask)
    end
    local glow=style.glow
    if type(glow)=="table" and (tonumber(glow.strength) or 0)>0 then
        local c=glow.color or {r=1,g=1,b=1,a=.6}
        c={r=c.r or c[1] or 1,g=c.g or c[2] or 1,b=c.b or c[3] or 1,
            a=(c.a or c[4] or .6)*(tonumber(glow.strength) or 0)*opacity}
        local reach=math.max(1,r.ratio*2)
        for _,d in ipairs({{-reach,0},{reach,0},{0,-reach},{0,reach}}) do add(shifted(base,d[1],d[2]),tex,c,"glow",mask) end
    end
    local stroke=tonumber(style.stroke) or 0
    local halo=style.halo
    if stroke>0 and type(halo)=="table" then
        local c={r=halo.r or halo[1] or 1,g=halo.g or halo[2] or 1,b=halo.b or halo[3] or 1,a=(halo.a or halo[4] or 1)*opacity}
        local reach=math.max(1,stroke*r.ratio)
        for _,d in ipairs({{-reach,-reach},{0,-reach},{reach,-reach},{-reach,0},{reach,0},{-reach,reach},{0,reach},{reach,reach}}) do add(shifted(base,d[1],d[2]),tex,c,"stroke",mask) end
    end
    local mainInk=r.ink
    local mode=item and item.colorMode or "tint"
    local tintMode=style.tintMode or "auto"
    if tintMode=="none" or (tintMode=="auto" and mode=="fullcolor") then
        mainInk={r=1,g=1,b=1,a=(r.ink and r.ink.a) or 1}
    end
    if tex then add(base,tex,mainInk,"main")
    else
        r.failure="icon"
        p[#p+1]={quad=r.shape,ink={r=.18,g=.12,b=.09,a=.85}}
        local ink={r=1,g=.7,b=.25,a=1}
        p[#p+1]={quad=box(r,p,l+w*.44,t+h*.16,w*.12,h*.42),ink=ink}
        p[#p+1]={quad=box(r,p,l+w*.44,t+h*.7,w*.12,h*.12),ink=ink}
    end
    p.cost=#p
end
-- Capture CanvasText's original passes (including row-specific effects),
-- remeasuring each wrapped row only once at its actual projected font.
local function text(ui,r,p,s,ratio)
    local t=r.text
    local rows,widths,lefts,xs,advances={},{},{},{},{}
    p.text,p.flat=true,not p.ground and p.angle==0
    local width,prev=0,nil
    local gap=math.max(0,t.style.columnGap or t.fontHeight)*t.style.scale
    local api,layer
    for i,line in ipairs(t.lines) do
        local run=t.runs and t.runs[t.sourceLines[i]]
        local face=t.adapter
        if run then face=run.face end
        local row={width=0,line=line}
        rows[i]=row
        if line~="" then
            row.run=Project.prepare(ui,face,line,t.style.letterSpacing or 0)
            local scale=t.scales[i]
            row.face,row.font,row.flatScale,row.ratio=face,t.style.font,scale*ratio,ratio
            row.letterSpacing=t.style.letterSpacing or 0
            row.offset=(run and run.offsetY or 0)*ratio
            row.height=t.fontHeight*(run and run.leading or scale)
            local bold=run and row.height*ratio>=8 and math.min(run.bold,2/ratio) or 0
            if row.run then
                Project.place(row.run,scale*ratio,p.a,p.b,p.c,p.d,s.italic and .20 or 0)
                row.width=row.run.finish*scale
            elseif p.flat then
                -- Native rows and unavailable atlas pages retain their normal
                -- horizontal renderer, metrics and fallback within a mixed guide.
                row.width=t.widths[i]-(run and run.bold or 0)
            else
                assert(ui.javaObject and ui.javaObject.DrawTextSdfRotated)
                api=api or ui.mapAPI:getSymbolsAPIv2()
                layer=layer or assert(api:getDefaultTextLayerID())
                local h,w=api:getTextLayoutHeight(line,layer),api:getTextLayoutWidth(line,layer)
                assert(h>0 and w>=0)
                local chars=require("CML_TextLayout").splitChars(line)
                local sdfGap=(t.style.letterSpacing or 0)*(h/math.max(1,row.height))
                if #chars>1 and sdfGap~=0 then
                    w=math.max(0,w+(#chars-1)*sdfGap)
                end
                row.sdfSpacing=sdfGap
                row.scale,row.width,row.layer=row.height*ratio/h,w*row.height/h,layer
                row.inset=run and run.offsetY or 0
            end
            row.advance=row.width+bold
        end
        advances[i]=row.advance or 0
        local c=t.columns[i]
        if c~=prev then
            if prev then width=width+widths[prev]+gap end
            lefts[c],widths[c],prev=width,0,c
        end
        widths[c]=math.max(widths[c],advances[i])
    end
    width=width+(widths[prev] or 0)
    local align=t.style.align=="center" and .5 or (t.style.align=="right" and 1 or 0)
    for i,row in ipairs(rows) do
        local c=t.columns[i]
        xs[i]=lefts[c]+(widths[c]-advances[i])*align
    end
    local l,top=-width*ratio*(s.anchorX or 0),-t.height*ratio*(s.anchorY or 0)
    local view=setmetatable({width=width,widths=advances,xs=xs,bounds={}},{__index=t})
    view:setPosition(l,top,ratio)
    local pad=math.max(t.style.background and t.style.padding or 0,t.style.stroke)*ratio
    local x1,y1,x2,y2=l-pad,top-pad,l+width*ratio+pad,top+t.height*ratio+pad
    local proxy={_cmlFontBatch=true}
    function proxy:drawRect(x,y,w,h,a,red,g,b)
        p[#p+1]={quad=box(r,p,x,y,w,h),ink={r=red,g=g,b=b,a=a}}
        p.cost=p.cost+1
    end
    function proxy:drawCanvasRule(...)
        self:drawRect(...)
        p[#p].rule=true
    end
    local function add(line,x,y,ink)
        if line=="" then return end
        local row=rows[proxy.index]
        if row.inset then y=y-row.inset*ratio end
        local u,v=point(p,x,y)
        p[#p+1]={row=row,x=u,y=v,ink=ink}
        if row.run then
            local run=row.run
            r.x1,r.y1=math.min(r.x1 or math.huge,u+run.left),math.min(r.y1 or math.huge,v+run.top)
            r.x2,r.y2=math.max(r.x2 or -math.huge,u+run.right),math.max(r.y2 or -math.huge,v+run.bottom)
            if run.shear~=0 then
                x1,y1=math.min(x1,x+run.start*run.scale),math.min(y1,y+run.topInk*run.scale)
                x2,y2=math.max(x2,x+run.finish*run.scale),math.max(y2,y+run.bottomInk*run.scale)
            end
        else box(r,p,x,y,row.width*ratio,row.height*ratio) end
        p.cost=p.cost+#line
    end
    function proxy:drawCanvasFont(face,font,line,x,y,scale,ink) add(line,x,y,ink) end
    function proxy:drawTextZoomed(line,x,y,scale,red,g,b,a) add(line,x,y,{r=red,g=g,b=b,a=a}) end
    -- CanvasText indexes xs once at the start of each row, before any passes.
    view.xs=setmetatable({},{__index=function(_,i) proxy.index=i;return xs[i] end})
    view:draw(proxy,t.style.minZoom)
    r.shape=box(r,p,x1,y1,x2-x1,y2-y1)
end
local function prepare(ui,r,x,y,ratio)
    local s=r.item.style or {}
    local p=basis(ui,s,x,y)
    r.x1,r.y1,r.x2,r.y2=nil,nil,nil,nil
    r.failure,r.shape,r.projection=nil,nil,p
    if r.text then text(ui,r,p,s,ratio) else icon(ui,r,p,s) end
    if not (Project.available(ui) or ui.drawPolygon) and not r.text then
        error("polygon")
    end
end
function P.prepare(ui,r,x,y,ratio)
    if not pcall(prepare,ui,r,x,y,ratio) then
        r.failure,r.projection,r.shape="projection",{cost=0},nil
        r.x1,r.y1,r.x2,r.y2=x,y,x,y
    end
end
local function fallbackSdf(ui,p,row,x,y,c)
    local api=ui.mapAPI:getSymbolsAPIv2()
    local layer=assert(api:getDefaultTextLayerID())
    local height=api:getTextLayoutHeight(row.line,layer)
    assert(height>0)
    local scale=row.height*row.ratio/height
    ui.javaObject:DrawTextSdfRotated(layer,row.line,x-p.c*row.offset,y-p.d*row.offset,0,0,p.angle,scale,p.ground,false,c.r,c.g,c.b,c.a)
end
local function fallback(ui,p,row,x,y,c)
    if not p.flat and ui.javaObject and ui.javaObject.DrawTextSdfRotated
        and pcall(fallbackSdf,ui,p,row,x,y,c) then return end
    if row.face then row.face:draw(ui,row.font,row.line,x,y,row.flatScale,c)
    else ui:drawTextZoomed(row.line,x,y,row.flatScale,c.r,c.g,c.b,c.a,row.font) end
end
local function drawSdfRow(ui,p,row,x,y,c)
    if not row.line or row.line=="" then return true end
    local api=ui.mapAPI:getSymbolsAPIv2()
    local chars=require("CML_TextLayout").splitChars(row.line)
    local advance=0
    for i,ch in ipairs(chars) do
        local ok,w=pcall(api.getTextLayoutWidth,api,ch,row.layer)
        if not ok or type(w)~="number" or w<0 then return false end
        local px=x+p.a*advance*row.scale
        local py=y+p.b*advance*row.scale
        local okDraw=pcall(ui.javaObject.DrawTextSdfRotated,ui.javaObject,row.layer,ch,px,py,0,0,p.angle,row.scale,p.ground,false,c.r,c.g,c.b,c.a)
        if not okDraw then return false end
        advance=advance+w
        if i<#chars then advance=advance+(row.sdfSpacing or 0) end
    end
    return true
end
local function draw(ui,p,dx,dy)
    for _,op in ipairs(p) do
        local q,c,row=op.quad,op.ink,op.row
        if q then
            local target=Project.available(ui) and ui.javaObject or ui
            local polygon=target.DrawPolygon or target.drawPolygon
            local painted=false
            if p.flat and not op.tex and ui.drawRect then
                ui:drawRect(q[1].x+dx,q[1].y+dy,q[2].x-q[1].x,q[4].y-q[1].y,c.a,c.r,c.g,c.b)
                painted=true
            elseif polygon then
                local texture=op.mask or op.tex
                painted=pcall(polygon,target,texture,q[1].x+dx,q[1].y+dy,q[2].x+dx,q[2].y+dy,q[3].x+dx,q[3].y+dy,q[4].x+dx,q[4].y+dy,c.r,c.g,c.b,c.a)
                if not painted and target==ui.javaObject then ui._cmlBadPolygon=target end
            end
            if not painted and op.rule and ui.drawLine then
                local a,b,d=q[1],q[2],q[4]
                local w,h=Geometry.distance2(a.x,a.y,b.x,b.y),Geometry.distance2(a.x,a.y,d.x,d.y)
                if h>w then b,d=d,b;w,h=h,w end
                local ox,oy=dx+(d.x-a.x)/2,dy+(d.y-a.y)/2
                ui:drawLine(nil,a.x+ox,a.y+oy,b.x+ox,b.y+oy,math.sqrt(h),c.a,c.r,c.g,c.b)
            elseif not painted and not p.text then error("polygon") end
        elseif row.run then
            if not Project.draw(ui,row.run,op.x+dx,op.y+dy,c.r,c.g,c.b,c.a) then
                fallback(ui,p,row,op.x+dx,op.y+dy,c)
            end
        elseif p.flat then
            fallback(ui,p,row,op.x+dx,op.y+dy,c)
        else
            if row.letterSpacing and row.letterSpacing~=0 then
                if not drawSdfRow(ui,p,row,op.x+dx,op.y+dy,c) then error("sdf spacing") end
            else
                ui.javaObject:DrawTextSdfRotated(row.layer,row.line,op.x+dx,op.y+dy,0,0,p.angle,row.scale,p.ground,false,c.r,c.g,c.b,c.a)
            end
        end
    end
end
function P.draw(ui,r,dx,dy,opts)
    local ok=pcall(draw,ui,r.projection,dx,dy)
    if not ok then ui._cmlCanvasCache=nil end
    if (not ok or r.failure) and opts and opts.onFailure then opts.onFailure(r.item,r.failure or "projection") end
end
function P.hit(r,x,y,margin)
    local q=r.shape
    if not q then return false end
    if Geometry.contains({kind="polygon",points=q},x,y,0) then return true end
    for i,a in ipairs(q) do
        local b=q[i%4+1]
        if Geometry.distanceToSegment2(x,y,a.x,a.y,b.x,b.y)<=margin*margin then return true end
    end
    return false
end
return P
