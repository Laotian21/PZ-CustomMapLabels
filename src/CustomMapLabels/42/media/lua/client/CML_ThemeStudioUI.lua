local uiText=require("CML_GlyphFallback").translate
-- The guide and studio occupy the same modal slot. Only Apply changes map
-- rendering. A saved slot is an explicit, independent copy of the draft.
local Theme=require("CML_Theme")
local Store=require("CML_ThemeStore")
local Controls=require("CML_ThemeControls")
local Assets=require("CML_ThemeAssets")
local Text=require("CML_TextLayout")
local Options=require("CML_Options")
local Style=require("CML_Style")
local Picker=require("CML_StyleControls")
local Renderer=require("CML_LabelRenderer")
local Studio={}
local Choices=require("CML_ThemeChoices")
local Registry=require("CML_ThemeRegistry")
local function tr(k,v)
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
    return {uiMode="modern",modernTheme=d.basePreset,density=d.density,haloCategories=d.haloCategories,
        splitModAndVanilla=d.splitModAndVanilla,haloThicknessPreset=d.haloThicknessPreset,sourceProfiles=d.sourceProfiles,
        matchPerspective=d.matchPerspective,matchPerspectiveCategories=d.matchPerspectiveCategories,
        bigLabelStyle=d.bigLabelStyle,showBilingualSubtitle=d.showBilingualSubtitle,custom=d,onboarded=true}
end
local function label(panel,s,x,y,c,font)
    panel:drawText(s,x,y,c.r,c.g,c.b,1,font or UIFont.Small)
end
local function caption(b,title)
    b:setTitle(Text.truncateText(UIFont.Small,title,b.width-18))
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
    Picker.release(w.picker)
    if w.labelPicker then Picker.release(w.labelPicker) end
end
local function newPage(w)
    local body=Controls.viewport(w,16,w.top,w.contentWidth,w.footer-w.top-w.fh-10)
    body.cursor,body.lines=4,{}
    body.inner=body.width-22
    function body:paintContent()
        local c=Theme.current().colors
        for _,r in ipairs(self.lines) do label(self,r.text,4,r.y,c[r.color]) end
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
        self.cursor=self.cursor+w.bh+6
        return b
    end
    function body:toggle(title,field,group,source,bucket,targetField)
        local y=self.cursor
        self:note(title,self.inner-80,"fgPrimary")
        local b=Controls.newToggle(self.inner-60,y,58,w.bh,false,w,function(owner,ctl,value)
            local target=source and owner.draft.sourceProfiles[source] or bucket and owner.draft[bucket] or group and owner.draft.haloCategories or owner.draft
            target[targetField or (source and "followMapColor" or field)]=value
            owner:refresh(false)
        end)
        self:addChild(b)
        w.toggles[field]={control=b,group=group,source=source,bucket=bucket,targetField=targetField}
        self.cursor=math.max(self.cursor,y+w.bh+6)
    end
    return body
