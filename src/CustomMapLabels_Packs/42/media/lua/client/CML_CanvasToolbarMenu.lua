-- Both panels are direct map children. Their gap remains transparent.
local Util=require("CML_Packs_UIUtil")
local tr=require("CML_GlyphFallback").translate
local Menu={}
local groups={"editGroup","assistGroup","fileGroup"}
local function label(k) return tr("UI_CML_BoardBar_"..k) end
local function clamp(v,lo,hi) return math.max(lo,math.min(v,hi)) end
local function anchor(bar,key)
    local more
    for _,b in ipairs(bar.buttons) do
        if b.key==key then return b end
        if b.key=="more" then more=b end
    end
    return more
end
local function rows(bar,key,group)
    if key~="more" then return bar[key] end
    local result={}
    if not group then
        for i,k in ipairs(groups) do
            result[i]={key=k,title=label(k).."  >",role="flat"}
        end
    else
        local edges={1,bar.assistStart,bar.fileStart,#bar.more+1}
        for i=edges[group],edges[group+1]-1 do result[#result+1]=bar.more[i] end
    end
    return result
end
local function measure(items,h,limit,captionWidth)
    local width=math.max(192,Util.calcButtonWidth(label("menuReturn"),h,32))
    for _,d in ipairs(items) do
        d.icon,d.menu=nil,true
        width=math.max(width,captionWidth(d,h)+16)
    end
    return math.min(limit,width)
end
function Menu.open(bar,key,api)
    local map=bar.map
    local p=api.panel(map)
    bar.popup=p;p.bar=bar
    p.kind,p.dropdown=key,true
    Util.dismissButtonHints(bar.buttons)
    function p:closePanel() if bar.popup==self then api.dismiss(bar) end end
    function p:releasePopup()
        if self.flyout then api.dispose(map,self.flyout);self.flyout=nil end
    end
    local function movePage(self,d)
        if bar.popup~=p or d==0 then return true end
        local owner=self==p and p.flyout or self
        local page=clamp(owner.page+(d>0 and 1 or -1),1,owner.pages)
        if page~=owner.page then owner.page=page;p:layout() end
        return true
    end
    function p:back()
        if not self.group then return false end
        self.group,self.page=nil,1
        self:layout()
        return true
    end
    local function dispatch(self,action,arg)
        if bar.popup~=p or (self~=p and self~=p.flyout) then return end
        if action=="menuNext" or action=="menuPrev" then return movePage(self,action=="menuNext" and 1 or -1) end
        if action=="menuReturn" then p:back();return end
        for i,k in ipairs(groups) do
            if action==k then
                if p.group~=i then
                    p.group,p.page=i,1
                    if p.flyout then p.flyout.page=1 end
                    p:layout()
                end
                return
            end
        end
        api.dismiss(bar)
        if action~="dismiss" then bar:dispatch(action,arg) end
    end
    local function render(self)
        local row=self.hover
        self.hover=nil
        if row and row.mouseOver and not row._cmlDetached and not self.narrow then dispatch(self,row.key) end
    end
    p.dispatch,p.onMouseWheel,p.render=dispatch,movePage,render
    local function build(owner,items,x,y,width,back,root)
        api.clear(owner)
        local h=bar.row
        local step=h+4
        local top,bottom,half=Util.pauseBand(map,bar.fontH)
        local extra=back and 1 or 0
        if top and x<map.width/2+half and x+width>map.width/2-half
            and y<bottom and y+8+(#items+extra)*step>top then y=bottom end
        local room=map.height-y-6
        local capacity=math.max(1,math.floor((room-8)/step)-extra)
        if #items>capacity then capacity=math.max(1,capacity-1) end
        owner.pages=math.max(1,math.ceil(#items/capacity))
        owner.page=clamp(owner.page or 1,1,owner.pages)
        local first=(owner.page-1)*capacity+1
        local height=8+(math.min(#items,capacity)+(owner.pages>1 and 1 or 0)+extra)*step
        api.bounds(owner,x,clamp(y,4,map.height-height-4),width,height)
        local dy=6
        if back then
            api.button(owner,"menuReturn","< "..label("menuReturn").." / "..label(groups[p.group]),8,dy,width-16,h,"selected")
            dy=dy+step
        end
        for i=first,math.min(#items,first+capacity-1) do
            local d=items[i]
            if root and p.group==i then d.role="selected" end
            api.drawButton(owner,d,8,dy,width-16,h)
            if root and not p.narrow then
                local b=owner.buttons[#owner.buttons]
                local original=b.onMouseMove
                function b:onMouseMove(dx,dy)
                    if original then original(self,dx,dy) end
                    if not self._cmlDetached and self.mouseOver and bar.popup==p then p.hover=self end
                end
            end
            dy=dy+step
        end
        dy=height-step-2
        if owner.pages>1 then
            local side=math.floor((width-24)/3)
            api.button(owner,"menuPrev",label("menuPrev"),8,dy,side,h,"flat",nil,owner.page>1)
            api.button(owner,"dismiss",owner.page.."/"..owner.pages,12+side,dy,width-24-2*side,h)
            api.button(owner,"menuNext",label("menuNext"),width-side-8,dy,side,h,"flat",nil,owner.page<owner.pages)
        end
    end
    function p:layout()
        if bar.popup~=self then return end
        local b=anchor(bar,key)
        local items=rows(bar,key)
        if not b or not items or #items==0 then self:closePanel();return end
        local y=bar.y+b.y+b.height+6
        local width=measure(items,bar.row,map.width-12,api.captionWidth)
        local x=clamp(bar.x+b.x+b.width-width,6,map.width-width-6)
        local child=self.group and rows(bar,key,self.group)
        local side=child and measure(child,bar.row,map.width-12,api.captionWidth) or 0
        local right=x+width+6
        self.narrow=map.width<=800 or (child and right+side>map.width-6 and x-side-6<6)
        if child and self.narrow then
            self:releasePopup()
            local back="< "..label("menuReturn").." / "..label(groups[p.group])
            local w=math.min(map.width-12,math.max(width,side,Util.calcButtonWidth(back,bar.row,44)))
            build(self,child,clamp(bar.x+b.x+b.width-w,6,map.width-w-6),y,w,true,false)
        else
            local oldPage=self.page
            if child and not self.flyout then self.page=1 end
            build(self,items,x,y,width,false,key=="more")
            if not child then self:releasePopup();return end
            if not self.flyout then
                local sub=api.panel(map)
                sub.bar,sub.dispatch,sub.onMouseWheel,sub.render=bar,dispatch,movePage,render
                sub.page=oldPage
                self.flyout=sub
            end
            local sx=right+side<=map.width-6 and right or x-side-6
            build(self.flyout,child,sx,self.y+(self.group-1)*(bar.row+4),side,false,false)
        end
    end
    p:layout()
end
return Menu
