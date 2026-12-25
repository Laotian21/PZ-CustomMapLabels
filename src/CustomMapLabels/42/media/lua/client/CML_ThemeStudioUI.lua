local uiText=require("CML_GlyphFallback").translate
-- The guide and studio occupy the same modal slot. Only Apply changes map
-- rendering. A saved slot is an explicit, independent copy of the draft.
local Theme=require("CML_Theme")
local Store=require("CML_ThemeStore")
local Controls=require("CML_ThemeControls")
local Frame=require("CML_DialogFrame")
local Assets=require("CML_ThemeAssets")
local Text=require("CML_TextLayout")
local Options=require("CML_Options")
local Style=require("CML_Style")
local Palette=require("CML_Palette")
local Picker=require("CML_StyleControls")
local Renderer=require("CML_LabelRenderer")
local Fonts=require("CML_UIFonts")
local Studio={}
local Choices=require("CML_ThemeChoices")
local Presets=require("CML_ThemePicker")
local Registry=require("CML_ThemeRegistry")
local PREVIEW_THROTTLE_MS=110
local function nowMs()
    if type(getTimestampMs)=="function" then
        local ok,ms=pcall(getTimestampMs)
        if ok and type(ms)=="number" then return ms end
    end
    if os and type(os.clock)=="function" then return math.floor(os.clock()*1000) end
    return 0
end
local function triggerMapDirty()
    local ok,Engine=pcall(require,"CML_Engine")
    if ok and Engine and type(Engine.markDirty)=="function" then pcall(Engine.markDirty,false) end
end
local function flushMapPreview(w,force)
    local now=nowMs()
    local last=(w and w._studioPreviewAt) or 0
    if force or not w or now-last>=PREVIEW_THROTTLE_MS or now<last then
        if w then w._studioPreviewAt,w._studioPreviewPending=now,false end
        triggerMapDirty()
    else
        w._studioPreviewPending=true
    end
end
local SURFACE,FONTS,LABELS,SHARE=1,2,3,4
local fontTitles={unifiedFont="UnifiedFont",uiFont="UIFont",mapFont="MapFont",
    notesFont="NotesFont",packFont="PackFont",canvasFont="CanvasFont"}
local styleIds={"vanilla_print","modern_clean","modern_halo"}
local function activeSource(d,key)
    if d.bigLabelStyle=="vanilla_print" and (key=="mapFont" or key=="notesFont" or key=="packFont") then return false end
    if key=="notesFont" then return d.modernNotes end
    if key=="packFont" then return d.modernPackText end
    return true
end
local function tr(k,v)
    if k=="Discard" then return uiText("UI_CML_Draft_DiscardConfirm") end
    if v~=nil then return uiText("UI_CML_Studio_"..k,v) end
    return uiText("UI_CML_Studio_"..k)
