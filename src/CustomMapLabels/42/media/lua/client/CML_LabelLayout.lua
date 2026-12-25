-- Camera-dependent metrics for the large-label overlay. Do not keep symbol
-- handles here: the map may replace its annotations between two frames.
local Project=require("CML_ProjectedFonts")
local Fonts=require("CML_CanvasFonts")
local Layout={}
local minHeight,maxHeight=16,64
local function positive(n)
    return type(n)=="number" and n>0 and n<math.huge
end

-- A single line is measured once when its overlay is built. In particular,
-- using the height of the whole title here would multiply multiline heights.
local function measure(api,row,id)
    local h=api:getTextLayoutHeight(row.text,id)
    local w=api:getTextLayoutWidth(row.text,id)
    if positive(h) and positive(w) then return h,w end
end
function Layout.init(rec,props,group,ctx)
    local style=ctx.style
    local category=style.matchPerspectiveCategories
    local enabled=not category or category[group]~=false
    if props.groundOverride~=nil then enabled=props.groundOverride==true end
    rec.matchPerspective=style.matchPerspective~=false and enabled
    if ctx.note then
        rec.matchPerspective=props.matchPerspective==true or (props.matchPerspective==nil and enabled)
        rec.note=true
    end
    rec.layer=props.layerID
    rec.applyZoom=props.applyZoom~=false
    rec.anchorX,rec.anchorY=props.anchorX or .5,props.anchorY or .5
    rec.labelScale=props.scale or 1
    local api=ctx.symbols
    local metrics=api and api.getDisplayScale and api.getTextLayoutHeight and api.getTextLayoutWidth
    if not metrics and not rec.adapter then return end
    local widest=0
    for _,row in ipairs(rec.rows) do
        local ok,h,w
        if metrics then ok,h,w=pcall(measure,api,row,rec.layer) end
        if not ok or not h then
            if not rec.adapter then return end
            h,w=row.fh,row.fw
        end
        row.mapHeight,row.mapWidth=h,w
        widest=math.max(widest,row.fw/row.fh,w/h)
    end
    rec.unitHeight=rec.rows[1].mapHeight
    -- Conservative, zoom-independent reach for the coarse candidate cache.
    -- It must include an oblique long name entering through the upper edge.
    rec.reach=math.ceil((widest+#rec.rows)*((rec.note and 256 or maxHeight)+2))+10
    ctx.scaleGroups=ctx.scaleGroups or {}
    local key=(rec.layer or "").."|"..tostring(rec.labelScale).."|"..tostring(rec.applyZoom)
    local groupCache=ctx.scaleGroups[key] or {}
    ctx.scaleGroups[key]=groupCache
    rec.scaleGroup=groupCache
end

local function worldScale(api)
    return api:getWorldScale()
end
local function symbols(api)
    return api:getSymbolsAPIv2()
end
function Layout.canRotate(ui)
    return ui and not ui._cmlNoGround and ui.javaObject~=nil and type(ui.javaObject.DrawTextSdfRotated)=="function"
end
function Layout.camera(c,ui,api,affine)
    local world
    if api.getWorldScale then
        local ok,s=pcall(worldScale,api)
        if ok and positive(s) then world=s end
    end
    if c.scaleZoom~=c.zoom or c.worldScale~=world or c.scaleWidth~=c.width or
        c.scaleHeight~=c.height or c.scaleRecords~=c.records then
        c.scaleEpoch={}
        c.scaleZoom,c.worldScale,c.scaleWidth,c.scaleHeight,c.scaleRecords=c.zoom,world,c.width,c.height,c.records
        c.symbols=nil
        if api.getSymbolsAPIv2 then
            local ok,s=pcall(symbols,api)
            if ok then c.symbols=s end
        end
    end
    c.ground=false
    c.mapFont=Layout.canRotate(ui)
    c.invalidPlane=false
    if not world or not affine then
        c.invalidPlane=not affine or math.abs(c.v-c.y)+math.abs(c.p-c.x)>.001
        return
    end
    local side=16384*world
    local ux,uy,vx,vy=(c.u-c.x)/side,(c.v-c.y)/side,(c.p-c.x)/side,(c.q-c.y)/side
    -- Flat maps already have the right orientation. Use the crisp UI fonts
    -- there, and reject degenerate or non-map third-party transforms.
    if math.abs(ux-1)+math.abs(vy-1)+math.abs(uy)+math.abs(vx)<.001 then return end
    if math.abs(ux*vy-uy*vx)<.01 or math.max(math.abs(ux),math.abs(uy),math.abs(vx),math.abs(vy))>1.01 then
        c.invalidPlane=true
        return
    end
    c.ground=true
    c.ux,c.uy,c.vx,c.vy=ux,uy,vx,vy
end
local function displayScale(api,rec)
    return api:getDisplayScale(rec.layer,rec.labelScale,rec.applyZoom)
end
local function height(c,rec)
    local cache=rec.scaleGroup
    if cache.epoch~=c.scaleEpoch then
        cache.epoch,cache.value=c.scaleEpoch,nil
        if c.symbols then
            local ok,s=pcall(displayScale,c.symbols,rec)
            if ok and positive(s) then cache.value=s end
        end
    end
    local h=cache.value and cache.value*rec.unitHeight or rec.labelScale*8
    if rec.note then return math.min(256,math.max(1,h)) end
    return math.min(maxHeight,math.max(minHeight,h))
end

function Layout.place(c,rec,initialHeight)
    if not rec.scaleGroup then return end
    local h=initialHeight or height(c,rec)
    local ground=c.ground and rec.matchPerspective and (rec.adapter~=nil or c.mapFont)
    local mapFont=not rec.adapter and c.mapFont and (rec.fills.sdf or rec.angle~=0)
    local ux,uy,vx,vy=1,0,0,1
    if ground then ux,uy,vx,vy=c.ux,c.uy,c.vx,c.vy end
    -- UIWorldMap.getAbsolutePosition rotates local glyphs before projecting
    -- the map plane. Positive degrees point upwards on the flat screen.
    if rec.angle~=0 then
        local co,si=rec.cosAngle,rec.sinAngle
        ux,uy,vx,vy=ux*co-vx*si,uy*co-vy*si,ux*si+vx*co,uy*si+vy*co
    end
    if rec.h==h and rec.ground==ground and rec.useMapFont==mapFont and rec.ux==ux and rec.uy==uy and rec.vx==vx and rec.vy==vy then return end
    rec.useMapFont=mapFont
    rec.h,rec.ground,rec.ux,rec.uy,rec.vx,rec.vy=h,ground,ux,uy,vx,vy
    local radius=math.min(5,rec.haloScale*h)
    local titleW,titleH=0,0
    for _,row in ipairs(rec.rows) do
        row.height=row.sub and math.min(22,h*.6) or h
        row.skip=row.sub and row.height<10
        row.mapScale=row.height/row.mapHeight
        if row.run then
            if row.fittedSlot~=row.height then
                local context=rec.fills.sdf and "sdf" or "map"
                row.scale,row.offsetY=Fonts.fit(rec.adapter,row.height,rec.fills.font or row.font,context,row.text)
                row.width,row.inkHeight=Project.metrics(row.run,row.scale)
                row.fittedSlot=row.height
            end
        else
            row.scale=row.height/row.fh
            row.width=(ground or mapFont) and row.mapWidth*row.mapScale or row.fw*row.scale
        end
        row.radius=row.sub and radius*.55 or radius
        row.y=titleH
        if not row.sub then
            titleW=math.max(titleW,row.width)
            titleH=titleH+row.height+1
        end
    end
    -- The subtitle is a separate annotation below the main block. LOD,
    -- language changes and collisions must never move the primary anchor.
    local top=-(titleH-1)*rec.anchorY
    local center=titleW*(.5-rec.anchorX)
    local left,right,up,down=math.huge,-math.huge,math.huge,-math.huge
    for _,row in ipairs(rec.rows) do
        row.x,row.y=center-row.width*.5,top+row.y
        -- Keep anchors and subtitle jumps in line slots. The ink inset
        -- follows the local vertical axis through rotation and projection.
        local inkY=row.y+(row.offsetY or 0)
        row.dx,row.dy=ux*row.x+vx*inkY,uy*row.x+vy*inkY
        if row.sub then
            local delta=top-row.height-1-row.y
            row.upX,row.upY=vx*delta,vy*delta
        end
        if not row.skip then
            if row.run then
                local l,t,r,b=Project.place(row.run,row.scale,ux,uy,vx,vy)
                row.x1,row.y1,row.x2,row.y2=row.dx+l,row.dy+t,row.dx+r,row.dy+b
            else
                local ax,bx=ux*row.width,vx*row.height
                local ay,by=uy*row.width,vy*row.height
                row.x1,row.x2=row.dx+math.min(0,ax)+math.min(0,bx),row.dx+math.max(0,ax)+math.max(0,bx)
                row.y1,row.y2=row.dy+math.min(0,ay)+math.min(0,by),row.dy+math.max(0,ay)+math.max(0,by)
            end
            left,right=math.min(left,row.x1),math.max(right,row.x2)
            up,down=math.min(up,row.y1),math.max(down,row.y2)
        end
    end
    rec.left,rec.right,rec.top,rec.bottom=left-6,right+6,up-6,down+6
end
return Layout
