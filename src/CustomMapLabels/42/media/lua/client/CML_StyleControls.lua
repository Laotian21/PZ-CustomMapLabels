-- Reusable, DPI-independent drag controls for an ISPanel. The containing
-- editor supplies model, start/end gesture and text callbacks.
local Style=require("CML_Style")
local ThemeControls=require("CML_ThemeControls")
local Controls={}
local function clamp(v) return math.min(1,math.max(0,v)) end

-- Theme helpers are opt-in and leave the existing editor gestures untouched.
Controls.paint=ThemeControls.paint
Controls.newToggle=ThemeControls.newToggle
Controls.newChip=ThemeControls.newChip

-- Leave room for a wheel step so the complete SV field can be reached
-- even when scrolling skips past its exact top edge.
function Controls.paletteHeight(row,viewport)
    local ideal=math.max(96,row*2)
    local room=math.max(2,viewport.height-10)
    -- On a short page reduce the wheel step before shrinking the field.
    local step=math.min(viewport.scrollStep or 0,math.max(1,room-96))
    return math.min(ideal,math.max(2,room-step)),step
end

local function visible(w,y,h,padding)
    if not w.pickerViewport then return true end
    local pad=padding or 0
    return ThemeControls.rowVisible(w.pickerViewport,w.y+y-pad,h+2*pad)
end

function Controls.init(w)
    if not ISColorPickerHSB and ISPanelJoypad then pcall(require,"ISUI/ISColorPickerHSB") end
    if getTexture then
        w.hueTexture=getTexture("media/ui/ColorPicker/ColorPicker_Hue.png")
        w.satTexture=getTexture("media/ui/ColorPicker/ColorPicker_Sat.png")
    end
    w.zones={}
end

function Controls.zone(w,x,y,width,height,action,key)
    w.zones[#w.zones+1]={x=x,y=y,w=width,h=height,action=action,key=key}
end

function Controls.down(w,x,y)
    if w.gesture then return true end
    for _,z in ipairs(w.zones) do
        if x>=z.x and y>=z.y and x<z.x+z.w and y<z.y+z.h and visible(w,z.y,z.h,z.key=="sv" and 5 or 0) then
            if z.action=="slide" then
                if not w:flush() then return true end
                w.gesture=z
                if w.setCapture then w:setCapture(true) end
                Controls.move(w,x,y)
            else
                w:action(z.action,z.key)
            end
            return true
        end
    end
    return true
end

function Controls.move(w,x,y)
    local z=w.gesture
    if not z then return end
    local u=clamp((x-z.x)/(z.w-1))
    local v=clamp((y-z.y)/(z.h-1))
    local k=z.key
    local p={}
    if k=="sv" or k=="hue" then
        if k=="hue" then w.hue=u else w.sat,w.bright=u,1-v end
        p=Style.rgb(w.hue,w.sat,w.bright)
    elseif k=="scale" then p.scale=math.max(0.01,math.floor(u*u*5000+0.5)/100)
    elseif k=="rotation" then p.rotation=math.floor(720*u+0.5)-360
    elseif k=="a" then p.a=math.floor(u*100+0.5)/100
    else
        local lo,hi=w.zoomLo or 0,w.zoomHi or 24
        local min,max=lo,hi
        for _,i in ipairs(w.model.selection) do
            if k=="minZoom" then max=math.min(max,w.model:value(i,"maxZoom"))
            else min=math.max(min,w.model:value(i,"minZoom")) end
        end
        if min>max then return end
        local value=u==0 and lo or (u==1 and hi or math.floor((lo+u*(hi-lo))*10+0.5)/10)
        p[k]=math.max(min,math.min(max,value))
    end
    if w.model:stage(p) then w:changed(false) end
end

function Controls.release(w)
    if not w.gesture then return end
    w.gesture=nil
    if w.setCapture then w:setCapture(false) end
    w.model:commit()
    w:changed(true)
end

function Controls.slider(w,x,y,width,h,key,value)
    if not visible(w,y,h) then return end
    if key=="hue" then
        for i=0,35 do
            local c=Style.rgb(i/36,1,1)
            w:drawRect(x+i*width/36,y+5,width/36+1,h-10,1,c.r,c.g,c.b)
        end
    else
        w:drawRect(x,y+(h-6)/2,width,6,1,0.21,0.25,0.29)
        w:drawRect(x,y+(h-6)/2,width*value,6,1,0.34,0.74,0.71)
    end
    w:drawRect(x+value*(width-6),y+3,6,h-6,1,1,1,1)
    Controls.zone(w,x,y,width,h,"slide",key)
end

function Controls.palette(w,x,y,width,h)
    if not visible(w,y,h,5) then return end
    local c=Style.rgb(w.hue,1,1)
    if w.hueTexture and w.satTexture then
        w:drawTextureScaled(w.hueTexture,x,y,width,h,1,c.r,c.g,c.b)
        w:drawTextureScaled(w.satTexture,x,y,width,h,1,1,1,1)
    else
        for i=0,23 do for j=0,11 do
            local rgb=Style.rgb(w.hue,i/23,1-j/11)
            w:drawRect(x+width*i/24,y+h*j/12,width/24+1,h/12+1,1,rgb.r,rgb.g,rgb.b)
        end end
    end
    local cx,cy=x+w.sat*(width-1),y+(1-w.bright)*(h-1)
    w:drawRectBorder(cx-5,cy-5,11,11,1,0,0,0)
    w:drawRectBorder(cx-4,cy-4,9,9,1,1,1,1)
    Controls.zone(w,x,y,width,h,"slide","sv")
end

return Controls
