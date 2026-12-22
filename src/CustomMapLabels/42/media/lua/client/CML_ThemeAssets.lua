-- P3.15 theme assets. Classic mode never requests textures.
local Assets = {}
local nine = {}
local Theme=require("CML_Theme")

local function col(c, fallback)
    c = c or fallback or { r = 1, g = 1, b = 1, a = 1 }
    return c.r or 1, c.g or 1, c.b or 1, c.a or 1
end
local function abs(ui, x, y)
    local ax = ui and ui.getAbsoluteX and ui:getAbsoluteX() or 0
    local ay = ui and ui.getAbsoluteY and ui:getAbsoluteY() or 0
    return ax + (x or 0), ay + (y or 0)
end
local function classic()
    return Theme.isClassic()
end
local function preset()
    return Theme.current()
end
-- Cache only assets that have finished loading. Missing or queued textures
-- retry on demand, without an event listener or a per-frame update loop.
local images,waiting={},{}
local generation=Theme.assetRevision()
local function ready(t)
    return t and (not t.isReady or t:isReady()) and (not t.isFailure or not t:isFailure())
end
local function probeImage(key)
    local get=rawget(_G,"getTexture")
    local t=get and get(key)
    if not ready(t) then return end
    local w,h=t.getWidth and t:getWidth(),t.getHeight and t:getHeight()
    if (w and w<=0) or (h and h<=0) then return end
    return t,w,h
end
-- The game owns live control textures. Recheck them on each draw so that
-- losing an icon after layout still switches its button back to text.
local function controlTexture(key)
    local prev=waiting[key]
    local timer=rawget(_G,"getTimestampMs")
    if prev and timer then
        local now=timer()
        if now and now>=prev and now-prev<250 then return end
    end
    local ok,t=pcall(probeImage,key)
    if not ok or not t then waiting[key]=timer and timer();return end
    waiting[key]=nil
    return t
end
local function probe(key,patch)
    if patch then
        local n=rawget(_G,"NinePatchTexture")
        local t=n and n.getSharedTexture and n.getSharedTexture(key)
        if not ready(t) or not t.render then return end
        local v={tex=t,minW=0,minH=0}
        if t.getColumnWidth and t.getRowHeight then
            local left,right=t:getColumnWidth(0),t:getColumnWidth(2)
            local top,bottom=t:getRowHeight(0),t:getRowHeight(2)
            v.minW,v.minH=left+right,top+bottom
            -- B42 strips the left and top rulers from the decoded image.
            local middle,center=t:getColumnWidth(1),t:getRowHeight(1)
            v.w,v.h=v.minW+middle+1,v.minH+center+1
            v.frame=left>0 and right>0 and top>0 and bottom>0 and middle>0 and center>0
        end
        return v
    end
    local t,w,h=probeImage(key)
    if not t then return end
    return {tex=t,w=w,h=h}
end
local function load(key,patch,meta)
    if not key then return end
    local next=Theme.assetRevision()
    if next~=generation then
        Assets.invalidate()
        generation=next
    end
    local cache=patch and nine or images
    local v=cache[key]
    if not v then
        local token=(patch and "9:" or "2:")..key
        local timer=rawget(_G,"getTimestampMs")
        local now=timer and timer()
        local prev=waiting[token]
        if now and prev and now>=prev and now-prev<250 then return end
        local ok,value=pcall(probe,key,patch)
        if not ok or not value then waiting[token]=now;return end
        waiting[token]=nil
        v=value
        cache[key]=v
    end
    if meta and (v.w~=meta.width or v.h~=meta.height or (patch and not v.frame)) then return end
    return v
end
function Assets.invalidate() nine,images,waiting={},{},{} end
local function fit(key,w,h,meta)
    if not key or w<=0 or h<=0 or (key:find("btn_round",1,true) and (w<20 or h<20)) then return end
    local t=load(key,true,meta)
    if t and w>=t.minW and h>=t.minH then return t end
