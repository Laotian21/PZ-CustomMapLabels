local uiText=require("CML_GlyphFallback").translate
-- One choice per player installation, independent of saves and servers.
local Theme=require("CML_Theme")
local Choices=require("CML_ThemeChoices")
local Picker=require("CML_ThemePicker")
local Assets=require("CML_ThemeAssets")
local Controls=require("CML_ThemeControls")
local Text=require("CML_TextLayout")
local Options=require("CML_Options")
local Locale=require("CML_Locale")
local Guide={}
local function tr(key) return uiText("UI_CML_ThemeGuide_"..key) end
local function choice(panel)
    return Choices.current(panel.modernTheme,panel.custom and panel.custom.community)
end

local function caption(b,value)
    local shown=Text.truncateText(UIFont.Small,value,b.width-16)
    b:setTitle(shown)
    b:setTooltip(shown~=value and value or nil)
end
local function reposition(widget,y)
    if widget.setY then widget:setY(y) else widget.y=y end
end
local function resize(widget,height)
    if widget.setHeight then widget:setHeight(height) else widget.height=height end
end
local function visible(widget,show)
    if not widget then return end
    if not show then
        widget.mouseOver,widget.pressed=false,false
        Picker.close(widget)
    end
    widget:setVisible(show)
end
local function makePanel()
    if not ISPanel then require("ISUI/ISPanel") end
    local Panel=ISPanel:derive("CMLThemeGuidePanel")
    function Panel:choose(id)
        self.selected=id
        self.failed=false
        Theme.preview({uiMode=id,modernTheme=self.modernTheme,custom=self.custom,
            density=self.density,sourceProfiles=self.sourceProfiles})
        local modern=id=="modern"
        visible(self.themeButton,modern)
        visible(self.labelButton,modern)
        visible(self.subtitleButton,modern and self.labelStyle~="vanilla_print")
        visible(self.studioBtn,modern)
        if self.themeButton then
            local row=choice(self)
            self.themeId=row.id
            Picker.select(self.themeButton,row)
        end
        self:reflow()
        if self.applyBtn and self.firstRun then
            caption(self.applyBtn,tr(id=="modern" and "ModernButton" or "ClassicButton"))
        end
        for _,card in ipairs(self.cards) do
            Controls.paint(card.button,id==card.id and "primary" or "flat")
        end
    end
    function Panel:reflow()
        local n=0
        if not self.firstRun and self.selected=="modern" then
            n=self.subtitleButton and self.labelStyle~="vanilla_print" and 4 or 3
            reposition(self.studioBtn,self.settingsY+(n-1)*(self.bh+6))
        end
        local content=self.settingsY+n*(self.bh+6)+4
        local errorH=self.failed and #self.failure*self.fh+4 or 0
        local h=math.min(self.mapUI.height-12,content+errorH+self.bh+24)
        resize(self,h)
        reposition(self,math.max(0,math.floor((self.mapUI.height-h)/2)))
        local bottom=h-self.bh-12
        reposition(self.applyBtn,bottom)
        reposition(self.closeBtn,bottom)
        self.errY=bottom-errorH-6
        resize(self.body,self.errY-2)
        self.body:contentHeight(content)
        local scroll=self.body.getYScroll and self.body:getYScroll() or 0
        if self.body.setYScroll then self.body:setYScroll(math.min(0,math.max(scroll,self.body.height-content))) end
        local bar=self.body.vscroll
        if type(bar)=="table" and bar.setVisible then bar:setVisible(content>self.body.height) end
    end
    function Panel:close()
        local ui=self.mapUI
        if ui._cmlThemeGuide~=self then return end
        Picker.close(self.themeButton)
        Theme.preview(nil)
        ui._cmlThemeGuide=nil
        self:setVisible(false)
        ui:removeChild(self)
    end
    function Panel:applyChoice()
        Theme.preview(nil)
        if self.readFailed or not Options.applyPreferences({uiMode=self.selected,onboarded=true,modernTheme=self.modernTheme,custom=self.custom,
            bigLabelStyle=self.labelStyle,showBilingualSubtitle=self.bilingual,
            density=self.density,sourceProfiles=self.sourceProfiles}) then
            self.failed=true
            self:reflow()
            return false
        end
        self:close()
        return true
    end
    function Panel:onMouseDown(x,y)
        if y<0 or y>=self.body.height then return true end
        if self.body.getYScroll then y=y-self.body:getYScroll() end
        for _,card in ipairs(self.cards) do
            if x>=card.x and x<card.x+card.w and y>=card.y and y<card.y+card.h then
                self:choose(card.id)
            end
        end
        return true
    end
    function Panel:onMouseUp() return true end
    function Panel:onMouseWheel(d) return self.body:onMouseWheel(d) end
    function Panel:onRightMouseDown() return true end
    function Panel:onRightMouseUp() return true end
    function Panel:prerender()
        Assets.drawPanel(self,0,0,self.width,self.height,{shadow=true,border=true})
        if self.failed then
            local c=Theme.current().colors.danger
            for i,v in ipairs(self.failure) do self:drawText(v,18,self.errY+(i-1)*self.fh,c.r,c.g,c.b,1,UIFont.Small) end
        end
    end
    function Panel:drawCards(body)
        local c=Theme.current().colors
        local function lines(block,x,y,color,font,step)
            for i,s in ipairs(block) do
                body:drawText(s,x,y+(i-1)*step,color.r,color.g,color.b,1,font)
            end
        end
        lines(self.heading,18,14,c.fgPrimary,UIFont.Medium,self.mh)
        lines(self.subtitle,18,self.subY,c.fgSecondary,UIFont.Small,self.fh)
        for _,card in ipairs(self.cards) do
            local fill=c.content1
            local edge=card.id==self.selected and c.accent or c.borderStrong
            body:drawRect(card.x,card.y,card.w,card.h,.9,fill.r,fill.g,fill.b)
            body:drawRectBorder(card.x,card.y,card.w,card.h,edge.a,edge.r,edge.g,edge.b)
            lines(card.lines,card.x+12,card.y+self.bh+16,c.fgSecondary,UIFont.Small,self.fh)
        end
    end
    function Panel:render() end
    return Panel