end
local function colorPicker(w,body,source,field)
    local bh=w.bh
    local picker=ISPanel:new(0,body.cursor,body.inner,source and bh*4+10 or bh*5+18)
    picker:initialise()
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
                w:refresh(false)
            end
        else
            local colorChanged=hex~=w.displayAccent:upper()
            local alphaChanged=value.a~=w.displayOpacity
            if colorChanged then w.draft.accent=hex end
            if alphaChanged then w.draft.panelOpacity=value.a end
            if colorChanged or alphaChanged then w:refresh(false) end
        end
        if finish then self.model=Style.new({value}) end
    end
    function picker:prerender()
        self.zones={}
        local c=Theme.current().colors
        local x=w.opacityX
        local ink=source and self.model:current() or c.accent
        local title=source and w.colorTitle or w.accentText
        label(self,title,4,1,c.fgPrimary)
        self:drawRect(self.width-54,2,50,bh-8,1,ink.r,ink.g,ink.b)
        Picker.palette(self,6,bh,self.width-12,bh*2)
        Picker.slider(self,6,bh*3+6,self.width-12,bh,"hue",self.hue)
        if source then return end
        label(self,w.opacityText,4,bh*4+12,c.fgPrimary)
        Picker.slider(self,x,bh*4+9,self.width-x-6,bh,"a",w.displayOpacity)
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
local function labelPage(w)
    local prior=w.pages[2]
    local scroll=prior and prior.getYScroll and prior:getYScroll() or 0
    if prior then
        prior:setVisible(false)
        if w.removeChild then w:removeChild(prior) end
    end
    local labels=newPage(w)
    labels:setVisible(w.tab==2)
    w.pages[2]=labels
    w.labelPicker=nil
    w.colorButtons,w.thicknessButtons={},{}
    w.toggles.vanillaFollow,w.toggles.modFollow,w.toggles.splitModAndVanilla=nil,nil,nil
    w.styleBtn=labels:action("",function(owner)
        release(owner)
        owner.draft.bigLabelStyle=advance({"follow","modern_halo","vanilla_print"},owner.draft.bigLabelStyle)
        owner:refresh(false)
    end)
    w.toggles.showBilingualSubtitle,w.toggles.matchPerspective=nil,nil
    for _,meta in ipairs(Options.CATEGORY_ORDER) do w.toggles["perspective_"..meta.key]=nil end
    local d=w.draft
    if d.bigLabelStyle~="vanilla_print" then
        if allowsEnglishSubtitle() then labels:toggle(uiText("UI_CML_BilingualSubtitle_Text"),"showBilingualSubtitle") end
        labels:toggle(uiText("UI_CML_Studio_Perspective"),"matchPerspective")
        labels:note(uiText("UI_CML_Studio_PerspectiveHelp"),nil,"fgMuted")
        if d.matchPerspective then
            for _,meta in ipairs(Options.CATEGORY_ORDER) do
                labels:toggle(uiText(meta.uiKey),"perspective_"..meta.key,false,nil,"matchPerspectiveCategories",meta.key)
            end
        end
        labels:toggle(tr("Split"),"splitModAndVanilla")
        labels:note(tr("Thickness"),nil,"fgPrimary")
        local ids={"none","thin","standard","bold"}
        local cols=w.wide and 4 or 1
        for _,id in ipairs(ids) do
            local need=Text.calcButtonWidth(tr(id))
            if need>(labels.inner-18)/4 then cols=math.min(cols,2) end
            if need>(labels.inner-6)/2 then cols=1 end
        end
        local bw=math.floor((labels.inner+6)/cols)-6
        for i,id in ipairs(ids) do
            local choice=id
            w.thicknessButtons[id]=button(labels,w,((i-1)%cols)*(bw+6),labels.cursor,bw,tr(id),function(owner)
                owner.draft.haloThicknessPreset=choice
                owner:refresh(false)
            end)
            if i%cols==0 then labels.cursor=labels.cursor+w.bh+6 end
        end
        local function track(source,title)
            labels:toggle(title.."  /  "..tr("FollowColor"),source.."Follow",false,source)
            local pair=w.wide and math.max(Text.calcButtonWidth(tr("TextColor")),Text.calcButtonWidth(tr("HaloColor")))+32<=(labels.inner-6)/2
            local width=pair and math.floor((labels.inner-6)/2) or labels.inner
            for i,kind in ipairs({"Text","Halo"}) do
                local key=source..kind
                local field=kind=="Text" and "textColor" or "haloColor"
                local name=tr(kind.."Color")
                local btn=button(labels,w,pair and (i-1)*(width+6) or 0,labels.cursor,width,name,function(owner)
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
                if not pair or i==2 then labels.cursor=labels.cursor+w.bh+6 end
            end
            if w.activeColor==source.."Text" or w.activeColor==source.."Halo" then
                colorPicker(w,labels,source,w.colorButtons[w.activeColor].field)
                w.labelPicker:reset()
            end
        end
        track("vanilla",d.splitModAndVanilla and tr("Vanilla") or tr("Labels"))
        if d.splitModAndVanilla then track("mod",tr("Mod")) end
    end
    labels:note(tr("CategoryHelp"))
    for _,meta in ipairs(Options.CATEGORY_ORDER) do labels:toggle(uiText(meta.uiKey),meta.key,true) end
    labels:note(tr("Rotation"),nil,"fgMuted")
    labels:contentHeight(labels.cursor+8)
    if labels.setYScroll then
        if w.labelPicker then scroll=-w.labelPicker.y end
        labels:setYScroll(math.min(0,math.max(scroll,labels.height-labels.cursor-8)))
    end
end
local function pages(w)
    local surface,share=newPage(w),newPage(w)
    w.pages={[1]=surface,[3]=share}
    w.presetButtons={}
    local cols=w.wide and 2 or 1
    local choices=Choices.list()
    w.choices=choices
    for _,row in ipairs(choices) do
        if Text.calcButtonWidth(Choices.label(row))>(surface.inner-6)/2 then cols=1 end
    end
    local bw=math.floor((surface.inner-6*(cols-1))/cols)
    for i,value in ipairs(choices) do
        local choice=value
        w.presetButtons[choice.id]=button(surface,w,((i-1)%cols)*(bw+6),surface.cursor,bw,Choices.label(choice),function(owner)
            local dto=Choices.applyDefaults(choice,Choices.dto(choice))
            owner.draft=complete(dto,owner.draft)
            owner:refresh(true)
        end)
        if i%cols==0 or i==#choices then surface.cursor=surface.cursor+w.bh+6 end
    end
    colorPicker(w,surface)
    surface:toggle(tr("Frame"),"useNinePatch")
    surface:toggle(tr("Texture"),"useBgTexture")
    w.densityBtn=surface:action("",function(owner)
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
        self:drawRect(0,1,self.inner,w.fh+6,.14,ink.r,ink.g,ink.b)
        label(self,Text.truncateText(UIFont.Small,msg,self.inner-14),7,4,ink)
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
local function build()
    local Panel=ISPanel:derive("CMLThemeStudioPanel")
    function Panel:notice(key,bad)
        self.noticeKey,self.bad=key,bad
        self.pending=nil
        if bad and key~="Overwrite" and key~="ChangedSlot" and key~="ReplaceDraft" and self.tab==3 and self.pages[3].setYScroll then
            self.pages[3]:setYScroll(0)
        end
        caption(self.saveBtn,tr("Save"))
        Controls.paint(self.saveBtn,"flat")
        caption(self.importBtn,tr("Import"))
        caption(self.loadBtn,tr("Load"))
        Controls.paint(self.importBtn,"flat")
        Controls.paint(self.loadBtn,"flat")
    end
    function Panel:refresh(reset)
        local d=self.draft
        self:notice(nil)
        if reset or d.bigLabelStyle=="vanilla_print" or (not d.splitModAndVanilla and self.activeColor and self.activeColor:sub(1,3)=="mod") then
            self.activeColor=nil
        end
        local pref=preference(d)
        Theme.preview(pref)
        local visual=Theme.current()
        self.displayAccent,self.displayOpacity=visual.colors.accent.hex,visual.panelOpacity
        self.dirty=self.wasClassic or Store.encodeTheme(d)~=self.applied
        Controls.paint(self.applyBtn,self.dirty and "primary" or "flat")
        self.previewStyle=Theme.resolveBigLabelStyle(pref)
        self.sampleColors={}
        for _,id in ipairs({"vanilla","mod"}) do
            local ink,halo,ratio=Renderer.resolveStyle(self.previewStyle,id,self.nativeInk,false)
            self.sampleColors[id]={ink=ink,halo=halo,ratio=ratio}
        end
        local choice=Choices.current(d.basePreset,d.community,self.choices)
        local selectedId=not choice.unavailable and choice.id
        local key=Choices.key(choice)
        self.unavailableText=choice.unavailable and (uiText("UI_CML_Theme_Missing").."  "..Choices.label(choice)) or nil
        if self.wide and self.previewPreset~=key then
            self.previewPreset=key
            self.previewTitle=Text.truncateText(UIFont.Small,Choices.label(choice),self.width-self.contentWidth-100)
        end
        local layout=tostring(d.bigLabelStyle)..tostring(d.splitModAndVanilla)..tostring(d.matchPerspective)..tostring(self.activeColor)
        if self.labelLayout~=layout then
            self.labelLayout=layout
            labelPage(self)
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
        for id,b in pairs(self.presetButtons) do Controls.paint(b,id==selectedId and "selected" or "flat") end
        for key,item in pairs(self.toggles) do
            local data=item.source and d.sourceProfiles[item.source] or item.bucket and d[item.bucket] or item.group and d.haloCategories or d
            local selected=data[item.targetField or (item.source and "followMapColor" or key)]
            if item.control:isSelected()~=selected then item.control:setSelected(selected) end
        end
        if reset then self.picker:reset() end
        local color=tr("Accent",self.displayAccent)
        self.accentText=Text.truncateText(UIFont.Small,color,self.picker.width-66)
        self.opacityText=Text.truncateText(UIFont.Small,tr("Opacity",tostring(math.floor(self.displayOpacity*100+.5))),self.opacityX-10)
        caption(self.densityBtn,tr("Density",uiText("UI_CML_Density_"..d.density)))
        caption(self.styleBtn,uiText("UI_CML_ThemeGuide_LabelChoice",uiText("UI_CML_BigLabel_"..d.bigLabelStyle)))
        caption(self.slotBtn,tr("Slot",tostring(self.slot)))
    end
    function Panel:switch(index)
        release(self)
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
        release(self)
        Theme.preview(nil)
        self:setVisible(false)
        self.mapUI:removeChild(self)
        self.mapUI._cmlThemeGuide=nil
    end
    function Panel:escapeStudio()
        if self.pending then self:notice(nil);return end
        if self.picker.gesture or (self.labelPicker and self.labelPicker.gesture) then release(self);return end
        self:close()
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
            Theme.preview(preference(self.draft))
            self:notice("Failed",true)
            return false
        end
        self:close()
        return true
    end
    function Panel:onMouseWheel(delta) return self.pages[self.tab]:onMouseWheel(delta) end
    function Panel:onMouseDown() return true end
    Panel.onMouseUp=Panel.onMouseDown
    Panel.onRightMouseDown=Panel.onMouseDown
    Panel.onRightMouseUp=Panel.onMouseDown
    function Panel:sampleLabel(x,y,width,height,source)
        local style=self.previewStyle
        local modern=style.id=="modern_halo" and self.draft.haloCategories.Town
        local track=self.sampleColors[source]
        local ink,halo,ratio=track.ink,track.halo,track.ratio
        if not modern then ink,ratio=self.nativeInk,0 end
        local sub=modern and style.showBilingualSubtitle and self.wide and self.samples[source][2] and allowsEnglishSubtitle()
        local mainH=math.max(6,math.min(self.wide and 28 or 20,(height-8)/(sub and 1.75 or 1)))
        local function draw(text,top,h,isSub)
            local font=isSub and UIFont.Small or UIFont.Medium
            local scale=math.min(h/Text.getFontHeight(font),(width-12)/math.max(1,Text.measureTextWidth(font,text)))
            local left=x+(width-Text.measureTextWidth(font,text)*scale)/2
            if self.drawTextZoomed then
                Renderer.drawSample(self,text,font,left,top,scale,ink,halo,mainH*ratio,isSub)
            else
                label(self,Text.truncateText(UIFont.Small,text,width-12),x+6,top,ink)
            end
        end
        local top=y+(height-mainH*(sub and 1.7 or 1))/2
        draw(self.samples[source][1],top,mainH,false)
        if sub then draw(self.samples[source][2],top+mainH+1,mainH*.66,true) end
    end
    function Panel:previewCard()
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
        local bw=math.floor((x+left-bx-72)/2)
        for i,name in ipairs(self.exampleActions) do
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
        local msg=self.noticeKey and tr(self.noticeKey) or self.warningText
        if msg=="" then return end
        local color=self.bad and c.danger or self.noticeKey and c.fgPrimary or c.warning
        local card=self.wide and not self.noticeKey
        local x=card and self.contentWidth+26 or 16
        local y=card and self.warningY or self.footer-self.fh-6
        local width=self.width-x-16
        local rows=card and 2 or 1
        self:drawRect(x,y,width,self.fh*rows+4,.14,color.r,color.g,color.b)
        Text.footer(self,msg,x+6,y+2,width-12,self.fh*rows,rows,color.r,color.g,color.b)
    end
    return Panel
end
function Studio.open(guide)
    local ui=guide.mapUI
    if ui._cmlThemeGuide~=guide or guide.selected~="modern" then return end
    local prefs=Theme.getPreferences()
    local fh=Text.getFontHeight(UIFont.Small)+4
    local mh=Text.getFontHeight(UIFont.Medium)+4
    local bh=math.max(Theme.density().controlHeight,fh+8)
    local wide=ui.width>=960 and ui.height>=680
    local width,height=math.min(760,ui.width-48),math.min(560,ui.height-48)
    local w=build():new(math.floor((ui.width-width)/2),math.floor((ui.height-height)/2),width,height)
    w.wantMouseEvents=true
    w.mapUI,w.guide,w.fh,w.bh,w.slot=ui,guide,fh,bh,1
    w.wide,w.mh=wide,mh
    w.headerH=math.max(48,mh+8,bh+8)
    w.footer=height-math.max(48,bh+8)
    w.contentWidth=wide and math.floor((width-42)*.58) or width-32
    w.opacityWidth=Text.measureTextWidth(UIFont.Small,tr("Opacity","100"))+20
    w.tabs,w.toggles={},{}
    local function draft(custom,id)
        local d=complete(Theme.copy(custom or {basePreset=id}),prefs)
        for _,key in ipairs({"haloCategories","density","bigLabelStyle","showBilingualSubtitle","matchPerspective","matchPerspectiveCategories","splitModAndVanilla","haloThicknessPreset","sourceProfiles"}) do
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
    w:initialise()
    local closeW=math.min(math.floor(width*.2),math.max(bh,Text.calcButtonWidth(tr("Close"))))
    w.closeBtn=button(w,w,width-16-closeW,(w.headerH-bh)/2,closeW,tr("Close"),w.close,"light")
    w.badgeW=math.min(math.floor(width*.34),Text.calcButtonWidth(tr("Dirty"),bh,20))
    w.badgeText=Text.truncateText(UIFont.Small,tr("Dirty"),w.badgeW-18)
    w.heading=Text.truncateText(UIFont.Medium,tr("Title"),w.closeBtn.x-w.badgeW-34)
    w.amber=Theme.data.color("#FBBF24")
    w.nativeInk=Theme.data.color("#000000")
    local tabs={"Surface","Labels","Share"}
    local bw=math.floor((width-48)/3)
    local stacked=false
    for _,key in ipairs(tabs) do if Text.calcButtonWidth(tr(key))>bw then stacked=true end end
    local step=math.max(36,bh+4)
    w.previewY=w.headerH+(stacked and 3 or 1)*step+6
    w.top=w.previewY+(wide and 0 or 62)
    for i,id in ipairs(tabs) do
        local idx=i
        local x=stacked and 16 or 16+(i-1)*(bw+8)
        local y=w.headerH+(stacked and (i-1)*step or 0)
        w.tabs[i]=button(w,w,x,y,stacked and width-32 or bw,tr(id),function(owner) owner:switch(idx) end)
    end
    local y=w.footer+(height-w.footer-bh)/2
    w.resetBtn=button(w,w,16,y,bw,tr("Reset"),function(owner)
        release(owner)
        owner.draft=complete({basePreset="obsidian"},Store.defaults())
        owner:refresh(true)
    end)
    w.backBtn=button(w,w,24+bw,y,bw,tr("Cancel"),function(owner)
        owner:notice(nil)
        release(owner)
        owner:escapeStudio()
    end,"light")
    w.applyBtn=button(w,w,width-16-bw,y,bw,tr("Apply"),w.applyChoice,"primary")
    pages(w)
    w.opacityX=math.min(w.picker.width-110,math.max(115,w.opacityWidth))
    w.sourceNames={tr("Vanilla"),tr("Mod")}
    w.exampleActions={tr("Apply"),tr("Cancel")}
    w.samples={vanilla={tr("SampleTown")},mod={tr("SampleMod")}}
    if allowsEnglishSubtitle() then
        w.samples.vanilla[2],w.samples.mod[2]=tr("SampleSub"),tr("SampleModSub")
    end
    w:refresh(true)
    w:switch(1)
    guide:setVisible(false)
    ui:removeChild(guide)
    ui:addChild(w)
    ui._cmlThemeGuide=w
    w:bringToTop()
    return w
end
return Studio
