-- Native input, enable and focus remain authoritative. Paint only CML instances.
local Theme=require("CML_Theme")
local Assets=require("CML_ThemeAssets")
local Fonts=require("CML_UIFonts")
local Frame=require("CML_DialogFrame")
local Controls={}
local function disabled(b) return b.enable==false or b.enabled==false end
local function restyle(b)
    b._cmlDisabled=disabled(b)
    Theme.paint(b,b._cmlRole,{selected=b._cmlSelected,disabled=b._cmlDisabled})
    b.displayBackground=Theme.isClassic()
    if b._cmlToggle~=nil then
        b.title=Theme.isClassic() and (b._cmlToggle and "[x]" or "[ ]") or ""
    end
end
local function refresh(b)
    if b._cmlThemeRevision~=Theme.revision() or b._cmlDisabled~=disabled(b) then restyle(b) end
end
function Controls.iconColor(b)
    refresh(b)
    return b._cmlButtonStyle.icon
end
-- The label keeps priority. Reserve space only if the entire caption fits
-- and the mask is available for the current theme.
local function drawCaptionIcon(b,left,size)
    if Theme.isClassic() or not b._cmlIcon or b._cmlToggle~=nil then return false end
    return Assets.drawIcon(b,b._cmlIcon,left,math.floor((b.height-size)/2),size,Controls.iconColor(b))
end
function Controls.rowVisible(body,y,h)
    if not body or not body.height then return true end
    local top=y+(body.getYScroll and body:getYScroll() or 0)
    return top>=0 and top+h<=body.height
end
function Controls.setSelected(b,value)
    if b and b._cmlSelected~=(value==true) then
        b._cmlSelected=value==true
        if b._cmlThemePre then restyle(b) else Controls.paint(b,b._cmlRole or "flat") end
    end
    return b
end
function Controls.paint(b,role,options)
    if not b then return end
    b._cmlRole=role
    if options then
        b._cmlShort=options.short;b._cmlIcon=options.icon;b._cmlCaption=nil
        b._cmlDrawCaptionIcon=options.icon and drawCaptionIcon or nil
    end
    restyle(b)
    if b._cmlThemePre then return b end
    b._cmlThemePre=true
    local old,enable=b.prerender,b.setEnable
    if enable then
        function b:setEnable(value)
            enable(self,value)
            -- B42 rewrites border, background and image tint even on a repeated call.
            restyle(self)
        end
    end
    function b:prerender()
        refresh(self)
        local style=self._cmlButtonStyle
        if not Theme.isClassic() then
            if self._cmlToggle~=nil then
                Assets.drawToggle(self,0,0,self.width,self.height,self._cmlToggle,self._cmlDisabled)
            else
                local c=not self._cmlDisabled and ((self.pressed and self.backgroundColorPressed)
                    or (self.mouseOver and self.backgroundColorMouseOver)) or self.backgroundColor
                if self._cmlSetting then
                    local key="media/ui/cml/widgets/btn_round_b42_9patch.png"
                    local edge=self.mouseOver and not self._cmlDisabled and Theme.current().colors.accent or style.border
                    Assets.drawNinePatch(self,key,0,0,self.width,self.height,edge)
                    Assets.drawNinePatch(self,key,1,1,self.width-2,self.height-2,c)
                    Assets.drawIcon(self,"chevron_right",self.width-26,math.floor((self.height-16)/2),16,style.icon)
                elseif c.a>0 then
                    local key=self._cmlPill and "pill_track" or "btn_round"
                    Assets.drawNinePatch(self,"media/ui/cml/widgets/"..key.."_b42_9patch.png",
                        0,0,self.width,self.height,c,{fallbackColor=c})
                end
            end
        end
        if old then old(self) end
        if self.drawRect and self.width and self.height and self._cmlToggle==nil then
            local edge=style.border
            if style.selected then
                local width=math.max(6,math.floor(self.width*.42))
                self:drawRect(math.floor((self.width-width)/2),self.height-2-(self._cmlSelectedInset or 1),width,2,1,edge.r,edge.g,edge.b)
            elseif style.marker=="danger" then
                self:drawRect(2,5,2,math.max(1,self.height-10),1,edge.r,edge.g,edge.b)
            end
        end
        if self.joypadFocused and not self._cmlDisabled and self.drawRectBorder then
            local c=Theme.current().colors.accent
            self:drawRectBorder(1,1,self.width-2,self.height-2,1,c.r,c.g,c.b)
        end
    end
    return b
