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
local function texture(key)
    if not key then return nil end
    local v = nine[key]
    if v ~= nil then return v end
    local n = rawget(_G, "NinePatchTexture")
    if not n or not n.getSharedTexture then return nil end
    local ok, x = pcall(n.getSharedTexture, key)
    -- B42 may return nil on the first call while the asset is queued. Retry later.
    if ok and x then
        if x.isReady then
            local ready,state=pcall(x.isReady,x)
            if not ready or not state then return nil end
        end
        nine[key]=x
        return x
    end
    return nil
end
function Assets.invalidate() nine = {} end
function Assets.drawNinePatch(ui, texKey, x, y, w, h, c, opts)
    opts = opts or {}
    local r,g,b,a = col(c)
    local xx, yy = abs(ui, x, y)
    if not classic() and preset().useNinePatch~=false then
        local p = texture(texKey)
        if p and p.render and w > 0 and h > 0 then
            local enough = not texKey:find("btn_round",1,true) or (w>=20 and h>=20)
            if p.getColumnWidth and p.getRowHeight then
                local sizeOk, cw, rh = pcall(function()
                    return (p:getColumnWidth(0) or 0) + (p:getColumnWidth(2) or 0),
                        (p:getRowHeight(0) or 0) + (p:getRowHeight(2) or 0)
                end)
                if sizeOk then enough = enough and w >= cw and h >= rh end
            end
            if enough then
                local ok = pcall(p.render, p, xx, yy, w, h, r, g, b, a)
                if ok then return true end
            end
        end
    end
    if not opts.noFallback then
        local fr,fg,fb,fa = col(opts.fallbackColor or c)
        if ui and ui.drawRect then ui:drawRect(x, y, w, h, fa, fr, fg, fb) end
        if ui and ui.drawRectBorder and opts.border then
            ui:drawRectBorder(x, y, w, h, fa, fr, fg, fb)
        end
    end
    return false
end
function Assets.drawIcon(ui, key, x, y, size, c)
    if classic() or not ui then return false end
    local p = preset()
    local root = "media/ui/cml/icons/"
    local path = root .. tostring(size or 24) .. "/" .. tostring(key) .. ".png"
    local get = rawget(_G, "getTexture")
    local tex
    if get then pcall(function() tex = get(path) end) end
    if not tex then return false end
    local r,g,b,a = col(c, p.colors and p.colors.fgPrimary)
    if ui.drawTextureScaled then
        local ok = pcall(ui.drawTextureScaled, ui, tex, x, y, size, size, a, r, g, b)
        if ok then return true end
    end
    return false
end
function Assets.drawPanel(ui, x, y, w, h, opts)
    opts = opts or {}
    if opts.allowCustomFrame == nil then opts.allowCustomFrame = true end
    local p = preset()
    local colors = p.colors or {}
    local fill = opts.fill or colors.content2 or { r=.12,g=.12,b=.14,a=1 }
    if opts.shadow and not classic() and p.assets and p.assets.modalShadow then
        Assets.drawNinePatch(ui, p.assets.modalShadow, x - 4, y - 4, w + 8, h + 8,
            {r=1,g=1,b=1,a=0.62}, {noFallback=true})
    end
    local key = opts.texKey or (p.assets and p.assets.ninePatchFrame)
    local frameColor={r=1,g=1,b=1,a=p.panelOpacity or 1}
    if opts.allowCustomFrame and p.customFrame and not classic() then
        local fill=Theme.data.color(p.frameFillColor or "#181B22")
        local border=Theme.data.color(p.frameBorderColor or "#FFFFFF")
        local fillKey="media/ui/cml/frames/frame_tintable_fill_b42_9patch.png"
        local borderKey="media/ui/cml/frames/frame_tintable_border_b42_9patch.png"
        local fillOk=Assets.drawNinePatch(ui,fillKey,x,y,w,h,fill,{noFallback=true})
        local borderOk=Assets.drawNinePatch(ui,borderKey,x,y,w,h,border,{noFallback=true})
        if fillOk and borderOk then
            return true
        end
    end
    local frameOpts={}
    for k,v in pairs(opts) do frameOpts[k]=v end
    frameOpts.fallbackColor={r=fill.r,g=fill.g,b=fill.b,a=frameColor.a}
    local drawn=Assets.drawNinePatch(ui, key, x, y, w, h, frameColor, frameOpts)
    if w>12 and h>12 and p.useBgTexture and not classic() and p.assets and p.assets.bgTexture and ui then
        local get=rawget(_G,"getTexture")
        local tex
        if get then pcall(function() tex=get(p.assets.bgTexture) end) end
        if tex and ui.drawTextureTiled then
            pcall(ui.drawTextureTiled,ui,tex,x+6,y+6,w-12,h-12,1,1,1,0.08)
        end
    end
    return drawn
end

function Assets.drawToggle(ui, x, y, w, h, checked)
    if classic() then return false end
    local p=preset(); local c=p.colors or {}
    local track=checked and (c.accent or c.content3) or (c.content4 or c.content3)
    local knob=checked and (c.accentFg or c.fgPrimary) or (c.fgSecondary or c.fgPrimary)
    local tw=math.min(w,49); local th=math.min(h,25)
    local tx=x+(w-tw)/2; local ty=y+(h-th)/2
    Assets.drawNinePatch(ui,"media/ui/cml/widgets/pill_track_b42_9patch.png",tx,ty,tw,th,track,{fallbackColor=c.content3})
    local get=rawget(_G,"getTexture"); local tex
    if get then pcall(function() tex=get("media/ui/cml/widgets/toggle_knob_24.png") end) end
    if tex and ui and ui.drawTextureScaled then
        local ks=math.min(24,th-1); local kx=checked and tx+tw-ks-1 or tx+1
        if pcall(ui.drawTextureScaled,ui,tex,kx,ty+(th-ks)/2,ks,ks,knob.a,knob.r,knob.g,knob.b) then return true end
    end
    if ui and ui.drawRect then
        local ks=math.min(16,th-4); local kx=checked and tx+tw-ks-2 or tx+2
        ui:drawRect(kx,ty+(th-ks)/2,ks,ks,1,knob.r or 1,knob.g or 1,knob.b or 1)
    end
    return false
end
return Assets
