local uiText=require("CML_GlyphFallback").translate
-- The desk is always read-only until control returns to the existing
-- confirmation dialog. Review draws UI overlays, never game map symbols.
local Tools=require("CML_PackTools")
local Changes=require("CML_PackChanges")
local Json=require("CML_Json")
local Util=require("CML_Packs_UIUtil")
local Registry=require("CML_Registry")
local Style=require("CML_Style")
local Guide=require("CML_PackGuide")
local Overlap=require("CML_NoteOverlap")
local Theme=require("CML_Theme")
local Pan=require("CML_MapPan")
local Desk={}
local Panel
local colors={added={"+",0.42,1,0.54},changed={"~",1,0.83,0.22},removed={"-",1,0.4,0.37},
    unchanged={"=",0.71,0.75,0.8},meta={"i",0.55,0.85,1}}
local groups={"all","added","changed","removed","unchanged","meta"}
local checks={"moved","unattributed","conflict","uncertain"}
local function tr(k) return uiText("UI_CML_Manage_"..k) end
local function msg(e)
    if type(e)=="string" and e:sub(1,7)=="UI_CML_" then return uiText(e) end
    return tostring(e or "")
end
local function describe(s)
    return Registry.singleLine(s.text or s.symbolId).."  ("..s.x..", "..s.y..")"
end
local function describeValue(v)
    if v==nil then return "-" end
    if type(v)=="table" then return Json.encode(v) or "?" end
    return Registry.singleLine(tostring(v))
end
local function describeRow(row)
    if row.field then
        return row.id.." / "..tr(row.field),describeValue(row.before),describeValue(row.after)
    end
    local before,after=row.prior,row.s
    if row.kind=="removed" then before,after=row.s,nil end
    if before and after then
        local old,new=Json.object(),Json.object()
        for k,v in pairs(before) do if v~=after[k] then old[k]=v end end
        for k,v in pairs(after) do if v~=before[k] then new[k]=v end end
        before,after=old,new
    end
    return row.s.uid,describeValue(before),describeValue(after)
end

local function focus(w,s)
    if not s then return end
    local api=w.ui.mapAPI
    if not api or not api.centerOn then return end
    local x,y=s.x,s.y
    if api.getCenterWorldX and api.getCenterWorldY and api.uiToWorldX and api.uiToWorldY then
        local tx,ty=(w.x+w.width+w.ui.width)/2,w.ui.height/2
        x=x+api:getCenterWorldX()-api:uiToWorldX(tx,ty)
        y=y+api:getCenterWorldY()-api:uiToWorldY(tx,ty)
    end
    api:centerOn(x,y)
end

