local uiText=require("CML_GlyphFallback").translate
local Theme=require("CML_Theme")
local Controls=require("CML_ThemeControls")
-- Author UI only. IDs on disk and in the registry stay language independent.
local Registry=require("CML_Registry")
local Templates={order={"Town","POI","Building","Lake","River","Forest","Street","Pond"}}

local function tr(k) return uiText("UI_CML_Template_"..k) end
function Templates.name(id)
    local builtin=false
    for _,name in ipairs(Templates.order) do if name==id then builtin=true; break end end
    if not builtin then return id end
    local key="UI_CML_Template_"..id
    local text=getText and uiText(key)
    return (text and text~=key) and text or id
end

function Templates.fromLayer(layer)
    for _,id in ipairs(Templates.order) do
        local t=Registry.resolveTemplate(id)
        if t and t.layerID==layer then return id end
    end
    return layer=="text-water" and "Lake" or "POI"
end

function Templates.bounds(id)
    local t=Registry.resolveTemplate(id) or {}
    return t.minZoom or 0,t.maxZoom or 24
end

function Templates.valid(id,lo,hi)
    -- Persisted ranges can outlive a map, resolution or zoom mod.
    return type(lo)=="number" and type(hi)=="number" and 0<=lo and lo<=hi and hi<=24
end

local function readZoom(api,key,fallback)
    if api and api[key] then
        local ok,z=pcall(api[key],api)
        if ok and type(z)=="number" and z>=0 and z<=24 then return z end
    end
    return fallback
end
function Templates.mapBounds(api)
    local lo,hi=readZoom(api,"getBaseZoom",12),readZoom(api,"getMaxZoom",18)
    if hi<=lo then lo,hi=12,18 end
    local current=readZoom(api,"getZoomF",lo)
    return math.min(lo,current),math.max(hi,current)
end

function Templates.extended(id,lo,hi)
    local a,b=Templates.bounds(id)
    return (lo and lo<a) or (hi and hi>b) or false
end

-- Chart order groups related layers. Keep the form dropdown order stable.
-- Index 0 is a comparison row only, never a draft template.
local chart={
    {1,0.30,0.84,0.78}, {6,0.59,0.84,0.43},
    {2,1.00,0.73,0.34}, {3,0.99,0.52,0.46}, {7,0.82,0.63,0.98},
    {8,0.44,0.86,0.97}, {4,0.37,0.68,1.00}, {5,0.58,0.59,1.00},
    {0,0.74,0.78,0.83},
}
local function canApply(win)
    return Templates.order[win.templatePage]~=nil and not (win.boundRow and win.boundRow.scope=="vanilla")
end

-- A separate page of the same window. Browsing never changes the draft.
function Templates.open(win)
    if not win.formWidgets then return end
    win:closeOwnedCombo()
    for _,box in ipairs(win.textBoxes) do box:unfocus() end
    win:setPage(true)
    for _,widget in ipairs(win.listWidgets) do widget:setVisible(false) end
    win.templatePage=win.tplIdx or 1
    win.title=tr("Guide")
    for _,button in ipairs(win.guideButtons) do button:setVisible(true) end
    win.guideUse:setEnable(canApply(win))
end

