local uiText=require("CML_GlyphFallback").translate
-- On-demand comparison of private drawings and verified live pack marks.
-- Keep only plain snapshots inside the desk. Never modify or export notes.
local Engine=require("CML_Engine")
local Tracker=require("CML_SymbolTracker")
local Packs=require("CML_PackManager")
local Registry=require("CML_Registry")
local Options=require("CML_Options")
local Util=require("CML_Packs_UIUtil")
local Theme=require("CML_Theme")
local Overlap={}
local radius=1.25
local huge=math.huge or 1/0
local function tr(key) return uiText("UI_CML_Overlap_"..key) end

local function blocked(refresh)
    local state=Packs.getEditingLockStatus(refresh)
    if state~="missing" and (state~="ok" or Packs.getCurrentEditingLockSummary()) then return "Editing" end
    if not Options.get("masterSwitch") then return "Disabled" end
    if Engine.isDirty() then return "Stale" end
end

local function finite(v)
    return type(v)=="number" and v==v and v>-huge and v<huge
end

local function read(api,index)
    local sym=api:getSymbolByIndex(index)
    if not sym then return nil,true end
    local user=sym:isUserDefined()
    if type(user)~="boolean" then return nil,true end
    local uid
    if user then
        local shared=sym:isShared()
        if type(shared)~="boolean" then return nil,true end
        if shared then return end
        local excluded,why=Engine.isExportExcluded(api,sym)
        if excluded then return nil,why=="identity_read_error" end
    else
        local failed
        uid,failed=Engine._tracker:verifiedSource(api,sym,"vector_packs")
        if not uid then return nil,failed end
    end
    local text,icon=sym:isText(),sym:isTexture()
    if type(text)~="boolean" or type(icon)~="boolean" or text==icon then return nil,true end
    local value
    if text then
        value=sym:getTranslatedText()
        if not Tracker.isTrackableText(value) or not value:find("%S") then return nil,true end
    else
        value=sym:getSymbolID()
        if type(value)~="string" or value=="" then return nil,true end
    end
    local x,y,lo,hi=sym:getWorldX(),sym:getWorldY(),sym:getMinZoom(),sym:getMaxZoom()
    if not (finite(x) and finite(y) and finite(lo) and finite(hi)) then return nil,true end
    if lo<0 then lo=0 end
    if hi<0 then hi=24 end
    if hi<lo then return nil,true end
    return {index=index,x=x,y=y,lo=lo,hi=hi,uid=uid,icon=icon,value=value,
        prefix=(icon and "I" or "T")..value.."/",cx=math.floor(x/radius),cy=math.floor(y/radius)}
end

local function same(a,b)
    return a and b and a.uid==b.uid and a.icon==b.icon and a.value==b.value
        and a.x==b.x and a.y==b.y and a.lo==b.lo and a.hi==b.hi
end

local function count(api)
    local n=api:getSymbolCount()
    if not finite(n) or n<0 or n~=math.floor(n) then error("invalid symbol count") end
    return n
end

local function fail(w,key)
    w.scanError,w.scan,w.selected,w.zones=key,nil,nil,{}
    w.labels,w.sourceLines={},nil
end

function Overlap.start(w)
    w.page,w.zones,w.selected,w.scanError,w.scan,w.noteChanged=1,{},nil,nil,nil,false
    w.labels,w.sourceLines={},nil
    local reason=blocked(true)
    if reason then return fail(w,reason) end
    local api=Engine._resolveMapSymbolsAPI(w.ui)
    local ok,n=pcall(count,api)
    if not ok then return fail(w,"Failed") end
    w.scan={api=api,n=n,offset=0,notes={},buckets={},rows={},missing=0,packCount=0,
        revision=Packs.getStateRevision(),sync=Engine.getSyncRevision(),i=1,cell=0,j=1}
end

local function current(w)
    local job=w.scan
    if not job then return end
    local reason=blocked(false)
    if reason or w.noteChanged or job.sync~=Engine.getSyncRevision() or job.revision~=Packs.getStateRevision() then
        return fail(w,reason or "Stale")
    end
    local api=Engine._resolveMapSymbolsAPI(w.ui)
    local ok,n=pcall(count,api)
    if not ok then return fail(w,"Failed") end
    if api~=job.api or n~=job.n then return fail(w,"Stale") end
    return api
end