local function build()
    if Panel then return Panel end
    if not ISPanel then require("ISUI/ISPanel") end
    if not ISTextEntryBox then require("ISUI/ISTextEntryBox") end
    Panel=ISPanel:derive("CML_PackDesk")

    function Panel:createChildren()
        self.boxes={}
        if self.mode=="guide" or self.mode=="overlap" then return end
        if not self.modal then
            for i=1,5 do
                local box=ISTextEntryBox:new("",self.left,self.top+i*self.h,self.width-self.left-12,self.h-5)
                box:initialise()
                box:instantiate()
                self:addChild(box)
                box.onOtherKey=function(_,key)
                    if key==((Keyboard and Keyboard.KEY_ESCAPE) or 1) then self:blur() end
                end
                self.boxes[i]=box
            end
        end
        self:setPage(self.mode)
    end

    function Panel:blur()
        for _,box in ipairs(self.boxes) do box:unfocus() end
    end

    function Panel:flush()
        self:blur()
        return true
    end

    function Panel:read()
        local cmd={kind=self.mode}
        if self.mode=="region" then cmd.id=self.pack.regions[self.index].id end
        for _,box in ipairs(self.boxes) do
            if box.key and (box.initial~=box:getText() or self.mode=="new") then
                cmd[box.key]=box:getText()
            end
        end
        if cmd.ids and cmd.ids~="" and not cmd.wid then cmd.wid=self.boxes[5]:getText() end
        return cmd
    end

    function Panel:setPage(mode,index)
        self:blur()
        if self.formKey then self.drafts[self.formKey]=self:read() end
        self.mode,self.status=mode,nil
        self.zones={}
        if index then self.index=index end
        local formKey=mode..(mode=="region" and self.index or "")
        self.formKey=formKey
        for _,box in ipairs(self.boxes) do box.key=nil; box:setVisible(false) end
        local function input(i,key,value)
            local box=self.boxes[i]
            box.key=key
            box:setText(value or "")
            box.initial=box:getText()
            local draft=self.drafts[formKey]
            if draft and draft[key]~=nil then box:setText(draft[key]) end
            box:setVisible(true)
        end
        if mode=="pack" then
            input(1,"cn",self.pack.name.cn)
            input(2,"en",self.pack.name.en)
            input(3,"author",self.pack.author)
            input(4,"version",self.pack.version)
        elseif mode=="new" or mode=="region" then
            local reg=mode=="region" and self.pack.regions[self.index]
            if not reg then input(1,"id") end
            input(2,"cn",reg and reg.name.cn)
            input(3,"en",reg and reg.name.en)
            local scope=reg and reg.scope
            local ids=scope and scope.modIds or {}
            input(4,"ids",#ids>1 and Json.encode(ids) or ids[1])
            input(5,"wid",scope and scope.workshopId)
        elseif mode=="duplicates" then
            if not self.pairs then self.pairs=Changes.duplicates(self.pack) end
            self.pair=1
        elseif mode=="review" then self:filter("all")
        elseif mode=="replace" then
            input(1,"icon",self.icons[self.icon])
        end
    end

    function Panel:filter(group)
        local d=self.modal.preview.diff
        self.group,self.page,self.rows,self.selected,self.cache=group,1,{},nil,nil
        self.zones,self.detail,self.fullDetail={},nil,nil
        self.checks=false
        for _,k in ipairs(checks) do if group==k then self.checks=true end end
        for _,item in ipairs(d.meta) do
            if group=="all" or group=="meta" or
                (group=="conflict" and item.field=="scope" and d.conflictRegions[item.id]) then
                self.rows[#self.rows+1]=item
            end
        end
        for _,item in ipairs(d.marks) do
            if group=="all" or group==item.kind or (self.checks and item[group]) then self.rows[#self.rows+1]=item end
        end
    end

    function Panel:hide()
        self:stopGuideDrag()
        self:blur()
        self.drag,self.middlePan=nil,nil
        self.ui._cmlDesk=nil
        self.labels,self.zones={},{}
        self:setVisible(false)
    end

    function Panel:resume()
        Pan.reset(self)
        self.ui._cmlDesk=self
        self:setVisible(true)
        self:bringToTop()
    end

    function Panel:close()
        self:hide()
        if self.mode=="overlap" then self.scan,self.selected,self.sourceLines=nil,nil,nil end
        self:removeFromUIManager()
        local back=self.modal or self.style or self.manager
        if not back then return end
        if back==self.style then Pan.reset(back) end
        back:setVisible(true)
        back:bringToTop()
        if self.modal and self.showManager then self.manager:setVisible(true); self.modal:bringToTop() end
    end

    function Panel:preview(cmd)
        local preview,err=Tools.maintain(self.entry,cmd)
        if not preview then self.status=msg(err); return end
        self.manager:previewImport(preview.raw,preview)
        if self.manager.previewModal then
            self.manager.previewModal.returnDesk=self
            self:hide()
        end
    end

    function Panel:action(k,arg)
        self:blur()
        self.status=nil
        if self.ui._cmlDesk~=self or self.drag or self.guideDrag then return end
        if k=="back" then self:close()
        elseif self.mode=="overlap" then Overlap.action(self,k,arg,focus)
        elseif self.mode=="guide" then
            if k=="topic" then Guide.select(self,arg)
            elseif k=="turn" then Guide.turn(self,arg) end
        elseif k=="tab" then self:setPage(arg)
        elseif k=="region" then self:setPage("region",arg)
        elseif k=="other" then self.target=arg
        elseif k=="icon" then
            self.icon=arg
            self.boxes[1]:setText(self.icons[arg])
        elseif k=="submit" then
            local cmd=self:read()
            if not (cmd.cn or cmd.en or cmd.author or cmd.version or cmd.ids or cmd.wid) then
                self.status=uiText("UI_CML_Style_NoChange")
                return
            end
            if cmd.kind=="new" then
                if cmd.cn=="" then cmd.cn=cmd.en end
                if cmd.en=="" then cmd.en=cmd.cn end
            end
            self:preview(cmd)
        elseif k=="move" or k=="copy" or k=="replace" then
            local reg=self.others[self.target]
            local target=reg and reg.id
            if k=="replace" then target=self.boxes[1]:getText() end
            self:preview({kind=k,session=self.style.model,target=target})
        elseif k=="pair" then self.pair=arg; self.zones={}
        elseif k=="locate" then focus(self,arg)
        elseif k=="keep" then
            local pair=self.pairs[self.pair]
            if not pair or (arg~=pair.a and arg~=pair.b) then return end
            local drop=arg==pair.a and pair.b or pair.a
            self:preview({kind="dedupe",keep=arg.uid,drop=drop.uid})
        elseif k=="both" then
            self.zones={}
            table.remove(self.pairs,self.pair)
            self.pair=math.max(1,math.min(self.pair,#self.pairs))
        elseif k=="filter" then self:filter(arg)
        elseif k=="page" then self.page=arg; self.selected=nil; self.cache=nil; self.zones={}
        elseif k=="row" then
            self.selected=arg
            local label,from,to=describeRow(arg)
            self.detail={label,from,to}
            if arg.s then
                local prior=arg.prior or (arg.kind=="removed" and arg.s)
                local current=arg.kind~="removed" and arg.s
                self.fullDetail={label,describeValue(prior or nil),describeValue(current or nil),
                    tr("scope").."  "..describeValue(arg.source)}
            else self.fullDetail=self.detail end
            focus(self,arg.s)
        elseif k=="copyRow" and self.selected then
            local ok,res=pcall(function() return Clipboard.setClipboard(table.concat(self.fullDetail,"\n")) end)
            self.status=uiText(ok and res~=false and "UI_CML_Coverage_Copied" or "UI_CML_Coverage_Failed")
        end
    end

    function Panel:stopGuideDrag()
        if self.mode~="guide" or not self.guideDrag then return end
        self.guideDrag=nil
        if self.setCapture then self:setCapture(false) end
    end

    function Panel:onMouseMove(dx,dy)
        if self.mode~="guide" or not self.guideDrag then return end
        local sw,sh=self.ui.width,self.ui.height
        if getCore then sw,sh=getCore():getScreenWidth(),getCore():getScreenHeight() end
        -- Keep enough of the title accessible even with a full-width large font window.
        local grip=math.min(self.width,math.max(96,self.h*3))
        self:setX(math.max(grip-self.width,math.min(sw-grip,self.x+dx)))
        self:setY(math.max(0,math.min(sh-self.h-8,self.y+dy)))
        return true
    end
    Panel.onMouseMoveOutside=Panel.onMouseMove
    function Panel:onMouseUp()
        if self.mode=="guide" then self:stopGuideDrag();return true end
    end
    Panel.onMouseUpOutside=Panel.onMouseUp

    function Panel:onMouseDown(x,y)
        if self.mode=="guide" and y>=0 and y<self.h+8 then
            self.drag,self.middlePan=nil,nil
            self.guideDrag=true
            self:bringToTop()
            if self.setCapture then self:setCapture(true) end
            return true
        end
        for _,z in ipairs(self.zones) do
            if x>=z.x and x<z.x+z.w and y>=z.y and y<z.y+z.h then
                self:action(z.k,z.arg)
                return true
            end
        end
        return true
    end

    function Panel:onMouseWheel(delta)
        if self.guideDrag then return true end
        if self.mode=="overlap" then self:action("page",self.page+(delta>0 and 1 or -1)); return true end
        if self.mode=="guide" then Guide.turn(self,delta>0 and 1 or -1); return true end
        if self.modal then self:action("page",math.max(1,math.min(self.page+(delta>0 and 1 or -1),math.ceil(#self.rows/self.pageSize)))) end
        return true
    end

    function Panel:label(x,y,w,text,color)
        local pal=Theme.current().colors
        color=color or {nil,pal.fgPrimary.r,pal.fgPrimary.g,pal.fgPrimary.b}
        self.slot=self.slot+1
        local c=self.labels[self.slot]
        if not c or c.text~=text or c.w~=w then
            c={text=text,w=w,fit=Util.truncateText(UIFont.Small,Registry.singleLine(text),w-10)}
            self.labels[self.slot]=c
        end
        Util.hint(self,x,y,w,self.h-5,c.fit,text)
        self:drawText(c.fit,x+5,y+4,color[2],color[3],color[4],1,UIFont.Small)
    end

    function Panel:btn(x,y,w,text,k,arg,active,color)
        local h=self.h-5
        local pal=Theme.current().colors
        local bg=active and pal.content4 or pal.content2
        self:drawRect(x,y,w,h,1,bg.r,bg.g,bg.b)
        local hover=self.mx and self.mx>=x and self.mx<x+w and self.my>=y and self.my<y+h
        local edge=hover and pal.accent or pal.borderStrong
        self:drawRectBorder(x,y,w,h,hover and 1 or 0.44,edge.r,edge.g,edge.b)
        self:label(x,y,w,text,color)
        self.zones[#self.zones+1]={x=x,y=y,w=w,h=h,k=k,arg=arg}
    end

    function Panel:step(y,label,k,idx,n)
        local w=self.width-24
        self:btn(12,y,40,"<",k,idx>1 and idx-1 or n)
        self:label(56,y,w-88,idx.."/"..n.."  "..label)
        self:btn(w-28,y,40,">",k,idx<n and idx+1 or 1)
    end

    function Panel:reviewRows(x,y,w,h)
        local diff=self.modal.preview.diff
        local set=self.checks and checks or groups
        local tab=self.checks and tr("changes") or tr("checks")
        local tw=math.min(math.floor(w*.49),Util.measureTextWidth(UIFont.Small,tab)+18)
        self:label(x,y-2*h,w-tw-4,diff.previous.." > "..diff.current.."  /  "..self.pack.packId)
        self:btn(x+w-tw,y-2*h,tw,tab,"filter",self.checks and "all" or "moved",true)
        local bw=math.floor(w/#set)
        for i,k in ipairs(set) do
            local color=colors[k]
            local label=tr("all")
            if self.checks then label=(k=="conflict" and diff.conflicts or diff[k]).." "..tr(k.."Short") end
            if color then label=color[1].." "..(k=="meta" and #diff.meta or diff[k]) end
            self:btn(x+(i-1)*bw,y-h,bw-3,label,"filter",k,k==self.group,color)
        end
        self:step(y,tr(self.group),"page",self.page,math.max(1,math.ceil(#self.rows/self.pageSize)))
        for i=1,self.pageSize do
            local row=self.rows[(self.page-1)*self.pageSize+i]
            if row then
                local color=colors[row.kind or "meta"]
                local title
                if row.field then title=row.id.." / "..tr(row.field)
                elseif row.moved then title="("..row.prior.x..", "..row.prior.y..") > "..describe(row.s)
                else title=describe(row.s).."  "..row.s.uid end
                self:btn(x,y+i*h,w,color[1].."  "..title,"row",row,row==self.selected,color)
            end
        end
        y=y-(5-self.pageSize)*h
        if self.selected then
            self:label(x,y+6*h,w,"< "..self.detail[2],colors.removed)
            self:label(x,y+7*h,w,"> "..self.detail[3],colors.added)
            if self.selected.source and not self.status then
                local scope=self.selected.source
                local src=scope.type=="mod" and table.concat(scope.modIds,", ") or
                    uiText(scope.type=="global" and "UI_CML_Export_ScopeGlobal" or "UI_CML_Tag_Vanilla")
                self:label(x,y+8*h,w,self.selected.regionId.." / "..src)
            end
            self:btn(x,y+9*h,w*0.6,tr("copyRow"),"copyRow")
        else
            self:label(x,y+6*h,w,tr("hint"))
            self:label(x,y+7*h,w,self.checks and tr(self.group.."Help") or tr("legend"))
        end
    end

    function Panel:render()
        self.zones,self.slot={},0
        if self.getMouseX then self.mx,self.my=self:getMouseX(),self:getMouseY() end
        if self.mode=="overlap" then Overlap.render(self);Util.showHint(self);return end
        if self.mode=="guide" then Guide.render(self);Util.showHint(self);return end
        local x,y,w,h=12,self.top,self.width-24,self.h
        local mode=self.mode
        if self.modal then self:reviewRows(x,y,w,h)
        else
            self:label(x,y-2*h,w,tr(mode).." / "..self.pack.packId)
            local tabs=self.style and {"transfer","replace"} or {"pack","region","new","duplicates"}
            local bw=math.floor(w/#tabs)
            for i,k in ipairs(tabs) do
                self:btn(x+(i-1)*bw,y-h,bw-4,tr(k),"tab",k,k==mode)
            end
            if self.style then self:label(x,y,w,tr("selected").." "..#self.style.model.selection) end
            if mode=="duplicates" then
                local p=self.pairs[self.pair]
                if p then
                    self:step(y,tr("duplicates"),"pair",self.pair,#self.pairs)
                    for i,s in ipairs({p.a,p.b}) do
                        local row=y+(1+(i-1)*3)*h
                        local tag=i==1 and "A" or "B"
                        self:btn(x,row,w,tag.."  "..s.uid,"locate",s)
                        self:label(x,row+h,w,describe(s))
                        self:label(x,row+h*2,w,"x"..s.scale.."  R "..s.rotation.."  Zoom "..s.minZoom.." - "..s.maxZoom)
                        self:btn(x+(i-1)*w*0.31,y+9*h,w*0.3,tr("keep").." "..tag,"keep",s)
                    end
                    self:btn(x,y+7*h,w,tr("both"),"both")
                else self:label(x,y,w,tr("none")) end
            elseif mode=="transfer" then
                local dest=self.others[self.target]
                if dest then
                    self:step(y+h,dest.id.." / "..dest.name.cn.." / "..dest.name.en,"other",self.target,#self.others)
                    self:label(x,y+3*h,w,tr("collision"))
                    self:btn(x,y+9*h,w*0.3,tr("move"),"move")
                    self:btn(x+w*0.31,y+9*h,w*0.3,tr("copy"),"copy")
                else self:label(x,y+h,w,tr("Other")) end
            else
                for i,b in ipairs(self.boxes) do
                    if b.key then self:label(x,y+i*h,self.left-x,tr(b.key)) end
                end
                if mode=="replace" then
                    if #self.icons>0 then self:step(y+2*h,tr("icon"),"icon",self.icon,#self.icons) end
                    self:label(x,y+4*h,w,tr("onlyMissing"))
                    self:btn(x,y+9*h,w*0.6,tr("preview"),"replace")
                else
                    if mode=="region" then self:step(y,self.pack.regions[self.index].id,"region",self.index,#self.pack.regions) end
                    if mode~="pack" then
                        local global=mode=="region" and self.pack.regions[self.index].scope.type=="global"
                        self:label(x,y+6*h,w,tr(global and "globalAliases" or "aliases"))
                    end
                    self:label(x,y+7*h,w,tr("pageOnly"))
                    self:btn(x,y+9*h,w*0.6,tr("preview"),"submit")
                end
            end
        end
        if self.modal then y=y-(5-self.pageSize)*h end
        if self.status then self:label(x,y+8*h,w,self.status,colors.changed) end
        self:btn(x+w*0.64,y+9*h,w*0.36,tr("back"),"back")
        Util.showHint(self)
    end
    return Panel
end

local function open(manager,entry,modal,style,overlap)
    local ui=manager.worldMap
    if not ui or not ui.mapAPI or ui._cmlDesk or manager.previewModal~=modal then return false,"UI_CML_Style_Busy" end
    if not overlap and not modal and (not entry or entry.source~="file") then return false,"UI_CML_ToolsLocal" end
    local fh=Util.getFontHeight(UIFont.Small)
    local h=math.max(28,fh+12)
    local width=math.min(ui.width-24,math.max(380,fh*(overlap and 24 or 19)))
    if modal then
        -- Keep the review footer inside the window at large font settings.
        h=math.min(h,math.floor((ui.height-44)/12))
        if h<fh+5 then return false,"UI_CML_Style_Screen" end
    end
    local height=math.min(ui.height-24,h*12+20)
    if width<380 or height<h*8+28 then return false,"UI_CML_Style_Screen" end
    local pageSize=5
    local y=math.floor((ui.height-height)/2)
    if modal and Util.pauseVisible() then
        -- The native pause notice is painted above the modal. Keep all
        -- filter buttons accessible, including at 800x600 with large text.
        local _,top=Util.pauseBand(ui,fh)
        if y<top then
            pageSize=math.min(5,math.floor((ui.height-top-32)/h)-7)
            if pageSize<1 then return false,"UI_CML_Style_Screen" end
            height=(7+pageSize)*h+20
            y=top
        end
    end
    local cls=build()
    local w=ISPanel.new(cls,math.floor((ui.width-width)/2),y,width,height)
    w.pageSize=pageSize
    w.height=height
    w.ui,w.manager,w.modal,w.style,w.entry=ui,manager,modal,style,entry
    w.h,w.left,w.top=h,math.floor(width*0.32),10+h*2
    if overlap then
        w.mode="overlap"
        Overlap.start(w)
    else
        w.pack=modal and modal.preview.pack or entry.pack
        w.mode=modal and "review" or (style and "transfer" or "pack")
    end
    w.index,w.target,w.icon=1,1,1
    w.drafts,w.labels,w.zones,w.others={},{},{},{}
    if style then
        w.icons=Changes.iconIds()
        for _,r in ipairs(w.pack.regions) do
            if r.id~=style.model.row.regionId then w.others[#w.others+1]=r end
        end
        style.arm=nil
    end
    if w.backgroundColor then w.backgroundColor.a=0.97 end
    if w.setWantMouseEvents then w:setWantMouseEvents(true) end
    w:initialise()
    w:addToUIManager()
    if w.setAlwaysOnTop then w:setAlwaysOnTop(true) end
    w.showManager=manager:isVisible()
    manager:setVisible(false)
    if modal then modal:setVisible(false) end
    if style then style:setVisible(false) end
    if ui.symbolsUI and ui.symbolsUI.setCurrentTool then ui.symbolsUI:setCurrentTool(nil) end
    ui.dragging=false
    w:resume()
    return true
end

function Desk.overlap(manager) return open(manager,nil,nil,nil,true) end
function Desk.guide(manager) return Guide.open(manager,build()) end
function Desk.openMapGuide(ui) return Guide.open(nil,build(),ui) end
function Desk.manage(manager,entry) return open(manager,entry) end
function Desk.review(modal) return open(modal.parentManager,nil,modal) end
function Desk.batch(style)
    if Style.any(style.model.changes) or style.model.pending then return false,"UI_CML_Manage_SaveFirst" end
    return open(style.manager,style.model.row.entry,nil,style)
end

-- Cache the projected cells while the map stays still. The row list always
-- includes every mark, even if several marks project to the same cell.
function Desk.overlay(ui)
    local w=ui._cmlDesk
    if w and w.mode=="overlap" then Overlap.overlay(ui,w); return end
    if not w or not w.modal or w.group=="meta" then return end
    local api=ui.mapAPI
    local key=table.concat({ui.width,ui.height,api:worldToUIX(0,0),api:worldToUIY(0,0),
        api:worldToUIX(1000,0),api:worldToUIY(1000,0),api:worldToUIX(0,1000),api:worldToUIY(0,1000)},",")
    local size=w.h-6
    if not w.cache or w.cache.key~=key then
        local cells={}
        for _,row in ipairs(w.rows) do
            local s=row.s
            if s then
                local x,y=api:worldToUIX(s.x,s.y),api:worldToUIY(s.x,s.y)
                if x>=0 and x<ui.width and y>=0 and y<ui.height then
                    local id=math.floor(x/size).."/"..math.floor(y/size)
                    if not cells[id] or cells[id].kind=="unchanged" then cells[id]={kind=row.kind,x=x,y=y} end
                end
            end
        end
        w.cache={key=key,cells=cells}
    end
    local function paint(kind,x,y,active)
        local c=colors[kind]
        x,y=x-size/2,y-size/2
        ui:drawRect(x,y,size,size,0.88,0.04,0.06,0.09)
        ui:drawText(c[1],x+size*0.21,y+2,c[2],c[3],c[4],1,UIFont.Small)
        if active then ui:drawRectBorder(x-3,y-3,size+6,size+6,1,c[2],c[3],c[4]) end
    end
    for _,cell in pairs(w.cache.cells) do paint(cell.kind,cell.x,cell.y) end
    local s=w.selected and w.selected.s
    if s then paint(w.selected.kind,api:worldToUIX(s.x,s.y),api:worldToUIY(s.x,s.y),true) end
end

return Desk
