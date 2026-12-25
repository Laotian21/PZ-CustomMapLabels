-- Project a row of bundled glyphs in map-local pixels. The same cached quad
-- is used for every halo offset, hit bounds and subsequent camera pans.
local Fonts=require("CML_CanvasFonts")
local Project={}
local function metricRevision(adapter)
    local pages=adapter and adapter.pages
    return tostring(adapter and adapter.revision or 0)..":"..tostring(pages and pages.revision or 0)
end
local function prepare(ui,adapter,text,letterSpacing)
    local pages,why=adapter:projectPages()
    if not pages then return nil,why end
    letterSpacing=type(letterSpacing)=="number" and letterSpacing or 0
    local height=adapter:height()
    local top=adapter.data.inkTop or 0
    local run={adapter=adapter,text=text,letterSpacing=letterSpacing,height=height,inkTop=top,
        inkHeight=height,baseline=top+height,metricRevision=metricRevision(adapter),ink={}}
    local advance,i,cp=0,1,nil
    while i<=#text do
        cp,i=Fonts.nextCode(text,i)
        local g=Fonts.glyph(pages,cp)
        if not g then return nil,"glyph" end
        if cp~=32 and cp~=0x3000 then
            if not g.tile then
                g.tile=assert(pages.textures[g.page]:split(g.x,g.y,g.w,g.h))
            end
            run[#run+1]={tile=g.tile,x=advance+g.dx,y=g.dy-top,w=g.w,h=g.h}
        end
        advance=advance+g.advance
        if i<=#text and letterSpacing~=0 then advance=advance+letterSpacing end
    end
    run.width=advance
    run.advance=advance
    return run
end
function Project.available(ui)
    return ui and ui.javaObject and type(ui.javaObject.DrawPolygon)=="function" and ui._cmlBadPolygon~=ui.javaObject
end
function Project.prepare(ui,adapter,text,letterSpacing)
    if not adapter or not Project.available(ui) then return nil,"missing" end
    local ok,run,why=pcall(prepare,ui,adapter,text,letterSpacing)
    if ok then return run,why end
    return nil,"missing"
end
-- Shared final metrics for projected map text. Callers use the same ink box
-- for centering and hit bounds that the atlas quads use for painting.
function Project.metrics(run,scale)
    if not run then return end
    scale=scale or 1
    local s=math.max(0,scale)
    return run.width*s,run.inkHeight*s,run.inkTop*s,(run.inkHeight-run.inkTop)*s
end
function Project.place(run,scale,ux,uy,vx,vy,shear)
    shear=shear or 0
    if run.scale==scale and run.ux==ux and run.uy==uy and run.vx==vx and run.vy==vy and run.shear==shear then
        return run.left,run.top,run.right,run.bottom
    end
    run.scale,run.ux,run.uy,run.vx,run.vy=scale,ux,uy,vx,vy
    run.shear=shear
    run.flat=shear==0 and ux==1 and uy==0 and vx==0 and vy==1
    ux,uy,vx,vy=ux*scale,uy*scale,vx*scale,vy*scale
    local l,t,r,b=math.huge,math.huge,-math.huge,-math.huge
    local start,finish,top,bottom=0,run.width,0,run.height
    for _,q in ipairs(run) do
        local left=q.x+shear*(run.height-q.y)
        if shear~=0 then
            start,finish=math.min(start,left-shear*q.h),math.max(finish,left+q.w)
            top,bottom=math.min(top,q.y),math.max(bottom,q.y+q.h)
        end
        local x,y=ux*left+vx*q.y,uy*left+vy*q.y
        local a,c,d,e=ux*q.w,uy*q.w,(vx-ux*shear)*q.h,(vy-uy*shear)*q.h
        q[1],q[2],q[3],q[4],q[5],q[6],q[7],q[8]=x,y,x+a,y+c,x+a+d,y+c+e,x+d,y+e
        l,t=math.min(l,x,x+a,x+a+d,x+d),math.min(t,y,y+c,y+c+e,y+e)
        r,b=math.max(r,x,x+a,x+a+d,x+d),math.max(b,y,y+c,y+c+e,y+e)
    end
    if #run==0 then l,t,r,b=0,0,0,0 end
    run.left,run.top,run.right,run.bottom=l,t,r,b
    run.start,run.finish,run.topInk,run.bottomInk=start,finish,top,bottom
    return l,t,r,b
end
local function paint(ui,run,x,y,r,g,b,a)
    if run.flat and run.letterSpacing==0 and not ui._cmlFontBatch and (run.adapter.face or ui.drawSubTexture) then
        local ink=run.ink
        ink.r,ink.g,ink.b,ink.a=r,g,b,a
        run.adapter:drawFlat(ui,run.text,x,y,run.scale,ink)
        return
    end
    local java=ui.javaObject
    for _,q in ipairs(run) do
        java:DrawPolygon(q.tile,x+q[1],y+q[2],x+q[3],y+q[4],x+q[5],y+q[6],x+q[7],y+q[8],r,g,b,a)
    end
end
function Project.draw(ui,run,x,y,r,g,b,a)
    if not run.scale or not Project.available(ui) then return false end
    if pcall(paint,ui,run,x,y,r,g,b,a) then return true end
    ui._cmlBadPolygon=ui.javaObject
    return false
end
return Project