end
local allowsEnglishSubtitle=require("CML_Locale").allowsEnglishSubtitle
local function advance(ids,id)
    for i,v in ipairs(ids) do if v==id then return ids[i%#ids+1] end end
    return ids[1]
end
local function complete(d,prefs)
    local p=Registry.resolve(d.community,d.basePreset)
    -- A sparse community reference inherits provider values, even after a
    -- temporary fallback. Only picker edits should pin those values.
    if not d.community then
        d.accent=d.accent or p.colors.accent.hex
        d.panelOpacity=d.panelOpacity or p.panelOpacity
    end
    if d.customFrame==nil then d.customFrame=p.customFrame end
    d.frameFillColor=d.frameFillColor or p.frameFillColor
    d.frameBorderColor=d.frameBorderColor or p.frameBorderColor
    if d.useBgTexture==nil then d.useBgTexture=p.useBgTexture end
    if d.useNinePatch==nil then d.useNinePatch=p.useNinePatch end
    d.unifiedFont=d.unifiedFont or prefs.unifiedFont or "native"
    for _,key in ipairs(Theme.data.fontSources) do d[key]=d[key] or prefs[key] or "follow" end
    if d.mapShadow==nil then d.mapShadow=prefs.mapShadow==true end
    if d.modernNotes==nil then d.modernNotes=prefs.modernNotes or false end
    if d.modernPackText==nil then d.modernPackText=prefs.modernPackText or false end
    d.density=d.density or prefs.density
    d.bigLabelStyle=d.bigLabelStyle or prefs.bigLabelStyle
    if d.showBilingualSubtitle==nil then d.showBilingualSubtitle=prefs.showBilingualSubtitle end
    if d.matchPerspective==nil then d.matchPerspective=prefs.matchPerspective ~= false end
    if d.matchPerspectiveCategories==nil then d.matchPerspectiveCategories=Theme.copy(prefs.matchPerspectiveCategories or Theme.data.perspectiveCategories) end
    d.haloCategories=d.haloCategories or Theme.copy(prefs.haloCategories)
    if d.splitModAndVanilla==nil then d.splitModAndVanilla=prefs.splitModAndVanilla end
    d.haloThicknessPreset=d.haloThicknessPreset or prefs.haloThicknessPreset
    d.sourceProfiles=d.sourceProfiles or Theme.copy(prefs.sourceProfiles)
    return d
end
local function preference(d)
    return {uiMode="modern",unifiedFont=d.unifiedFont,uiFont=d.uiFont,canvasFont=d.canvasFont,mapFont=d.mapFont,
        notesFont=d.notesFont,packFont=d.packFont,mapShadow=d.mapShadow,modernNotes=d.modernNotes,modernPackText=d.modernPackText,modernTheme=d.basePreset,density=d.density,haloCategories=d.haloCategories,
        splitModAndVanilla=d.splitModAndVanilla,haloThicknessPreset=d.haloThicknessPreset,sourceProfiles=d.sourceProfiles,
        matchPerspective=d.matchPerspective,matchPerspectiveCategories=d.matchPerspectiveCategories,
        bigLabelStyle=d.bigLabelStyle,showBilingualSubtitle=d.showBilingualSubtitle,custom=d,onboarded=true}
end
local function label(panel,s,x,y,c,font)
    panel:drawText(s,x,y,c.r,c.g,c.b,1,font or UIFont.Small)
end
local function caption(b,title)
    b:setTitle(Text.truncateText(UIFont.Small,title,b.width-(b._cmlSetting and 64 or 18)))
    b:setTooltip(title)
end
local function button(parent,w,x,y,width,title,fn,role)
    local b=ISButton:new(x,y,width,w.bh,"",w,fn)
    b:initialise()
    caption(b,title)
    Controls.paint(b,role)
    parent:addChild(b)
    return b
end
local function release(w)
    if w.colorPopup then w.colorPopup:closePanel() end
    Presets.close(w.themeButton)
    Picker.release(w.picker)
    if w.labelPicker then Picker.release(w.labelPicker) end
end
local function newPage(w)
    local body=Controls.viewport(w,16,w.top,w.contentWidth,w.footer-w.top-w.fh*w.noticeRows-10)
    body.cursor,body.lines,body.rows=4,{},{}
    body.scrollStep=w.bh+6
    body.inner=body.width-22
    function body:syncRows()
        -- A wrapped caption and its toggle are one interaction target.
        for _,b in ipairs(self.rows) do
            local clipped=not Controls.rowVisible(self,b.y,b.rowHeight or b.height)
            if b._cmlClipped~=clipped then
                b._cmlClipped=clipped
                b:setVisible(not clipped)
            end
        end
    end
    local scroll=body.setYScroll
    if scroll then
        function body:setYScroll(offset)
            -- Scrollbar drags bypass onMouseWheel and its capture release.
            if self.beforeScroll and self.getYScroll and offset~=self:getYScroll() then self:beforeScroll() end
            scroll(self,offset)
            self:syncRows()
        end
    end
    function body:paintContent()
        self:syncRows()
        local c=Theme.current().colors
        for _,r in ipairs(self.lines) do
            if Controls.rowVisible(self,r.top or r.y,r.height or w.fh) then label(self,r.text,4,r.y,c[r.color]) end
        end
    end
    function body:note(s,width,color)
        for _,v in ipairs(Text.wrapTextLines(UIFont.Small,s,width or self.inner-8,32)) do
            self.lines[#self.lines+1]={text=v,y=self.cursor,color=color or "fgSecondary"}
            self.cursor=self.cursor+w.fh
        end
        self.cursor=self.cursor+6
    end
    function body:action(title,fn,role)
        local b=button(self,w,0,self.cursor,self.inner,title,fn,role)
        self.rows[#self.rows+1]=b
        self.cursor=self.cursor+w.bh+6
        return b
    end
    function body:setting(fn)
        local b=self:action("",fn,"flat")
        b._cmlSetting=true
        return b
    end
    function body:toggle(title,field,group,source,bucket,targetField)
        local y,first=self.cursor,#self.lines+1
        self:note(title,self.inner-80,"fgPrimary")
        local b=Controls.newToggle(self.inner-60,y,58,w.bh,false,w,function(owner,ctl,value)
            local target=source and owner.draft.sourceProfiles[source] or bucket and owner.draft[bucket] or group and owner.draft.haloCategories or owner.draft
            target[targetField or (source and "followMapColor" or field)]=value
            owner:refresh(false)
        end)
        self:addChild(b)
        self.rows[#self.rows+1]=b
        w.toggles[field]={control=b,group=group,source=source,bucket=bucket,targetField=targetField}
        self.cursor=math.max(self.cursor,y+w.bh+6)
        local rowHeight=self.cursor-y-6
        if rowHeight<=self.height-self.scrollStep then
            b.rowHeight=rowHeight
            for i=first,#self.lines do self.lines[i].top,self.lines[i].height=y,rowHeight end
        end
    end
    return body
end
local function colorPicker(w,body,source,field)
    local bh=w.bh
    local paletteH,scrollStep=Picker.paletteHeight(bh,body)
    body.scrollStep=scrollStep
    local hueY=bh+paletteH+6
    local alphaY=hueY+bh+3
    local chipsY=(source and hueY or alphaY)+bh+3
    local picker=ISPanel:new(0,body.cursor,body.inner,chipsY+2*bh+4)
    picker.pickerViewport=body
    picker:initialise()
    Fonts.attach(picker)
    body:addChild(picker)
    body.cursor=body.cursor+picker.height+8
    Picker.init(picker)
    function picker:reset()
        local rgb=Theme.data.color(source and w.draft.sourceProfiles[source][field] or w.displayAccent)
        if not source then rgb.a=w.displayOpacity end
        self.model=Style.new({rgb})
        self.hue,self.sat,self.bright=Style.hsb(rgb)
    end
    function picker:flush() return true end
    function picker:changed(finish)
        local value=self.model:current()
        local hex=Style.hex(value)
        if source then
            local profile=w.draft.sourceProfiles[source]
            if profile[field]~=hex then
                profile[field]=hex
                if field=="textColor" then profile.followMapColor=false end
                w:refresh(false,finish==true)
            elseif finish then
                flushMapPreview(w,true)
            end
        else
            local colorChanged=hex~=w.displayAccent:upper()
            local alphaChanged=value.a~=w.displayOpacity
            if colorChanged then w.draft.accent=hex end
            if alphaChanged then w.draft.panelOpacity=value.a end
            if colorChanged or alphaChanged then w:refresh(false,finish==true)
            elseif finish then flushMapPreview(w,true) end
        end
        if finish then
            self.model=Style.new({value})
            w.lastInk={source=source,field=field,hex=hex}
        end
    end
    function picker:action(action,key)
        if action=="Palette" then
            local c=Style.parseRGB(key)
            self.model:commit(c)
            self.hue,self.sat,self.bright=Style.hsb(c)
            self:changed(true)
        elseif action=="Hex" and not w.colorPopup then
            local map=w.mapUI
            local mask=ISPanel:new(0,0,map.width,map.height)
            mask:initialise();mask.background=false
            function mask:onMouseDown() return true end
            mask.onMouseWheel,mask.onMouseUp=mask.onMouseDown,mask.onMouseDown
            map:addChild(mask)
            w.colorPopup=Palette.open(map,{color=self.model:current(),title=source and w.colorTitle or w.accentText,
                alpha=not source,deferRecent=true,
                onApply=function(c)
                    if source then c.a=nil end
                    self.model:commit(c)
                    self.hue,self.sat,self.bright=Style.hsb(c)
                    self:changed(true)
                end,
                onInherit=source and field=="textColor" and function()
                    w.draft.sourceProfiles[source].followMapColor=true
                    w:refresh(false)
                end or nil,
                onClose=function()
                    mask:setVisible(false);map:removeChild(mask);w.colorPopup=nil
                end})
        end
    end
    function picker:prerender()
        self.zones={}
        local c=Theme.current().colors
        local x=w.opacityX
        local ink=source and self.model:current() or c.accent
        local title=source and w.colorTitle or w.accentText
        if Controls.rowVisible(body,self.y,bh) then
            label(self,title,4,1,c.fgPrimary)
            self:drawRect(self.width-54,2,50,bh-8,1,ink.r,ink.g,ink.b)
        end
        Picker.palette(self,6,bh,self.width-12,paletteH)
        Picker.slider(self,6,hueY,self.width-12,bh,"hue",self.hue)
        if not source and Controls.rowVisible(body,self.y+alphaY,bh) then
            label(self,w.opacityText,4,alphaY+3,c.fgPrimary)
            Picker.slider(self,x,alphaY,self.width-x-6,bh,"a",w.displayOpacity)
        end
        if Controls.rowVisible(body,self.y,bh) then Picker.zone(self,0,0,self.width,bh,"Hex") end
        for i,kind in ipairs({"common","recent"}) do
            local y=chipsY+(i-1)*bh
            if Controls.rowVisible(body,self.y+y,bh) then
                Palette.row(self,5,y,self.width-10,bh,kind,self.model:current())
            end
        end
    end
    function picker:onMouseDown(x,y) return Picker.down(self,x,y) end
    function picker:onMouseMove()
        if self.gesture then Picker.move(self,self:getMouseX(),self:getMouseY()) end
        return true
    end
    picker.onMouseMoveOutside=picker.onMouseMove
    function picker:onMouseUp() Picker.release(self);return true end
    picker.onMouseUpOutside=picker.onMouseUp
    body.beforeScroll=function() Picker.release(picker) end
    if source then w.labelPicker=picker else w.picker=picker end
end
local function replacePage(w,index)
    local prior=w.pages[index]
    local scroll=prior and prior.getYScroll and prior:getYScroll() or 0
    if prior then
        prior:setVisible(false)
        if w.removeChild then w:removeChild(prior) end
    end
    local body=newPage(w)
    body:setVisible(w.tab==index)
    w.pages[index]=body
    return body,scroll
end
local function finishPage(body,scroll)
    body:contentHeight(body.cursor+8)
    if body.setYScroll then body:setYScroll(math.min(0,math.max(scroll,body.height-body.cursor-8))) end
end
local function labelPage(w)
    local body,scroll=replacePage(w,LABELS)
    w.toggles.showBilingualSubtitle,w.toggles.matchPerspective=nil,nil
    w.toggles.vanillaFollow,w.toggles.modFollow,w.toggles.splitModAndVanilla=nil,nil,nil
    for _,meta in ipairs(Options.CATEGORY_ORDER) do
        w.toggles["perspective_"..meta.key],w.toggles[meta.key]=nil,nil
    end
    body:action(tr("EditMapStyle"),function(owner)
        owner:switch(FONTS)
        local target=owner.pages[FONTS]
        if target.setYScroll then target:setYScroll(math.max(-target.styleY,target.height-target.cursor-8)) end
    end)
    local d=w.draft
    if d.bigLabelStyle~="vanilla_print" then
        body:note(tr("CategoryHelp"))
        for _,meta in ipairs(Options.CATEGORY_ORDER) do body:toggle(uiText(meta.uiKey),meta.key,true) end
        if allowsEnglishSubtitle() then body:toggle(uiText("UI_CML_BilingualSubtitle_Text"),"showBilingualSubtitle") end
        body:toggle(tr("Perspective"),"matchPerspective")
        body:note(tr("PerspectiveHelp"),nil,"fgMuted")
        if d.matchPerspective then
            for _,meta in ipairs(Options.CATEGORY_ORDER) do
                body:toggle(uiText(meta.uiKey),"perspective_"..meta.key,false,nil,"matchPerspectiveCategories",meta.key)
            end
        end
        body:toggle(tr("Split"),"splitModAndVanilla")
        body:toggle((d.splitModAndVanilla and tr("Vanilla") or tr("Labels")).."  /  "..tr("FollowColor"),"vanillaFollow",false,"vanilla")
        if d.splitModAndVanilla then body:toggle(tr("Mod").."  /  "..tr("FollowColor"),"modFollow",false,"mod") end
        body:note(tr("Rotation"),nil,"fgMuted")
    else
        body:note(tr("MapUnmanaged"))
    end
    finishPage(body,scroll)
end
local function fontPage(w)
    local body,scroll=replacePage(w,FONTS)
    local d=w.draft
    w.fontButtons,w.fontOpeners,w.styleButtons={},{},{}
    w.toggles.modernNotes,w.toggles.modernPackText,w.toggles.mapShadow=nil,nil,nil
    w.labelPicker=nil
    w.colorButtons,w.thicknessButtons={},{}
    local keys={"unifiedFont"}
    for _,key in ipairs(Theme.data.fontSources) do keys[#keys+1]=key end
    local sample=tr("FontSample")
    for _,key in ipairs(keys) do
        local source=key
        local captionId=d[source]
        local name=Presets.fontLabel(captionId)
        if captionId=="follow" then name=tr("FontFollowing",Presets.fontLabel(d.unifiedFont)) end
        if not activeSource(d,source) then name=tr("FontInactive",name) end
        local opener=body:setting(function(owner)
            local isOpen=owner.fontSource==source
            if not isOpen and not owner.fontWarmup then
                owner.fontWarmup=true
                Presets.startFontWarmup(owner)
            end
            owner.fontSource=not isOpen and source or nil
            owner.fontClosePending=nil
            owner.activeColor=nil
            owner:refresh(false)
        end)
        caption(opener,tr(fontTitles[source],name))
        w.fontOpeners[source]=opener
        if source==w.fontSource then
            local choices={}
            w.fontButtons[source]=choices
            body.fontGroupStart=opener.y
            for _,id in ipairs(Presets.fontRows(source~="unifiedFont")) do
                local fontId=id
                local row=body:action("",function(owner)
                    owner.draft[source]=fontId
                    owner.fontSource=nil
                    owner:refresh(false)
                end,id==captionId and "selected" or "flat")
                choices[#choices+1]=row
                row._cmlFontId=id
                local render=row.prerender
                function row:prerender()
                    render(self)
                    local color=Theme.current().colors.fgPrimary
                    local resolved=fontId=="follow" and d.unifiedFont or fontId
                    local title=Presets.fontLabel(fontId)
                    local left=10
                    local nameWidth=math.floor(self.width*.43)
                    local y=math.floor((self.height-w.fh)/2)+2
                    label(self,Text.truncateText(UIFont.Small,title,nameWidth-left-7),left,y,color)
                    local fit=self.width-nameWidth-12
                    local drawn,reason=Presets.drawFontSample(self,resolved,sample,nameWidth,y,color,UIFont.Small,fit)
                    if not drawn then
                        local msg=tr("FontState_"..(reason or "unavailable"))
                        label(self,Text.truncateText(UIFont.Small,msg,fit),nameWidth,y,Theme.current().colors.fgSecondary)
                    end
                end
                row:setTooltip(Presets.fontLabel(id))
            end
            body.fontGroupEnd=body.cursor-6
            -- B42 reports clicks outside this instance even when another child receives them.
            function opener:onMouseUpOutside(x,y)
                local py=y+self.y
                if x<0 or x>=self.width or py<body.fontGroupStart or py>=body.fontGroupEnd
                    or not Controls.rowVisible(body,py,1) then
                    w.fontClosePending=source
                end
            end
        end
    end
    w.uiFontBtn,w.mapFontBtn,w.canvasFontBtn=w.fontOpeners.uiFont,w.fontOpeners.mapFont,w.fontOpeners.canvasFont
    body:toggle(tr("ModernNotes"),"modernNotes")
    body:toggle(tr("ModernPackText"),"modernPackText")
    body:note(tr("FontHelp"))
    body.styleY=body.cursor
    body:note(tr("MapStyle"),nil,"fgPrimary")
    for _,id in ipairs(styleIds) do
        local chosen=id
        w.styleButtons[id]=body:action(uiText("UI_CML_BigLabel_"..id),function(owner)
            release(owner)
            owner.fontSource=nil
            owner.draft.bigLabelStyle=chosen
            owner:refresh(false)
        end,id==w.previewStyle.id and "selected" or "flat")
    end
    if d.bigLabelStyle=="vanilla_print" then
        body:note(tr("MapUnmanaged"))
    else
        local outlined=w.previewStyle.id=="modern_halo"
        if outlined then
            body:toggle(tr("MapShadow"),"mapShadow")
            body:note(tr("Thickness"),nil,"fgPrimary")
            local ids={"none","thin","standard","bold"}
            local cols=w.wide and 4 or 1
            for _,id in ipairs(ids) do
                local need=Text.calcButtonWidth(tr(id))
                if need>(body.inner-18)/4 then cols=math.min(cols,2) end
                if need>(body.inner-6)/2 then cols=1 end
            end
            local bw=math.floor((body.inner+6)/cols)-6
            for i,id in ipairs(ids) do
                local choice=id
                w.thicknessButtons[id]=button(body,w,((i-1)%cols)*(bw+6),body.cursor,bw,tr(id),function(owner)
                    owner.draft.haloThicknessPreset=choice
                    owner:refresh(false)
                end)
                body.rows[#body.rows+1]=w.thicknessButtons[id]
                if i%cols==0 then body.cursor=body.cursor+w.bh+6 end
            end
        end
        local function track(source,title)
            body:note(title,nil,"fgPrimary")
            local pair=outlined and w.wide and math.max(Text.calcButtonWidth(tr("TextColor")),Text.calcButtonWidth(tr("HaloColor")))+32<=(body.inner-6)/2
            local width=pair and math.floor((body.inner-6)/2) or body.inner
            for i,kind in ipairs(outlined and {"Text","Halo"} or {"Text"}) do
                local key=source..kind
                local field=kind=="Text" and "textColor" or "haloColor"
                local name=tr(kind.."Color")
                local btn=button(body,w,pair and (i-1)*(width+6) or 0,body.cursor,width,name,function(owner)
                    release(owner)
                    if owner.activeColor==key then owner.activeColor=nil else owner.activeColor=key end
                    owner:refresh(false)
                end)
                btn.field,btn.source,btn.name=field,source,name
                local pre=btn.prerender
                function btn:prerender()
                    pre(self)
                    local color=self.swatch
                    self:drawRect(7,7,16,self.height-14,1,color.r,color.g,color.b)
                    self:drawRectBorder(7,7,16,self.height-14,.6,.5,.5,.5)
                end
                w.colorButtons[key]=btn
                body.rows[#body.rows+1]=btn
                if not pair or i==2 then body.cursor=body.cursor+w.bh+6 end
            end
            if w.colorButtons[w.activeColor] and (w.activeColor==source.."Text" or w.activeColor==source.."Halo") then
                colorPicker(w,body,source,w.colorButtons[w.activeColor].field)
                w.labelPicker:reset()
            end
        end
        track("vanilla",d.splitModAndVanilla and tr("Vanilla") or tr("Labels"))
        if d.splitModAndVanilla then track("mod",tr("Mod")) end
    end
    finishPage(body,w.labelPicker and -w.labelPicker.y or scroll)
end
local function pages(w)
    local surface,share=newPage(w),newPage(w)
    w.pages={[SURFACE]=surface,[SHARE]=share}
    w.themeButton=Presets.new(surface,0,surface.cursor,surface.inner,w.bh,w,function(owner,choice)
        local d=owner.draft
        local old=Choices.current(d.basePreset,d.community,owner.choices)
        if Choices.same(old,choice) then return end
        -- Keep edits to each surface while browsing this open studio.
        owner.surfaces[Choices.key(old)]=d
        local prior=owner.surfaces[Choices.key(choice)]
        local dto=Choices.applyDefaults(choice,Choices.dto(choice))
        if prior then
            for _,key in ipairs({"accent","panelOpacity","useNinePatch","useBgTexture","customFrame",
                "frameFillColor","frameBorderColor","density","sourceProfiles","fontProfile","radiusPanel"}) do
                dto[key]=prior[key]
            end
        end
        owner.draft=complete(dto,d)
        owner:refresh(true)
    end)
    w.choices=w.themeButton._cmlRows
    surface.rows[#surface.rows+1]=w.themeButton
    surface.cursor=surface.cursor+w.bh+8
    colorPicker(w,surface)
    surface.beforeScroll=function() release(w) end
    surface:toggle(tr("Frame"),"useNinePatch")
    surface:toggle(tr("Texture"),"useBgTexture")
    w.densityBtn=surface:setting(function(owner)
        owner.draft.density=advance({"compact","standard","comfortable"},owner.draft.density)
        owner:refresh(false)
    end)
    share.cursor=share.cursor+w.fh+10
    local paint=share.paintContent
    function share:paintContent()
        paint(self)
        local c=Theme.current().colors
        local ink=w.bad and c.danger or c.fgSecondary
        local msg=w.noticeKey and tr(w.noticeKey) or w.unavailableText or tr("Preview")
        if Controls.rowVisible(self,1,w.fh+6) then
            self:drawRect(0,1,self.inner,w.fh+6,.14,ink.r,ink.g,ink.b)
            label(self,Text.truncateText(UIFont.Small,msg,self.inner-14),7,4,ink)
        end
    end
    share:note(tr("SlotHelp"))
    w.slotBtn=share:action("",function(owner)
        owner.slot=owner.slot%4+1
        owner:refresh(false)
    end,"selected")
    w.saveBtn=share:action(tr("Save"),function(owner) owner:saveSlot() end)
    w.loadBtn=share:action(tr("Load"),function(owner) owner:loadSlot() end)
    share:note(tr("ShareHelp"))
    w.copyBtn=share:action(tr("Copy"),function(owner) owner:copyCode() end)
    w.importBtn=share:action(tr("Import"),function(owner) owner:importCode() end)
    for _,p in ipairs({surface,share}) do p:contentHeight(p.cursor+8) end
end
local lastWidth,lastHeight
local layout
local function setBounds(w,x,y,width,height)
    if w.setX then w:setX(x) else w.x=x end
    if w.setY then w:setY(y) else w.y=y end
    if width then
        if w.setWidth then w:setWidth(width) else w.width=width end
        if w.setHeight then w:setHeight(height) else w.height=height end
    end
end
local function bound(v,lo,hi)
    return math.min(hi,math.max(lo,math.floor(v)))
end
-- The native paused message is drawn above every ISUI window. Keep the
-- initial tabs and resize target clear when the viewport has enough room.
local function studioBounds(ui,fh,bh,height)
    local minimum=math.max(420,bh*8+136)
    local _,bottom=Text.pauseBand(ui,fh)
    local top=bottom and ui.height-bottom-8>=minimum and bottom or 8
    return top,bound(height,minimum,ui.height-top-8)
end
local function endDrag(w,cancel)
    local drag=w.windowDrag
    if not drag then return false end
    w.windowDrag=nil
    if w.setCapture then w:setCapture(false) end
    if cancel then
        setBounds(w,drag.left,drag.top)
    elseif drag.resize and (drag.width~=w.width or drag.height~=w.height) then
        lastWidth,lastHeight=drag.width,drag.height
        w:resizeStudio(drag.width,drag.height)
    end
    return true
end
local function build()
    local Panel=ISPanel:derive("CMLThemeStudioPanel")
    function Panel:notice(key,bad)
        self.noticeKey,self.bad=key,bad
        self.discardSnapshot=nil
        self.pending=nil
        if bad and key~="Overwrite" and key~="ChangedSlot" and key~="ReplaceDraft" and self.tab==SHARE and self.pages[SHARE].setYScroll then
            self.pages[SHARE]:setYScroll(0)
        end
        caption(self.saveBtn,tr("Save"))
        Controls.paint(self.saveBtn,"flat")
        caption(self.importBtn,tr("Import"))
        caption(self.loadBtn,tr("Load"))
        Controls.paint(self.importBtn,"flat")
        Controls.paint(self.loadBtn,"flat")
    end
    function Panel:refresh(reset,forceMap)
        local d=self.draft
        self:notice(nil)
        if reset then self.fontSource,self.fontClosePending=nil,nil end
        if reset or (d.bigLabelStyle=="modern_clean" and self.activeColor and self.activeColor:sub(-4)=="Halo") or d.bigLabelStyle=="vanilla_print" or (not d.splitModAndVanilla and self.activeColor and self.activeColor:sub(1,3)=="mod") then
            self.activeColor=nil
        end
        local pref=preference(d)
        Theme.preview(pref)
        if Theme.setStudioMapPreview then Theme.setStudioMapPreview(pref) end
        local dragging=(self.picker and self.picker.gesture~=nil) or (self.labelPicker and self.labelPicker.gesture~=nil)
        flushMapPreview(self,forceMap==true or (forceMap==nil and not dragging))
        local visual=Theme.current()
        self.displayAccent,self.displayOpacity=visual.colors.accent.hex,visual.panelOpacity
        self.dirty=self.wasClassic or Store.encodeTheme(d)~=self.applied
        Controls.paint(self.applyBtn,self.dirty and "primary" or "flat")
        self.previewStyle=Theme.resolveBigLabelStyle(pref)
        self.sampleFont=Theme.resolveFont(pref,"mapFont")
        self.sampleColors={}
        for _,id in ipairs({"vanilla","mod"}) do
            local ink,halo,ratio=Renderer.resolveStyle(self.previewStyle,id,self.nativeInk,false)
            self.sampleColors[id]={ink=ink,halo=halo,ratio=ratio}
        end
        local choice=Choices.current(d.basePreset,d.community,self.choices)
        Presets.select(self.themeButton,choice)
        local key=Choices.key(choice)
        self.unavailableText=choice.unavailable and (uiText("UI_CML_Theme_Missing").."  "..Choices.label(choice)) or nil
        if self.wide and self.previewPreset~=key then
            self.previewPreset=key
            self.previewTitle=Text.truncateText(UIFont.Small,Choices.label(choice),self.width-self.contentWidth-100)
        end
        local labelLayout=table.concat({tostring(d.bigLabelStyle),tostring(d.splitModAndVanilla),tostring(d.matchPerspective)},"|")
        if self.labelLayout~=labelLayout then
            self.labelLayout=labelLayout
            labelPage(self)
        end
        local fontLayout={labelLayout,tostring(self.activeColor),tostring(self.fontSource),d.unifiedFont,
            tostring(d.modernNotes),tostring(d.modernPackText)}
        for _,source in ipairs(Theme.data.fontSources) do fontLayout[#fontLayout+1]=d[source] end
        fontLayout=table.concat(fontLayout,"|")
        if self.fontLayout~=fontLayout then
            self.fontLayout=fontLayout
            fontPage(self)
        end
        for key,b in pairs(self.colorButtons) do
            local hex=d.sourceProfiles[b.source][b.field]
            b.swatch=Theme.data.color(hex)
            b:setTitle(Text.truncateText(UIFont.Small,b.name,b.width-54))
            b:setTooltip(b.name.."  "..hex)
            Controls.paint(b,self.activeColor==key and "selected" or "flat")
            if self.activeColor==key then
                self.colorTitle=Text.truncateText(UIFont.Small,b.name.."  "..hex,self.labelPicker.width-66)
            end
        end
        for key,b in pairs(self.thicknessButtons) do Controls.paint(b,key==d.haloThicknessPreset and "primary" or "flat") end
        self.warnings=Store.contrastWarnings(d) or {}
        local messages=self.unavailableText and {self.unavailableText} or {}
        for _,k in ipairs(self.warnings) do messages[#messages+1]=uiText(k) end
        self.warningText=table.concat(messages,"  ")
        for key,item in pairs(self.toggles) do
            local data=item.source and d.sourceProfiles[item.source] or item.bucket and d[item.bucket] or item.group and d.haloCategories or d
            local selected=data[item.targetField or (item.source and "followMapColor" or key)]
            if item.control:isSelected()~=selected then item.control:setSelected(selected) end
        end
        if reset then self.picker:reset() end
        local color=tr("Accent",self.displayAccent)
        self.accentText=Text.truncateText(UIFont.Small,color,self.picker.width-66)
        self.opacityText=Text.truncateText(UIFont.Small,tr("Opacity",tostring(math.floor(self.displayOpacity*100+.5)).."%"),self.opacityX-10)
        caption(self.densityBtn,tr("Density",uiText("UI_CML_Density_"..d.density)))
        caption(self.slotBtn,tr("Slot",tostring(self.slot)))
    end
    function Panel:closeFontList()
        if not self.fontSource then return false end
        self.fontSource,self.fontClosePending=nil,nil
        self:refresh(false)
        return true
    end
    function Panel:switch(index)
        release(self)
        if index~=FONTS then self:closeFontList() end
        self.tab=index
        self:notice(nil)
        for i,body in ipairs(self.pages) do
            body:setVisible(i==index)
            Controls.paint(self.tabs[i],i==index and "selected" or "light")
        end
    end
    function Panel:saveSlot()
        local id="personal_"..self.slot
        local exists=Store.snapshotTheme(id)
        if exists==nil then return self:notice("Failed",true) end
        local raw=Store.encodeTheme(self.draft)
        if not raw then return self:notice("Failed",true) end
        if exists and (not self.pending or self.pending.id~=id or self.pending.draft~=raw or self.pending.previous~=exists) then
            self:notice(self.pending and "ChangedSlot" or "Overwrite",true)
            self.pending={id=id,draft=raw,previous=exists}
            caption(self.saveBtn,tr("Confirm",tostring(self.slot)))
            Controls.paint(self.saveBtn,"danger")
            return
        end
        if self.pending and self.pending.previous~=exists then return self:notice("ChangedSlot",true) end
        local ok,err=Store.saveTheme(id,self.draft,exists)
        if err=="slot changed" then return self:notice("ChangedSlot",true) end
        self:notice(ok and "Saved" or "Failed",not ok)
    end
    -- Confirm both ends of the replacement. A different clipboard, slot
    -- version or local draft invalidates an earlier confirmation.
    function Panel:replaceDraft(dto,action,source)
        local next=complete(dto,self.draft)
        local raw=Store.encodeTheme(self.draft)
        local incoming=Store.encodeTheme(next)
        if not raw or not incoming then return self:notice("Failed",true) end
        local p=self.pending
        if (self.wasClassic or raw~=self.applied) and raw~=incoming
            and not (p and p.action==action and p.source==source and p.draft==raw and p.incoming==incoming) then
            self:notice("ReplaceDraft",true)
            self.pending={action=action,source=source,draft=raw,incoming=incoming}
            local b=action=="load" and self.loadBtn or self.importBtn
            caption(b,tr("ConfirmDraft"))
            Controls.paint(b,"danger")
            return
        end
        self.draft=next
        self:refresh(true)
        -- The narrow preview has no title. Keep the fallback warning visible
        -- instead of masking it with a generic successful import message.
        if not self.unavailableText then self:notice("Loaded") end
    end
    function Panel:loadSlot()
        local id="personal_"..self.slot
        local dto,err,generation=Store.loadTheme(id)
        if not dto then return self:notice("NoSlot",true) end
        self:replaceDraft(dto,"load",id.."|"..tostring(generation))
    end
    function Panel:copyCode()
        local raw=Store.encodeTheme(self.draft)
        local ok,result=pcall(function() return raw and Clipboard.setClipboard(raw) end)
        local copied=raw and ok and result~=false
        self:notice(copied and "Copied" or "Failed",not copied)
    end
    function Panel:importCode()
        local ok,raw=pcall(function() return Clipboard.getClipboard() end)
        if ok and type(raw)=="string" and #raw>8192 then return self:notice("TooLong",true) end
        local dto=ok and Store.decodeTheme(raw)
        if not dto then return self:notice("Invalid",true) end
        self:replaceDraft(dto,"import",raw)
    end
    function Panel:close()
        if self.mapUI._cmlThemeGuide~=self then return end
        endDrag(self,true)
        release(self)
        Frame.remember(self)
        Frame.dispose(self)
        Theme.preview(nil)
        if Theme.clearStudioMapPreview then Theme.clearStudioMapPreview() end
        self._studioPreviewPending=false
        flushMapPreview(self,true)
        self:setVisible(false)
        self.mapUI:removeChild(self)
        self.mapUI._cmlThemeGuide=nil
    end
    function Panel:escapeStudio(closeAll)
        if self.colorPopup then self.colorPopup:closePanel();return end
        if endDrag(self,true) or self:closeFontList() or Presets.close(self.themeButton) then return end
        if self.pending then self:notice(nil);return end
        if self.picker.gesture or (self.labelPicker and self.labelPicker.gesture) then release(self);return end
        -- A draft that cannot be serialized must still be dismissible.
        local snapshot=Store.encodeTheme(self.draft) or false
        if snapshot~=self.initialDraft and snapshot~=self.discardSnapshot then
            self:notice("Discard",true)
            self.discardSnapshot=snapshot
            return
        end
        self:close()
        if closeAll then return end
        local g=self.guide
        self.mapUI:addChild(g)
        self.mapUI._cmlThemeGuide=g
        g:setVisible(true)
        g:choose(g.selected)
        g:bringToTop()
    end
    function Panel:applyChoice()
        release(self)
        local nextPrefs=preference(self.draft)
        if not allowsEnglishSubtitle() then
            nextPrefs.showBilingualSubtitle=Theme.getPreferences().showBilingualSubtitle
            nextPrefs.custom=Theme.copy(self.draft)
            nextPrefs.custom.showBilingualSubtitle=nextPrefs.showBilingualSubtitle
        end
        if self.guide.readFailed or not Options.applyPreferences(nextPrefs) then
            local pref=preference(self.draft)
            Theme.preview(pref)
            if Theme.setStudioMapPreview then Theme.setStudioMapPreview(pref) end
            flushMapPreview(self,true)
            self:notice("Failed",true)
            return false
        end
        local ink=self.lastInk
        if ink and ink.hex==(ink.source and self.draft.sourceProfiles[ink.source][ink.field] or self.displayAccent) then
            Palette.remember(Style.parseRGB(ink.hex))
        end
        self:close()
        return true
    end
    function Panel:resizeStudio(width,height,force)
        local ui=self.mapUI
        width=bound(width,560,ui.width-16)
        local top
        top,height=studioBounds(ui,self.fh,self.bh,height)
        local x=bound(self.x,8,ui.width-width-8)
        local y=bound(self.y,top,ui.height-height-8)
        self.screenW,self.screenH=ui.width,ui.height
        if not force and width==self.width and height==self.height then setBounds(self,x,y);return end
        release(self)
        local scroll={}
        for i,p in ipairs(self.pages) do scroll[i]=p.getYScroll and p:getYScroll() or 0 end
        local pending,msg,bad,discard=self.pending,self.noticeKey,self.bad,self.discardSnapshot
        if self.clearChildren then self:clearChildren() else self.children={} end
        setBounds(self,x,y,width,height)
        layout(self)
        for i,p in ipairs(self.pages) do
            if p.setYScroll then p:setYScroll(math.min(0,math.max(scroll[i],p.height-p.cursor-8))) end
        end
        if msg then self:notice(msg,bad) end
        -- A layout-only rebuild must not consume the first close request.
        -- escapeStudio still compares the current draft with this snapshot.
        if msg=="Discard" then self.discardSnapshot=discard end
        if pending then
            self.pending=pending
            local b=pending.action=="load" and self.loadBtn or pending.action=="import" and self.importBtn or self.saveBtn
            caption(b,pending.id and tr("Confirm",tostring(self.slot)) or tr("ConfirmDraft"))
            Controls.paint(b,"danger")
        end
    end
    function Panel:onMouseWheel(delta)
        if self.windowDrag then return true end
        return self.pages[self.tab]:onMouseWheel(delta)
    end
    function Panel:onMouseDown(x,y)
        local resize=x>=self.width-26 and y>=self.height-26
        if not resize and (y>=self.headerH or x>=self.closeBtn.x) then return true end
        if self.picker.gesture or self.labelPicker and self.labelPicker.gesture then return true end
        if self:closeFontList() or Presets.close(self.themeButton) then return true end
        self.windowDrag={resize=resize,left=self.x,top=self.y,x=x,y=y,width=self.width,height=self.height}
        if self.setCapture then self:setCapture(true) end
        return true
    end
    function Panel:onMouseMove()
        local d=self.windowDrag
        if not d then return true end
        local dx,dy=self:getMouseX()-d.x,self:getMouseY()-d.y
        if d.resize then
            d.width=bound(self.width+dx,560,self.mapUI.width-self.x-8)
            d.height=bound(self.height+dy,math.max(420,self.bh*8+136),self.mapUI.height-self.y-8)
        else
            setBounds(self,bound(self.x+dx,8,self.mapUI.width-self.width-8),
                bound(self.y+dy,8,self.mapUI.height-self.height-8))
        end
        return true
    end
    Panel.onMouseMoveOutside=Panel.onMouseMove
    function Panel:onMouseUp() endDrag(self,false);return true end
    Panel.onMouseUpOutside=Panel.onMouseUp
    function Panel:onRightMouseDown() endDrag(self,true);return true end
    function Panel:onRightMouseUp() return true end
    function Panel:sampleLabel(x,y,width,height,source)
        local style=self.previewStyle
        local modern=style.id~="vanilla_print" and self.draft.haloCategories.Town
        local track=self.sampleColors[source]
        local ink,halo,ratio=track.ink,track.halo,track.ratio
        local fontId=modern and self.sampleFont or "native"
        local paintStyle=modern and style or Theme.data.bigLabelStyles.vanilla_print
        if not modern then ink,ratio=self.nativeInk,0 end
        local sub=modern and style.showBilingualSubtitle and self.wide and self.samples[source][2] and allowsEnglishSubtitle()
        local mainH=math.max(6,math.min(self.wide and 28 or 20,(height-8)/(sub and 1.75 or 1)))
        local function draw(text,top,h,isSub)
            local font=isSub and UIFont.Small or UIFont.Medium
            local measured,_,issue=Renderer.measureSample(self,text,font,1,fontId)
            local scale=math.min(h/Text.getFontHeight(font),(width-12)/math.max(1,measured))
            local left=x+(width-measured*scale)/2
            local _,drawIssue
            if self.drawTextZoomed then
                _,drawIssue=Renderer.drawSample(self,text,font,left,top,scale,ink,halo,mainH*ratio,isSub,
                    {style=paintStyle,fontId=issue and "native" or fontId})
            else
                label(self,Text.truncateText(UIFont.Small,text,width-12),x+6,top,ink)
                if fontId~="native" then drawIssue="unavailable" end
            end
            local reason=issue or drawIssue
            if reason and not self.sampleWarning then self.sampleWarning=tr("FontFallback",tr("FontState_"..reason)) end
        end
        if not modern and not self.sampleWarning then self.sampleWarning=tr("SampleUnmanaged") end
        local top=y+(height-mainH*(sub and 1.7 or 1))/2
        draw(self.samples[source][1],top,mainH,false)
        if sub then draw(self.samples[source][2],top+mainH+1,mainH*.66,true) end
    end
    function Panel:previewCard()
        self.sampleWarning=nil
        local c=Theme.current().colors
        local wide=self.wide
        local x=wide and self.contentWidth+26 or 16
        local y=self.previewY
        local width=self.width-16-x
        local row=wide and self.bh+12 or 56
        local left=wide and width or math.floor(width*.45)
        local frameH=wide and row+self.fh+20 or row
        Assets.drawPanel(self,x,y,left,frameH,{border=true})
        local badge=math.min(28,self.fh)
        if not Assets.drawBadge(self,x+10,y+8,badge,badge) then
            self:drawRect(x+10,y+8,badge,badge,1,c.accent.r,c.accent.g,c.accent.b)
        end
        if wide then
            label(self,self.previewTitle,x+20+badge,y+8,c.fgPrimary)
        else
            self:drawRect(x+10,y+36,badge,8,1,c.accent.r,c.accent.g,c.accent.b)
        end
        local bx=wide and x+10 or x+badge+18
        local by=y+frameH-(row+self.bh)/2
        local room=x+left-bx-68
        local count=room>=self.sampleButtonWidth*2+6 and 2 or 1
        local bw=math.floor((room-6*(count-1))/count)
        for i=1,count do
            local name=self.exampleActions[i]
            local bg=i==1 and c.primaryBtnBg or c.content4
            local fg=i==1 and c.primaryBtnFg or c.fgPrimary
            Assets.drawNinePatch(self,"media/ui/cml/widgets/btn_round_b42_9patch.png",bx,by,bw,self.bh,bg,{fallbackColor=bg})
            local text=Text.truncateText(UIFont.Small,name,bw-10)
            label(self,text,bx+(bw-Text.measureTextWidth(UIFont.Small,text))/2,by+(self.bh-self.fh)/2+2,fg)
            bx=bx+bw+6
        end
        Assets.drawToggle(self,x+left-58,by,50,self.bh,true)
        if wide then y=y+frameH+10 else x=x+left+6;width=width-left-6 end
        local h=wide and math.min(196,self.footer-y-self.fh*2-15) or 56
        self:drawRect(x,y,width,h,1,159/255,166/255,148/255)
        for i,source in ipairs({"vanilla","mod"}) do
            local xx=wide and x or x+(i-1)*width/2
            local yy=wide and y+(i-1)*h/2 or y
            if wide then
                label(self,Text.truncateText(UIFont.Small,self.sourceNames[i],width-18),xx+9,yy+2,self.nativeInk)
                self:sampleLabel(xx,yy+self.fh,width,h/2-self.fh,source)
            else self:sampleLabel(xx,yy,width/2,h,source) end
        end
        self.warningY=y+h+5
    end
    function Panel:prerender()
        if self._studioPreviewPending then flushMapPreview(self,false) end
        if self.fontClosePending==self.fontSource and self.fontSource then self:closeFontList() end
        if self.tab==FONTS and self.fontSource then Presets.tickFontWarmup(self) end
        local revision=Fonts.revision()
        if self.fontRevision~=revision and not self.windowDrag and not self.picker.gesture
            and not (self.labelPicker and self.labelPicker.gesture) then
            self.fontRevision=revision
            self.fh=Text.getFontHeight(UIFont.Small)+4
            self.mh=Text.getFontHeight(UIFont.Medium)+4
            self.bh=math.max(Theme.density().controlHeight,self.fh+8)
            self:resizeStudio(self.width,self.height,true)
        end
        if self.mapUI.width~=self.screenW or self.mapUI.height~=self.screenH then
            endDrag(self,true)
            self:resizeStudio(self.width,self.height)
        end
        Assets.drawPanel(self,0,0,self.width,self.height,{shadow=true,border=true})
        local c=Theme.current().colors
        label(self,self.heading,16,(self.headerH-self.mh)/2,c.fgPrimary,UIFont.Medium)
        if self.dirty then
            local amber=self.amber
            local x=self.closeBtn.x-self.badgeW-8
            Assets.drawNinePatch(self,"media/ui/cml/widgets/pill_track_b42_9patch.png",x,6,self.badgeW,self.headerH-12,amber,{fallbackColor=amber})
            label(self,self.badgeText,x+9,(self.headerH-self.fh)/2+2,self.nativeInk)
        end
        self:previewCard()
        self:drawRect(8,self.footer,self.width-16,self.height-self.footer-6,1,c.content2.r,c.content2.g,c.content2.b)
    end
    function Panel:render()
        local c=Theme.current().colors
        local ink=c.fgSecondary
        for i=1,3 do
            self:drawRect(self.width-i*5-6,self.height-9,3,3,1,ink.r,ink.g,ink.b)
            for j=1,3-i do self:drawRect(self.width-i*5-6,self.height-9-j*5,3,3,1,ink.r,ink.g,ink.b) end
        end
        local d=self.windowDrag
        if d and d.resize then
            self:drawRectBorder(0,0,d.width,d.height,1,c.accent.r,c.accent.g,c.accent.b)
        elseif not d and self.getMouseX and self.getMouseY then
            local x,y=self:getMouseX(),self:getMouseY()
            if x>=self.width-26 and x<self.width and y>=self.height-26 and y<self.height then
                local text=tr("Resize")
                local width=Text.calcButtonWidth(text)
                local left=self.width-width-12
                self:drawRect(left,self.footer-self.fh-8,width,self.fh+6,1,c.content1.r,c.content1.g,c.content1.b)
                label(self,text,left+8,self.footer-self.fh-5,c.fgPrimary)
                return
            end
        end
        local warnings=self.warningText or ""
        if self.sampleWarning then warnings=warnings=="" and self.sampleWarning or warnings.."  "..self.sampleWarning end
        local msg=self.noticeKey and tr(self.noticeKey) or warnings
        if msg=="" then return end
        local color=self.bad and c.danger or self.noticeKey and c.fgPrimary or c.warning
        local card=self.wide and not self.noticeKey
        local x=card and self.contentWidth+26 or 16
        local rows=card and 2 or self.noticeRows
        local y=card and self.warningY or self.footer-self.fh*rows-6
        local width=self.width-x-16
        self:drawRect(x,y,width,self.fh*rows+4,.14,color.r,color.g,color.b)
        Text.footer(self,msg,x+6,y+2,width-12,self.fh*rows,rows,color.r,color.g,color.b)
    end
    return Panel
end
-- The outline follows the cursor. Rebuild once on release, keeping the
-- same draft, tab, scroll offsets and any pending confirmation.
layout=function(w)
    local width,height,bh,mh=w.width,w.height,w.bh,w.mh
    local wide=width>=900 and height>=610
    w.wide=wide
    w.headerH=math.max(48,mh+8,bh+8)
    w.footer=height-math.max(48,bh+8)
    w.contentWidth=wide and math.floor((width-42)*.58) or width-32
    w.opacityWidth=Text.measureTextWidth(UIFont.Small,tr("Opacity","100%"))+20
    w.tabs,w.toggles={},{}
    w.labelLayout,w.fontLayout,w.previewPreset,w.previewTitle,w.labelPicker=nil,nil,nil,nil,nil
    local closeW=math.min(math.floor(width*.2),math.max(bh,Text.calcButtonWidth(tr("Close"))))
    w.closeBtn=button(w,w,width-16-closeW,(w.headerH-bh)/2,closeW,tr("Close"),function(owner)
        owner:escapeStudio(true)
    end,"light")
    w.badgeW=math.min(math.floor(width*.34),Text.calcButtonWidth(tr("Dirty"),bh,20))
    w.badgeText=Text.truncateText(UIFont.Small,tr("Dirty"),w.badgeW-18)
    w.heading=Text.truncateText(UIFont.Medium,tr("Title"),w.closeBtn.x-w.badgeW-34)
    w.amber=Theme.data.color("#FBBF24")
    w.nativeInk=Theme.data.color("#000000")
    local tabs={"Surface","Fonts","Labels","Share"}
    local bw=math.floor((width-32-8*(#tabs-1))/#tabs)
    local stacked=false
    for _,key in ipairs(tabs) do if Text.calcButtonWidth(tr(key))>bw then stacked=true end end
    local step=math.max(36,bh+4)
    local available=w.footer-w.headerH-6-(wide and 0 or 62)-10
    local minBody=96+bh+16
    if available-#tabs*step-w.fh<minBody then stacked=false end
    w.previewY=w.headerH+(stacked and #tabs or 1)*step+6
    w.top=w.previewY+(wide and 0 or 62)
    w.noticeRows=w.footer-w.top-10-2*w.fh>=minBody and 2 or 1
    for i,id in ipairs(tabs) do
        local idx=i
        local x=stacked and 16 or 16+(i-1)*(bw+8)
        local y=w.headerH+(stacked and (i-1)*step or 0)
        w.tabs[i]=button(w,w,x,y,stacked and width-32 or bw,tr(id),function(owner) owner:switch(idx) end)
    end
    bw=math.floor((width-64)/3)
    local y=w.footer+(height-w.footer-bh)/2
    w.resetBtn=button(w,w,16,y,bw,tr("Reset"),function(owner)
        release(owner)
        owner.draft=complete({basePreset="obsidian"},Store.defaults())
        owner:refresh(true)
    end)
    w.backBtn=button(w,w,24+bw,y,bw,tr("Cancel"),function(owner)
        owner:escapeStudio()
    end,"light")
    w.applyBtn=button(w,w,width-32-bw,y,bw,tr("Apply"),w.applyChoice,"primary")
    pages(w)
    w.opacityX=math.min(w.picker.width-110,math.max(115,w.opacityWidth))
    w.sourceNames={tr("Vanilla"),tr("Mod")}
    w.exampleActions={tr("ExamplePrimary"),tr("ExampleSecondary")}
    w.sampleButtonWidth=math.max(Text.calcButtonWidth(w.exampleActions[1]),Text.calcButtonWidth(w.exampleActions[2]))
    w.samples={vanilla={tr("SampleTown")},mod={tr("SampleMod")}}
    if allowsEnglishSubtitle() then
        w.samples.vanilla[2],w.samples.mod[2]=tr("SampleSub"),tr("SampleModSub")
    end
    w:refresh(false)
    w.picker:reset()
    w:switch(w.tab or 1)
end

function Studio.open(guide)
    local ui=guide.mapUI
    if ui._cmlThemeGuide~=guide or guide.selected~="modern" then return end
    local prefs=Theme.getPreferences()
    local fh=Text.getFontHeight(UIFont.Small)+4
    local mh=Text.getFontHeight(UIFont.Medium)+4
    local bh=math.max(Theme.density().controlHeight,fh+8)
    local width=bound(lastWidth or 980,560,ui.width-32)
    local height=bound(lastHeight or 700,math.max(420,bh*8+136),ui.height-32)
    local top
    top,height=studioBounds(ui,fh,bh,height)
    local w=build():new(math.floor((ui.width-width)/2),math.max(top,math.floor((ui.height-height)/2)),width,height)
    w.wantMouseEvents=true
    w.mapUI,w.guide,w.fh,w.bh,w.slot=ui,guide,fh,bh,1
    w.mh=mh
    local function draft(custom,id)
        local d=complete(Theme.copy(custom or {basePreset=id}),prefs)
        for _,key in ipairs({"unifiedFont","uiFont","canvasFont","mapFont","notesFont","packFont","mapShadow","modernNotes","modernPackText","haloCategories","density","bigLabelStyle","showBilingualSubtitle","matchPerspective","matchPerspectiveCategories","splitModAndVanilla","haloThicknessPreset","sourceProfiles"}) do
            d[key]=Theme.copy(prefs[key])
        end
        return d
    end
    w.applied=Store.encodeTheme(draft(prefs.custom,prefs.modernTheme))
    w.wasClassic=prefs.uiMode=="classic"
    w.draft=draft(guide.custom,guide.modernTheme)
    if guide.density then w.draft.density=guide.density end
    if guide.sourceProfiles then w.draft.sourceProfiles=Theme.copy(guide.sourceProfiles) end
    w.draft.bigLabelStyle,w.draft.showBilingualSubtitle=guide.labelStyle,guide.bilingual
    w.initialDraft=Store.encodeTheme(w.draft)
    w.surfaces={}
    w:initialise()
    Frame.track(w,{key="themeStudio",session=ui,space="map"})
    Frame.restore(w,{x=8,y=top,w=ui.width-16,h=ui.height-top-8})
    Fonts.attach(w)
    w.fontRevision=Fonts.revision()
    w.screenW,w.screenH=ui.width,ui.height
    layout(w)
    guide:setVisible(false)
    ui:removeChild(guide)
    ui:addChild(w)
    ui._cmlThemeGuide=w
    w:bringToTop()
    return w
end
return Studio
