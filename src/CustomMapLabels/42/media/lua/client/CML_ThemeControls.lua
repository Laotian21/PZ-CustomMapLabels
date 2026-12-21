-- Preserve native ISButton input, focus and tooltip handling.
local Theme=require("CML_Theme")
local Assets=require("CML_ThemeAssets")
local Fonts=require("CML_UIFonts")
local Controls={}
local function tint(c,f,a)
    return {r=c.r*f,g=c.g*f,b=c.b*f,a=a or c.a}
end

local function restyle(b)
    local role=b._cmlRole
    local p=Theme.current().colors
    Theme.paint(b,role)
    local bg=b.backgroundColor
    if role=="light" then
        b.backgroundColor=tint(p.content4,1,0)
        b.backgroundColorMouseOver=tint(p.content4,1,.7)
    elseif role=="primary" then
        b.backgroundColorMouseOver=tint(bg,.9)
    elseif role=="danger" then
        b.backgroundColor=tint(p.danger,1,.15)
        b.backgroundColorMouseOver=tint(p.danger,1,.25)
        b.textColor=tint(p.danger,1)
    elseif role=="selected" then
        b.backgroundColor=tint(p.content4,1)
        b.textColor=tint(p.accent,1)
    end
    b.backgroundColorPressed=tint(b.backgroundColorMouseOver,.82)
    if b.backgroundColorEnabled then b.backgroundColorEnabled=Theme.copy(b.backgroundColor) end
    b.displayBackground=Theme.isClassic()
    if b._cmlToggle~=nil then
        b.title=Theme.isClassic() and (b._cmlToggle and "[x]" or "[ ]") or ""
    end
end

function Controls.paint(b,role)
    if not b then return end
    b._cmlRole=role
    restyle(b)
    if b._cmlThemePre then return b end
    b._cmlThemePre=true
    local old=b.prerender
    function b:prerender()
        if self._cmlThemeRevision~=Theme.revision() then restyle(self) end
        if not Theme.isClassic() then
            if self._cmlToggle~=nil then
                Assets.drawToggle(self,0,0,self.width,self.height,self._cmlToggle)
            else
                local enabled=self.enable~=false and self.enabled~=false
                local c=enabled and ((self.pressed and self.backgroundColorPressed)
                    or (self.mouseOver and self.backgroundColorMouseOver)) or self.backgroundColor
                if not enabled then c=tint(c,1,c.a*.45) end
                if c.a>0 then
                    local key=self._cmlPill and "pill_track" or "btn_round"
                    Assets.drawNinePatch(self,"media/ui/cml/widgets/"..key.."_b42_9patch.png",
                        0,0,self.width,self.height,c,{fallbackColor=c})
                end
            end
        end
        if old then old(self) end
    end
    return b
end

local function choice(x,y,w,h,title,value,target,change,field)
    if not ISButton then return end
    local b=ISButton:new(x,y,w,h,title,target,function(owner,button)
        button:setSelected(not button:isSelected())
        if change then change(owner,button,button:isSelected()) end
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
function Controls.newToggle(x,y,w,h,checked,target,change)
    return choice(x,y,w,h,"",checked,target,change,"_cmlToggle")
end
function Controls.newChip(x,y,w,h,title,selected,target,change)
    return choice(x,y,w,h,title,selected,target,change,"_cmlChip")
end

-- Retain the native title bar, drag handle, collapse and stencil lifecycle.
function Controls.window(w)
    Fonts.attach(w)
    local old=w.prerender
    local seen=Fonts.revision()
    function w:prerender()
        if self.list and not self.list._cmlNativeText then Fonts.attach(self.list) end
        if self.labelList and not self.labelList._cmlNativeText then Fonts.attach(self.labelList) end
        local revision=Fonts.revision()
        if seen~=revision and not self.resultStrip and not self.isCollapsed then
            seen=revision
            if self.onCMLFontChanged then self:onCMLFontChanged() end
        end
        if Theme.isClassic() or self.isCollapsed then
            if old then old(self) end
            return
        end
        local bg=self.background
        self.background=false
        Assets.drawPanel(self,0,0,self.width,self.height,{shadow=true})
        if old then old(self) end
        self.background=bg
    end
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
        if self.setYScroll and self.getYScroll then self:setYScroll(self:getYScroll()-d*40) end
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