end

function Guide.open(ui,first)
    if not ui or not ISButton then return end
    if ui._cmlThemeGuide then ui._cmlThemeGuide:bringToTop(); return ui._cmlThemeGuide end
    local loaded=Options.loadTheme()
    -- Escape on first run commits a choice. Only offer it after a real read.
    if first and (not loaded or Theme.getPreferences().onboarded) then return end
    local sw,sh=ui.width,ui.height
    local fh=Text.getFontHeight(UIFont.Small)+3
    local mh=Text.getFontHeight(UIFont.Medium)+3
    local bh=math.max(32,fh+9)
    local width=math.min(sw-24,math.max(620,fh*28))
    local inner=width-54
    local function wrap(text,w,font) return Text.wrapTextLines(font or UIFont.Small,text,w,64) end
    local heading=wrap(tr("Title"),inner,UIFont.Medium)
    local subY=18+#heading*mh
    local subtitle=wrap(tr(first and "FirstRunSubtitle" or "Subtitle"),inner)
    local cards={{id="modern",title=tr("ModernTitle"),detail=tr("ModernDetail")},
                 {id="classic",title=tr("ClassicTitle"),detail=tr("ClassicDetail")}}
    local colW=math.floor((inner-12)/2)
    local stack=Text.calcButtonWidth(cards[1].title)>colW-20 or Text.calcButtonWidth(cards[2].title)>colW-20
    if stack then colW=inner end
    local top=subY+#subtitle*fh+10
    local tall=0
    for i,a in ipairs(cards) do
        a.lines=wrap(a.detail,colW-24)
        a.w,a.h=colW,bh+26+#a.lines*fh
        a.x,a.y=18+(stack and 0 or (i-1)*(colW+12)),top
        if stack then top=top+a.h+8 else tall=math.max(tall,a.h) end
    end
    if not stack then for _,a in ipairs(cards) do a.h=tall end end
    local preferences=Theme.getPreferences()
    local settingsY=top+tall+6
    local allowSubtitle=not first and Locale.allowsEnglishSubtitle()
    local errY=settingsY+(first and 0 or (bh+6)*(allowSubtitle and 4 or 3))
    local failure=wrap(tr("SaveFailed"),inner)
    local height=math.min(sh-12,errY+#failure*fh+bh+20)
    local Class=makePanel()
    local panel=Class:new(math.floor((sw-width)/2),math.max(0,math.floor((sh-height)/2)),width,math.min(sh,height))
    panel.mapUI,panel.firstRun,panel.cards=ui,first==true,cards
    panel.heading,panel.subtitle,panel.subY=heading,subtitle,subY
    panel.fh,panel.mh,panel.bh,panel.failure,panel.errY=fh,mh,bh,failure,height-bh-16-#failure*fh
    panel.modernTheme,panel.labelStyle,panel.bilingual=preferences.modernTheme,preferences.bigLabelStyle,preferences.showBilingualSubtitle
    panel.custom=preferences.custom
    panel.settingsY=settingsY
    panel.savedPresets={}
    -- Manual previews remain available without storage. Reopen to edit
    -- recovered preferences instead of applying a draft based on defaults.
    panel.readFailed=not loaded
    panel.themeId=choice(panel).id
    panel.wantMouseEvents=true
    panel:initialise()
    Text.attachFont(panel,function(w)
        -- The guide can remain alive under the studio while a preview loads.
        -- Update wrapped text in place without discarding the player's choice.
        w.heading=wrap(tr("Title"),inner,UIFont.Medium)
        w.subtitle=wrap(tr(first and "FirstRunSubtitle" or "Subtitle"),inner)
        w.failure=wrap(tr("SaveFailed"),inner)
        w.subY=18+#w.heading*mh
        local y=w.subY+#w.subtitle*fh+10
        local maxH=0
        for _,card in ipairs(w.cards) do
            card.lines=wrap(card.detail,card.w-24)
            card.h,card.y=bh+26+#card.lines*fh,y
            caption(card.button,card.title)
            reposition(card.button,y+8)
            if stack then y=y+card.h+8 else maxH=math.max(maxH,card.h) end
        end
        if not stack then for _,card in ipairs(w.cards) do card.h=maxH end end
        w.settingsY=y+maxH+6
        if w.themeButton then reposition(w.themeButton,w.settingsY) end
        if w.labelButton then reposition(w.labelButton,w.settingsY+bh+6) end
        if w.subtitleButton then reposition(w.subtitleButton,w.settingsY+2*(bh+6)) end
        w:reflow()
    end)
    panel.body=Controls.viewport(panel,0,0,width,panel.errY-2)
    panel.body.paintContent=function(body) panel:drawCards(body) end
    panel.body.onMouseDown=function(body,x,y)
        -- B42 passes content coordinates to scrolled children. Normalize to
        -- viewport coordinates exactly once before testing the cards.
        if body.getMouseY and body.getYScroll then y=body:getMouseY()+body:getYScroll() end
        return panel:onMouseDown(x,y)
    end
    local function button(x,y,w,label,fn,fixed)
        local b=ISButton:new(x,y,w,bh,"",panel,fn)
        b:initialise()
        caption(b,label)
        local parent=fixed and panel or panel.body
        parent:addChild(b)
        return b
    end
    for _,item in ipairs(cards) do
        local a=item
        a.button=button(a.x+10,a.y+8,a.w-20,a.title,function() panel:choose(a.id) end)
    end
    if not first then
        panel.themeButton=Picker.new(panel.body,18,settingsY,inner,bh,panel,function(w,row)
            local old=choice(w)
            if Choices.same(old,row) then return end
            w.savedPresets[Choices.key(old)]={custom=w.custom,density=w.density,sourceProfiles=w.sourceProfiles}
            local saved=w.savedPresets[Choices.key(row)]
            w.modernTheme=row.basePreset
            if saved then
                w.custom,w.density,w.sourceProfiles=saved.custom,saved.density,saved.sourceProfiles
                if not saved.density and not saved.sourceProfiles then Choices.applyDefaults(row,w) end
            else
                w.custom=row.version and Choices.dto(row) or false
                w.density,w.sourceProfiles=nil,nil
                Choices.applyDefaults(row,w)
            end
            w:choose("modern")
        end)
        panel.body.beforeScroll=function() Picker.close(panel.themeButton) end
        local function labelText()
            return uiText("UI_CML_ThemeGuide_LabelChoice",uiText("UI_CML_BigLabel_"..(panel.labelStyle=="follow" and "modern_halo" or panel.labelStyle)))
        end
        panel.labelButton=button(18,settingsY+bh+6,inner,labelText(),function(w,b)
            if w.selected~="modern" then return end
            local nextStyle={vanilla_print="modern_halo",modern_halo="modern_clean",modern_clean="vanilla_print"}
            w.labelStyle=nextStyle[w.labelStyle] or "vanilla_print"
            caption(b,labelText())
            w:choose(w.selected)
        end)
        Controls.paint(panel.labelButton,"flat")
        if allowSubtitle then
            local function subtitleText()
                return tr(panel.bilingual and "SubOn" or "SubOff")
            end
            panel.subtitleButton=button(18,settingsY+(bh+6)*2,inner,subtitleText(),function(w,b)
                if w.selected~="modern" or w.labelStyle=="vanilla_print" then return end
                w.bilingual=not w.bilingual
                caption(b,subtitleText())
            end)
            Controls.paint(panel.subtitleButton,"flat")
        end
        panel.studioBtn=button(18,settingsY+(bh+6)*(allowSubtitle and 3 or 2),inner,uiText("UI_CML_Studio_Title"),function(w)
            Picker.close(w.themeButton)
            require("CML_ThemeStudioUI").open(w)
        end)
        Controls.paint(panel.studioBtn,"selected")
    end
    local applyW=Text.calcButtonWidth(tr("Apply"),100,28)
    if first then applyW=math.max(applyW,Text.calcButtonWidth(tr("ModernButton")),Text.calcButtonWidth(tr("ClassicButton"))) end
    applyW=math.min(applyW,math.floor(inner*.65))
    local bottom=height-bh-12
    panel.applyBtn=button(width-18-applyW,bottom,applyW,tr("Apply"),panel.applyChoice,true)
    Controls.paint(panel.applyBtn,"primary")
    local close=button(18,bottom,math.min(inner-applyW-6,Text.calcButtonWidth(tr("Close"))),tr("Close"),function()
        if panel.failed then panel:close() else Guide.handleEscape(ui) end
    end,true)
    Controls.paint(close,"light")
    panel.closeBtn=close
    panel:choose(first and "modern" or preferences.uiMode)
    ui:addChild(panel)
    ui._cmlThemeGuide=panel
    panel:bringToTop()
    return panel
end

function Guide.handleEscape(ui)
    local panel=ui and ui._cmlThemeGuide
    if not panel then return false end
    if Picker.close(panel.themeButton) then return true end
    if panel.escapeStudio then panel:escapeStudio();return true end
    if panel.firstRun and not panel.failed then panel:choose("modern"); panel:applyChoice()
    else panel:close() end
    return true
end
return Guide