-- Bound both Java reads and comparisons, even for dense stacks in one cell.
-- One nearest eligible pack mark per personal note, with deterministic ties.
local function advance(job,api)
    if job.offset<job.n then
        for i=job.offset,math.min(job.offset+63,job.n-1) do
            local ok,s,failed=pcall(read,api,i)
            if not ok or failed then job.missing=job.missing+1
            elseif s and s.uid then
                local key=s.prefix..s.cx.."/"..s.cy
                local list=job.buckets[key] or {}
                job.buckets[key]=list
                list[#list+1]=s
                job.packCount=job.packCount+1
            elseif s then job.notes[#job.notes+1]=s end
            job.offset=i+1
        end
        if job.offset<job.n then return end
    end
    for _=1,1000 do
        local a=job.notes[job.i]
        if not a then
            job.done=true
            job.notes,job.buckets=nil,nil
            return
        end
        if job.cell==9 then
            if job.best then
                job.rows[#job.rows+1]={a=a,b=job.best,d=math.sqrt(job.dist)}
                job.best,job.dist=nil,nil
            end
            job.i,job.cell=job.i+1,0
        else
            if job.j==1 then
                local key=a.prefix..(a.cx+job.cell%3-1).."/"..(a.cy+math.floor(job.cell/3)-1)
                job.list=job.buckets[key]
            end
            local b=job.list and job.list[job.j]
            if not b then
                job.cell,job.j,job.list=job.cell+1,1,nil
            else
                job.j=job.j+1
                local d=(a.x-b.x)^2+(a.y-b.y)^2
                if d<=radius^2 and a.lo<=b.hi and b.lo<=a.hi and
                    (not job.best or d<job.dist or (d==job.dist and b.uid<job.best.uid)) then
                    job.best,job.dist=b,d
                end
            end
        end
    end
end

local perPage=4
function Overlap.action(w,k,arg,focus)
    if k=="refresh" then Overlap.start(w); return end
    local api=current(w)
    if not api or not w.scan.done then return end
    if k=="page" then
        w.page=math.max(1,math.min(arg,math.ceil(#w.scan.rows/perPage)))
        w.selected,w.zones=nil,{}
        return
    end
    if k=="source" and w.selected then
        w.sourcePage=w.sourcePage%#w.sourceLines+1
        return
    end
    local row=k=="row" and arg or w.selected
    if not row then return end
    for _,mark in ipairs({row.a,row.b}) do
        local ok,s=pcall(read,api,mark.index)
        if not ok or not same(s,mark) then return fail(w,"Stale") end
    end
    if row~=w.selected then
        local reserve=Util.measureTextWidth(UIFont.Small,"99/99  ")+14
        w.sourceLines=Util.wrapTextLines(UIFont.Small,row.b.uid,w.width-24-reserve,#row.b.uid+1)
        w.sourcePage=1
    end
    w.selected=row
    w.zones={}
    focus(w,k=="pack" and row.b or row.a)
end

local warn={nil,1,0.78,0.33}
local function caption(s)
    return (s.icon and tr("Icon") or tr("Text")).."  "..Registry.singleLine(s.value)
end
local function point(s)
    return string.format("(%.2f, %.2f)   Z %.1f - %.1f",s.x,s.y,s.lo,s.hi)
end

function Overlap.render(w)
    local api=current(w)
    local j=w.scan
    if api and not j.done then advance(j,api) end
    local x,y,width,h=12,w.bodyTop,w.width-24,w.h
    local pal=Theme.current().colors
    w:btn(x,y+9*h,width*0.46,uiText("UI_CML_Manage_back"),"back")
    w:btn(x+width*0.54,y+9*h,width*0.46,tr("Refresh"),"refresh")
    if not j then w:label(x,y,width,tr(w.scanError),{nil,pal.warning.r,pal.warning.g,pal.warning.b}); return end
    if not j.done then
        local msg=j.offset<j.n and (tr("Reading").."  "..j.offset.."/"..j.n)
            or (tr("Matching").."  "..(j.i-1).."/"..#j.notes)
        w:label(x,y,width,msg)
        return
    end
    local n=#j.rows
    if j.missing>0 then w:label(x,y-h,width,tr("Skipped").." "..j.missing,{nil,pal.warning.r,pal.warning.g,pal.warning.b})
    else w:label(x,y-h,width,tr("Hint")) end
    if n==0 then
        w:label(x,y,width,tr(j.missing>0 and "Partial" or (j.packCount==0 and "NoPacks" or "Empty")))
        return
    end
    w:step(y,tr("Matches").." "..n,"page",w.page,math.ceil(n/perPage))
    for i=1,perPage do
        local row=j.rows[(w.page-1)*perPage+i]
        if row then
            if not row.label then row.label=string.format("%.2f   ",row.d)..caption(row.a) end
            w:btn(x,y+i*h,width,row.label,"row",row,w.selected==row)
        end
    end
    local row=w.selected
    if row then
        if #w.sourceLines>1 then
            local prefix=w.sourcePage.."/"..#w.sourceLines.."  "
            w:btn(x,y+5*h,width,prefix..w.sourceLines[w.sourcePage],"source")
        else w:label(x,y+5*h,width,row.b.uid) end
        local half=math.floor((width-8)/2)
        local a,b=point(row.a),point(row.b)
        if not Theme.isClassic() and half>=Util.measureTextWidth(UIFont.Small,a)+20 and half>=Util.measureTextWidth(UIFont.Small,b)+20 then
            w:comparison(x,y+6*h,half,"A  "..tr("Note"),a,"note",row)
            w:comparison(x+half+8,y+6*h,half,"B  "..tr("Pack"),b,"pack",row)
        else
            w:btn(x,y+6*h,width,"A  "..tr("Note").."  "..a,"note",row)
            w:btn(x,y+7*h,width,"B  "..tr("Pack").."  "..b,"pack",row)
        end
        w:label(x,y+8*h,width,tr("Compare"))
    else w:label(x,y+6*h,width,tr("Pick")) end
end

function Overlap.overlay(ui,w)
    if not w.selected or not current(w) then return end
    local api=ui.mapAPI
    for i,s in ipairs({w.selected.a,w.selected.b}) do
        local x,y=api:worldToUIX(s.x,s.y),api:worldToUIY(s.x,s.y)
        local r=i==1 and 11 or 7
        if x>=0 and y>=0 and x<ui.width and y<ui.height then
            ui:drawRectBorder(x-r,y-r,2*r,2*r,1,i==1 and 1 or 0.2,i==1 and 0.77 or 1,i==1 and 0.25 or 0.96)
        end
    end
end

return Overlap