end
local function render(t,ui,x,y,w,h,c)
    if not t then return false end
    local xx,yy=abs(ui,x,y)
    local ok,result=pcall(t.tex.render,t.tex,xx,yy,w,h,col(c))
    return ok and result~=false
end
function Assets.drawNinePatch(ui, texKey, x, y, w, h, c, opts)
    opts=opts or {}
    if not classic() and preset().useNinePatch~=false and render(fit(texKey,w,h),ui,x,y,w,h,c) then return true end
    if not opts.noFallback then
        local fr,fg,fb,fa = col(opts.fallbackColor or c)
        if ui and ui.drawRect then ui:drawRect(x, y, w, h, fa, fr, fg, fb) end
        if ui and ui.drawRectBorder and opts.border then
            ui:drawRectBorder(x, y, w, h, fa, fr, fg, fb)
        end
    end
    return false
end
local function iconTexture(key,size)
    if not key or classic() or not getTexture then return end
    local path = "media/ui/cml/icons/" .. tostring(size) .. "/" .. tostring(key) .. ".png"
    return controlTexture(path)
end
function Assets.iconReady(key,size)
    return iconTexture(key,size or 24)~=nil
end
function Assets.drawIcon(ui, key, x, y, size, c)
    if not ui or not ui.drawTextureScaled then return false end
    size = size or 24
    local icon = iconTexture(key,size)
    if not icon then return false end
    local p = preset()
    local r,g,b,a = col(c, p.colors and p.colors.fgPrimary)
    local ok,result = pcall(ui.drawTextureScaled, ui, icon, x, y, size, size, a, r, g, b)
    return ok and result~=false
end
local function baseAsset(p,slot)
    local base=Theme.data.presets[p.basePreset]
    return base and base.assets[slot]
end
local function image(p,slot)
    local meta=p.assetMeta and p.assetMeta[slot]
    local t=load(p.assets[slot],false,meta)
    if not t and meta then t=load(baseAsset(p,slot),false) end
    return t
end
-- Fit the entire image into the supplied content box. Neither a nested
-- stencil nor saving/restoring a caller's scissor rectangle is needed.
local function sprite(ui,t,x,y,w,h,a,right)
    if not t or not ui or not ui.drawTextureScaled or w<=0 or h<=0 then return false end
    local tw,th=t.w or w,t.h or h
    local scale=math.min(w/tw,h/th)
    local sw,sh=tw*scale,th*scale
    local dx=right and w-sw or (w-sw)/2
    local ok,result=pcall(ui.drawTextureScaled,ui,t.tex,x+dx,y+(h-sh)/2,sw,sh,a,1,1,1)
    return ok and result~=false
end
function Assets.drawBadge(ui,x,y,w,h)
    if classic() or not ui or not ui.drawTextureScaled or w<=0 or (h and h<=0) then return false end
    return sprite(ui,image(preset(),"emblemBadge"),x,y,w,h or w,1)
end
local function decorate(ui,p,x,y,w,h,opacity)
    if not ui or w<=0 or h<=0 or opacity<=0 then return end
    if p.useBgTexture and p.assets.bgTexture and ui.drawTextureTiled then
        local t=image(p,"bgTexture")
        if t then pcall(ui.drawTextureTiled,ui,t.tex,x,y,w,h,1,1,1,.08*opacity) end
    end
    if not ui.drawTextureScaled then return end
    if p.assets.panelBackdropSprite then
        sprite(ui,image(p,"panelBackdropSprite"),x+w*.4,y,w*.6,h,.18*opacity,true)
    end
    if p.assets.watermark then
        local size=math.min(w,h)*.55
        sprite(ui,image(p,"watermark"),x+(w-size)/2,y+(h-size)/2,size,size,.09*opacity)
    end
