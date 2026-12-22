-- The picker lives in the existing map-local toolbar. A source is chosen
-- explicitly even for a single hit. Overlapping candidates can be cycled.
local Toolbar=require("CML_CanvasToolbar")
local Util=require("CML_Packs_UIUtil")
local Theme=require("CML_Theme")
local translate=require("CML_GlyphFallback").translate
local Bridge=require("CML_NoteBridge")
local Links=require("CML_NoteLinks")
local Write=require("CML_NoteBridgeWrite")
local Style=require("CML_Style")
local UI={}
local function name(k) return "UI_CML_Bridge_"..k end
local function tr(k) return translate(name(k)) end
local function one(c) if c:selectionCount()==1 then return c:selected() end end
local function describe(item) return (item.text or item.symbolId or tr("Shape")):gsub("[\r\n]"," ") end
local function page(bar,hits,reselect)
    local state,u=bar.state,bar.map
    local c=state.controller
    local item=one(c)
    local link=item and Links.get(u,item.id)
    local p=Toolbar.notePanel(bar)
    p.index,p.offset=1,0
    function p:line(text,x,width)
        local lines=Util.wrapTextLines(UIFont.Small,text,width or self.width-20,128)
        for _,s in ipairs(lines) do self.rows[#self.rows+1]={{s,x or 10}} end
    end
    function p:columns(left,right)
        local w=math.floor((self.width-30)/2)
        local a,b=Util.wrapTextLines(UIFont.Small,left,w,128),Util.wrapTextLines(UIFont.Small,right,w,128)
        for i=1,math.max(#a,#b) do self.rows[#self.rows+1]={{a[i] or "",10},{b[i] or "",20+w}} end
    end
    function p:actions(a,b,role)
        self.ops[#self.ops+1]={a,b,role}
    end
    function p:layout()
        self:clearButtons()
        local fh,h=bar.fontH,bar.row
        local w=math.min(660,u.width-16)
        self:setWidth(w);self.rows,self.ops={},{}
        local r=hits and hits[self.index]
        if self.ticket then
            self:previewRows()
        elseif r then
            self:line(tr(r.kind).."  "..self.index.." / "..#hits)
            if reselect then
                self:columns(tr("Draft"),tr("Source"))
                self:columns(describe(item),r.title or describe(r.item))
            else self:line(r.title or describe(r.item)) end
            if r.item.x and r.item.y then self:line(string.format("X %.2f   Y %.2f",r.item.x,r.item.y)) end
            self:line(tr(reselect and "ReviewHint" or "CopyHint"))
            if #hits>1 then self:actions("Prev","Next") end
            if reselect then self:actions("Cancel","relink","primary")
            else self:actions("copy","replace","primary");self:actions("Cancel") end
        else
            self:line(tr("Hint"))
            self.inactive=require("CML_MapSources").inactive(u,item and item.id)
            if self.inactive then self:actions("Pick","Inactive") else self:actions("Pick") end
            if item then
                self:line(tr("Draft").."  "..describe(item))
                if link then
                    self:line(tr(link.kind).."  /  "..tr("Linked"))
                    if require("CML_MapSources").inactive(u)==item or (link.kind=="native" and not Links.reference(u,item.id)) then self:line(tr("Reselect")) end
                    self:actions("Review","Unlink")
                end
                self:actions("Edit","Duplicate")
                if self.writeActions then self:writeActions(item,link) end
            end
            self:actions("Cancel")
        end
        if self.problem then self:line(tr(self.problem)) end
        self.top,self.step=math.max(32,fh+12)+6,fh+4
        local fixed=self.top+#self.ops*(h+4)+12
        local rect=bar.avoidRect and bar:avoidRect()
        local available=u.height-16
        if rect and u.height-rect.y-rect.h-10>=fixed+self.step then
            available=math.min(available,u.height-rect.y-rect.h-10)
        end
        local room=math.floor((available-fixed)/self.step)
        self.count=math.min(#self.rows,math.max(1,room))
        self.offset=math.max(0,math.min(self.offset,#self.rows-self.count))
        local y=self.top+self.step*self.count+6
        self:popupBounds(w,y+#self.ops*(h+4)+6)
        for _,op in ipairs(self.ops) do
            local half=math.floor((w-20)/2)
            local last=op[1]=="Cancel" and not op[2]
            self:addButton(op[1],tr(op[1]),last and 12+half or 8,y,(op[2] or last) and half or w-16,h)
            if op[2] then self:addButton(op[2],tr(op[2]),12+half,y,half,h,op[3]) end
            y=y+h+4
        end
    end
    function p:onMouseWheel(delta)
        self.offset=math.max(0,math.min(#self.rows-self.count,self.offset+(delta>0 and 1 or -1)))
        return true
    end
    function p:render()
        local extra=self.count<#self.rows and ("  "..tr("Scroll").." "..(self.offset+1).."/"..#self.rows) or ""
        self:drawGrip(extra)
        local color=Theme.current().colors.fgPrimary
        for i=1,self.count do
            for _,field in ipairs(self.rows[self.offset+i]) do
                self:drawText(field[1],field[2],self.top+(i-1)*self.step,color.r,color.g,color.b,1,UIFont.Small)
            end
        end
    end
    function p:dispatch(action)
        if action=="Cancel" then self:closePanel();return end
        if c~=state.controller or item~=one(c) then self:closePanel();state.statusKey=name("Changed");return end
        self.problem=nil
        if action=="Pick" or action=="Review" then
            self:closePanel();state.notePick={item=action=="Review" and item or nil};state.statusKey=name("Choose");return
        elseif action=="Inactive" then
            local v=self.inactive
            self:closePanel()
            if v and c:setSelection({v.id},v.id) then return page(bar) end
            state.statusKey=name("Changed");return
        elseif action=="Prev" or action=="Next" then
            self.index=((self.index-1+(action=="Next" and 1 or -1))%#hits)+1
            self.offset=0;self:layout();return
        elseif action=="Edit" then self:closePanel();state:openText();return end
        local ok,why
        if action=="Unlink" then ok,why=Bridge.unlink(state)
        elseif action=="Duplicate" then
            ok=c:duplicate(2,2);why="Layer"
            if ok then state:changed() end
        elseif hits then ok,why=Bridge.take(state,hits[self.index],action,reselect)
        elseif self.writeAction then return self:writeAction(action,item,link) end
        if ok then self:closePanel();state.statusKey=name("Done")
        else self.problem=why or "Changed";self:layout();self.offset=#self.rows-self.count end
    end
    function p:writeActions(selected,relation)
        if selected.kind~="text" and selected.kind~="note" then return end
        if relation and relation.kind~="native" then self:line(tr("Local"));return end
        if relation then self:actions("new","write") else self:actions("new") end
    end
    function p:previewRows()
        local t=self.ticket
        local original=t.source and t.source.snapshot
        local o=t.output
        self:line(tr(t.mode=="new" and "NewTitle" or "WriteTitle"))
        self:columns(tr(original and "Original" or "Draft"),tr("Output").."  "..#o.text.." / "..Write.MAX)
        self:columns(original and original.text or item.text,o.text)
        local function point(v) return string.format("X %.2f  Y %.2f",v.x,v.y) end
        self:columns(point(original or item),point(o))
        local function style(v)
            return Style.hex(v)..string.format("   %.2fx   ",v.scale)..translate(name("Angle"),string.format("%.1f",v.rotation)).."  "..tr(v.matchPerspective and "Ground" or "Flat")
        end
        self:columns(original and style(original) or tr("Full"),style(o))
        self:line(tr("Loss"))
        self:line(tr("Memory"))
        self:actions("Cancel",original and "ConfirmWrite" or "ConfirmNew",original and "danger" or "primary")
    end
    function p:writeAction(action)
        if action=="write" or action=="new" then
            self.ticket,self.problem=Write.preview(state,action)
            self.offset=0;self:layout()
            if self.problem then self.offset=#self.rows-self.count end
        elseif self.ticket and (action=="ConfirmWrite" or action=="ConfirmNew") then
            local ok,result=Write.confirm(state,self.ticket)
            self.ticket=nil
            if ok then self:closePanel();state.statusKey=name(result)
            else self.problem=result;self:layout();self.offset=#self.rows-self.count end
        end
    end
    local release=p.releasePopup
    function p:releasePopup()
        Write.cancel(state)
        if release then release(self) end
    end
    p:layout()
    return p
end
function UI.open(bar) return page(bar) end
function UI.pick(bar,x,y)
    local state=bar.state
    local pending=state.notePick
    state.notePick=nil
    if not pending or (pending.item and one(state.controller)~=pending.item) then state.statusKey=name("Changed");return end
    local hits,why=Bridge.hits(bar.map,x,y)
    if not hits then state.statusKey=name(why);return end
    state.statusKey=nil
    return page(bar,hits,pending.item)
end
return UI
