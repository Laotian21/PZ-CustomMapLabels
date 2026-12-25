-- Save-before-commit review for isolated pack drafts.
-- This window only presents a frozen diff and invokes the owner's existing
-- confirmation callback. It never mutates the pack or editing lock itself.
local Review = {}
local Frame = require("CML_DialogFrame")
local Theme = require("CML_Theme")
local ThemeControls = require("CML_ThemeControls")
local Text = require("CML_TextLayout")
local translate = require("CML_GlyphFallback").translate

local function tr(key,...)
    if type(getText)=="function" then
        local ok,value=pcall(translate,key,...)
        if ok and type(value)=="string" and value~=key then return value end
    end
    return key
end

local function clean(value)
    local s=tostring(value or "")
    return (s:gsub("[%c]"," "))
end

local function fmtNum(v)
    if type(v)~="number" then return v~=nil and tostring(v) or "-" end
    local r=math.floor(v*100+.5)/100
    if r==math.floor(r) then return tostring(math.floor(r)) end
    return (string.format("%.2f",r):gsub("0+$",""):gsub("%.$",""))
end

local function desc(s)
    if type(s)~="table" then return clean(s) end
    return clean(s.text or s.symbolId or s.id).."  ("..fmtNum(s.x)..", "..fmtNum(s.y)..")"
end

local function close(owner)
    local p=owner and owner._cmlPackDiffReview
    if not p then return false end
    owner._cmlPackDiffReview=nil
    if p.map._cmlPackDiffReview==p then p.map._cmlPackDiffReview=nil end
    Frame.dispose(p,"close")
    local shade=p.shade
    shade:setVisible(false)
    p.map:removeChild(shade)
    return true
end
Review.close=close
function Review.isOpen(owner) return owner and owner._cmlPackDiffReview~=nil end
function Review.handleEscape(owner) return close(owner) end

local fieldDefaults={
    scale=1,rotation=0,anchorX=0.5,anchorY=0.5,
    matchPerspective=false,applyZoom=true,minZoom=0,maxZoom=24,
    r=0,g=0,b=0,a=1
}

local function normField(sym,key)
    local v=sym and sym[key]
    if v~=nil then return v end
    if key=="layerID" then
        return (sym and sym.kind=="text") and "text-note" or nil
    end
    return fieldDefaults[key]
end