function Templates.attach(win,pad,top,width,h)
    win.guideButtons={}
    win.guideTop=top
    local function button(x,y,w,text,fn)
        local b=ISButton:new(x,y,w,h,text,win,fn)
        b:initialise()
        Controls.paint(b, text==tr("Apply") and "primary" or "light")
        win:addChild(b)
        b:setVisible(false)
        win.guideButtons[#win.guideButtons+1]=b
        return b
    end
    local half=math.floor((width-8)/2)
    local bottom=win.height-pad-h
    local hit=ISPanel:new(pad,top,width,bottom-top-4)
    hit:initialise()
    hit.background=false
    hit.prerender=function() end
    hit.render=function() end
    hit.onMouseDown=function(_,x,y)
        local g=win.guideLayout
        if not g then return true end
        local i=1+math.floor((y-g.start)/g.row)
        if chart[i] then
            win.templatePage=chart[i][1]
            win.guideUse:setEnable(canApply(win))
        end
        return true
    end
    win:addChild(hit)
    hit:setVisible(false)
    win.guideChart=hit
    win.guideButtons[1]=hit
    button(pad,bottom,half,tr("Back"),function(w) w:showForm() end)
    win.guideUse=button(pad+width-half,bottom,half,tr("Apply"),function(w)
        if not canApply(w) then return end
        w:chooseTemplate(w.templatePage)
        w:showForm()
    end)
end

function Templates.draw(win,font,fh,fit,measure)
    local pad,top=win.layoutPad,win.guideTop
    local width=win.width-2*pad
    local palette=Theme.current().colors
    local function rgb(c) return {c.r,c.g,c.b} end
    local function size(text) return math.ceil(measure(font,text)) end
    local function label(text,x,y,w,color)
        local rgb=color or rgb(palette.fgPrimary)
        win:drawText(fit(font,text,w),x,y,rgb[1],rgb[2],rgb[3],1,font)
    end
    local muted=rgb(palette.fgSecondary)
    local gold=rgb(palette.warning)
    local names={}
    local left=size(tr("Axis"))
    for i,c in ipairs(chart) do
        names[i]=c[1]==0 and tr("Note") or Templates.name(Templates.order[c[1]])
        left=math.max(left,size(names[i]))
    end
    left=math.min(math.ceil(width*0.28),left+26)
    local right=math.min(math.ceil(width*0.27),math.max(size("13.5 - 16.5"),size(tr("Allowed")))+14)
    local x0,x1=pad+left,pad+width-right-14
    local api=win.mapUI and win.mapUI.mapAPI
    local low,high=Templates.mapBounds(api)
    local function px(z)
        z=math.min(high,math.max(low,z))
        return x0+math.floor((x1-x0)*(z-low)/(high-low)+0.5)
    end
    local header=fh+10
    local room=win.guideUse.y-top-header-18
    local details=room>=12*(fh+2) and 3 or 2
    local row=math.floor((room-details*(fh+4))/#chart)
    local start=top+header
    local finish=start+#chart*row
    win.guideLayout={start=header,row=row,finish=finish,x0=x0,x1=x1}
    local hover=0
    local panel=win.guideChart
    if panel.isMouseOver and panel:isMouseOver() and panel.getMouseY then
        hover=1+math.floor((panel:getMouseY()-header)/row)
    end
    label(tr("Axis"),pad+10,top,left-14,muted)
    label(tr("Allowed"),x1+18,top,right-4,muted)
    win:drawRect(x0,start-4,x1-x0,1,0.62,0.62,0.73,0.80)
    local last=x0-32
    local ticks={low}
    for z=math.floor(low)+1,math.ceil(high)-1 do ticks[#ticks+1]=z end
    ticks[#ticks+1]=high
    local endText=tostring(math.floor(high*100+.5)/100)
    for _,z in ipairs(ticks) do
        local x=px(z)
        local text=tostring(math.floor(z*100+.5)/100)
        local w=size(text)
        local tx=x-math.floor(w/2)
        if z==high or (tx>=last+5 and tx+w+5<=x1-size(endText)/2) then
            label(text,tx,top,w+2,muted)
            win:drawRect(x,start-8,1,6,0.85,0.70,0.78,0.86)
            win:drawRect(x,start,1,finish-start,0.17,0.70,0.78,0.86)
            last=tx+w
        end
    end
    local h=math.max(4,math.floor(row*0.45))
    local selected
    for i,c in ipairs(chart) do
        local y=start+(i-1)*row
        local ty=y+math.floor((row-fh)/2)
        local by=y+math.floor((row-h)/2)
        local lo,hi=0,24
        if c[1]~=0 then lo,hi=Templates.bounds(Templates.order[c[1]]) end
        local active=c[1]==win.templatePage
        if active then
            selected=Theme.current().mode=="light" and rgb(palette.fgPrimary) or {c[2],c[3],c[4]}
            win:drawRect(pad,y,width,row,0.88,palette.content4.r,palette.content4.g,palette.content4.b)
            win:drawRect(pad,y,4,row,1,c[2],c[3],c[4])
        elseif hover==i then
            win:drawRect(pad,y,width,row,0.48,palette.content3.r,palette.content3.g,palette.content3.b)
        end
        label(names[i],pad+10,ty,left-14,active and selected or nil)
        label(lo.." - "..hi,x1+18,ty,right-4,active and selected or muted)
        win:drawRect(x0,by,x1-x0,h,0.34,0.25,0.31,0.36)
        local function span(a,b,alpha)
            if px(b)>px(a) then win:drawRect(px(a),by,px(b)-px(a),h,alpha,c[2],c[3],c[4]) end
        end
        span(lo,hi,1)
        for j=1,5 do
            if lo>0 then span(lo-j/10,lo-(j-1)/10,1-j/6) end
            if hi<24 then span(hi+(j-1)/10,hi+j/10,1-j/6) end
        end
    end
    local z=api and api.getZoomF and api:getZoomF()
    local zoom=""
    if z then
        local x=px(math.min(24,math.max(0,z)))
        win:drawRect(x-2,start-3,4,finish-start+3,0.55,0,0,0)
        win:drawRect(x-1,start-3,2,finish-start+3,1,1,0.86,0.42)
        win:drawRect(x-4,start-5,8,4,1,1,0.86,0.42)
        zoom=tr("Current").." "..math.floor(z*100+0.5)/100
    end
    local y=finish+8
    win:drawRect(pad,y-4,width,1,0.5,0.40,0.52,0.60)
    local id=Templates.order[win.templatePage]
    local zw=size(zoom)
    label(zoom,pad+width-zw,y,zw+1,gold)
    label(tr("Use_"..(id or "Note")),pad+4,y,width-zw-16,selected)
    if not id then return end
    local t=Registry.resolveTemplate(id)
    local fade=tr("Editable")
    y=y+fh+4
    local desc=t.layerID.."    x"..t.scale
    if details==3 then
        label(fade,pad+4,y,width-8,muted)
        y=y+fh+4
        desc=tr("Layer").."  "..t.layerID.."     "..tr("Default").."  x"..t.scale
    else
        desc=fade.."    "..desc
    end
    win:drawRect(pad+4,y+2,fh,fh-4,1,t.r,t.g,t.b)
    win:drawRectBorder(pad+4,y+2,fh,fh-4,0.65,0.60,0.69,0.76)
    label(desc,pad+fh+14,y,width-fh-18,muted)
end

return Templates