end
local function choice(x,y,w,h,title,value,target,change,field,controlled)
    if not ISButton then return end
    local b=ISButton:new(x,y,w,h,title,target,function(owner,button)
        if disabled(button) then return end
        local nextValue=not button:isSelected()
        -- Transactional forms repaint from the accepted model. A stale
        -- click or a failed field validation must not flip the switch.
        if not controlled then button:setSelected(nextValue) end
        if change then change(owner,button,nextValue) end
    end)
    b:initialise()
    function b:setSelected(v)
        self[field]=v==true
        Controls.paint(self,self[field] and "primary" or "flat")
    end
    function b:isSelected() return self[field] end
    b:setSelected(value)
    return b
end
function Controls.newToggle(x,y,w,h,checked,target,change,controlled)
    return choice(x,y,w,h,"",checked,target,change,"_cmlToggle",controlled)
end
function Controls.newChip(x,y,w,h,title,selected,target,change)
    return choice(x,y,w,h,title,selected,target,change,"_cmlChip")
end

function Controls.bindList(w,list)
    if type(list)=="table" and type(list.drawText)=="function" then return Fonts.attach(list) end
end
-- Opt in to a title bar explicitly. Small tools retain their existing layout.
function Controls.window(w,spec)
    Fonts.attach(w)
    if spec then
        if spec.popup then Frame.attachPopup(w,spec) else Frame.attachNative(w,spec) end
    end
    if w._cmlThemeWindow then return w end
    w._cmlThemeWindow=true
    local old=w.prerender
    local seen=Fonts.revision()
    function w:prerender(...)
        Controls.bindList(self,self.list)
        Controls.bindList(self,self.labelList)
        local revision=Fonts.revision()
        if seen~=revision and not self.resultStrip and not self.collapsedContent and not self.isCollapsed then
            seen=revision
            if self.onCMLFontChanged then self:onCMLFontChanged() end
        end
        if spec or Theme.isClassic() or self.isCollapsed or (self._cmlFrame and self._cmlFrame.installed) then
            if old then return old(self,...) end
            return
        end
        local bg=self.background
        self.background=false
        Assets.drawPanel(self,0,0,self.width,self.height,{shadow=true})
        if old then old(self,...) end
        self.background=bg
    end
    return w
end
-- Fixed outer frame, independently clipped content (including child buttons).
function Controls.viewport(parent,x,y,w,h)
    local body=ISPanel:new(x,y,w,h)
    body:initialise()
    Fonts.attach(body)
    body.background=false
    parent:addChild(body)
    function body:prerender()
        if self.setStencilRect then self:setStencilRect(0,0,self.width,self.height) end
        if self.paintContent then self:paintContent() end
    end
    function body:render() if self.clearStencilRect then self:clearStencilRect() end end
    function body:onMouseWheel(d)
        if self.beforeScroll then self:beforeScroll() end
        if self.setYScroll and self.getYScroll then self:setYScroll(self:getYScroll()-d*(self.scrollStep or 40)) end
        return true
    end
    function body:contentHeight(total)
        if total>self.height and self.addScrollBars and not self.vscroll then self:addScrollBars() end
        if self.setScrollChildren then self:setScrollChildren(true) end
        if self.setScrollHeight then self:setScrollHeight(math.max(total,self.height)) end
    end
    return body
end
return Controls
