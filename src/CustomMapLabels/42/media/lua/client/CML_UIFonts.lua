-- Instance-local CML text rendering. Never patch ISUI classes, the world map,
-- text inputs or the global text manager. Resource IDs come from a closed list.
local Faces=require("CML_CanvasFonts")
local Data=require("CML_ThemeData")
local Fonts={}
local layout
function Fonts.bindLayout(api) layout=api end
local active=function() return "native" end
local getDensity,lastDensity,lastLanguage,lastHeight,lastMedium,nextCheck
local selected,serial,loading,lastPoll="native",0,false,nil
local metrics,count={},0
local heights={}
local function invalidate()
    metrics,count,heights={},0,{}
    serial=serial+1
end
function Fonts.bind(getter,density) active,getDensity=getter,density end
-- Font size and language changes are rare. Sample once per UI interval, not
-- once per painted row. Changing an adapter or density takes effect at once.
local function environment()
    local density=getDensity and getDensity()
    local now=getTimestampMs and getTimestampMs()
    if density==lastDensity and now and nextCheck and now<nextCheck and now>=nextCheck-100 then return end
    nextCheck=now and now+100
    local tm=getTextManager and getTextManager()
    local h=tm and tm.getFontHeight and UIFont and tm:getFontHeight(UIFont.Small)
    local m=h and UIFont.Medium and tm:getFontHeight(UIFont.Medium)
    local lang=Translator and Translator.getLanguage and Translator.getLanguage()
    if lang and lang.name then lang=lang:name() end
    if lastDensity~=density or lastHeight~=h or lastMedium~=m or lastLanguage~=lang then
        lastDensity,lastHeight,lastMedium,lastLanguage=density,h,m,lang
        invalidate()
    end
end
local function current()
    local id=active()
    if id~=selected then selected=id;invalidate() end
    return id
end
-- Poll only when an adapter was actually requested and was not ready.
-- A single readiness transition invalidates all entries measured in fallback.
local waiting={}
function Fonts.revision()
    current()
    environment()
    if loading then
        local now=getTimestampMs and getTimestampMs()
        if now and lastPoll and now>=lastPoll and now-lastPoll<16 then return serial end
        lastPoll=now
        Faces.poll()
        local again,changed=false,false
        for id,style in pairs(waiting) do
            local _,why=Faces.resolve(style,"")
            if why=="loading" then again=true else waiting[id]=nil;changed=true end
        end
        loading=again
        if changed then invalidate() end
    end
    return serial
end
local function height(font)
    local h=heights[font]
    if h then return h end
    local tm=getTextManager and getTextManager() or TextManager and TextManager.instance
    if tm and tm.getFontHeight then h=tm:getFontHeight(font) end
    if type(h)~="number" or h<=0 then h=18 end
    heights[font]=h
    return h
end
local function entry(id,font,text)
    if id=="native" or not Data.validFont(id) or not font or type(text)~="string" or text=="" or #text>4096
        or text:find("[\r\n]") then return end
    local byId=metrics[id]
    if not byId then byId={};metrics[id]=byId end
    local byFont=byId[font]
    if not byFont then byFont={};byId[font]=byFont end
    local cached=byFont[text]
    if cached~=nil then
        if cached and cached.face.issue then invalidate();return end
        return cached
    end
    if count>=1024 then
        byFont={}
        metrics,count={[id]={[font]=byFont}},0
    end
    count=count+1
    local style={fontId=id,fontVersion=1}
    local face,why=Faces.resolve(style,text)
    if why=="loading" then waiting[id],loading=style,true end
    local run=false
    if face then
        local ok,width=pcall(face.measure,face,font,text)
        if ok and type(width)=="number" and width>=0 and width<1e8 then
            local scale,offsetY=Faces.fit(face,height(font),font,"ui",text)
            run={face=face,scale=scale,offsetY=offsetY,width=width*scale}
        end
    end
    byFont[text]=run
    return run
end
function Fonts.width(font,text,id)
    local run=entry(id or current(),font,text)
    if run then return run.width end
end
local function paint(w,run,text,x,y,r,g,b,a,font)
    run.face:draw(w,font,text,x,y+run.offsetY,run.scale,{r=r,g=g,b=b,a=a or 1})