local function content(p)
    local d=p.diff
    local rows={}
    local warnings={}
    local function add(label,tone,other)
        if tone=="danger" and not other then
            if warnings[label] then return end
            warnings[label]=true
        end
        rows[#rows+1]={left=label,right=other,tone=tone}
    end
    if p.failure then add(p.failure,"danger") end
    if p.discardConfirmed then add(tr("UI_CML_Edit_DiscardExitHint"),"danger") end
    if d.upgraded then add(tr("UI_CML_Edit_TargetUpgrade"),"info") end
    if d.crossSessionDeletions then add(tr("UI_CML_Edit_ErrCrossSessionDeleteConfirm",d.deleted),"warning") end
    if (d.preservedMissing or 0)>0 then add(tr("UI_CML_Edit_MissingKept",d.preservedMissing),"warning") end
    for _,w in ipairs({{d.outOfBoundsCount,"UI_CML_Edit_WarnOutOfBounds"},
        {d.untrackableCount,"UI_CML_Edit_WarnUntrackable"},{d.missingPersonalCount,"UI_CML_Edit_WarnPersonal"},
        {d.readErrorCount,"UI_CML_Edit_WarnIncomplete"}}) do
        if (w[1] or 0)>0 then add(tr(w[2],w[1]),"danger") end
    end
    if d.ok then
        if (d.modified or 0)>0 then
            add(tr("UI_CML_Edit_Before"),"info",tr("UI_CML_Edit_After"))
            for _,change in ipairs(d.modifiedItems or {}) do
                local left,right=desc(change.before),desc(change.after)
                for _,field in ipairs({{"scale","UI_CML_ExportReview_FieldScale"},{"rotation","UI_CML_ExportReview_FieldDirection"},
                    {"layerID","UI_CML_ExportReview_FieldLayer"},{"anchorX","UI_CML_ExportReview_FieldX"},
                    {"anchorY","UI_CML_ExportReview_FieldY"},{"matchPerspective","UI_CML_ExportReview_FieldPerspective"},
                    {"applyZoom","UI_CML_ExportReview_FieldZoom"},{"minZoom","UI_CML_ExportReview_FieldMinZoom"},
                    {"maxZoom","UI_CML_ExportReview_FieldMaxZoom"},{"r","UI_CML_ExportReview_FieldRed"},
                    {"g","UI_CML_ExportReview_FieldGreen"},{"b","UI_CML_ExportReview_FieldBlue"},{"a","UI_CML_ExportReview_FieldAlpha"}}) do
                    local a,b=normField(change.before,field[1]),normField(change.after,field[1])
                    local changed=false
                    if type(a)=="number" and type(b)=="number" then
                        local k=field[1]
                        if k=="r" or k=="g" or k=="b" or k=="a" then
                            changed=math.floor(a*255+.5)~=math.floor(b*255+.5)
                        else
                            changed=math.abs(a-b)>0.005
                        end
                    else
                        changed=a~=b
                    end
                    if changed then
                        local function val(v)
                            if type(v)=="boolean" then return tr(v and "UI_CML_ExportReview_True" or "UI_CML_ExportReview_False") end
                            return fmtNum(v)
                        end
                        left=left.."  "..tr(field[2]).." "..val(a)
                        right=right.."  "..tr(field[2]).." "..val(b)
                    end
                end
                add(left,"fgPrimary",right)
            end
        end
        if d.deletedItems and #d.deletedItems>0 then
            for _,item in ipairs(d.deletedItems) do
                rows[#rows+1]={left=tr("UI_CML_Edit_DeletedDetail",desc(item)),tone="danger"}
            end
        else
            for _,label in ipairs(d.deletedLabels or {}) do
                rows[#rows+1]={left=tr("UI_CML_Edit_DeletedDetail",clean(label)),tone="danger"}
            end
        end
        for _,item in ipairs(d.addedItems or {}) do add("+  "..desc(item),"success") end
        if #rows==0 then add(tr("UI_CML_Edit_NoChanges"),"fgSecondary") end
    end
    return rows
end

function Review.open(owner,diff,accept,opts)
    if not owner or not ISPanel or not ISButton then return false end
    opts=opts or {}
    local map=owner.mapUI or owner.ui or owner
    local summary=require("CML_PackManager").getCurrentEditingLockSummary()
    if not summary and owner.packSession then
        local s=owner.packSession
        summary={sessionId=s.token,phase="EDITING",packId=s.originalPackId,targetPackId=s.targetPackId,
            source=s.source,sourceId=s.sourceId,saveContext={saveName="current save"}}
    end
    if not summary or not map.addChild then return false end
    close(owner)
    local shade=ISPanel:new(0,0,map.width,map.height)
    shade.backgroundColor={r=0,g=0,b=0,a=.44}
    shade.borderColor={r=0,g=0,b=0,a=0}
    shade.onMouseDown=function() return true end
    shade.onMouseUp=shade.onMouseDown
    shade.onMouseWheel=shade.onMouseDown
    shade:initialise();map:addChild(shade)
    local w,h=math.min(780,map.width-32),math.min(530,map.height-32)
    local p=ISPanel:new(math.floor((map.width-w)/2),math.floor((map.height-h)/2),w,h)
    p.map,p.shade,p.diff,p.summary,p.failure=map,shade,diff,summary,opts.failure
    p.offset,p.deletedCount=0,diff.deleted or 0
    p.background=false
    p:initialise();shade:addChild(p);owner._cmlPackDiffReview=p
    map._cmlPackDiffReview=p
    p.rows=content(p)
    p.actions={}
    local function button(key,role,fn)
        local title=tr(key)
        local b=ISButton:new(0,0,1,1,title,p,fn)
        b:initialise();p:addChild(b);ThemeControls.paint(b,role)
        p.actions[#p.actions+1]={title=title,button=b}
        return b
    end
    local function sync()
        local enabled=p.deletedCount==0 or p.deleteConfirmed==true
        if p.okBtn then p.okBtn:setEnable(enabled) end
        if p.copyBtn then p.copyBtn:setEnable(enabled) end
        if p.deleteBtn then
            p.deleteBtn:setTitle((enabled and "[x] " or "[ ] ")..tr("UI_CML_Edit_DeleteConfirm"))
        end
    end
    local function submit(copy)
        if p.deletedCount>0 and not p.deleteConfirmed then return end
        if owner._cmlPackDiffReview~=p then return end
        close(owner);accept(copy)
    end
    if p.deletedCount>0 and not opts.blocked then
        p.deleteBtn=button("UI_CML_Edit_DeleteConfirm","danger",function() p.deleteConfirmed=not p.deleteConfirmed;sync() end)
        p.actions[1].title="[x] "..tr("UI_CML_Edit_DeleteConfirm")
    end
    local layout
    if type(opts.onDiscard)=="function" then
        local t1,t2=tr("UI_CML_Edit_Btn_DiscardExit"),tr("UI_CML_Edit_Btn_ConfirmDiscardExit")
        p.discardBtn=button("UI_CML_Edit_Btn_DiscardExit","danger",function()
            if owner._cmlPackDiffReview~=p then return end
            if not p.discardConfirmed then
                p.discardConfirmed=true
                p.discardBtn:setTitle(t2)
                p.rows=content(p)
                if p._cmlFrame and p._cmlFrame.layout then layout(p,p._cmlFrame.layout) end
                return
            end
            close(owner)
            opts.onDiscard()
        end)
        local font=UIFont and UIFont.Small
        local wide=Text.measureTextWidth(font,t2)>Text.measureTextWidth(font,t1) and t2 or t1
        p.actions[#p.actions].title=wide
    end
    p.cancelBtn=button("UI_CML_Edit_ContinueEditing","flat",function() close(owner) end)
    if not opts.blocked then
        if opts.failure then p.copyBtn=button("UI_CML_Edit_SaveCopy","selected",function() submit(true) end) end
        if not opts.conflict then p.okBtn=button("UI_CML_Edit_Btn_ConfirmSave","primary",function() submit(false) end) end
    end
    sync()
    layout=function(self,l)
        for i,r in ipairs(l.actionRects) do
            local b=self.actions[i].button
            b:setX(r.x);b:setY(r.y)
            if b.setWidth then b:setWidth(r.w) else b.width=r.w end
            if b.setHeight then b:setHeight(r.h) else b.height=r.h end
        end
        local fh=Text.getFontHeight(UIFont.Small)
        self.step=fh+9
        local body=l.body
        self.target=tr(summary.source=="api" and "UI_CML_Edit_TargetDerived" or "UI_CML_Edit_TargetOverwrite",
            opts.target or (summary.source=="api" and (summary.targetPackId..".json") or summary.sourceId))
        if opts.failure and not opts.blocked then
            local copyTarget=tr("UI_CML_Edit_CopyTarget",summary.packId:sub(1,58).."_draft")
            self.target=opts.conflict and copyTarget or self.target.." / "..copyTarget
        end
        self.targetLines=Text.wrapTextLines(UIFont.Small,self.target,body.w-12,4)
        self.firstY=body.y+self.step*(#self.targetLines+1)+10
        self.visibleRows=math.max(1,math.floor((body.y+body.h-self.firstY)/self.step))
        self.lines={}
        for _,row in ipairs(self.rows) do
            local width=(row.right and math.floor(body.w/2) or body.w)-24
            local function wrap(v) return Text.wrapTextLines(UIFont.Small,v,width,math.max(1,#v)) end
            local left,right=wrap(row.left),row.right and wrap(row.right) or {}
            for i=1,math.max(#left,#right) do
                self.lines[#self.lines+1]={left=left[i] or "",right=row.right and (right[i] or ""),tone=row.tone}
            end
        end
        self.maxOffset=math.max(0,#self.lines-self.visibleRows)
        self.offset=math.min(self.offset,self.maxOffset)
    end
    function p:onMouseWheel(delta)
        self.offset=math.min(self.maxOffset or 0,math.max(0,self.offset+delta*2));return true
    end
    function p:render()
        local body=self._cmlFrame.layout.body
        local c=Theme.current().colors
        local function label(s,x,y,ink) self:drawText(s,x,y+4,ink.r,ink.g,ink.b,1,UIFont.Small) end
        local cw=math.floor((body.w-12)/3)
        for i,cell in ipairs({{"UI_CML_Edit_Added",diff.added,c.success},{"UI_CML_Edit_Modified",diff.modified,c.info},{"UI_CML_Edit_Deleted",diff.deleted,c.danger}}) do
            local x=body.x+(i-1)*(cw+6)
            local ink=cell[3]
            self:drawRect(x,body.y,cw,self.step,.15,ink.r,ink.g,ink.b)
            self:drawRect(x,body.y,cw,2,1,ink.r,ink.g,ink.b)
            label(tr(cell[1],cell[2] or "-"),x+8,body.y,c.fgPrimary)
        end
        for i,line in ipairs(self.targetLines) do label(line,body.x+6,body.y+self.step*i+4,c.fgPrimary) end
        for i=1,self.visibleRows do
            local row=self.lines[self.offset+i]
            if not row then break end
            local ink,y=c[row.tone],self.firstY+(i-1)*self.step
            self:drawRect(body.x,y,body.w-8,self.step-1,row.tone=="fgPrimary" and .05 or .13,ink.r,ink.g,ink.b)
            label(row.left,body.x+8,y,c.fgPrimary)
            if row.right then
                local x=body.x+math.floor(body.w/2)
                self:drawRect(x-1,y,1,self.step,.5,ink.r,ink.g,ink.b)
                label(row.right,x+8,y,c.fgPrimary)
            end
        end
        if self.maxOffset>0 then
            local track=self.visibleRows*self.step
            local size=math.max(8,track*self.visibleRows/#self.lines)
            local ink=c.fgSecondary
            self:drawRect(body.x+body.w-4,self.firstY+(track-size)*self.offset/self.maxOffset,3,size,.8,ink.r,ink.g,ink.b)
        end
    end
    Frame.attachPopup(p,{session=map,space="map",actions=p.actions,onLayout=layout,
        getTitle=function() return tr("UI_CML_Edit_ReviewTitle") end,onClose=function() close(owner) end})
    if shade.bringToTop then shade:bringToTop() end
    return true
end
return Review
