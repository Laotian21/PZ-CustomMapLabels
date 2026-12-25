-- Read-only summaries of the active board. No map symbol enumeration, session
-- creation, label suppression, or text/geometry in the diagnostics clipboard.
local Map=require("CML_MapIndex")
local Geo=require("CML_CanvasGeometry")
local Export=require("CML_CanvasExport")
local Sources=require("CML_CanvasSources")
local Store=require("CML_CanvasStore")
local uiText=require("CML_GlyphFallback").translate
local Overview={}
local function tr(k) return uiText("UI_CML_CanvasShareUI_"..k) end
-- A map directory is a point lookup, never a clipping polygon. Use the
-- bounding-box center only as an additional filter on visible objects.
function Overview.areas(doc,report)
    local map=Map.ensure()
    if not map or map.unresolved then return nil end
    local result={groups={},byKey={},revision=Map.revision()}
    for _,v in ipairs(doc.items) do
        if report.reasonById[v.id]~="hidden" then
            local x,y,r,b=Geo.bounds(v)
            local owner=x and Map.at((x+r)/2,(y+b)/2)
            local dir=owner and not owner.ambiguous and owner.dir
            local key=dir and ("dir:"..dir) or "other"
            local group=result.byKey[key]
            if not group then
                group={key=key,label=dir and dir:gsub("[<>%c]"," ") or tr("NoOwner"),ids={},count=0}
                result.groups[#result.groups+1]=group
                result.byKey[key]=group
            end
            group.count=group.count+1
            group.ids[v.id]=true
        end
    end
    table.sort(result.groups,function(a,b) return a.key<b.key end)
    return result
end
function Overview.current(index) return index.revision==Map.revision() end
function Overview.inspect(ui)
    local s=ui and ui._cmlCanvasRuntime
    if not s or s.ui~=ui or not Store.isCurrent(s.session) or not s.controller then return nil end
    local doc=s.controller.doc
    if not doc or Store.forDocument(doc)~=s.session then return nil end
    if #doc.items==0 then return {count=0,rows={}} end
    local report=Export.inspect(doc,nil,{fullMap=true})
    if not report then return nil end
    local rows={}
    local function add(title,detail) rows[#rows+1]={title=title,detail=detail} end
    local function counts(shown,hidden) return tr("ShownCount").." "..shown.." / "..tr("Ex_hidden").." "..hidden end
    local index=Sources.index(doc,s.session.receipts)
    local imported,untracked,unknown=0,0,0
    for _,group in ipairs(index.groups) do
        if group.key=="local" then untracked=group.count
        elseif group.key=="unknown" then unknown=group.count
        else imported=imported+group.count end
    end
    add(tr("Origin"),tr("BoardCount").." "..imported.." / "..tr("LocalItems").." "..untracked.." / "..tr("UnknownItems").." "..unknown)
    for i,l in ipairs(doc.layers or {{id="default"}}) do
        local c=report.layers[l.id]
        if c then add(tr("LayerNumber").." "..i,counts(c.selected,c.excluded)) end
    end
    local areas=Overview.areas(doc,report)
    if not areas then add(tr("CenterArea"),tr("AreaPending"))
    else
        for _,group in ipairs(areas.groups) do add(tr("CenterArea").." / "..group.label,tr("ShownCount").." "..group.count) end
    end
    return {count=#doc.items,title=tr("BoardSummary").." "..#doc.items,hint=counts(#report.selected,#report.excluded),rows=rows}
end
return Overview