end
local fillKey="media/ui/cml/frames/frame_tintable_fill_b42_9patch.png"
local borderKey="media/ui/cml/frames/frame_tintable_border_b42_9patch.png"
function Assets.drawPanel(ui,x,y,w,h,opts)
    opts=opts or {}
    if w<=0 or h<=0 then return false end
    local p=preset()
    local fill=opts.fill or p.colors.content2
    local opacity=p.panelOpacity or 1
    local modern=not classic()
    if modern and opts.shadow and p.assets.modalShadow then
        Assets.drawNinePatch(ui,p.assets.modalShadow,x-4,y-4,w+8,h+8,{r=1,g=1,b=1,a=.62},{noFallback=true})
    end
    local drawn,front=false,nil
    if modern and p.useNinePatch~=false then
        if opts.allowCustomFrame~=false and p.customFrame then
            -- Do not issue either draw until both layers can fit and render.
            local bg,edge=fit(fillKey,w,h),fit(borderKey,w,h)
            if bg and edge then
                drawn=render(bg,ui,x,y,w,h,Theme.data.color(p.frameFillColor or "#181B22",opacity))
                if drawn then front=edge end
            end
        end
        if not drawn then
            local key=opts.texKey or p.assets.ninePatchFrame
            local meta=key==p.assets.ninePatchFrame and p.assetMeta and p.assetMeta.ninePatchFrame
            local white={r=1,g=1,b=1,a=opacity}
            drawn=render(fit(key,w,h,meta),ui,x,y,w,h,white)
            if not drawn and meta then
                drawn=render(fit(baseAsset(p,"ninePatchFrame"),w,h),ui,x,y,w,h,white)
            end
        end
    end
    if not drawn and not opts.noFallback and ui and ui.drawRect then
        ui:drawRect(x,y,w,h,opacity,fill.r,fill.g,fill.b)
    end
    if modern and (drawn or not opts.noFallback) then
        decorate(ui,p,x+6,y+6,w-12,h-12,opacity)
    end
    if front then
        local edge=Theme.data.color(p.frameBorderColor or "#FFFFFF",opacity)
        if render(front,ui,x,y,w,h,edge) then return true end
        if ui and ui.drawRectBorder then ui:drawRectBorder(x,y,w,h,opacity,edge.r,edge.g,edge.b) end
        return false
    end
    if not drawn and opts.border and not opts.noFallback and ui and ui.drawRectBorder then
        ui:drawRectBorder(x,y,w,h,opacity,fill.r,fill.g,fill.b)
    end
    return drawn
end

function Assets.drawToggle(ui, x, y, w, h, checked, disabled)
    if classic() then return false end
    local p=preset(); local c=p.colors or {}
    local track=checked and (c.accent or c.content3) or (c.content4 or c.content3)
    local knob=checked and (c.accentFg or c.fgPrimary) or (c.fgSecondary or c.fgPrimary)
    if disabled then track,knob=c.content3,c.fgSecondary end
    local tw=math.min(w,49); local th=math.min(h,25)
    local tx=x+(w-tw)/2; local ty=y+(h-th)/2
    Assets.drawNinePatch(ui,"media/ui/cml/widgets/pill_track_b42_9patch.png",tx,ty,tw,th,track,{fallbackColor=c.content3})
    local tex=controlTexture("media/ui/cml/widgets/toggle_knob_24.png")
    if tex and ui and ui.drawTextureScaled then
        local ks=math.min(24,th-1); local kx=checked and tx+tw-ks-1 or tx+1
        local ok,result=pcall(ui.drawTextureScaled,ui,tex,kx,ty+(th-ks)/2,ks,ks,knob.a,knob.r,knob.g,knob.b)
        if ok and result~=false then return true end
    end
    if ui and ui.drawRect then
        local ks=math.min(16,th-4); local kx=checked and tx+tw-ks-2 or tx+2
        ui:drawRect(kx,ty+(th-ks)/2,ks,ks,1,knob.r or 1,knob.g or 1,knob.b or 1)
    end
    return false
end
return Assets