end
local function buttonText(w,font,title)
    local saved=w._cmlCaption
    if saved and saved.revision==serial and saved.title==title and saved.font==font and saved.width==w.width then
        return saved
    end
    local line=title:gsub("<LINE>"," "):gsub("[\r\n\t]+"," ")
    local fitted=layout.fitCaption(font,line,w._cmlShort,w.width-10)
    if fitted~=line and (not w.tooltip or w.tooltip==w._cmlCaptionTip) then
        w._cmlCaptionTip=line:gsub("[<>]"," ")
        w.tooltip=w._cmlCaptionTip
    elseif fitted==line and w._cmlCaptionTip then
        if w.tooltip==w._cmlCaptionTip then w.tooltip=nil end
        w._cmlCaptionTip=nil
    end
    saved={revision=serial,title=title,font=font,width=w.width,text=fitted,multiline=line~=title}
    if w._cmlDrawCaptionIcon and fitted==line and line~="" then
        saved.labelWidth=layout.measureTextWidth(font,line)
    end
    if fitted~=title then saved.x=(w.width-layout.measureTextWidth(font,fitted))/2 end
    w._cmlCaption=saved
    return saved
end
local function draw(w,original,align,text,x,y,r,g,b,a,font,id)
    if not original then return end
    if w.isCollapsed or w._cmlDrawingFont then return original(w,text,x,y,r,g,b,a,font) end
    local f=font or (UIFont and UIFont.Small)
    local faceId=id or current()
    local buttonTitle=not align and w._cmlFontButton and text==w.title
    if buttonTitle and (w.enable==false or w.enabled==false) and w._cmlButtonStyle then
        local c=w._cmlButtonStyle.fg
        r,g,b,a=c.r,c.g,c.b,c.a
    end
    local caption=buttonTitle and not w.iconTexture and not w.isJoypad
    local explicitX=caption and type(w._cmlCaptionX)=="number" and w._cmlCaptionX or nil
    if explicitX then x=explicitX end
    local iconOffset=0
    if caption and layout and w.width and type(text)=="string" then
        local fitted=buttonText(w,f,text)
        text=fitted.text
        -- A toolbar or custom control may provide an explicit caption origin.
        -- Keep it stable when the shared renderer applies font fitting.
        if fitted.x and not w.titleLeft and not explicitX then x=fitted.x end
        if fitted.multiline and w.height and not explicitX then y=(w.height-height(f))/2+(w.yoffset or 0) end
        if fitted.labelWidth and w.height and not w.titleLeft and not explicitX then
            local room=w.width-fitted.labelWidth
            local size=w.height>=34 and room>=42 and 24 or 16
            local left=math.floor((room-size-6)/2)
            if left>=6 and w.height>=size+4 and w:_cmlDrawCaptionIcon(left,size) then
                iconOffset=(size+6)/2
                x=left+size+6
            end
        end
    end
    local run=entry(faceId,f,text)
    if not run or run.face.id=="ink" and not w.drawSubTexture then return original(w,text,x,y,r,g,b,a,font) end
    local originalX=x
    if align=="centre" then x=x-run.width/2
    elseif align=="right" then x=x-run.width
    elseif caption and not w.titleLeft and not explicitX then
        x=(w.width-run.width)/2+iconOffset
    end
    w._cmlDrawingFont=true
    local ok=pcall(paint,w,run,text,x,y,r,g,b,a,f)
    w._cmlDrawingFont=nil
    if not ok or run.face.issue then
        invalidate()
        -- Adapter.draw already performs its own zoomed fallback when available.
        if not ok or not w.drawTextZoomed then return original(w,text,originalX,y,r,g,b,a,font) end
    end
end
function Fonts.sample(w,id,text,x,y,c,font)
    return draw(w,w._cmlNativeText or w.drawText,nil,text,x,y,c.r,c.g,c.b,c.a or 1,font,id)
end
local function install(w,name,align)
    local original=w[name]
    if type(original)~="function" then return end
    w[name]=function(self,text,x,y,r,g,b,a,font)
        return draw(self,original,align,text,x,y,r,g,b,a,font)
    end
end
function Fonts.attach(w,onReady,button)
    if type(w)~="table" or w==ISWorldMap_instance or w.mapAPI or w.getInternalText or w.isTextEntry then return w end
    if button then w._cmlFontButton=true end
    if not w._cmlNativeText and type(w.drawText)=="function" then
        w._cmlNativeText=w.drawText
        install(w,"drawText")
        install(w,"drawTextCentre","centre")
        install(w,"drawTextRight","right")
    end
    if onReady and not w._cmlFontWatch then
        w._cmlFontWatch=Fonts.revision()
        local old=w.prerender
        function w:prerender(...)
            local revision=Fonts.revision()
            if self._cmlFontWatch~=revision then
                self._cmlFontWatch=revision
                onReady(self)
            end
            if old then return old(self,...) end
        end
    end
    return w
end
return Fonts
